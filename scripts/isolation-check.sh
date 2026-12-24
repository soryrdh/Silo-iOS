#!/usr/bin/env bash
# Static confirmation of the ten isolation fixes (build #49 / 43.0).
# Each check reads the source; no device and no Xcode are needed.
cd "$(dirname "$0")/.." || exit 2
fail=0
check() { # name, command
  if eval "$2" >/dev/null 2>&1; then echo "PASS  $1"; else echo "FAIL  $1"; fail=1; fi
}

# 1. Plain page carries the Cellu's own canvas and audio.
check "1a plain layers add canvas and audio" \
  "sed -n '/static func plainLayers/,/^    }/p' Silo/Web/Fingerprint.swift | grep -q 'canvasPatch(phone)' && sed -n '/static func plainLayers/,/^    }/p' Silo/Web/Fingerprint.swift | grep -q 'audioPatch(phone)' && sed -n '/static func plainLayers/,/^    }/p' Silo/Web/Fingerprint.swift | grep -q 'textPatch(phone)' && sed -n '/static func plainLayers/,/^    }/p' Silo/Web/Fingerprint.swift | grep -q 'let claims'"
check "1b plain presentation gets the layered scripts" \
  "grep -q 'ScriptInstaller.install(on: controller, for: silo, plain: next == .plain)' Silo/Web/BrowserModel.swift && ! grep -q 'Fingerprint.plainScript' Silo/Web/BrowserModel.swift"

# 2. A pulled shelf is repaired before use.
check "2  apply(snapshot) repairs stores and identities" \
  "sed -n '/func apply(_ snapshot/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'separateStores()' && sed -n '/func apply(_ snapshot/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'repairWornIdentities()' && sed -n '/func apply(_ snapshot/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'seedVariantsForExistingSilos()'"

# 3. A duplicate starts with an empty store.
check "3  duplicate copies no cookies and no cache" \
  "! sed -n '/func duplicate(_ silo/,/^    }/p' Silo/Store/SiloStore.swift | grep -qE 'writeCookies|copyCache|cookies\\(for:'"

# 4. Identifiers are never reused.
check "4a no recycled identifier is handed out" \
  "! grep -rq 'takeRecycledStore' Silo"
check "4b a deleted identifier is purged, not kept" \
  "! grep -q 'recycledStores.append' Silo/Store/SiloStore.swift"
check "4c new books take freshStore()" \
  "test \$(grep -c 'freshStore()' Silo/Store/SiloStore.swift) -ge 4"

# 5. Canvas and audio strengths follow the variant.
check "5a strengths read the variant, not the slot" \
  "grep -q 'canvasDensityHundredths: density(forVariant: id)' Silo/Models/UserAgentPool.swift && ! grep -q 'forSlot:' Silo/Models/UserAgentPool.swift"
check "5b the pool holds 26 variants per phone, each strength different" \
  "grep -q 'static let variantsPerEntry = 26' Silo/Models/UserAgentPool.swift && ! grep -q 'func mix' Silo/Models/UserAgentPool.swift"
check "5c every variant has its own density and drift" \
  "grep -qF '400 + (id * 457) % 1201' Silo/Models/UserAgentPool.swift && grep -qF '(id * 13_007) % 39_019' Silo/Models/UserAgentPool.swift"

# 6. The phone record is never cleared.
check "6  used phone record is never reset" \
  "! grep -q 'usedUserAgentIndices.removeAll()' Silo/Store/SiloStore.swift"

# 7. WebRTC is closed everywhere.
check "7a every script blocks WebRTC" \
  "! grep -q 'if silo.disableWebRTC' Silo/Web/Fingerprint.swift"
check "7b an old book is repaired, a new one is set" \
  "test \$(grep -c 'disableWebRTC = true' Silo/Store/SiloStore.swift) -ge 3"
check "7c the switch shows as always on" \
  "grep -q 'Toggle(\"Block WebRTC leaks\", isOn: .constant(true))' Silo/Views/FingerprintSettingsView.swift && grep -q 'Toggle(\"Block WebRTC leaks\", isOn: .constant(true))' Silo/Views/SiloEditorView.swift"

# 8. An evicted page is blanked.
check "8a retire() blanks the page" \
  "grep -q 'about:blank' Silo/Web/BrowserModel.swift"
check "8b sessions retire instead of stopping" \
  "! grep -q 'model.stop()' Silo/Web/BrowserSessions.swift && test \$(grep -c 'model.retire()' Silo/Web/BrowserSessions.swift) -ge 2"

# 9 and 10. What the app cannot close is written down, not left silent.
check "9a clipboard reads stay refused" \
  "grep -q 'Read permission denied' Silo/Web/Fingerprint.swift"
check "9b the clipboard channel is written down" \
  "grep -q 'clipboard-channel' ISOLATION-AUDIT.md"
check "9c the clipboard is emptied when Cellu leaves" \
  "grep -q 'ClipboardGuard.clearIfChanged' Silo/App/SiloApp.swift && grep -q 'board.items = \[\]' Silo/App/SiloApp.swift"
check "9d no clipboard read is ever served" \
  "! grep -q 'var written = null' Silo/Web/Fingerprint.swift && grep -q 'var readText = deny' Silo/Web/Fingerprint.swift && grep -q 'if (String(command).toLowerCase() === \"paste\") { return false; }' Silo/Web/Fingerprint.swift"
check "10 the shared TLS stack is written down" \
  "grep -q 'TLS fingerprint' ISOLATION-AUDIT.md"

# ---- Build #50: one check for every detail, a small pool, and a shelf of 20.
check "20a the check compares canvas, audio, variant and device" \
  "grep -q 'sameCanvas: canvas.flatMap' Silo/Web/SelfCheck.swift && grep -q 'sameAudio: audio.flatMap' Silo/Web/SelfCheck.swift && grep -q 'sameVariant: others.first' Silo/Web/SelfCheck.swift && grep -q 'sameDevice: others.first' Silo/Web/SelfCheck.swift"
check "20b the record keeps every detail" \
  "grep -q 'var canvas: String? = nil' Silo/Web/SelfCheck.swift && grep -q 'var audio: String? = nil' Silo/Web/SelfCheck.swift && grep -q 'var deviceID: String? = nil' Silo/Web/SelfCheck.swift && grep -q 'var phone: String? = nil' Silo/Web/SelfCheck.swift"
check "20c a new Cellu is tested before it exists" \
  "grep -q 'while !sharedDetails(of: draft).isEmpty' Silo/Store/SiloStore.swift"
check "20d a new Cellu is checked by itself after it is saved" \
  "grep -q 'checkNewCellu(silo)' Silo/Store/SiloStore.swift && grep -q 'func checkNewCellu' Silo/Store/SiloStore.swift"
check "20e the shelf holds 20 Cellus at most" \
  "grep -q 'static let maxCellus = 20' Silo/Store/SiloStore.swift && grep -q 'guard silo.isTemporary || !cellusFull' Silo/Store/SiloStore.swift && grep -q 'guard !cellusFull else { return nil }' Silo/Store/SiloStore.swift"
check "20f the screen says so" \
  "grep -q '20 Cellu is the limit' Silo/Views/SiloListView.swift"
check "20g the shelf check names the shared detail" \
  "grep -q 'case sharedDetail' Silo/Web/SelfCheck.swift && grep -q 'sharedDetail' Silo/Views/ShelfCheckView.swift"

# ---- Build #51: the web view's own tells are removed, and the surface is a tab.
check "21a the app bridge is hidden from every page" \
  "grep -q 'window.webkit.messageHandlers && location.protocol' Silo/Web/Surface.swift"
check "21b the globals an iPhone Safari has are given back" \
  "grep -q \"'ApplePaySession'\" Silo/Web/Surface.swift && grep -q \"'WebKitMediaKeys'\" Silo/Web/Surface.swift"
check "21c a tab is not an installed app" \
  "grep -q \"'standalone' in navigator\" Silo/Web/Surface.swift && grep -q \"'(display-mode: browser)': true\" Silo/Web/Surface.swift"
check "21d the APIs a web view adds are taken away" \
  "grep -q \"'mediaCapabilities'\" Silo/Web/Surface.swift && grep -q \"'userAgentData'\" Silo/Web/Surface.swift && grep -q \"'PushManager'\" Silo/Web/Surface.swift"
check "21e the window has no border the page can read" \
  "grep -q \"live(holder(W, 'outerWidth')\" Silo/Web/Surface.swift && grep -q \"'availWidth'\" Silo/Web/Surface.swift"
check "21f a phone answers the pointer and hover queries" \
  "grep -q \"'(pointer: coarse)': true\" Silo/Web/Surface.swift && grep -q \"'(hover: none)': true\" Silo/Web/Surface.swift"
check "21g the touch screen reports five points" \
  "grep -q 'maxTouchPoints !== 5' Silo/Web/Surface.swift"
check "21h the cameras an iPhone has are listed" \
  "test \$(grep -c \"kind: 'videoinput'\" Silo/Web/Surface.swift) -ge 2 && grep -q \"kind: 'audioinput'\" Silo/Web/Surface.swift"
check "21i WebGPU names no chip" \
  "grep -q \"requestAdapter'\" Silo/Web/Surface.swift"
check "21j the bridge is hidden in every script the app builds" \
  "test \$(grep -c 'Surface.bridge()' Silo/Web/Fingerprint.swift) -ge 2"
check "21k the surface travels with the page and the check" \
  "test \$(grep -c 'Surface.tells(darkScheme' Silo/Web/Fingerprint.swift) -ge 2"
check "21l the colour habit is the Cellu's own" \
  "grep -q 'darkScheme: silo.variant % 2 == 0' Silo/Web/Fingerprint.swift"
check "21m a patched function still reads as native" \
  "grep -q 'function ' + name + '() { \[native code\] }' Silo/Web/Surface.swift"

# ---- Build #52: the exit is read from this account's own server.
check "22a the Worker answers where the caller leaves from" \
  "grep -q 'path === \"/v1/ip\"' Backend/src/worker.js && grep -q 'function exitEcho' Backend/src/worker.js"
check "22b the answer is the shape the probe parses" \
  "grep -q 'country_code:' Backend/src/worker.js && grep -q 'timezone: zone ? { id: zone }' Backend/src/worker.js"
check "22c the answer is never cached" \
  "sed -n '/function exitEcho/,/^}/p' Backend/src/worker.js | grep -q 'no-store'"
check "22d the probe asks this server first" \
  "grep -q 'URL(string: ProxyProbe.ownServer + \"/v1/ip\")' Silo/Web/ProxyConfigurator.swift"
check "22e the server is the account server this build is set to" \
  "grep -q 'static var ownServer: String { SyncEngine.suggestedServer }' Silo/Web/ProxyConfigurator.swift"
check "22f the probe asks no third party (build #78)" \
  "! grep -q 'ipwho.is' Silo/Web/ProxyConfigurator.swift && ! grep -q 'ipapi.co' Silo/Web/ProxyConfigurator.swift"

# ---- Build #53: bigger data, not more code.
check "23a the rule file carries all three lists" \
  "test \$(grep -c '^!domains' Silo/Resources/easylist-rules.txt) -eq 1 && test \$(sed -n 's/^!domains //p' Silo/Resources/easylist-rules.txt) -ge 80000"
