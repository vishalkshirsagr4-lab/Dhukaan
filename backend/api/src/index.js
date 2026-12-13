import { getStore as openStore } from "./store.js";

const json = (data, status = 200) => new Response(JSON.stringify(data), {
  status,
  headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" }
});

const cors = (response, origin) => {
  const headers = new Headers(response.headers);
  headers.set("access-control-allow-origin", origin || "*");
  headers.set("access-control-allow-methods", "GET,POST,PUT,OPTIONS");
  headers.set("access-control-allow-headers", "content-type,authorization");
  headers.set("vary", "Origin");
  return new Response(response.body, { status: response.status, headers });
};

const b64 = (bytes) => btoa(String.fromCharCode(...new Uint8Array(bytes)))
  .replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
const fromB64 = (value) => Uint8Array.from(
  atob(value.replace(/-/g, "+").replace(/_/g, "/")),
  (character) => character.charCodeAt(0)
);
const encoder = new TextEncoder();
const PBKDF2_ITERATIONS = 100_000;
const READABLE_TABLES = [
  "customers",
  "ledger_entries",
  "products",
  "stock_movements",
  "bills",
  "bill_items",
  "audit_log",
  "voice_notes"
];

async function hmac(secret, value) {
  const key = await crypto.subtle.importKey("raw", encoder.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return b64(await crypto.subtle.sign("HMAC", key, encoder.encode(value)));
}

async function passwordHash(password, salt) {
  const material = await crypto.subtle.importKey("raw", encoder.encode(password), "PBKDF2", false, ["deriveBits"]);
  return b64(await crypto.subtle.deriveBits({
    name: "PBKDF2",
    salt: encoder.encode(salt),
    iterations: PBKDF2_ITERATIONS,
    hash: "SHA-256"
  }, material, 256));
}

async function issueToken(env, merchant) {
  const payload = b64(encoder.encode(JSON.stringify({
    sub: String(merchant.id),
    name: merchant.name || "",
    mobile: merchant.mobile || "",
    email: Number(merchant.has_email ?? 1) === 1 ? merchant.email : null,
    exp: Math.floor(Date.now() / 1000) + 60 * 60 * 24 * 30
  })));
  const input = "v1." + payload;
  return input + "." + await hmac(env.JWT_SECRET, input);
}

async function authenticate(request, env) {
  const token = (request.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");
  const parts = token.split(".");
  if (parts.length !== 3 || parts[0] !== "v1") return null;
  const expected = await hmac(env.JWT_SECRET, parts[0] + "." + parts[1]);
  if (!constantTimeEqual(expected, parts[2])) return null;
  try {
    const payload = JSON.parse(new TextDecoder().decode(fromB64(parts[1])));
    if (!payload.sub || payload.exp < Math.floor(Date.now() / 1000)) return null;
    return payload;
  } catch {
    return null;
  }
}

async function body(request, max = 256_000) {
  const text = await request.text();
  if (text.length > max) {
    const error = new Error("Request body is too large.");
    error.statusCode = 413;
    throw error;
  }
  let value;
  try {
    value = JSON.parse(text);
  } catch {
    const error = new Error("Request body must be valid JSON.");
    error.statusCode = 400;
    throw error;
  }
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    const error = new Error("Request body must be a JSON object.");
    error.statusCode = 400;
    throw error;
  }
  return value;
}

function constantTimeEqual(left, right) {
  const a = encoder.encode(String(left));
  const b = encoder.encode(String(right));
  let difference = a.length ^ b.length;
  const length = Math.max(a.length, b.length);
  for (let index = 0; index < length; index++) {
    difference |= (a[index] || 0) ^ (b[index] || 0);
  }
  return difference === 0;
}

function validateReadableSnapshot(input) {
  if (input.schema_version !== 1 || !input.tables || typeof input.tables !== "object" || Array.isArray(input.tables)) {
    return { error: "Expected a version-1 business data snapshot." };
  }
  const tables = {};
  const ids = {};
  for (const name of READABLE_TABLES) {
    const rows = input.tables[name];
    if (!Array.isArray(rows) || rows.length > 50_000) {
      return { error: `Expected a valid ${name} list.` };
    }
    ids[name] = new Set();
    for (const row of rows) {
      if (!row || typeof row !== "object" || Array.isArray(row) ||
        !Number.isSafeInteger(row.id) || row.id < 1 ||
        Object.values(row).some((value) => value !== null && typeof value === "object")) {
        return { error: `Invalid record in ${name}.` };
      }
      if (ids[name].has(row.id)) return { error: `Duplicate record ID in ${name}.` };
      ids[name].add(row.id);
    }
    tables[name] = rows;
  }
  for (const row of tables.ledger_entries) {
    if (!ids.customers.has(row.customer_id)) return { error: "Ledger record references a missing customer." };
  }
  for (const row of tables.bills) {
    if (row.customer_id !== null && row.customer_id !== undefined && !ids.customers.has(row.customer_id)) {
      return { error: "Bill references a missing customer." };
    }
  }
  for (const row of tables.stock_movements) {
    if (!ids.products.has(row.product_id)) return { error: "Stock movement references a missing product." };
  }
  for (const row of tables.bill_items) {
    if (!ids.bills.has(row.bill_id) || !ids.products.has(row.product_id)) {
      return { error: "Bill item references a missing bill or product." };
    }
  }
  return { tables };
}

export function createHandler({ env = process.env, getStore } = {}) {
  const storeForRequest = getStore || (() => openStore(env));

  async function route(request) {
    const url = new URL(request.url);

    if (request.method === "GET" && url.pathname === "/health") {
      await (await storeForRequest()).health();
      return json({ ok: true, database: true, service: "dhukaan-api", protocol_version: 1 });
    }

    if (request.method === "POST" && url.pathname === "/auth/register") {
      const input = await body(request, 16_000);
      const name = String(input.name || "").trim().replace(/\s+/g, " ");
      const mobile = String(input.mobile || "").replace(/[^0-9]/g, "").replace(/^91(?=\d{10}$)/, "");
      const rawEmail = String(input.email || "").trim().toLowerCase();
      const password = String(input.password || "");
      if (name.length < 2 || name.length > 80) return json({ error: "Enter a name between 2 and 80 characters." }, 400);
      if (!/^\d{10}$/.test(mobile)) return json({ error: "Enter a valid 10-digit mobile number." }, 400);
      if (rawEmail && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(rawEmail)) return json({ error: "Enter a valid email address or leave it empty." }, 400);
      if (password.length < 10 || password.length > 128) return json({ error: "Password must be 10–128 characters." }, 400);
      const store = await storeForRequest();
      if (await store.authRateLimited(await hmac(env.JWT_SECRET, "auth-mobile:" + mobile))) {
        return json({ error: "Too many account attempts. Try again after 15 minutes." }, 429);
      }
      const salt = b64(crypto.getRandomValues(new Uint8Array(16)));
      const hash = await passwordHash(password, salt);
      const merchant = {
        name,
        mobile,
        email: rawEmail || ("noemail+" + mobile + "@accounts.dhukaan.invalid"),
        has_email: rawEmail ? 1 : 0,
        password_salt: salt,
        password_hash: hash,
        created_at: new Date().toISOString()
      };
      try {
        merchant.id = await store.createMerchant(merchant);
      } catch (error) {
        if (error.code === 11000) return json({ error: "This mobile number is already registered. Sign in instead." }, 409);
        throw error;
      }
      return json({
        token: await issueToken(env, merchant),
        merchant: {
          id: merchant.id,
          name: merchant.name,
          mobile: merchant.mobile,
          email: merchant.has_email === 1 ? merchant.email : null
        }
      }, 201);
    }

    if (request.method === "POST" && url.pathname === "/auth/login") {
      const input = await body(request, 16_000);
      const mobile = String(input.mobile || "").replace(/[^0-9]/g, "").replace(/^91(?=\d{10}$)/, "");
      const password = String(input.password || "");
      if (!/^\d{10}$/.test(mobile) || password.length < 1 || password.length > 128) {
        return json({ error: "Enter your registered 10-digit mobile number and password." }, 400);
      }
      const store = await storeForRequest();
      const rateKey = await hmac(env.JWT_SECRET, "auth-mobile:" + mobile);
      if (await store.authRateLimited(rateKey)) {
        return json({ error: "Too many sign-in attempts. Try again after 15 minutes." }, 429);
      }
      const merchant = await store.findMerchantByMobile(mobile);
      if (!merchant) return json({ error: "Mobile number or password is incorrect." }, 401);
      const candidate = await passwordHash(password, String(merchant.password_salt));
      if (!constantTimeEqual(candidate, merchant.password_hash)) {
        return json({ error: "Mobile number or password is incorrect." }, 401);
      }
      await store.clearAuthRateLimit(rateKey);
      return json({
        token: await issueToken(env, merchant),
        merchant: {
          id: Number(merchant.id),
          name: String(merchant.name),
          mobile: String(merchant.mobile),
          email: Number(merchant.has_email) === 1 ? String(merchant.email) : null
        }
      });
    }

    if (request.method === "POST" && url.pathname === "/ai/assist") {
      const identity = await authenticate(request, env);
      if (!identity) return json({ error: "Sign in required." }, 401);
      if (!env.DEEPSEEK_API_KEY) return json({ error: "AI assistance is not configured on the server yet." }, 503);
      const input = await body(request, 12_000);
      const transcript = String(input.text || "").trim();
      const language = String(input.language || "").slice(0, 24);
      if (!transcript || transcript.length > 4_000) return json({ error: "Enter text between 1 and 4,000 characters." }, 400);
      const upstream = await (env.fetch || fetch)("https://api.deepseek.com/chat/completions", {
        method: "POST",
        headers: { "content-type": "application/json", "authorization": "Bearer " + env.DEEPSEEK_API_KEY },
        body: JSON.stringify({
          model: "deepseek-flash",
          thinking: { type: "disabled" },
          temperature: 0.2,
          max_tokens: 1200,
          stream: false,
          messages: [
            { role: "system", content: "You help a small shop owner clean up a speech transcript. Correct transcription punctuation and obvious spelling only. Preserve the original language and script. Never invent or alter names, dates, quantities, prices, phone numbers, or financial amounts. Do not translate unless asked. Return only the corrected text." },
            { role: "user", content: "Language locale: " + language + "\nTranscript:\n" + transcript }
          ]
        })
      });
      if (!upstream.ok) {
        console.error("DeepSeek request failed", upstream.status);
        return json({ error: "AI assistance is temporarily unavailable. Try again later." }, 502);
      }
      const result = await upstream.json();
      const corrected = result?.choices?.[0]?.message?.content;
      if (typeof corrected !== "string" || !corrected.trim()) return json({ error: "AI returned an empty response." }, 502);
      return json({ text: corrected.trim() });
    }

    if (request.method === "GET" && url.pathname === "/backup") {
      const identity = await authenticate(request, env);
      if (!identity) return json({ error: "Sign in required." }, 401);
      const backup = await (await storeForRequest()).getLegacyBackup(Number(identity.sub));
      if (!backup) return json({ exists: false });
      return json({ exists: true, snapshot: backup.snapshot_json, updated_at: backup.updated_at });
    }

    if (request.method === "PUT" && url.pathname === "/backup") {
      const identity = await authenticate(request, env);
      if (!identity) return json({ error: "Sign in required." }, 401);
      return json({
        error: "Plaintext cloud backups are disabled. Update Dhukaan and use an encrypted backup with your recovery key."
      }, 410);
    }

    if (request.method === "POST" && url.pathname === "/sync/batch") {
      const identity = await authenticate(request, env);
      if (!identity) return json({ error: "Sign in required." }, 401);
      const input = await body(request);
      if (input.protocol_version !== 1 || !Array.isArray(input.operations) || input.operations.length > 50) {
        return json({ error: "Expected protocol_version 1 and at most 50 operations." }, 400);
      }
      const accepted = [];
      const conflicts = [];
      const mutations = [];
      for (const op of input.operations) {
        if (!op || typeof op.operation_id !== "string" || op.operation_id.length < 8 || op.operation_id.length > 160 ||
          typeof op.entity_type !== "string" || typeof op.operation !== "string" || !op.payload || typeof op.payload !== "object") {
          conflicts.push({ operation_id: String(op?.operation_id || ""), remote: { reason: "invalid_operation" } });
          continue;
        }
        mutations.push({
          merchant_id: Number(identity.sub),
          operation_id: op.operation_id,
          entity_type: op.entity_type,
          entity_id: String(op.entity_id ?? ""),
          operation: op.operation,
          payload: op.payload,
          client_created_at: String(op.created_at ?? ""),
          received_at: new Date().toISOString()
        });
        accepted.push(op.operation_id);
      }
      await (await storeForRequest()).saveMutations(mutations);
      return json({ accepted, conflicts });
    }

    if (request.method === "POST" && url.pathname === "/sync/snapshot") {
      const identity = await authenticate(request, env);
      if (!identity) return json({ error: "Sign in required." }, 401);
      if (env.MONGODB_STORE_READABLE_DATA !== "true") {
        return json({ error: "Readable MongoDB storage is not enabled on this server." }, 503);
      }
      const input = await body(request, 6_000_000);
      const validated = validateReadableSnapshot(input);
      if (validated.error) return json({ error: validated.error }, 400);
      const counts = await (await storeForRequest()).replaceReadableSnapshot(
        Number(identity.sub),
        validated.tables
      );
      return json({ saved: true, storage: "readable", counts, updated_at: new Date().toISOString() });
    }

    if (request.method === "POST" && url.pathname === "/backup/snapshot") {
      const identity = await authenticate(request, env);
      if (!identity) return json({ error: "Sign in required." }, 401);
      const input = await body(request, 6_000_000);
      const ciphertext = String(input.ciphertext || "");
      const nonce = String(input.nonce || "");
      if (input.format_version !== 1 || !/^[A-Za-z0-9_-]{16,5500000}$/.test(ciphertext) || !/^[A-Za-z0-9_-]{16,64}$/.test(nonce)) {
        return json({ error: "Expected a version-1 encrypted snapshot envelope." }, 400);
      }
      const now = new Date().toISOString();
      await (await storeForRequest()).saveSnapshot({
        merchant_id: Number(identity.sub),
        format_version: 1,
        ciphertext,
        nonce,
        updated_at: now
      });
      return json({ saved: true, updated_at: now, format_version: 1 });
    }

    if (request.method === "GET" && url.pathname === "/backup/snapshot") {
      const identity = await authenticate(request, env);
      if (!identity) return json({ error: "Sign in required." }, 401);
      const snapshot = await (await storeForRequest()).getSnapshot(Number(identity.sub));
      if (!snapshot) return json({ snapshot: null });
      return json({ snapshot: {
        format_version: Number(snapshot.format_version),
        ciphertext: String(snapshot.ciphertext),
        nonce: String(snapshot.nonce),
        updated_at: String(snapshot.updated_at)
      } });
    }

    if (request.method === "GET" && url.pathname === "/me") {
      const identity = await authenticate(request, env);
      if (!identity) return json({ error: "Sign in required." }, 401);
      return json({ merchant: {
        id: Number(identity.sub),
        name: identity.name || "",
        mobile: identity.mobile || "",
        email: identity.email || null
      } });
    }

    return json({ error: "Not found." }, 404);
  }

  return async function handler(request) {
    const origin = request.headers.get("origin");
    if (request.method === "OPTIONS") return cors(new Response(null, { status: 204 }), origin);
    try {
      return cors(await route(request), origin);
    } catch (error) {
      if (error.statusCode >= 400 && error.statusCode < 500) {
        return cors(json({ error: error.message }, error.statusCode), origin);
      }
      console.error("Dhukaan API error", error);
      return cors(json({ error: "Server error. Check server logs." }, 500), origin);
    }
  };
}

export default createHandler();
