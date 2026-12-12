# Dhukaan

**Offline-first merchant credit ledger, inventory and billing app built with Flutter.**

## Technology

- Flutter / Dart with Material 3
- SQLite via sqflite for local-first business records
- Cloudflare Workers for the authenticated REST API
- Turso / libSQL for merchant accounts, mutation receipts and encrypted backup snapshots
- Flutter Secure Storage for device access and backup recovery keys
- GitHub Actions for analysis, tests and Android APK builds

## Current data architecture

Dhukaan writes merchant operations to the on-device SQLite database. This allows core workflows to work without a network connection.

The Cloudflare Worker exposes:
- Merchant registration with full name, mobile number and password; login with mobile number and password (no OTP or email required).
- A `/health` endpoint that executes `SELECT 1` against Turso.
- A protocol-v1 `/sync/batch` mutation inbox with idempotency receipts.
- Merchant-scoped encrypted snapshot upload and download at `/backup/snapshot`.
- Read-only access to legacy plaintext backups at `/backup`; new plaintext backup writes are disabled.

**Important sync limitation:** the current `/sync/batch` endpoint stores submitted mutation JSON in Turso and acknowledges accepted operation IDs. It is not yet a full bidirectional replication engine and does not apply those mutations to a normalized cloud copy of customers, products, bills or ledger entries. Do not describe a successful batch acknowledgement as complete multi-device synchronization. The payloads in this endpoint are not end-to-end encrypted; do not send real customer personal information through it until the sync design is upgraded.

## Encrypted cloud backup

The Flutter client can export the local business database, encrypt the snapshot with AES-256-GCM on the device, and upload ciphertext to the merchant-scoped `/backup/snapshot` endpoint. The recovery key is generated and stored on the device; it is not sent to the Worker.

- The first encrypted backup requires the user to save and confirm the recovery key.
- Existing encrypted cloud backups are not overwritten from a device that lacks its original recovery key.
- Restore requires the recovery key and validates/decrypts the snapshot before replacing local business tables in a SQLite transaction.
- Legacy plaintext backups are detected but are not automatically restored or overwritten.
- Automatic encrypted backup is enabled only after a successful encrypted upload and while the app has the required local key and sign-in token.

A backup is confirmed only when the app reports that the server saved it. Test restore on a separate clean installation before relying on a backup for business continuity.

## Database health check

After deploying the Worker and applying migrations, open:

`https://dhukaan-api.vishalkshirsagr4.workers.dev/health`

A healthy response includes `"ok": true` and `"database": true`. This verifies that the deployed Worker can execute a simple query against Turso; it does not test registration, sync, backup upload or restore.

## Backend setup

From `backend/worker`:

```powershell
npm install
```

Apply all Turso migrations. Set credentials only in your local PowerShell session; never commit them:

```powershell
$env:TURSO_DATABASE_URL = Read-Host "Turso database URL"
$secure = Read-Host "Turso auth token" -AsSecureString
$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try {
  $env:TURSO_AUTH_TOKEN = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
  npm run db:migrate
} finally {
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
  Remove-Item Env:TURSO_DATABASE_URL -ErrorAction SilentlyContinue
  Remove-Item Env:TURSO_AUTH_TOKEN -ErrorAction SilentlyContinue
}
```

Configure Worker secrets using Wrangler's prompts:

```powershell
npx wrangler secret put TURSO_DATABASE_URL
npx wrangler secret put TURSO_AUTH_TOKEN
npx wrangler secret put JWT_SECRET
npm run deploy
```

Never paste secrets into chat or commit them to Git. After migration and deployment, verify the health endpoint above.

## Local development

```powershell
flutter pub get
flutter analyze
flutter test
flutter run --dart-define=DHUKAAN_API_BASE_URL=https://dhukaan-api.vishalkshirsagr4.workers.dev
```

Build a release APK:

```powershell
flutter build apk --release --dart-define=DHUKAAN_API_BASE_URL=https://dhukaan-api.vishalkshirsagr4.workers.dev
```

## Current limitations / production checklist

- Cloud backup is a whole-database snapshot, not row-level multi-device replication. Avoid concurrent editing of the same merchant account from multiple devices.
- The current mutation inbox stores payload JSON as received. It is not an encrypted sync transport.
- The account system currently has no self-service password reset, MFA, refresh-token rotation or phone ownership verification. The Worker applies a baseline per-mobile limit of five authentication attempts per 15-minute window; this is not a substitute for a full edge/WAF abuse-control strategy.
- The snapshot API has a request-size limit; larger shops need chunked or incremental backup support.
- Local SQLite is not encrypted at rest. Use synthetic data for demos until local data protection and device security controls are improved.
- The automated test suite must be expanded to cover SQLite migrations, transaction rollback, stock deduction, ledger calculations, API authentication and encrypted backup restore.

## Repository policy

Active branch: `main`.
