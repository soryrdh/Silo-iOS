# Cellu: how each Cellu is isolated, and where it leaks

Authored numbers 1–8. Severity H1–H3.

## How the isolation works today

1. **One WebKit data store per Cellu.** `Silo.storageID` is stamped when the book is made and kept
   across edits and renames. `SiloStore.dataStore(for:)` returns the cached
   `WKWebsiteDataStore(forIdentifier:)` for it, and `BrowserSessions` hands that store to the book's
   `WKWebViewConfiguration`. Cookies, localStorage, IndexedDB, service workers and caches all go to
   that identifier's folders under `Library/WebKit` and `Library/Caches`.
2. **The store doubles as the process boundary.** Web views sharing a store share their network and
   content processes; different stores are kept apart, so a renderer crash takes one Cellu, and
   `webViewWebContentProcessDidTerminate` reloads only it.
3. **Each Cellu gets a phone of its own.** `nextUserAgentIndex(avoiding:)` picks a pool position no
   other book holds, nearest to the install's start, so two books never report the same browser;
   the persona script (canvas, screen, GPU, locale, zone) is built from that book's settings.
4. **Memory-only Cellus** (`isEphemeral`) get `WKWebsiteDataStore.nonPersistent()`, one per book, plus
   a cookie mirror in `ephemeralCookies` so an export still works.
5. **Fail closed.** `BrowserSessions.model(for:)` uses the book's own store or a fresh
   non-persistent one — never `WKWebsiteDataStore.default()`. Export and import only touch the
   book's store, through a hidden web view in that store; the cache is never exported; memory-only
   and link books are filtered out of `silos.json` (`persist`) and of `snapshot()`.
6. **Proxy per store.** `ProxyConfigurator.apply` sets `store.proxyConfigurations` before the web view
   is created, and `ProxyProbeSession` applies it to the probe's own throwaway store before its view
   exists — so a book (or a probe) cannot send its first request on the device's connection.
7. **Recycling replaces deletion.** A deleted book is emptied, its folders purged with retries, and its
   identifier is handed to the next new book via `takeRecycledStore()`, which records a pending
   wipe and persists it first. `wipeIfPending` + `whenStoreReady` hold the first page load until
   the wipe finishes, and `init` owes a wipe to any book wearing a recycled identifier.
8. **The account and the disk file carry options, never imports.** `clearedImports` drops
   `pendingCookies`/`pendingCache`/`pendingSiteStorage` before either is written.

The skeleton is sound: store-per-Cellu, process-per-store, agent-per-Cellu, proxy-per-store.

## H1. Evicting a Cellu's session does not stop it
`BrowserSessions.capacity = 4`; a page-load beyond that, or one memory warning (`trim(keeping: 1)`),
calls `discard(id)`, which does exactly `model.stop()` → `webView.stopLoading()` and drops the
dictionary reference. `WKWebView` is kept alive by its own page, so the page — with its timers,
its WebSockets, its service worker and any media that has started — keeps running in that Cellu's
content process with no UI at all. Nothing ever pauses or blanks it, and nothing bounds how many
of these accumulate over a session. A `window.open` popup is loaded into the first view and gets
the same treatment (it is never closed), so a page can spawn scripts that outlive every visible
Cellu. **Effect:** one identity's page keeps networking and storing long after its Cellu was "closed",
which is the opposite of what a Cellu is for — and it is a battery and memory leak on top.
**Fix:** in `discard`, before dropping the model: `webView.loadHTMLString("", baseURL: nil)`
(or `about:blank`) after `stopLoading`, set `isHidden = true`, and enable `configuration.mediaTypesRequiringUserActionForPlayback` so evicted pages cannot play. Keep
`discard` synchronous so the callers that already rely on it stay correct; the page is then blanked
and its process can idle.

## H2. "Clear all data" does not clear a memory-only Cellu
`clearAllData` for an ephemeral book removes `ephemeralStores[silo.id]` and `ephemeralCookies[silo.id]`.
The page storage it wrote — `localStorage`, `sessionStorage`, IndexedDB — lives in the web content
process that `WKWebsiteDataStore.nonPersistent()` shares with every other memory-only Cellu, and
that is never told to clear. Remove the object and the storage is still there for the next page in
that book until the process happens to go away. Storage → "Clear all data" reports "All data
cleared" for a Cellu that still remembers its sites.
**Fix:** `store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince:
.distantPast)` on the ephemeral store (and `httpCookieStore.getAllCookies` + delete) before dropping
it, and only drop the mirror after the completion runs.

