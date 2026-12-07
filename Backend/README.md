# The Books account server

A Cloudflare Worker over a D1 database: the one place an account lives, so the shelf, the notes and the
settings follow a person to another iPhone. It is not part of the app target — the app only knows its
address.

## What it speaks

| Request | Body | Answer |
|---|---|---|
| `POST /v1/signup` | `{email, password}` | `201 {token, refreshToken, expiresAt, user}` |
| `POST /v1/login` | `{email, password}` | `200` the same shape; `403` when the account is blocked |
| `POST /v1/refresh` | `{refreshToken}` | `200` new pair; the old one stops working |
| `POST /v1/logout` | — (Bearer) | `204` |
| `GET /v1/state` | — (Bearer) | `{payload, savedAt}`, or `{}` if never written |
| `PUT /v1/state` | `{payload, savedAt, device}` | `204` |
| `GET /v1/health` | — | `{ok: true}` |

Errors are `{error: "a sentence for the person using the app"}` with a matching status. Passwords are kept
as PBKDF2-SHA256 hashes (100,000 iterations — the ceiling Workers put on `deriveBits` — with a 16-byte
salt); sessions are kept as the SHA-256 of their tokens, so a copy of the database cannot be replayed.
`savedAt` and `expiresAt` are Unix seconds. The iteration count travels inside each stored hash, so raising
it later still verifies old passwords.

## The owner's page — `/admin`

Open `https://<worker>/admin` in a browser. It asks for the admin password, then lists every account with
its sign-up date and how many devices are signed in. Each row has **Block**/**Unblock** and **Delete**:

- **Block** stops the account signing in and deletes its sessions, so every device using it is signed out
  at that moment. The app then stands on its sign-in page, and signing in answers "This account has been
  blocked." **Unblock** removes the block; the account can sign in again. Nothing it saved is touched.
- **Delete** removes the account, its sessions, its saved shelf and its block. It cannot be undone.

The page's own routes, all under the admin cookie (`silo_admin`, HttpOnly, Secure, SameSite=Strict, twelve
hours):

| Request | Body | Answer |
|---|---|---|
| `POST /v1/admin/login` | `{password}` | `204` + cookie; `401` wrong password; `503` if `ADMIN_PASSWORD` is unset |
| `POST /v1/admin/logout` | — | `204`, cookie cleared |
| `GET /v1/admin/accounts` | — | `{accounts: [{id, email, createdAt, sessions, savedAt, blocked}]}` |
| `POST /v1/admin/accounts/:id/block` | `{blocked: true\|false}` | `{ok, blocked}` |
| `DELETE /v1/admin/accounts/:id` | — | `{ok}` |

The password is a Worker secret, never a value in this repository:

```
npx.cmd wrangler secret put ADMIN_PASSWORD --config wrangler.toml
```

Attempts are limited to 12 per address per ten minutes, counted in the `attempts` table rather than in one
Worker's memory, so the limit survives a restart and an attack from many addresses is counted from each one
— but a password of a few characters is still guessable at HTTP speed, so make `ADMIN_PASSWORD` long and
random (a generated 32-character string, not a word). It must be at least eight characters, or the page
answers that admin sign-in is not set up. A request carrying a foreign `Origin` is refused.
Until the secret is set the page loads but sign-in answers that admin sign-in is not set up, so deploying
before setting it is safe.

## Cross-origin access

`ALLOWED_ORIGIN` in `wrangler.toml` is a comma-separated list of the page origins allowed to read this
server, and it is empty: the app sends no `Origin` and needs no CORS. An entry means a page of your own can
call the API from a browser. Never set it to `*` — that lets any site spend an anonymous visitor's
sign-ups and probe `/v1/health` for free.

## Errors

A 500 answers "The account server had a problem. Try again." and nothing more; the stack trace goes to
`wrangler tail`, not to the caller.

The `blocks` and `admin_sessions` tables are created by the Worker on its first request if they are missing,
so a database made before this page needs no manual migration; `schema.sql` has them for a fresh one.

## Where it runs

Deployed to the account that holds this repository, with `wrangler.toml` as the only description of it:

| | | |
|---|---|---|
| Worker | `silo-api` → https://silo-api.iadvocay.workers.dev |
| Database | D1 `silo`, `16dbd008-e080-4bd3-a4c8-fa3316d08cc6`, region WEUR |
| Custom domain | `api.gralb.de`, attached and provisioned, but it only answers once `gralb.de` is delegated to Cloudflare |

That last row is the catch: the zone `gralb.de` sits in Cloudflare with all its records, while the `.de`
registry currently answers NXDOMAIN for the name — the registrar still points `gralb.de` at
`ns1/ns2.dns-parking.com`. Fix the nameservers at the registrar (Cloudflare wants `coby.ns.cloudflare.com`
and `peaches.ns.cloudflare.com`) and `api.gralb.de` starts working with nothing to redeploy. Until then the
`workers.dev` address above is the one to type into Account → Account server.

### Deploying again

```powershell
$env:CLOUDFLARE_API_TOKEN = "<token with Workers Scripts:Edit and D1:Edit>"
$env:CLOUDFLARE_ACCOUNT_ID = "9568e14859981d3691b01ca9bf197609"
npx.cmd --prefix silo-ios/Backend wrangler deploy --config silo-ios/Backend/wrangler.toml
```

Always pass `--config`: run from the repository root without it, `wrangler` picks up the root
`wrangler.jsonc`, which belongs to TradeDesk, and deploys that Worker instead. The same applies to
`wrangler d1 execute`: name the config, or run the command from this folder.

For a fresh Cloudflare account the whole setup is:

```
npx.cmd wrangler login
npx.cmd wrangler d1 create silo           # paste the database_id into wrangler.toml
npx.cmd wrangler d1 execute silo --remote --file=schema.sql
npx.cmd wrangler secret put ADMIN_PASSWORD
npx.cmd wrangler deploy
```

## Try it without deploying

```
node test/run.mjs
```

The harness runs the worker against real SQLite through `node:sqlite`: signup, duplicate signup, wrong
password, unknown email, sign-in, save and read the shelf, a second account that cannot read the first
shelf, refresh rotation, sign-out, the size limit, and the owner's page — a wrong admin password, the
account list, blocking (the session and the sign-in are refused), unblocking, and deleting an account
(its sign-in, its session and its row are gone). The same sequence has been run against the deployed
Worker with `curl`/`fetch` — 22 checks, all green — which is how the Workers limit on PBKDF2 iterations
was found. The harness sets `ADMIN_PASSWORD` itself; there is no default.

## Limits worth knowing

- A shelf is refused above 900 KB (`413`). D1 rows top out around 1 MB.
- Sign-in and sign-up allow 12 attempts per IP per ten minutes, best-effort per server isolate. Add a
  Cloudflare rate-limiting rule on `/v1/login` and `/v1/signup` if the account ever gets attention.
- Free plan: 100,000 requests a day and 5 GB of D1 storage, far beyond a phone-sized shelf.