check "23b the generator reads EasyList, EasyPrivacy and Peter Lowe" \
  "grep -q 'EasyPrivacy' Tools/lists.mjs && grep -q 'Peter Lowe' Tools/lists.mjs && test -f Tools/lists.mjs"
check "23c every list keeps its rules in the file" \
  "grep -q '^\*|' Silo/Resources/easylist-rules.txt && grep -q '^s|' Silo/Resources/easylist-rules.txt"
check "23d the persona table covers the world" \
  "test \$(grep -c '^        \"[A-Z][A-Z]\": (' Silo/Models/ProxySettings.swift) -ge 150"
check "23e the catalogue names real releases from 18 on" \
  "grep -q 'os: \"18_0\"' Silo/Models/UserAgentPool.swift && grep -q 'os: \"27_2_1\"' Silo/Models/UserAgentPool.swift"
check "23f three languages ship beside English" \
  "test \$(grep -c '^\"' Silo/Resources/de.lproj/Localizable.strings) -ge 40 && test \$(grep -c '^\"' Silo/Resources/fr.lproj/Localizable.strings) -ge 40 && test \$(grep -c '^\"' Silo/Resources/es.lproj/Localizable.strings) -ge 40"
check "23g every language file has the same keys" \
  "test \$(diff <(sed -n 's/^\\("[^\"]*"\\) = .*/\\1/p' Silo/Resources/de.lproj/Localizable.strings) <(sed -n 's/^\\("[^\"]*"\\) = .*/\\1/p' Silo/Resources/es.lproj/Localizable.strings) | wc -l) -eq 0"

# ---- Build #54: a rule that names a path is dropped, never widened.
check "24a the generator drops a rule that names a path" \
  "grep -q 'Nothing may follow the host but' Tools/lists.mjs && grep -q 'rest !== \"\" && rest !== \"^\"' Tools/lists.mjs && grep -q \"rest !== '' && rest !== '^'\" Tools/easylist.mjs"
check "24b the bare-host reader drops a caret or a slash" \
  "grep -qF 'A bare-host source names no path' Tools/lists.mjs && grep -qF 'host.includes(\"^\") || host.includes(\"/\")' Tools/lists.mjs"
check "24c no widened host ships in the rule file" \
  "! grep -qE '(^|[ |])(github\\.com|jsdelivr\\.net|googleapis\\.com|gstatic\\.com|amazon\\.com|microsoft\\.com|linkedin\\.com|chatgpt\\.com)([ |]\$)' Silo/Resources/easylist-rules.txt"
check "24d the shipped file stays inside its budget" \
  "test \$(sed -n 's/^!domains //p' Silo/Resources/easylist-rules.txt) -ge 80000 && test \$(sed -n 's/^!domains //p' Silo/Resources/easylist-rules.txt) -le 107970"
check "24e the rule self-test ships with the tools" \
  "test -f Tools/lists.test.mjs && grep -q 'Tools/lists.test.mjs' .github/workflows/ios.yml"

# ---- Build #55: every variant answers with its own audio reading.
check "25a the audio patch shapes the render a page hashes" \
  "grep -q 'OfflineAudioContext' Silo/Web/Fingerprint.swift && grep -q 'startRendering' Silo/Web/Fingerprint.swift"
check "25b the render is shaped however the page waits for it" \
  "grep -q 'oncomplete' Silo/Web/Fingerprint.swift && grep -q 'type === \"complete\"' Silo/Web/Fingerprint.swift"
check "25c the audio gain stays inside a phone's range" \
  "grep -qF -- '-100_000 + (id * 9_301) % 200_003' Silo/Models/UserAgentPool.swift && grep -q 'audioGainBillionths' Silo/Models/UserAgentPool.swift"
check "25d variants are far apart in the audio sequence" \
  "grep -q 'id \* 18_913' Silo/Models/UserAgentPool.swift"
check "25e the audio self-test ships and runs in CI" \
  "test -f Tools/audio.test.mjs && grep -q 'Tools/audio.test.mjs' .github/workflows/ios.yml"

# ---- Build #56: every variant paints a different canvas, not just a different hash.
check "26a the canvas sequence is a 32-bit xorshift" \
  "grep -q 'state ^= state << 13' Silo/Web/Fingerprint.swift && grep -q 'Math.imul(x, 0x7feb352d)' Silo/Web/Fingerprint.swift"
check "26b the old double-width linear step is gone" \
  "! grep -qF 'state = (state * 1103515245' Silo/Web/Fingerprint.swift"
check "26c a canvas step moves up or down, clamped at both ends" \
  "grep -q 'move = function (value, sign, amount)' Silo/Web/Fingerprint.swift && grep -q 'sign < 0 ? 255 - amount : 255' Silo/Web/Fingerprint.swift"
check "26d every variant has its own density and step" \
  "grep -qF '400 + (id * 457) % 1201' Silo/Models/UserAgentPool.swift && grep -qF '1 + (id * 23) % 3' Silo/Models/UserAgentPool.swift"

# ---- Build #57: 650 variants, each a brand new phone.
check "27a the pool holds 38 phones at 26 variants, 988 in all" \
  "test \$(grep -c 'entry(\"iPhone' Silo/Models/UserAgentPool.swift) -eq 38 && grep -q 'variantsPerEntry = 26' Silo/Models/UserAgentPool.swift"
check "27b one variant is a light haze and the next a heavy one" \
  "grep -qF '400 + (id * 457) % 1201' Silo/Models/UserAgentPool.swift && grep -qF '1 + (id * 23) % 3' Silo/Models/UserAgentPool.swift"
check "27c every variant shifts colour by its own tint" \
  "grep -qF '(id * 37) % 3' Silo/Models/UserAgentPool.swift && grep -q 'canvasTint' Silo/Web/Fingerprint.swift && grep -qF 'delta + (next() < 0.5 ? 0 : tint)' Silo/Web/Fingerprint.swift && ! grep -qF 'delta + tint' Silo/Web/Fingerprint.swift"
check "27d the audio gain is a hundredth of a percent either way" \
  "grep -qF -- '-100_000 + (id * 9_301) % 200_003' Silo/Models/UserAgentPool.swift && ! grep -q -- '-300_000' Silo/Models/UserAgentPool.swift"
check "27e the shared-detail check compares the tint too" \
  "grep -q 'worn.canvasTint == profile.canvasTint' Silo/Store/SiloStore.swift"

# ---- Build #58: the 17 and the 18 Pro Max get the depth the 16 Pro Max has.
check "28a the 17 Pro Max has fifteen releases" \
  "test \$(grep -c 'entry(\"iPhone 17 Pro Max\"' Silo/Models/UserAgentPool.swift) -eq 15"
check "28b the 18 Pro Max has seven releases" \
  "test \$(grep -c 'entry(\"iPhone 18 Pro Max\"' Silo/Models/UserAgentPool.swift) -eq 7"
check "28c the canvas step reaches three" \
  "grep -qF '1 + (id * 23) % 3' Silo/Models/UserAgentPool.swift"
check "28d every variant has one of three tints" \
  "grep -qF '(id * 37) % 3' Silo/Models/UserAgentPool.swift"
check "28e the self-tests agree on 988 variants" \
  "grep -q 'const entries = 38' Tools/canvas.test.mjs && grep -q 'const entries = 38' Tools/audio.test.mjs"
check "26e the canvas self-test ships and runs in CI" \
  "test -f Tools/canvas.test.mjs && grep -q 'Tools/canvas.test.mjs' .github/workflows/ios.yml"

# ---- Build #73: the clock follows the persona through every clock a page can read.
check "9e the local getters, the constructor, the parser and Temporal follow it" \
  "grep -q 'var getters = ' Silo/Web/Fingerprint.swift && grep -q 'var moved = wall(this) || this' Silo/Web/Fingerprint.swift && grep -q 'new Proxy(NativeDate' Silo/Web/Fingerprint.swift && grep -q 'isLocalText' Silo/Web/Fingerprint.swift && grep -q 'Temporal.Now' Silo/Web/Fingerprint.swift"
check "9f the check page reads every clock in one row" \
  "grep -q 'function clockText' Silo/Resources/SelfCheck/self-check.html && grep -q 'add(.Clock., clockText())' Silo/Resources/SelfCheck/self-check.html"

# ---- Build #74: the clock follows the exit through a proxy or a VPN too.
check "9g a proxied Cellu never borrows the phone's own region" \
  "grep -q 'if let proxy = usableProxy {' Silo/Models/Silo.swift && ! grep -q 'proxy.region ?? directRegion' Silo/Models/Silo.swift"
check "9h a proxy that never answered is asked when the page waits for its exit" \
  "grep -q 'func detectRegion(for proxyID: UUID, force: Bool = false, required: Bool = false,' Silo/Store/SiloStore.swift && grep -q 'store.detectRegion(for: proxy.id, force: force, required: true)' Silo/Views/BrowserScreen.swift"
check "9i the open page is built again when the persona moves" \
  "grep -q 'onChange(of: persona)' Silo/Views/BrowserScreen.swift"
check "9j a changed tunnel beats the trust window" \
  "grep -q '!force, !required, !tunnelChanged, !tunnelMoved, !pathChanged' Silo/Store/SiloStore.swift"
check "9k the check reads the persona, not the stored book" \
  "grep -q 'silo.matched(to: proxy, directRegion: directRegion)' Silo/Web/SelfCheck.swift"

# ---- Build #75: the check page names a clock that disagrees with the exit.
check "9l the check compares the clock zone with the exit country" \
  "grep -q 'struct ClockExitComparison' Silo/Web/SelfCheck.swift && grep -q 'MISMATCH: the clock says' Silo/Web/SelfCheck.swift"
check "9m both check screens show the MISMATCH flag" \
  "grep -q 'clockVsExitRow(comparison)' Silo/Views/SelfCheckView.swift && grep -q 'Clock vs exit' Silo/Views/ShelfCheckView.swift && grep -q 'MISMATCH' Silo/Views/SelfCheckView.swift"

# ---- Build #76: a moved exit, a waiting first page, and the language line.
check "9n a moved proxy exit is asked again and saved to its own file" \
  "grep -q 'proxyTrustWindow' Silo/Store/SiloStore.swift && grep -q 'lastProbed' Silo/Models/ProxySettings.swift && grep -q 'self.persistProxies()' Silo/Store/SiloStore.swift"
check "9o a check that disagrees saves the exit it measured" \
  "grep -q 'func adoptMeasuredExit' Silo/Store/SiloStore.swift && grep -q 'onDisagreement' Silo/Web/SelfCheck.swift && grep -q 'adoptMeasuredExit' Silo/Views/SelfCheckView.swift && grep -q 'adoptMeasuredExit' Silo/Views/ShelfCheckView.swift"
check "9p the first page waits for a proxy's exit" \
  "grep -q 'exitUnknown' Silo/Views/BrowserScreen.swift && grep -q 'proxyProbeWaiters' Silo/Store/SiloStore.swift"
check "9q a plain connection is trusted for an hour and a path change asks again" \
  "grep -q 'tunnel.isActive ? 60 : 3600' Silo/Store/SiloStore.swift && grep -q 'NWPathMonitor' Silo/Store/SiloStore.swift && grep -q 'refreshDirectSilos' Silo/Store/SiloStore.swift"
check "9r the check compares the language with the exit country" \
  "grep -q 'struct LanguageExitComparison' Silo/Web/SelfCheck.swift && grep -q 'Language vs exit' Silo/Views/SelfCheckView.swift && grep -q 'Language vs exit' Silo/Views/ShelfCheckView.swift"
