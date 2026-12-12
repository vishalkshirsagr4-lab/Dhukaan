import { createClient } from "@libsql/client/web";

const json = (data, status = 200) => new Response(JSON.stringify(data), {
  status, headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" }
});
const cors = (response, origin) => {
  const headers = new Headers(response.headers);
  headers.set("access-control-allow-origin", origin || "*");
  headers.set("access-control-allow-methods", "GET,POST,OPTIONS");
  headers.set("access-control-allow-headers", "content-type,authorization");
  headers.set("vary", "Origin");
  return new Response(response.body, { status: response.status, headers });
};
const b64 = (bytes) => btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g,"-").replace(/\//g,"_").replace(/=+$/,"");
const fromB64 = (value) => Uint8Array.from(atob(value.replace(/-/g,"+").replace(/_/g,"/")), c => c.charCodeAt(0));
const encoder = new TextEncoder();
const PBKDF2_ITERATIONS = 100_000;

async function hmac(secret, value) {
  const key = await crypto.subtle.importKey("raw", encoder.encode(secret), {name:"HMAC",hash:"SHA-256"}, false, ["sign"]);
  return b64(await crypto.subtle.sign("HMAC", key, encoder.encode(value)));
}
async function passwordHash(password, salt) {
  const material = await crypto.subtle.importKey("raw", encoder.encode(password), "PBKDF2", false, ["deriveBits"]);
  // Cloudflare Workers Web Crypto rejects PBKDF2 iteration counts above 100,000.
  // Keep registration and login on the same supported work factor.
  return b64(await crypto.subtle.deriveBits({name:"PBKDF2",salt:encoder.encode(salt),iterations:PBKDF2_ITERATIONS,hash:"SHA-256"}, material, 256));
}
function db(env) {
  if (!env.TURSO_DATABASE_URL || !env.TURSO_AUTH_TOKEN) throw new Error("Turso secrets are not configured.");
  return createClient({url:env.TURSO_DATABASE_URL,authToken:env.TURSO_AUTH_TOKEN});
}
async function issueToken(env, merchant) {
  const payload = b64(encoder.encode(JSON.stringify({sub:String(merchant.id),name:merchant.name||"",mobile:merchant.mobile||"",email:Number(merchant.has_email??1)===1?merchant.email:null,exp:Math.floor(Date.now()/1000)+60*60*24*30})));
  const input = "v1."+payload;
  return input+"."+await hmac(env.JWT_SECRET,input);
}
async function authenticate(request, env) {
  const token = (request.headers.get("authorization") || "").replace(/^Bearer\s+/i,"");
  const parts=token.split(".");
  if(parts.length!==3 || parts[0]!=="v1") return null;
  const expected=await hmac(env.JWT_SECRET,parts[0]+"."+parts[1]);
  if(expected!==parts[2]) return null;
  try {
    const payload=JSON.parse(new TextDecoder().decode(fromB64(parts[1])));
    if(!payload.sub || payload.exp < Math.floor(Date.now()/1000)) return null;
    return payload;
  } catch { return null; }
}
async function body(request, max=256_000) {
  const text=await request.text();
  if(text.length>max) throw new Error("Request body is too large.");
  return JSON.parse(text);
}
async function authRateLimited(client, mobile, env) {
  const now = Math.floor(Date.now() / 1000);
  const rateKey = await hmac(env.JWT_SECRET, "auth-mobile:" + mobile);
  const result = await client.execute({
    sql: `INSERT INTO auth_rate_limits(rate_key, attempts, window_started_at)
      VALUES(?, 1, ?)
      ON CONFLICT(rate_key) DO UPDATE SET
        attempts = CASE WHEN window_started_at <= ? THEN 1 ELSE attempts + 1 END,
        window_started_at = CASE WHEN window_started_at <= ? THEN ? ELSE window_started_at END
      RETURNING attempts`,
    args: [rateKey, now, now - 900, now - 900, now]
  });
  return Number(result.rows[0]?.attempts ?? 0) > 5;
}
function constantTimeEqual(left, right) {
  const a = encoder.encode(String(left));
  const b = encoder.encode(String(right));
  let difference = a.length ^ b.length;
  const length = Math.max(a.length, b.length);
  for (let i = 0; i < length; i++) {
    difference |= (a[i] || 0) ^ (b[i] || 0);
  }
  return difference === 0;
}
async function route(request, env) {
  const url=new URL(request.url);
  if(request.method==="GET" && url.pathname==="/health") { const client=db(env); try { await client.execute("SELECT 1"); return json({ok:true,database:true,service:"dhukaan-api",protocol_version:1}); } finally { client.close(); } }
  if(request.method==="POST" && url.pathname==="/auth/register") {
    const input=await body(request,16_000);
    const name=String(input.name||"").trim().replace(/\s+/g," ");
    const mobile=String(input.mobile||"").replace(/[^0-9]/g,"").replace(/^91(?=\d{10}$)/,"");
    const rawEmail=String(input.email||"").trim().toLowerCase();
    const password=String(input.password||"");
    if(name.length<2 || name.length>80) return json({error:"Enter a name between 2 and 80 characters."},400);
    if(!/^\d{10}$/.test(mobile)) return json({error:"Enter a valid 10-digit mobile number."},400);
    if(rawEmail && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(rawEmail)) return json({error:"Enter a valid email address or leave it empty."},400);
    if(password.length<10 || password.length>128) return json({error:"Password must be 10–128 characters."},400);
    const storedEmail=rawEmail || ("noemail+"+mobile+"@accounts.dhukaan.invalid");
    const client=db(env);
    try {
      if (await authRateLimited(client, mobile, env)) {
        return json({error:"Too many account attempts. Try again after 15 minutes."},429);
      }
      const salt=b64(crypto.getRandomValues(new Uint8Array(16)));
      const hash=await passwordHash(password,salt);
      const result=await client.execute({
        sql:"INSERT INTO merchants(name,mobile,email,has_email,password_salt,password_hash,created_at) VALUES(?,?,?,?,?,?,?) RETURNING id,name,mobile,email,has_email",
        args:[name,mobile,storedEmail,rawEmail?1:0,salt,hash,new Date().toISOString()]
      });
      const merchant=result.rows[0];
      return json({token:await issueToken(env,merchant),merchant:{id:Number(merchant.id),name:String(merchant.name),mobile:String(merchant.mobile),email:Number(merchant.has_email)===1?String(merchant.email):null}},201);
    } catch(error) {
      if(String(error).toLowerCase().includes("unique")) return json({error:"This mobile number is already registered. Sign in instead."},409);
      throw error;
    } finally { client.close(); }
  }
  if(request.method==="POST" && url.pathname==="/auth/login") {
    const input=await body(request,16_000);
    const mobile=String(input.mobile||"").replace(/[^0-9]/g,"").replace(/^91(?=\d{10}$)/,"");
    const password=String(input.password||"");
    if(!/^\d{10}$/.test(mobile) || password.length<1 || password.length>128) return json({error:"Enter your registered 10-digit mobile number and password."},400);
    const client=db(env);
    try {
      if (await authRateLimited(client, mobile, env)) {
        return json({error:"Too many sign-in attempts. Try again after 15 minutes."},429);
      }
      const result=await client.execute({sql:"SELECT id,name,mobile,email,has_email,password_salt,password_hash FROM merchants WHERE mobile=?",args:[mobile]});
      if(!result.rows.length) return json({error:"Mobile number or password is incorrect."},401);
      const merchant=result.rows[0], candidate=await passwordHash(password,String(merchant.password_salt));
      if(!constantTimeEqual(candidate,merchant.password_hash)) return json({error:"Mobile number or password is incorrect."},401);
      await client.execute({sql:"DELETE FROM auth_rate_limits WHERE rate_key=?",args:[await hmac(env.JWT_SECRET,"auth-mobile:"+mobile)]});
      return json({token:await issueToken(env,merchant),merchant:{id:Number(merchant.id),name:String(merchant.name),mobile:String(merchant.mobile),email:Number(merchant.has_email)===1?String(merchant.email):null}});
    } finally { client.close(); }
  }
  if(request.method==="POST" && url.pathname==="/ai/assist") {
    const identity=await authenticate(request,env);
    if(!identity) return json({error:"Sign in required."},401);
    if(!env.DEEPSEEK_API_KEY) return json({error:"AI assistance is not configured on the server yet."},503);
    const input=await body(request,12_000);
    const transcript=String(input.text||"").trim();
    const language=String(input.language||"").slice(0,24);
    if(!transcript || transcript.length>4_000) return json({error:"Enter text between 1 and 4,000 characters."},400);
    const upstream=await fetch("https://api.deepseek.com/chat/completions",{
      method:"POST",
      headers:{"content-type":"application/json","authorization":"Bearer "+env.DEEPSEEK_API_KEY},
      body:JSON.stringify({
        model:"deepseek-flash",
        thinking:{type:"disabled"},
        temperature:0.2,
        max_tokens:1200,
        stream:false,
        messages:[
          {role:"system",content:"You help a small shop owner clean up a speech transcript. Correct transcription punctuation and obvious spelling only. Preserve the original language and script. Never invent or alter names, dates, quantities, prices, phone numbers, or financial amounts. Do not translate unless asked. Return only the corrected text."},
          {role:"user",content:"Language locale: "+language+"\\nTranscript:\\n"+transcript}
        ]
      })
    });
    if(!upstream.ok) {
      console.error("DeepSeek request failed",upstream.status);
      return json({error:"AI assistance is temporarily unavailable. Try again later."},502);
    }
    const result=await upstream.json();
    const corrected=result?.choices?.[0]?.message?.content;
    if(typeof corrected!=="string" || !corrected.trim()) return json({error:"AI returned an empty response."},502);
    return json({text:corrected.trim()});
  }
  if(request.method==="GET" && url.pathname==="/backup") {
    const identity=await authenticate(request,env);
    if(!identity) return json({error:"Sign in required."},401);
    const client=db(env);
    try {
      const result=await client.execute({sql:"SELECT snapshot_json,updated_at FROM merchant_backups WHERE merchant_id=?",args:[identity.sub]});
      if(!result.rows.length) return json({exists:false});
      return json({exists:true,snapshot:JSON.parse(String(result.rows[0].snapshot_json)),updated_at:result.rows[0].updated_at});
    } finally { client.close(); }
  }
  if(request.method==="PUT" && url.pathname==="/backup") {
    const identity=await authenticate(request,env);
    if(!identity) return json({error:"Sign in required."},401);
    return json({
      error:"Plaintext cloud backups are disabled. Update Dhukaan and use an encrypted backup with your recovery key."
    },410);
  }
  if(request.method==="POST" && url.pathname==="/sync/batch") {
    const identity=await authenticate(request,env);
    if(!identity) return json({error:"Sign in required."},401);
    const input=await body(request,1_000_000);
    if(input.protocol_version!==1 || !Array.isArray(input.operations) || input.operations.length>50) return json({error:"Expected protocol_version 1 and at most 50 operations."},400);
    const client=db(env), accepted=[], conflicts=[];
    const tx=await client.transaction("write");
    try {
      for(const op of input.operations) {
        if(!op || typeof op.operation_id!=="string" || op.operation_id.length<8 || op.operation_id.length>160 || !["customer","ledger_entry","product","stock","bill"].includes(op.entity_type) || !["create","update","adjust"].includes(op.operation) || !op.payload || typeof op.payload!=="object" || Array.isArray(op.payload)) {
          conflicts.push({operation_id:String(op?.operation_id||""),remote:{reason:"invalid_operation"}}); continue;
        }
        const prior=await tx.execute({sql:"SELECT operation_id FROM mutation_receipts WHERE merchant_id=? AND operation_id=?",args:[identity.sub,op.operation_id]});
        if(prior.rows.length) { accepted.push(op.operation_id); continue; }
        const entityId=String(op.entity_id??op.payload.id??op.payload.product_id??"");
        if(!entityId) { conflicts.push({operation_id:op.operation_id,remote:{reason:"missing_entity_id"}}); continue; }
        const now=new Date().toISOString();
        await tx.execute({
          sql:"INSERT INTO merchant_sync_records(merchant_id,entity_type,entity_id,payload_json,updated_at) VALUES(?,?,?,?,?) ON CONFLICT(merchant_id,entity_type,entity_id) DO UPDATE SET payload_json=excluded.payload_json,updated_at=excluded.updated_at",
          args:[identity.sub,op.entity_type,entityId,JSON.stringify(op.payload),now]
        });
        const result=await tx.execute({
          sql:"INSERT INTO merchant_mutations(merchant_id,operation_id,entity_type,entity_id,operation,payload_json,client_created_at,received_at) VALUES(?,?,?,?,?,?,?,?)",
          args:[identity.sub,op.operation_id,op.entity_type,entityId,op.operation,JSON.stringify(op.payload),String(op.created_at??""),now]
        });
        await tx.execute({sql:"INSERT INTO mutation_receipts(merchant_id,operation_id,mutation_id,created_at) VALUES(?,?,?,?)",args:[identity.sub,op.operation_id,Number(result.lastInsertRowid),now]});
        accepted.push(op.operation_id);
      }
      await tx.commit();
    } catch(error) { await tx.rollback(); throw error; }
    finally { tx.close(); client.close(); }
    return json({accepted,conflicts});
  }
  if(request.method==="GET" && url.pathname==="/sync/pull") {
    const identity=await authenticate(request,env);
    if(!identity) return json({error:"Sign in required."},401);
    const limit=Math.min(5000,Math.max(1,Number(url.searchParams.get("limit")||"5000")));
    const client=db(env);
    try {
      const result=await client.execute({sql:"SELECT entity_type,entity_id,payload_json,updated_at FROM merchant_sync_records WHERE merchant_id=? ORDER BY updated_at ASC LIMIT ?",args:[identity.sub,limit]});
      return json({records:result.rows.map(row=>({entity_type:String(row.entity_type),entity_id:String(row.entity_id),payload:JSON.parse(String(row.payload_json)),updated_at:String(row.updated_at)}))});
    } finally { client.close(); }
  }
  if(request.method==="POST" && url.pathname==="/backup/snapshot") {
    const identity=await authenticate(request,env);
    if(!identity) return json({error:"Sign in required."},401);
    const input=await body(request,6_000_000);
    const ciphertext=String(input.ciphertext||"");
    const nonce=String(input.nonce||"");
    if(input.format_version!==1 || !/^[A-Za-z0-9_-]{16,5500000}$/.test(ciphertext) || !/^[A-Za-z0-9_-]{16,64}$/.test(nonce)) {
      return json({error:"Expected a version-1 encrypted snapshot envelope."},400);
    }
    const client=db(env);
    try {
      const now=new Date().toISOString();
      await client.execute({
        sql:"INSERT INTO merchant_snapshots(merchant_id,format_version,ciphertext,nonce,updated_at) VALUES(?,?,?,?,?) ON CONFLICT(merchant_id) DO UPDATE SET format_version=excluded.format_version,ciphertext=excluded.ciphertext,nonce=excluded.nonce,updated_at=excluded.updated_at",
        args:[identity.sub,1,ciphertext,nonce,now]
      });
      return json({saved:true,updated_at:now,format_version:1});
    } finally { client.close(); }
  }
  if(request.method==="GET" && url.pathname==="/backup/snapshot") {
    const identity=await authenticate(request,env);
    if(!identity) return json({error:"Sign in required."},401);
    const client=db(env);
    try {
      const result=await client.execute({sql:"SELECT format_version,ciphertext,nonce,updated_at FROM merchant_snapshots WHERE merchant_id=?",args:[identity.sub]});
      if(!result.rows.length) return json({snapshot:null});
      const row=result.rows[0];
      return json({snapshot:{format_version:Number(row.format_version),ciphertext:String(row.ciphertext),nonce:String(row.nonce),updated_at:String(row.updated_at)}});
    } finally { client.close(); }
  }
  if(request.method==="GET" && url.pathname==="/me") {
    const identity=await authenticate(request,env);
    if(!identity) return json({error:"Sign in required."},401);
    return json({merchant:{id:Number(identity.sub),name:identity.name||"",mobile:identity.mobile||"",email:identity.email||null}});
  }
  return json({error:"Not found."},404);
}
export default {
  async fetch(request,env) {
    const origin=request.headers.get("origin");
    if(request.method==="OPTIONS") return cors(new Response(null,{status:204}),origin);
    try { return cors(await route(request,env),origin); }
    catch(error) { console.error("Dhukaan API error",error); return cors(json({error:"Server error. Check Worker logs."},500),origin); }
  }
};
