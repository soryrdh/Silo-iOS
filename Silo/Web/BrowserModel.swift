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

    let webView: WKWebView
    private let silo: Silo
    private var prepared = false
    private var started = false

    init(silo: Silo, dataStore: WKWebsiteDataStore) {
        self.silo = silo
        self.addressText = silo.homeURL

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.applicationNameForUserAgent = "Version/17.0 Mobile/15E148 Safari/604.1"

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
        if silo.obfuscateUserAgent {
            webView.customUserAgent = Silo.frozenUserAgent
        }
    }

    // MARK: - Loading

    func prepare() {
        guard !prepared else { return }
        prepared = true

        guard let rules = RuleBuilder.encodedRules(for: silo) else {
            load(silo.homeURL)
            return
        }

        let identifier = RuleBuilder.identifier(for: silo)
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: identifier,
                                                               encodedContentRuleList: rules) { [weak self] list, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if let list {
                    self.webView.configuration.userContentController.add(list)
                }
                self.load(self.silo.homeURL)
            }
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
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        syncState()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        syncState()
        isLoading = false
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
