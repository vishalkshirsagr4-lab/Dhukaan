# Dhukaan Cloud API (Cloudflare Workers + Turso)

This Worker provides merchant registration/login, signed bearer tokens, health checks, the legacy protocol-v1 mutation inbox, and merchant-scoped encrypted snapshot storage. The snapshot endpoints store ciphertext only; they do not decrypt or inspect shop records.

**Rollout warning:** the Flutter app's recovery-key encryption, database export/import, and restore flow are not yet integrated. Do not advertise the snapshot endpoints as a usable end-to-end backup until the client work is complete. The legacy `/sync/batch` endpoint stores submitted payload JSON and must not receive customer PII.
