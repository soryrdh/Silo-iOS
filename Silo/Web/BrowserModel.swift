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

    let webView: WKWebView
    private(set) var silo: Silo
    private var startURL: String?
    private var prepared = false
    private var started = false

    /// True while the web view presents this book: its fingerprint script, its
    /// blocking rules and its user agent. A site that verifies the browser is
    /// shown the plain web view instead, because a check that is fed a made-up
    /// browser is a check that fails.
    private var presentingSpoof = true

    /// Hosts whose verification page was answered plainly. They stay plain for
    /// the life of this web view so the token they earned keeps working.
    private var plainHosts: Set<String> = []

    /// Bumped on every presentation swap, so a rule list that finishes
    /// compiling for the old one cannot land on the new one.
    private var presentationGeneration = 0

    /// Called when a page finishes loading, so the book can be reopened there.
    var onPageSettled: ((String?) -> Void)?

    /// The page on screen right now, or nothing while the web view is blank.
    var currentURL: String? { webView.url?.absoluteString }

    init(silo: Silo, dataStore: WKWebsiteDataStore, startURL: String? = nil) {
        self.silo = silo
        self.startURL = startURL
        self.addressText = startURL ?? silo.homeURL

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []

        let controller = WKUserContentController()
        if let script = Fingerprint.script(for: silo) {
            controller.addUserScript(WKUserScript(source: script,
                                                 injectionTime: .atDocumentStart,
                                                 forMainFrameOnly: false))
        }
        configuration.userContentController = controller

        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        presentingSpoof = !silo.compatibilityMode
        // Every silo sends its own user agent, so the phone's own is never
        // shared between silos. Compatibility mode and a silo with the switch
        // off are the exceptions: both deliberately report what the browser
        // really is.
        if silo.reportsSpoofedUserAgent {
            webView.customUserAgent = silo.userAgent
        }
    }

    // MARK: - Loading

    func prepare() {
        guard !prepared else { return }
        prepared = true
        compileRules(spoofing: presentingSpoof) { [weak self] in
            guard let self else { return }
            self.load(self.startURL ?? self.silo.homeURL)
        }
    }

    /// Opens a link in this session. A session that has not loaded yet starts
    /// on the link instead of its remembered page.
    func open(_ input: String) {
        if prepared {
            load(input)
        } else {
            startURL = input
        }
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
        present(spoofing: false)
        compileRules(spoofing: false) { [weak self] in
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
    private func present(spoofing: Bool) {
        presentationGeneration &+= 1
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.removeAllContentRuleLists()
        let script = spoofing ? Fingerprint.script(for: silo) : Fingerprint.plainScript(for: silo)
        if let script {
            controller.addUserScript(WKUserScript(source: script,
                                                  injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: false))
        }

        if spoofing, silo.reportsSpoofedUserAgent {
            webView.customUserAgent = silo.userAgent
        } else {
            webView.customUserAgent = nil
        }
        presentingSpoof = spoofing
    }

    private func presentationFits(host: String?) {
        guard let host, !host.isEmpty else { return }
        let wantsSpoof = !silo.compatibilityMode && !plainHosts.contains(host)
        guard wantsSpoof != presentingSpoof else { return }
        present(spoofing: wantsSpoof)
        compileRules(spoofing: wantsSpoof) {}
    }

    /// Building the EasyList rule sets parses the bundled file the first time, so it
    /// runs off the main thread; WebKit then compiles each list in parallel.
    private func compileRules(spoofing: Bool, completion: @escaping () -> Void) {
        let silo = self.silo
        let generation = presentationGeneration
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let sets = spoofing ? RuleBuilder.ruleSets(for: silo) : RuleBuilder.plainRuleSets(for: silo)
            DispatchQueue.main.async {
                guard let self, generation == self.presentationGeneration else {
                    completion()
                    return
                }
                self.install(sets, generation: generation, completion: completion)
            }
        }
    }

    private func install(_ sets: [RuleBuilder.RuleSet], generation: Int, completion: @escaping () -> Void) {
        guard !sets.isEmpty else {
            completion()
            return
        }
        let controller = webView.configuration.userContentController
        let group = DispatchGroup()
        for set in sets {
            group.enter()
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: set.identifier,
                                                                    encodedContentRuleList: set.encoded) { [weak self] list, _ in
                DispatchQueue.main.async {
                    // A list WebKit refuses is dropped; the others still apply.
                    // A list that finishes after the presentation changed is
                    // dropped too, so a plain page never inherits blocking.
                    if let list, let self, generation == self.presentationGeneration {
                        controller.add(list)
                    }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            completion()
        }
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

    private func updateChallengeState() {
        guard !silo.compatibilityMode else {
            challengeSuspected = false
            return
        }
        let title = (webView.title ?? "").lowercased()
        let url = (webView.url?.absoluteString ?? "").lowercased()
        let titleHit = Self.challengeTitles.contains { title.contains($0) }
        let urlHit = url.contains("/verify") || url.contains("challenge")
        challengeSuspected = titleHit || urlHit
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

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        syncState()
        isLoading = false
        updateChallengeState()
        onPageSettled?(webView.url?.absoluteString)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        errorMessage = error.localizedDescription
        syncState()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        let code = (error as NSError).code
        if code == NSURLErrorCancelled { return }
        errorMessage = error.localizedDescription
        syncState()
    }

    /// A bot wall answered a spoofed request with a challenge page. The same
    /// URL is handed to a plain web view once, so the verification runs against
    /// the real browser and can pass; the host then keeps the plain
    /// presentation, because the token it earns is tied to the browser that
    /// earned it.
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard presentingSpoof, !silo.compatibilityMode,
              navigationResponse.isForMainFrame,
              let response = navigationResponse.response as? HTTPURLResponse,
              let url = response.url,
              let host = url.host?.lowercased(), !host.isEmpty,
              response.mimeType?.contains("html") == true,
              !plainHosts.contains(host) else {
            decisionHandler(.allow)
            return
        }
        // Cloudflare and AWS WAF both mark their challenge pages in a header,
        // which is a firmer signal than the status alone.
        let header = { (name: String) in
            response.value(forHTTPHeaderField: name)?.lowercased() ?? ""
        }
        let status = response.statusCode
        let statusWall = status == 403 || status == 429 || status == 503
        let wafWall = header("x-amzn-waf-action").contains("challenge") || header("x-amzn-waf-action").contains("captcha")
        let cloudflareWall = header("cf-mitigated").contains("challenge")
        guard statusWall || wafWall || cloudflareWall else {
            decisionHandler(.allow)
            return
        }
        plainHosts.insert(host)
        let target = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        present(spoofing: false)
        decisionHandler(.cancel)
        compileRules(spoofing: false) { [weak self] in
            self?.webView.load(target)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "http" || scheme == "https" || scheme == "about" || scheme == "data" || scheme == "blob" || scheme == "file" {
            if (scheme == "http" || scheme == "https"), navigationAction.targetFrame?.isMainFrame == true {
                presentationFits(host: url.host?.lowercased())
            }
            decisionHandler(.allow)
        } else {
            // Hand non-web schemes (mailto:, tel:, app links) to the system.
            decisionHandler(.cancel)
            UIApplication.shared.open(url)
        }
    }
}

extension BrowserModel: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        present(title: frame.request.url?.host ?? "Message", message: message, completionHandler: completionHandler)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        completionHandler(true)
    }

    private func present(title: String, message: String, completionHandler: @escaping () -> Void) {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
            completionHandler()
            return
        }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        root.present(alert, animated: true)
    }
}
