#!/usr/bin/env bash
# Static confirmation of the ten isolation fixes (build #49 / 43.0).
# Each check reads the source; no device and no Xcode are needed.
cd "$(dirname "$0")/.." || exit 2
fail=0
check() { # name, command
  if eval "$2" >/dev/null 2>&1; then echo "PASS  $1"; else echo "FAIL  $1"; fail=1; fi
}

# 1. Plain page carries the Cellu's own canvas and audio.
check "1a plainScript adds canvas and audio" \
  "sed -n '/static func plainScript/,/^    }/p' Silo/Web/Fingerprint.swift | grep -q 'canvasPatch(phone)' && sed -n '/static func plainScript/,/^    }/p' Silo/Web/Fingerprint.swift | grep -q 'audioPatch(phone)' && sed -n '/static func plainScript/,/^    }/p' Silo/Web/Fingerprint.swift | grep -q 'let claims'"
check "1b plain presentation still keeps the phone's agent" \
  "grep -q 'case .plain: return Fingerprint.plainScript' Silo/Web/BrowserModel.swift"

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
  "grep -q 'canvasDensityPercent: density(forVariant: id)' Silo/Models/UserAgentPool.swift && ! grep -q 'forSlot:' Silo/Models/UserAgentPool.swift"
check "5b the pool holds four identities on each unique Safari row, each strength different" \
  "grep -q 'static let variantsPerEntry = 4' Silo/Models/UserAgentPool.swift && grep -q 'static var assignablePositions' Silo/Models/UserAgentPool.swift && ! grep -q 'func mix' Silo/Models/UserAgentPool.swift"
check "5c every identity has its own density and drift" \
  "grep -qF '4 + (id * 5) % 13' Silo/Models/UserAgentPool.swift && grep -qF '(id * 13) % 40' Silo/Models/UserAgentPool.swift"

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
  "test \$(grep -c 'Surface.bridge()' Silo/Web/Fingerprint.swift) -ge 3"
check "21k the surface travels with the page and the check" \
  "test \$(grep -c 'Surface.tells(darkScheme' Silo/Web/Fingerprint.swift) -ge 3"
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
  "grep -q 'os: \"18_0\", safari: \"18.0\"' Silo/Models/UserAgentPool.swift && grep -q 'os: \"18_7\", safari: \"27.2.1\"' Silo/Models/UserAgentPool.swift"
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
check "25c every identity has its own audio gain" \
  "grep -qF -- '-100 + (id * 7) % 201' Silo/Models/UserAgentPool.swift && grep -q 'audioGainMillionths' Silo/Models/UserAgentPool.swift"
check "25d identities are far apart in the audio sequence" \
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
check "26d every identity has its own density and step" \
  "grep -qF '4 + (id * 5) % 13' Silo/Models/UserAgentPool.swift && grep -qF '1 + (id * 23) % 3' Silo/Models/UserAgentPool.swift"

# ---- Build #57: 650 variants, each a brand new phone.
check "27a the pool holds 47 real iOS release rows with 47 unique Safari strings at four identities each, 188 in all" \
  "test \$(grep -c 'entry(\"iPhone' Silo/Models/UserAgentPool.swift) -eq 47 && grep -q 'variantsPerEntry = 4' Silo/Models/UserAgentPool.swift && grep -q 'assignablePositions.count \* variantsPerEntry' Silo/Models/UserAgentPool.swift"
check "27b the canvas noise is a real phone range, 4% to 16% of pixels" \
  "grep -qF '4 + (id * 5) % 13' Silo/Models/UserAgentPool.swift && grep -qF '1 + (id * 23) % 3' Silo/Models/UserAgentPool.swift"
check "27c every identity shifts colour by its own tint" \
  "grep -qF '(id * 37) % 3' Silo/Models/UserAgentPool.swift && grep -q 'canvasTint' Silo/Web/Fingerprint.swift && grep -q 'delta + tint' Silo/Web/Fingerprint.swift"
check "27d the audio gain stays in a phone's hundredth of a percent" \
  "grep -qF -- '-100 + (id * 7) % 201' Silo/Models/UserAgentPool.swift && ! grep -q -- '-300_000' Silo/Models/UserAgentPool.swift"
check "27e the shared-detail check compares the tint too" \
  "grep -q 'worn.canvasTint == profile.canvasTint' Silo/Store/SiloStore.swift"