check "9s a Card says when its proxy's exit is not known" \
  "grep -q 'Exit not detected' Silo/Views/SiloListView.swift && grep -q 'secondaryLanguages' Silo/Models/ProxySettings.swift"

# ---- Build #77: a VPN move is followed faster and a corrected check is read again.
check "9t coming back to the app no longer searches the exit again" \
  "grep -q 'store.detectDirectRegion()' Silo/App/SiloApp.swift && ! grep -q 'foreground' Silo/App/SiloApp.swift && ! grep -q 'foreground: Bool' Silo/Store/SiloStore.swift"
check "9u the tunnel state is saved with the direct region" \
  "grep -q 'directRegionTunnelKey' Silo/Store/SiloStore.swift && grep -q 'tunnelMoved' Silo/Store/SiloStore.swift && grep -q 'var signature: String' Silo/Web/PhoneTunnel.swift"
check "9v a proxy with a missing or unusable exit never borrows the phone's zone" \
  "grep -q 'usableProxy' Silo/Models/Silo.swift && grep -q 'proxy?.isUsable == true' Silo/Models/Silo.swift"
check "9w a check that disagrees runs once more with the measured exit" \
  "grep -q 'func retry(with region: ProxyRegion)' Silo/Web/SelfCheck.swift && grep -q 'retry(with: exit)' Silo/Web/SelfCheck.swift && grep -q 'retries == 0' Silo/Web/SelfCheck.swift"
check "9x the app version is 73.0" \
  "grep -q 'MARKETING_VERSION: \"73.0\"' project.yml"
# ---- Build #109: no retired visitor ID is repeated, Cellu or Trustpilot.
check "9d8 no retired visitor ID is repeated, Cellu or Trustpilot" \
  "grep -q 'var retiredTrustpilotIDs: \[String\]? = nil' Silo/Models/CelluLedger.swift && grep -q 'static func retireTrustpilot' Silo/Models/CelluLedger.swift && grep -q 'static func clearTrustpilot' Silo/Models/CelluLedger.swift && grep -q 'static func holds(trustpilotVisitorID' Silo/Models/CelluLedger.swift && sed -n '/static func record(_ silo: Silo)/,/^    }/p' Silo/Models/CelluLedger.swift | grep -q 'row.retiredTrustpilotIDs = rows\[index\].retiredTrustpilotIDs' && grep -q 'static func holds(visitorID' Silo/Web/SelfCheck.swift && grep -q 'private func retireIdentity(of' Silo/Store/SiloStore.swift && grep -q 'private func visitorIDIsHeld' Silo/Store/SiloStore.swift && sed -n '/func readTrustpilot(for silo: Silo)/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'visitorIDIsHeld' && sed -n '/func readTrustpilot(for silo: Silo)/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'giveNewIdentity(to: silo)' && sed -n '/func update(_ silo: Silo)/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'retireIdentity(of: silo.id)' && sed -n '/func rotateUserAgent(for silo: Silo)/,/func rememberPage/p' Silo/Store/SiloStore.swift | grep -q 'retireIdentity(of: silo.id)' && sed -n '/func giveNewIdentity(to silo: Silo)/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'VisitorLedger.retire(silo.id)'"

# ---- Build #78: no page falls back to the real phone.
check "9y no browsing persona falls back to the phone" \
  "! sed -n '/func matched(to proxy/,/^    }/p' Silo/Models/Silo.swift | grep -q 'devicePersona' && grep -q 'neutralPersona' Silo/Models/Silo.swift && grep -q 'static let neutralPersona' Silo/Models/ProxySettings.swift"
check "9z the probe asks this account's server only" \
  "! grep -q 'ipwho.is' Silo/Web/ProxyConfigurator.swift && ! grep -q 'ipapi.co' Silo/Web/ProxyConfigurator.swift && grep -q 'ProxyProbe.ownServer + \"/v1/ip\"' Silo/Web/ProxyConfigurator.swift"
check "9aa an unusable proxy refuses to open the Cellu" \
  "grep -q 'refusedProxy' Silo/Views/BrowserScreen.swift && grep -q 'Proxy is not usable' Silo/Views/BrowserScreen.swift && grep -q 'guard !refusedProxy else' Silo/Views/BrowserScreen.swift"
check "9ab the page is held until the exit is known" \
  "grep -q 'exitUnknown' Silo/Views/BrowserScreen.swift && grep -q 'Checking exit region' Silo/Views/BrowserScreen.swift && ! grep -q 'waitingForExit' Silo/Views/BrowserScreen.swift && ! grep -q 'deadline: .now() + 2' Silo/Views/BrowserScreen.swift"
check "9ac the persona table covers every ISO country and Kosovo" \
  "test \$(grep -c '^        \"[A-Z][A-Z]\": (' Silo/Models/ProxySettings.swift) -ge 250"
check "9ad the leak patches run with the privacy layer off" \
  "grep -q 'let claims = silo.antiFingerprinting || silo.deviceMode' Silo/Web/Fingerprint.swift && ! grep -q 'return clockScript' Silo/Web/Fingerprint.swift && test \$(grep -c 'Surface.bridge()' Silo/Web/Fingerprint.swift) -ge 2 && test \$(grep -c 'webRTCPatch()' Silo/Web/Fingerprint.swift) -ge 2"

# ---- Build #79: nearby exits are kept and compared.
check "9ae the probe keeps the exit ASN and the address in one form" \
  "grep -q 'var asn: Int? = nil' Silo/Models/ProxySettings.swift && grep -q 'ExitNetwork.normalized(object' Silo/Web/ProxyConfigurator.swift && grep -q 'ip: address, asn: asn' Silo/Web/ProxyConfigurator.swift"
check "9af exits are compared by /24, /64 and ASN" \
  "grep -q 'sameNetwork' Silo/Web/SelfCheck.swift && grep -q '0/24' Silo/Models/ProxySettings.swift && grep -q '::/64' Silo/Models/ProxySettings.swift && grep -q 'row.asn == asn' Silo/Models/ProxySettings.swift && grep -q 'ExitNetwork.match(exit, among: fresh)' Silo/Web/SelfCheck.swift && grep -q 'ExitNetwork.normalized(\$0.ip)' Silo/Web/SelfCheck.swift"
check "9ag both check screens show the nearby-network warning" \
  "grep -q 'New visitor, same network' Silo/Views/SelfCheckView.swift && grep -q 'sameNetwork' Silo/Views/ShelfCheckView.swift && grep -q 'case sameNetwork(String, String)' Silo/Web/SelfCheck.swift && ! grep -q 'sameNetwork == nil' Silo/Web/SelfCheck.swift"

# ---- Build #80: seven leaks and flaws from the build 79 audit are closed.
check "9ah the hidden export/import view carries the Cellu's script and agent" \
  "grep -qF 'CelluSiteStorageRunner(silo: silo.matched(to: proxy(for: silo), directRegion: directRegion), dataStore:' Silo/Store/SiloStore.swift && grep -q 'ScriptInstaller.install(on: controller, for: silo, plain: silo.compatibilityMode)' Silo/Store/CelluSiteStorageRunner.swift && grep -q 'view.customUserAgent' Silo/Store/CelluSiteStorageRunner.swift"
check "9ai a non-web scheme opens only from a tapped link" \
  "grep -q 'navigationType == .linkActivated' Silo/Web/BrowserModel.swift"
check "9aj blob and data workers are patched, modules are rewritten, service workers are refused" \
  "grep -q 'resolved.protocol === \"blob:\" || resolved.protocol === \"data:\"' Silo/Web/Fingerprint.swift && grep -q 'absolutize(body, url)' Silo/Web/Fingerprint.swift && grep -q 'isModule = !!(options && options.type === \"module\")' Silo/Web/Fingerprint.swift && grep -q 'Service worker registration is not available' Silo/Web/Fingerprint.swift"
check "9ak the layered persona claims the phone's core count" \
  "sed -n '/static func scriptLayers/,/static func plainLayers/p' Silo/Web/Fingerprint.swift | grep -q 'hardwarePatch(phone)'"
check "9al IPv6 exits are canonicalized before comparison" \
  "grep -q 'canonicalIPv6' Silo/Models/ProxySettings.swift && grep -q 'inet_pton(AF_INET6' Silo/Models/ProxySettings.swift && grep -q 'inet_ntop(AF_INET6' Silo/Models/ProxySettings.swift"
check "9am the self-check page reads its own folder only" \
  "grep -q 'subdirectory: \"SelfCheck\"' Silo/Web/SelfCheck.swift && test -f Silo/Resources/SelfCheck/self-check.html && test -f Silo/Resources/SelfCheck/fingerprintjs-5.3.0.min.js && ! test -f Silo/Resources/self-check.html && grep -q 'type: folder' project.yml"
check "9an rule-list identifiers hold a hash, not the store UUID" \
  "grep -q 'var hash: UInt64 = 0xcbf29ce484222325' Silo/Web/RuleBuilder.swift && grep -q 'return \"silo-\" + String(hash, radix: 16)' Silo/Web/RuleBuilder.swift"

# ---- Build #81: workers carry the phone, Intl answers the persona, CSS matches.
check "9ao worker canvas, GPU and audio patches travel with the Cellu" \
  "sed -n '/var workerParts/,/let workerScript/p' Silo/Web/Fingerprint.swift | grep -q 'canvasPatch(phone)' && sed -n '/var workerParts/,/let workerScript/p' Silo/Web/Fingerprint.swift | grep -q 'gpuPatch(phone)' && sed -n '/var workerParts/,/let workerScript/p' Silo/Web/Fingerprint.swift | grep -q 'audioPatch(phone)' && grep -q 'workerParts.append(canvasPatch(phone))' Silo/Web/Fingerprint.swift"
check "9ap every Intl constructor and locale method takes the Cellu's locale" \
  "grep -q 'DateTimeFormat.*NumberFormat.*Collator.*PluralRules' Silo/Web/Fingerprint.swift && grep -q 'var Native = I && I' Silo/Web/Fingerprint.swift && grep -q 'options.locale = tag' Silo/Web/Fingerprint.swift && grep -q 'toLocaleLowerCase' Silo/Web/Fingerprint.swift && grep -q 'localize(window.Number' Silo/Web/Fingerprint.swift"
check "9aq the web views answer the Cellu's colour scheme in CSS too" \
  "grep -q 'overrideUserInterfaceStyle = silo.variant % 2 == 0 ? .dark : .light' Silo/Web/BrowserModel.swift && grep -q 'overrideUserInterfaceStyle = silo.variant % 2 == 0 ? .dark : .light' Silo/Store/CelluSiteStorageRunner.swift && grep -q 'overrideUserInterfaceStyle = silo.variant % 2 == 0 ? .dark : .light' Silo/Web/SelfCheck.swift"
check "9ar the hidden export view has the phone's screen size" \
  "grep -q 'let screen = UserAgentPool.profile(at: silo.userAgentIndex, variant: silo.variant)' Silo/Store/CelluSiteStorageRunner.swift && ! grep -q 'width: 390, height: 844' Silo/Store/CelluSiteStorageRunner.swift"

