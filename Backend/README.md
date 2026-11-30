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
as PBKDF2-SHA256 hashes (210,000 iterations, 16-byte salt); sessions are kept as the SHA-256 of their
tokens, so a copy of the database cannot be replayed. `savedAt` and `expiresAt` are Unix seconds.

## Deploy it

Once, from this folder, with a Cloudflare account that holds the domain:

```
npx.cmd wrangler login
npx.cmd wrangler d1 create silo
# paste the printed database_id into wrangler.toml
npx.cmd wrangler d1 execute silo --remote --file=schema.sql
npx.cmd wrangler deploy
```

`wrangler deploy` prints an address like `silo-api.<account>.workers.dev`, which already works. For a
domain, either add a custom domain to the Worker (Settings → Domains & Routes → Add custom domain, e.g.
`api.grabl.de`) or uncomment the `[[routes]]` block in `wrangler.toml` and deploy again. Then type that
address into Account → Account server in the app.

## Try it without deploying

```
node test/run.mjs
```

The harness runs the worker against real SQLite through `node:sqlite`: signup, duplicate signup, wrong
password, unknown email, sign-in, save and read the shelf, a second account that cannot read the first
shelf, refresh rotation, sign-out, and the size limit.

## Limits worth knowing

- A shelf is refused above 900 KB (`413`). D1 rows top out around 1 MB.
- Sign-in and sign-up allow 12 attempts per IP per ten minutes, best-effort per server isolate. Add a
  Cloudflare rate-limiting rule on `/v1/login` and `/v1/signup` if the account ever gets attention.
- Free plan: 100,000 requests a day and 5 GB of D1 storage, far beyond a phone-sized shelf.