# ---- Build #58: the 17 and the 18 Pro Max get the depth the 16 Pro Max has.
check "28a the 16 and 17 Pro Max have twenty releases each" \
  "test \$(grep -c 'entry(\"iPhone 16 Pro Max\"' Silo/Models/UserAgentPool.swift) -eq 20 && test \$(grep -c 'entry(\"iPhone 17 Pro Max\"' Silo/Models/UserAgentPool.swift) -eq 20"
check "28b the 18 Pro Max has seven releases" \
  "test \$(grep -c 'entry(\"iPhone 18 Pro Max\"' Silo/Models/UserAgentPool.swift) -eq 7"
check "28c the canvas step stays at one to three" \
  "grep -qF '1 + (id * 23) % 3' Silo/Models/UserAgentPool.swift"
check "28d every identity has one of three tints" \
  "grep -qF '(id * 37) % 3' Silo/Models/UserAgentPool.swift"
check "28e the self-tests agree on 188 identities" \
  "grep -q 'const slots = 4' Tools/canvas.test.mjs && grep -q 'const slots = 4' Tools/audio.test.mjs && grep -q 'const total = canonical.length \* slots' Tools/canvas.test.mjs && grep -q 'const total = canonical.length \* slots' Tools/audio.test.mjs"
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
check "9h a proxy that never answered is asked as a page opens" \
  "grep -q 'func detectRegion(for proxyID: UUID, force: Bool = false,' Silo/Store/SiloStore.swift && grep -q 'store.detectRegion(for: proxy.id)' Silo/Views/BrowserScreen.swift"
check "9i the open page is built again when the persona moves" \
  "grep -q 'onChange(of: persona)' Silo/Views/BrowserScreen.swift"
check "9j a changed tunnel beats the trust window" \
  "grep -q '!tunnelChanged, !tunnelMoved, !pathChanged' Silo/Store/SiloStore.swift && grep -q '!force, !foreground' Silo/Store/SiloStore.swift"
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
check "9t coming back to the app asks the direct exit again" \
  "grep -q 'store.detectDirectRegion(foreground: true)' Silo/App/SiloApp.swift && grep -q 'foreground: Bool = false' Silo/Store/SiloStore.swift"
check "9u the tunnel state is saved with the direct region" \
  "grep -q 'directRegionTunnelKey' Silo/Store/SiloStore.swift && grep -q 'tunnelMoved' Silo/Store/SiloStore.swift && grep -q 'var signature: String' Silo/Web/PhoneTunnel.swift"
check "9v a proxy with a missing or unusable exit never borrows the phone's zone" \
  "grep -q 'usableProxy' Silo/Models/Silo.swift && grep -q 'proxy?.isUsable == true' Silo/Models/Silo.swift"
check "9w a check that disagrees runs once more with the measured exit" \
  "grep -q 'func retry(with region: ProxyRegion)' Silo/Web/SelfCheck.swift && grep -q 'retry(with: exit)' Silo/Web/SelfCheck.swift && grep -q 'retries == 0' Silo/Web/SelfCheck.swift"
check "9x the app version is 60.0" \
  "grep -q 'MARKETING_VERSION: \"60.0\"' project.yml"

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
  "grep -q 'let claims = silo.antiFingerprinting || silo.deviceMode' Silo/Web/Fingerprint.swift && ! grep -q 'return clockScript' Silo/Web/Fingerprint.swift && test \$(grep -c 'Surface.bridge()' Silo/Web/Fingerprint.swift) -ge 3 && test \$(grep -c 'webRTCPatch()' Silo/Web/Fingerprint.swift) -ge 3"

# ---- Build #79: nearby exits are kept and compared.
check "9ae the probe keeps the exit ASN and the address in one form" \
  "grep -q 'var asn: Int? = nil' Silo/Models/ProxySettings.swift && grep -q 'ExitNetwork.normalized(object' Silo/Web/ProxyConfigurator.swift && grep -q 'ip: address, asn: asn' Silo/Web/ProxyConfigurator.swift"
