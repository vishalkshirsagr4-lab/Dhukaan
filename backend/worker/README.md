# Dhukaan Cloud API (Cloudflare Workers + Turso)

This Worker provides merchant registration/login, signed bearer tokens, health checks, and the protocol-v1 batch mutation inbox. The Flutter app continues to save business records locally first.

## 1. Create the Turso database

Install the Turso CLI and sign in on your own computer:

```bash
turso auth login
turso db create dhukaan-prod
turso db show dhukaan-prod --url
turso db tokens create dhukaan-prod
```

Keep the database URL and token private. Do not commit them or send them in chat.

## 2. Configure Worker secrets

From this directory:

```bash
npm install
npx wrangler secret put TURSO_DATABASE_URL
npx wrangler secret put TURSO_AUTH_TOKEN
npx wrangler secret put JWT_SECRET
```

Paste each value only into the local terminal prompt. Generate a long random JWT secret locally (for example with PowerShell: `[Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(48))`).

For local development, copy `.dev.vars.example` to `.dev.vars` and fill it locally. The real file is ignored by Git.

## 3. Apply the database schema

```bash
turso db shell dhukaan-prod < migrations/0001_initial.sql
```

## 4. Run and deploy

```bash
npm run dev
npm run deploy
```

Copy the deployed Worker URL, for example `https://dhukaan-api.<your-subdomain>.workers.dev`. Check `GET /health`.

## 5. Connect the Flutter app

In Dhukaan open **Sync** and set the Worker base URL (no trailing path), then save it. Sign in/register using the authentication panel in Sync. The app stores the session token using Android secure storage and sends it as a Bearer token for `POST /sync/batch`.

## API

- `POST /auth/register` — JSON `{ "email": "...", "password": "at least 10 characters" }`
- `POST /auth/login` — same JSON shape; returns a signed 30-day bearer token.
- `GET /me` — authenticated merchant identity.
- `POST /sync/batch` — authenticated protocol-v1 batch, max 50 operations.
- `GET /health` — deployment check.

## Important data-scope note

The current Worker safely authenticates each merchant and stores each mutation in a merchant-scoped, durable inbox with a unique idempotency receipt. It does **not yet materialize customers, ledger balances, inventory, bills, or stock movements into queryable cloud business tables**, and it does not yet implement version-based conflict merging or download/snapshot sync. This is a secure first backend connection milestone, not a claim of complete multi-device replication. Do not use it as the only copy of business data; keep local backups until the next sync milestone is implemented and tested.
