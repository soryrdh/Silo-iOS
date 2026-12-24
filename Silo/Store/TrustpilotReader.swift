import Foundation
import UIKit
import WebKit

/// Reads the public Trustpilot page for one Cellu's home domain, from this
/// phone directly. The answer becomes that Cellu's Trustpilot block.
///
/// Trustpilot puts its page behind an AWS WAF browser check: a plain request
/// gets the check page, not the profile. A hidden web view runs the check's
/// script, receives its cookie, and lands on the real page.
///
/// The block keeps only the Trustpilot fingerprint data: the visitor ID that
/// Trustpilot's own Fingerprint Pro check keeps in sessionStorage["TP.fp"] on
/// that settled Trustpilot page, with all the values of that result. When the
/// page kept none (for example because its own check did not finish), the
/// bundled FingerprintJS agent is run on the page and its visitor ID is kept
/// instead. Scores, profile fields and the page are not kept.
///
/// The hidden web view wears the Cellu's own fingerprint: the same script
/// (`ScriptInstaller.install`) and the same agent its browser uses, so the
/// read is that Cellu asking, not the app's bare web view. It also leaves by
/// the Cellu's own proxy and uses the phone's real screen size, and the answer
/// comes back through a JavaScript prompt the app answers itself, so the
/// bridge that `Surface.bridge` removes is never needed (build 108). The read
/// keeps its own memory-only store and drops nothing on the Cellu, so its
/// cookies and pages stay apart.
enum TrustpilotReader {
    /// How long the page and its browser check get to settle.
    static let timeout: TimeInterval = 40

    /// How many 250 ms steps the read waits for Trustpilot's own Fingerprint
    /// Pro result to land in sessionStorage["TP.fp"] after the page settles.
    static let tpFpSteps = 40

    /// The reads in flight, so a read's web view is not released mid-load.
    private static var running: [UUID: Reader] = [:]

    /// The prompt name the page uses to hand the fingerprint back. It is a
    /// JavaScript prompt the app answers itself, so no `window.webkit` bridge
    /// stays in the page (build 108).
    fileprivate static let messageName = "trustpilotFingerprint"

    /// Waits for Trustpilot's own Fingerprint Pro result in
    /// sessionStorage["TP.fp"] and sends it back whole. When it does not
    /// appear in time, it sends `{ source: "none" }` and the bundled agent runs.
    private static var tpFpCall: String {
        """
        ;(function () {
          function send(payload) {
            try {
              window.prompt("\(messageName)", JSON.stringify(payload));
            } catch (error) { }
          }
          var tries = 0;
          function check() {
            var text = null;
            try { text = window.sessionStorage.getItem("TP.fp"); } catch (error) { }
            if (text) {
              try {
                var data = JSON.parse(text);
                if (data && data.visitorId) { send({ source: "TP.fp", raw: text }); return; }
              } catch (error) { }
            }
            tries += 1;
            if (tries < \(tpFpSteps)) { setTimeout(check, 250); return; }
            send({ source: "none" });
          }
          check();
        })();
        """
    }

    /// The bundled FingerprintJS 5.3.0 agent, the one the self-check uses, and
    /// the call that reads a visitor ID on the Trustpilot page. It runs inside
    /// the app and sends nothing away. It is the fallback for a page whose own
    /// Fingerprint Pro result never appeared.
    private static var agentCall: String? {
        guard let url = Bundle.main.url(forResource: "fingerprintjs-5.3.0.min", withExtension: "js",
                                        subdirectory: "SelfCheck"),
              let source = try? String(contentsOf: url, encoding: .utf8), !source.isEmpty else { return nil }
        return source + """

        ;(function () {
          function send(payload) {
            try {
              window.prompt("\(messageName)", JSON.stringify(payload));
            } catch (error) { }
          }
          try {
            var fp = window.FingerprintJS;
            if (!fp || !fp.load) { send({ error: "no agent" }); return; }
            fp.load().then(function (agent) { return agent.get(); }).then(function (result) {
              send({ visitorId: String(result.visitorId || ""),
                     confidence: result.confidence ? result.confidence.score : null });
            }).catch(function (error) {
              send({ error: String(error) });
            });
          } catch (error) {
            send({ error: String(error) });
          }
        })();
        """
    }

