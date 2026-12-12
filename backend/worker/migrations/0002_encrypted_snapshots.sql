-- Encrypted, merchant-scoped whole-database snapshots.
-- The API stores ciphertext only; encryption/decryption must happen on the client.
CREATE TABLE IF NOT EXISTS merchant_snapshots (
  merchant_id INTEGER PRIMARY KEY REFERENCES merchants(id) ON DELETE CASCADE,
  format_version INTEGER NOT NULL CHECK(format_version = 1),
  ciphertext TEXT NOT NULL,
  nonce TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
