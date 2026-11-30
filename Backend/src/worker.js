/// The account server for Books: a Cloudflare Worker over a D1 database.
///
/// It is deliberately small. One row per account holds the shelf the app
/// uploads, and one row per signed-in device holds a token that can read and
/// write that shelf. Passwords are never stored, only a PBKDF2 hash of them;
/// tokens are stored as their SHA-256, so a copy of the database cannot be
/// replayed against it.

const encoder = new TextEncoder();

// Workers refuses PBKDF2 above 100,000 iterations, so that is the ceiling here.
// Older hashes keep working: the count travels inside each stored hash.
const ITERATIONS = 100000;
const ACCESS_SECONDS = 60 * 60 * 24 * 7;
const REFRESH_SECONDS = 60 * 60 * 24 * 90;
const MAX_BODY = 900 * 1024;
const MIN_PASSWORD = 6;

const attempts = new Map();

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = cleanPath(url.pathname);

    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: cors(env, request) });
    }

    try {
      if (path === "/") return landing(env, request);
      if (path === "/v1/health") {
        return json({ ok: true, name: "silo" }, 200, env, request);
      }
      if (path === "/v1/signup" && request.method === "POST") return await signUp(request, env);
      if (path === "/v1/login" && request.method === "POST") return await logIn(request, env);
      if (path === "/v1/refresh" && request.method === "POST") return await refresh(request, env);
      if (path === "/v1/logout" && request.method === "POST") return await logOut(request, env);
      if (path === "/v1/state") {
        if (request.method === "GET") return await readState(request, env);
        if (request.method === "PUT") return await writeState(request, env);
      }
      return fail("Not found.", 404, env, request);
    } catch (error) {
      return fail("The account server had a problem: " + (error && error.message ? error.message : "unknown"), 500, env, request);
    }
  }
};

/// The address itself, opened in a browser: proof the Worker is live without
/// reading or writing any account.
function landing(env, request) {
  const html = "<!doctype html><html lang=\"en\"><meta charset=\"utf-8\">" +
    "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">" +
    "<title>Books account</title><style>" +
    ":root{color-scheme:light dark}body{margin:0;min-height:100vh;display:grid;place-items:center;" +
    "font:16px/1.5 -apple-system,BlinkMacSystemFont,\"Segoe UI\",sans-serif;" +
    "background:#f6f5f2;color:#1c1b19}@media(prefers-color-scheme:dark){body{background:#16151a;" +
    "color:#ecebf0}}main{max-width:26rem;padding:2rem}small{color:#77757d}" +
    "</style><main><h1>Books account</h1>" +
    "<p>This address holds the accounts for Books: the shelf, the notes and the settings," +
    "one copy per account.</p>" +
    "<p><strong>Running.</strong></p>" +
    "<p>Sign in from the app: Settings, then Across devices.</p>" +
    "<p><small>A Cloudflare Worker with a D1 database. There is nothing to do on this page.</small></p>" +
    "</main></html>";
  const headers = cors(env, request);
  headers["content-type"] = "text/html; charset=utf-8";
  headers["cache-control"] = "no-store";
  return new Response(html, { status: 200, headers: headers });
}

// MARK: - Accounts

async function signUp(request, env) {
  if (throttled(request, "signup")) return fail("Too many attempts. Wait a few minutes and try again.", 429, env, request);
  const body = await readBody(request);
  const email = normalizeEmail(body && body.email);
  const password = typeof (body && body.password) === "string" ? body.password : "";
  if (!email) return fail("Enter an email address.", 400, env, request);
  if (password.length < MIN_PASSWORD) return fail("Use a password of at least six characters.", 400, env, request);
  if (password.length > 200) return fail("That password is too long.", 400, env, request);

  const existing = await env.DB.prepare("select id from users where email = ?").bind(email).first();
  if (existing) return fail("An account with this email already exists. Sign in instead.", 409, env, request);

  const id = crypto.randomUUID();
  const hash = await hashPassword(password);
  await env.DB.prepare("insert into users (id, email, password_hash, created_at) values (?, ?, ?, ?)")
    .bind(id, email, hash, now()).run();

  const session = await openSession(env, id);
  return json(session, 201, env, request);
}

