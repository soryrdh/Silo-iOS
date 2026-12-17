/// The account server for Cellu: a Cloudflare Worker over a D1 database.
///
/// It is deliberately small. One row per account holds the shelf the app
/// uploads, and one row per signed-in device holds a token that can read and
/// write that shelf. Passwords are never stored, only a PBKDF2 hash of them;
/// tokens are stored as their SHA-256, so a copy of the database cannot be
/// replayed against it.
///
/// The owner also has one page, /admin, for the accounts themselves: sign in
/// with the admin password, block or unblock an account, and delete one.

const encoder = new TextEncoder();

// Workers refuses PBKDF2 above 100,000 iterations, so that is the ceiling here.
// Older hashes keep working: the count travels inside each stored hash.
const ITERATIONS = 100000;
const ACCESS_SECONDS = 60 * 60 * 24 * 7;
const REFRESH_SECONDS = 60 * 60 * 24 * 90;
const MAX_BODY = 900 * 1024;
const MIN_PASSWORD = 6;

// The owner's page: one session per browser, twelve hours long.
const ADMIN_PASSWORD_MIN = 8;
const ADMIN_SECONDS = 60 * 60 * 12;
const ADMIN_COOKIE = "silo_admin";

/// The two tables that were added after the first three, created on the first
/// request rather than by hand. `schema.sql` has them too; this is what keeps a
/// database made before them working without a migration step.
let schemaReady = null;

