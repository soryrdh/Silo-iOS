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

**Rule: every source change ships in the same turn.** Any edit under `silo-ios/Silo/` (or `project.yml`) is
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
- `UserAgentPool` entries must stay unique strings, or the "no repeat" promise weakens; check with:
  `node -e "…matchAll(/agent\(os: …"` (see repo history).
- XcodeGen picks up new files automatically; `project.yml` needs no edit per file.
- Removing a pool entry moves every later position. Check `shippedOrder`, `position(ofShippedSlot:)` and
  `silo.userAgentOrder` before cutting one, and say in the change note which Cellus land on a new phone.
- Git on Windows rewrites LF→CRLF on checkout (harmless warnings). Use `git -c` identity flags; do not
  change global git config.

## Open items

1. **#118: does a site stay signed in after an import?** Sign in to a site in Cellu A, Export Cookies and Cache, import into a new Cellu B, open the site in B: it should show the signed-in page, not the login form. Check the file has a `siteStorage` object with `hosts` entries and `local` values. Expect the first page in B to be fetched once (the cache decides whether it renders instantly). A site with a cookie but no page storage should still work — those hosts are in `openOnImport` and opened once by the import. Not run here.
1. **#117: does the cache really come back?** Sign in to a site in Cellu A, browse it so it caches, long-press A → Export Cookies and Cache, import into a new Cellu B, then open that site in B: it should render from the cache, and the file on disk should show a `cache` object with entries. Also check the editor counts the cached files, that a Cellu with no cache still exports (cookies only, no `cache` key), and that a file without a `cache` key imports as before. Cannot be observed here.
1. **#116: automatic backup.** Install, sign in, sign out and back in after a change: the account should take the shelf on its own, with no button anywhere in Settings. Cannot be observed here.
1. **Obsolete after #116 (kept for the record): #115's button.** Settings → Sync shows how many Cellu and notes went up. Then force-quit and reopen: the shelf must still be there, and a second device signing in should get the same books. Never run on hardware here.
1. **Confirm #114 on a device.** Sign in; the shelf should show whatever the account holds. Then make a Cellu, wait a second, force-quit, relaunch: it must still be there. The regression is the race between the first pull and the first push, which cannot be reproduced here.
1. **Device check for #113 (cookies).** Sign in to a site in Cellu A, long-press A → Export Cookies, save the file, make a new Cellu B and Import Cookies with it: B should open that site already signed in. Also check that a Cellu with no cookies gives the alert rather than an empty file, that a file from anywhere else is refused with the "not a cookie file Cellu wrote" message, and that importing into a Cellu that already had that site's cookies replaces them (View Cookies shows one set). Expected, not verified: cookies are restored for the domains in the file and their subdomains only, so a site that signs in across two unrelated domains needs a file that holds both.
1. Device feedback on: the compact bottom bar layout, clear-data/delete stability, UA rotation, Default Silo.
   For #96 specifically: on a book claiming a smaller phone than the hardware, `innerWidth` must come out
   at or under the claimed width, the page must fill the window with no side gap and no sideways scroll,
   and the text must be the size that phone would show.
   For #97: a book claiming iOS 26 (`navigator.gpu.requestAdapter()` resolves an adapter) and a book
   claiming iOS 18.7 (`navigator.gpu` is undefined) must each read the way Safari on that release does.
2. Verify the 76-agent pool rotates as intended on a real install, and that two silos on the same agent
   show different canvas/audio signatures.
   Cross-phone overlap is possible and cannot be checked here: nothing is shared between installs, so two
   phones can land on the same phone (measured in Node — 3.10% of three-phone triples share the first
   Cellu, 5.95% the first two, 37.26% within the first five). Only a shared registry could rule that out,
   and the account cannot be one: phones on one account share the whole shelf, so their Cellus are the same
   Cellus rather than different ones.
3. Optionally add iOS 27 / iPhone 18 agents once their real build strings can be confirmed.
4. The browser-check banner now reports passed or failed, in compatibility mode too; unconfirmed on a device
   against a real Cloudflare or AWS WAF wall. The 25 s "failed" timeout is a guess — raise `challengeTimeout`
   if a slow check is cut off.
5. **A proxy that cannot carry traffic leaves the book on the device's own connection** with nothing in the
   page to say so: `ProxyConfigurator.configurations` returns an empty list, which WebKit reads as "no
   override". The shelf card says "Local" and the page menu says "this device", but the traffic still
   leaves from the real address. Failing closed is the honest fix; it changes behaviour, so it was not done
   unasked.
6. **Any 403, 429 or 503 HTML main-frame response counts as a bot wall**, which puts that host on the plain
   presentation for the life of the web view. A rate-limit page or an ordinary 403 therefore downgrades the
   book for that host. The header signals (`cf-mitigated`, `x-amzn-waf-action`) are exact; the bare status
   is not.
7. `decidePolicyFor navigationAction` allows `file:` with the web schemes, and hands every other scheme to
   `UIApplication.shared.open` with no prompt, so a page can launch an app on the phone.

Items 8–10 from the #94 pass are fixed in build #95: the screen patch no longer invents a size/DPR pair,
the persona never falls back to `en_US`/`UTC`, `ProxyConfigurator.apply` applies the proxy instead of
returning silently off the main thread, and the probe sets its proxy before its `WKWebView` exists. See
"Current build".

11. **Device mode (#99) has never been run.** On a device, a Cellu with *Use this device, like a normal
    browser* should read exactly as Safari on that iPhone does — same UA string, screen, canvas, WebGL
    renderer, audio, `hardwareConcurrency` — and, on Wi-Fi or cellular, the phone's own language and time
    zone; behind a proxy its language and time zone should still follow the exit country. Open Safari and
    the Cellu side by side on a leak-test page to confirm.

12. **A direct-connection Cellu has never been run against a VPN check.** With no proxy, the page should
    report the phone's own language and time zone (identical to Safari's), the region setting and the direct
    probe's country must not appear, and the fingerprint payload should come back with `vpn.result: false`
    on a phone with no VPN. Also confirm no `Intl` rewrite is installed (the script should not define
    `navigator.language`).
