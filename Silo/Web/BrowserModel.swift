import Foundation
import WebKit

/// Owns the WKWebView for one silo and publishes its state to SwiftUI.
final class BrowserModel: NSObject, ObservableObject {
    @Published var addressText: String = ""
    @Published var pageTitle: String = ""
    @Published var isLoading: Bool = false
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var errorMessage: String?
    @Published var challengeSuspected = false

    /// How a site's browser check ended. A check that lets the browser through
    /// has to say so: the warning used to vanish the moment the real page
    /// arrived, which is indistinguishable from the warning never appearing.
    enum ChallengeVerdict: Equatable { case passed, failed }
    @Published var challengeVerdict: ChallengeVerdict?

    /// The host whose check is being watched, and a counter that dates every
    /// verdict so a timer from an abandoned check cannot overwrite a newer one.
    private var challengeHost: String?
    private var challengeWasSeen = false
    private var challengeWatch = 0
    /// Watches the page title for a wall that paints after the load finished,
    /// or that changes in place without a new navigation (build #112).
    private var titleObservation: NSKeyValueObservation?

    /// How long a check may sit on screen before it counts as a failure. The
    /// ladder itself re-presents and reloads up to twice, so this is longer
    /// than the check alone.
    private static let challengeTimeout: TimeInterval = 25

    let webView: WKWebView
    private(set) var silo: Silo
    /// The web view's own size, in points: what `innerWidth` and `innerHeight`
    /// report, and what the claimed screen has to agree with.
    private var viewportSize: CGSize = .zero
    private var startURL: String?
    private var prepared = false
    /// Reloads after the content process died, so a page that kills its own
    /// renderer cannot loop for ever.
    private var recoveryReloads = 0
    /// The store this web view was built with. A running session never switches
    /// stores: a `WKWebsiteDataStore` belongs to one web view's configuration.
    private(set) var storageID: UUID?
    private var started = false
    /// True while this page is frozen: the Cellu was minimized and its page is
    /// suspended and offline until the Cellu is opened again (build #86).
    private(set) var isFrozen = false
    /// The page this Cellu was on when it was minimized. The page itself stays
    /// in memory when the Cellu is minimized (build #110); this address is
    /// loaded again only if the web view lost its page while it was frozen.
    private var frozenURL: URL?
    /// True when the content process died while this Cellu was minimized, so
    /// the Cellu loads its page again when it is opened instead of opening
    /// blank (build #111).
    private var lostWhileFrozen = false
    /// True once the page had its chance to close its open connections and the
    /// view left the window (build #111).
    private var freezeFinished = false

    /// What the page is told about the browser, and everything that has to
    /// agree with it: the script, the rules and the user agent in the request.
    enum Presentation {
        /// The book's whole phone: agent, screen, canvas, GPU, audio and cores.
        case spoof
        /// The phone the book chose, on WebKit's own unmodified surfaces — the
        /// answer a site's browser check is given, so the check is told what
        /// this browser is instead of being shut out.
        case agent
        /// Plain WebKit surfaces, claiming no other phone: locale and time zone
        /// only, and the agent is this device's own Safari agent rather than
        /// WebKit's in-app one, which would name the app.
        case plain
    }

    /// What the page is told right now. Swapped as one piece with the rules and
    /// the request's user agent, because a browser that names one phone in its
    /// request and another in its JavaScript is exactly what a check catches.
    private(set) var presentation: Presentation

    /// How many times the app had to repair the persona on this page (build
    /// #114). After two repairs the page is closed, never left on the real phone.
    private var personaFailures = 0

    /// Bumped whenever the rule lists are rebuilt, so a compile that finishes
    /// late cannot replace the lists a newer choice installed.
    private var rulesGeneration = 0

    /// True while only the language header is installed, because a browser
    /// check is on screen. Ordinary pages, including pages a host serves after
    /// its check passed, run with the full ad and tracker lists again.
    private var blockingPaused = false

    /// Called when a page finishes loading, so the book can be reopened there.
    var onPageSettled: ((String?) -> Void)?

    /// Waits until the book's data store is safe to use. A store taken over from
    /// a deleted book is wiped first, so the first page never leaves carrying
    /// that book's cookies.
    var waitForStore: ((@escaping () -> Void) -> Void)?

    /// The page on screen right now, or nothing while the web view is blank.
    var currentURL: String? { webView.url?.absoluteString }