# ---- Build #82: the Persona Detect now button reads the store, reports, and frees its probe.
check "9as the Cellu editor reads the proxy list and direct region from the store" \
  "grep -q '@ObservedObject private var store: SiloStore' Silo/Views/SiloEditorView.swift && ! grep -q '@State private var proxies' Silo/Views/SiloEditorView.swift && grep -q 'return store.proxies.first { \$0.id == id }' Silo/Views/SiloEditorView.swift && grep -q 'private var directRegion: ProxyRegion? { store.directRegion }' Silo/Views/SiloEditorView.swift"
check "9at a direct probe shows its spinner, answer and error" \
  "grep -q 'detectingDirect' Silo/Views/SiloEditorView.swift && grep -q 'directNote' Silo/Views/SiloEditorView.swift && grep -q 'store.detectDirectRegion(force: true)' Silo/Views/SiloEditorView.swift && grep -q 'completion: ((ProxyProbeError?) -> Void)? = nil' Silo/Store/SiloStore.swift && grep -q 'outcome = error' Silo/Store/SiloStore.swift && grep -q 'waiter(outcome)' Silo/Store/SiloStore.swift"
check "9au probe errors fit a proxy or a direct connection" \
  "grep -q 'The connection did not answer' Silo/Web/ProxyConfigurator.swift && grep -q 'The server answered, but not with a location' Silo/Web/ProxyConfigurator.swift && grep -q 'noAnswerMessage' Silo/Web/ProxyConfigurator.swift && grep -q 'badAnswerMessage' Silo/Web/ProxyConfigurator.swift && ! grep -q 'The proxy did not answer. Check the host, port and protocol.\"))' Silo/Web/ProxyConfigurator.swift"
check "9av each probe session is freed when it settles" \
  "grep -q 'private static var sessions: \[UUID: ProxyProbeSession\] = \[:\]' Silo/Web/ProxyConfigurator.swift && grep -q 'sessions.removeValue(forKey: id)' Silo/Web/ProxyConfigurator.swift && grep -q 'sessions\[id\] = session' Silo/Web/ProxyConfigurator.swift && ! grep -q 'sessions.removeAll { \$0 === session }' Silo/Web/ProxyConfigurator.swift"

# ---- Build #83: the built-in Mullvad proxies are removed.
check "9aw the built-in Mullvad list is gone" \
  "! test -f Silo/Models/ProxyDefaults.swift && ! grep -rq 'ProxyDefaults' Silo && ! grep -rq 'mullvadHosts' Silo"
check "9ax saved and synced Mullvad proxies are dropped and Cellus are cleaned" \
  "grep -q 'removeMullvadProxies()' Silo/Store/SiloStore.swift && grep -q 'private static func isMullvad' Silo/Store/SiloStore.swift && grep -q 'relays.mullvad.net' Silo/Store/SiloStore.swift && grep -q 'proxies.filter { !SiloStore.isMullvad(\$0) }' Silo/Store/SiloStore.swift && ! grep -q 'seedBuiltInProxies' Silo/Store/SiloStore.swift"
check "9ay both proxy screens have no MULLVAD section" \
  "! grep -q 'mullvadEntries' Silo/Views/ProxyListView.swift && ! grep -q 'mullvadEntries' Silo/Views/SiloProxiesView.swift && ! grep -q 'MULLVAD' Silo/Views/ProxyListView.swift && ! grep -q 'MULLVAD' Silo/Views/SiloProxiesView.swift"

# ---- Build #85: the audit fixes.
check "9bd apply repairs phones from the account" \
  "sed -n '/func apply(_ snapshot/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'normalizeUserAgents()'"
check "9be update marks the new variant used when a phone is replaced" \
  "grep -A5 'if wornAgents.contains' Silo/Store/SiloStore.swift | grep -q 'assignVariant(to: &silo)'"
check "9bf a session ends only on the account server's code" \
  "grep -q 'session_invalid' Backend/src/worker.js && grep -q 'session_invalid' Silo/Sync/SyncEngine.swift && ! grep -q 'reason != nil' Silo/Sync/SyncEngine.swift"
check "9bg the account clamps the saved time" \
  "grep -q 'server - 300' Backend/src/worker.js && grep -q 'server + 300' Backend/src/worker.js"
check "9bh the exported origin comes from the app, not the page" \
  "grep -q 'let origin = fallbackOrigin' Silo/Models/CelluSiteStorage.swift && ! grep -q '?? fallbackOrigin' Silo/Models/CelluSiteStorage.swift"
check "9bi history strips query and fragment" \
  "sed -n '/func recordVisit/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'pageWithoutSecrets'"
check "9bj deleting or clearing a Cellu forgets its tabs" \
  "sed -n '/private func discardStore/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'BrowserTabs.forget' && sed -n '/func clearAllData/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'BrowserTabs.forget'"
check "9bk an imported origin is a real public name" \
  "grep -q 'parts.count >= 2, parts.allSatisfy' Silo/Models/CelluSiteStorage.swift && grep -qF 'octets[0] >= 224' Silo/Models/CelluSiteStorage.swift && grep -qF '(64...127)' Silo/Models/CelluSiteStorage.swift"
check "9bl a popup opens only from a tap and links use known schemes" \
  "grep -q 'allowedSchemes' Silo/Web/BrowserModel.swift && grep -q 'mailto' Silo/Web/BrowserModel.swift && sed -n '/createWebViewWith configuration/,/return nil/p' Silo/Web/BrowserModel.swift | grep -q 'navigationType == .linkActivated'"
check "9bm a retired Cellu's phone is compared too" \
  "test \$(grep -c 'phone == value' Silo/Web/SelfCheck.swift) -ge 2 && grep -q 'isRetired && ' Silo/Web/SelfCheck.swift"
check "9bn a dialog drops its background observer when answered" \
  "test \$(sed -n '/private func panel/,/^    }/p' Silo/Web/BrowserModel.swift | grep -c 'stopObserving') -ge 3"

# ---- Build #84: the hidden export/import page follows the exit, storage uses the whole variant,
# and no two Cellus report the same user agent.
check "9bb shared details and the check page compare the user agent" \
  "grep -q 'if other.userAgent == silo.userAgent' Silo/Store/SiloStore.swift && grep -q 'var sameUserAgent: Entry?' Silo/Web/SelfCheck.swift && grep -q 'sameUserAgent: agent.flatMap' Silo/Web/SelfCheck.swift && grep -q 'sameDevice == nil && sameUserAgent == nil' Silo/Web/SelfCheck.swift && grep -q 'sameUserAgent { return (' Silo/Web/SelfCheck.swift"
check "9bc a picked phone another Cellu reports is never kept" \
  "grep -q 'if silos\[index\].userAgentChosen { silos\[index\].userAgentChosen = false }' Silo/Store/SiloStore.swift && grep -q 'let wornAgents = Set(silos.filter' Silo/Store/SiloStore.swift && grep -q 'let heldAgents = Set(silos.map' Silo/Store/SiloStore.swift && grep -q 'private var phoneChoices: \[Int\]' Silo/Views/SiloEditorView.swift && grep -q 'ForEach(phoneChoices' Silo/Views/SiloEditorView.swift"
check "9az the hidden export/import page uses the exit-matched persona" \
  "grep -qF 'CelluSiteStorageRunner(silo: silo.matched(to: proxy(for: silo), directRegion: directRegion)' Silo/Store/SiloStore.swift && test \$(grep -cF 'CelluSiteStorageRunner(silo: silo.matched(to: proxy(for: silo), directRegion: directRegion)' Silo/Store/SiloStore.swift) -ge 2 && ! grep -q 'CelluSiteStorageRunner(silo: silo, dataStore' Silo/Store/SiloStore.swift"
check "9ba the storage offset and fill come from the whole variant ID" \
  "grep -qF '5 + (id * 9) % 89' Silo/Models/UserAgentPool.swift && grep -qF '11 + (id * 13) % 37' Silo/Models/UserAgentPool.swift && ! grep -q 'slot(ofVariantID: id) * 2' Silo/Models/UserAgentPool.swift && ! grep -q '10 + slot(ofVariantID: id)' Silo/Models/UserAgentPool.swift"

# ---- Build #86: a minimized Cellu is frozen and its internet is cut.
check "9bo minimizing a Cellu freezes its pages and blocks its store" \
  "sed -n '/func freeze(_ id: UUID)/,/^    }/p' Silo/Web/BrowserSessions.swift | grep -q 'model.freeze()' && sed -n '/func freeze(_ id: UUID)/,/^    }/p' Silo/Web/BrowserSessions.swift | grep -q 'ProxyConfigurator.block(dataStore)'"
check "9bp opening a Cellu restores its proxy and thaws its pages" \
  "sed -n '/func thaw(_ id: UUID)/,/^    }/p' Silo/Web/BrowserSessions.swift | grep -q 'ProxyConfigurator.apply(store?.proxy(for: model.silo)' && sed -n '/func thaw(_ id: UUID)/,/^    }/p' Silo/Web/BrowserSessions.swift | grep -q 'model.thaw()'"
check "9bq freeze suspends media, stops loading and leaves the window" \
  "sed -n '/func freeze()/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'webView.stopLoading()' && sed -n '/func freeze()/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'setAllMediaPlaybackSuspended(true' && sed -n '/func finishFreeze()/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'removeFromSuperview()' && grep -q 'inactiveSchedulingPolicy = .suspend' Silo/Web/BrowserModel.swift"
check "9br the dead proxy goes nowhere and never fails over" \
  "grep -q '127.0.0.1' Silo/Web/ProxyConfigurator.swift && grep -q 'allowFailover = false' Silo/Web/ProxyConfigurator.swift && grep -q 'static func block(_ store: WKWebsiteDataStore)' Silo/Web/ProxyConfigurator.swift"
check "9bs BrowserScreen freezes on minimize and background and thaws on open" \
  "grep -q 'store.sessions.freeze(silo.id)' Silo/Views/BrowserScreen.swift && grep -q 'store.sessions.thaw(silo.id)' Silo/Views/BrowserScreen.swift && grep -q 'phase == .background' Silo/Views/BrowserScreen.swift && grep -q 'phase == .active' Silo/Views/BrowserScreen.swift"

# ---- Build #89: a retired variant, and its canvas and audio, is never used again.
check "9by no variant the check record holds or the shelf wears is ever handed out" \
  "sed -n '/private func claimVariant(forAgent index: Int)/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'VisitorLedger.holds(variantID: id, excluding: nil)' && sed -n '/private func claimVariant(forAgent index: Int)/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'silos.contains(where: {' && sed -n '/private func claimVariant(forAgent index: Int)/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'usedVariantIDs.insert(id).inserted'"
check "9bz every Cellu's variant is marked used and an old seed slot that is not free is replaced" \
  "sed -n '/private func seedVariantsForExistingSilos/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'usedVariantIDs.insert(silos\\[index\\].variantID).inserted' && sed -n '/private func seedVariantsForExistingSilos/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'if !identityIsFree(silos\\[index\\])'"
check "9c0 a kept, synced or link book never keeps a worn or retired slot" \
  "sed -n '/func add(_ silo: Silo)/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'let worn = silos.contains' && sed -n '/func add(_ silo: Silo)/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'VisitorLedger.holds(variantID: id, excluding: silo.id)' && sed -n '/func book(for url: URL)/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'assignVariant(to: &draft)'"
check "9c1 an edited Cellu replaces a variant another Cellu wears or the record retired" \
  "sed -n '/func update(_ silo: Silo)/,/^    }/p' Silo/Store/SiloStore.swift | grep -q '!identityIsFree(silo) {' && sed -n '/func update(_ silo: Silo)/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'assignVariant(to: &silo)'"

