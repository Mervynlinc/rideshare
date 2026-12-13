import { readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import pg from "pg";

const here = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(here, "..", "..");

// Keep timestamps/dates as raw strings so both databases compare identically
// regardless of the client machine's timezone.
pg.types.setTypeParser(1082, (value) => value); // date
pg.types.setTypeParser(1114, (value) => value); // timestamp without time zone
pg.types.setTypeParser(1184, (value) => value); // timestamp with time zone

function parseEnv(text) {
  const result = {};
  for (const line of text.split(/\r?\n/)) {
    const match = /^\s*([A-Za-z0-9_]+)\s*=\s*(.*)$/.exec(line);
    if (!match) continue;
    result[match[1]] = match[2].trim().replace(/^["']|["']$/g, "");
  }
  return result;
}

const supabaseEnv = parseEnv(
  await readFile(path.join(repoRoot, "mobile-app", ".env"), "utf8"),
);
const token = supabaseEnv.SUPABASE_ACCESS_TOKEN;
const ref = /https:\/\/([^.]+)\.supabase\.co/.exec(
  supabaseEnv.EXPO_PUBLIC_SUPABASE_URL,
)?.[1];

const connectionString = process.env.DATABASE_URL_UNPOOLED;

async function supabaseQuery(sql) {
  for (let attempt = 1; ; attempt += 1) {
    try {
      const response = await fetch(
        `https://api.supabase.com/v1/projects/${ref}/database/query`,
        {
          method: "POST",
          headers: {
            Authorization: `Bearer ${token}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({ query: sql }),
        },
      );
      if (!response.ok) {
        throw new Error(`HTTP ${response.status}: ${await response.text()}`);
      }
      return await response.json();
    } catch (error) {
      if (attempt >= 4) throw error;
      await new Promise((resolve) => setTimeout(resolve, 500 * attempt));
    }
  }
}

// A fresh connection per query keeps the verifier resilient to Neon dropping
// an idle direct connection while the Management API call is in flight.
async function neonQuery(sql) {
  const client = new pg.Client({ connectionString, keepAlive: true });
  client.on("error", () => {});
  await client.connect();
  try {
    return (await client.query(sql)).rows;
  } finally {
    await client.end().catch(() => {});
  }
}

const TABLES_SQL = `
  SELECT table_name FROM information_schema.tables
  WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
    AND table_name <> '_migrations'
  ORDER BY table_name`;

const COLUMNS_SQL = `
  SELECT table_name, column_name, ordinal_position,
         CASE WHEN data_type = 'USER-DEFINED' THEN udt_name ELSE data_type END AS type,
         is_nullable
  FROM information_schema.columns
  WHERE table_schema = 'public' AND table_name <> '_migrations'
  ORDER BY table_name, ordinal_position`;

const CONSTRAINTS_SQL = `
  SELECT conrelid::regclass::text AS tbl, contype,
         pg_get_constraintdef(oid) AS def
  FROM pg_constraint
  WHERE connamespace = 'public'::regnamespace
  ORDER BY 1, 2, 3`;

const INDEXES_SQL = `
  SELECT tablename, indexdef FROM pg_indexes
  WHERE schemaname = 'public' ORDER BY tablename, indexdef`;

async function both(sql) {
  const source = await supabaseQuery(sql);
  const target = await neonQuery(sql);
  return { source, target };
}

const diffs = [];
const { target: neonTables } = await both(TABLES_SQL);
const tableNames = neonTables.map((r) => r.table_name);

// Tables
{
  const { source, target } = await both(TABLES_SQL);
  const src = new Set(source.map((r) => r.table_name));
  const tgt = new Set(target.map((r) => r.table_name));
  for (const t of src) if (!tgt.has(t)) diffs.push(`table missing in Neon: ${t}`);
  for (const t of tgt) if (!src.has(t)) diffs.push(`extra table in Neon: ${t}`);
  console.log(`tables: source=${src.size} neon=${tgt.size}`);
}

// Columns
const columnTypes = {};
{
  const { source, target } = await both(COLUMNS_SQL);
  const key = (r) => `${r.table_name}.${r.column_name}`;
  const src = new Map(source.map((r) => [key(r), r]));
  const tgt = new Map(target.map((r) => [key(r), r]));
  for (const [k, r] of src) {
    if (!tgt.has(k)) {
      diffs.push(`column missing in Neon: ${k}`);
      continue;
    }
    const t = tgt.get(k);
    columnTypes[k] = t.type;
    if (r.type !== t.type) diffs.push(`type differs ${k}: ${r.type} -> ${t.type}`);
    if (r.is_nullable !== t.is_nullable) {
      diffs.push(`nullability differs ${k}: ${r.is_nullable} -> ${t.is_nullable}`);
    }
  }
  for (const k of tgt.keys()) {
    if (!src.has(k)) diffs.push(`extra column in Neon: ${k}`);
  }
  console.log(`columns: source=${src.size} neon=${tgt.size}`);
}

// Constraints. Supabase (PG16) does not expose NOT NULL as constraints, and
// auth.users FKs are intentionally repointed at public.users.
{
  const { source, target } = await both(CONSTRAINTS_SQL);
  const normalize = (r) =>
    `${r.tbl}|${r.contype}|${r.def
      .replace(/constraint \S+ /i, "")
      .replace(/references auth\.users/gi, "REFERENCES users")}`;
  const expected = source
    .filter((r) => r.contype !== "n" && r.tbl !== "_migrations")
    .map(normalize);
  const actual = target
    .filter((r) => r.contype !== "n" && r.tbl !== "_migrations")
    .map(normalize);
  const src = new Set(expected);
  const tgt = new Set(actual);
  for (const c of src) if (!tgt.has(c)) diffs.push(`constraint missing in Neon: ${c}`);
  for (const c of tgt) if (!src.has(c)) diffs.push(`extra constraint in Neon: ${c}`);
  console.log(`constraints: source=${src.size} neon=${tgt.size} (NOT NULL rows ignored)`);
}

// Indexes (excluding primary/unique, which are backed by constraints)
{
  const { source, target } = await both(INDEXES_SQL);
  const relevant = (r) => !/UNIQUE INDEX/i.test(r.indexdef);
  const src = new Set(source.filter(relevant).map((r) => `${r.tablename}|${r.indexdef}`));
  const tgt = new Set(target.filter(relevant).map((r) => `${r.tablename}|${r.indexdef}`));
  for (const i of src) if (!tgt.has(i)) diffs.push(`index missing in Neon: ${i}`);
  for (const i of tgt) if (!src.has(i)) diffs.push(`extra index in Neon: ${i}`);
  console.log(`non-unique indexes: source=${src.size} neon=${tgt.size}`);
}

function canonicalJson(value) {
  if (Array.isArray(value)) return `[${value.map(canonicalJson).join(",")}]`;
  if (value !== null && typeof value === "object") {
    return `{${Object.keys(value)
      .sort()
      .map((k) => `${JSON.stringify(k)}:${canonicalJson(value[k])}`)
      .join(",")}}`;
  }
  return JSON.stringify(value);
}

function normalizeValue(value, type) {
  if (value === null || value === undefined) return null;
  switch (type) {
    case "smallint":
    case "integer":
    case "bigint":
    case "real":
    case "double precision":
      return Number(value);
    case "numeric":
      // Compare by value, not by display scale (4.50 vs 4.5).
      return Number(value);
    case "boolean":
      return Boolean(value);
    case "json":
    case "jsonb":
      return canonicalJson(value);
    case "ARRAY":
      return canonicalJson(value);
    case "timestamp with time zone":
      return new Date(value).toISOString();
    case "timestamp without time zone":
      return String(value).replace(" ", "T");
    case "date":
      return String(value).slice(0, 10);
    default:
      return String(value);
  }
}

function normalizeRow(row, table) {
  const normalized = {};
  for (const [column, value] of Object.entries(row)) {
    normalized[column] = normalizeValue(
      value,
      columnTypes[`${table}.${column}`] ?? "text",
    );
  }
  return JSON.stringify(normalized);
}

// Row counts and full content comparison
{
  console.log("\nrow counts and content (source -> neon):");
  for (const table of tableNames) {
    const sourceRows = await supabaseQuery(`SELECT * FROM public."${table}"`);
    const targetRows = await neonQuery(`SELECT * FROM public."${table}"`);
    const sc = sourceRows.length;
    const tc = targetRows.length;

    const sourceSet = sourceRows.map((r) => normalizeRow(r, table)).sort();
    const targetSet = targetRows.map((r) => normalizeRow(r, table)).sort();
    const same =
      sourceSet.length === targetSet.length &&
      sourceSet.every((row, index) => row === targetSet[index]);

    console.log(
      `  ${table.padEnd(24)} ${sc} -> ${tc}${same ? "  content OK" : "  <-- CONTENT MISMATCH"}`,
    );
    if (sc !== tc) diffs.push(`row count differs for ${table}: ${sc} -> ${tc}`);
    if (!same) diffs.push(`row content differs for ${table}`);
  }
}

console.log(`\nschema/data differences: ${diffs.length}`);
for (const diff of diffs) console.log(`  - ${diff}`);
process.exitCode = diffs.length === 0 ? 0 : 1;