function ensureSchema(env) {
  if (!schemaReady) {
    schemaReady = (async function () {
      await env.DB.prepare("create table if not exists blocks (" +
        "user_id text primary key references users (id) on delete cascade, " +
        "blocked_at integer not null)").run();
      await env.DB.prepare("create table if not exists admin_sessions (" +
        "token_hash text primary key, created_at integer not null, " +
        "expires_at integer not null)").run();
      // Attempts live in the database, not in one isolate's memory: a Worker is
      // started again all the time, and an attack from many addresses must still
      // be counted the same way it was from one.
      await env.DB.prepare("create table if not exists attempts (" +
        "key text not null, at integer not null)").run();
      await env.DB.prepare("create index if not exists attempts_key " +
        "on attempts (key, at)").run();
    })().catch(function (error) {
      schemaReady = null;
      throw error;
    });
  }
  return schemaReady;
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = cleanPath(url.pathname);

    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: cors(env, request) });
    }

    try {
      // The block and admin tables may not exist on a database made before
      // them; every route below reads one of the two.
      await ensureSchema(env);
      if (path === "/") return landing(env, request);
      if (path === "/v1/health") {
        return json({ ok: true, name: "silo" }, 200, env, request);
      }
      // Where the caller leaves from. The app's proxy probe reads this instead
      // of a third party, so a Cellu learns its exit from this server only.
      if (path === "/v1/ip") return exitEcho(env, request);
      if (path === "/admin") return adminPage(env, request);
      if (path.indexOf("/v1/admin/") === 0) return await handleAdmin(request, env, url, path);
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
      // The detail goes to the log only: a message that echoes it back would
      // hand out the database's shape.
      console.error("silo-api", path, error && error.stack ? error.stack : error);
      return fail("The account server had a problem. Try again.", 500, env, request);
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

/// The address a page would see, and where it is. Cloudflare fills `request.cf`
/// from the request it received, so the answer describes the proxy the app is
/// asking through, not the phone. The keys are ipwho.is's, which is what the
/// probe already parses: one shape, one reader, no second format to keep.
///
/// No account is read, nothing is written, and nothing is logged: the answer is
/// the caller's own address, given back to it.
function exitEcho(env, request) {
  const cf = request.cf || {};
  const address = request.headers.get("CF-Connecting-IP") || "";
  const zone = typeof cf.timezone === "string" && cf.timezone ? cf.timezone : null;
  const body = {
    ip: address,
    country_code: typeof cf.country === "string" && cf.country ? cf.country : null,
    country_name: null,
    city: typeof cf.city === "string" && cf.city ? cf.city : null,
    region: typeof cf.region === "string" && cf.region ? cf.region : null,
    timezone: zone ? { id: zone } : null,
    asn: typeof cf.asn === "number" ? cf.asn : null,
    colo: typeof cf.colo === "string" && cf.colo ? cf.colo : null
  };
  const headers = cors(env, request);
  headers["cache-control"] = "no-store";
  headers["content-type"] = "application/json; charset=utf-8";
  return new Response(JSON.stringify(body), { status: 200, headers: headers });
}

// MARK: - Accounts

async function signUp(request, env) {
  if (await throttled(request, env, "signup")) return fail("Too many attempts. Wait a few minutes and try again.", 429, env, request);
  const body = await readBody(request);
  const email = normalizeEmail(body && body.email);
  const password = typeof (body && body.password) === "string" ? body.password : "";
  if (!email) return fail("Enter an email address.", 400, env, request);
  if (password.length < MIN_PASSWORD) return fail("Use a password of at least six characters.", 400, env, request);
  if (password.length > 200) return fail("That password is too long.", 400, env, request);

  const existing = await env.DB.prepare("select id, password_hash from users where email = ?").bind(email).first();
  if (existing) {
    // The same email and the same password signs in instead of saying the
    // address is taken, and a wrong password gets the sign-in sentence: this
    // route cannot be used to learn which addresses have an account.
    if (!(await verifyPassword(existing.password_hash, password))) {
      return fail("That email and password do not match an account.", 401, env, request);
    }
    if (await isBlocked(env, existing.id)) return fail(blockedMessage(), 403, env, request, "blocked");
    const session = await openSession(env, existing.id, email);
    return json(session, 200, env, request);
  }

  const id = crypto.randomUUID();
  const hash = await hashPassword(password);
  await env.DB.prepare("insert into users (id, email, password_hash, created_at) values (?, ?, ?, ?)")
    .bind(id, email, hash, now()).run();

  const session = await openSession(env, id);
  return json(session, 201, env, request);
}

async function logIn(request, env) {
  if (await throttled(request, env, "login")) return fail("Too many attempts. Wait a few minutes and try again.", 429, env, request);
  const body = await readBody(request);
  const email = normalizeEmail(body && body.email);
  const password = typeof (body && body.password) === "string" ? body.password : "";
  if (!email || !password) return fail("Enter an email address and a password.", 400, env, request);

  const user = await env.DB.prepare("select id, email, password_hash from users where email = ?").bind(email).first();
  // The same answer, and the same work, either way: this endpoint cannot be
  // used to discover which addresses have an account, by message or by time.
  if (!user) {
    await derive(password, new Uint8Array(16), ITERATIONS);
    return fail("That email and password do not match an account.", 401, env, request);
  }
  if (!(await verifyPassword(user.password_hash, password))) {
    return fail("That email and password do not match an account.", 401, env, request);
  }
  // Checked after the password, so only the account knows it is blocked.
  if (await isBlocked(env, user.id)) return fail(blockedMessage(), 403, env, request, "blocked");

  const session = await openSession(env, user.id, user.email);
  return json(session, 200, env, request);
}

async function refresh(request, env) {
  const body = await readBody(request);
  const token = typeof (body && body.refreshToken) === "string" ? body.refreshToken : "";
  if (!token) return fail("Sign in again.", 401, env, request, "session_invalid");

  const hash = await sha256Hex(token);
  const row = await env.DB.prepare("select token_hash, refresh_hash, user_id, expires_at, refresh_expires_at from sessions where refresh_hash = ?")
    .bind(hash).first();
  if (!row || row.refresh_expires_at <= now()) {
    if (row) await env.DB.prepare("delete from sessions where token_hash = ?").bind(row.token_hash).run();
    return fail("Sign in again.", 401, env, request, "session_invalid");
  }

  const user = await env.DB.prepare("select id, email from users where id = ?").bind(row.user_id).first();
  if (!user) return fail("Sign in again.", 401, env, request, "session_invalid");
  // A block placed since this device last signed in ends its session here too,
  // not only on its next request.
  if (await isBlocked(env, user.id)) {
    await env.DB.prepare("delete from sessions where user_id = ?").bind(user.id).run();
    return fail(blockedMessage(), 403, env, request, "blocked");
  }

  const renewed = await rotate(env, row.token_hash, user);
  if (!renewed) return fail("Sign in again.", 401, env, request, "session_invalid");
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
  const moved = await env.DB.prepare("update sessions set token_hash = ?, refresh_hash = ?, expires_at = ?, refresh_expires_at = ? where token_hash = ?")
    .bind(await sha256Hex(access), await sha256Hex(renew), stamp + ACCESS_SECONDS, stamp + REFRESH_SECONDS, previous).run();
  // Another request used this refresh token first: the pair invented here was
  // never stored, so it must not be handed out.
  if (!moved || !moved.meta || moved.meta.changes !== 1) return null;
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
  if (!session) return fail("Sign in again.", 401, env, request, "session_invalid");
  // Checked on every shelf request too, not only where a session is made: a
  // request already in flight when a block is placed must not get through.
  if (await isBlocked(env, session.user_id)) return fail(blockedMessage(), 403, env, request, "blocked");
  const row = await env.DB.prepare("select payload, saved_at, device_id from state where user_id = ?")
    .bind(session.user_id).first();
  if (!row) return json({}, 200, env, request);
  let payload = null;
  try { payload = JSON.parse(row.payload); } catch (error) { payload = null; }
  // No device id in the answer: which phone wrote the copy is this account's
  // business, and every other device would only learn it here.
  return json({ payload: payload, savedAt: row.saved_at }, 200, env, request);
}

async function writeState(request, env) {
  const session = await currentSession(request, env);
  if (!session) return fail("Sign in again.", 401, env, request, "session_invalid");
  if (await isBlocked(env, session.user_id)) return fail(blockedMessage(), 403, env, request, "blocked");
  const body = await readBody(request);
  const payload = body && body.payload;
  if (!payload || typeof payload !== "object") return fail("Nothing to save.", 400, env, request);

  let text;
  try { text = JSON.stringify(payload); } catch (error) { return fail("Nothing to save.", 400, env, request); }
  if (text.length > MAX_BODY) {
    return fail("This shelf is too large for the account. Remove a few books or shorten the notes, then sync again.", 413, env, request);
  }

  // The server time bounds the phone's clock (build #85): a phone far ahead
  // must not win "the account is newer" on every other device for ever.
  const server = now();
  const given = Number(body.savedAt);
  const stamp = Number.isFinite(given)
    ? Math.min(Math.max(Math.round(given), server - 300), server + 300)
    : server;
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

// MARK: - Admin

/// The account is blocked: the owner took it away, no device may use it.
async function isBlocked(env, userId) {
  const row = await env.DB.prepare("select user_id from blocks where user_id = ?").bind(userId).first();
  return Boolean(row);
}

function blockedMessage() {
  return "This account has been blocked.";
}

async function adminSession(request, env) {
  const raw = readCookie(request, ADMIN_COOKIE);
  if (!raw) return false;
  const hash = await sha256Hex(raw);
  const row = await env.DB.prepare("select expires_at from admin_sessions where token_hash = ?").bind(hash).first();
  if (!row) return false;
  if (row.expires_at <= now()) {
    await env.DB.prepare("delete from admin_sessions where token_hash = ?").bind(hash).run();
    return false;
  }
  return true;
}

async function handleAdmin(request, env, url, path) {
  const method = request.method;

  if (path === "/v1/admin/login" && method === "POST") {
    if (!sameOrigin(request)) return fail("Cross-origin request refused.", 403, env, request);
    if (!env.ADMIN_PASSWORD || String(env.ADMIN_PASSWORD).length < ADMIN_PASSWORD_MIN) {
      return fail("Admin sign-in is not set up on this server.", 503, env, request);
    }
    if (await throttled(request, env, "admin")) return fail("Too many attempts. Wait a few minutes and try again.", 429, env, request);
    const body = await readBody(request);
    const password = typeof (body && body.password) === "string" ? body.password : "";
    if (!password) return fail("Enter the admin password.", 400, env, request);
    if (!(await sameString(password, env.ADMIN_PASSWORD))) {
      return fail("That password is not correct.", 401, env, request);
    }
    const token = randomToken();
    const stamp = now();
    await env.DB.prepare("insert into admin_sessions (token_hash, created_at, expires_at) values (?, ?, ?)")
      .bind(await sha256Hex(token), stamp, stamp + ADMIN_SECONDS).run();
    const answer = new Response(null, { status: 204, headers: cors(env, request) });
    answer.headers.append("set-cookie", adminCookie(token, ADMIN_SECONDS));
    return answer;
  }

  if (!(await adminSession(request, env))) return fail("Sign in to the admin page first.", 401, env, request);

  if (path === "/v1/admin/logout" && method === "POST") {
    const raw = readCookie(request, ADMIN_COOKIE);
    if (raw) {
      await env.DB.prepare("delete from admin_sessions where token_hash = ?").bind(await sha256Hex(raw)).run();
    }
    const answer = new Response(null, { status: 204, headers: cors(env, request) });
    answer.headers.append("set-cookie", adminCookie("", 0));
    return answer;
  }

  if (path === "/v1/admin/accounts" && method === "GET") {
    const rows = await env.DB.prepare("select u.id, u.email, u.created_at, " +
      "(select count(*) from sessions s where s.user_id = u.id) as sessions, " +
      "(select saved_at from state st where st.user_id = u.id) as saved_at, " +
      "(select blocked_at from blocks b where b.user_id = u.id) as blocked_at " +
      "from users u order by u.created_at desc limit 500").all();
    const accounts = (rows.results || []).map(function (row) {
      return {
        id: row.id,
        email: row.email,
        createdAt: row.created_at,
        sessions: row.sessions,
        savedAt: row.saved_at || null,
        blocked: Boolean(row.blocked_at)
      };
    });
    return json({ accounts: accounts }, 200, env, request);
  }

  const match = path.match(/^\/v1\/admin\/accounts\/([^/]+)(\/block)?$/);
  if (!match) return fail("Unknown admin request.", 404, env, request);
  if (!sameOrigin(request)) return fail("Cross-origin request refused.", 403, env, request);

  const userId = decodeURIComponent(match[1]);
  const user = await env.DB.prepare("select id, email from users where id = ?").bind(userId).first();
  if (!user) return fail("That account no longer exists.", 404, env, request);

  if (match[2] === "/block" && method === "POST") {
    const body = await readBody(request);
    const blocked = Boolean(body && body.blocked);
    if (blocked) {
      await env.DB.prepare("insert into blocks (user_id, blocked_at) values (?, ?) " +
        "on conflict(user_id) do update set blocked_at = excluded.blocked_at").bind(user.id, now()).run();
      // Every signed-in device is signed out now rather than on its next sync.
      await env.DB.prepare("delete from sessions where user_id = ?").bind(user.id).run();
    } else {
      await env.DB.prepare("delete from blocks where user_id = ?").bind(user.id).run();
    }
    return json({ ok: true, blocked: blocked }, 200, env, request);
  }

  if (!match[2] && method === "DELETE") {
    await env.DB.prepare("delete from sessions where user_id = ?").bind(user.id).run();
    await env.DB.prepare("delete from state where user_id = ?").bind(user.id).run();
    await env.DB.prepare("delete from blocks where user_id = ?").bind(user.id).run();
    await env.DB.prepare("delete from users where id = ?").bind(user.id).run();
    return json({ ok: true }, 200, env, request);
  }

  return fail("Unknown admin request.", 404, env, request);
}

/// The owner's page. It is a plain page with the password field and the list of
/// accounts; everything it shows it reads from the routes above, so the page
/// itself holds no data.
function adminPage(env, request) {
  const html = `<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Cellu accounts</title>
<style>
:root{color-scheme:light dark;--line:#dcdad4;--muted:#77757d;--bad:#b3261e}
@media(prefers-color-scheme:dark){:root{--line:#33313a;--muted:#9a97a3;--bad:#ff8a80}}
*{box-sizing:border-box}
body{margin:0;font:16px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;background:#f6f5f2;color:#1c1b19}
@media(prefers-color-scheme:dark){body{background:#16151a;color:#ecebf0}}
main{max-width:46rem;margin:0 auto;padding:2rem 1.25rem 4rem}
h1{font-size:1.6rem;margin:0 0 .25rem}
p.lead{margin:0 0 1.5rem;color:var(--muted)}
section{border:1px solid var(--line);border-radius:12px;padding:1rem;margin:0 0 1rem}
input,button{font:inherit}
input{padding:.5rem .6rem;border:1px solid var(--line);border-radius:8px;background:transparent;color:inherit;width:100%}
button{padding:.45rem .8rem;border:1px solid var(--line);border-radius:8px;background:transparent;color:inherit;cursor:pointer}
button:hover{background:rgba(127,127,127,.12)}
button.danger{color:var(--bad);border-color:var(--bad)}
button[disabled]{opacity:.5;cursor:default}
.row{display:flex;gap:.5rem;align-items:center}
.row input{flex:1}
table{width:100%;border-collapse:collapse;font-size:.95rem}
th,td{text-align:left;padding:.55rem .35rem;border-bottom:1px solid var(--line);vertical-align:middle}
th{font-weight:600;color:var(--muted);font-size:.78rem;text-transform:uppercase;letter-spacing:.04em}
tr:last-child td{border-bottom:0}
td.actions{text-align:right;white-space:nowrap}
td.actions button{margin-left:.35rem}
.tag{display:inline-block;padding:.05rem .45rem;border-radius:999px;border:1px solid var(--bad);color:var(--bad);font-size:.78rem}
#status{min-height:1.5rem;margin:.5rem 0 1rem;color:var(--muted)}
#status.bad{color:var(--bad)}
.empty{color:var(--muted);padding:1rem .35rem !important}
</style>
<main>
<h1>Cellu accounts</h1>
<p class="lead">Every account on this server. Blocking one signs its devices out; deleting one removes the account and everything saved for it.</p>

<section id="signin">
  <form id="form" class="row">
    <input id="password" type="password" autocomplete="current-password" placeholder="Admin password" aria-label="Admin password" required>
    <button id="enter" type="submit">Sign in</button>
  </form>
</section>

<section id="accounts" hidden>
  <div class="row" style="justify-content:space-between;margin-bottom:.75rem">
    <strong>Accounts</strong>
    <span>
      <button id="refresh" type="button">Refresh</button>
      <button id="signout" type="button">Sign out</button>
    </span>
  </div>
  <table>
    <thead><tr><th>Email</th><th>Created</th><th>Devices</th><th></th></tr></thead>
    <tbody id="list"></tbody>
  </table>
</section>

<p id="status" role="status"></p>
</main>
<script>
var statusBox = document.getElementById("status");
var signin = document.getElementById("signin");
var accounts = document.getElementById("accounts");
var list = document.getElementById("list");
var form = document.getElementById("form");
var passwordField = document.getElementById("password");
var enterButton = document.getElementById("enter");
var refreshButton = document.getElementById("refresh");
var signOutButton = document.getElementById("signout");

function say(text, bad) {
  statusBox.textContent = text || "";
  statusBox.className = bad ? "bad" : "";
}

function show(signedIn) {
  signin.hidden = signedIn;
  accounts.hidden = !signedIn;
}

async function api(path, options) {
  var settings = Object.assign({ credentials: "same-origin", headers: { "content-type": "application/json" } }, options || {});
  var response = await fetch("/" + path, settings);
  var body = null;
  try { body = await response.json(); } catch (error) { body = null; }
  if (!response.ok) {
    var problem = new Error((body && body.error) || "The account server answered " + response.status + ".");
    problem.status = response.status;
    throw problem;
  }
  return body;
}

function when(seconds) {
  if (!seconds) return "never";
  return new Date(seconds * 1000).toLocaleDateString(undefined, { year: "numeric", month: "short", day: "numeric" });
}

function devices(count) {
  if (!count) return "none";
  return count === 1 ? "1 device" : count + " devices";
}

function render(items) {
  list.textContent = "";
  if (!items.length) {
    var empty = document.createElement("tr");
    var cell = document.createElement("td");
    cell.colSpan = 4;
    cell.className = "empty";
    cell.textContent = "No accounts yet.";
    empty.appendChild(cell);
    list.appendChild(empty);
    return;
  }
  items.forEach(function (account) {
    var row = document.createElement("tr");

    var email = document.createElement("td");
    email.textContent = account.email;
    if (account.blocked) {
      var tag = document.createElement("span");
      tag.className = "tag";
      tag.textContent = "blocked";
      email.appendChild(document.createTextNode(" "));
      email.appendChild(tag);
    }

    var made = document.createElement("td");
    made.textContent = when(account.createdAt);

    var count = document.createElement("td");
    count.textContent = devices(account.sessions);

    var actions = document.createElement("td");
    actions.className = "actions";

    var toggle = document.createElement("button");
    toggle.type = "button";
    toggle.textContent = account.blocked ? "Unblock" : "Block";
    toggle.addEventListener("click", function () { setBlocked(account, !account.blocked, toggle); });

    var remove = document.createElement("button");
    remove.type = "button";
    remove.className = "danger";
    remove.textContent = "Delete";
    remove.addEventListener("click", function () { removeAccount(account, remove); });

    actions.appendChild(toggle);
    actions.appendChild(remove);
    row.appendChild(email);
    row.appendChild(made);
    row.appendChild(count);
    row.appendChild(actions);
    list.appendChild(row);
  });
}

async function load() {
  try {
    var answer = await api("v1/admin/accounts");
    render(answer.accounts || []);
    show(true);
  } catch (error) {
    if (error.status === 401) { show(false); return; }
    say(error.message, true);
  }
}

async function setBlocked(account, blocked, button) {
  button.disabled = true;
  try {
    await api("v1/admin/accounts/" + encodeURIComponent(account.id) + "/block", {
      method: "POST",
      body: JSON.stringify({ blocked: blocked })
    });
    say(blocked
      ? "Blocked " + account.email + ". Its devices were signed out."
      : "Unblocked " + account.email + ". It can sign in again.");
  } catch (error) {
    say(error.message, true);
  }
  button.disabled = false;
  await load();
}

async function removeAccount(account, button) {
  if (!confirm("Delete " + account.email + " and everything saved for it? This cannot be undone.")) return;
  button.disabled = true;
  try {
    await api("v1/admin/accounts/" + encodeURIComponent(account.id), { method: "DELETE" });
    say("Deleted " + account.email + ".");
  } catch (error) {
    say(error.message, true);
  }
  button.disabled = false;
  await load();
}

form.addEventListener("submit", async function (event) {
  event.preventDefault();
  enterButton.disabled = true;
  try {
    await api("v1/admin/login", { method: "POST", body: JSON.stringify({ password: passwordField.value }) });
    passwordField.value = "";
    say("");
    await load();
  } catch (error) {
    say(error.message, true);
  }
  enterButton.disabled = false;
});

refreshButton.addEventListener("click", function () { say(""); load(); });

signOutButton.addEventListener("click", async function () {
  try { await api("v1/admin/logout", { method: "POST" }); } catch (error) { /* already out */ }
  show(false);
  say("");
});

load();
</script>
</html>`;
  const headers = { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" };
  return new Response(html, { status: 200, headers: headers });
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

/// Two strings that compare the same way whatever they are, so the time a
/// comparison takes says nothing about how much of the password was right.
async function sameString(a, b) {
  const [left, right] = await Promise.all([sha256Hex(String(a)), sha256Hex(String(b))]);
  let difference = 0;
  for (let i = 0; i < left.length; i += 1) difference |= left.charCodeAt(i) ^ right.charCodeAt(i);
  return difference === 0;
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

/// One key per address and route, counted in D1 over a ten-minute window, so
/// the count survives a restart and every isolate sees the same one. A row is
/// written per attempt and the old ones are cleared as they are read, so the
/// table cannot grow for an address that stops trying.
async function throttled(request, env, name) {
  const address = request.headers.get("cf-connecting-ip") || "unknown";
  const key = address + ":" + name;
  const stamp = now();
  const since = stamp - 600;
  await env.DB.prepare("delete from attempts where at < ?").bind(since).run();
  const row = await env.DB.prepare("select count(*) as count from attempts where key = ? and at >= ?")
    .bind(key, since).first();
  const count = row && row.count ? Number(row.count) : 0;
  if (count >= 12) return true;
  await env.DB.prepare("insert into attempts (key, at) values (?, ?)").bind(key, stamp).run();
  return false;
}

function readCookie(request, name) {
  const header = request.headers.get("cookie") || "";
  const wanted = name + "=";
  const parts = header.split(";");
  for (let i = 0; i < parts.length; i += 1) {
    const part = parts[i].trim();
    if (part.indexOf(wanted) === 0) return decodeURIComponent(part.slice(wanted.length));
  }
  return "";
}

function adminCookie(value, maxAge) {
  return ADMIN_COOKIE + "=" + encodeURIComponent(value) + "; Path=/; Max-Age=" + maxAge +
    "; HttpOnly; Secure; SameSite=Strict";
}

/// A request from the page the owner opened. A browser sends Origin on a
/// cross-site form post; a request without one is a script, which has to be
/// allowed for `curl` and the app.
function sameOrigin(request) {
  const origin = request.headers.get("origin");
  if (!origin) return true;
  try {
    return new URL(origin).host === new URL(request.url).host;
  } catch (error) {
    return false;
  }
}

/// A list of the origins that may read these answers from a web page.
///
/// A list, not `*`: nothing on this server needs to be read by an arbitrary
/// site, and an open origin lets any page spend an anonymous visitor's
/// sign-ups. The app does not use CORS at all; the list is here for a page of
/// the owner's own that might.
function allowedOrigin(env, origin) {
  const list = String((env && env.ALLOWED_ORIGIN) || "")
    .split(",")
    .map(function (one) { return one.trim(); })
    .filter(Boolean);
  if (!origin) return null;
  return list.indexOf(origin) === -1 ? null : origin;
}

function cors(env, request) {
  const allowed = allowedOrigin(env, request && request.headers ? request.headers.get("origin") : null);
  const headers = {
    "access-control-allow-methods": "GET, POST, PUT, DELETE, OPTIONS",
    "access-control-allow-headers": "authorization, content-type",
    "access-control-max-age": "86400",
    "vary": "origin",
    "cache-control": "no-store"
  };
  // No origin allowed means no header at all, which a browser reads as "not
  // for you".
  if (allowed) headers["access-control-allow-origin"] = allowed;
  return headers;
}

function json(value, status, env, request) {
  const headers = cors(env, request);
  headers["content-type"] = "application/json; charset=utf-8";
  return new Response(JSON.stringify(value), { status: status, headers: headers });
}

function fail(message, status, env, request, code) {
  // The code is what the app acts on (build #85); the sentence is for people.
  const body = { error: message };
  if (code) body.code = code;
  return json(body, status, env, request);
}