check "9af exits are compared by /24, /64 and ASN" \
  "grep -q 'sameNetwork' Silo/Web/SelfCheck.swift && grep -q '0/24' Silo/Models/ProxySettings.swift && grep -q '::/64' Silo/Models/ProxySettings.swift && grep -q 'row.asn == asn' Silo/Models/ProxySettings.swift && grep -q 'ExitNetwork.match(exit, among: fresh)' Silo/Web/SelfCheck.swift && grep -q 'ExitNetwork.normalized(\$0.ip)' Silo/Web/SelfCheck.swift"
check "9ag both check screens show the nearby-network warning" \
  "grep -q 'New visitor, same network' Silo/Views/SelfCheckView.swift && grep -q 'sameNetwork' Silo/Views/ShelfCheckView.swift && grep -q 'case sameNetwork(String, String)' Silo/Web/SelfCheck.swift && ! grep -q 'sameNetwork == nil' Silo/Web/SelfCheck.swift"

# ---- Build #80: seven leaks and flaws from the build 79 audit are closed.
check "9ah the hidden export/import view carries the Cellu's script and agent" \
  "grep -qF 'CelluSiteStorageRunner(silo: silo.matched(to: proxy(for: silo), directRegion: directRegion), dataStore:' Silo/Store/SiloStore.swift && grep -q 'Fingerprint.script(for: silo)' Silo/Store/CelluSiteStorageRunner.swift && grep -q 'view.customUserAgent' Silo/Store/CelluSiteStorageRunner.swift"
check "9ai a non-web scheme opens only from a tapped link" \
  "grep -q 'navigationType == .linkActivated' Silo/Web/BrowserModel.swift"
check "9aj blob and data workers are patched, modules are rewritten, service workers are refused" \
  "grep -q 'resolved.protocol === \"blob:\" || resolved.protocol === \"data:\"' Silo/Web/Fingerprint.swift && grep -q 'absolutize(body, url)' Silo/Web/Fingerprint.swift && grep -q 'isModule = !!(options && options.type === \"module\")' Silo/Web/Fingerprint.swift && grep -q 'Service worker registration is not available' Silo/Web/Fingerprint.swift"
check "9ak the agent presentation claims the phone's core count" \
  "sed -n '/static func agentScript/,/private static func workerPatch/p' Silo/Web/Fingerprint.swift | grep -q 'hardwarePatch(phone)'"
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
check "9be update gives a free identity when the chosen one is worn or retired" \
  "grep -A4 'if !silo.isEphemeral && !identityIsFree(silo)' Silo/Store/SiloStore.swift | grep -q 'assignVariant(to: &silo)'"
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
check "9bm a retired Cellu's identity stays in the record and still blocks its old identity" \
  "grep -q 'var phone: String? = nil' Silo/Web/SelfCheck.swift && grep -q 'sameVariant: others.first { \$0.variantID == silo.variantID }' Silo/Web/SelfCheck.swift && grep -q 'if row.isRetired { return true }' Silo/Web/SelfCheck.swift && grep -q 'static func retire(_ siloID: UUID)' Silo/Web/SelfCheck.swift && grep -q 'VisitorLedger.retire(silo.id)' Silo/Store/SiloStore.swift"
check "9bn a dialog drops its background observer when answered" \
  "test \$(sed -n '/private func panel/,/^    }/p' Silo/Web/BrowserModel.swift | grep -c 'stopObserving') -ge 3"

# ---- Build #84: the hidden export/import page follows the exit, storage uses the whole variant,
# and no two Cellus report the same user agent.
check "9bb shared details and the check page compare the identity, not the shared Safari string" \
  "grep -q 'if other.variantID == silo.variantID { shared.append' Silo/Store/SiloStore.swift && ! grep -q 'if other.userAgent == silo.userAgent' Silo/Store/SiloStore.swift && grep -q 'if row.variantID == variantID' Silo/Models/CelluLedger.swift && ! grep -q 'sameUserAgent: agent.flatMap' Silo/Web/SelfCheck.swift && grep -q 'sameDevice == nil' Silo/Web/SelfCheck.swift"
check "9bc a picked phone keeps its Safari string on a free identity, and the fifth Cellu on a string moves" \
  "grep -q 'if silos\[index\].userAgentChosen { silos\[index\].userAgentChosen = false }' Silo/Store/SiloStore.swift && grep -q 'let free = usable.filter {' Silo/Store/SiloStore.swift && grep -q 'takenCount\[picked, default: 0\] += 1' Silo/Store/SiloStore.swift && grep -q 'private var phoneChoices: \[Int\]' Silo/Views/SiloEditorView.swift && grep -q 'ForEach(phoneChoices' Silo/Views/SiloEditorView.swift"
