# Dhukaan REST API (Node.js + MongoDB)

The API keeps the existing mobile authentication, signed bearer tokens, opt-in readable business-data sync, opt-in DeepSeek transcript cleanup, and encrypted snapshot routes. It runs as a long-lived Node.js service and connects to MongoDB Atlas using the official MongoDB driver.

## Run locally

Use Node.js 20.19 or newer. From `backend`, create and edit the ignored local environment file:

```powershell
Copy-Item api\.env.example api\.env
npm install
npm start
```

The API loads `api\.env` locally when it exists. Hosted services can inject environment variables directly; a missing `.env` file will not prevent startup.

Set `MONGODB_DATABASE` to override the default `dhukaan` database. `MONGODB_STORE_READABLE_DATA=true` enables the plaintext `/sync/snapshot` route; it is disabled by default and the client also requires the user's explicit consent. `DEEPSEEK_API_KEY` is optional and is only needed for `/ai/assist`. Never put credentials in source control or chat.

Run `npm start` once from `backend`; leave that terminal running while the app uses the API. The service listens on `0.0.0.0:$PORT`. If startup reports `EADDRINUSE`, a process is already listening on that port; check `/health` instead of starting another copy. Configure your Node host with `npm start`, `MONGODB_URI`, `JWT_SECRET`, and `PORT`. The API creates its required unique indexes at startup; MongoDB Atlas supports the transaction used by `/sync/batch`.

The Android emulator build defaults to `http://10.0.2.2:3000` for local development. Use `DHUKAAN_API_BASE_URL` to point the app to your HTTPS deployment in production.

## Host from GitHub with Render

GitHub Actions runs temporary CI jobs; it cannot host this API continuously. To host it from this repository, create a Render **Web Service** connected to the repository and configure:

- Branch: `main`
- Root directory: `backend`
- Build command: `npm ci`
- Start command: `npm start`
- Health check path: `/health`
- Environment variables: `MONGODB_URI` (Atlas URI), `MONGODB_DATABASE` (`dhukaan`), and `JWT_SECRET` (random secret of at least 32 characters). Keep `MONGODB_STORE_READABLE_DATA` unset or set it to `false` unless readable-data sync is intentionally enabled.

Render supplies `PORT`; do not hard-code it. The API binds to `0.0.0.0` and `/health` verifies MongoDB connectivity. After deployment, test `https://<service-name>.onrender.com/health`; expect `"ok": true` and `"database": true`. Use that HTTPS URL when building the Flutter app:

```powershell
flutter build apk --release --dart-define=DHUKAAN_API_BASE_URL=https://<service-name>.onrender.com
```

Render's free web service spins down after 15 minutes without traffic and usually needs about a minute to wake on the next request. It can remain deployed during a two-day demo, but it is not continuously warm; choose a paid instance if uninterrupted availability is required. Render deploys new commits from the connected branch automatically.

For a USB-connected physical Android device, use ADB reverse forwarding and build/run with the phone-local loopback URL (the emulator address does not work on a physical phone):

```powershell
adb reverse tcp:3000 tcp:3000
flutter run --dart-define=DHUKAAN_API_BASE_URL=http://127.0.0.1:3000
```

## Endpoints

- `GET /health`: runs a MongoDB ping; success includes `ok: true` and `database: true`.
- `POST /auth/register` and `POST /auth/login`: mobile/password authentication; attempts are rate limited to five per mobile per 15-minute window.
- `GET /me`: authenticated merchant identity.
- `POST /ai/assist`: authenticated, opt-in transcript cleanup through `DEEPSEEK_API_KEY`.
- `POST /sync/batch`: stores mutation payloads and idempotency receipts in one MongoDB transaction. This is an inbox, not a bidirectional replication engine; payload JSON is not end-to-end encrypted.
- `POST /sync/snapshot`: transactionally replaces the authenticated merchant's `customers`, `ledger_entries`, `products`, `stock_movements`, `bills`, `bill_items`, `audit_log`, and `voice_notes` collections. It requires `MONGODB_STORE_READABLE_DATA=true` and an in-app opt-in; documents include `merchant_id` and are stored as readable plaintext.
- `GET /backup`: legacy plaintext backup lookup. `PUT /backup` remains disabled.
- `POST /backup/snapshot` and `GET /backup/snapshot`: persist merchant-scoped encrypted snapshot envelopes; the recovery key stays on the client.

## Test

```powershell
npm test
```

The route tests use an isolated in-memory store and do not require live MongoDB credentials. To verify the real connection, set `MONGODB_URI` and request `/health`.

## Rollout notes

- Set `DHUKAAN_API_BASE_URL` when building the Flutter app to the deployed Node API URL. Do not use the former `workers.dev` URL.
- Existing Turso data is not copied automatically. Export/import existing accounts and backups before retiring that database; keep its credentials private.
- `/sync/snapshot` stores customer and shop data in plaintext. Restrict Atlas users/network access and do not enable the server flag without user consent.
- Existing Turso data is not automatically transferred. Export/import it before decommissioning the old database.
- Account recovery, MFA, refresh-token rotation, and phone ownership verification are not implemented. Rate limiting is a baseline abuse control, not complete production protection.
- Local SQLite data is not encrypted at rest.
