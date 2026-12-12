import { createClient } from "@libsql/client/web";

const json = (data, status = 200) => new Response(JSON.stringify(data), {
  status, headers: { "content-type": "application/json; charset=utf-8",
    "cache-control": "no-store", "access-control-allow-origin": "*" }
});

function decodePart(value) {
  const normalized = value.replace(/-/g, "+").replace(/_/g, "/");
  return Uint8Array.from(atob(normalized), c => c.charCodeAt(0));
}

async function verifyJwt(token, secret) {
  const parts = token.split(".");
  if (parts.length !== 3) return null;
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" }, false, ["verify"]);
  const valid = await crypto.subtle.verify("HMAC", key, decodePart(parts[2]),
    new TextEncoder().encode(parts[0] + "." + parts[1]));
  if (!valid) return null;
  const claims = JSON.parse(new TextDecoder().decode(decodePart(parts[1])));
  if (!claims.sub || !claims.exp || claims.exp <= Math.floor(Date.now() / 1000)) return null;
  return claims;
}

function dbFor(env) {
  if (!env.TURSO_DATABASE_URL || !env.TURSO_AUTH_TOKEN) throw new Error("Turso is not configured");
  return createClient({ url: env.TURSO_DATABASE_URL, authToken: env.TURSO_AUTH_TOKEN });
}

export default {
  async fetch(request, env) {
    if (request.method === "OPTIONS") return new Response(null, { status: 204,
      headers: { "access-control-allow-origin": "*", "access-control-allow-methods": "GET,POST,OPTIONS",
        "access-control-allow-headers": "authorization,content-type" } });
    const url = new URL(request.url);
    if (url.pathname === "/health" && request.method === "GET") {
      return json({ ok: true, service: "dhukaan-sync", databaseConfigured: !!(env.TURSO_DATABASE_URL && env.TURSO_AUTH_TOKEN) });
    }
    if (!url.pathname.startsWith("/v1/sync/")) return json({ error: "Not found" }, 404);
    const auth = request.headers.get("authorization") || "";
    if (!auth.startsWith("Bearer ") || !env.MERCHANT_JWT_SECRET) return json({ error: "Unauthorized" }, 401);
    let claims;
    try { claims = await verifyJwt(auth.slice(7), env.MERCHANT_JWT_SECRET); }
    catch { claims = null; }
    if (!claims) return json({ error: "Invalid or expired access token" }, 401);

    let db;
    try { db = dbFor(env); }
    catch (e) { return json({ error: e.message }, 503); }

    try {
      if (url.pathname === "/v1/sync/push" && request.method === "POST") {
        const body = await request.json();
        if (!Array.isArray(body.mutations) || body.mutations.length > 100) {
          return json({ error: "mutations must be an array with at most 100 items" }, 400);
        }
        const accepted = [], duplicates = [], rejected = [];
        const tx = await db.transaction("write");
        try {
          for (const m of body.mutations) {
            if (!m || typeof m.mutation_id !== "string" || m.mutation_id.length > 80 ||
                typeof m.entity_type !== "string" || typeof m.entity_id !== "string" ||
                typeof m.operation !== "string" || typeof m.payload_json !== "string" ||
                typeof m.created_at !== "string") {
              rejected.push({ mutation_id: m?.mutation_id || null, reason: "invalid mutation shape" });
              continue;
            }
            try {
              JSON.parse(m.payload_json);
              await tx.execute({
                sql: `INSERT INTO mutation_log
                  (merchant_id,mutation_id,entity_type,entity_id,operation,payload_json,client_created_at)
                  VALUES (?,?,?,?,?,?,?)`,
                args: [claims.sub, m.mutation_id, m.entity_type, m.entity_id,
                  m.operation, m.payload_json, m.created_at]
              });
              accepted.push(m.mutation_id);
            } catch (e) {
              if (String(e.message || e).toLowerCase().includes("unique")) duplicates.push(m.mutation_id);
              else rejected.push({ mutation_id: m.mutation_id, reason: "could not store mutation" });
            }
          }
          await tx.commit();
        } catch (e) { await tx.rollback(); throw e; }
        return json({ accepted, duplicates, rejected });
      }
      if (url.pathname === "/v1/sync/pull" && request.method === "GET") {
        const cursor = Math.max(0, Number(url.searchParams.get("cursor") || 0));
        const result = await db.execute({
          sql: `SELECT seq,mutation_id,entity_type,entity_id,operation,payload_json,
            client_created_at,server_received_at FROM mutation_log
            WHERE merchant_id=? AND seq>? ORDER BY seq ASC LIMIT 200`,
          args: [claims.sub, cursor]
        });
        const events = result.rows.map(r => Object.fromEntries(Object.entries(r)));
        const nextCursor = events.length ? Number(events[events.length - 1].seq) : cursor;
        return json({ events, next_cursor: nextCursor, has_more: events.length === 200 });
      }
      return json({ error: "Method not allowed" }, 405);
    } catch (e) {
      return json({ error: "Sync service failed", detail: env.ENVIRONMENT === "development" ? e.message : undefined }, 500);
    } finally {
      if (db) db.close();
    }
  }
};
