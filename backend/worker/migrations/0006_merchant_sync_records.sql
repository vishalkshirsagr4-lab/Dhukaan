-- Durable, merchant-isolated materialized records used by sync push/pull.
CREATE TABLE IF NOT EXISTS merchant_sync_records (
  merchant_id INTEGER NOT NULL REFERENCES merchants(id) ON DELETE CASCADE,
  entity_type TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  payload_json TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  PRIMARY KEY (merchant_id, entity_type, entity_id)
);
CREATE INDEX IF NOT EXISTS idx_merchant_sync_records_updated
  ON merchant_sync_records(merchant_id, updated_at);