    /// Opens `trustpilot.com/review/<domain>` in a hidden web view that wears
    /// this Cellu's fingerprint, leaves by this Cellu's proxy and fills the
    /// phone's real screen, then reads the Trustpilot fingerprint on it.
    /// The completion always runs on the main queue and always carries the
    /// page when one came.
    static func read(for silo: Silo, proxy: ProxySettings? = nil,
                     completion: @escaping (TrustpilotDetails) -> Void) {
        let domain = TrustpilotParser.domain(from: silo.homeURL)
        guard let url = TrustpilotParser.address(for: domain) else {
            let details = TrustpilotDetails(state: .failed, domain: domain,
                                            readAt: Date(),
                                            message: "This Cellu has no home page address to look up.")
            DispatchQueue.main.async { completion(details) }
            return
        }
        let id = UUID()
        let reader = Reader(silo: silo, proxy: proxy, domain: domain, url: url) { details in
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

    private final class Reader: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let silo: Silo
        private let proxy: ProxySettings?
        private let domain: String
        private let url: URL
        private let completion: (TrustpilotDetails) -> Void
        private var webView: WKWebView?
        private var status = 0
        private var challengePage = ""
        private var finished = false
        private var askedAgent = false
        private var timeoutWork: DispatchWorkItem?

        init(silo: Silo, proxy: ProxySettings?, domain: String, url: URL,
             completion: @escaping (TrustpilotDetails) -> Void) {
            self.silo = silo
            self.proxy = proxy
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
            // The read keeps its own memory-only store, and that store leaves
            // by the Cellu's own proxy, as its browser does (build 108).
            let store = WKWebsiteDataStore.nonPersistent()
            ProxyConfigurator.apply(proxy, to: store)
            configuration.websiteDataStore = store
            configuration.defaultWebpagePreferences.allowsContentJavaScript = true
            // The Cellu's own fingerprint script, at document start, in every
            // frame, as its browser gets it. Its bridge-hiding patch removes
            // window.webkit, so the answer comes back through a prompt the app
            // answers itself, not through a script message handler (build 108).
            let controller = WKUserContentController()
            ScriptInstaller.install(on: controller, for: silo, plain: silo.compatibilityMode)
            configuration.userContentController = controller
            // The real screen, as the Cellu's own web view fills it (build 108).
            let screen = UIScreen.main.bounds
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: screen.width, height: screen.height),
                                 configuration: configuration)
            let agent = TrustpilotReader.agent(for: silo)
            view.customUserAgent = agent
            // CSS answers the same colour scheme the media query patch does.
            view.overrideUserInterfaceStyle = silo.variant % 2 == 0 ? .dark : .light
            view.navigationDelegate = self
            view.uiDelegate = self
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
                                                  readAt: Date(),
                                                  message: "Trustpilot did not answer in \(Int(TrustpilotReader.timeout)) seconds."))
                } else {
                    self.finish(TrustpilotDetails(state: .failed, domain: self.domain,
                                                  readAt: Date(),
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
                // address with the check's cookie. Wait for that load. A real
                // Trustpilot page can name the WAF script too, so its own
                // page data keeps it from being mistaken for the check page
                // (build #117).
                let isChallenge = html.contains("Verifying Connection")
                    || (html.contains("aws-waf")
                        && !html.contains("__NEXT_DATA__")
                        && !html.contains("businessUnit"))
                if isChallenge {
                    self.challengePage = html
                    return
                }
                guard !html.isEmpty else {
                    self.finish(TrustpilotDetails(state: .failed, domain: self.domain,
                                                  readAt: Date(),
                                                  message: "The Trustpilot page did not give its content."))
                    return
                }
                self.readFingerprint(in: webView)
            }
        }

        /// Reads the Trustpilot fingerprint on the settled page: first
        /// Trustpilot's own Fingerprint Pro result in sessionStorage["TP.fp"];
        /// when the page kept none, the bundled FingerprintJS agent runs in the
        /// page and answers with its visitor ID.
        private func readFingerprint(in webView: WKWebView) {
            if status == 404 {
                finish(TrustpilotDetails(state: .notFound, domain: domain, readAt: Date(),
                                         message: "Trustpilot has no profile for \(domain)."))
                return
            }
            guard status == 200 else {
                let message: String
                if status == 403 {
                    message = "Trustpilot refused the request (HTTP 403)."
                } else if status == 0 {
                    message = "Trustpilot did not answer."
                } else {
                    message = "Trustpilot answered HTTP \(status)."
                }
                finish(TrustpilotDetails(state: .failed, domain: domain, readAt: Date(), message: message))
                return
            }
            webView.evaluateJavaScript(TrustpilotReader.tpFpCall) { [weak self] _, error in
                guard let self, !self.finished else { return }
                if let error {
                    self.finish(TrustpilotDetails(state: .failed, domain: self.domain, readAt: Date(),
                                                  message: "The Trustpilot fingerprint did not start: \(error.localizedDescription)"))
                }
            }
        }

        /// Runs the bundled agent as the fallback when Trustpilot's own result
        /// never appeared on the page.
        private func runAgent() {
            guard let webView else {
                finish(TrustpilotDetails(state: .failed, domain: domain, readAt: Date(),
                                         message: "The Trustpilot page closed before its fingerprint was read."))
                return
            }
            guard let call = TrustpilotReader.agentCall else {
                finish(TrustpilotDetails(state: .failed, domain: domain, readAt: Date(),
                                         message: "The fingerprint agent is missing from the app."))
                return
            }
            askedAgent = true
            webView.evaluateJavaScript(call) { [weak self] _, error in
                guard let self, !self.finished else { return }
                if let error {
                    self.finish(TrustpilotDetails(state: .failed, domain: self.domain, readAt: Date(),
                                                  message: "The Trustpilot fingerprint did not start: \(error.localizedDescription)"))
                }
            }
        }

        // MARK: - WKUIDelegate

        /// Answers the page's own prompt, and takes the fingerprint answer from
        /// the prompt the reader calls with `TrustpilotReader.messageName`.
        func webView(_ webView: WKWebView,
                     runJavaScriptTextInputPanelWithPrompt prompt: String,
                     defaultText: String?,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (String?) -> Void) {
            completionHandler(nil)
            guard !finished, prompt == TrustpilotReader.messageName,
                  let text = defaultText,
                  let data = text.data(using: .utf8),
                  let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
            handle(body)
        }

        /// Handles the answer the page sent back. The bundled agent's answer is
        /// the fallback when Trustpilot's own result never came.
        private func handle(_ body: [String: Any]) {
            if let source = body["source"] as? String {
                if source == "TP.fp" {
                    let raw = body["raw"] as? String ?? ""
                    guard let details = TrustpilotDetails.fromTPfp(raw, domain: domain) else {
                        finish(TrustpilotDetails(state: .failed, domain: domain, readAt: Date(),
                                                 message: "Trustpilot's Fingerprint Pro result gave no visitor ID."))
                        return
                    }
                    finish(details)
                    return
                }
                if source == "none" {
                    runAgent()
                    return
                }
            }
            if let error = body["error"] as? String, !error.isEmpty {
                let which = askedAgent ? "The bundled fingerprint agent" : "Trustpilot's fingerprint check"
                finish(TrustpilotDetails(state: .failed, domain: domain, readAt: Date(),
                                         message: "\(which) did not finish: \(error)"))
                return
            }
            // The bundled agent's answer (fallback).
            let visitorId = (body["visitorId"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !visitorId.isEmpty else {
                finish(TrustpilotDetails(state: .failed, domain: domain, readAt: Date(),
                                         message: "The Trustpilot fingerprint gave no visitor ID."))
                return
            }
            var details = TrustpilotDetails(state: .found, domain: domain, readAt: Date())
            details.visitorId = visitorId
            details.confidence = body["confidence"] as? Double
            details.source = "agent"
            finish(details)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            fail(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            fail(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            finish(TrustpilotDetails(state: .failed, domain: domain,
                                     readAt: Date(),
                                     message: "The Trustpilot page stopped before it loaded."))
        }

        private func fail(_ error: Error) {
            // A cancelled load is a page that is being replaced by another.
            if (error as NSError).code == NSURLErrorCancelled { return }
            finish(TrustpilotDetails(state: .failed, domain: domain,
                                     readAt: Date(),
                                     message: "The read did not finish: \(error.localizedDescription)"))
        }

        private func finish(_ details: TrustpilotDetails) {
            guard !finished else { return }
            finished = true
            timeoutWork?.cancel()
            timeoutWork = nil
            webView?.stopLoading()
            webView?.navigationDelegate = nil
            webView?.uiDelegate = nil
            webView = nil
            DispatchQueue.main.async { self.completion(details) }
        }
    }
}