## H3. The cookie export's second pass usually lands after the share sheet has gone
`SiloStore.export` hands the cookie-only file over first, then reads each site's saved sign-in
through a hidden page and calls `knownSignIns`. Each host needs up to `CelluSiteStorageRunner.pageTimeout`
(8 s) to load, and the archive can hold up to `maximumHosts`. `SiloListView.exportCookies` accepts
that second pass only while `cookieExport != nil` — the state that is set when the sheet presents
and **cleared when the sheet is dismissed** (`onDismiss`). The sheet appears as soon as the first file
exists, so on a slow connection the sign-ins arrive after the user has already dismissed it: the
second file is written and immediately deleted, and the file that was actually shared never carries
the saved sign-ins at all. The feature exists; in practice it fires only if every page answers
inside the seconds the sheet happens to stay up.
**Fix:** read the sign-ins *before* presenting the sheet (with a progress state and a skip), or keep
the export state alive past dismissal until the second pass finishes.

## H4. Clearing the cache deletes files under a live page
`clearCache` calls `removeData` on the store with the book's web view still on screen, then
`purgeStoreFiles(identifier, roots: ["Caches"])` removes `Library/Caches/<id>` outright while the
network process may still be writing into it. `clearAllData` first discards the session, which is
why it is safe; `clearCache` does not. A page mid-download or mid-write can lose its cache folder
under it. **Fix:** discard the session first (as `clearAllData` does) or let WebKit's own
`removeData` be the whole job, and stop measuring the folder by hand.
**Closed 2026-12-10:** `clearCache` calls `sessions.discard(silo.id)` first (the same line
`clearAllData` uses), then empties the caches; the folder is removed only once no session is left in the
store. Cookies and site storage still stay.

## H5. Deleting a book can delete a live book's store
`discardStore` → `purgeDeletedStore(identifier)` deletes `Library/WebKit/**/<id>` and
`Library/Caches/**/<id>` for up to six passes (~3.8 s), and neither that function nor
`sweepClearedStores` checks that no book still owns the identifier — only `sweepClearedStores`
filters out owned ones, and only at launch. `apply(_ snapshot:)` runs `discardStore` for **every**
book the incoming snapshot lacks, including books this device never had; it does not consult the
`storageID`s the incoming snapshot brings. A shelf saved by an older build that handed the same
identifier to two books — or a pulled snapshot holding a different `storageID` under a book this
device already had — therefore has the surviving book's store files deleted while it is
browsing, and the identifier stays on the purge list (`discardStore` → `rememberPurge`), so the next launch deletes them again. **Fix:** in `discardStore`/`purgeDeletedStore`, re-check
`!silos.contains { $0.storageID == identifier }` before deleting, and in `apply` compute the
discard set from `storageID`s the new shelf does not hold.
**Closed 2026-12-10:** `discardStore` asks `storeIsOwned` before it starts, `purgeDeletedStore` asks it
again before each of its six passes, and `apply` discards only books whose `storageID` the new shelf no
longer holds.


## M1. A page can keep a proxy-bypassing DNS/connection surface alive
`CelluSiteStorageRunner` and the export's hidden page use the Cellu's store, so they are inside the
proxy — good — but the probe endpoints (`ipwho.is`, `ipapi.co`) are also hit by `detectDirectRegion`
for every install that has a Cellu matching its connection without a proxy. That request names the
phone's real country from the device's own connection. It is deliberate (the persona needs it), but
it is not per Cellu, cannot be turned off in Settings, and is made on the first launch after the
shelf appears — before the user has made any Cellu. **Report only:** decide whether that is wanted.

## M2. The recycled-identifier bookkeeping trusts a decoded file
`init` owes a wipe to any book wearing an identifier on the recycled list, and the recycle list is
capped at 8 (`maxRecycledStores`) with the oldest purged. A `silos.json` that is restored from a
backup or pulled from the account can name an identifier that another book on this device also
owns (two books with the same `storageID` are never repaired — `normalizeUserAgents` repairs phones,
nothing repairs stores). Both books then share one cookie jar and one process, which is the one
thing the design promises cannot happen. **Fix:** in `init`, after `load()`, detect duplicate
`storageID`s and give every book after the first a fresh `takeRecycledStore()`.

## M3. Ephemeral books can be handed a pending wipe
`add` skips `takeRecycledStore()` for ephemeral books, but nothing else does: `dataStore(for:)`
takes the ephemeral branch before `wipeIfPending` is ever consulted, so an ephemeral book whose
`storageID` sits on `pendingWipes` leaves that entry pending for ever. Harmless today, but it means
the pending list is not a complete record of what has not been wiped.