# ---- Build #98: the Cellu button on the Notes screen is an invisible clear overlay that still works.
check "9c2 the Cellu button on the Notes screen is an invisible overlay that still opens the shelf" \
  "sed -n '/overlay(alignment: .topLeading)/,/accessibilityLabel(\"Cellu\")/p' Silo/Views/NotesView.swift | grep -q 'section = .books' && sed -n '/overlay(alignment: .topLeading)/,/accessibilityLabel(\"Cellu\")/p' Silo/Views/NotesView.swift | grep -q 'Color.clear' && sed -n '/overlay(alignment: .topLeading)/,/accessibilityLabel(\"Cellu\")/p' Silo/Views/NotesView.swift | grep -q '.contentShape(Rectangle())' && sed -n '/overlay(alignment: .topLeading)/,/accessibilityLabel(\"Cellu\")/p' Silo/Views/NotesView.swift | grep -q '.buttonStyle(.plain)' && ! grep -qE '^[[:space:]]*\.opacity\(0\)' Silo/Views/NotesView.swift && ! grep -q 'ToolbarItem(placement: .cancellationAction)' Silo/Views/NotesView.swift"

# ---- Build #111: a minimized Cellu still closes what it has open, and a lost page comes back.
check "9e0 a minimized Cellu closes its open connections and loads a lost page again" \
  "grep -q 'static func quietScript' Silo/Web/Fingerprint.swift && grep -q 'Fingerprint.quietFreezeCall(for: silo)' Silo/Web/BrowserModel.swift && sed -n '/func freeze()/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'evaluateJavaScript(Fingerprint.quietFreezeCall' && sed -n '/func finishFreeze()/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'webView.removeFromSuperview()' && sed -n '/func thaw()/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'if lost ||' && sed -n '/func webViewWebContentProcessDidTerminate/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'lostWhileFrozen = true' && grep -q 'workerParts.append(quietScript(for: silo))' Silo/Web/Fingerprint.swift && grep -q 'root.WebSocket' Silo/Web/Fingerprint.swift && grep -q 'root.EventSource' Silo/Web/Fingerprint.swift && grep -q 'quietFetch' Silo/Web/Fingerprint.swift && grep -q 'quietSend' Silo/Web/Fingerprint.swift"

# ---- Build #112: browser checks are not tripped by Cellu itself.
check "9e1 the quiet hook has the shape of a native function and masks every wrapper" \
  "grep -q 'var shape = function (body)' Silo/Web/Fingerprint.swift && grep -q 'var maskConstructor = function' Silo/Web/Fingerprint.swift && grep -q 'writable: false, enumerable: false, configurable: false' Silo/Web/Fingerprint.swift && sed -n '/private static func quietTemplate/,/^    }/p' Silo/Web/Fingerprint.swift | grep -q 'quietSend = mask' && grep -q 'value: proto' Silo/Web/Fingerprint.swift"
check "9e2 check vendor domains are never blocked by the bundled list" \
  "grep -q 'static let checkVendorDomains' Silo/Web/RuleBuilder.swift && grep -q 'static func isCheckVendor' Silo/Web/RuleBuilder.swift && sed -n '/private static func loadEasyList/,/^    }/p' Silo/Web/RuleBuilder.swift | grep -q 'if isCheckVendor' && grep -q '\"datadome.co\"' Silo/Web/RuleBuilder.swift && grep -q '\"hcaptcha.com\"' Silo/Web/RuleBuilder.swift && grep -q '\"perimeterx.net\"' Silo/Web/RuleBuilder.swift && grep -q 'trackerDomains where !isCheckVendor' Silo/Web/RuleBuilder.swift"
check "9e3 a late, in-place or embedded check is seen and a late pass is reported" \
  "grep -q 'private var titleObservation' Silo/Web/BrowserModel.swift && grep -q 'private func titleChanged' Silo/Web/BrowserModel.swift && grep -q 'didSameDocumentNavigation' Silo/Web/BrowserModel.swift && sed -n '/private func beginChallengeWatch/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'self.challengeVerdict = .failed' && sed -n '/private func beginChallengeWatch/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'The verdict says slow, not final' && ! sed -n '/private func beginChallengeWatch/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'self.challengeWasSeen = false' && sed -n '/private func compileRules/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'generation == self.rulesGeneration else { return }' && sed -n '/private func install/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'guard let self, generation == self.rulesGeneration else { return }'"

# ---- Build #91: a minimized Cellu is completely dead, sockets included.
# ---- Build #110: closing and opening a Cellu does not refresh its page.
check "9d9 a minimized Cellu keeps its page and reopening it does not reload it" \
  "sed -n '/func freeze()/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'frozenURL = webView.url' && ! sed -n '/func freeze()/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'about:blank' && sed -n '/func thaw()/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'shown == \"about:blank\"' && grep -q 'func isShowing' Silo/Web/BrowserModel.swift && sed -n '/func open(_ input: String)/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'if isShowing(input) { return }' && grep -q 'webView.removeFromSuperview()' Silo/Web/BrowserModel.swift && grep -q 'ProxyConfigurator.block(dataStore)' Silo/Web/BrowserSessions.swift"
check "9c4 a frozen Cellu whose process dies is not reloaded" \
  "sed -n '/func webViewWebContentProcessDidTerminate/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'lostWhileFrozen = true' && sed -n '/func webViewWebContentProcessDidTerminate/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'return'"

# ---- Build #92: the fingerprint agrees with the real phone and with itself.
check "9c5 hiding the app bridge removes the whole webkit object" \
  "sed -n '/static func bridge()/,/^    }/p' Silo/Web/Surface.swift | grep -q 'delete window.webkit;' && ! sed -n '/static func bridge()/,/^    }/p' Silo/Web/Surface.swift | grep -q \"value: {}\""
check "9c6 media queries the phone's owner set are left to the engine" \
  "! grep -q \"'(prefers-reduced-motion: reduce)'\" Silo/Web/Surface.swift && ! grep -q \"'(prefers-contrast: more)'\" Silo/Web/Surface.swift && ! grep -q \"'(inverted-colors: inverted)'\" Silo/Web/Surface.swift && ! grep -q \"'(forced-colors: active)'\" Silo/Web/Surface.swift && ! grep -q \"'(prefers-reduced-transparency: reduce)'\" Silo/Web/Surface.swift"
check "9c7 the GPU patch keeps the engine's own answer" \
  "sed -n '/private static func gpuPatch/,/^    }/p' Silo/Web/Fingerprint.swift | grep -q 'keep(getParameter.call(this, parameter)' && sed -n '/private static func gpuPatch/,/^    }/p' Silo/Web/Fingerprint.swift | grep -q 'native !== \"WebKit WebGL\"'"
check "9c8 the audio gain is realistic and the self-test mirrors it" \
  "sed -n '/private static func audioGain/,/^    }/p' Silo/Models/UserAgentPool.swift | grep -qF -- '-100_000 + (id * 9_301) % 200_003' && grep -qF 'const gainOf = (id) => -100_000 + ((id * 9_301) % 200_003)' Tools/audio.test.mjs"

# ---- Build #93: a proxy shared by two Cellus is warned about, and so is a shared exit.
check "9c9 SiloStore names the Cellus that share a proxy" \
  "sed -n '/func proxySharers(of proxyID: UUID/,/^    }/p' Silo/Store/SiloStore.swift | grep -q '\$0.proxyIDs.contains(proxyID)' && sed -n '/func sharedProxyWarnings(for silo: Silo)/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'Two Cellus on one proxy' && sed -n '/func sharedActiveProxyWarning(for silo: Silo)/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'guard let id = silo.activeProxyID'"
check "9ca the Proxies screen and the editor show the shared-proxy warning" \
  "grep -q 'store.sharedProxyWarnings(for: silo)' Silo/Views/SiloProxiesView.swift && grep -q 'store.sharedProxyWarnings(for: silo)' Silo/Views/SiloEditorView.swift && grep -q 'Shared proxy' Silo/Views/SiloProxiesView.swift"
check "9cb SelfCheck warns about a shared proxy, a shared IP and a shared ASN" \
  "grep -q 'store.sharedActiveProxyWarning(for: silo)' Silo/Views/SelfCheckView.swift && grep -q 'Shared exit:' Silo/Views/SelfCheckView.swift && grep -q 'Shared network:' Silo/Views/SelfCheckView.swift && grep -q 'network.shared' Silo/Views/SelfCheckView.swift"
check "9cc the shelf check names a Cellu whose proxy is shared" \
  "grep -q 'store.sharedProxyWarnings(for: silo)' Silo/Views/ShelfCheckView.swift && grep -q 'sharedProxyLine(for: row.id)' Silo/Views/ShelfCheckView.swift"

# ---- Build #94: ad blocking stays on when a click leads to another page.
check "9cd swapping the presentation no longer drops the rule lists" \
  "! sed -n '/private func present(_ next: Presentation)/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'removeAllContentRuleLists' && ! sed -n '/private func presentationFits/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'compileRules'"
check "9ce a passed or failed check turns blocking back on" \
  "grep -q 'private func resumeBlocking' Silo/Web/BrowserModel.swift && sed -n '/private func resolveChallengeIfCleared/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'resumeBlocking()'"
check "9cf a clicked link resumes blocking before the new page loads" \
  "sed -n '/decidePolicyFor navigationAction: WKNavigationAction/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'if blockingPaused, !silo.compatibilityMode' && sed -n '/decidePolicyFor navigationAction: WKNavigationAction/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'self?.webView.load(navigationAction.request)'"
check "9cg the page after a check loads with the ad lists again" \
  "sed -n '/decidePolicyFor navigationResponse/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'response.statusCode < 400' && sed -n '/decidePolicyFor navigationResponse/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'compileRules(blocking: true)'"
check "9ch rule lists are swapped in one step after every list compiles" \
  "sed -n '/private func install(_ sets/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'group.notify(queue: .main)' && sed -n '/private func install(_ sets/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'removeAllContentRuleLists()' && sed -n '/private func install(_ sets/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'for list in lists { controller.add(list) }'"

# ---- Build #95: the exit region is searched once and never while a Cellu is on screen.
check "9ci no automatic exit search runs while a Cellu is on screen" \
  "grep -q 'if !force, !required {' Silo/Store/SiloStore.swift && grep -q 'guard !isInsideCellu, !directExitSearched else {' Silo/Store/SiloStore.swift && grep -q 'func enterCellu()' Silo/Store/SiloStore.swift && grep -q 'store.enterCellu()' Silo/Views/BrowserScreen.swift && grep -q 'store.leaveCellu()' Silo/Views/BrowserScreen.swift"
check "9cj opening a Cellu does not ask for the exit region" \
  "! sed -n '/onAppear {/,/restore()/p' Silo/Views/BrowserScreen.swift | grep -q 'detectDirectRegion' && ! sed -n '/private func open(_ tab/,/^    }/p' Silo/Views/BrowserScreen.swift | grep -q 'detectRegion'"
check "9ck a direct exit search is made once in a launch" \
  "grep -q 'private var directExitSearched = false' Silo/Store/SiloStore.swift && grep -q 'if !force, !required { directExitSearched = true }' Silo/Store/SiloStore.swift && grep -q '!directExitSearched' Silo/Store/SiloStore.swift"