13. **Direct connection in the proxy list has never been seen on a device** (#102). In a Cellu editor →
    Proxies, the first row should be ticked for a Cellu with no proxy, ticking a proxy should untick it,
    tapping it should clear every tick, and "In use now" should then read "Direct connection" with "This
    phone's own connection" as its exit region.

14. **Region grouping (#103) has never been seen on a device.** With two or more proxies whose exit country is
    the same, one head appears with a count; opening it lists the members indented; ticking the head ticks
    exactly those; Rotate Proxy (long-press the Cellu) then cycles within that country and never leaves it; a
    lone proxy and an undetected one stay as plain rows. The editor's Connection row should read the country
    with the count while that head is selected.

15. **The grouped list in Settings (#104) has never been seen on a device.** Settings → Privacy → Proxies
    should show one head per country with two or more saved proxies, "N proxies" beneath the country name,
    and the members indented when the head is tapped; tapping a member should still open the editor, and
    swiping one away should drop the country back to a plain row when only one is left.

16. **Direct connection in Settings (#105) has never been seen on a device.** Settings → Privacy →
    Proxies should open with a green iPhone row reading "Direct connection" / "This phone's Wi-Fi or
    cellular network" and "—" on the right, sitting above "No proxies yet." or the saved list. Tapping it
    must not open an editor and it must not offer a delete swipe; the region heads below it must still
    open, edit and delete exactly as they did in #104.

17. **The compatibility agent (#106) has never been seen on a device.** In a Cellu in compatibility mode
    (or one that adopted it from the banner), the request's `User-Agent` and `navigator.userAgent` should
    both read `… (iPhone; CPU iPhone OS <major>_<minor> like Mac OS X) AppleWebKit/605.1.15 (KHTML, like
    Gecko) Version/<major>.0 Mobile/15E148 Safari/604.1`, with this phone's own release in the OS token and
    no app name or `Mobile/15E148`-only agent anywhere. On an iPad both should read the `(iPad; CPU OS …)`
    form. Nothing else about compatibility mode should have changed: no canvas, screen or GPU patches.

18. **Deleting a Cellu now removes its files in-session (#107), and that has never been seen.** With a Cellu's
    page open, delete it, then look at the app container: `Library/WebKit/<storageID>` and the matching
    `Caches` folder should disappear within a few seconds without a relaunch, and `silo.storePurges` in
    UserDefaults should no longer name that identifier. Only a force quit in the middle of the delete should
    leave an identifier behind for the next launch's sweep.

19. **A dead content process has never been seen recovering (#108).** Kill the web content process of a
    running Cellu: its page should reload itself where it was, with the same agent, patches and rules, while
    every other Cellu keeps its page and its scroll position. A Cellu that is merely backgrounded should show
    no change at all.

20. **The MULLVAD defaults have never been seen on a device.** After this build, Settings → Privacy →
    Proxies and each Cellu's Proxies screen should carry a `MULLVAD` section of 489 relays in 48 collapsed
    country heads, above/below the user's own proxies depending on the screen; opening a head should list
    the relays for that city; ticking one should leave "In use now" reading that relay; a seeded proxy
    deleted from Settings must not come back on the next launch. Nothing on this machine can dial a relay,
    and none of them will answer until a Mullvad account number is typed in as the username with `mullvad`
    as the password.
    Build #110 fixed the way they could disappear: an account snapshot saved before the list existed used
    to replace it wholesale.
21. **The new Reports-as order has never been seen.** The picker should open on the iPhone X's own builds
    and end on the iPhone 18 Pro Max, with each phone's releases together and the 2016 iPhone SE nowhere in
    the list. Every Cellu saved before this build must still report the same phone it did — only the display
    order changed, not the pool.

## Current build

**Version 16.0.** Build `#118` from commit `7436c64` ("Carry each site's saved sign-in in an exported cookie file"), GitHub Actions `iOS IPA` run 47679568747, artifact `15999229156` — success on the first try. IPA 2,078,947 bytes, md5 `2f9a42f82e306887464e1d433f6a7122`. The same bytes are at `silo-ios/artifacts/Silo-unsigned.ipa`, `silo-ios/artifacts/Silo.ipa` and `G:\My Drive\Cellu.ipa` (all four md5s checked). The app binary contains `saved sign-ins`, `localStorage`, `sessionStorage` and `indexedDB`. **The next build is 16.5.**

What changed in #118 (the request: the sign-in should travel in the cookie file so an imported Cellu does not ask for a login again):

- **Cookies were already in the file** — the token is copied verbatim, `HttpOnly` or not. What was missing was page-side state: a site that keeps its token in `localStorage` showed its login form after an import.
- **New `Silo/Models/CelluSiteStorage.swift`** — the `Archive` (`hosts`, `openOnImport`) and the reader/writer scripts. WebKit cannot read local storage for a host, so an export opens each host's own `https://` origin in a hidden web view **in the Cellu's own data store** and runs the reader there (`CelluSiteStorageRunner`, new, in `Silo/Store/`). Only hosts already in the cookie file are opened.
- **IndexedDB** is read by walking `indexedDB.databases()`, writing back with `put(JSON.parse(value), key)`; the writer creates a missing database/object store.
- **Import order** is cache → each site's storage → cookies, so a page that trusts a stored token finds it first. Hosts that had a cookie but nothing readable are added to `openOnImport` and opened once after the writes, so the site signs in from its cookie.
- `CelluCookies.File.siteStorage` is optional; files without it (including #117's) import as before. The editor counts "N sites' saved sign-ins".

Compile and artifact checks only: no export/import round trip has been run, so whether a real site accepts the restored token is unverified.

The previous build, kept for the record:

**Version 15.5.** Build `#117` from commit `e7ffab0` ("Make the cache archive hashable so Silo still conforms"; the feature landed as `e73aada`, after two compile-fix commits `20a1aee` and `e7ffab0`), GitHub Actions `iOS IPA` run 47678495222, artifact `16000430092` — success. IPA 2,037,377 bytes, md5 `152b489d7637ac81d62a9fd9fe840c40`. The same bytes are at `silo-ios/artifacts/Silo-unsigned.ipa`, `silo-ios/artifacts/Silo.ipa` and `G:\My Drive\Cellu.ipa` (all four md5s checked). The app binary contains `Export Cookies and Cache`, `Import Cookies and Cache`, `cached files` and `silo.store.cache`. **The next build is 16.0.**

What changed in #117 (the request: when a cookie is exported, the cache should go with it, and an import should bring the cache back too):

- **The file carries a cache.** `CelluCookies.File` gained `cache: CelluCacheArchive?`; new file `Silo/Models/CelluCacheArchive.swift` holds the entries. A file written before this has no `cache` key and still imports.
- **Export reads the store's cache folder.** `SiloStore.export(for:completion:)` (`cookies(for:)` plus `CelluCacheArchive.read(cacheFolder:)` on the new serial `cacheQueue`) reads `Library/Caches/<storageID>` — the folder the Storage screen already measures — with paths relative to that folder. Over 64 MB total, or any file over 4 MB, is left out while the cookies still travel. The menu row is now **Export Cookies and Cache**.
- **Import writes it before the cookies.** `Silo` gained `pendingCache` (not encoded, like `pendingCookies`); `SiloStore.add` hands it to `writeCache(_:for:completion:)`, which replaces the importing Cellu's own cache folder and then writes the cookies. The editor row is **Import Cookies and Cache** and counts the cached files.
- **Safety:** entries with an absolute path or any `..` / empty component are dropped, and each write is refused unless it lands inside the store's own folder, so a hand-edited file cannot place a file elsewhere.

Compile and artifact checks only: the round trip has never been run, so whether a page really comes back from an imported cache is unverified.

The previous build, kept for the record:

**Version 15.0.** Build `#116` from commit `3779d3b` ("Back up to the account automatically and drop both Settings options"), GitHub Actions `iOS IPA` run 47614579352 — success. IPA 2,017,084 bytes, md5 `5aeed630a5b620e9512372c1e4637178`. The same bytes are at `silo-ios/artifacts/Silo-unsigned.ipa`, `silo-ios/artifacts/Silo.ipa` and `G:\My Drive\Cellu.ipa` (all four md5s checked). The unpacked `Info.plist` reads `CFBundleShortVersionString = 15.0`. **The next build is 15.5.**

What changed in #116 (the request: let the backup be automatic, remove the option from Settings, and remove the other save-a-copy option too):

- **Automatic backup.** `SyncEngine.start` — called on every launch (`RootView.onAppear`) and every return to the app (`SiloApp` `scenePhase == .active`) — now runs `backUpToAccount()` before `syncNow()`, so this iPhone's Cellu, notes and settings reach the account without anyone pressing anything. An unchanged shelf (`hash == syncedHash` and the account already read) is not re-sent, so a launch that changed nothing costs one read.
- **Both Settings rows are gone:** "Back up to the account" (Settings → Sync and the Account screen) and "Save a copy of this iPhone's Cellu and notes". The `SiloStore.backupFile()` helper, `SettingsView.BackupFile`/`ActivityView` and the Sync footer's "Last backup" line went with them; the Sync footer now says the backup happens when the app opens and shortly after changes.
- `backUpToAccount()` and `lastBackup` stay on the engine (no UI reads them now) — the automatic path is the same code the button used.

Not verified on a device (no Mac/simulator/iPhone): that a launch really writes the shelf to the server has not been observed.

## Earlier build: #115

**Version 14.5.** Build `#115` from commit `46e774c` ("Back the iPhone's Cellu and notes up to the account on demand"), GitHub Actions `iOS IPA` run 47614113889 — success. IPA 2,034,640 bytes, md5 `dda93626ffb754209ade5fefe252281b`. The same bytes are at `silo-ios/artifacts/Silo-unsigned.ipa`, `silo-ios/artifacts/Silo.ipa` and `G:\My Drive\Cellu.ipa` (all four md5s checked). The unpacked `Info.plist` reads `CFBundleShortVersionString = 14.5`, and the app binary contains `Back up to the account`. **The next build is 15.0.**

What changed in #115 (the request: backup this iPhone's Cellu and notes to the account on the server):

- **`SyncEngine.backUpToAccount()`** reads the account once (so the save carries a later time than what it replaces) and then pushes this iPhone's snapshot — books, proxies, notes — stamped `max(now, pulled.savedAt + 1)`, through a new `push(..., stampedAt:)` parameter. Nothing is pulled back into the phone, so it works even when the account holds the empty shelf #113 left behind.
- **Where it is:** Settings → Sync → "Back up to the account", and the Account screen (`SyncSettingsView`) has the same button plus a "Backed up" row. Both show a spinner while it runs and `lastBackup` (books, notes, time) afterwards; failures show the engine's own sentence. It is a deliberate action and never a merge: this iPhone's shelf is what survives.
- **The file backup from #114 stays:** "Save a copy of this iPhone's Cellu and notes" writes the `cellu-backup-1` JSON to Files.

Not verified on a device (no Mac/simulator/iPhone): the button's round trip to the server has not been run.

## Earlier build: #114

**Version 14.0.** Build `#114` from commit `ac18f77` ("Never let a fresh install's empty shelf replace the account"), GitHub Actions `iOS IPA` run 47613559082 — success. IPA 2,022,364 bytes, md5 `b59866e811e264e42717bda8fbd6a724`. The same bytes are at `silo-ios/artifacts/Silo-unsigned.ipa`, `silo-ios/artifacts/Silo.ipa` and `G:\My Drive\Cellu.ipa` (all four md5s checked). The unpacked `Info.plist` reads `CFBundleShortVersionString = 14.0`, and the app binary contains `Back up this iPhone`. **The next build is 14.5.**

What changed in #114 (the report: "i installed the new build, but all my details from my account are gone"):

- **The account's copy is safe — the loss was local, and the empty shelf won the race.** A reinstall starts with no books. `authenticate` pulls the account and `store.apply` restores the books, but `SiloStore.add`/`apply`/`persist` call `notifySync()` → `schedulePush()` from inside `apply` itself, and a push fired before the pull landed offered **the empty shelf with `savedAt: Date()`** — newer than the account's copy. The server trusts whatever timestamp a device sends (`Backend/src/worker.js` `writeState`: `Number.isFinite(Number(body.savedAt)) ? … : now()`), so it overwrote the account with the empty shelf. Matches the symptom exactly: sign in, see nothing.
- **Nothing may be pushed before this install has read the account.** `SyncEngine.pulled` records the account copy and its time once a pull succeeds; `syncNow` and `pushIfChanged` refuse to push while it is nil, and `pushIfChanged` performs `pullIfNeeded()` first (a failed read leaves nil, so it retries rather than assuming an empty account).
- **An account copy holding a book this install has never seen wins.** `syncNow` treats the remote as newer when `remote.savedAt > syncedAt` **or** when any remote book id is absent from what this install pulled, so a shelf that lost its books can never overwrite one that has them.
- **A save never goes backwards in time:** the envelope stamp is `max(Date(), pulled.savedAt + 1s)`, so a phone whose clock lags still counts as the later change.
- **Settings → Sync → "Back up this iPhone's Cellu and notes"** writes one JSON file (`cellu-backup-1`: books, proxies, notes) through the share sheet (`SiloStore.backupFile()`), with a private `ActivityView` in `SettingsView.swift`.

**What the owner must do:** install #114 **and sign in**. The account's row was overwritten by the empty shelf, so unless the same email was signed in on another iPhone that still had the books and pushed after that, the account holds the empty shelf now. The two starter books this phone created (#113 lost the real ones). Books lost this way cannot be recovered here — no copy exists on this host.

Not verified on a device: no Mac/simulator/iPhone. The race is inferred from the code paths (`apply` → `persist` → `notifySync`) and the server's trust of the client timestamp, not observed on hardware.

## Earlier build: #113

**Version 13.5.** Build `#113` from commit `93998f8` ("Delete same-domain cookies through their own setter"; the feature landed as `3132bcf`, after two compile-fix commits `971fb8b` and `6d4acc0`), GitHub Actions `iOS IPA` run 47612048606 — success. IPA 2,009,052 bytes, md5 `ce6f81ef1c4563b5e0a657e414d00cf5`. The same bytes are at `silo-ios/artifacts/Silo-unsigned.ipa`, `silo-ios/artifacts/Silo.ipa` and `G:\My Drive\Cellu.ipa` (all four md5s checked). The app binary contains `Export Cookies`, `ImportCookies`, `fileImporter`, `Imported Cookies` and the `cellu-cookies` format string. **The next build is 14.0.**

What changed in #113 (the request: "when i hold down a cellu, add an option to export the cookie of that cellu. when i am creating a cellu, there should be an option to import cookie"):

- **Export Cookies** is a new long-press action on a Cellu card, next to Copy URL. It reads the Cellu's own store through `WKWebsiteDataStore.httpCookieStore.getAllCookies` — the store its pages actually use — and writes a pretty-printed JSON file the share sheet offers (Files, AirDrop, Mail). A Cellu with no cookies gets an alert instead of an empty file.
- **Import Cookies** is a row in the **New Cellu** editor only (not Edit), with View Cookies and Remove Imported Cookies once a file is read. It opens the Files picker through `.fileImporter`, reads the file as data, and shows how many cookies it took and how many it skipped (no name or no site). Nothing from the file is executed.
- **The file format** is `Silo/Models/CelluCookies.swift`: `{format: "cellu-cookies-1", exportedAt, cookies: [{name, value, domain, path, expires, secure, httpOnly, sameSite}]}`, named like `google.com — Work.cellu-cookies.json`. `expires` is RFC 1123, absent for a session cookie. It is deliberately a plain, readable list so a person can edit it.
- **When the cookies reach the store.** A new Cellu has no store until it is saved, so the import lives in `Silo.pendingCookies` (a non-encoded field) and `SiloStore.add` writes them through `writeCookies`, which waits on `whenStoreReady`. That matters: a new Cellu can wear a deleted Cellu's recycled store, which is wiped on its way to its first page, and writing before that wipe would silently lose them.
- **Timing and order.** Cookies are written one at a time through `WKHTTPCookieStore.setCookie` so each is on disk before the Cellu opens, and never fire-and-forget. Same-domain cookies are removed first (`SiloStore.delete`), so an import replaces that site's sign-in rather than sitting beside a stale one.
- **Memory-only Cellus** have nothing on disk to read back, so their cookies are kept in `SiloStore.ephemeralCookies`, which is what lets them be exported at all; the copy is dropped when the Cellu is deleted or its data cleared.
- **`Silo` lost nothing:** the compiler check bounced because `pendingCookies` broke the generated `Equatable`/`Hashable`; `CelluCookies.Stored` conforms to both, so every other field compares exactly as before.

Not verified on a device: no Mac, simulator or iPhone here. Whether a site accepts the restored cookies (it should — they go in the same store a `Set-Cookie` would), whether Safari-saved `.txt` cookie exports import (they do not; only Cellu files do), and how the share sheet names the file.

Also noticed, not changed: **Edit Cellu has no Import Cookies row**, by design — an existing Cellu already has cookies and clearing them is a different action; and the Export file holds live sign-ins in cleartext, which the editor footer warns about.

What changed in #112 (the request: any time the app is installed, the user must log in):

- **A fresh install starts signed out.** iOS keeps keychain items when an app is deleted, so the session saved by a previous install would otherwise open the new one already signed in. `SyncEngine.init` now looks for `silo.sync.installed` in the preferences, which the system does remove with the app; when it is missing it deletes the keychain session item and the preferences copy before the saved session is read, then writes the marker. A relaunch finds the marker and keeps the session, so only a reinstall asks for the password.
- **No view changed:** `RootView` already shows `LoginView(required: true)` while `sync.isSignedIn` is false (#111).
- **An update signs in once too**, because an install of #111 or earlier has no marker; from this build on, only a reinstall signs the app out.
- Nothing on disk moves — the shelf, the notes and the settings stay where they are, and signing in finds them.

## Earlier build: #112

**Version 13.0.** Build `#112` from commit `1a86228` ("Sign in again after the app is installed"), GitHub Actions `iOS IPA` run 47524361599 — success. IPA 1,941,726 bytes, md5 `298ee2f30762fe5a3dabe6845942e438`. The unpacked `Info.plist` read `CFBundleShortVersionString = 13.0` and is 1,609 bytes, and the app binary contains `silo.sync.installed`. **The next build was 13.5.**

What changed in #112 Build `#111` from commit `94d6a6f` ("Open a Cellu only with an active account"), GitHub Actions `iOS IPA` run 47498470690 — success. IPA 1,941,767 bytes, md5 `20af98cb292c6f6420b42b687eb928d7`. The same bytes are at `artifacts/Silo-unsigned.ipa`, `artifacts/Silo.ipa` and `G:\My Drive\Cellu.ipa` (all four md5s checked). The unpacked `Info.plist` reads `CFBundleShortVersionString = 12.5` and is 1,609 bytes. **The next build was 13.0.**

What changed in #111 (the request: a Cellu may only be used while an account is active):

- **The account is now the way in.** `RootView` shows `LoginView` in place of both sections while `sync.isSignedIn` is false, and `LoginView(required: true)` has no Close button and no "Continue without an account" — the old `silo.accountPrompted` launch prompt and its full-screen cover are gone, since there is nothing left to skip.
- **"Active" means the server still accepts the session.** `SyncEngine.send` treats a 401 or 403 on a request that carried a token — or on the `v1/refresh` call — as the end of the session: `endSession(note:)` drops the session, clears the keychain item and the synced timestamps, and the gate returns with "This account is no longer active. Sign in again." Network failures do not sign anyone out, so an offline phone keeps opening its Cellu.
- **`RootView` takes the engine as a parameter.** `store.sync` is a lazily created property the store does not publish, so a view reading it through the environment object would never have been redrawn when `isSignedIn` changed; `SiloApp` passes `store.sync` and the view observes it.
- Nothing on disk moved: the shelf, the notes and the settings files stay where they are while signed out, and signing back in finds them.

## Earlier build: #110

**Version 12.0.** Build `#110` from commit `3851e5f` ("Keep the built-in proxies when the account's saved list arrives"), GitHub Actions `iOS IPA` run 47486505500 — success. IPA 1,936,640 bytes, md5 `cb93a9028081af8ec10433541dee1014`. The same bytes are at `artifacts/Silo-unsigned.ipa`, `artifacts/Silo.ipa` and `G:\My Drive\Cellu.ipa` (all four md5s checked). The unpacked `Info.plist` reads `CFBundleShortVersionString = 12.0` and is 1,609 bytes. **The next build is 12.5.**

What changed in #110 (the report: after #109 the MULLVAD proxies were not in Settings → Privacy → Proxies):

- **The account pull was taking them away.** `SiloStore.apply(_ snapshot:)` replaced the whole saved proxy list with the account's copy. A snapshot saved on a build from before the built-ins existed therefore arrived without them, and once `silo.builtInProxiesSeeded` was set nothing ever put them back — a signed-in install could keep an empty MULLVAD section forever.
- **The built-in list belongs to the app, not the account.** `apply` now re-adds any built-in host the incoming list lacks, and a launch whose flag is set but whose list holds no built-in proxy at all seeds them again. Nothing else moved: a list where the user deleted some of them keeps exactly what it has, and every other proxy, password merge and book in the snapshot applies as before.

## Earlier build: #109

**Version 11.5.** Build `#109` from commit `8b94ed0` ("Ship Mullvad's relays as default proxies under a MULLVAD head, and pick user agents in shipping order from the iPhone X to the 18 Pro Max"), GitHub Actions `iOS IPA` run 47484735185 — success. IPA 1,936,775 bytes, md5 `e049c8a74e1937aad1694bc79c281f97`. The same bytes are at `artifacts/Silo-unsigned.ipa`, `artifacts/Silo.ipa` and `G:\My Drive\Cellu.ipa` (all four md5s checked). The unpacked `Info.plist` reads `CFBundleShortVersionString = 11.5` and is 1,609 bytes. **The next build is 12.0.**

What changed in #109 (the requests: add Mullvad's SOCKS5 relays as default proxies under a MULLVAD head; list the user agents from the iPhone X up):

- **489 Mullvad relays ship as defaults.** `Silo/Models/ProxyDefaults.swift` holds the host list and `SiloStore.seedBuiltInProxies()` writes it into `proxies.json` once (`silo.builtInProxiesSeeded` in UserDefaults). From then on they are ordinary saved proxies: a Cellu ticks the ones it wants, the exit region can be detected again, one deleted here stays deleted, and a host already in the list is never added twice.
- **One head above them.** `ProxySettings.provider` tags each seeded proxy `MULLVAD`; `ProxyListView` and `SiloProxiesView` split their entries by provider, so the relays sit in their own **MULLVAD** section grouped by the country each exits from, instead of flooding the list the user built. A region head is keyed by provider + country, so the same country opening under one head does not open under the other.
- **The country is known before dialling.** Each relay's country is read from its own name (`us-nyc-wg-socks5-101`) and its zone from the new `RegionMap.timeZone(for:)`, so the country heads exist on the first launch; Detect exit region still refines them.
- **Stable identifiers.** A relay's UUID is a SHA-256 of its host, so two installs that seed the list — and an account they share — hold the same proxies instead of two copies of each.
- **The picker runs in release order.** `UserAgentPool.pickerModels` / `pickerPositions` give Reports as the iPhone X → iPhone 18 Pro Max order, one phone's own builds together, oldest first. The 2016 iPhone SE is hidden from the picker but stays in the pool, because a Cellu already wearing it keeps it. The store's own order (`allPositions`) is untouched: a Cellu stores its phone as a **position**, so re-sorting the pool would have moved every saved Cellu onto another phone.
- **The relays need a Mullvad account.** They are Mullvad's servers and answer only a subscriber, so the defaults carry no username; both section footers say to enter the account number as the username with `mullvad` as the password.

## Earlier build: #108

**Version 10.5.** Build `#108` from commit `001f62b` ("Keep the Cellu boundary explicit and recover a dead
content process"), GitHub Actions `iOS IPA` run 47477583602 — success. IPA 1,914,986 bytes, md5
`8e5190eb204bd606f547060d94e8189c`. The same bytes are at `artifacts/Silo-unsigned.ipa`,
`artifacts/Silo.ipa` and `G:My DriveCellu.ipa` (all four md5s checked). The unpacked `Info.plist` reads
`CFBundleShortVersionString = 10.5` and is 1,609 bytes. **The next build is 11.0.**

What changed in #108 (the request: give each Cellu its own process boundary):

- **The boundary already exists.** `WKProcessPool` is deprecated since iOS 15 and creating instances has no
  effect; WebKit shares network and content processes **by data store**, and every Cellu already has its own
  `WKWebsiteDataStore(forIdentifier: storageID)`. A pool per Cellu would have been dead code.
- `dataStore(for:)` now documents that it is the boundary, and why the object is cached: a second store
  object for one identifier is a different store to WebKit and would split the processes over the same files.
- **A terminated content process is now handled.** `webViewWebContentProcessDidTerminate` was missing, so a
  renderer killed by memory pressure left that Cellu blank. It now reloads the page in place; the
  configuration's scripts and rule lists come back with the new process, and no other Cellu is touched.

## Earlier build: #107

**Version 10.0.** Build `#107` from commit `7fa8484` ("Delete a deleted Cellu's files now, not at the next
launch"), GitHub Actions `iOS IPA` run 47476206763 — success. IPA 1,914,225 bytes, md5 `c7dd3530853ee045a9c992db627cdeeb`. The same
bytes are at `artifacts/Silo-unsigned.ipa`, `artifacts/Silo.ipa` and `G:My DriveCellu.ipa` (all four
md5s checked). The unpacked `Info.plist` reads `CFBundleShortVersionString = 10.0` and is 1,609 bytes.
**The next build is 10.5.**

What changed in #107 (the request: fix the leak where a deleted Cellu's files lingered until the next
launch):

- **The purge repeats instead of running once.** `discardStore` emptied the store and ran a single
  `purgeStoreFiles` pass, but WebKit releases a store asynchronously — the web view that was using it can
  still hold a file open at that moment — so whatever that pass could not delete sat on disk until
  `sweepClearedStores` ran at the next launch. It now calls `purgeDeletedStore`, which retries the delete
  up to six times (0.3 s, then 0.7 s apart) until no entries are left.
- **The identifier leaves the purge list once its folders are gone.** `forgetPurge` rewrites
  `silo.storePurges` so a later launch does not look for files that are already deleted. `rememberPurge`
  still records the identifier before the async delete starts, so a force quit mid-delete still gets finished
  by the launch sweep — that is now the only path that relies on it.
- Nothing else moved: the store is still emptied rather than deleted (WebKit's `remove(forIdentifier:)`
  invalidates a store a live web view may hold, which crashes the app), the identifier is still recycled, and
  the cache-only and clear-data paths still use the single-pass `purgeStoreFiles`.

## Earlier build: #106

**Version 9.5.** Build `#106` from commit `8c17e6d` ("Stop the compatibility presentation naming the app"),
GitHub Actions `iOS IPA` run 47475249902 — success. IPA 1,912,404 bytes, md5 `ca6dbd05c490b9304403ff2cee7456fa`. The same bytes are at
`artifacts/Silo-unsigned.ipa`, `artifacts/Silo.ipa` and `G:My DriveCellu.ipa` (all four md5s checked).
The unpacked `Info.plist` reads `CFBundleShortVersionString = 9.5` and is 1,608 bytes. **The next build is
10.0.**

What changed in #106 (the request: fix the leak where the plain presentation names the app):

- **The plain presentation now sends this phone's own Safari agent** (`BrowserModel.deviceAgent` →
  `UserAgentPool.deviceAgent(version:iPad:)`). With `customUserAgent = nil`, WebKit answers with its in-app
  agent — `Mobile/15E148` and no `Version/… Safari/…` tokens — which is exactly how a site tells a browser
  from an app's web view. The new agent keeps the pool's shape and takes this release's own numbers: the OS
  token keeps the minor (and patch) version, `Version/` stays on the major, as Safari sends them.
- **One agent for request and page.** It is set with `customUserAgent`, which drives both the `User-Agent`
  header and `navigator.userAgent`, so a check comparing the page with the request still finds one browser.
  No JavaScript agent patch was added for plain mode, and `Fingerprint.plainScript` is unchanged apart from
  its comment.
- **Only the plain presentation moved.** `.spoof` still sends the Cellu's chosen phone, and a Cellu with the
  agent switch off — or in device mode — still answers with nil, i.e. WebKit's own agent, because that is what
  those settings ask for. That last case is the same app-naming shape and is left alone deliberately.
- An iPad reports the `(iPad; CPU OS …)` form rather than an iPhone one.

## Earlier build: #105

**Version 9.0.** Build `#105` from commit `56a1ea0` ("Show Direct connection in the Settings proxies
list"), GitHub Actions `iOS IPA` run 47471604638 — success. IPA 1,912,620 bytes, md5
`a30147da37548471fc27e0ed31076169`. The same bytes are at `artifacts/Silo-unsigned.ipa`,
`artifacts/Silo.ipa` and `G:My DriveCellu.ipa` (all four md5s checked). The unpacked `Info.plist` reads
`CFBundleShortVersionString = 9.0` and is 1,608 bytes. **The next build is 9.5.**

What changed in #105 (the request: "direct connection should be in proxies settings too"):

- **Direct connection now heads Settings → Privacy → Proxies too** (`ProxyListView.directRow`). It sits
  above the saved proxies — and above "No proxies yet." when the list is empty — as a green iPhone row
  reading "Direct connection" / "This phone's Wi-Fi or cellular network", with "—" in the column where a
  proxy prints its exit country, because it has none.
- **It is a plain row there.** That screen ticks nothing, and Direct connection is not a saved proxy, so
  the row carries no circle, no tap-to-edit and no delete swipe; it exists so the list says what leaving
  every proxy unticked means. On a Cellu's own proxy screen the row is still the tappable one from #102.
- The section footer now states that a Cellu with no proxy ticked uses Direct connection.

## Earlier build: #104

**Version 8.5.** Build `#104` from commit `2964d4a` ("Group same-region proxies in the Settings proxy
list"), GitHub Actions `iOS IPA` run 47467628269 — success. IPA 1,910,202 bytes, md5
`da15539322de0aa575e9b138aba995df`. The same bytes are at `artifacts/Silo-unsigned.ipa`,
`artifacts/Silo.ipa` and `G:\My Drive\Cellu.ipa` (all four md5s checked). The unpacked `Info.plist` reads
`CFBundleShortVersionString = 8.5` and is 1,608 bytes. **The next build is 9.0.**

What changed in #104 (the request: "the sub head should also be in the proxies in settings"):

- **Region grouping now applies to Settings → Privacy → Proxies too** (`ProxyListView`). The same country
  buckets drive it: a country with **two or more** saved proxies folds into one collapsible head, named by
  `countryName`, with "N proxies" and the country code on the right, its members indented underneath. A
  country with one proxy, and every proxy whose exit region has not been detected, stays a plain row.
- **This screen ticks nothing**, so the head has no circle: tapping it only opens and closes it. Rows still
  open the proxy editor on tap, and swiping a member still deletes it — deleting one of two leaves a lone
  proxy, which the next render shows as a plain row on its own.
- `ProxyRow` gained an `indented` flag, and the row-with-swipe-action moved into a `row(_:indented:)` helper so
  grouped and ungrouped rows behave identically. The section footer now says same-country proxies are grouped.
- The grouping code (`RegionGroup`, `Entry`, `entries`) is deliberately duplicated in both proxy screens
  rather than shared: the two differ only in the trailing control (tick vs. nothing), and a shared view would
  have to carry selection state it does not own.

## Earlier build: #103

**Version 8.0.** Build `#103` from commit `2591d5d` ("Group same-region proxies under one head in the
proxy list"), GitHub Actions `iOS IPA` run 47465849708 — success. IPA 1,893,491 bytes, md5
`2dbad237655410a252053cc0a01d1677`, from the `build-103` release. The same bytes are at
`artifacts/Silo-unsigned.ipa`, `artifacts/Silo.ipa` and `G:\My Drive\Cellu.ipa` (all four md5s checked).
The unpacked `Info.plist` reads `CFBundleShortVersionString = 8.0` and is 1,608 bytes. **The next build is
8.5.**

What changed in #103 (the request: two or more proxies from the same region fold into a sub-head, choosing
that head makes Rotate Proxy stay inside the region):

- **Region grouping in a Cellu's proxy list** (`SiloProxiesView`). Saved proxies are bucketed by
  `region.countryCode`; a country with **two or more** proxies becomes one collapsible head, named by
  `countryName`, with "N proxies · using <active>" as its subtitle and its members indented underneath when
  opened. A country with one proxy, and any proxy whose exit region has not been detected, stays a plain row
  — there is no country to group it under.
- **Ticking the head picks exactly that region's proxies** (`proxyIDs = members`, `activeProxyIndex = 0`), so
  `SiloStore.rotateProxy`, which already walks `proxyIDs`, has nowhere to go but the same country. Tapping a
  selected head again clears the ticks and the Cellu falls to Direct connection. Ticking a member individually
  still toggles just that proxy, so mixed selections remain possible and rotate across whatever is ticked.
- The list is driven by a computed `entries: [Entry]` (`.group`/`.single`) rather than `ForEach(store.proxies)`;
  `proxyRow(_:indented:)` carries the tap-to-edit and swipe-to-delete that used to sit at the call site.
- The "In use now" section shows "Rotating in <country>" when the whole selection is one country, and the
  editor's Connection row reads "<country> · N" instead of "N rotating".
## Earlier build: #102

**Version 7.5.** Build `#102` from commit `24ba43c` ("Offer Direct connection in a Cellu's proxy
list"), GitHub Actions `iOS IPA` run 47463856094 — success. IPA 1,870,955 bytes, md5
`eb836babdfc60590cd561733691c6777`, from the `build-102` release. The same bytes are at
`artifacts/Silo-unsigned.ipa`, `artifacts/Silo.ipa` and `G:\My Drive\Cellu.ipa` (all four md5s checked).
The unpacked `Info.plist` reads `CFBundleShortVersionString = 7.5` and is 1,608 bytes. **The next build is
8.0.**

What changed in #102 (the request: add a direct connection option in the proxies list):

- **"Direct connection" is the first row of a Cellu's proxy list** (`SiloProxiesView`), ticked exactly when
  no proxy is ticked. Choosing it clears `silo.proxyIDs` and resets `activeProxyIndex`, which is what an
  empty list already means to `matched(to:directRegion:)`, the WebRTC guard and the editor — no new model
  field, no saved entry, nothing to migrate.
- The "In use now" section now always names the route, with "This phone's own connection" as the exit region
  when it is direct; the editor's Connection row reads "Direct connection" instead of "None".
## Earlier build: #101

**Version 7.0.** Build `#101` from commit `073b417` ("Report nothing invented on an untunnelled Cellu"),
GitHub Actions `iOS IPA` run 47462698406 — success. IPA 1,866,056 bytes, md5
`fa30a0d5df57a8da6cea7b32ff1b5f02`. The same bytes were copied to both `artifacts/` files and
`G:\My Drive\Cellu.ipa`; the plist read 7.0 at 1,608 bytes.

What changed in #101 (the request: a direct-connection Cellu is still detected as VPN-enabled with no VPN on
the phone):

- **A Cellu with no proxy invents nothing.** #100 stopped reading the region *setting*; the direct probe's
  region was still used, and that country's zone is a guess from a geo database that is not the one the site
  scores against (mobile carrier NAT, roaming and wrong IP geolocation all make the two disagree). With no
  proxy the persona is now the phone's own language, region and real `TimeZone.current` — what Safari on
  that connection reports — so the clock a page reads always agrees with the address it just saw.
- **No patch when there is nothing to change.** `Fingerprint.reportsPhoneItself(_:)` skips `localePatch`
  and `timezonePatch` in all three scripts when the resolved persona already equals the phone's own, so a
  direct Cellu gets no `Intl` rewrite at all (a swapped function is itself a tell). Proxied Cellus are
  unchanged and still patch to the exit country.
- `directRegion` survives for the keyboard language and the editor, but is only a fallback for a proxy whose
  exit has not been detected yet.

## Earlier build: #100

**Version 6.5.** Build `#100` from commit `add5d8c` ("Follow the detected connection for the persona,
not the region setting"), GitHub Actions `iOS IPA` run 47459367167 — success. IPA 1,865,427 bytes, md5
`ad962b0bcba456a511fe3036cd306e48`, from the `build-100` release. The same bytes are at
`artifacts/Silo-unsigned.ipa`, `artifacts/Silo.ipa` and `G:\My Drive\Cellu.ipa` (all four md5s checked).
The unpacked `Info.plist` of #100 reads `CFBundleShortVersionString = 6.5` and is 1,608 bytes. **The next
build is 7.0.**

What changed in #100, and why (the request: fix the VPN false positive — `Silo.matched(to:)` treated the
phone's region setting as if it were the physical location):

- **The region setting is out of the persona.** `Silo.matched(to:directRegion:)` ended with a branch on
  `RegionMap.deviceCountryCode`, which is `Locale.current.region` — how the phone is configured, not where
  it is. Any phone set to one country while sitting in another (travel, a phone bought elsewhere, a region
  set to get a store) therefore reported that country's fixed zone from the `RegionMap` table —
  `America/New_York` for a `US` setting — beside a direct IP in its real country, which is exactly the
  `timezone_mismatch` a VPN check fires on. The branch is deleted: a proxy-less Cellu follows the detected
  direct region, and when that is not known yet it follows the phone's own language, region and real
  `TimeZone.current`, which is what Safari on that phone reports and so cannot disagree with its own IP.
- **`RegionMap.deviceCountryCode` is now read only for the keyboard language**, and its doc comment says
  so; nothing about the page's persona may use it. Do not reintroduce it as a location.
- Version 6.0 → 6.5 in `project.yml`.

Checked here, not on a device: the two files on `main` match the bytes CI built (`95c7e84a` /
`fe075aff`), the plist reads 6.5, and the build is green. Nothing was run: no device, no simulator, so the
absence of the mismatch was not observed on a phone.

## Earlier build: #99

**Version 6.0.** Build `#99` from commit `35e8636` ("Add a per-Cellu pass-through mode that reports this
iPhone as it is"), GitHub Actions `iOS IPA` run 47456668705 — success. IPA 1,866,183 bytes, md5
`7c9fab028b2b9c48a2d1acbe32b7ed9f`, from the `build-99` release. The same bytes are at
`artifacts/Silo-unsigned.ipa`, `artifacts/Silo.ipa` and `G:\My Drive\Cellu.ipa` (all four md5s checked).
The unpacked `Info.plist` of #99 reads `CFBundleShortVersionString = 6.0` and is 1,602 bytes. **The next
build is 6.5.**

What changed in #99, and why (the request: a per-Cellu option to use the same UA and settings as the
phone, like a normal browser):

- **New per-Cellu switch, "Use this device, like a normal browser"** (the Fingerprint section of the Cellu
  editor). It sets the new `Silo.deviceMode`, which turns `spoofUserAgent` off and with it every spoof, so
  the page gets WebKit's real user agent, screen and pixel ratio, canvas readback, GPU constants, audio
  signature and core count. Turning `spoofUserAgent` back on clears `deviceMode`, so the two can never
  both claim something.
- **Language and time zone stay the phone's own** in this mode, on the device's own connection:
  `Silo.matched(to:directRegion:)` returns `Locale.current.identifier` and `TimeZone.current.identifier`
  instead of a `RegionMap` country persona, and all three `Fingerprint` scripts skip
  `localePatch`/`timezonePatch` for that Cellu, so no getter is patched at all. Behind a proxy the persona
  still follows the exit region: one country's clock behind another country's address is itself the tell
  the mode exists to avoid.
- **What was deliberately not built.** The request also asked for a different visitor ID while reporting
  this same device. That was declined, and this build does not do it: every Cellu in device mode reports
  one phone, so a fingerprinting service gives them — and Safari on this phone — one visitor ID. What each
  Cellu keeps to itself is its cookies, history and sign-ins, which is a separate browser profile and not
  a separate device. The editor footer says exactly this.
- Hardening toggles (WebRTC, WebGPU, WebTransport, Apple Pay, WebAuthn) stay independent, as before; a
  Cellu in device mode still applies whichever of them are on. The clipboard lock stays on in every mode.
- Version 5.5 → 6.0 in `project.yml`.

Checked here, not on a device: the three edited files on `main` match the bytes CI built (md5
`d2d9c76c`/`a9fe1d6f`/`f70acb88`), the plist reads 6.0, and the build is green. Nothing was run: no
device, no simulator, so the pause in the spoofs and the persona pass-through are compile-verified only.

## Earlier build: #98

**Version 5.5.** Build `#98` from commit `8d0524e` ("Drop the iPhone 6-8 agents from the pool"),
GitHub Actions `iOS IPA` run 47434343154 — success. IPA 1,864,039 bytes, md5
`cceaefd5a155024a795e4afbef3fb7c4`, from the `build-98` release. The same bytes are at
`artifacts/Silo-unsigned.ipa`, `artifacts/Silo.ipa` and `G:\My Drive\Cellu.ipa` (all four md5s checked).
The unpacked `Info.plist` of #98 reads `CFBundleShortVersionString = 5.5` and is 1,608 bytes, the same
length every 0.5 step has had since #92. **The next build was 6.0.**

What changed in #98, and why (the request: drop the iPhone 6–8 agents from the pool):

- **24 entries removed, 100 → 76.** Every iPhone 6, 6s, 6 Plus, 6s Plus, 7, 7 Plus, 8 and 8 Plus
  release/model pair is gone — the nine that opened the table and the fifteen that were appended across
  iOS 12–16. What is left is 76 unique agents, 12 distinct screens, and iOS majors 12 through 27.
- **What that costs.** A Cellu stores its phone as a pool position, so removing entries moves every later
  position down. A saved Cellu wearing an iPhone X or newer now lands on the phone whose slot it moved
  into; a Cellu wearing a 6–8 is handed whatever sits at that position now. `shippedOrder` is deliberately
  untouched: its first nine slots name phones this build no longer ships, so `position(ofShippedSlot:)`
  returns nil for them — which is what its own doc comment already said nil means — and still resolves
  every slot whose phone survived. The shipped-order migration itself does not re-run: it is guarded by
  `silo.userAgentOrder`, which is already 2 on every install.
- **Core counts narrow to 2 and 6.** The 4-core entries were all iPhone 7/8 family, so
  `navigator.hardwareConcurrency` now reports one of two values instead of three. Nothing reads it as a
  range, and both are real.
- **Docs moved with the table:** the pool's header comment, the GPU comment, the per-release section
  comments and the `agentLabel` example no longer name a phone that is gone.

Checked here, not on a device: the table parses to 76 entries with 76 unique agent strings, no remaining
iPhone 6–8 device, and the shipped `Info.plist` reads 5.5 at the usual 1,608 bytes. The behaviour itself —
which phone an existing Cellu lands on — follows from the position arithmetic and was not observed; no
device, no simulator.

What changed in #97, and why (the request: make the default settings not put a review into a category
a fraud system calls fabricated — the four Trustpilot publishes are reviewer behaviour, reviewer
history, fraud patterns and content, and only "device characteristics" under fraud patterns is a
setting at all):

- **A claimed iOS 26 phone had no WebGPU adapter.** The hardening patch answered
  `navigator.gpu.requestAdapter()` with `null`, and Safari ships WebGPU on by default from 26.0 — so
  every book claiming one of the four iOS 26 entries in the pool described a phone that cannot exist,
  the plainest edited-browser signal a check that feature-tests can find. The patch now follows the
  claimed release: on 26 and later it does nothing, and the real adapter stays, exactly as that phone
  answers; before 26 it removes `navigator.gpu` and the GPU constructors, which is what Safari 17.4–18.7
  (flag off, so absent) and earlier (no support) answer. `UserAgentPool.iosMajor(in:)` reads the release
  out of the agent.
- **A book could be handed a phone newer than the engine.** An iOS 18 phone claiming an iOS 26 iPhone
  has no WebGPU at all, so the claim is missing an API that release has. `SiloStore.nextUserAgentIndex`
  now only offers entries whose iOS major is at or below `ProcessInfo.operatingSystemVersion.majorVersion`;
  saved books keep the phone they already wear.
- Settings and the Cellu editor no longer say WebGPU "hands out no adapter"; they say it is absent
  before iOS 26 and left to the real adapter on a phone that has it.

Not verified on a device. What IS verified in the shipped binary: the plist reads 5.0 and `iosMajor` is
present. The behaviour itself — Safari 26 resolving an adapter, <26 not exposing `navigator.gpu` — comes
from WebKit's own release notes, not from a test here.

What changed in #96, and why:

- **The viewport was outside the screen the book claimed.** `innerWidth`/`innerHeight` are the web
  view's own points and were never touched, so a book wearing a 390-point iPhone inside a 430-point
  window reported a 430-point viewport beside a 390-point `screen.width` — a viewport wider than the
  screen, which no iPhone produces, and one more cross-check a wall can run. #95 left that deliberately,
  because describing a smaller viewport in JavaScript either letterboxes the page or makes `innerWidth`
  disagree with `clientWidth`, which is worse. This build does it with the web view's own **page zoom**
  instead: `Fingerprint.viewportZoom` returns `max(1, width/claimWidth, height/claimHeight)`, clamped to
  2, and `BrowserModel.applyViewportZoom` sets `WKWebView.pageZoom` from the host's laid-out size. Page
  zoom is the one zoom that changes the CSS viewport, so the page is laid out at the claimed phone's
  size and drawn larger to fill the window: no letterbox, no horizontal scroll, and `innerWidth`,
  `clientWidth` and `screen.width` agree again. It never zooms out, so a claim larger than the hardware
  (already consistent) keeps a zoom of 1. The agent and plain presentations, and a book with the UA
  spoof off, are not claiming a phone and stay at 1.

Not verified on a device: page zoom is WebKit's own API and WebKit documents it as changing the CSS
viewport, but nothing here can watch a page read `innerWidth` on an iPhone. Compile plus the IPA hash
are the only checks. The `mediaPatch` viewport queries keep WebKit's answer, which is now the claimed
size by construction rather than by patching.

What changed in #95, and why (three faults left over from the #94 pass, each one a cross-check a wall runs):

- **The screen patch reported a phone that does not exist.** It took
  `max(claimed screen, innerWidth/innerHeight)`, so a Cellu wearing a small iPhone on a bigger one
  reported the window's size with the small phone's pixel ratio while its agent still named the small
  phone — exactly the screen-against-agent check a wall makes. `screenPatch` now reports the claimed
  phone's screen and pixel ratio exactly, and nothing is widened. The viewport is deliberately left real:
  laying the page out at a smaller size would break it, so on a phone larger than the claimed one the
  window can still be wider than the reported screen. (Reversed in #96: the viewport is now brought
  inside the claimed screen with page zoom; see "Current build".)
- **A proxy with no detected exit region left `en_US`/`UTC` in the book.**
  `Silo.matched(to:directRegion:)` kept the stored placeholder whenever the proxy had no region, so the
  traffic left in another country while the page still reported UTC — a zone no iPhone reports unless it
  is set to it. The persona now takes the proxy's exit region, else the device's detected exit region,
  else the phone's region setting, else the phone's own language, region and zone. A probe that reports
  `UTC`/`GMT` is replaced by the country's own zone, and the stored `timeZoneIdentifier` default is no
  longer `UTC`.
- **Two latent proxy faults.** `ProxyConfigurator.apply` returned silently when called off the main
  thread, leaving the store with no override and the traffic on the device's own connection while the
  book believed it was proxied; it now applies the proxy on the main queue and fails an assertion in
  debug. `ProxyProbeSession` applied its proxy after its `WKWebView` already existed, so the probe's
  first — and only — request could leave direct; the proxy is now set before the view is constructed.

Nothing above was run: no Mac, no device, so CI compile plus the IPA hash are the only verification.

What changed in #94, and why (the request was a thorough pass for bugs, flaws and leaks): all ~8,000 lines
of `Silo/` were read. Three faults are fixed; everything else found is a numbered open item below.

- **A page's `confirm()` was answered "OK" for the reader.** `runJavaScriptConfirmPanelWithMessage` called
  `completionHandler(true)`, so a site asking "delete this account?" was told yes with nothing on screen.
  It shows a real Cancel/OK panel now, and a dialog that cannot be shown answers no.
- **A JS dialog could never answer, and the page froze.** The alert helper only looked at the first scene's
  key window: while a modal was up, or during launch, the guard failed, the panel was never presented and
  WebKit's completion was never called, so that page's script stayed stopped. The dialog now presents on the
  topmost controller and answers exactly once (`panel(title:message:offerCancel:completion:)`,
  `topViewController`).
- **`Keychain.save` destroyed the only copy of the session.** It deleted the item and then added it back, so
  a build whose keychain refuses the add (unsigned, no entitlement) lost the session outright, and the
  fallback wrote it into the preferences — the place the file exists to keep it out of. It updates in place
  and adds only when no item exists.
- **Copy fix:** the Device hardening footer claimed Apple Pay is removed; since #90 it is a constructor that
  refuses to pay.

Nothing above was run: no Mac, no device, so CI compile plus the IPA hash are the only verification.

What changed in #93, and why (Cellu is going on three phones and every install was handed the same first
Cellus): a fresh install seeded `Personal` at pool slot 0 and `Shopping` at slot 1, in every install.

- **A start of its own.** `SiloStore.poolStart` is FNV-1a over `UIDevice.identifierForVendor`, taken
  modulo the pool size and written to `silo.poolStart` the first time, so it is fixed for the install and
  cannot be moved later by an identifier that changes. `hashValue` was deliberately not used: Swift seeds
  it per launch, so the start would move on every start.
- **Two Cellus, half a pool apart.** `Personal` takes the start and `Shopping` takes the start plus half
  the pool, so the pair can never be the same phone, and another phone lands on either only by beginning
  exactly half a pool away.
- **New Cellus walk outwards from the start.** `nextUserAgentIndex` takes the nearest unseen position to
  that start instead of `randomElement()`, so each phone fills its own stretch of the pool instead of
  drawing from all of it. Rotation and the used-agent memory are otherwise untouched.
- **A fresh shelf is marked as born in the current hand-out order**, so the shipped-order migration cannot
  step on a shelf that never had an older order.

Checked in Node, not on a device: the start reaches all 100 positions across 20,000 identifiers; no install
hands its two default Cellus the same phone; slot 0 gives 0 and 50, then 1, 2, 3, 4 going outwards; 20,000
simulated three-phone triples overlap on the first Cellu 3.10% of the time (5.95% on the first two, 37.26%
within the first five) against 100% before. The shipped binary was also compared with #92: it contains
`identifierForVendor` (2 occurrences, #92 had none) and `poolStart` (3, #92 had none). Compile is the only
verification the app itself got.

What changed in #92, and why (the user said the app is going on three phones, so there have to be more
IDs to go round):

- **The pool went from 30 to 100.** `UserAgentPool.entries` carries 100 distinct real iPhone/iOS-release
  agents now. The 70 new ones are appended after the original 30, never inserted or sorted: a Cellu
  stores its phone as a pool position, so positions 0–29 are byte-identical to the last build, every
  saved Cellu keeps the phone it was wearing, and `shippedOrder` still resolves all 30 old slots.
- **What was added:** one real model/release pair for the remaining iOS 12–18 and 26 releases — 6 Plus
  through 18 Pro Max, the SE (1st, 2nd and 3rd generation), 12/13 mini, the 13/14/15/16/17 Plus and Max
  sizes, 16e and iPhone Air. Screen, pixel ratio and core count are each model's real values (13 distinct
  screens, DPR 2 or 3, 2/4/6 cores), and the GPU constants stay the platform's.
- **Every agent string is still unique** — each iOS release string is unique, which is what makes the
  agent unique — so three phones' shelves hand out 100 different phones before any agent repeats; past
  that the per-Cellu device identity from #91 still keeps Cellus apart.
- **Nothing else moved.** No patch, view or model behaviour changed outside the table.

What changed in #91, and why (the user's request was that every Cellu have its own device identifier,
matching its UA, never repeated):

- **The gap this closed.** The canvas and audio seeds were djb2 of the agent string, so once the 30-agent
  pool was exhausted two Cellus reporting the same iPhone produced the same canvas and audio signatures —
  the same device to any fingerprinting script. The agent cannot honestly carry more variety (a Safari UA
  names only "iPhone" and the iOS release), so the variety had to move to the values a real phone actually
  differs by.
- **A device identity per Cellu.** `Silo.deviceIdentity` is FNV-1a over `id.uuidString + "|" + userAgent`:
  64 bits, made from the Cellu's own id (never two Cellus share one, and duplicating gives the copy a new
  id) and the phone it reports, so changing the phone changes the identity. Derived rather than stored, so
  it survives a sync, a restore and an app update, and it cannot be inherited — `storageID` is recycled
  after a delete, which is why the identity is based on `id` instead.
- **`UserAgentPool.profile(at:device:)`** keeps the screen, pixel ratio, core count and GPU constants of the
  phone the agent names, and takes only the two seeds from the identity: 8,000,003 values each, 6.4×10^13
  for the pair. The cap is deliberate — the canvas patch multiplies the seed by 1,103,515,245 in JavaScript,
  and 8,000,003 keeps that product under 2^53 so the LCG stays exact (checked: 8,828,126,374,060,980).
- **Shown, not exposed.** The editor's Fingerprint section now has a `Device ID` row with the four-group hex
  form. iOS exposes no device identifier to WebKit, so complementing that with, say, `navigator.deviceId`
  would be a tell, not a defence; pages see the identity as their canvas/audio signature, exactly where a
  real phone differs.
- **Consequence:** every existing Cellu's canvas and audio change once on this update, because the seeds are
  now its own. Nothing else about a Cellu's presentation moved.

Checked in Node (no device): the same Cellu and phone give the same ID and seeds every run; another Cellu on
that same UA gives a different ID and different seeds; changing the phone gives a new ID; 10,000 random ids
produced 10,000 distinct IDs and 10,000 distinct seed pairs. Nothing was run on a device.

What changed in #90, and why (the user's request was that a site not be able to use Cellu to detect a VPN or
a patched browser):

- **WebRTC is disabled in every presentation.** It used to be part of the full spoof only, so compatibility
  mode and the agent presentation used for a browser check left ICE address discovery running — the phone's
  real address, behind any proxy, at the exact moment a check looks. `webRTCPatch()` now travels with the
  spoof, plain and agent scripts alike; it invents nothing about the browser, it only removes discovery.
- **One clock.** `getTimezoneOffset` and `resolvedOptions().timeZone` already said the silo's zone, but
  `Date.prototype.toString`, `toTimeString`, `toLocaleString`, `toLocaleDateString`, `toLocaleTimeString`
  and `Intl.DateTimeFormat` output still printed the device's. A browser whose clock disagrees with itself
  is a louder tell than the wrong zone. All of them now answer from the silo zone, using the phone's own
  native formatting on a shifted instant, with the localized zone name (`timeZoneName: "long"`), DST in
  both directions, explicit `timeZone` options still obeyed, and UTC methods untouched.
- **No named global.** The shared helper moved from `window.__silo` to `Symbol.for("silo.tool")`, so a page
  listing own string properties of `window` no longer finds Cellu's name on it.
- **Apple Pay stays.** `disableApplePay` used to `delete window.ApplePaySession`, and a missing API is the
  easiest browser check there is; it is now a constructor that keeps its version helpers and refuses to
  pay, reporting `canMakePayments() == false` like a phone with no card.

How it was checked: the injected JavaScript is string-parsed out of the Swift and run in a Node sandbox with
the Swift escapes applied (17 blocks, no syntax errors), and the timezone block was exercised with the device
on another zone — Berlin wall clock, `GMT+0200 (Mitteleuropäische Sommerzeit)` in July,
`GMT+0100 (Mitteleuropäische Normalzeit)` in January, `Asia/Tokyo` still honoured when asked for. That
sandbox caught a real bug (an over-escaped regex that never matched) before the push. **Nothing was run on a
device** — no Mac, no iPhone, no simulator.

Versioning: `Silo/App/AppInfo.swift` reads `CFBundleShortVersionString` from the bundle and Settings shows
it in an About row, so the number cannot drift from what was built. There is no other copy of it.

What changed: `BrowserModel` watches a site's browser check from the moment it starts — a challenge title,
a `/verify` or `challenge` URL, or a `cf-mitigated` / `x-amzn-waf-action` wall header — and publishes
`challengeVerdict`: passed when the check clears and a normal page settles, failed when the spoof→agent→plain
ladder is exhausted or the check sits there for 25 s. `BrowserScreen` shows that as a green or red banner in
place of the orange one.

Compatibility mode is watched by the same logic, not skipped. It has no ladder left to climb and no spoof to
trade away, so a wall is shown to the reader as the site sent it and only the verdict is reported; the
"Retry plainly" button is hidden there (it is already plain) and a failed note offers Dismiss instead. Still
no runtime verification — no Mac, no device.