    init(silo: Silo, dataStore: WKWebsiteDataStore, startURL: String? = nil) {
        self.silo = silo
        // Only an identifier-based store can be named here; a memory-only one
        // has no identifier and is thrown away with this view.
        self.storageID = silo.isEphemeral ? nil : silo.storageID
        self.startURL = startURL
        self.addressText = startURL ?? silo.homeURL
        self.presentation = silo.compatibilityMode ? .plain : .spoof

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        // A web view that is not in a window (a minimized Cellu, an unused tab)
        // fully suspends its JavaScript and layout. Set here, so the freeze
        // below does not depend on the default policy (build #86).
        configuration.preferences.inactiveSchedulingPolicy = .suspend

        let controller = WKUserContentController()
        // Build #114: independent persona layers, the seal script and the quiet
        // hook. One failed layer cannot stop the others, and a page that still
        // disagrees with the Cellu is closed instead of showing the real phone.
        ScriptInstaller.install(on: controller, for: silo, plain: presentation == .plain)
        configuration.userContentController = controller

        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        // A wall that paints after the load, or a check page that changes its
        // title in place, used to be missed because the title was read only
        // when a navigation finished (build #112).
        titleObservation = webView.observe(\.title, options: [.new]) { [weak self] _, _ in
            self?.titleChanged()
        }
        // CSS answers the same colour scheme the media query patch does (build
        // 81): the app itself is always dark, so a Cellu that claimed light
        // still answered CSS with dark, and every Cellu shared that value.
        webView.overrideUserInterfaceStyle = silo.variant % 2 == 0 ? .dark : .light

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        // Every silo sends its own user agent, so the phone's own is never
        // shared between silos. Compatibility mode and a silo with the switch
        // off are the exceptions: both deliberately report what the browser
        // really is.
        if presentation != .plain, silo.reportsSpoofedUserAgent {
            webView.customUserAgent = silo.userAgent
        } else if presentation == .plain {
            // No other phone is claimed here, but the app must not be named
            // either: WebKit's in-app agent is the string that gives a browser
            // away as an app's web view. `deviceAgent` is what Safari on this
            // phone sends, and `customUserAgent` reaches the request and
            // `navigator.userAgent` at once, so the two cannot disagree.
            webView.customUserAgent = Self.deviceAgent
        }
    }

    deinit {
        titleObservation?.invalidate()
    }

    /// What a Cellu that claims no other phone sends. It is not a spoof — this is
    /// the agent Safari on this phone sends — only a refusal to answer with the
    /// app's own web view agent.
    static var deviceAgent: String {
        UserAgentPool.deviceAgent(version: ProcessInfo.processInfo.operatingSystemVersion,
                                  iPad: UIDevice.current.userInterfaceIdiom == .pad)
    }

    /// The script that matches a presentation, so the two can never disagree.
    private func script(for presentation: Presentation) -> String? {
        switch presentation {
        case .spoof: return Fingerprint.script(for: silo)
        case .agent: return Fingerprint.agentScript(for: silo)
        case .plain: return Fingerprint.plainScript(for: silo)
        }
    }

    // MARK: - Loading

    func prepare() {
        guard !prepared else { return }
        prepared = true
        compileRules(blocking: true) { [weak self] in
            guard let self else { return }
            // The page waits for the store: a store recycled from a deleted book
            // is still being emptied, and a request sent before that ends would
            // arrive with that book's cookies.
            let load = { [weak self] in
                guard let self else { return }
                self.load(self.startURL ?? self.silo.homeURL)
            }
            if let wait = self.waitForStore {
                wait(load)
            } else {
                load()
            }
        }
    }

    /// Opens a link in this session. A session that has not loaded yet starts
    /// on the link instead of its remembered page.
    func open(_ input: String) {
        // Reopening a Cellu on the page it already shows keeps that page and
        // its data: the same address is not loaded again (build #110).
        if isShowing(input) { return }
        if prepared {
            load(input)
        } else {
            startURL = input
        }
    }

    /// True when the view already shows this page, so opening the Cellu again
    /// does not reload it (build #110).
    func isShowing(_ input: String) -> Bool {
        guard let shown = webView.url?.absoluteString, shown != "about:blank" else { return false }
        guard let target = Self.url(from: input, engine: silo.searchEngine)?.absoluteString else { return false }
        return Self.sameAddress(shown, target)
    }

    private static func sameAddress(_ first: String, _ second: String) -> Bool {
        func trimmed(_ text: String) -> String {
            var value = text
            while value.hasSuffix("/") { value.removeLast() }
            return value
        }
        return trimmed(first) == trimmed(second)
    }

    /// Opens a link in this session only when the session is in the store the
    /// link's book browses in; otherwise the caller is told, so the book is
    /// opened in its own store instead of in another book's.
    func open(_ input: String,
              ifStoredAs identifier: UUID,
              memoryOnly: Bool,
              otherwise refused: @escaping () -> Void) {
        if let storageID {
            guard !memoryOnly, storageID == identifier else {
                refused()
                return
            }
        } else {
            // A memory-only view has no identifier of its own, so an identifier
            // rule does not apply to it: only the memory-only flag does.
            guard memoryOnly else {
                refused()
                return
            }
        }
        open(input)
    }