check "9cl a changed direct exit waits until the Cellu closes" \
  "grep -q 'private func recordDirectRegion' Silo/Store/SiloStore.swift && grep -q 'pendingDirectRegion' Silo/Store/SiloStore.swift && grep -q 'func leaveCellu()' Silo/Store/SiloStore.swift && sed -n '/func leaveCellu/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'applyDirectRegion'"
check "9cm a waiting page can still ask once for its exit" \
  "grep -q 'func detectDirectRegion(force: Bool = false, required: Bool = false,' Silo/Store/SiloStore.swift && grep -q 'store.detectDirectRegion(force: force, required: true)' Silo/Views/BrowserScreen.swift && ! sed -n '/private func open(_ tab/,/^    }/p' Silo/Views/BrowserScreen.swift | grep -q 'detectDirectRegion'"

# ---- Build #99: the whole variant batch is replaced with a new one.
check "9cn every variant detail comes from the new batch" \
  "sed -n '/func canvasSeed/,/^    }/p' Silo/Models/UserAgentPool.swift | grep -qF '2_000 + id' && grep -qF '400 + (id * 457) % 1201' Silo/Models/UserAgentPool.swift && grep -qF '1 + (id * 23) % 3' Silo/Models/UserAgentPool.swift && grep -qF '(id * 37) % 3' Silo/Models/UserAgentPool.swift && grep -qF '5_000 + (id * 13_007) % 39_019' Silo/Models/UserAgentPool.swift && grep -qF -- '-100_000 + (id * 9_301) % 200_003' Silo/Models/UserAgentPool.swift && grep -qF '5 + (id * 9) % 89' Silo/Models/UserAgentPool.swift && grep -qF '11 + (id * 13) % 37' Silo/Models/UserAgentPool.swift && grep -qF '(id * 18_913) % 4_000_000' Silo/Models/UserAgentPool.swift && grep -qF -- '-200000 + (id * 405) % 400001' Silo/Models/UserAgentPool.swift && grep -q 'textShiftBillionths' Silo/Web/Fingerprint.swift"
check "9co no value of the old batch is left in the pool" \
  "! grep -qF '40 + (id * 53) % 56' Silo/Models/UserAgentPool.swift && ! grep -qF '6 + (id * 17) % 19' Silo/Models/UserAgentPool.swift && ! grep -qF '(id * 29) % 6' Silo/Models/UserAgentPool.swift && ! grep -qF '4 + (id * 7) % 40' Silo/Models/UserAgentPool.swift && ! grep -q -- '-100 + (id % 201)' Silo/Models/UserAgentPool.swift && ! grep -qF '4 + (id * 7) % 39' Silo/Models/UserAgentPool.swift && ! grep -qF '10 + (id * 11) % 20' Silo/Models/UserAgentPool.swift && ! grep -qF '1_000 + id' Silo/Models/UserAgentPool.swift && ! grep -qF '14_287' Silo/Models/UserAgentPool.swift && ! grep -qF '42 + (id * 47) % 54' Silo/Models/UserAgentPool.swift && ! grep -qF '7 + (id * 23) % 18' Silo/Models/UserAgentPool.swift && ! grep -qF '(id * 37) % 7' Silo/Models/UserAgentPool.swift && ! grep -qF 'delta + tint' Silo/Web/Fingerprint.swift"
check "9cp the canvas and audio self-tests mirror the new batch" \
  "grep -qF 'const seedOf = (id) => 2_000 + id' Tools/canvas.test.mjs && grep -qF 'const densityOf = (id) => 400 + (id * 457) % 1201' Tools/canvas.test.mjs && grep -qF 'const stepOf = (id) => 1 + (id * 23) % 3' Tools/canvas.test.mjs && grep -qF 'const tintOf = (id) => (id * 37) % 3' Tools/canvas.test.mjs && grep -qF 'const seedOf = (id) => 4_000_000 + ((id * 18_913) % 4_000_000)' Tools/audio.test.mjs && grep -qF 'const driftOf = (id) => 5_000 + ((id * 13_007) % 39_019)' Tools/audio.test.mjs && grep -qF 'const shiftOf = (id) => -200000 + (id * 405) % 400001' Tools/text.test.mjs && grep -q 'Tools/text.test.mjs' .github/workflows/ios.yml"

# ---- Build #100: text metrics are per unit, and canvas noise is small like a phone's.
check "9cq every page script carries this unit's text patch" \
  "sed -n '/static func textPatch/,/^    }/p' Silo/Web/Fingerprint.swift | grep -q 'TextMetrics' && test \$(grep -c 'textPatch(phone)' Silo/Web/Fingerprint.swift) -ge 3 && sed -n '/static func plainLayers/,/^    }/p' Silo/Web/Fingerprint.swift | grep -q 'textPatch(phone)' && sed -n '/var workerParts/,/let workerScript/p' Silo/Web/Fingerprint.swift | grep -q 'textPatch(phone)'"
check "9cr the canvas channels choose their own move" \
  "grep -q 'green = next() < 0.5' Silo/Web/Fingerprint.swift && grep -q 'blue = next() < 0.5' Silo/Web/Fingerprint.swift && ! grep -qF 'delta + tint' Silo/Web/Fingerprint.swift && grep -qF '400 + (id * 457) % 1201' Silo/Models/UserAgentPool.swift && grep -qF '1 + (id * 23) % 3' Silo/Models/UserAgentPool.swift"
check "9cs the text self-test ships and runs in CI" \
  "test -f Tools/text.test.mjs && grep -q 'Tools/text.test.mjs' .github/workflows/ios.yml && grep -qF 'const shiftOf = (id) => -200000 + (id * 405) % 400001' Tools/text.test.mjs && grep -q 'worn.textShiftBillionths == profile.textShiftBillionths' Silo/Store/SiloStore.swift"

# ---- Build #101: the Trustpilot block is its own record, read after Save.
check "9ct the Trustpilot block is a separate record in its own file" \
  "test -f Silo/Models/TrustpilotDetails.swift && test -f Silo/Store/TrustpilotReader.swift && grep -q 'appendingPathComponent(\"trustpilot.json\")' Silo/Store/SiloStore.swift && grep -q 'var trustpilot: \\[String: TrustpilotDetails\\]' Silo/Store/SiloStore.swift && ! grep -q 'trustpilot' Silo/Models/Silo.swift"
check "9cu the read runs after Save in the Cellu details form" \
  "test \$(grep -c 'store.readTrustpilot(for: saved)' Silo/Views/SiloListView.swift) -eq 2 && grep -q 'store.add(saved)' Silo/Views/SiloListView.swift && grep -q 'store.update(saved)' Silo/Views/SiloListView.swift && grep -q 'func readTrustpilot(for silo: Silo)' Silo/Store/SiloStore.swift && grep -q 'guard self.silos.contains(where: { \$0.id == silo.id })' Silo/Store/SiloStore.swift"
check "9cv the read goes from the phone to the public Trustpilot page" \
  "grep -q 'www.trustpilot.com' Silo/Models/TrustpilotDetails.swift && grep -q '/review/' Silo/Models/TrustpilotDetails.swift && grep -q 'URLQueryItem(name: \"languages\", value: \"all\")' Silo/Models/TrustpilotDetails.swift && grep -q 'TrustpilotReader.read(for: silo, proxy: proxy(for: silo))' Silo/Store/SiloStore.swift && grep -q 'fingerprintjs-5.3.0.min' Silo/Store/TrustpilotReader.swift && ! grep -q 'URLSession' Silo/Store/TrustpilotReader.swift"
check "9cw the Trustpilot block keeps only the Trustpilot fingerprint" \
  "grep -q 'var visitorId: String?' Silo/Models/TrustpilotDetails.swift && grep -q 'var confidence: Double?' Silo/Models/TrustpilotDetails.swift && grep -q 'var visitorFound: Bool?' Silo/Models/TrustpilotDetails.swift && grep -q 'var requestId: String?' Silo/Models/TrustpilotDetails.swift && grep -q 'var confidenceRevision: String?' Silo/Models/TrustpilotDetails.swift && grep -q 'var agentVersion: String?' Silo/Models/TrustpilotDetails.swift && grep -q 'var source: String?' Silo/Models/TrustpilotDetails.swift && grep -q 'static func fromTPfp' Silo/Models/TrustpilotDetails.swift && grep -q 'var fingerprint: String' Silo/Models/TrustpilotDetails.swift && ! grep -q 'TrustpilotScore' Silo/Models/TrustpilotDetails.swift && ! grep -q 'TrustpilotProfile' Silo/Models/TrustpilotDetails.swift && ! grep -q 'var score' Silo/Models/TrustpilotDetails.swift && ! grep -q 'var profile' Silo/Models/TrustpilotDetails.swift && ! grep -q 'trustScore' Silo/Models/TrustpilotDetails.swift && ! grep -q 'ratingValue' Silo/Models/TrustpilotDetails.swift && ! grep -q 'var reviews' Silo/Models/TrustpilotDetails.swift && ! grep -q 'rawResponse' Silo/Models/TrustpilotDetails.swift && ! grep -q 'TrustpilotReview' Silo/Models/TrustpilotDetails.swift && ! grep -q 'TrustpilotField' Silo/Models/TrustpilotDetails.swift && ! grep -q 'var sourceURL' Silo/Models/TrustpilotDetails.swift && ! grep -q 'TrustpilotScore' Silo/Views/SiloEditorView.swift && ! grep -q 'TrustpilotProfile' Silo/Views/SiloEditorView.swift && ! grep -q 'TrustpilotRawView' Silo/Views/SiloEditorView.swift"
check "9cx the Trustpilot block shows in its own section of the details form" \
  "grep -q 'trustpilotSection' Silo/Views/SiloEditorView.swift && grep -q 'Text(\"Trustpilot\")' Silo/Views/SiloEditorView.swift && grep -q 'Kept apart from this Cellu' Silo/Views/SiloEditorView.swift && grep -q 'only the Trustpilot fingerprint data is kept' Silo/Views/SiloEditorView.swift && grep -q 'Visitor ID' Silo/Views/SiloEditorView.swift && grep -q 'Read Trustpilot again' Silo/Views/SiloEditorView.swift"
check "9cy the block is written, flushed and dropped with its Cellu" \
  "grep -q 'private func persistTrustpilot' Silo/Store/SiloStore.swift && grep -q 'func flushTrustpilot' Silo/Store/SiloStore.swift && grep -q 'store.flushTrustpilot()' Silo/App/SiloApp.swift && grep -q 'private func dropTrustpilot' Silo/Store/SiloStore.swift && test \$(grep -c 'dropTrustpilot(keeping:' Silo/Store/SiloStore.swift) -ge 5 && grep -q 'func loadTrustpilot' Silo/Store/SiloStore.swift"

# ---- Build #102: the permanent record combines own details and Trustpilot, and no Cellu repeats.
check "9cz the permanent record keeps own details and the Trustpilot block in its own file" \
  "test -f Silo/Models/CelluLedger.swift && grep -q 'cellu-ledger.json' Silo/Models/CelluLedger.swift && grep -q 'var trustpilot: TrustpilotDetails? = nil' Silo/Models/CelluLedger.swift && grep -q 'var variantID: Int' Silo/Models/CelluLedger.swift && grep -q 'var canvasSeed: Int' Silo/Models/CelluLedger.swift && grep -q 'var audioSeed: Int' Silo/Models/CelluLedger.swift && grep -q 'var textShiftBillionths: Int' Silo/Models/CelluLedger.swift && grep -q 'var phone: String' Silo/Models/CelluLedger.swift && grep -q 'var deviceID: String' Silo/Models/CelluLedger.swift && ! grep -q 'trustpilot' Silo/Models/Silo.swift"
