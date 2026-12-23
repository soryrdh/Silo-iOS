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
enum TrustpilotReader {
    /// A current iPhone Safari agent, so the public page is asked the way a
    /// browser asks it. It is not the Cellu's agent: this load is the app's
    /// own, not a page the Cellu visits.
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1"

    /// How long the page and its browser check get to settle.
    static let timeout: TimeInterval = 40

    /// The reads in flight, so a read's web view is not released mid-load.
    private static var running: [UUID: Reader] = [:]

    /// Opens `trustpilot.com/review/<domain>` in a hidden web view. The
    /// completion always runs on the main queue and always carries the page
    /// when one came.
    static func read(domain: String, completion: @escaping (TrustpilotDetails) -> Void) {
        guard let url = TrustpilotParser.address(for: domain) else {
            let details = TrustpilotDetails(state: .failed, domain: domain, sourceURL: "",
                                            readAt: Date(),
                                            message: "This Cellu has no home page address to look up.")
            DispatchQueue.main.async { completion(details) }
            return
        }
        let id = UUID()
        let reader = Reader(domain: domain, url: url) { details in
            running.removeValue(forKey: id)
            completion(details)
        }
        running[id] = reader
        reader.start()
    }

    private final class Reader: NSObject, WKNavigationDelegate {
        private let domain: String
        private let url: URL
        private let completion: (TrustpilotDetails) -> Void
        private var webView: WKWebView?
        private var status = 0
        private var challengePage = ""
        private var finished = false
        private var timeoutWork: DispatchWorkItem?

        init(domain: String, url: URL, completion: @escaping (TrustpilotDetails) -> Void) {
            self.domain = domain
            self.url = url
            self.completion = completion
            super.init()
        }

        func start() {
            // Nothing is kept: the check's cookie and the page go with the
            // view, as the ephemeral request did before.
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.defaultWebpagePreferences.allowsContentJavaScript = true
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844),
                                 configuration: configuration)
            view.customUserAgent = TrustpilotReader.userAgent
            view.navigationDelegate = self
            view.isHidden = true
            webView = view

            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                                     timeoutInterval: 25)
            request.setValue(TrustpilotReader.userAgent, forHTTPHeaderField: "User-Agent")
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
