// Runs the worker against a real SQLite database through node:sqlite, so the
// schema, the SQL and the token flow are exercised without a Cloudflare
// account. `npm test`.
import { DatabaseSync } from "node:sqlite";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import worker from "../src/worker.js";

const here = dirname(fileURLToPath(import.meta.url));
const schema = readFileSync(join(here, "..", "schema.sql"), "utf8");

function adapter(db) {
  return {
    prepare(sql) {
      return {
        args: [],
        bind(...args) { this.args = args; return this; },
        all() { return { results: db.prepare(sql).all(...this.args) }; },
        first() {
          const row = db.prepare(sql).get(...this.args);
          return row === undefined ? null : row;
        },
        run() {
          const info = db.prepare(sql).run(...this.args);
          return { success: true, meta: { changes: info.changes } };
        }
      };
    }
  };
}

const db = new DatabaseSync(":memory:");
db.exec(schema);
const env = { DB: adapter(db), ALLOWED_ORIGIN: "*", ADMIN_PASSWORD: "owner-pass" };

let failures = 0;
function check(label, condition, detail) {
  if (condition) {
    console.log("ok   " + label);
  } else {
    failures += 1;
    console.log("FAIL " + label + (detail === undefined ? "" : " -> " + JSON.stringify(detail)));
  }
}

async function call(path, options = {}) {
  const headers = Object.assign({ "content-type": "application/json" }, options.headers || {});
  const request = new Request("https://api.gralb.de" + path, {
    method: options.method || "GET",
    headers: headers,
    body: options.body === undefined ? undefined : JSON.stringify(options.body)
  });
  const response = await worker.fetch(request, env);
  let body = null;
  const text = await response.text();
  if (text) { try { body = JSON.parse(text); } catch (error) { body = text; } }
  const setCookie = response.headers.get("set-cookie");
  return { status: response.status, body: body, cookie: setCookie ? setCookie.split(";")[0] : null };
}

function bearer(token) { return { headers: { authorization: "Bearer " + token } }; }

const home = await call("/");
check("the address answers a browser", home.status === 200 && typeof home.body === "string" && home.body.includes("Books account"), home.status);

const health = await call("/v1/health");
check("health answers", health.status === 200 && health.body.ok === true, health.body);

const wrongShape = await call("/v1/signup", { method: "POST", body: { email: "x", password: "123" } });
check("signup rejects a short password", wrongShape.status === 400, wrongShape.body);

const first = await call("/v1/signup", { method: "POST", body: { email: " Reader@Example.com ", password: "correct horse" } });
check("signup answers 201", first.status === 201, first.body);
check("signup normalizes the email", first.body.user && first.body.user.email === "reader@example.com", first.body.user);
check("signup returns both tokens", Boolean(first.body.token && first.body.refreshToken), Object.keys(first.body));
const token = first.body.token;

const again = await call("/v1/signup", { method: "POST", body: { email: "reader@example.com", password: "correct horse" } });
check("the same email and password signs in instead of saying it is taken", again.status === 200 && Boolean(again.body.token), again.body);

const taken = await call("/v1/signup", { method: "POST", body: { email: "reader@example.com", password: "not the password" } });
check("a taken email reads like any wrong password", taken.status === 401 && /do not match/.test(taken.body.error || ""), taken.body);

const bad = await call("/v1/login", { method: "POST", body: { email: "reader@example.com", password: "nope" } });
check("a wrong password is refused", bad.status === 401, bad.body);

const stranger = await call("/v1/login", { method: "POST", body: { email: "nobody@example.com", password: "whatever" } });
check("an unknown email reads the same", stranger.status === 401, stranger.body);

const login = await call("/v1/login", { method: "POST", body: { email: "reader@example.com", password: "correct horse" } });
check("a good password signs in", login.status === 200 && Boolean(login.body.token), login.body);

const empty = await call("/v1/state", bearer(token));
check("a fresh account has no shelf", empty.status === 200 && !empty.body.payload, empty.body);

const envelope = { version: 1, device: "phone", savedAt: 760000000, state: { silos: [{ name: "Reading" }] } };
const saved = await call("/v1/state", {
  method: "PUT",
  headers: { authorization: "Bearer " + token },
  body: { payload: envelope, savedAt: 760000000, device: "phone" }
});
check("a shelf saves", saved.status === 204, saved.body);

const read = await call("/v1/state", bearer(token));
check("the shelf reads back unchanged", read.status === 200 && JSON.stringify(read.body.payload) === JSON.stringify(envelope), read.body);
check("the shelf keeps its time", read.body.savedAt === 760000000, read.body.savedAt);
check("the shelf does not name the device that wrote it", read.body.device === undefined, read.body);

const other = await call("/v1/signup", { method: "POST", body: { email: "other@example.com", password: "another pass" } });
const otherRead = await call("/v1/state", bearer(other.body.token));
check("one account cannot read another shelf", otherRead.status === 200 && !otherRead.body.payload, otherRead.body);

const noToken = await call("/v1/state");
check("no token is refused", noToken.status === 401, noToken.body);

const renewed = await call("/v1/refresh", { method: "POST", body: { refreshToken: login.body.refreshToken } });
check("a refresh issues new tokens", renewed.status === 200 && renewed.body.token !== login.body.token, renewed.body);