async function logIn(request, env) {
  if (throttled(request, "login")) return fail("Too many attempts. Wait a few minutes and try again.", 429, env, request);
  const body = await readBody(request);
  const email = normalizeEmail(body && body.email);
  const password = typeof (body && body.password) === "string" ? body.password : "";
  if (!email || !password) return fail("Enter an email address and a password.", 400, env, request);

  const user = await env.DB.prepare("select id, email, password_hash from users where email = ?").bind(email).first();
  // The same answer either way, so this endpoint cannot be used to discover
  // which addresses have an account.
  if (!user || !(await verifyPassword(user.password_hash, password))) {
    return fail("That email and password do not match an account.", 401, env, request);
  }

  const session = await openSession(env, user.id, user.email);
  return json(session, 200, env, request);
}

async function refresh(request, env) {
  const body = await readBody(request);
  const token = typeof (body && body.refreshToken) === "string" ? body.refreshToken : "";
  if (!token) return fail("Sign in again.", 401, env, request);

  const hash = await sha256Hex(token);
  const row = await env.DB.prepare("select token_hash, refresh_hash, user_id, expires_at, refresh_expires_at from sessions where refresh_hash = ?")
    .bind(hash).first();
  if (!row || row.refresh_expires_at <= now()) {
    if (row) await env.DB.prepare("delete from sessions where token_hash = ?").bind(row.token_hash).run();
    return fail("Sign in again.", 401, env, request);
  }

  const user = await env.DB.prepare("select id, email from users where id = ?").bind(row.user_id).first();
  if (!user) return fail("Sign in again.", 401, env, request);

  const renewed = await rotate(env, row.token_hash, user);
  return json(renewed, 200, env, request);
}

async function logOut(request, env) {
  const session = await currentSession(request, env);
  if (session) {
    await env.DB.prepare("delete from sessions where token_hash = ?").bind(session.token_hash).run();
  }
  return new Response(null, { status: 204, headers: cors(env, request) });
}

async function openSession(env, userId, email) {
  const access = randomToken();
  const renew = randomToken();
  const stamp = now();
  const mail = email || (await env.DB.prepare("select email from users where id = ?").bind(userId).first()).email;
  await env.DB.prepare("insert into sessions (token_hash, refresh_hash, user_id, expires_at, refresh_expires_at, created_at) values (?, ?, ?, ?, ?, ?)")
    .bind(await sha256Hex(access), await sha256Hex(renew), userId, stamp + ACCESS_SECONDS, stamp + REFRESH_SECONDS, stamp).run();
  return {
    token: access,
    refreshToken: renew,
    expiresAt: stamp + ACCESS_SECONDS,
    user: { id: userId, email: mail }
  };
}

async function rotate(env, previous, user) {
  const access = randomToken();
  const renew = randomToken();
  const stamp = now();
  await env.DB.prepare("update sessions set token_hash = ?, refresh_hash = ?, expires_at = ?, refresh_expires_at = ? where token_hash = ?")
    .bind(await sha256Hex(access), await sha256Hex(renew), stamp + ACCESS_SECONDS, stamp + REFRESH_SECONDS, previous).run();
  return {
    token: access,
    refreshToken: renew,
    expiresAt: stamp + ACCESS_SECONDS,
    user: { id: user.id, email: user.email }
  };
}

// MARK: - The shelf

async function readState(request, env) {
  const session = await currentSession(request, env);
  if (!session) return fail("Sign in again.", 401, env, request);
  const row = await env.DB.prepare("select payload, saved_at, device_id from state where user_id = ?")
    .bind(session.user_id).first();
  if (!row) return json({}, 200, env, request);
  let payload = null;
  try { payload = JSON.parse(row.payload); } catch (error) { payload = null; }
  return json({ payload: payload, savedAt: row.saved_at, device: row.device_id }, 200, env, request);
}

async function writeState(request, env) {
  const session = await currentSession(request, env);
  if (!session) return fail("Sign in again.", 401, env, request);
  const body = await readBody(request);
  const payload = body && body.payload;
  if (!payload || typeof payload !== "object") return fail("Nothing to save.", 400, env, request);

  let text;
  try { text = JSON.stringify(payload); } catch (error) { return fail("Nothing to save.", 400, env, request); }
  if (text.length > MAX_BODY) {
    return fail("This shelf is too large for the account. Remove a few books or shorten the notes, then sync again.", 413, env, request);
  }

  const stamp = Number.isFinite(Number(body.savedAt)) ? Math.round(Number(body.savedAt)) : now();
  const device = typeof body.device === "string" ? body.device.slice(0, 80) : null;
  await env.DB.prepare("insert into state (user_id, payload, saved_at, device_id) values (?, ?, ?, ?) " +
    "on conflict(user_id) do update set payload = excluded.payload, saved_at = excluded.saved_at, device_id = excluded.device_id")
    .bind(session.user_id, text, stamp, device).run();
  return new Response(null, { status: 204, headers: cors(env, request) });
}

