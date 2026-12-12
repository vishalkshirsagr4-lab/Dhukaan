# Encrypted backup snapshot API

This is the server half of Dhukaan's end-to-end encrypted backup protocol.

## Storage model

- `POST /backup/snapshot` stores one snapshot per authenticated merchant.
- `GET /backup/snapshot` returns that merchant's latest snapshot.
- The Worker validates the envelope shape and merchant identity, but does not decrypt it.
- The database stores `ciphertext` `nonce` and format version only. Encryption keys must never be sent to the Worker.
- Snapshots are isolated by the authenticated merchant ID. A caller cannot select another merchant ID.

## Upload request

```json
{
  "format_version": 1,
  "nonce": "base64url-encoded-12-byte-nonce",
  "ciphertext": "base64url-encoded-AES-GCM-ciphertext-and-tag"
}
```

Send with `Authorization: Bearer <token>` over HTTPS. The client must use a fresh random 96-bit nonce for every AES-GCM encryption with the same recovery key. The recovery key is generated on the client and is never uploaded or stored by the Worker.

## Download response

```json
{
  "snapshot": {
    "format_version": 1,
    "nonce": "...",
    "ciphertext": "...",
    "updated_at": "..."
  }
}
```

A missing snapshot is returned as `{"snapshot":null}`. A client must authenticate, decrypt, validate the complete snapshot, and only then offer a restore. Never partially overwrite local tables when decryption or validation fails.

## Legacy plaintext backup transition

- `GET /backup` remains available only so updated clients can detect an older plaintext backup and leave it untouched for a deliberate migration decision.
- `PUT /backup` now returns HTTP 410 and does not accept new plaintext snapshots.
- The Flutter app uses the encrypted snapshot service for startup checks, manual backup, restore, and safe periodic backups.
- A first encrypted backup requires the user to save and confirm the recovery key. The key is stored in device secure storage and is never sent to the Worker.
- Existing plaintext backups are not automatically restored, overwritten, or deleted. The user can create a separate encrypted snapshot from the local database.

## Important security limitation

The separate `POST /sync/batch` endpoint still stores mutation payload JSON in Turso. The current app's Backup & Sync screen does not call that endpoint, but the endpoint is not an end-to-end encrypted sync protocol. Do not send customer or other sensitive business data through it until it is redesigned to use encrypted operation envelopes.