const replay = await call("/v1/refresh", { method: "POST", body: { refreshToken: login.body.refreshToken } });
check("a refresh token works only once", replay.status === 401, replay.body);

const stale = await call("/v1/state", bearer(login.body.token));
check("the replaced token stops working", stale.status === 401, stale.body);

const fresh = await call("/v1/state", bearer(renewed.body.token));
check("the renewed token reads the shelf", fresh.status === 200 && Boolean(fresh.body.payload), fresh.body);

const out = await call("/v1/logout", { method: "POST", headers: { authorization: "Bearer " + renewed.body.token } });
check("signing out answers 204", out.status === 204, out.body);

const afterOut = await call("/v1/state", bearer(renewed.body.token));
check("a signed-out token is refused", afterOut.status === 401, afterOut.body);

const tooBig = await call("/v1/state", {
  method: "PUT",
  headers: { authorization: "Bearer " + token },
  body: { payload: { notes: "x".repeat(1000000) }, savedAt: 1 }
});
check("an oversized shelf is refused", tooBig.status === 413, tooBig.status);

// MARK: - The owner's page

const page = await call("/admin");
check("the admin page answers a browser", page.status === 200 && typeof page.body === "string" && page.body.includes("Cellu accounts"), page.status);

const noAdmin = await call("/v1/admin/accounts");
check("the account list needs the admin password", noAdmin.status === 401, noAdmin.body);

const wrongAdmin = await call("/v1/admin/login", { method: "POST", body: { password: "not-it" } });
check("a wrong admin password is refused", wrongAdmin.status === 401, wrongAdmin.body);

const adminIn = await call("/v1/admin/login", { method: "POST", body: { password: "owner-pass" } });
check("the admin password signs in", adminIn.status === 204 && Boolean(adminIn.cookie), adminIn);
const adminCookie = adminIn.cookie;

async function adminCall(path, options = {}) {
  const headers = Object.assign({ cookie: adminCookie }, options.headers || {});
  return call(path, Object.assign({}, options, { headers: headers }));
}

const list = await adminCall("/v1/admin/accounts");
check("the page lists every account", list.status === 200 && list.body.accounts.length === 2, list.body);
const readerRow = list.body.accounts.find((account) => account.email === "reader@example.com");
const otherRow = list.body.accounts.find((account) => account.email === "other@example.com");
check("an account starts unblocked", readerRow && readerRow.blocked === false, readerRow);
check("an account shows its devices", readerRow && readerRow.sessions >= 1, readerRow);

const block = await adminCall("/v1/admin/accounts/" + readerRow.id + "/block", { method: "POST", body: { blocked: true } });
check("an account blocks", block.status === 200 && block.body.blocked === true, block.body);

const blockedToken = await call("/v1/state", bearer(token));
check("a blocked account's session is refused at once", blockedToken.status === 401, blockedToken.body);

const blockedLogin = await call("/v1/login", { method: "POST", body: { email: "reader@example.com", password: "correct horse" } });
check("a blocked account cannot sign in", blockedLogin.status === 403 && /blocked/.test(blockedLogin.body.error || ""), blockedLogin.body);

const stillThere = await adminCall("/v1/admin/accounts");
const blockedRow = stillThere.body.accounts.find((account) => account.id === readerRow.id);
check("a blocked account keeps its row and its shelf", blockedRow && blockedRow.blocked === true && Boolean(blockedRow.savedAt), blockedRow);

const unblock = await adminCall("/v1/admin/accounts/" + readerRow.id + "/block", { method: "POST", body: { blocked: false } });
check("an account unblocks", unblock.status === 200 && unblock.body.blocked === false, unblock.body);

const backIn = await call("/v1/login", { method: "POST", body: { email: "reader@example.com", password: "correct horse" } });
check("an unblocked account signs in again", backIn.status === 200 && Boolean(backIn.body.token), backIn.body);

const removed = await adminCall("/v1/admin/accounts/" + otherRow.id, { method: "DELETE" });
check("an account deletes", removed.status === 200 && removed.body.ok === true, removed.body);

const goneLogin = await call("/v1/login", { method: "POST", body: { email: "other@example.com", password: "another pass" } });
check("a deleted account cannot sign in", goneLogin.status === 401, goneLogin.body);

const goneState = await call("/v1/state", bearer(other.body.token));
check("a deleted account's session is refused", goneState.status === 401, goneState.body);

const afterDelete = await adminCall("/v1/admin/accounts");
check("a deleted account leaves the list", afterDelete.body.accounts.length === 1 && afterDelete.body.accounts[0].email === "reader@example.com", afterDelete.body.accounts);

const adminOut = await adminCall("/v1/admin/logout", { method: "POST" });
check("the admin page signs out", adminOut.status === 204, adminOut.body);
const afterAdminOut = await adminCall("/v1/admin/accounts");
check("a signed-out admin cookie is refused", afterAdminOut.status === 401, afterAdminOut.body);

console.log("");
console.log(failures === 0 ? "all checks passed" : failures + " checks failed");
process.exit(failures === 0 ? 0 : 1);
