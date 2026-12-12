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

## Important rollout status

The Worker endpoints and migration are present on the feature branch. The Flutter client still needs the recovery-key generation/display flow, AES-GCM encryption, database export/import, and restore confirmation before this feature can be used end-to-end. Do not deploy this as a completed backup feature yet.

The older `POST /sync/batch` inbox remains a separate protocol-v1 path and currently stores submitted mutation payload JSON. Do not send customer PII through that legacy endpoint. It must be replaced by encrypted snapshot sync or upgraded to encrypted operation envelopes before production use.
