# Dhukaan

**Offline-first merchant credit ledger, inventory and billing app built with Flutter.**

Dhukaan is an Android-first merchant app. It keeps business records in a local SQLite database so core workflows can continue without an internet connection.

## Current features

- Customer records and searchable customer list.
- Khata credit and payment entries; balances are calculated from the ledger.
- Product catalogue, stock adjustments, and low-stock thresholds.
- Billing with multiple products, partial payment, stock deduction, and optional customer credit.
- Sales summaries, payment reminder drafts, and local audit history.
- Local sync outbox with operation IDs, retry state, and conflict review UI.
- Merchant registration/login UI and secure local storage for the session token.
- Responsive navigation: navigation rail on wider screens and a compact five-item bottom bar on phones.

## Architecture

- **Flutter:** Android-first client.
- **Local database:** SQLite via sqflite; local data remains the working copy.
- **Cloud API:** Cloudflare Worker in backend/worker.
- **Cloud database:** Turso/libSQL.
- **Authentication:** Worker registration/login endpoints issue a signed bearer token. The app stores it using Android secure storage.

## Cloud setup is required

The Worker source code and Turso migration are in this repository, but they are **not automatically deployed or configured** by building the APK.

Before cloud registration/login or sync can work, an operator must:

1. Create or identify a Turso database.
2. Apply backend/worker/migrations/0001_initial.sql to that database.
3. Configure the Cloudflare Worker secrets TURSO_DATABASE_URL, TURSO_AUTH_TOKEN, and JWT_SECRET.
4. Deploy backend/worker with Wrangler.
5. Enter the deployed Worker base URL in the app's Sync screen.

See [backend/worker/README.md](backend/worker/README.md) for setup commands. Never commit real credentials or share them in chat.

## Sync scope — important limitation

The current Worker authenticates merchants and accepts batches into a merchant-scoped mutation inbox with idempotency receipts. It does **not** yet convert those queued mutations into queryable cloud customer, ledger, inventory, bill, or stock tables. It also does not provide downloading/snapshot sync to a second device or full version-based conflict resolution.

Therefore:
- Local SQLite remains the source of truth.
- A successful batch acknowledgement is not proof that a second device can see the business records.
- Do not rely on the cloud inbox as a complete backup.
- Keep independent local backups and test with sample data until full replication is implemented.

## Privacy and production readiness

Customer phone numbers are currently stored as plain text in local SQLite. Database encryption, field-level protection, account recovery, email verification, production rate limiting, and complete multi-device sync still need work. Use sample data during development; do not treat this build as production-ready for sensitive merchant/customer records.

## Development

```bash
flutter pub get
flutter analyze
flutter test
flutter run
```

From backend/worker:

```bash
npm install
npm run dev
npm run deploy
```

GitHub Actions runs Flutter analysis, tests, and an Android debug APK build on pushes to main. The APK is uploaded as a workflow artifact; it is not automatically installed on a physical device.

## Branch policy

Active implementation branch: main.


## App-side cloud configuration

The merchant-facing **Backup & sync** screen does not ask shop owners for a Cloudflare Worker URL or database settings. Configure the API base URL at build time after the Worker has been deployed:

```powershell
flutter build apk --release --dart-define=DHUKAAN_API_BASE_URL=https://YOUR-WORKER-URL.workers.dev
```

For a local debug build:

```powershell
flutter run --dart-define=DHUKAAN_API_BASE_URL=https://YOUR-WORKER-URL.workers.dev
```

Replace the example host with the actual deployed Worker URL. Never put Turso credentials, JWT secrets, or database tokens in Flutter code or `--dart-define`; those remain server-side Worker secrets. If the API URL is not supplied, Dhukaan stays usable in local/offline mode and clearly reports that cloud backup is not enabled in that build.

This configuration removes infrastructure setup from the shop owner's workflow; it does not provision Cloudflare or Turso automatically. The API must first be deployed and tested by the project owner. Current server-side sync is still a mutation inbox, not full restore or multi-device replication.
