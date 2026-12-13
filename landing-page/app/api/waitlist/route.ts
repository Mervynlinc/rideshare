import { getPool } from "@/lib/db";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

const MAX_NAME = 120;
const MAX_EMAIL = 254;
const MAX_UNIVERSITY = 120;
const MAX_EXCITED = 500;
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

async function getCount(): Promise<number> {
  const { rows } = await getPool().query<{ count: number }>(
    "SELECT count(*)::int AS count FROM waitlist",
  );
  return rows[0]?.count ?? 0;
}

function optionalString(value: unknown, max: number): string | null {
  if (typeof value !== "string") return null;
  const trimmed = value.trim().slice(0, max);
  return trimmed.length > 0 ? trimmed : null;
}

export async function GET() {
  try {
    return Response.json({ count: await getCount() });
  } catch (error) {
    console.error("Failed to read waitlist count:", error);
    return Response.json({ error: "database_unavailable" }, { status: 500 });
  }
}

export async function POST(request: Request) {
  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return Response.json({ error: "invalid_json" }, { status: 400 });
  }

  if (typeof body !== "object" || body === null) {
    return Response.json({ error: "invalid_body" }, { status: 400 });
  }

  const input = body as Record<string, unknown>;
  const name = optionalString(input.name, MAX_NAME);
  const email = optionalString(input.email, MAX_EMAIL)?.toLowerCase() ?? null;
  const university = optionalString(input.university, MAX_UNIVERSITY);
  const excitedAbout = optionalString(input.excited_about, MAX_EXCITED);
  const consent = input.consent === true;

  if (!name) {
    return Response.json({ error: "name_required" }, { status: 400 });
  }
  if (!email || !EMAIL_RE.test(email)) {
    return Response.json({ error: "invalid_email" }, { status: 400 });
  }

  try {
    const { rows } = await getPool().query<{ id: string }>(
      `INSERT INTO waitlist (name, email, university, excited_about, consent)
       VALUES ($1, $2, $3, $4, $5)
       ON CONFLICT (email) DO NOTHING
       RETURNING id`,
      [name, email, university, excitedAbout, consent],
    );

    if (rows.length === 0) {
      return Response.json({ error: "duplicate_email" }, { status: 409 });
    }

    return Response.json({ ok: true, count: await getCount() }, { status: 201 });
  } catch (error) {
    console.error("Failed to join waitlist:", error);
    return Response.json({ error: "database_unavailable" }, { status: 500 });
  }
}
