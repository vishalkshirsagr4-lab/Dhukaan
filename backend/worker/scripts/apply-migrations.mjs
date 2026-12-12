import { createClient } from "@libsql/client";
import { readFileSync } from "node:fs";

const url = process.env.TURSO_DATABASE_URL;
const authToken = process.env.TURSO_AUTH_TOKEN;

if (!url || !authToken) {
  throw new Error("Set TURSO_DATABASE_URL and TURSO_AUTH_TOKEN in your local environment.");
}

const client = createClient({ url, authToken });
const migrations = [
  "migrations/0001_initial.sql",
  "migrations/0002_merchant_backups.sql",
  "migrations/0003_encrypted_snapshots.sql",
  "migrations/0004_merchant_mobile_auth.sql",
  "migrations/0005_auth_rate_limits.sql",
  "migrations/0006_merchant_sync_records.sql",
];

try {
  await client.executeMultiple(`
    CREATE TABLE IF NOT EXISTS dhukaan_schema_migrations (
      name TEXT PRIMARY KEY,
      applied_at TEXT NOT NULL
    );
  `);

  for (const file of migrations) {
    const existing = await client.execute({
      sql: "SELECT name FROM dhukaan_schema_migrations WHERE name = ?",
      args: [file],
    });
    if (existing.rows.length > 0) {
      console.log(`Skipped already applied ${file}`);
      continue;
    }

    const sql = readFileSync(new URL("../" + file, import.meta.url), "utf8");
    await client.executeMultiple(sql);
    await client.execute({
      sql: "INSERT INTO dhukaan_schema_migrations(name, applied_at) VALUES(?, ?)",
      args: [file, new Date().toISOString()],
    });
    console.log(`Applied ${file}`);
  }
  console.log("Dhukaan Turso migrations completed.");
} catch (error) {
  console.error("Migration failed:", error.message);
  process.exitCode = 1;
} finally {
  client.close();
}