    /// Reloads the current page as a plain WebKit browser: no canvas, screen
    /// or user-agent spoofing and no blocking. Sites that run bot checks
    /// reject a modified browser, and this is the one-tap way back to a
    /// browser they accept. Locale and time zone stay, so a proxy still
    /// matches its country.
    func adoptCompatibility() {
        silo.compatibilityMode = true
        challengeSuspected = false
        errorMessage = nil
        present(.plain)
        compileRules(blocking: false) { [weak self] in
            guard let self else { return }
            if let target = self.webView.url {
                self.webView.load(URLRequest(url: target))
            } else {
                self.load(self.silo.homeURL)
            }
        }
    }

    // MARK: - Presentation

    /// Swaps the web view between this book's spoof and a plain browser. Both
    /// halves are swapped together — scripts, rules and the agent — because a
    /// browser that reports one phone in its request and another in its
    /// JavaScript is exactly what a bot check looks for.
    private func present(_ next: Presentation) {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        ScriptInstaller.install(on: controller, for: silo, plain: next == .plain)

        // The agent travels in the request and in the page together, so
        // whichever one a site reads first it reads the same phone.
        if next != .plain, silo.reportsSpoofedUserAgent {
            webView.customUserAgent = silo.userAgent
        } else if next == .plain {
            webView.customUserAgent = Self.deviceAgent
        } else {
            webView.customUserAgent = nil
        }
        presentation = next
    }

    /// The size the web view was laid out at. Nothing is done with it now: the
    /// page is laid out at the window's own size, and the screen it reports is
    /// the phone's, so a page can compare the two and find them agreeing.
    func applyViewportSize(_ size: CGSize) {
        viewportSize = size
    }

    /// The presentation a host gets. Only compatibility mode is plain; no
    /// failed check ever steps a Cellu down to the real phone (build #114).
    private func desiredPresentation(host: String) -> Presentation {
        if silo.compatibilityMode { return .plain }
        return .spoof
    }

    private func presentationFits(host: String?) {
        guard let host, !host.isEmpty else { return }
        let wanted = desiredPresentation(host: host)
        guard wanted != presentation else { return }
        present(wanted)
    }