// MARK: - Sessions

async function currentSession(request, env) {
  const header = request.headers.get("authorization") || "";
  const token = header.toLowerCase().startsWith("bearer ") ? header.slice(7).trim() : "";
  if (!token) return null;
  const hash = await sha256Hex(token);
  const row = await env.DB.prepare("select token_hash, user_id, expires_at from sessions where token_hash = ?")
    .bind(hash).first();
  if (!row) return null;
  if (row.expires_at <= now()) {
    return null;
  }
  return row;
}

// MARK: - Passwords and tokens

async function hashPassword(password) {
  const salt = crypto.getRandomValues(new Uint8Array(16));
  const bits = await derive(password, salt, ITERATIONS);
  return "pbkdf2$" + ITERATIONS + "$" + base64(salt) + "$" + base64(new Uint8Array(bits));
}

async function verifyPassword(stored, password) {
  const parts = String(stored || "").split("$");
  if (parts.length !== 4 || parts[0] !== "pbkdf2") return false;
  const iterations = Number(parts[1]);
  if (!Number.isFinite(iterations) || iterations < 10000) return false;
  const salt = unbase64(parts[2]);
  const expected = unbase64(parts[3]);
  const bits = await derive(password, salt, iterations);
  const actual = new Uint8Array(bits);
  if (actual.length !== expected.length) return false;
  let difference = 0;
  for (let i = 0; i < actual.length; i += 1) difference |= actual[i] ^ expected[i];
  return difference === 0;
}

async function derive(password, salt, iterations) {
  const key = await crypto.subtle.importKey("raw", encoder.encode(password), "PBKDF2", false, ["deriveBits"]);
  return crypto.subtle.deriveBits({ name: "PBKDF2", hash: "SHA-256", salt: salt, iterations: iterations }, key, 256);
}

function randomToken() {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return base64url(bytes);
}

async function sha256Hex(text) {
  const digest = await crypto.subtle.digest("SHA-256", encoder.encode(text));
  return Array.from(new Uint8Array(digest)).map(function (byte) {
    return byte.toString(16).padStart(2, "0");
  }).join("");
}

function base64(bytes) {
  let text = "";
  for (let i = 0; i < bytes.length; i += 1) text += String.fromCharCode(bytes[i]);
  return btoa(text);
}

function base64url(bytes) {
  return base64(bytes).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function unbase64(text) {
  const raw = atob(String(text || ""));
  const out = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i += 1) out[i] = raw.charCodeAt(i);
  return out;
}

// MARK: - Plumbing

function cleanPath(pathname) {
  let path = pathname.replace(/\/+$/, "");
  if (path.startsWith("/api/")) path = path.slice(4);
  return path || "/";
}

async function readBody(request) {
  const text = await request.text();
  if (!text) return null;
  if (text.length > MAX_BODY * 2) return null;
  try { return JSON.parse(text); } catch (error) { return null; }
}

function normalizeEmail(value) {
  if (typeof value !== "string") return "";
  const email = value.trim().toLowerCase();
  if (email.length < 3 || email.length > 254) return "";
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return "";
  return email;
}

function now() {
  return Math.floor(Date.now() / 1000);
}

function throttled(request, name) {
  const address = request.headers.get("cf-connecting-ip") || "unknown";
  const key = address + ":" + name;
  const stamp = Date.now();
  const recent = (attempts.get(key) || []).filter(function (time) { return stamp - time < 600000; });
  recent.push(stamp);
  attempts.set(key, recent);
  return recent.length > 12;
}

function cors(env, request) {
  const allowed = (env && env.ALLOWED_ORIGIN) || "*";
  return {
    "access-control-allow-origin": allowed,
    "access-control-allow-methods": "GET, POST, PUT, OPTIONS",
    "access-control-allow-headers": "authorization, content-type",
    "access-control-max-age": "86400",
    "cache-control": "no-store"
  };
}

function json(value, status, env, request) {
  const headers = cors(env, request);
  headers["content-type"] = "application/json; charset=utf-8";
  return new Response(JSON.stringify(value), { status: status, headers: headers });
}

function fail(message, status, env, request) {
  return json({ error: message }, status, env, request);
}