check "9d0 the record is written on save and keeps the Trustpilot block" \
  "grep -c 'CelluLedger.record(' Silo/Store/SiloStore.swift | grep -qE '^[4-9]' && grep -q 'CelluLedger.attachTrustpilot(details, to: silo.id)' Silo/Store/SiloStore.swift && grep -q 'func reconcileLedger()' Silo/Store/SiloStore.swift && grep -q 'reconcileLedger()' Silo/Store/SiloStore.swift && sed -n '/static func record(_ silo: Silo)/,/^    }/p' Silo/Models/CelluLedger.swift | grep -q 'row.trustpilot = rows\\[index\\].trustpilot'"
check "9d1 a deleted Cellu keeps its row and its Trustpilot block for good" \
  "grep -q 'static func markRemoved' Silo/Models/CelluLedger.swift && sed -n '/static func markRemoved/,/^    }/p' Silo/Models/CelluLedger.swift | grep -q 'rows\\[index\\].removed = true' && ! sed -n '/static func markRemoved/,/^    }/p' Silo/Models/CelluLedger.swift | grep -q 'trustpilot = nil' && test \$(grep -c 'CelluLedger.markRemoved(' Silo/Store/SiloStore.swift) -ge 4 && grep -q 'CelluLedger.flush()' Silo/Store/SiloStore.swift"
check "9d2 the pickers refuse a detail any row of the record holds" \
  "grep -q 'if CelluLedger.holds(variantID: id, excluding: nil) { continue }' Silo/Store/SiloStore.swift && sed -n '/func identityIsFree/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'CelluLedger.holds' && sed -n '/func identityIsFree/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'CelluLedger.sharedDetails' && grep -q 'shared.append(contentsOf: CelluLedger.sharedDetails(of: silo, phoneIsPossible: freshPhone))' Silo/Store/SiloStore.swift && grep -q 'static func sharedDetails(of silo: Silo, phoneIsPossible: Bool = true)' Silo/Models/CelluLedger.swift"
check "9d3 a new Cellu takes a never-used phone when the pool has one" \
  "grep -q 'let past = CelluLedger.usedPhones(excluding: nil)' Silo/Store/SiloStore.swift && grep -q 'private func freshPhoneExists' Silo/Store/SiloStore.swift && grep -q 'private func rerollIdentity' Silo/Store/SiloStore.swift && grep -q 'CelluLedger.sharesPhone' Silo/Store/SiloStore.swift && grep -q '!past.indices.contains(\$0) && !past.agents.contains(UserAgentPool.agent(at: \$0))' Silo/Store/SiloStore.swift && sed -n '/static func sharedDetails/,/^    }/p' Silo/Models/CelluLedger.swift | grep -q 'if phoneIsPossible'"

# ---- Build #103: the Trustpilot read runs the AWS WAF browser check in a hidden web view.
check "9d4 the Trustpilot read loads the page in a hidden web view and parses what it lands on" \
  "grep -q 'import WebKit' Silo/Store/TrustpilotReader.swift && grep -q 'WKWebsiteDataStore.nonPersistent()' Silo/Store/TrustpilotReader.swift && grep -q 'view.load(request)' Silo/Store/TrustpilotReader.swift && grep -q 'document.documentElement.outerHTML' Silo/Store/TrustpilotReader.swift && grep -q 'Verifying Connection' Silo/Store/TrustpilotReader.swift && grep -q 'decidePolicyFor navigationResponse' Silo/Store/TrustpilotReader.swift && grep -q 'fingerprintjs-5.3.0.min' Silo/Store/TrustpilotReader.swift && grep -q 'TP.fp' Silo/Store/TrustpilotReader.swift && grep -q 'sessionStorage' Silo/Store/TrustpilotReader.swift && grep -q 'fromTPfp' Silo/Store/TrustpilotReader.swift && grep -q 'runAgent' Silo/Store/TrustpilotReader.swift && grep -q 'runJavaScriptTextInputPanelWithPrompt' Silo/Store/TrustpilotReader.swift && grep -q 'window.prompt' Silo/Store/TrustpilotReader.swift && ! grep -q 'WKScriptMessageHandler' Silo/Store/TrustpilotReader.swift && ! grep -q 'messageHandlers' Silo/Store/TrustpilotReader.swift && grep -q 'visitorId' Silo/Store/TrustpilotReader.swift && grep -q 'view.isHidden = true' Silo/Store/TrustpilotReader.swift && grep -q 'private static var running' Silo/Store/TrustpilotReader.swift"
# ---- Build #104: the Trustpilot read wears only the Cellu's own fingerprint.
check "9d5 the Trustpilot read wears the Cellu's own fingerprint and nothing else of it" \
  "grep -q 'static func read(for silo: Silo' Silo/Store/TrustpilotReader.swift && grep -q 'ScriptInstaller.install(on: controller, for: silo, plain: silo.compatibilityMode)' Silo/Store/TrustpilotReader.swift && grep -q 'ScriptInstaller' Silo/Web/ScriptInstaller.swift && grep -q 'view.customUserAgent = agent' Silo/Store/TrustpilotReader.swift && grep -q 'silo.reportsSpoofedUserAgent' Silo/Store/TrustpilotReader.swift && grep -q 'return BrowserModel.deviceAgent' Silo/Store/TrustpilotReader.swift && grep -q 'overrideUserInterfaceStyle' Silo/Store/TrustpilotReader.swift && grep -q 'static var deviceAgent' Silo/Web/BrowserModel.swift && grep -q 'TrustpilotReader.read(for: silo, proxy: proxy(for: silo))' Silo/Store/SiloStore.swift && ! grep -q 'static let userAgent' Silo/Store/TrustpilotReader.swift && grep -q 'WKWebsiteDataStore.nonPersistent()' Silo/Store/TrustpilotReader.swift"
# ---- Build #105: the combined Cellu + Trustpilot fingerprint is kept for good and every variant detail is compared.
check "9d6 the permanent record saves the whole fingerprint and compares every variant detail" \
  "grep -q 'var width: Int? = nil' Silo/Models/CelluLedger.swift && grep -q 'var height: Int? = nil' Silo/Models/CelluLedger.swift && grep -q 'var cores: Int? = nil' Silo/Models/CelluLedger.swift && grep -q 'var gpuRenderer: String? = nil' Silo/Models/CelluLedger.swift && grep -q 'var storageOffsetGB: Int? = nil' Silo/Models/CelluLedger.swift && grep -q 'var storageFillMegabytesPerDay: Int? = nil' Silo/Models/CelluLedger.swift && grep -q 'var trustpilot: TrustpilotDetails? = nil' Silo/Models/CelluLedger.swift && grep -q 'gpuVendor: profile.gpu.vendor' Silo/Models/CelluLedger.swift && grep -q 'storageOffsetGB: profile.storageOffsetGB' Silo/Models/CelluLedger.swift && sed -n '/static func sharedDetails/,/^    }/p' Silo/Models/CelluLedger.swift | grep -q 'row.audioDriftBillionths ?? row.audioDriftMillionths' && sed -n '/static func sharedDetails/,/^    }/p' Silo/Models/CelluLedger.swift | grep -q 'row.storageOffsetGB == profile.storageOffsetGB' && sed -n '/static func sharedDetails/,/^    }/p' Silo/Models/CelluLedger.swift | grep -q 'row.phoneIndex == silo.userAgentIndex' && sed -n '/static func sharedDetails/,/^    }/p' Silo/Models/CelluLedger.swift | grep -q 'row.textShiftBillionths == profile.textShiftBillionths' && sed -n '/func sharedDetails(of silo: Silo)/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'worn.audioDriftBillionths == profile.audioDriftBillionths'"

# ---- Build #108: the Trustpilot read uses the Cellu's proxy and screen, and answers through a prompt.
check "9d7 the Trustpilot read uses the Cellu's proxy and screen and needs no bridge" \
  "grep -q 'static func read(for silo: Silo, proxy: ProxySettings? = nil' Silo/Store/TrustpilotReader.swift && grep -q 'ProxyConfigurator.apply(proxy, to: store)' Silo/Store/TrustpilotReader.swift && grep -q 'let store = WKWebsiteDataStore.nonPersistent()' Silo/Store/TrustpilotReader.swift && grep -q 'UIScreen.main.bounds' Silo/Store/TrustpilotReader.swift && grep -q 'width: screen.width, height: screen.height' Silo/Store/TrustpilotReader.swift && grep -q 'view.uiDelegate = self' Silo/Store/TrustpilotReader.swift && grep -q 'runJavaScriptTextInputPanelWithPrompt prompt: String' Silo/Store/TrustpilotReader.swift && grep -q 'prompt == TrustpilotReader.messageName' Silo/Store/TrustpilotReader.swift && sed -n '/func webView(_ webView: WKWebView,/,/private func handle/p' Silo/Store/TrustpilotReader.swift | grep -q 'completionHandler(nil)' && grep -q 'private func handle(_ body: \[String: Any\])' Silo/Store/TrustpilotReader.swift && grep -q 'TrustpilotReader.read(for: silo, proxy: proxy(for: silo))' Silo/Store/SiloStore.swift && ! grep -q '390' Silo/Store/TrustpilotReader.swift && ! grep -q 'messageHandlers' Silo/Store/TrustpilotReader.swift && ! grep -q 'WKScriptMessageHandler' Silo/Store/TrustpilotReader.swift"

# ---- Build #113: all 988 variants are different, value by value.
check "9e4 every one of the 988 variants is its own, and the self-test runs in CI" \
  "test -f Tools/variants.test.mjs && grep -q 'Tools/variants.test.mjs' .github/workflows/ios.yml && grep -qF '400 + (id * 457) % 1201' Silo/Models/UserAgentPool.swift && grep -qF '5_000 + (id * 13_007) % 39_019' Silo/Models/UserAgentPool.swift && grep -qF -- '-100_000 + (id * 9_301) % 200_003' Silo/Models/UserAgentPool.swift && grep -qF '5_000 + (id * 4_001) % 15_013' Silo/Models/UserAgentPool.swift && grep -qF '5 + (id * 9) % 89' Silo/Models/UserAgentPool.swift && grep -qF '11 + (id * 13) % 37' Silo/Models/UserAgentPool.swift && grep -q 'let canvasDensityHundredths: Int' Silo/Models/UserAgentPool.swift && grep -q 'let audioBaseLatencyMicroseconds: Int' Silo/Models/UserAgentPool.swift"
check "9e5 another Cellu cannot match a past one on any variant detail" \
  "grep -q 'worn.canvasDensityHundredths == profile.canvasDensityHundredths' Silo/Store/SiloStore.swift && grep -q 'worn.audioDriftBillionths == profile.audioDriftBillionths' Silo/Store/SiloStore.swift && grep -q 'worn.audioGainBillionths == profile.audioGainBillionths' Silo/Store/SiloStore.swift && grep -q 'worn.audioBaseLatencyMicroseconds == profile.audioBaseLatencyMicroseconds' Silo/Store/SiloStore.swift && grep -q 'worn.storageOffsetGB == profile.storageOffsetGB' Silo/Store/SiloStore.swift && grep -q 'var canvasDensityHundredths: Int? = nil' Silo/Models/CelluLedger.swift && grep -q 'var audioDriftBillionths: Int? = nil' Silo/Models/CelluLedger.swift && grep -q 'var audioGainBillionths: Int? = nil' Silo/Models/CelluLedger.swift && grep -q 'var audioBaseLatencyMicroseconds: Int? = nil' Silo/Models/CelluLedger.swift && sed -n '/static func sharedDetails/,/^    }/p' Silo/Models/CelluLedger.swift | grep -q 'profile.audioBaseLatencyMicroseconds' && ! grep -q 'canvasDensityPercent\|audioDriftMillionths\|audioGainMillionths' Silo/Web/Fingerprint.swift"

