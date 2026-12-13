import { Pool } from "pg";
import { attachDatabasePool } from "@vercel/functions";

/**
 * Server-only Postgres pool for Neon.
 *
 * Uses the pooled `DATABASE_URL` (PgBouncer) for application traffic. On Vercel
 * Fluid compute, `attachDatabasePool` releases idle clients before the function
 * suspends. The pool is cached on `globalThis` so dev HMR does not leak pools.
 */
const globalForPg = globalThis as unknown as { __neonPool?: Pool };

export function getPool(): Pool {
  if (globalForPg.__neonPool) {
    return globalForPg.__neonPool;
  }

  const connectionString = process.env.DATABASE_URL;
  if (!connectionString) {
    throw new Error("DATABASE_URL is not set");
  }

  const pool = new Pool({
    connectionString,
    max: 5,
    idleTimeoutMillis: 30_000,
    connectionTimeoutMillis: 10_000,
    // Some networks silently drop idle TLS sockets. Probes keep the mapping
    // alive so a checked-out client is not already dead when a query starts.
    keepAlive: true,
    keepAliveInitialDelayMillis: 1_000,
  });

  attachDatabasePool(pool);
  globalForPg.__neonPool = pool;
  return pool;
}
