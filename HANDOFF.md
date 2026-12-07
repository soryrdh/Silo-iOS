# Silo — handoff brief

Everything another agent (Claude Code, Codex, Cursor, Gemini CLI…) needs to keep working on this project.
Paste this file into the new agent's first message, or tell it: "read HANDOFF.md first".

## What the project is

**Silo** — an original iOS browser built on WKWebView (SwiftUI, iOS 17+), packaged as an unsigned IPA by
GitHub Actions. It is *not* a clone of any existing app; it was built from scratch from screenshots and
requirements. Name and code are original.

Purpose: per-silo isolation. Each silo has its own cookie/store, proxy, persona (locale, time zone,
language, keyboard), user agent, and anti-fingerprinting settings.

## Where things live

| Path | What |
|---|---|
| `silo-ios/Silo/` | App source (SwiftUI + WKWebView). This is the only source that matters. |
| `silo-ios/project.yml` | XcodeGen spec. `sources: - path: Silo` auto-includes new files. |
| `silo-ios/artifacts/Silo-unsigned.ipa` | Latest built IPA. |
| `.github/workflows/ios.yml` | CI: builds `Silo/**` with `CODE_SIGNING_ALLOWED=NO`. Exists only in the GitHub repo, not here. |
| `ios-native/`, `android-native/` | Unrelated TradeDesk project. Ignore. |
| `.cloud-attachments/` | Screenshots used as UI references. |

GitHub: `https://github.com/aloayeigueh-stack/Silo-iOS` (branch `main`). Credentials are in the Windows
git credential manager — the local clone/push already works, no token in any file.

## Build and ship loop (no Mac available)

**Current build: #136 / 20.5** (md5 `60ad1c31069313154191887a241106de`) — the owner rolled back to it on
2026-12-07; #132 / 21.5 is superseded, not withdrawn from GitHub. **Rule: every source change ships in the same turn.** Any edit under `silo-ios/Silo/` (or `project.yml`) is
mirrored to `github.com/aloayeigueh-stack/Silo-iOS` `main`, the Actions run is polled to `success`, and the
new unsigned IPA is downloaded over the old one at `silo-ios/artifacts/Silo-unsigned.ipa` and copied to
`G:\My Drive\Cellu.ipa` — that one file, overwritten in place, its md5 checked against the downloaded
build. A change that only
exists on this machine is not done. The only exception is the user explicitly saying not to build.

The developer machine is Windows with Git Bash. There is **no Xcode, no simulator, no iPhone** — nothing
can be run locally. The only loop is: edit → push → GitHub Actions builds → download IPA → sideload.

```bash
# push: mirror local source into a fresh clone, then push
TMP=$(mktemp -d)
git clone https://github.com/aloayeigueh-stack/Silo-iOS.git "$TMP/repo"
rm -rf "$TMP/repo/Silo"
cp -r silo-ios/Silo "$TMP/repo/Silo"
cp silo-ios/project.yml "$TMP/repo/project.yml"
cd "$TMP/repo"
git -c user.name="Aloaye" -c user.email="aloayeigueh@icloud.com" add -A
git -c user.name="Aloaye" -c user.email="aloayeigueh@icloud.com" commit -m "…"
git push origin main
```

Then poll the run (`/actions/runs?per_page=1`) and download the artifact via its `archive_download_url`,
copying it to `silo-ios/artifacts/Silo-unsigned.ipa` and `/g/My Drive/Cellu.ipa`.

**The version is bumped in the same commit as the change.** `project.yml`'s `MARKETING_VERSION` is the
single copy — it lands in `CFBundleShortVersionString` and Settings → About shows it. It started at `1`
with build #89 and every shipped build adds `0.5`: 1, 1.5, 2, 2.5 … Bump it before pushing, and write the
new number into `## Current build` below.
The GitHub token is obtained without printing it:
`printf 'protocol=https\nhost=github.com\n\n' | git credential fill | sed -n 's/^password=//p'`.

## Architecture map

- `Silo/Store/SiloStore.swift` — silos list, default silo, per-install UA start and memory/rotation, direct-region probe cache,
  clear-data paths, storage measurement.
- `Silo/Models/Silo.swift` — the silo model; `matched(to:directRegion:)` resolves the persona.
- `Silo/Models/UserAgentPool.swift` — 76 distinct real iPhone/iOS Safari agents (iOS 12.0 → 27.0,
  iPhone SE and X onwards), plus `profile(at:device:)`, which seeds a Cellu's canvas/audio noise from its
  own device identity.
- `Silo/Models/FingerprintSettings.swift`, `ProxySettings.swift` (incl. `RegionMap`), `SearchEngine.swift`.
- `Silo/Models/ProxyDefaults.swift` — the built-in Mullvad relay list, its stable identifiers and its
  country/zone, seeded into `proxies.json` once by `SiloStore.seedBuiltInProxies()`.