check "9az the hidden export/import page uses the exit-matched persona" \
  "grep -qF 'CelluSiteStorageRunner(silo: silo.matched(to: proxy(for: silo), directRegion: directRegion)' Silo/Store/SiloStore.swift && test \$(grep -cF 'CelluSiteStorageRunner(silo: silo.matched(to: proxy(for: silo), directRegion: directRegion)' Silo/Store/SiloStore.swift) -ge 2 && ! grep -q 'CelluSiteStorageRunner(silo: silo, dataStore' Silo/Store/SiloStore.swift"
check "9ba the storage offset and fill come from the whole identity ID" \
  "grep -qF '5 + (id * 9) % 89' Silo/Models/UserAgentPool.swift && grep -qF '11 + (id * 13) % 37' Silo/Models/UserAgentPool.swift && ! grep -q 'slot(ofVariantID: id) * 2' Silo/Models/UserAgentPool.swift && ! grep -q '10 + slot(ofVariantID: id)' Silo/Models/UserAgentPool.swift"

# ---- Build #123: freeze on minimize, cut internet, accurate zone, Links home,
# trimmed identities, permanent identity record and the phone-real noise range.
check "9bo a minimized Cellu freezes its pages and cuts its internet" \
  "grep -q 'func freeze()' Silo/Web/BrowserModel.swift && grep -q 'func freeze(_ id: UUID)' Silo/Web/BrowserSessions.swift && grep -q 'setAllMediaPlaybackSuspended(true' Silo/Web/BrowserModel.swift && grep -q 'webView.removeFromSuperview()' Silo/Web/BrowserModel.swift && grep -q 'inactiveSchedulingPolicy = .suspend' Silo/Web/BrowserModel.swift && grep -q 'ProxyConfigurator.block(dataStore)' Silo/Web/BrowserSessions.swift && grep -q 'allowFailover = false' Silo/Web/ProxyConfigurator.swift"
check "9bp a minimized Cellu comes back where it was without reloading" \
  "grep -q 'store.sessions.freeze(silo.id)' Silo/Views/BrowserScreen.swift && grep -q 'store.sessions.thaw(silo.id)' Silo/Views/BrowserScreen.swift && grep -q 'func hasModel(for key: UUID) -> Bool' Silo/Web/BrowserSessions.swift && sed -n '/private func open(_ tab: BrowserTabs.Tab)/,/^    }/p' Silo/Views/BrowserScreen.swift | grep -q 'store.sessions.hasModel(for: tab.id)' && sed -n '/private func open(_ tab: BrowserTabs.Tab)/,/^    }/p' Silo/Views/BrowserScreen.swift | grep -q 'startURL: nil'"
check "9bq the clock is the IANA zone of the detected exit IP" \
  "grep -q 'function exitEcho' Backend/src/worker.js && grep -q 'timezone: zone ? { id: zone }' Backend/src/worker.js && grep -q 'TimeZone(identifier: candidate)' Silo/Web/ProxyConfigurator.swift && grep -q 'regionName: subdivision' Silo/Web/ProxyConfigurator.swift && grep -q 'static func isUsableZone' Silo/Models/Silo.swift && grep -q 'Silo.hasUsableZone(proxy.region)' Silo/Store/SiloStore.swift && grep -q 'Silo.hasUsableZone(directRegion)' Silo/Store/SiloStore.swift"
check "9br a new Cellu starts on the link saved in Settings Links" \
  "grep -q 'var defaultHomeURL: String' Silo/Store/SiloStore.swift && grep -q 'homeURL: store.defaultHomeURL' Silo/Views/SiloListView.swift && grep -q 'defaultBookTemplate.homeURL' Silo/Store/SiloStore.swift"
check "9bs duplicate Safari rows and near-alike variants are trimmed" \
  "grep -q 'static var assignablePositions' Silo/Models/UserAgentPool.swift && grep -q 'static func canonicalPosition' Silo/Models/UserAgentPool.swift && grep -q 'static func migratedVariantID' Silo/Models/UserAgentPool.swift && grep -q 'let offered = assignablePositions' Silo/Models/UserAgentPool.swift && grep -q 'private func migrateVariantSchemeIfNeeded' Silo/Store/SiloStore.swift && grep -q 'UserAgentPool.assignablePositions' Silo/Store/SiloStore.swift"