    /// Building the EasyList rule sets parses the bundled file the first time, so it
    /// runs off the main thread; WebKit then compiles each list in parallel.
    /// `blocking` asks for the ad and tracker lists with the language header;
    /// only a browser check on screen, and compatibility mode, run on the
    /// header alone. The choice is separate from the presentation, so a check
    /// that steps the book down to .agent or .plain no longer turns blocking
    /// off on the pages the reader opens after it.
    private func compileRules(blocking: Bool, completion: @escaping () -> Void) {
        let silo = self.silo
        let effective = blocking && !silo.compatibilityMode
        rulesGeneration &+= 1
        let generation = rulesGeneration
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let sets = effective ? RuleBuilder.ruleSets(for: silo) : RuleBuilder.plainRuleSets(for: silo)
            DispatchQueue.main.async {
                // A choice overtaken by a newer one is dropped, and so is its
                // completion: loading the old target again would reload the
                // page in the middle of a check (build #112).
                guard let self, generation == self.rulesGeneration else { return }
                self.install(sets, blocking: effective, generation: generation, completion: completion)
            }
        }
    }

    /// Compiles every list first and swaps the whole set in one step on the
    /// main queue, so the page is never left without its blocker while a new
    /// set builds.
    private func install(_ sets: [RuleBuilder.RuleSet], blocking: Bool, generation: Int,
                         completion: @escaping () -> Void) {
        guard !sets.isEmpty else {
            blockingPaused = !blocking
            completion()
            return
        }
        var lists: [WKContentRuleList] = []
        let group = DispatchGroup()
        for set in sets {
            group.enter()
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: set.identifier,
                                                                    encodedContentRuleList: set.encoded) { list, _ in
                DispatchQueue.main.async {
                    // A list WebKit refuses is dropped; the others still apply.
                    if let list { lists.append(list) }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) { [weak self] in
            // A set that finishes after a newer choice was made is dropped,
            // so a page that wants full lists never inherits the header alone,
            // and its completion does not load a page the newer choice replaced
            // (build #112).
            guard let self, generation == self.rulesGeneration else { return }
            let controller = self.webView.configuration.userContentController
            controller.removeAllContentRuleLists()
            for list in lists { controller.add(list) }
            self.blockingPaused = !blocking
            completion()
        }
    }

    /// Turns the ad and tracker lists back on after a browser check ended or
    /// the reader left the page that showed it. Does nothing while they are
    /// already installed, and nothing in compatibility mode, which never blocks.
    private func resumeBlocking(completion: @escaping () -> Void = {}) {
        guard blockingPaused, !silo.compatibilityMode else {
            completion()
            return
        }
        compileRules(blocking: true, completion: completion)
    }

    func load(_ input: String) {
        guard let url = Self.url(from: input, engine: silo.searchEngine) else { return }
        errorMessage = nil
        started = true
        webView.load(URLRequest(url: url))
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    func reload() {
        if webView.url == nil {
            load(silo.homeURL)
        } else {
            webView.reload()
        }
    }

    func stop() { webView.stopLoading() }

    /// Stops the page and takes its place away (build #49). A view released
    /// while its page was still running kept timers, sockets and a live session
    /// in this Cellu's store with nothing on screen; a blank page ends that.
    func retire() {
        webView.stopLoading()
        webView.load(URLRequest(url: URL(string: "about:blank")!))
    }

    /// The Cellu was minimized: freeze this page where it is (build #86).
    ///
    /// The web view leaves the window, so WebKit's inactive policy fully
    /// suspends its JavaScript and layout, and media playback is suspended so
    /// a playing page cannot keep it awake or keep the exception that lets a
    /// detached view run. Loading is stopped too. The page itself stays in
    /// memory with its DOM, history and scroll, so thawing shows it as it was.
    /// The store's proxy is swapped for one that goes nowhere by
    /// `BrowserSessions.freeze(_:)`, which owns the Cellu's proxy settings.
    ///
    /// The page is not blanked (build #110): it stays in memory with its DOM,
    /// its typed data, its history and its scroll, and opening the Cellu again
    /// does not reload it. The internet is still cut (build #111): the store's
    /// dead proxy stops every new connection, and before the view leaves the
    /// window the page is asked, through the quiet hook, to close what it has
    /// open — every WebSocket, event stream, fetch and XHR, in its frames and in
    /// its workers. A socket that stays open sends and receives after the
    /// minimize; a closed one does not, and it is closed before JavaScript is
    /// suspended. JavaScript is then suspended by the view leaving the window.
    func freeze() {
        guard !isFrozen else { return }
        isFrozen = true
        frozenURL = webView.url
        lostWhileFrozen = false
        freezeFinished = false
        webView.stopLoading()
        webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
        // Close the page's connections while its script can still run, then let
        // the view go. The page gets half a second at most; a page whose process
        // is gone answers at once, and the wait covers a script that hangs.
        webView.evaluateJavaScript(Fingerprint.quietFreezeCall(for: silo)) { [weak self] _, _ in
            self?.finishFreeze()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.finishFreeze()
        }
    }

    /// Takes a frozen web view out of the window once its page has had its
    /// moment to close its connections (build #111). A late answer after the
    /// Cellu is open again does nothing.
    private func finishFreeze() {
        guard isFrozen, !freezeFinished else { return }
        freezeFinished = true
        webView.stopLoading()
        webView.removeFromSuperview()
    }

    /// The Cellu was opened again: `BrowserSessions.thaw(_:)` puts the real proxy
    /// back before this runs. The page is left as it was and is not reloaded
    /// (build #110). When the page died while the Cellu was minimized, or the
    /// view holds no page, the address it was on is loaded again, so the Cellu
    /// never opens blank (build #111).
    func thaw() {
        guard isFrozen else { return }
        isFrozen = false
        freezeFinished = false
        webView.setAllMediaPlaybackSuspended(false, completionHandler: nil)
        let page = frozenURL
        frozenURL = nil
        let shown = webView.url?.absoluteString ?? ""
        let lost = lostWhileFrozen
        lostWhileFrozen = false
        if lost || shown.isEmpty || shown == "about:blank" {
            if let page, page.absoluteString != "about:blank" {
                webView.load(URLRequest(url: page))
            }
        }
    }

    func goHome() { load(silo.homeURL) }

    static func url(from input: String, engine: SearchEngine) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let direct = URL(string: trimmed),
           let scheme = direct.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return direct
        }

        if !trimmed.contains(" ") && trimmed.contains(".") {
            if let url = URL(string: "https://" + trimmed), url.host != nil {
                return url
            }
        }

        return engine.searchURL(for: trimmed)
    }

    // The titles the big bot walls leave behind. AWS WAF, which guards
    // Trustpilot, shows "Verifying Connection" and never says "verification",
    // so the two are listed separately.
    private static let challengeTitles = ["just a moment", "verification", "verify you are human",
                                          "checking your browser", "security check", "human verification",
                                          "are you a robot", "attention required", "one more step",
                                          "verifying connection", "verifying you are human",
                                          "checking if the site connection is secure",
                                          "enable javascript and cookies to continue",
                                          "pardon our interruption", "ddos-guard"]

    /// Titles only a wall uses. The banner is shown for the wider list above,
    /// but the ladder only moves on a title that cannot be an ordinary page: a
    /// page called "Email verification" is a page, not a wall, and reloading it
    /// twice as a plain browser would be a fault, not a fix.
    private static let wallTitles = ["just a moment", "verifying connection",
                                     "verifying you are human", "checking your browser",
                                     "checking if the site connection is secure",
                                     "attention required", "one more step",
                                     "pardon our interruption", "ddos-guard",
                                     "enable javascript and cookies to continue"]

    private func updateChallengeState() {
        // Compatibility mode is watched too: it has no spoof to trade away, but
        // a reader who turned it on still wants to know how the check ended.
        let title = (webView.title ?? "").lowercased()
        let url = (webView.url?.absoluteString ?? "").lowercased()
        let titleHit = Self.challengeTitles.contains { title.contains($0) }
        // A path that really is a check, not any address with the word in it:
        // a page called "challenges" is a page, not a wall.
        let path = URL(string: webView.url?.absoluteString ?? "")?.path.lowercased() ?? ""
        let urlHit = path == "/verify" || path.hasPrefix("/verify/")
            || path.contains("/challenge/")
            || url.contains("cdn-cgi/challenge-platform")
        let suspected = titleHit || urlHit
        challengeSuspected = suspected
        if suspected {
            if !challengeWasSeen { beginChallengeWatch(host: webView.url?.host?.lowercased()) }
            // A check that names itself only in the page is then given plain
            // WebKit. AWS WAF, which guards Trustpilot, sends no header at all —
            // the 403 interstitial carries the check in its title and nothing
            // else — so without this the check ran against the spoofed phone
            // and never let the reader through.
            //
            // It goes straight to plain rather than through the chosen agent
            // first: a wall that names itself in the page gives no second
            // signal, so a refusal in the agent presentation would sit on
            // screen with the ladder never knowing to move again. Plain WebKit
            // is where the banner's "Retry plainly" already led.
            let wallTitle = Self.wallTitles.contains { title.contains($0) }
            if wallTitle || urlHit, presentation != .plain, !silo.compatibilityMode,
               let url = webView.url, let host = url.host?.lowercased(), !host.isEmpty {
                stepDown(host: host, url: url, skipAgent: true)
            }
        } else {
            resolveChallengeIfCleared()
        }
    }

    /// Build #114: a failed check no longer steps down to the chosen agent on
    /// WebKit's own surfaces, and never to plain WebKit. Both fallbacks showed
    /// the real phone's hardware, canvas, audio or agent. The Cellu keeps its
    /// full persona; the wall is reported as failed instead.
    @discardableResult
    private func stepDown(host: String, url: URL, skipAgent: Bool = false) -> Bool {
        return false
    }

    /// Starts the clock on one site's browser check. Called the first time the
    /// check is seen, whether the page named itself in its title or the host
    /// marked the response itself as a wall.
    private func beginChallengeWatch(host: String?) {
        challengeHost = host ?? webView.url?.host?.lowercased()
        challengeWasSeen = true
        challengeSuspected = true
        challengeVerdict = nil
        challengeWatch += 1
        let ticket = challengeWatch
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.challengeTimeout) { [weak self] in
            guard let self, self.challengeWatch == ticket, self.challengeWasSeen else { return }
            // The verdict says slow, not final: the check may still clear, and
            // the pass is reported when the real page settles (build #112).
            self.challengeVerdict = .failed
        }
    }

    /// The title of the page changed without a new navigation: a wall that
    /// paints after the load, or a check page that swaps itself in place
    /// (build #112). A change while a page is still loading is left to
    /// `didFinish`, so an empty title mid-load cannot end a check as passed.
    private func titleChanged() {
        guard !isFrozen, prepared, !webView.isLoading else { return }
        updateChallengeState()
    }

    /// Names that a page carries when a browser check or a human-verification
    /// widget is on it without a wall title or a wall header (build #112).
    private static let checkHints = ["challenges.cloudflare.com", "turnstile", "hcaptcha",
                                     "recaptcha", "arkoselabs", "funcaptcha", "geetest",
                                     "captcha-delivery", "datadome", "perimeterx",
                                     "px-cdn", "px-cloud", "fingerprintjs", "fingerprint.com"]

    /// Looks for a check that never named itself in the title, the address or
    /// a header: a script, frame or stylesheet from a known check vendor, or
    /// the global object such a vendor's script creates. When one is found the
    /// host is answered plainly, as a page-named wall is, and the check is
    /// watched so its pass or fail is reported (build #112).
    private func probeForCheck() {
        guard !isFrozen, prepared, presentation != .plain, !silo.compatibilityMode else { return }
        let hints = Self.checkHints.map { "'" + $0 + "'" }.joined(separator: ",")
        let script = "(function () { try { var hints = [" + hints + "];"
            + " var nodes = document.querySelectorAll('script[src], iframe[src], link[href]');"
            + " for (var i = 0; i < nodes.length; i++) {"
            + " var src = String(nodes[i].src || nodes[i].href || '').toLowerCase();"
            + " if (!src) { continue; }"
            + " for (var j = 0; j < hints.length; j++) { if (src.indexOf(hints[j]) !== -1) { return hints[j]; } }"
            + " }"
            + " var globals = ['turnstile', 'hcaptcha', 'grecaptcha', 'AWSWAFIntegration', '_pxAppId', 'ddClient'];"
            + " for (var k = 0; k < globals.length; k++) {"
            + " try { if (globals[k] in window && window[globals[k]]) { return globals[k]; } } catch (e) {}"
            + " }"
            + " } catch (e) {} return ''; })()"
        webView.evaluateJavaScript(script) { [weak self] value, _ in
            guard let self, let hit = value as? String, !hit.isEmpty,
                  !self.isFrozen, self.presentation != .plain, !self.silo.compatibilityMode,
                  let url = self.webView.url, let host = url.host?.lowercased(), !host.isEmpty else { return }
            if !self.challengeWasSeen { self.beginChallengeWatch(host: host) }
            self.stepDown(host: host, url: url, skipAgent: true)
        }
    }

    /// The check let the browser through: the page that settled is no longer a
    /// challenge. The confirmation has to be real but brief, because what the
    /// reader wants is the page behind the check.
    private func resolveChallengeIfCleared() {
        guard challengeWasSeen else { return }
        challengeWasSeen = false
        challengeWatch += 1
        challengeVerdict = .passed
        // The check is behind the reader: the ad and tracker lists come back
        // on for this page and every page after it.
        resumeBlocking()
        let ticket = challengeWatch
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.challengeWatch == ticket, self.challengeVerdict == .passed else { return }
            self.challengeVerdict = nil
        }
    }

    /// The ladder ran out — the book's spoofed phone, then this phone's own
    /// agent, then plain WebKit — and the host still answered with a wall.
    private func failChallenge() {
        challengeWasSeen = false
        challengeSuspected = false
        challengeWatch += 1
        challengeVerdict = .failed
        resumeBlocking()
    }

    /// The reader answered the banner, so it should not stay on screen.
    func dismissChallengeVerdict() {
        challengeWatch += 1
        challengeVerdict = nil
    }

    private func syncState() {
        if let url = webView.url {
            addressText = url.absoluteString
        }
        pageTitle = webView.title ?? pageTitle
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
    }
}

