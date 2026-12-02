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

- `Silo/Store/SiloStore.swift` — silos list, default silo, UA memory/rotation, direct-region probe cache,
  clear-data paths, storage measurement.
- `Silo/Models/Silo.swift` — the silo model; `matched(to:directRegion:)` resolves the persona.
- `Silo/Models/UserAgentPool.swift` — 25 distinct real iPhone/iOS Safari agents (iOS 12.0 → 26.2).
- `Silo/Models/FingerprintSettings.swift`, `ProxySettings.swift` (incl. `RegionMap`), `SearchEngine.swift`.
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
  the memory wipes. Rotation happens when the browser closes and when data is cleared.
- A Safari UA never names the phone model — only the iOS version. The pool therefore gives a phone several
  entries only where it really ran several releases. Only real releases; iOS 27 / iPhone 18 were left out
  because their shipping builds could not be verified.
- Persona follows the proxy's exit region, then the detected direct region, then the device region.
  Nothing is user-picked anymore.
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

## Pitfalls already hit

- A stored property without a default breaks the memberwise `init`.
- `UserAgentPool` entries must stay unique strings, or the "no repeat" promise weakens; check with:
  `node -e "…matchAll(/agent\(os: …"` (see repo history).
- XcodeGen picks up new files automatically; `project.yml` needs no edit per file.
- Git on Windows rewrites LF→CRLF on checkout (harmless warnings). Use `git -c` identity flags; do not
  change global git config.

## Open items

1. Device feedback on: the compact bottom bar layout, clear-data/delete stability, UA rotation, Default Silo.
2. Verify the 25-agent pool rotates as intended on a real install.
3. Optionally add iOS 27 / iPhone 18 agents once their real build strings can be confirmed.
4. The browser-check banner now reports passed or failed, in compatibility mode too; unconfirmed on a device
   against a real Cloudflare or AWS WAF wall. The 25 s "failed" timeout is a guess — raise `challengeTimeout`
   if a slow check is cut off.

## Current build

**Version 1.5.** Build `#90` from commit `b94f66f` ("Stop handing sites the tells that reveal a proxy or a
patched browser"), GitHub Actions `iOS IPA` run 46889062732 — success. IPA 1,846,882 bytes, md5
`40c2f57bf2f90c11136cc61bc0f9af06`, from the `build-90` release. The same bytes are at
`artifacts/Silo-unsigned.ipa`, `artifacts/Silo.ipa` and `G:\My Drive\Cellu.ipa` (all four md5s checked).
The unpacked `Info.plist` was read back from that IPA: `CFBundleShortVersionString = 1.5`,
`CFBundleDisplayName = Cellu`, `CFBundleIdentifier = org.iadvocacy.silo`, and the app binary contains the
`silo.tool` string and no longer contains `__silo`. **The next build is 2.**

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