- `Silo/Web/WebContainer.swift` — WKWebView wrapper, opaque background, full-bleed layout.
- `Silo/Web/Fingerprint.swift` — user script: always locale/time zone/language/UA; optional canvas, WebGL,
  audio, screen, hardware, device hardening.
- `Silo/Web/RuleBuilder.swift` — `Accept-Language` rewrite, tracker/ping rules.
- `Silo/Web/ProxyConfigurator.swift` — proxy application, `ProxyProbe.detect` / `.detectDirect`.
- `Silo/Views/` — `SiloListView` (home grid), `BrowserScreen` (full-screen page + single compact bottom
  bar), `SettingsView`, `FingerprintSettingsView`, `DefaultSiloView`, `SiloEditorView`, `StorageView`,
  `ProxyListView`, `KeyboardLanguageField` (`SiloTextField` overriding `textInputMode`).
- `Silo/Models/CelluCookies.swift` — the exported cookie file (`cookies`, optional `cache`, optional
  `siteStorage`; format `cellu-cookies-1`, or `-2` once it carries either extra).
- `Silo/Models/CelluCacheArchive.swift` — cached files, read and written by an **import** only; export never opens the cache folder (see #122).
  Export does not touch it: reading a live WebKit cache and encoding it is what ended the app on Export
  (builds #117–#120), so nothing in the export path may load cache bytes.
- `Silo/Models/CelluSiteStorage.swift` — the page-side sign-in state (localStorage, sessionStorage,
  IndexedDB per origin) and the scripts that read and write it.
- `Silo/Store/CelluSiteStorageRunner.swift` — the hidden `WKWebView` that runs those scripts in the Cellu's
  own data store. Owned by `SiloStore.siteStorageRunner` while it works; `finish()` stops it.

## Locked-in decisions (do not silently reverse)

- Anti-fingerprinting lives in **Settings → Anti-Fingerprinting**, not the silo editor. New silos follow the
  defaults; existing silos keep following them until edited (`Silo.usesFingerprintDefaults`,
  `FingerprintSettings.matches`). Changes there must affect existing silos.
- User agents rotate per silo and are remembered in `usedUserAgents`; none repeats until all are used, then
  the memory wipes. Rotation happens when the browser closes and when data is cleared. Past the pool the
  agent repeats, but the device identity does not (build #91).
- Each install starts at its own place in the pool: `SiloStore.poolStart` is FNV-1a over
  `UIDevice.identifierForVendor`, written to `silo.poolStart` once, and the two default Cellus sit half a
  pool apart. New Cellus take the nearest unseen position to that start, not a random one. Do not make that
  pick random again — a random pick is what handed the same first Cellu to three phones (build #93).
- Every silo has its own device identity: `Silo.deviceIdentity` is FNV-1a over its `id` and the reported
  agent, the editor shows it as `Device ID`, and `UserAgentPool.profile(at:device:)` derives the canvas and
  audio seeds from it. It is derived, never stored, so it survives sync and restore, cannot be inherited
  from a deleted silo's recycled `storageID`, and changes when the reported phone changes. Keep it derived.
- A Cellu can instead report no claimed phone at all: `Silo.deviceMode` ("Use this device, like a
  normal browser") clears every spoof, keeps the phone's own language and time zone on the device's own
  connection, and patches nothing. It is a separate browser profile, never a separate device — every
  Cellu in it shares the phone's fingerprint and therefore its visitor ID, and that is stated in the
  editor. Do not add per-Cellu visitor-ID separation on top of it; that is device-linkage evasion and was
  declined in #99.
- A Safari UA never names the phone model — only the iOS version. The pool therefore gives a phone several
  entries only where it really ran several releases, and every entry is a real release/model pair. The
  iPhone 6–8 families are deliberately absent from #98 on: a phone from 2014–2017 whose newest release is
  iOS 16 is the sort of agent a check can single out by its release alone. Do not put them back without a
  reason to believe traffic still carries them.
- Persona follows the proxy's exit region when there is a proxy, and **only** then. A Cellu with no proxy
  reports the phone's own language, region and real `TimeZone.current` — the values Safari reports on that
  connection — and gets no `localePatch`/`timezonePatch` at all. Neither `Locale.current.region` (the
  region setting, #100) nor the direct probe's country (#101) may stand in for a location: both are guesses
  that disagree with the geo database a site scores the same address against, which is `timezone_mismatch`
  and a `vpn: true` on an untunnelled phone. `directRegion` is only for the keyboard language and for a
  proxy whose exit has not been detected yet. Nothing is user-picked anymore, and it is never left on the old
  `en_US`/`UTC` placeholder; a `UTC` zone reported by a probe is replaced by the country's own
  (build #95).
- The layout viewport is brought inside the claimed screen with WebKit's `pageZoom`, never by
  redefining `innerWidth`/`innerHeight` in JavaScript and never by letterboxing or horizontal scroll:
  `Fingerprint.viewportZoom` zooms in until both axes fit, clamps to 1–2, and only the spoof
  presentation, on a book that reports its agent, applies it (build #96).
- A claim may not outrun the engine: a new book is only ever handed a pool entry whose iOS major is at
  or below the app's own, because the spoof can fake values but not APIs the WebKit build does not have.
  WebGPU follows the same rule from the other side: native on claimed iOS 26+, absent before it
  (build #97).

- Clearing uses WebKit APIs only (`removeData(ofTypes:modifiedSince:)`, `remove(forIdentifier:)` after
  `fetchAllDataStoreIdentifiers`). Never delete files in `Library/WebKit` by hand.
- The Default Silo is a normal silo flagged by `defaultSiloID`, so it inherits storage/UA/clear behaviour.
- Storage sizes are measured from `Library/WebKit` and `Library/Caches` entries named after `storageID`
  (iOS exposes no WebKit size API).

## Export carries each site's saved sign-in (2026-12-06, shipped as build #118 / version 16.0, fixed in #119 / 16.5)

A cookie is not every site's sign-in: many keep a token in `localStorage`, and an imported Cellu had the
cookie but still showed the login form.

- **Export** reads local/session storage and IndexedDB for every host that appears in the Cellu's cookies,
  by opening that host at `https://` in a hidden web view **in the Cellu's own data store**, and writes the
  result into the file's `siteStorage`. Only hosts already in the cookie file are ever opened. Only the
  secure origin is read — an export must not make the trip over plain http.
- **Import** writes it back before the cookies (cache → storage → cookies), then opens any host that had a
  cookie but nothing readable (`openOnImport`), so that site signs in from its cookie.
- Files without `siteStorage` import exactly as before, and the `format` string stays `cellu-cookies-1`
  when the file carries neither cache nor storage.
- **Build #118 closed the app on Export.** The runner was held in a local variable only, so it was
  deallocated as the read started and its `deinit` called `stopLoading()` on a live navigation. #119 keeps
  the runner on the store, replaces `deinit` with `finish()`, and hands the cookie-and-cache file over
  *before* the page-storage read; the saved sign-ins rewrite the same file when they arrive. Never gate an
  export on a web view again.
- Not run on a device: whether a real site accepts the restored token, and whether the share sheet takes
  the rewritten file, are both unverified.

## Known constraints

- **Cannot become the iOS default browser**: the `com.apple.developer.web-browser` entitlement is Apple-granted
  and unavailable to sideloaded builds. Settings says so truthfully.
- Link handling works through `CFBundleURLTypes` (http/https) and `store.externalSilo`.
- Nothing has ever been run — no Mac/device/simulator. Compile + IPA packaging is the only verification.
  When the user reports a runtime bug, ask for the crash log or the exact steps; do not claim it is fixed.
- A previous crash on delete-silo / clear-data was fixed blind (deferred destructive UI actions with
  `DispatchQueue.main.async`, API-only clearing). Outcome on device is unconfirmed.

## A new install must sign in (2026-12-05, shipped as build #112 / version 13.0)

The request: any time the Cellu app is installed, the user must log in.

- **A fresh install starts signed out.** iOS keeps keychain items when an app is deleted, so the session
  saved by a previous install would otherwise let the new one open already signed in. `SyncEngine.init`
  now looks for `silo.sync.installed` in the preferences (which the system does remove with the app); when
  it is missing, the keychain session item and the preferences copy are deleted before the saved session
  is read, and the marker is written. A normal relaunch finds the marker and keeps the session, so a
  reinstall — not every launch — is what asks for the password.
- **The existing gate does the rest.** `RootView` already shows `LoginView(required: true)` while
  `sync.isSignedIn` is false (#111), so no view changed.
- **An update signs in once too**, because an install of #111 or earlier has no marker either. From this
  build on, only a reinstall signs the app out.
- Nothing on disk moves: the shelf, the notes and the settings stay where they are, and signing in finds them.

## The account admin page (2026-12-05, backend only — no app build)

`https://silo-api.iadvocay.workers.dev/admin` is the owner's page for the accounts: one password field, then
a table of every account with its sign-up date and how many devices are signed in, and **Block**/**Unblock**
and **Delete** on each row. Deployed as Worker version `29b80aa6-31e1-4fe1-ae34-c101803bfa88`; no Swift
changed, so the shipped IPA is still #111 / 12.5.

- **Blocking** deletes the account's sessions and refuses its sign-in (`403 "This account has been blocked."`).
  An already-installed app notices on its next sync: a refused token ends the session in `SyncEngine` and the
  gate from #111 takes over, so the sign-in page returns and a new attempt shows the blocked sentence. Nothing
  the account saved is touched, and **Unblock** lets it sign in again.
- **Deleting** removes the account row, its sessions, its saved shelf and its block. It cannot be undone.
- **Sign-in** is the Worker secret `ADMIN_PASSWORD` (set; the value is in the workspace
  `.secrets/cellu-admin.txt` — never print or commit it). On 2026-12-05 the owner replaced the generated
  password with a short one of their own choosing; the secret and `.secrets/cellu-admin.txt` were updated
  together, a live sign-in with it answers `204` and a wrong one `401`, and no code or deploy changed.
  The page's cookie is `silo_admin`,
  HttpOnly/Secure/SameSite=Strict, twelve hours; attempts are limited to 12 per IP per ten minutes, and a
  request carrying a foreign `Origin` is refused.
- **Two tables were added**: `blocks(user_id, blocked_at)` and `admin_sessions(token_hash, created_at,
  expires_at)`. The Worker creates them on its first request when they are missing, so the live database
  needed no manual migration; `Backend/schema.sql` has them for a fresh one.
- Routes: `POST /v1/admin/login` and `/v1/admin/logout`, `GET /v1/admin/accounts`,
  `POST /v1/admin/accounts/:id/block {blocked}`, `DELETE /v1/admin/accounts/:id`. The behaviour is written
  up in `Backend/README.md`.
- **Verified:** `node Backend/test/run.mjs` — 41 checks, all green, including a blocked account's session and
  sign-in refused, its row and shelf kept, unblock, delete, and a deleted account's session refused. Against
  the live Worker: `/admin` is `200 text/html` (7,931 bytes, inline script parses), the admin password answers
  `204` and a wrong one `401`, and `GET /v1/admin/accounts` answers `200` with the one production account,
  unblocked. The page's buttons were **not** clicked on the live server — nothing in production was blocked
  or deleted to test it; those transitions ran against real SQLite in the harness.

## Pitfalls already hit

- A stored property without a default breaks the memberwise `init`.
- **Never read the cache folder into an export.** A phone's WebKit cache is hundreds of megabytes, and the
  file would hold it twice (entries plus the JSON encoded from them). That is the close in #117–#120.
  Import may still write a cache from an older file; export may not produce one.
- Pushing several files through the GitHub API: each file's blob must be built from a copy freshly read at
  push time. A local file fetched before an edit and uploaded after it once replaced a whole `HANDOFF.md`
  with an older one (the #120 record was lost that way and re-written in #121).
- A `WKWebView` helper held only in a local variable is deallocated as soon as its call returns; a
  `deinit` that calls `stopLoading()` then cancels a live navigation. Hold the object for as long as its
  work lasts, and stop from an explicit method — this is exactly what closed the app on Export (#118).
- `UserAgentPool` entries must stay unique strings, or the "no repeat" promise weakens; check with:
  `node -e "…matchAll(/agent\(os: …"` (see repo history).
- XcodeGen picks up new files automatically; `project.yml` needs no edit per file.
- Removing a pool entry moves every later position. Check `shippedOrder`, `position(ofShippedSlot:)` and
  `silo.userAgentOrder` before cutting one, and say in the change note which Cellus land on a new phone.
## Rollback to build #136 / version 20.5 (2026-12-07) — the owner's call

The owner asked to go back to **#136 / 20.5**. Run 143 (`02a6cff`) finally went green on its rerun, but `main`
stays where it is (`453b5db`); nothing was reverted in git. The IPA was fetched again from release `build-136`
(asset `844367199`), checked against #136's recorded digest, and copied over `G:\My Drive\Cellu.ipa` and both
`silo-ios/artifacts/` copies: **2,101,383 bytes**, md5 `60ad1c31069313154191887a241106de`,
`CFBundleShortVersionString` **20.5**, bundle `org.iadvocacy.silo`, all three identical. The 21.5 build
(`a2189cc2…`) and the launch-crash plus store-isolation fixes are still on GitHub
(https://github.com/aloayeigueh-stack/Silo-IOS/releases/tag/build-142) if they are wanted back.
**The next build is 22.0** (versions only move forward). #132 / 21.5 record follows for history.

## Build #132 / version 21.5 (2026-12-07) — The launch crash, and every Cellu's own store

The app crashed on launch: `SiloStore.init` read the lazy `sessions` property (learning which books were
open), which built the whole browsing side during init. Fixed in `5472b8e` — `init` no longer touches
`sessions`; `BrowserSessions` records opens/closes through `SiloStore.openBook(_:)` / `closeBook(_:)` onto
`openBookIDs`, and `9d60dee` added those setters (run 139 failed to compile: `'openBookIDs' setter is
inaccessible`).

The owner's ask — "each Cellu completely new, isolated and unique" — added `02a6cff`: a recycled data store
is handed out only through `takeRecycledStore()`, which records the pending wipe *before* returning it, and
shelf hydration puts any book that arrives on a recycled store into `pendingWipes`. One file, +30/−5.

Version 21.0 → 21.5. Run `47877110762` (142, a rerun; 140/141 were cancelled in the runner queue) succeeded
with `9d60dee` — release `build-142`, asset `847167276`, IPA **2,117,540 bytes**, md5
`a2189cc29ae21f0f16e828257359f6ca`, `CFBundleShortVersionString` 21.5, Drive and both `silo-ios/artifacts/`
copies identical. The IPA comes from the release **asset API** with the token — the public
`releases/latest/download/` URL 404s because the repo is private. Run 143 (`02a6cff`) was cancelled in the
queue too; its rerun's result goes in the next entry. **Next version 22.0.** Nothing ran on a device.

The Worker half from #127 is still **not deployed** (8-character `ADMIN_PASSWORD` first).

## Build #128 / version 21.0 (2026-12-07) — A second read of the shipped code

The owner asked for another leaks-and-flaws pass over #127's tree, then "fix all". Twelve findings, all
closed in `cd1c4a0`.

- **Proxy passwords could reach the account.** `snapshot()` strips them, but `pushIfChanged` might push
  before the `apply()` strip, and `apply()` put account passwords back into `proxies.json`. The strip is in
  `snapshot()` now (one definition, every writer) and `apply()` never restores an incoming password.
- `CelluSiteStorage.isAllowedOrigin`: a bare `localhost` slipped past the `.local` test; IPv6 literals and
  numeric-address tricks (`2130706433`, `0x7f.1`) are refused too.
- The stale export-file sweep moved to `SiloStore.removeExportFiles`, called first in `startPostLaunchWork`,
  so Settings with no shelf never leaves one behind. The sign-in pass also re-checks the sheet in the writer.
- `flushBooks()` writes the shelf synchronously when the app leaves the foreground, as notes already did.
- `NSAllowsArbitraryLoads` → `NSAllowsArbitraryLoadsInWebContent`: pages keep plain http, the app's own
  requests (account server, exit-region probe) are https-only again.
- The launch watchdog that turned the region probe off stayed off for good; it is a per-launch skip now and
  `markLaunchHealthy` clears it.
- Store churn: store objects cached 6 deep with LRU release (`storeTouched`/`releaseColdStores`), recycled
  identifiers capped at 8 (the overflow is purged), and a one-time `fetchAllDataStoreIdentifiers` reconcile
  at launch purges identifiers no book owns. `wipeIfPending` now runs where the object is made.
- The direct-region probe only runs when a book actually uses the device's connection, so a Cellu with no
  proxy and "match my connection" off makes no third-party request at all.
- `panel()` presents from the window's root, refuses while another dialog is up or the app is backgrounded
  (answering "no"), answers and dismisses on backgrounding, and times out at ten minutes.

Version 20.5 → 21.0. Run 137 failed to compile (an observer capturing a later `alert`, a flag whose

declaration an edit dropped, and a `compactMap` binding a non-optional); `f5bce0c` fixed all three and
run `47811487105` (138) succeeded — artifact `16056965116`, IPA **2,116,650 bytes**, md5
`9b98aa31cd18c7aaebef70756ae42f5e`, `CFBundleShortVersionString` 21.0, Drive and both
`silo-ios/artifacts/` copies identical. Nothing ran on a device.

## Build #127 / version 20.5 (2026-12-07) — The leaks-and-flaws audit closed

The 2026-12-07 pass found twenty things; this build fixes them all in `0c977fa`, plus `d2c9673`, which moved
`CelluSiteStorage.isAllowedOrigin` out of `Archive` after run 135 failed to compile and shipped nothing.

**Leaks**
- Imported cookies, cache and page storage never reach a saved file or the account: `Silo.clearedImports` is
  what `persist()`, `snapshot()` and `setDefaultBook()` write, so the Links blueprint can no longer put live
  sign-ins into UserDefaults or the D1 payload.
- A Cellu's remembered page keeps no query or fragment (`SiloStore.pageWithoutSecrets`).
- `silos.json` and `notes.json` are written with `.completeFileProtection`, like `proxies.json`.
- The session lives in the keychain or nowhere: a refused keychain no longer falls back to the preferences.
- A cookie import is refused unless `format` is `cellu-cookies-1`/`2`, is capped at `exportByteCap` before it
  is read, and a cache import obeys the archive's own file and size ceilings.
- Imported page-storage origins must be https and are refused for `localhost`, `.local`, `.internal` and
  private or link-local addresses.
- `/v1/state` no longer answers with the last writer's device id.

**Sync**
- One refresh at a time (`refreshTask`), and the Worker rotates only when its `UPDATE` matched one row.
- `clearSyncedState` resets the pull, so signing in to another account cannot push the old shelf into it.
- An account with no copy counts as a read empty shelf, so the first sign-in backs the shelf up without a
  relaunch.
- A book the account has never seen stops a pull that would delete it, once this install has synced before.
- Only the account server's own JSON refusal ends a session; a WAF or rate-limit 401/403 no longer signs out.

**Browsing**
- The bot-wall ladder runs only on `cf-mitigated` / `x-amzn-waf-action`; a bare 403/429/503 is no longer
  treated as a check. The URL test is a real `/verify`, `/challenge/` or `cdn-cgi/challenge-platform`.
- `file:` is gone from the navigation allowlist.
- A content process that dies is reloaded at most twice.
- The export file is swept at launch and deleted if the share sheet closed mid-write.
- Clear cache's footer now says what it really keeps; dead `Fingerprint.removeGlobals` removed.

**Worker**
- Sign-up with an existing email and the right password signs in; a wrong one reads like any bad sign-in, and
  login does the PBKDF2 work even for an unknown address, so the routes no longer reveal which emails exist.
- Throttling refuses the 13th attempt (`>= 12`).
- `ADMIN_PASSWORD` must be at least 8 characters. **The owner's current short secret now makes
  `/v1/admin/login` answer 503; replace it before deploying the Worker.**

Version 20.0 → 20.5, run `47770436059` (136), artifact `16038172470`; IPA **2,101,383 bytes**, md5
`60ad1c31069313154191887a241106de`, `CFBundleShortVersionString` read back as 20.5. The Drive `Cellu.ipa` and
both `silo-ios/artifacts/` copies are the same bytes. The Worker changes are **not deployed**: the live
`silo-api` still runs the previous build. Compile + md5 only; nothing was run on a device.

## Build #125 / version 20.0 (2026-12-07) — Links can import cookies

**Shipped:** app commit `7c59632`, Actions run 47753686663, artifact `16031755333`, success. IPA **2,091,780 bytes**, md5 `0dd7f711365d87a6e157398e458ca9e8`, also at
`silo-ios/artifacts/` and `G:\My Drive\Cellu.ipa` — all matched. `Info.plist` says `20.0`. Nook and TradeDesk
untouched. **Next version: 20.5.**

- Asked: "add the import of cookie to links in settings". Settings → Browsing → **Links** opens the same
  editor the New Cellu sheet does, and the editor has always had the whole `cookieSection` (import, View
  Cookies, Remove Imported Cookies and Cache); it is shown only when `canImportCookies` is true, and the
  Links sheet was the one caller that did not pass it. `SiloListView` (new Cellu) and Settings' Links
  sheet now do; **Edit Cellu** still does not, because an existing book already has its own cookies.
- The fix is one argument — `canImportCookies: true` — in `SettingsView`'s Links sheet. Nothing else
  changed: the import still lands in `Silo.pendingCookies` / `pendingCache` / `pendingSiteStorage` and is
  written by `store.setDefaultBook` / `add()`.
- **Not verified on a device:** that the section appears in the Links sheet, that the file picker picks a
  `.cellu-cookies.json`, and that a book built from a link afterwards starts signed in. Compile and
  artifact checks only.
## Build #124 / version 19.5 (2026-12-07) — A memory-only book stays off the disk

**Shipped:** app commit `97a0322`, Actions run 47752282864, artifact `16030473307`, success. IPA **2,091,731 bytes**, md5 `11165895dc440e635a9bca9e7346abc3`, also at
`silo-ios/artifacts/` and `G:\My Drive\Cellu.ipa` — all matched. `Info.plist` says `19.5`. Nook and TradeDesk
untouched. **Next version: 20.0.**

- **The bug:** `SiloStore.persist()` left temporary link books out of `silos.json` but wrote every book
  flagged **Ephemeral (memory only)** — the editor's own toggle — into it, so a book that promises to
  "lose everything on relaunch" came back after a force quit with its name, home page, settings and its
  assigned phone (and so its whole reported fingerprint) intact. `lastPage(for:)` already refused to
  remember a page for those books; the file was the remaining trace.
- **The fix:** one line — `silos.filter { !$0.isTemporary && !$0.isEphemeral }`. Nothing else changed: an
  ephemeral book is still in memory for its visit, is still left out of sync (`snapshot()` already
  filtered both flags), and still disappears when the app restarts.
- **Not verified on a device:** that a memory-only book, with a switch set, is gone from the shelf after
  force-quitting and reopening. Compile and artifact checks only; to confirm, add an Ephemeral book,
  force quit, reopen, and check it is not on the shelf (or in `silos.json`).
- The audit of the app found this and three smaller items still open (flow 2–4 in this session's list);
  only this one was asked for and changed.
## Build #123 / version 19.0 (2026-12-07) — The audit's twelve findings closed

**Shipped:** app commit `f3796fa` (after `5c841e7`, `ad8530d`), Actions run 47735289030 (run 132),
artifact `16023780199`, success. IPA **2,091,738 bytes**, md5 `9bbf78599e0afbf771faf36ba0b6a58d`, also at
`silo-ios/artifacts/` and `G:\My Drive\Cellu.ipa` — all matched. `Info.plist` says `19.0`; the binary
carries `Export Cookies and Sign-ins`. Nook and TradeDesk untouched. Run 131 failed to compile (see below)
and shipped nothing. **Next version: 19.5.**

**The account server is deployed (2026-12-07).** `silo-api` was uploaded from this commit's `Backend/` as
Worker version `aba92bb0-7c0c-4bd9-99e1-23030c4a3d6b` on `https://silo-api.iadvocay.workers.dev`
(`api.gralb.de` is still dead until the `gralb.de` nameservers are fixed — that needs no redeploy). Live
checks: `/v1/health` gives `{"ok":true,"name":"silo"}`; a foreign `Origin` gets no
`access-control-allow-origin` on `GET`, `POST` or preflight; 13 wrong sign-ins in a row give 401 ×12 then
**429**. The probe's `attempts` rows were deleted afterwards, leaving the database's 1 account and 1
shelf untouched. This host has no `node`, `npm` or `npx` — only Freebuff's `bun` — so the deploy was
`bun install` then `./node_modules/.bin/wrangler deploy --config wrangler.toml` from a fresh clone, with
the token supplied per command and never written to a file.

An audit of the export path and the account server found twelve issues; the owner said "fix all".

| # | Was | Now |
|---|---|---|
| 1 | `ALLOWED_ORIGIN = "*"` | An exact list, empty by default (`Backend/wrangler.toml`); no header = no browser access |
| 2 | Attempts counted in one isolate's memory; admin minimum effectively 1 char | `attempts` table in D1, 12 per address per 10 min, surviving restarts; README says to use a long random admin password |
| 3 | Block bypass on the shelf | `readState`/`writeState` call `isBlocked` |
| 4 | The throttle Map never shrank | Rows are deleted as they are read |
| 5 | 500 echoed the D1 error | Generic message; stack to `console.error` |
| 6 | Export carried whatever a site kept, unbounded | `trimmed()`: 64 KB per IndexedDB record, 256 KB per site, 4 MB per file |
| 7 | Every cookie host gets a page load | At most 200 hosts per export |
| 8 | The export file stayed in `temporaryDirectory` | `SiloListView.removeExportFiles()` on the sheet's dismissal |
| 9 | The PAT sat in temp scripts | Temp folder deleted; **rotate `ghp_h41…`** (still open) |
| 10–11 | 11,852 `node_modules` files committed; `.gitignore` had no `.env` | Removed from the tree (0 left); `.gitignore` covers `Backend/node_modules/`, `.env*`, `.dev.vars` |
| 12 | Publicly readable admin pattern | Noted only; a design choice, unchanged |

- **Run 131 failed:** `size` was declared on `Archive` instead of `HostStorage`, so `trimmed()` had nothing
  to measure. Fixed by moving it; run 132 compiled.
- ~~The server half is in the repository, not deployed.~~ **Deployed 2026-12-07** as Worker version
  `aba92bb0-7c0c-4bd9-99e1-23030c4a3d6b` — health 200, no allow-origin header for a foreign origin,
  throttling 429 on the 13th attempt. `schema.sql` needed no run: the Worker creates `attempts` on its first
  request. No Swift changed, so no IPA was built and `G:/My Drive/Cellu.ipa` is still #123 / 19.0
  (2,091,738 / `9bbf78599e0afbf771faf36ba0b6a58d`).
- **Unverified on a device:** the share sheet, the sign-ins round trip, and that the file is gone after the
  sheet closes. Compile and artifact checks only.

## Build #122 / version 18.5 (2026-12-06) — Cookies plus each site's saved sign-in, still no cache

**Shipped:** commit `9725960`, Actions run 47697019073 (run 130), artifact `16007107651`, success on the
first try. IPA **2,087,439 bytes**, md5 `38835e80b98c495b148307f8e2178685`, also at `silo-ios/artifacts/`
(both names) and `G:\My Drive\Cellu.ipa` — all four matched. `Info.plist` says `18.5`; the binary carries
`Export Cookies and Sign-ins`. Nook and TradeDesk verified untouched. **Next version: 19.0.**

- **The owner, after #121:** "the cookie should include the sign in details." A site that keeps its token
  in `localStorage` was still signed out after an import, so cookies alone were not enough.
- **What was brought back:** the per-site page-storage pass only — `localStorage`, session storage and
  IndexedDB, small token-sized values, through the existing `CelluSiteStorageRunner` in the Cellu's own
  store. The cookie file is handed over and shared first; the sign-ins rewrite the same file
  (`SiloListView.lastExport` holds it). `export(for:completion:knownSignIns:)` again.
- **What stays out: the cache.** Nothing in the cache folder is opened for an export, and
  `writeExportFile` still strips it before encoding whatever it is handed. Only a side effect of the cache
  has ever ended this app on Export — never the page storage (that fault was the runner, fixed in #119).
- **Unverified on a device.** Compile and artifact checks only. Two things to confirm: the share sheet
  opens, and the file contains `siteStorage` with `local` entries after a few seconds.

## Build #121 / version 18.0 (2026-12-06) — Export is cookies only; the cache no longer travels

**Shipped:** commit `1bc2b0e`, Actions run 47696347637 (run 129), artifact `16006708854`, success on the
first try. IPA **2,069,921 bytes**, md5 `0835ff7aa840d5fd438d7198610d5ac0`, also at `silo-ios/artifacts/`
(both names) and `G:\My Drive\Cellu.ipa` — all four matched. `Info.plist` says `18.0`. Nook and TradeDesk
verified untouched. **Next version: 18.5.**

- **The cause, from the owner:** it "started crashing when i add the cache to the cookie on export" — i.e.
  from build #117, before any web view or saved-sign-in pass existed. Reading a live WebKit cache and
  encoding it into the file is what ends the app. #119 (runner ownership) and #120 (caught write errors)
  were both real fixes to their own faults, but neither touched this one.
- **The fix is a descope, at the owner's request:** export carries cookies and nothing else.
  `SiloStore.export(for:completion:)` has no second pass; it asks for cookies and builds the file from the
  values already in memory. Nothing in the cache folder is opened. `writeExportFile` strips `cache` and
  `siteStorage` *before* encoding, so no caller can put cached bytes into an export.
- **The menu reads "Export Cookies"**; the editor's import help says so too, and still accepts a file made
  by an older build that carries a cache or saved sign-ins (the import side is unchanged).
- **Unverified on a device.** It compiles and the artifact is checked; whether the close is gone is the
  owner's to confirm. If it still closes, the crash report is the only route left.
- **Build #120 / 17.0 was shipped** (run 125, artifact `16007000865`, 2,084,468 / `e491c83e…`) and added a
  "Export could not finish" report naming the step; runs 126 and 127 shipped nothing (126 was a compile
  failure, 127 a successful build of the cache-capping attempt that #121 supersedes).

## Build #119 / version 16.5 (2026-12-06) — Export closing the app, fixed

**Shipped:** commit `12e2e8e`, Actions run 47693728921 (run 124), artifact `16006067858`, success on the
first try. IPA **2,079,732 bytes**, md5 `ff008750c4f16dac6ee1967581b0e1fb`, also at
`silo-ios/artifacts/` (both names) and `G:\My Drive\Cellu.ipa` — all four md5s matched. `Info.plist` shows
`16.5`; Nook and TradeDesk IPAs were verified untouched. Build number is run − 5 from run 124 on.
**Next version: 17.0.**

- **The report:** "when i click on export cookies, the app closes." Caused by #118.
- **The cause:** `SiloStore.readSiteStorage` / `writeSiteStorage` kept their `CelluSiteStorageRunner` in a
  local variable. It was released as the work began, and its `deinit` called `stopLoading()` on a web view
  mid-navigation. The export file was only built after that read finished, so the app died with no file.
- **The fix:** the runner is held by `SiloStore.siteStorageRunner` for the whole read/write; `runner.owner`
  is the store and an abandoned runner stops at its next host; `deinit` is gone, replaced by `finish()`.
  The export hands over and shares the cookie-and-cache file first, and `knownSignIns` rewrites that same
  file once the saved sign-ins are read. A page that will not load now costs the sign-ins, not the export.
- **Open:** the share sheet behaviour and the rewritten file are unverified on a device; the round trip
  (#118's question, whether a site stays signed in after an import) is still untested.
- **Uncorrected, for the record:** this file ended mid-word at `- Git on Windows rewrites LF→CRLF on
  checkout (ha` before this build too (blob `e56ddd4`, 14,702 bytes), so everything after it — including
  whatever followed that bullet — was already lost. Not restored here.

## Pitfalls already hit

- Git on Windows rewrites LF→CRLF on checkout (ha
