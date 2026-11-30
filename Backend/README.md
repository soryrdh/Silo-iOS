# The Books account server

A Cloudflare Worker over a D1 database: the one place an account lives, so the shelf, the notes and the
settings follow a person to another iPhone. It is not part of the app target — the app only knows its
address.

## What it speaks

| Request | Body | Answer |
|---|---|---|
| `POST /v1/signup` | `{email, password}` | `201 {token, refreshToken, expiresAt, user}` |
| `POST /v1/login` | `{email, password}` | `200` the same shape |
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

## Where it runs

Deployed to the account that holds this repository, with `wrangler.toml` as the only description of it:

| | |
|---|---|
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
npx.cmd wrangler deploy
```

## Try it without deploying

```
node test/run.mjs
```

The harness runs the worker against real SQLite through `node:sqlite`: signup, duplicate signup, wrong
password, unknown email, sign-in, save and read the shelf, a second account that cannot read the first
shelf, refresh rotation, sign-out, and the size limit. The same sequence has been run against the deployed
Worker with `curl`/`fetch` — 22 checks, all green — which is how the Workers limit on PBKDF2 iterations
was found.

## Limits worth knowing

- A shelf is refused above 900 KB (`413`). D1 rows top out around 1 MB.
- Sign-in and sign-up allow 12 attempts per IP per ten minutes, best-effort per server isolate. Add a
  Cloudflare rate-limiting rule on `/v1/login` and `/v1/signup` if the account ever gets attention.
- Free plan: 100,000 requests a day and 5 GB of D1 storage, far beyond a phone-sized shelf.
