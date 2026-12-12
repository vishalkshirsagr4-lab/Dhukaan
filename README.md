# Dhukaan

**Offline-first merchant credit ledger and inventory app.**

Dhukaan is an Android-first Flutter application for neighborhood retailers. Its required MVP is defined by HackIgnite 1.0 problem statement PS05: offline customer credit, cash payments, inventory-linked billing, deterministic synchronization, payment reminders, financial summaries, and a complete audit history.

## Implemented in the current feature branch

- Flutter Material 3 dashboard, customer list/search and Khata entries
- SQLite v2 schema with a non-destructive migration from the original v1 database
- Products, stock movements, sales, sale items, payments, reminders and sync queue tables
- Atomic local checkout: validates all stock, creates the bill, deducts inventory and records customer credit/payment in one SQLite transaction
- Product creation, opening stock, stock adjustments and low-stock thresholds
- Integer-paise money storage and database constraints
- Customer and ledger mutations now enter a durable UUID-based sync outbox
- Audit before/after JSON fields and event capture for customers, ledger, sales, payments and stock changes
- Daily financial summary queries and shareable payment reminder drafts
- Turso/libSQL Cloudflare Worker with merchant-scoped JWT validation, idempotent mutation journal and ordered pull cursor
- Android CI workflow for analyze, tests, APK artifact and tag-based GitHub Releases

## Important remaining integration work

This branch is an implementation milestone, not a production-complete multi-device system. Before calling all PS05 acceptance criteria complete:

- Configure a real merchant authentication/short-lived JWT issuer and deploy the Worker with Turso secrets
- Wire the app's sign-in/token provider and connectivity listener to `SyncService`
- Apply downloaded remote events to local domain projections using explicit, tested conflict rules; currently they are safely retained in `remote_events` and are not blindly applied
- Add full customer-credit checkout UI, searchable audit-history UI, and configurable local notifications for low stock/reminders
- Add integration tests for airplane mode, force-stop/restart, duplicate packet replay, two-device stock edits and conflict resolution
- Verify Android build and install on a physical device before the hackathon demo

The sync API uses an append-only event journal. Unique (merchant_id, mutation_id) keys make retries idempotent; a server sequence gives deterministic event ordering. Do not claim multi-device conflict resolution until the client projection/merge rules and tests are complete.

## Run locally on Android

1. Install Flutter SDK and Android Studio.
2. Generate the Android platform runner from the project root:
   `flutter create --platforms=android --org in.dhukaan .`
3. Run:
   `flutter pub get`
   `flutter analyze`
   `flutter test`
   `flutter run`

## Database direction

- Local device database: SQLite via `sqflite` (offline source of truth for local work).
- Cloud database: Turso/libSQL.
- A backend API must mediate cloud access and keep Turso credentials server-side.
- Synchronization must use stable UUID mutation IDs, server-side uniqueness, safe retries, and an explicit conflict policy.

Current local tables: `customers`, `ledger_entries`, `audit_log`.

Money is stored as integer paise. Ledger entries are append-only; corrections should be represented by new reversing entries with an audit trail.

## Download and install the Android APK

GitHub Actions builds and tests the Android APK. On a branch or pull-request run, open the repository's **Actions** tab, select the latest **Dhukaan Android CI** run, and download the `dhukaan-android-apk` artifact.

For a permanent, easy-to-share download:

1. Create and push a version tag, for example: `git tag v0.1.0`
2. Push the tag: `git push origin v0.1.0`
3. Wait for **Dhukaan Android CI** to finish.
4. Open the repository's **Releases** page and download `app-release.apk`.
5. On the Android device, open the downloaded APK and approve the system's install prompt if asked.

The current workflow creates a CI release build for testing. It is not configured with a private Play Store signing key; configure a protected release keystore before publishing through Google Play. Android may show a confirmation before installing an APK downloaded from outside the Play Store.

## CI

Workflow: `.github/workflows/android.yml`

- Runs Flutter analyze and tests.
- Generates the Android platform runner on the GitHub-hosted build machine (the generated platform folder is not committed in this starter).
- Builds `app-release.apk` and uploads it as a 14-day workflow artifact.
- When a `v*` tag is pushed, attaches the APK to a GitHub Release.

## Branches

- `main`: project baseline
- `android-mvp`: Android-first implementation
- `feat/ps05-offline-sync-and-apk-release`: PS05 implementation work and Android APK CI