extension BrowserModel: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        errorMessage = nil
        challengeSuspected = false
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        syncState()
    }

    /// A single-page app changed its address without loading a new document; a
    /// check that appears that way is checked here as well as by the title
    /// watch (build #112).
    func webView(_ webView: WKWebView, didSameDocumentNavigation navigation: WKNavigation!) {
        guard !isFrozen, prepared, !webView.isLoading else { return }
        updateChallengeState()
        verifyPersonaAfterLoad()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        syncState()
        isLoading = false
        recoveryReloads = 0
        updateChallengeState()
        verifyPersonaAfterLoad()
        if !challengeSuspected { probeForCheck() }
        onPageSettled?(webView.url?.absoluteString)
    }

    /// Checks the values the app promised to the page and repairs them if a
    /// script did not take effect (build #114). If two repairs still fail, the
    /// page is closed instead of being left with the real phone's values.
    private func verifyPersonaAfterLoad() {
        guard prepared, !isFrozen, presentation != .plain, !silo.compatibilityMode else { return }
        guard let scheme = webView.url?.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
        let expected = Fingerprint.expectedCore(for: silo)
        guard !expected.isEmpty else { return }
        webView.evaluateJavaScript(Fingerprint.coreProbeScript()) { [weak self] value, _ in
            guard let self, !self.isFrozen, self.presentation != .plain else { return }
            guard let text = value as? String else { self.failClosedPersona(); return }
            guard let data = text.data(using: .utf8),
                  let got = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                self.failClosedPersona()
                return
            }
            var bad = false
            for (key, wanted) in expected {
                if let wantedText = wanted as? String {
                    if (got[key] as? String) != wantedText { bad = true }
                } else if let wantedNumber = wanted as? Int {
                    if (got[key] as? NSNumber)?.intValue != wantedNumber { bad = true }
                }
            }
            if !bad {
                self.personaFailures = 0
                return
            }
            self.personaFailures += 1
            if self.personaFailures > 2 {
                self.failClosedPersona()
                return
            }
            if let repair = Fingerprint.repairScript(for: self.silo) {
                self.webView.evaluateJavaScript(repair) { [weak self] _, _ in
                    self?.verifyPersonaAfterLoad()
                }
            } else {
                self.failClosedPersona()
            }
        }
    }

    /// Closes a page whose persona could not be applied. An empty local page has
    /// no real phone values to read, and the address bar shows the reason.
    private func failClosedPersona() {
        guard !isFrozen else { return }
        personaFailures = 0
        webView.stopLoading()
        errorMessage = "This page was closed because the Cellu identity did not apply."
        webView.loadHTMLString("<!doctype html><meta name='viewport' content='width=device-width,initial-scale=1'><body></body>", baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        errorMessage = error.localizedDescription
        syncState()
    }

    /// The content process behind this book died — a page that exhausted memory,
    /// a WebKit bug, a site that crashed its renderer.
    ///
    /// WebKit shares a content process between the web views of one data store,
    /// and each Cellu has its own store, so what fell over is this Cellu and only
    /// this Cellu. The page is asked for again here, so the book comes back where
    /// it was instead of sitting on a blank view; no other book is reloaded,
    /// reset or told anything about it.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isLoading = false
        // A frozen Cellu stays dead: a process that died while it was minimized
        // is not asked for the page again until the Cellu is opened (build #91).
        // The death is remembered, so opening the Cellu loads its page again
        // instead of showing a blank view (build #111).
        if isFrozen {
            lostWhileFrozen = true
            return
        }
        guard prepared else { return }
        guard recoveryReloads < 2 else {
            // The same page has now taken the process down twice; asking for it
            // a third time only repeats the crash.
            errorMessage = "This page stopped its browser process. Open it again to retry."
            return
        }
        recoveryReloads += 1
        // The new process starts blank, but not unpatched: this view's user
        // scripts and content rule lists live in its configuration and come
        // back with it, so only the page has to be asked for again.
        if let url = webView.url {
            webView.load(URLRequest(url: url))
        } else {
            load(silo.homeURL)
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        let code = (error as NSError).code
        if code == NSURLErrorCancelled { return }
        errorMessage = error.localizedDescription
        syncState()
    }

    /// A bot wall answered this book with a challenge page. The check is never
    /// blocked and never left without an answer: the book's chosen agent is
    /// handed to it, on WebKit's own surfaces, so the check is told exactly
    /// what browser it is talking to instead of a real one wearing a made-up
    /// phone's numbers. A host that still refuses is answered by plain WebKit.
    ///
    /// Either way the host keeps the presentation that got it through, because
    /// the token it earns is tied to the browser that earned it.
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard navigationResponse.isForMainFrame,
              let response = navigationResponse.response as? HTTPURLResponse,
              let url = response.url,
              let host = url.host?.lowercased(), !host.isEmpty,
              response.mimeType?.contains("html") == true else {
            decisionHandler(.allow)
            return
        }
        // Cloudflare and AWS WAF both mark their challenge pages in a header,
        // and that header is the signal the ladder acts on.
        let header = { (name: String) in
            response.value(forHTTPHeaderField: name)?.lowercased() ?? ""
        }
        // Only a header that names the check counts. A bare 403, 429 or 503 is
        // an ordinary refusal (a rate limit, a page the account may not open),
        // and treating it as a bot wall used to downgrade the Cellu's
        // presentation and reload the page for a site that never challenged it.
        let wafWall = header("x-amzn-waf-action").contains("challenge") || header("x-amzn-waf-action").contains("captcha")
        let cloudflareWall = header("cf-mitigated").contains("challenge")
        guard wafWall || cloudflareWall else {
            // A successful page on the host whose check was on screen means
            // the check is behind the reader: the full rule lists come back
            // before this page loads, so the page after a check is blocked
            // like any other page.
            if blockingPaused, challengeWasSeen, response.statusCode < 400, !silo.compatibilityMode {
                decisionHandler(.cancel)
                compileRules(blocking: true) { [weak self] in
                    self?.webView.load(URLRequest(url: url))
                }
                return
            }
            decisionHandler(.allow)
            return
        }
        // A wall that names itself in a header may leave no trace in the page
        // title at all, so the watch starts here as well.
        if !challengeWasSeen { beginChallengeWatch(host: host) }

        // Compatibility mode has no presentation left to try. The check is
        // watched, not answered: the page is shown as the site sent it, and the
        // verdict comes from whether the check clears or only times out.
        if silo.compatibilityMode {
            decisionHandler(.allow)
            return
        }

        // Step one is the phone this book chose; step two, when the check still
        // refuses, is plain WebKit.
        if stepDown(host: host, url: url) {
            decisionHandler(.cancel)
            return
        }

        // Every presentation this book has has now been tried and the host is
        // still refusing it. That is a failed check, not a pending one.
        if wafWall || cloudflareWall || challengeSuspected { failChallenge() }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        // No file: a page has no reason to reach into the phone's own storage.
        if scheme == "http" || scheme == "https" || scheme == "about" || scheme == "data" || scheme == "blob" {
            if (scheme == "http" || scheme == "https"), navigationAction.targetFrame?.isMainFrame == true {
                let host = url.host?.lowercased()
                presentationFits(host: host)
                // Leaving the site whose check was being watched ends the watch
                // quietly: its verdict no longer describes what is on screen.
                if challengeWasSeen, let host, let watched = challengeHost, host != watched {
                    challengeWasSeen = false
                    challengeWatch += 1
                }
                // Blocking is off only for the check that is on screen. A tap
                // that takes the reader to another page turns it back on
                // before that page loads, so a clicked link is blocked as
                // well as a typed address.
                if blockingPaused, !silo.compatibilityMode {
                    decisionHandler(.cancel)
                    compileRules(blocking: true) { [weak self] in
                        self?.webView.load(navigationAction.request)
                    }
                    return
                }
            }
            decisionHandler(.allow)
        } else {
            // Hand a non-web scheme (mailto:, tel:, app links) to the system
            // only when the reader tapped a link (build 80). A page that sets
            // location to a custom scheme must not launch another app or probe
            // which apps are installed without a touch.
            decisionHandler(.cancel)
            // Only the link schemes a page really uses (build #85): any other
            // app scheme is refused so a link cannot probe or open other apps.
            let allowedSchemes: Set<String> = ["mailto", "tel", "sms"]
            if navigationAction.navigationType == .linkActivated, allowedSchemes.contains(scheme) {
                UIApplication.shared.open(url)
            }
        }
    }
}

