import Foundation
import UIKit
import WebKit

/// Reads the public Trustpilot page for one Cellu's home domain, from this
/// phone directly. The answer becomes that Cellu's Trustpilot block.
///
/// Trustpilot puts its page behind an AWS WAF browser check: a plain request
/// gets the check page, not the profile. A hidden web view runs the check's
/// script, receives its cookie, and lands on the real page. That page is then
/// parsed by `TrustpilotParser`, the same parser as before.
///
/// The hidden web view wears the Cellu's own fingerprint: the same script
/// (`Fingerprint.script(for:)`) and the same agent its browser uses, so the
/// read is that Cellu asking, not the app's bare web view. Only the
/// fingerprint is taken from the Cellu: the read keeps its own memory-only
/// store and drops nothing on the Cellu, so its cookies and pages stay apart.
enum TrustpilotReader {
    /// How long the page and its browser check get to settle.
    static let timeout: TimeInterval = 40

    /// The reads in flight, so a read's web view is not released mid-load.
    private static var running: [UUID: Reader] = [:]

    /// Opens `trustpilot.com/review/<domain>` in a hidden web view that wears
    /// this Cellu's fingerprint. The completion always runs on the main queue
    /// and always carries the page when one came.
    static func read(for silo: Silo, completion: @escaping (TrustpilotDetails) -> Void) {
        let domain = TrustpilotParser.domain(from: silo.homeURL)
        guard let url = TrustpilotParser.address(for: domain) else {
            let details = TrustpilotDetails(state: .failed, domain: domain, sourceURL: "",
                                            readAt: Date(),
                                            message: "This Cellu has no home page address to look up.")
            DispatchQueue.main.async { completion(details) }
            return
        }
        let id = UUID()
        let reader = Reader(silo: silo, domain: domain, url: url) { details in
            running.removeValue(forKey: id)
            completion(details)
        }
        running[id] = reader
        reader.start()
    }

    /// The agent the hidden web view sends, chosen the way the Cellu's own
    /// browser chooses it: the Cellu's spoofed phone, or Safari on this phone
    /// when the Cellu claims no other phone or runs in compatibility mode.
    private static func agent(for silo: Silo) -> String {
        if !silo.compatibilityMode, silo.reportsSpoofedUserAgent {
            return silo.userAgent
        }
        return BrowserModel.deviceAgent
    }

    private final class Reader: NSObject, WKNavigationDelegate {
        private let silo: Silo
        private let domain: String
        private let url: URL
        private let completion: (TrustpilotDetails) -> Void
        private var webView: WKWebView?
        private var status = 0
        private var challengePage = ""
        private var finished = false
        private var timeoutWork: DispatchWorkItem?

        init(silo: Silo, domain: String, url: URL, completion: @escaping (TrustpilotDetails) -> Void) {
            self.silo = silo
            self.domain = domain
            self.url = url
            self.completion = completion
            super.init()
        }

        func start() {
            // Nothing is kept: the check's cookie and the page go with the
            // view, as the ephemeral request did before. The Cellu's own
            // store is not touched.
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.defaultWebpagePreferences.allowsContentJavaScript = true
            // The Cellu's own fingerprint script, at document start, in every
            // frame, as its browser gets it.
            let controller = WKUserContentController()
            if let script = Fingerprint.script(for: silo) {
                controller.addUserScript(WKUserScript(source: script,
                                                     injectionTime: .atDocumentStart,
                                                     forMainFrameOnly: false))
            }
            configuration.userContentController = controller
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844),
                                 configuration: configuration)
            let agent = TrustpilotReader.agent(for: silo)
            view.customUserAgent = agent
            // CSS answers the same colour scheme the media query patch does.
            view.overrideUserInterfaceStyle = silo.variant % 2 == 0 ? .dark : .light
            view.navigationDelegate = self
            view.isHidden = true
            webView = view

            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                                     timeoutInterval: 25)
            request.setValue(agent, forHTTPHeaderField: "User-Agent")
            request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
            request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
            view.load(request)

            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if self.challengePage.isEmpty {
                    self.finish(TrustpilotDetails(state: .failed, domain: self.domain,
                                                  sourceURL: self.url.absoluteString, readAt: Date(),
                                                  message: "Trustpilot did not answer in \(Int(TrustpilotReader.timeout)) seconds."))
                } else {
                    self.finish(TrustpilotDetails(state: .failed, domain: self.domain,
                                                  sourceURL: self.url.absoluteString, readAt: Date(),
                                                  message: "Trustpilot's browser check did not finish in \(Int(TrustpilotReader.timeout)) seconds."))
                }
            }
            timeoutWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + TrustpilotReader.timeout, execute: work)
        }

        // MARK: - WKNavigationDelegate

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if navigationResponse.isForMainFrame,
               let response = navigationResponse.response as? HTTPURLResponse {
                status = response.statusCode
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript("document.documentElement.outerHTML") { [weak self] result, _ in
                guard let self, !self.finished else { return }
                let html = result as? String ?? ""
                // The check page is not the page: its script reloads the
                // address with the check's cookie. Wait for that load.
                if html.contains("Verifying Connection") || html.contains("aws-waf") {
                    self.challengePage = html
                    return
                }
                guard !html.isEmpty else {
                    self.finish(TrustpilotDetails(state: .failed, domain: self.domain,
                                                  sourceURL: self.url.absoluteString, readAt: Date(),
                                                  message: "The Trustpilot page did not give its content."))
                    return
                }
                let finalURL = webView.url?.absoluteString ?? self.url.absoluteString
                var details = TrustpilotParser.parse(html: html, sourceURL: finalURL,
                                                     domain: self.domain, status: self.status)
                details.readAt = Date()
                self.finish(details)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            fail(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            fail(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            finish(TrustpilotDetails(state: .failed, domain: domain,
                                     sourceURL: url.absoluteString, readAt: Date(),
                                     message: "The Trustpilot page stopped before it loaded."))
        }

        private func fail(_ error: Error) {
            // A cancelled load is a page that is being replaced by another.
            if (error as NSError).code == NSURLErrorCancelled { return }
            finish(TrustpilotDetails(state: .failed, domain: domain,
                                     sourceURL: url.absoluteString, readAt: Date(),
                                     message: "The read did not finish: \(error.localizedDescription)"))
        }

        private func finish(_ details: TrustpilotDetails) {
            guard !finished else { return }
            finished = true
            timeoutWork?.cancel()
            timeoutWork = nil
            webView?.stopLoading()
            webView?.navigationDelegate = nil
            webView = nil
            DispatchQueue.main.async { self.completion(details) }
        }
    }
}
