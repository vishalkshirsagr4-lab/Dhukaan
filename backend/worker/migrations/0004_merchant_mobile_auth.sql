-- Add required merchant identity fields while preserving existing account IDs,
-- mutation history, backup rows, and all existing password hashes.
ALTER TABLE merchants ADD COLUMN name TEXT NOT NULL DEFAULT '';
ALTER TABLE merchants ADD COLUMN mobile TEXT;
ALTER TABLE merchants ADD COLUMN has_email INTEGER NOT NULL DEFAULT 1 CHECK(has_email IN (0,1));

UPDATE merchants
SET name = CASE
  WHEN instr(email, '@') > 1 THEN substr(email, 1, instr(email, '@') - 1)
  ELSE 'Merchant'
END
WHERE name = '';

CREATE UNIQUE INDEX IF NOT EXISTS idx_merchants_mobile
ON merchants(mobile)
WHERE mobile IS NOT NULL;