extension BrowserModel: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        // A page's window.open or target=_blank used to replace the page the
        // reader was on without a tap (build #85). Only a tapped link opens
        // here; a script's popup is refused.
        if navigationAction.targetFrame == nil,
           navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        panel(title: frame.request.url?.host ?? "Message", message: message, offerCancel: false) { _ in
            completionHandler()
        }
    }

    /// A page's confirm() used to be answered "OK" on the reader's behalf — a
    /// site asking "delete this account?" was told yes without anything being
    /// shown. The reader answers it now, and a dialog that cannot be shown
    /// answers no, which is the safe half of the choice.
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        panel(title: frame.request.url?.host ?? "Message", message: message, offerCancel: true,
              completion: completionHandler)
    }

    /// One JS dialog, answered exactly once. WebKit waits on that answer with
    /// the page's script stopped, so a dialog the app cannot show — no window
    /// yet, or the app is backgrounded — still has to answer: a page whose
    /// script never resumes looks frozen, and nothing the reader can do brings
    /// it back.
    private func panel(title: String, message: String, offerCancel: Bool,
                       completion: @escaping (Bool) -> Void) {
        var answered = false
        var resign: NSObjectProtocol?
        let stopObserving = {
            if let resign { NotificationCenter.default.removeObserver(resign) }
            resign = nil
        }
        let answer = { (value: Bool) in
            guard !answered else { return }
            answered = true
            stopObserving()
            completion(value)
        }
        // A dialog that cannot be shown — no window yet, another dialog is on
        // screen, or the app is in the background — still has to answer. The
        // window itself presents it: a view controller already showing a dialog
        // cannot show a second one.
        guard let root = Self.topViewController,
              root.presentedViewController == nil,
              UIApplication.shared.applicationState == .active,
              let presenter = root.view.window?.rootViewController else {
            answer(false)
            return
        }
        // A dialog up when the app is backgrounded must not leave the page's
        // script stopped for the rest of its session. Leaving the foreground
        // is answered as "no": the page asked a question the reader did not
        // answer, and a yes given on their behalf is the wrong guess. The
        // alert is dismissed when it is answered, so nothing is left on screen.
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        resign = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak alert] _ in
                answer(false)
                alert?.dismiss(animated: false)
            }
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in answer(true) })
        // Only a confirm() offers a way out; an alert() has the one button the
        // page's alert() has. The cancel action was added before OK, so a
        // double-tap on the button area could take "Cancel" where the reader
        // aimed at "OK"; it is added last now, and still styled as the cancel.
        if offerCancel {
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in answer(false) })
        }
        presenter.present(alert, animated: true)
        // The observer outlives the dialog by at most this long: once the
        // dialog is gone there is nothing left to answer, and a stale observer
        // would only be a leak. Nothing waits on the page that long at once.
        // The alert is captured weakly: the timer itself lives for ten minutes,
        // and one the reader already answered must not keep its dialog alive.
        DispatchQueue.main.asyncAfter(deadline: .now() + 600) { [weak alert] in
            stopObserving()
            alert?.dismiss(animated: false)
            answer(false)
        }
    }

    /// Whatever is on top right now. The old code took the first scene and its
    /// key window, which is nil while a modal is up or the app is still
    /// starting; the dialog was then dropped and the page waited forever.
    private static var topViewController: UIViewController? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        var controller = window?.rootViewController
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }
}
