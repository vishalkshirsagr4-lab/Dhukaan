# Dhukaan Turso sync backend

This Worker stores a merchant-scoped, append-only mutation journal in Turso.
It is the cloud sync transport, not a replacement for the on-device SQLite
database. The device continues to record sales and payments while offline.

## Configure

1. Create a Turso database and apply `schema.sql`.
2. From this directory run `npm install`.
3. Set secrets (never commit these values):

   ```sh
   npx wrangler secret put TURSO_DATABASE_URL
   npx wrangler secret put TURSO_AUTH_TOKEN
   npx wrangler secret put MERCHANT_JWT_SECRET
   ```

4. Deploy with `npm run deploy`.
5. Configure your authentication service to issue short-lived HS256 JWTs:
   - `sub`: immutable merchant/account ID
   - `exp`: expiration in Unix seconds
   - sign with the same `MERCHANT_JWT_SECRET`

The mobile app must obtain a merchant-scoped short-lived access token from
your authentication flow. Do not place the Turso token or JWT signing secret
inside Flutter, GitHub, or an APK.

## API

- `GET /health` — service/configuration health.
- `POST /v1/sync/push` — accepts up to 100 mutations; unique
  (merchant_id, mutation_id) makes retries idempotent.
- `GET /v1/sync/pull?cursor=N` — returns events in deterministic server
  sequence order, scoped to the authenticated merchant.

The event journal preserves immutable financial mutations. Remote events are
downloaded into the app's `remote_events` inbox; do not blindly overwrite a
local stock count or customer balance. A full multi-device projection and
interactive conflict-resolution UI must be completed before claiming
multi-device conflict resolution is production-ready.

## Local development

```sh
npm install
npm run dev
```