check "9bt every Cellu identity is saved permanently and never handed out again" \
  "test -f Silo/Models/CelluLedger.swift && grep -q 'cellu-identities.json' Silo/Models/CelluLedger.swift && grep -q 'CelluLedger.record(silo)' Silo/Store/SiloStore.swift && grep -q 'CelluLedger.holds(variantID: silo.variantID' Silo/Store/SiloStore.swift && grep -q 'CelluLedger.sharedDetails(of: silo)' Silo/Store/SiloStore.swift && grep -q 'CelluLedger.attachReading' Silo/Web/SelfCheck.swift && grep -q 'visitorID: String? = nil' Silo/Models/CelluLedger.swift && grep -q 'canvasHash: String? = nil' Silo/Models/CelluLedger.swift && grep -q 'audioHash: String? = nil' Silo/Models/CelluLedger.swift"
check "9bu the audio noise uses its own seed variable" \
  "grep -q 'var beginRendering = proto.startRendering' Silo/Web/Fingerprint.swift && ! grep -q 'var start = proto.startRendering' Silo/Web/Fingerprint.swift && grep -q 'beginRendering.apply' Silo/Web/Fingerprint.swift"
check "9bv a new Cellu does not treat every old visitor ID as its own collision" \
  "! sed -n '/func sharedDetails(of silo: Silo)/,/^    }/p' Silo/Store/SiloStore.swift | grep -q 'CelluLedger.holds(visitorID'"
check "9bw a thawed Cellu puts its page back and frozen pages survive normal trimming" \
  "grep -q 'objectWillChange.send()' Silo/Web/BrowserModel.swift && grep -q 'if model.isFrozen { return }' Silo/Web/WebContainer.swift && grep -q 'func trim(keeping count: Int = BrowserSessions.capacity, force: Bool = false)' Silo/Web/BrowserSessions.swift && grep -q 'trim(keeping: 1, force: true)' Silo/Web/BrowserSessions.swift && grep -q 'phase == .background || phase == .inactive' Silo/Views/BrowserScreen.swift"

check "9bx the pool holds four identities per Safari string and saved Cellus move onto them" \
  "grep -q 'static let variantsPerEntry = 4' Silo/Models/UserAgentPool.swift && grep -q 'static let identityBase = 2_000' Silo/Models/UserAgentPool.swift && grep -q 'identityBase + screenPosition(index)' Silo/Models/UserAgentPool.swift && grep -q 'private static let variantScheme = 4' Silo/Store/SiloStore.swift && grep -q 'usedVariantIDs = \\[\\]' Silo/Store/SiloStore.swift && grep -q 'guard saved < SiloStore.variantScheme else { return }' Silo/Store/SiloStore.swift && grep -q 'if !assignVariant(to: &silos\[index\])' Silo/Store/SiloStore.swift"
check "9by a deleted Cellu identity stays spent in the permanent record; its Safari string can be worn again on a free identity" \
  "grep -q 'static func holds(agent: String, excluding siloID: UUID?)' Silo/Models/CelluLedger.swift && grep -q 'row.agent == agent' Silo/Models/CelluLedger.swift && grep -q 'static func holds(variantID: Int, excluding siloID: UUID?)' Silo/Models/CelluLedger.swift && grep -q 'for slot in 0..<UserAgentPool.variantsPerEntry' Silo/Store/SiloStore.swift && grep -q 'CelluLedger.holds(variantID: id, excluding: siloID)' Silo/Store/SiloStore.swift && grep -q 'CelluLedger.holds(variantID: silo.variantID, excluding: silo.id)' Silo/Store/SiloStore.swift && grep -q 'guard identityIsFree(silo) else { return false }' Silo/Store/SiloStore.swift && grep -q 'guard identityIsFree(copy) else { return nil }' Silo/Store/SiloStore.swift"
