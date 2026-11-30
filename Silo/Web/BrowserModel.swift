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
        // The Safari suffix belongs to the spoof: it is what turns WebKit's own
        // agent into a Safari one. Without it the web view reports the phone it
        // actually runs on, which is what the user agent switch leaves behind.
        if silo.reportsSpoofedUserAgent {
            configuration.applicationNameForUserAgent = "Version/17.0 Mobile/15E148 Safari/604.1"
        }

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
        compileRules { [weak self] in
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
        webView.customUserAgent = nil
        challengeSuspected = false
        errorMessage = nil

        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.removeAllContentRuleLists()
        if let script = Fingerprint.script(for: silo) {
            controller.addUserScript(WKUserScript(source: script,
                                                  injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: false))
        }

        let target = webView.url
        compileRules { [weak self] in
            guard let self else { return }
            if let target {
                self.webView.load(URLRequest(url: target))
            } else {
                self.load(self.silo.homeURL)
            }
        }
    }

    /// Building the EasyList rule sets parses the bundled file the first time, so it
    /// runs off the main thread; WebKit then compiles each list in parallel.
    private func compileRules(completion: @escaping () -> Void) {
        let silo = self.silo
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let sets = RuleBuilder.ruleSets(for: silo)
            DispatchQueue.main.async {
                guard let self else { return }
                self.install(sets, completion: completion)
            }
        }
    }

    private func install(_ sets: [RuleBuilder.RuleSet], completion: @escaping () -> Void) {
        guard !sets.isEmpty else {
            completion()
            return
        }
        let controller = webView.configuration.userContentController
        let group = DispatchGroup()
        for set in sets {
            group.enter()
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: set.identifier,
                                                                    encodedContentRuleList: set.encoded) { list, _ in
                DispatchQueue.main.async {
                    // A list WebKit refuses is dropped; the others still apply.
                    if let list {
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

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "http" || scheme == "https" || scheme == "about" || scheme == "data" || scheme == "blob" || scheme == "file" {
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
