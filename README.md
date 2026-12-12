# Dhukaan

**Offline-first merchant credit ledger, inventory and billing app (Flutter).**

Android-first Flutter app with SQLite local persistence. Core customer, Khata, inventory, billing, reports, reminders, audit and sync screens are available on `main`.

## Implemented in the Flutter client

- Customer create/search and Khata credit/payment entries (stored as integer paise).
- SQLite local database and schema migration, so saved records remain available after app restart and without internet.
- Product catalogue, opening stock, stock adjustment reasons and low-stock thresholds.
- Bill creation with multiple products, partial/full payment and customer credit.
- Bill, stock deduction, ledger credit, audit and outbox event committed in one local SQLite transaction.
- Duplicate product lines are aggregated before stock validation.
- Daily and monthly bill sales/cash summaries and low-stock reports.
- Editable payment reminder drafts and offline activity history.
- Sync endpoint configuration, outbox batch client, operation IDs, acknowledgement/retry handling and conflict capture. User can choose to retry the local mutation after reviewing a conflict.
- Responsive navigation for narrow and wide layouts.

## Important sync limitation

This repository currently contains the Flutter sync client and API contract only. A compatible authenticated server is still required. The server must enforce a unique operation ID in the same transaction as each mutation, implement version checks and return accepted/conflict operation IDs. Until that backend is deployed and configured, do not claim end-to-end cloud sync, server-side idempotency or automatic multi-device conflict resolution.

See [docs/SYNC_API_CONTRACT.md](docs/SYNC_API_CONTRACT.md) for the protocol and mandatory server guarantees.

## Run and verify

```bash
flutter pub get
flutter analyze
flutter test
flutter run
```

GitHub Actions runs Flutter analysis and tests on pushes to `main` and pull requests.

## Data notes

- Local database: `dhukaan.db`.
- Monetary values are stored as integer paise.
- Customer balance is derived from append-only ledger entries, not stored as a mutable balance field.
- Customer phone numbers are currently stored as plain text in local SQLite. The API authenticates merchant sessions, but local database encryption and field-level privacy protections are not yet implemented. Avoid storing sensitive customer details until those protections are added.
- Android platform runner should be built and tested using the target Flutter SDK before producing a release APK.

## Branch policy

Active implementation target: `main`.
