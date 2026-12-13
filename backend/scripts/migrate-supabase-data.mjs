import { readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import pg from "pg";

const here = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(here, "..", "..");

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
const supabaseUrl = supabaseEnv.EXPO_PUBLIC_SUPABASE_URL;
if (!token || !supabaseUrl) {
  throw new Error("Missing SUPABASE_ACCESS_TOKEN / EXPO_PUBLIC_SUPABASE_URL in mobile-app/.env");
}
const ref = /https:\/\/([^.]+)\.supabase\.co/.exec(supabaseUrl)?.[1];
if (!ref) throw new Error(`Cannot parse project ref from ${supabaseUrl}`);

const neonUrl = process.env.DATABASE_URL_UNPOOLED;
if (!neonUrl) {
  throw new Error("DATABASE_URL_UNPOOLED is not set. Run with --env-file=.env.local.");
}

/** Run SQL against Supabase through the Management API. */
async function supabaseQuery(sql, attempt = 1) {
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
    if (attempt < 4) {
      await new Promise((resolve) => setTimeout(resolve, 500 * attempt));
      return supabaseQuery(sql, attempt + 1);
    }
    throw error;
  }
}

// Parent tables first so foreign keys always have their targets.
const tables = [
  "universities",
  "users",
  "rides",
  "chats",
  "ride_participants",
  "join_requests",
  "messages",
  "notifications",
  "ratings",
  "blocked_users",
  "notification_preferences",
  "push_tokens",
  "ride_verifications",
  "ride_alerts",
  "ride_history",
  "saved_filters",
  "waitlist",
];

function quoteIdent(name) {
  return `"${name.replace(/"/g, '""')}"`;
}

function toSqlValue(value) {
  if (value !== null && typeof value === "object") return JSON.stringify(value);
  return value;
}

const client = new pg.Client({ connectionString: neonUrl });
await client.connect();

const sourceCounts = {};
const targetCounts = {};

try {
  await client.query("BEGIN");

  // These triggers create chats/notifications on import; the exported data
  // already contains those rows, so keep them from firing during the copy.
  await client.query("ALTER TABLE public.join_requests DISABLE TRIGGER USER");
  await client.query("ALTER TABLE public.ratings DISABLE TRIGGER USER");

  for (const table of tables) {
    const rows = await supabaseQuery(`SELECT * FROM public.${quoteIdent(table)}`);
    const sourceRows = Array.isArray(rows) ? rows : rows?.result ?? [];
    sourceCounts[table] = sourceRows.length;

    const existing = await client.query(
      `SELECT count(*)::int AS count FROM public.${quoteIdent(table)}`,
    );
    if (existing.rows[0].count !== 0) {
      throw new Error(
        `public.${table} already has ${existing.rows[0].count} rows; refusing to duplicate data.`,
      );
    }

    if (sourceRows.length === 0) {
      targetCounts[table] = 0;
      console.log(`skip    ${table.padEnd(24)} 0 rows`);
      continue;
    }

    const columns = Object.keys(sourceRows[0]);
    const columnList = columns.map(quoteIdent).join(", ");

    for (let offset = 0; offset < sourceRows.length; offset += 100) {
      const batch = sourceRows.slice(offset, offset + 100);
      const params = [];
      const valuesSql = batch
        .map((row, rowIndex) => {
          const placeholders = columns.map((column, columnIndex) => {
            params.push(toSqlValue(row[column]));
            return `$${rowIndex * columns.length + columnIndex + 1}`;
          });
          return `(${placeholders.join(", ")})`;
        })
        .join(", ");

      await client.query(
        `INSERT INTO public.${quoteIdent(table)} (${columnList}) VALUES ${valuesSql}`,
        params,
      );
    }

    const inserted = await client.query(
      `SELECT count(*)::int AS count FROM public.${quoteIdent(table)}`,
    );
    targetCounts[table] = inserted.rows[0].count;
    console.log(
      `copied  ${table.padEnd(24)} ${sourceRows.length} -> ${inserted.rows[0].count}`,
    );
  }

  await client.query("ALTER TABLE public.join_requests ENABLE TRIGGER USER");
  await client.query("ALTER TABLE public.ratings ENABLE TRIGGER USER");
  await client.query("COMMIT");
} catch (error) {
  await client.query("ROLLBACK");
  throw error;
} finally {
  await client.end();
}

let total = 0;
for (const table of tables) {
  if (sourceCounts[table] !== targetCounts[table]) {
    throw new Error(
      `Count mismatch for ${table}: source=${sourceCounts[table]} target=${targetCounts[table]}`,
    );
  }
  total += targetCounts[table];
}

console.log(`\nAll ${tables.length} tables match; ${total} rows migrated.`);