## M4. `cachedStoreIDs` and `releaseColdStores` disagree about "open"
`releaseColdStores` keeps the store it was asked for plus the four most recently touched, filtering
by `liveStoreIDs` (books in `openBookIDs`). `BrowserSessions.openBook`/`closeBook` are the only
writers, and `discard` calls `closeBook` **before** it finds out whether a model existed — so a
release for a book that was never open marks it closed. If an evicted view's page is still alive
(see H1) its store object can be let go while the page keeps using it. **Fix:** let H1's blanking
make eviction real first, then keep `closeBook` after the model is actually gone.

## L1. `removeExportFiles` deletes by suffix alone
Any `*.cellu-cookies.json` in the app's temporary folder is deleted at launch and on sheet
dismissal, whoever wrote it. Harmless today; it would bite the day a second exporter exists.

## L2. `deleteStoreFiles` matches by name anywhere under the root
`entries(named:inSubdirectory:)` walks the whole of `Library/WebKit` and `Library/Caches` and matches
a folder whose lowercased name equals the identifier. WebKit has never been seen to make such a
name; the check is a name comparison rather than a known folder shape, so it is listed for
completeness rather than as a live bug.

## Fixed in build #49 / 43.0 (2026-12-12)

Ten ways two Cellus could look like one visitor were found by reading the code. All ten were
reported by the owner as a leak that grows with the number of Cellus. `scripts/isolation-check.sh`
checks each fix against the source, and CI compiles it.

1. **A plain page carried no Cellu noise.** A host that sent a bot wall moved the book to the
   plain presentation, and `plainScript` added only the clipboard lock, the plugin fix, locale, zone
   and WebRTC. Every such Cellu answered with WebKit's own canvas and audio, so one device. **Fixed:**
   `plainScript` now adds the book's own `canvasPatch` and `audioPatch`; the agent, screen, GPU and
   cores stay WebKit's own.
2. **A shelf pulled from the account was not repaired.** `apply(_ snapshot:)` replaced the shelf and
   left duplicate `storageID`s (one cookie jar, one process) and duplicate variants (one canvas and
   audio pair) until the next launch. **Fixed:** it now runs `seedVariantsForExistingSilos()`,
   `separateStores()` and `repairWornIdentities()` before it saves.
3. **Duplicate copied the visitor.** The copy took the original's cookies and cache, so it was the
   same session and the same tracking cookie. **Fixed:** the copy keeps the visited pages only; its
   store starts empty.
4. **A recycled identifier could carry the deleted book's data.** The wipe asked WebKit to remove the
   data, and a page of the deleted book could still write a cookie after that. **Fixed:** identifiers
   are never reused — a new book always gets `freshStore()`, and a deleted one is purged.
5. **Canvas and audio strengths came from the slot number.** `8 + slot % 23` gave every phone's first
   Cellu the same 8% and step, so two pictures stayed about 84% alike. **Fixed:** each strength comes
   from a 64-bit mix of the variant, over 8–40% and 1–3 steps.
6. **The phone record was cleared after 14 Cellus.** A later Cellu then sent a user agent another one
   already sent. **Fixed:** the record is never cleared.
7. **WebRTC was a per-Cellu switch.** A book saved with it off answered with the phone's own address.
   **Fixed:** every script blocks WebRTC, an old book is repaired on load, and the switch shows as
   always on.
8. **An evicted page kept running.** `trim` and `discard` only stopped loading, so timers, sockets and
   the session lived on with no screen. **Fixed:** `BrowserModel.retire()` loads `about:blank` first.

## What the app cannot close

- **clipboard-channel.** The system clipboard is one box for the phone: text copied in one Cellu and
  pasted in another links the two at the site. The page side is fully closed since 49.5 — no read is
  served at all, not even of text the page wrote under a tap, `execCommand("paste")` is refused, and the
  `clipboard-read` permission always answers `denied`. The copy-then-switch path is closed too since 49.0: `ClipboardGuard.clearIfChanged` empties the box as
  the app leaves the screen, but only when it changed while Cellu was in front, so nothing copied in
  Cellu is left for the next app or the next Cellu to paste. What stays open: a clipboard manager or
  a third-party keyboard can read the copy before the clear runs, and text the user pastes into a field
  with their own finger still links the two apps: the app cannot tell a paste the user meant from a read
  a page wants, so that gesture stays open. The thumb is not something the app can police.
- **TLS fingerprint.** Every Cellu sends its requests through WebKit's own network stack, so the TLS
  fingerprint (JA3/JA4), the HTTP/2 settings and the header order are identical for all of them. A
  different proxy address does not change that, and no in-app patch can. Prefer a proxy that resolves
  names itself (SOCKS5h), and treat the shared TLS fingerprint as a known constant of the app.
