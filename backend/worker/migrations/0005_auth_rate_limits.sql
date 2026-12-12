-- Durable per-mobile authentication throttling.
-- One row is retained per HMAC-derived mobile key; no raw phone numbers are stored.
CREATE TABLE IF NOT EXISTS auth_rate_limits (
  rate_key TEXT PRIMARY KEY,
  attempts INTEGER NOT NULL DEFAULT 0,
  window_started_at INTEGER NOT NULL
);
