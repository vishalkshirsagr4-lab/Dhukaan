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
];

try {
  for (const file of migrations) {
    const sql = readFileSync(new URL("../" + file, import.meta.url), "utf8");
    await client.executeMultiple(sql);
    console.log(`Applied ${file}`);
  }
  console.log("Dhukaan Turso migrations completed.");
} catch (error) {
  console.error("Migration failed:", error.message);
  process.exitCode = 1;
} finally {
  client.close();
}
