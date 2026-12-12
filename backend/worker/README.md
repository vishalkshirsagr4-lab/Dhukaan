# Dhukaan Cloud API (Cloudflare Workers + Turso)

This Worker provides merchant registration/login, signed bearer tokens, a Turso connectivity health check, a protocol-v1 mutation inbox, legacy backup detection, and merchant-scoped encrypted snapshot storage.

## Endpoints

- `GET /health`: runs `SELECT 1` using the configured Turso URL and auth token. A successful response with `database: true` confirms the Worker can query Turso.
- `POST /auth/register` and `POST /auth/login`: merchant account authentication.
- `GET /me`: returns the authenticated merchant identity.
- `POST /sync/batch`: stores mutation payload JSON and idempotency receipts. This is currently an inbox, not a bidirectional replication engine; payload JSON is not end-to-end encrypted.
- `GET /backup`: checks/reads a legacy plaintext backup for migration awareness. New plaintext writes are disabled.
- `POST /backup/snapshot` and `GET /backup/snapshot`: store and retrieve encrypted snapshot envelopes. Encryption and decryption happen on the Flutter client; the Worker stores ciphertext, nonce and format version.

## Migrations

Run from this directory after setting `TURSO_DATABASE_URL` and `TURSO_AUTH_TOKEN` in the local environment:

```powershell
npm install
npm run db:migrate
```

The migration script applies the three SQL files under `migrations/`. The statements use `IF NOT EXISTS` so they can be safely re-run for these schema creations.

## Health verification

After deployment, request:

`https://dhukaan-api.vishalkshirsagr4.workers.dev/health`

Expected successful fields include `ok: true` and `database: true`. This is a connectivity check only; separately test authentication and encrypted backup upload/restore.

## Security and rollout notes

- Never commit Turso credentials or the JWT signing secret.
- The `/sync/batch` mutation inbox currently persists submitted JSON payloads. Do not send real customer personal information through it until a privacy-preserving sync protocol is implemented.
- The encrypted snapshot API stores ciphertext only. The recovery key must remain with the user and must never be sent to this Worker.
- Legacy plaintext backups are read-only through this API; they are not automatically restored or migrated.
- Local SQLite data is not encrypted at rest.
- Authentication currently lacks email verification, password reset, MFA, refresh-token rotation and production-grade rate limiting. Complete these controls before a public production launch.
