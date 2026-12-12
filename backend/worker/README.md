# Dhukaan Cloud API (Cloudflare Workers + Turso)

This Worker provides mobile-based merchant registration/login, signed bearer tokens, a Turso connectivity health check, merchant-scoped protocol-v1 cloud record push/pull, opt-in DeepSeek transcript cleanup, legacy backup detection, and merchant-scoped encrypted snapshot storage.

## Endpoints

- `GET /health`: runs `SELECT 1` using the configured Turso URL and auth token. A successful response with `database: true` confirms the Worker can query Turso.
- `POST /auth/register`: requires name, 10-digit mobile and a 10–128 character password; email is not required. Authentication attempts are limited to five per mobile number per 15-minute window.\n- `POST /auth/login`: requires registered mobile number and password.
- `GET /me`: returns the authenticated merchant identity.
- `POST /ai/assist`: authenticated, opt-in transcript cleanup through the server-side `DEEPSEEK_API_KEY` secret. Only text explicitly submitted by the user is sent to DeepSeek.\n- `POST /sync/batch`: validates and stores merchant-scoped customer, product, ledger, stock and bill records with idempotency receipts.\n- `GET /sync/pull`: downloads the authenticated merchant's saved records for local SQLite hydration. Records are tenant-isolated by the signed merchant identity; payload JSON is not end-to-end encrypted.
- `GET /backup`: checks/reads a legacy plaintext backup for migration awareness. New plaintext writes are disabled.
- `POST /backup/snapshot` and `GET /backup/snapshot`: store and retrieve encrypted snapshot envelopes. Encryption and decryption happen on the Flutter client; the Worker stores ciphertext, nonce and format version.

## Migrations

Run from this directory after setting `TURSO_DATABASE_URL` and `TURSO_AUTH_TOKEN` in the local environment:

```powershell
npm install
npm run db:migrate
```

The migration script applies all six SQL files under `migrations/` and records each completed migration in `dhukaan_schema_migrations`, so later runs skip already-applied migrations.

## Cloud sync rollout\n\nAfter applying migrations and deploying the Worker, sign in from the updated app. The app posts pending local changes to `/sync/batch`, then downloads `/sync/pull` even when the local outbox is empty. Test with a disposable merchant account first. This initial protocol is a basic last-write-wins record mirror, not full conflict resolution or encrypted transport; do not treat it as a production-grade multi-device merge system yet.\n\nDeploy the Worker from this directory with `npx wrangler deploy` after the Turso migration succeeds.\n\n## Health verification

After deployment, request:

`https://dhukaan-api.vishalkshirsagr4.workers.dev/health`

Expected successful fields include `ok: true` and `database: true`. This is a connectivity check only; separately test authentication and encrypted backup upload/restore.

## Security and rollout notes

- Never commit Turso credentials, the JWT signing secret, or the DeepSeek API key. Configure the rotated DeepSeek key as a Worker secret with `npx wrangler secret put DEEPSEEK_API_KEY` from this directory.
- The `/sync/batch` mutation inbox currently persists submitted JSON payloads. Do not send real customer personal information through it until a privacy-preserving sync protocol is implemented.
- The encrypted snapshot API stores ciphertext only. The recovery key must remain with the user and must never be sent to this Worker.
- Legacy plaintext backups are read-only through this API; they are not automatically restored or migrated.
- Local SQLite data is not encrypted at rest.
- The database retains a private placeholder email for merchants who omit email because the original `merchants.email` column is non-null. The app never displays this placeholder.\n- Phone ownership verification (OTP) is intentionally not enabled. Self-service password reset, MFA and refresh-token rotation are not implemented. The current per-mobile attempt limit is a baseline control, not complete production abuse protection.\n- Speech recognition depends on the language packs and recognition service installed on the user's device. The app must show only languages actually available on that device.