# ---- Build #113: the readings a modern fingerprint agent still takes on Safari are per variant too.
check "9e6 font preferences and audio latency carry this variant's own numbers in every script" \
  "grep -q 'private static func fontPreferencesPatch' Silo/Web/Fingerprint.swift && grep -q 'var width = box.width \* (1 + shift)' Silo/Web/Fingerprint.swift && grep -q 'contentWindow' Silo/Web/Fingerprint.swift && grep -q 'contentDocument' Silo/Web/Fingerprint.swift && grep -q 'private static func audioBaseLatencyPatch' Silo/Web/Fingerprint.swift && grep -q 'phone.audioBaseLatencyMicroseconds) / 1000000' Silo/Web/Fingerprint.swift && test \$(grep -c 'fontPreferencesPatch(phone)' Silo/Web/Fingerprint.swift) -ge 3 && test \$(grep -c 'audioBaseLatencyPatch(phone)' Silo/Web/Fingerprint.swift) -ge 3 && grep -q 'phone.canvasDensityHundredths) / 10000' Silo/Web/Fingerprint.swift && grep -q 'phone.audioDriftBillionths) / 1000000000' Silo/Web/Fingerprint.swift && grep -q 'phone.audioGainBillionths) / 1000000000' Silo/Web/Fingerprint.swift"

# ---- Build #114: independent layers, a seal script, and no fallback to the real phone.
check "9e7 the persona is cut into independent layers and a seal script in every Cellu web view" \
  "test -f Silo/Web/ScriptInstaller.swift && grep -q 'static func scriptLayers(for silo: Silo)' Silo/Web/Fingerprint.swift && grep -q 'static func plainLayers(for silo: Silo)' Silo/Web/Fingerprint.swift && grep -q 'static func sealScript(for silo: Silo' Silo/Web/Fingerprint.swift && grep -q 'static func workerSeal(for silo: Silo)' Silo/Web/Fingerprint.swift && grep -q 'Fingerprint.scriptLayers(for: silo)' Silo/Web/ScriptInstaller.swift && grep -q 'Fingerprint.sealScript(for: silo, plain: plain, watch: true)' Silo/Web/ScriptInstaller.swift && grep -q 'Fingerprint.sealScript(for: silo, plain: plain, watch: false)' Silo/Web/ScriptInstaller.swift && grep -q 'injectionTime: .atDocumentEnd' Silo/Web/ScriptInstaller.swift && grep -q 'ScriptInstaller.install(on: controller, for: silo, plain: presentation == .plain)' Silo/Web/BrowserModel.swift && grep -q 'ScriptInstaller.install(on: controller, for: silo, plain: silo.compatibilityMode)' Silo/Store/CelluSiteStorageRunner.swift && grep -q 'ScriptInstaller.install(on: controller, for: silo, plain: silo.compatibilityMode)' Silo/Store/TrustpilotReader.swift && grep -q 'ScriptInstaller.install(on: controller, for: silo, plain: false)' Silo/Web/SelfCheck.swift"
check "9e8 no failed check or broken script falls back to the real phone" \
  "! grep -q 'return new Native(url, options)' Silo/Web/Fingerprint.swift && grep -q 'Worker is not available.' Silo/Web/Fingerprint.swift && sed -n '/private func stepDown/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'return false' && ! sed -n '/private func stepDown/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'present(' && ! grep -q 'agentHosts\|plainHosts' Silo/Web/BrowserModel.swift && grep -q 'verifyPersonaAfterLoad()' Silo/Web/BrowserModel.swift && grep -q 'failClosedPersona()' Silo/Web/BrowserModel.swift && grep -q 'This page was closed because the Cellu identity did not apply.' Silo/Web/BrowserModel.swift && grep -q 'closePage' Silo/Web/Fingerprint.swift && grep -q 'location.replace(\"about:blank\")' Silo/Web/Fingerprint.swift && grep -q 'Canvas is not available.' Silo/Web/Fingerprint.swift && grep -q 'Audio is not available.' Silo/Web/Fingerprint.swift && grep -q 'WebRTC is not available.' Silo/Web/Fingerprint.swift && grep -q 'window.stop()' Silo/Web/Surface.swift"
check "9e9 the layer and fail-closed self-test ships and runs in CI" \
  "test -f Tools/layers.test.mjs && grep -q 'Tools/layers.test.mjs' .github/workflows/ios.yml"
check "9ea the old combined script builders are gone and the layered scripts are the only source" \
  "! grep -q 'static func script(for' Silo/Web/Fingerprint.swift && ! grep -q 'static func plainScript' Silo/Web/Fingerprint.swift && ! grep -q 'static func agentScript' Silo/Web/Fingerprint.swift && ! grep -q 'private func script(for' Silo/Web/BrowserModel.swift && ! grep -q 'Fingerprint.script(for:' Silo/Web/BrowserModel.swift Silo/Store/TrustpilotReader.swift Silo/Store/CelluSiteStorageRunner.swift Silo/Web/SelfCheck.swift && ! grep -q 'Fingerprint.plainScript\|Fingerprint.agentScript' Silo/Web/BrowserModel.swift && sed -n '/static func repairScript/,/^    }/p' Silo/Web/Fingerprint.swift | grep -q 'sealScript(for: silo, plain: silo.compatibilityMode, watch: false)'"
check "9ec a new Cellu starts on the home link saved in Settings Links" \
  "grep -q 'homeURL: store.defaultHomeURL' Silo/Views/SiloListView.swift && grep -q 'var defaultHomeURL: String' Silo/Store/SiloStore.swift && sed -n '/var defaultHomeURL/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'defaultBookTemplate.homeURL' && ! grep -q 'homeURL: \"https://fingerprint.com/\"' Silo/Views/SiloListView.swift"
check "9eb the seal checks and repairs the text, font, GPU and audio-latency layers too" \
  "sed -n '/static func sealScript/,/private static func workerSeal/p' Silo/Web/Fingerprint.swift | grep -q 'repairText()' && sed -n '/static func sealScript/,/private static func workerSeal/p' Silo/Web/Fingerprint.swift | grep -q 'installFont(W)' && sed -n '/static func sealScript/,/private static func workerSeal/p' Silo/Web/Fingerprint.swift | grep -q 'repairGpu()' && sed -n '/static func sealScript/,/private static func workerSeal/p' Silo/Web/Fingerprint.swift | grep -q 'repairLatency()' && sed -n '/static func sealScript/,/private static func workerSeal/p' Silo/Web/Fingerprint.swift | grep -q 'textOK()' && sed -n '/static func sealScript/,/private static func workerSeal/p' Silo/Web/Fingerprint.swift | grep -q 'fontOK()' && sed -n '/static func sealScript/,/private static func workerSeal/p' Silo/Web/Fingerprint.swift | grep -q 'gpuOK()' && sed -n '/static func sealScript/,/private static func workerSeal/p' Silo/Web/Fingerprint.swift | grep -q 'latencyOK()' && ! grep -q '__celluSealLayer\|get\\.__cellu' Silo/Web/Fingerprint.swift && grep -q 'let hasCores = !plain && !silo.compatibilityMode && silo.reportsSpoofedUserAgent && claims' Silo/Web/Fingerprint.swift && grep -q 'if (!fontOK())' Silo/Web/Fingerprint.swift"

# ---- Build #119: a header only starts the check watch; an ordinary page never starts it.
check "9ed a check script or a wall header never marks the check failed before the watch runs out" \
  "! grep -q 'probeForCheck' Silo/Web/BrowserModel.swift && ! grep -q 'checkHints' Silo/Web/BrowserModel.swift && ! grep -q 'private func failChallenge' Silo/Web/BrowserModel.swift && ! grep -q 'wallTitles' Silo/Web/BrowserModel.swift && sed -n '/decidePolicyFor navigationResponse/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'if !challengeWasSeen { beginChallengeWatch(host: host) }' && ! sed -n '/decidePolicyFor navigationResponse/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'failChallenge' && ! sed -n '/decidePolicyFor navigationResponse/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'stepDown' && sed -n '/decidePolicyFor navigationResponse/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'decisionHandler(.allow)' && grep -q 'cf-mitigated' Silo/Web/BrowserModel.swift && sed -n '/private func beginChallengeWatch/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'self.challengeVerdict = .failed'"
check "9ee the persona still keeps its own phone and never steps down to plain for a wall" \
  "! sed -n '/private func updateChallengeState/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'stepDown' && sed -n '/private func stepDown/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'return false' && ! sed -n '/private func stepDown/,/^    }/p' Silo/Web/BrowserModel.swift | grep -q 'present(' && ! grep -q 'agentHosts\|plainHosts' Silo/Web/BrowserModel.swift && grep -q 'The Cellu keeps its full persona' Silo/Web/BrowserModel.swift"
# ---- Build #120: the Surface layer stops giving itself away as edited code.
check "9ef the Surface layer never puts an own toString on a function and masks every getter and method" \
  "! grep -q \"defineProperty(fn, 'toString'\" Silo/Web/Surface.swift && grep -q 'var shape = function (body)' Silo/Web/Surface.swift && grep -q \"get: mask(function () {\" Silo/Web/Surface.swift && grep -q \"'get ' + name\" Silo/Web/Surface.swift && grep -q 'return read();' Silo/Web/Surface.swift && grep -q \"replaceOn(holder(W, 'matchMedia'), 'matchMedia'\" Silo/Web/Surface.swift && grep -q \"'get matches'\" Silo/Web/Surface.swift && grep -q 'function holder(target, name)' Silo/Web/Surface.swift"
check "9eh getters refuse a wrong receiver and no patch shadows the instance" \
  "grep -q 'var brand = function (target, self)' Silo/Web/Fingerprint.swift && grep -q 'if (!brand(target, this)) { throw new TypeError(\"Type error\"); }' Silo/Web/Fingerprint.swift && grep -q \"throw new TypeError('Type error')\" Silo/Web/Surface.swift && ! grep -q 'tool.replace(clipboard, \"read\"' Silo/Web/Fingerprint.swift && grep -q 'permissionsProto' Silo/Web/Fingerprint.swift && ! grep -q 'Object.defineProperty(navigator, \"gpu\"' Silo/Web/Fingerprint.swift"
check "9eg a cross-frame toString call still reads a replacement as native code" \
  "grep -q 'source.indexOf(\"return body.apply(this, arguments)\"' Silo/Web/Fingerprint.swift && grep -q \"source.indexOf('return body.apply(this, arguments)')\" Silo/Web/Surface.swift && grep -q 'hasOwnProperty.call(this, \"prototype\")' Silo/Web/Fingerprint.swift"

echo
if [ "$fail" -eq 0 ]; then echo "ALL CHECKS PASS"; else echo "SOME CHECKS FAILED"; fi
exit "$fail"
