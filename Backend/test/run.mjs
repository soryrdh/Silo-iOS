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
const env = { DB: adapter(db), ALLOWED_ORIGIN: "*" };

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
  return { status: response.status, body: body };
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
check("the same email cannot sign up twice", again.status === 409, again.body);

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

const other = await call("/v1/signup", { method: "POST", body: { email: "other@example.com", password: "another pass" } });
const otherRead = await call("/v1/state", bearer(other.body.token));
check("one account cannot read another shelf", otherRead.status === 200 && !otherRead.body.payload, otherRead.body);

const noToken = await call("/v1/state");
check("no token is refused", noToken.status === 401, noToken.body);

const renewed = await call("/v1/refresh", { method: "POST", body: { refreshToken: login.body.refreshToken } });
check("a refresh issues new tokens", renewed.status === 200 && renewed.body.token !== login.body.token, renewed.body);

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

console.log("");
console.log(failures === 0 ? "all checks passed" : failures + " checks failed");
process.exit(failures === 0 ? 0 : 1);