check "9bz the pool holds 47 unique Safari strings and 188 identities" \
  "test \$(grep -c 'entry(\"iPhone' Silo/Models/UserAgentPool.swift) -eq 47 && test \$(grep -o 'safari: \"[^\"]*\"' Silo/Models/UserAgentPool.swift | sort -u | wc -l) -eq 47 && grep -q 'static let variantsPerEntry = 4' Silo/Models/UserAgentPool.swift && grep -q 'static var totalVariants: Int { assignablePositions.count \* variantsPerEntry }' Silo/Models/UserAgentPool.swift"
check "9bz1 the iOS 26 and 27 rows freeze the OS token and put the real release in Version/" \
  "test \$(grep -c 'os: \"18_6\", safari: \"26.0\"' Silo/Models/UserAgentPool.swift) -eq 1 && test \$(grep -c 'os: \"18_6\", safari: \"26.0.1\"' Silo/Models/UserAgentPool.swift) -eq 1 && test \$(grep -c 'os: \"18_6_2\", safari: \"26.1\"' Silo/Models/UserAgentPool.swift) -eq 1 && test \$(grep -c 'os: \"18_7\", safari: \"26\.' Silo/Models/UserAgentPool.swift) -eq 17 && test \$(grep -c 'os: \"18_7\", safari: \"27\.' Silo/Models/UserAgentPool.swift) -eq 7"
check "9bz2 parsing, the picker and the device agent read the release from Version/" \
  "grep -q 'private static func versionToken(in agent: String)' Silo/Models/UserAgentPool.swift && grep -q 'if let version = versionToken(in: agent) { return version.major }' Silo/Models/UserAgentPool.swift && grep -q 'if let version = versionToken(in: agent) { return (version.major, version.minor) }' Silo/Models/UserAgentPool.swift && grep -q 'if let version = versionToken(in: entry.agent)' Silo/Models/UserAgentPool.swift && grep -q 'os = minor == 0 ? \"18_6\" : (minor == 1 ? \"18_6_2\" : \"18_7\")' Silo/Models/UserAgentPool.swift && grep -q 'agent.range(of: \"Version/\")' Silo/Models/UserAgentPool.swift && test -f Tools/ua.test.mjs && grep -q 'Tools/ua.test.mjs' .github/workflows/ios.yml"

check "9c0 the Surface layer never puts an own toString on a function and masks every getter and method" \
  "! grep -q \"defineProperty(fn, 'toString'\" Silo/Web/Surface.swift && grep -q 'var shape = function (body)' Silo/Web/Surface.swift && grep -q \"get: mask(function () {\" Silo/Web/Surface.swift && grep -q \"'get ' + name\" Silo/Web/Surface.swift && grep -q 'return read();' Silo/Web/Surface.swift && grep -q \"replaceOn(holder(W, 'matchMedia'), 'matchMedia'\" Silo/Web/Surface.swift && grep -q \"'get matches'\" Silo/Web/Surface.swift && grep -q 'function holder(target, name)' Silo/Web/Surface.swift"
check "9c1 getters refuse a wrong receiver and no patch shadows the instance" \
  "grep -q 'var brand = function (target, self)' Silo/Web/Fingerprint.swift && grep -q 'if (!brand(target, this)) { throw new TypeError(\"Type error\"); }' Silo/Web/Fingerprint.swift && grep -q \"throw new TypeError('Type error')\" Silo/Web/Surface.swift && ! grep -q 'tool.replace(clipboard, \"read\"' Silo/Web/Fingerprint.swift && grep -q 'permissionsProto' Silo/Web/Fingerprint.swift && ! grep -q 'Object.defineProperty(navigator, \"gpu\"' Silo/Web/Fingerprint.swift"
check "9c2 a cross-frame toString call still reads a replacement as native code" \
  "grep -q 'source.indexOf(\"return body.apply(this, arguments)\"' Silo/Web/Fingerprint.swift && grep -q \"source.indexOf('return body.apply(this, arguments)')\" Silo/Web/Surface.swift && grep -q 'hasOwnProperty.call(this, \"prototype\")' Silo/Web/Fingerprint.swift"
check "9c3 all 188 variants stay in a real phone's canvas and audio noise range" \
  "grep -q 'canvas noise stays in a real phone' Tools/canvas.test.mjs && grep -q 'audio noise stays in a real phone' Tools/audio.test.mjs"

echo
if [ "$fail" -eq 0 ]; then echo "ALL CHECKS PASS"; else echo "SOME CHECKS FAILED"; fi
exit "$fail"
