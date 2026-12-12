PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS merchants (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  email TEXT NOT NULL COLLATE NOCASE UNIQUE,
  password_salt TEXT NOT NULL,
  password_hash TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS merchant_mutations (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  merchant_id INTEGER NOT NULL REFERENCES merchants(id) ON DELETE CASCADE,
  operation_id TEXT NOT NULL,
  entity_type TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  operation TEXT NOT NULL,
  payload_json TEXT NOT NULL,
  client_created_at TEXT NOT NULL,
  received_at TEXT NOT NULL,
  UNIQUE(merchant_id, operation_id)
);

CREATE TABLE IF NOT EXISTS mutation_receipts (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  merchant_id INTEGER NOT NULL REFERENCES merchants(id) ON DELETE CASCADE,
  operation_id TEXT NOT NULL,
  mutation_id INTEGER NOT NULL REFERENCES merchant_mutations(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  UNIQUE(merchant_id, operation_id)
);

CREATE INDEX IF NOT EXISTS idx_mutations_merchant_received
  ON merchant_mutations(merchant_id, received_at);
