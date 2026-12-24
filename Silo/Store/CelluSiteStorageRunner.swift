import Foundation
import UIKit
import WebKit

/// Reads a Cellu's page-side sign-in state for an export, and writes it into a
/// Cellu that imported one.
///
/// A hidden `WKWebView` is opened on each host's page in the Cellu's own data
/// store: the export reads what the origin holds there, and an import sets the
/// same values in the same store before any visible page loads. The app's own
/// scripts are the only ones that touch the values — a page's script can still
/// run, because the storage lives in the page's world, but nothing it returns
/// is executed.
final class CelluSiteStorageRunner: NSObject, WKNavigationDelegate {
    private let silo: Silo
    private let dataStore: WKWebsiteDataStore
    private var webView: WKWebView?
    private var loadWaiter: ((Bool) -> Void)?

    /// How long any one page is given to load or answer. A host that hangs is
    /// skipped rather than holding the whole export up.
    private static let pageTimeout: TimeInterval = 8

    init(silo: Silo, dataStore: WKWebsiteDataStore) {
        self.silo = silo
        self.dataStore = dataStore
        super.init()
    }

    private func page() -> WKWebView {
        if let webView { return webView }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        // The hidden page is this Cellu too (build 80): without the persona
        // script and the agent, a site saw WebKit's in-app browser and this
        // phone's real language and time zone during every export and import.
        let controller = WKUserContentController()
        if let script = Fingerprint.script(for: silo) {
            controller.addUserScript(WKUserScript(source: script,
                                                  injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: false))
        }
        configuration.userContentController = controller
        // Laid out like the phone's screen and answering the Cellu's own
        // colour scheme (build 81): a 390x844 frame was one shared value on
        // every Cellu, and the page's CSS read the app's dark scheme.
        let screen = UserAgentPool.profile(at: silo.userAgentIndex, variant: silo.variant)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: screen.width, height: screen.height),
                             configuration: configuration)
        view.overrideUserInterfaceStyle = silo.variant % 2 == 0 ? .dark : .light
        // The agent travels in the request too, as BrowserModel sets it: the
        // Silo's agent when it spoofs, this phone's Safari agent in
        // compatibility mode, and no override otherwise.
        if silo.compatibilityMode {
            view.customUserAgent = UserAgentPool.deviceAgent(
                version: ProcessInfo.processInfo.operatingSystemVersion,
                iPad: UIDevice.current.userInterfaceIdiom == .pad)
        } else if silo.reportsSpoofedUserAgent {
            view.customUserAgent = silo.userAgent
        }
        view.navigationDelegate = self
        view.isHidden = true
        webView = view
        return view
    }

    /// Each host's page is opened, its storage read, and the next host opened
    /// only after that, so one page's script cannot read another's.
    /// The store that is driving the runner, while it is still driving it.
    /// it mid-work, the next stop moves on instead of carrying on with a page
    /// nobody is waiting for.
    weak var owner: AnyObject?

    private var isAbandoned: Bool { owner == nil }

    func read(hosts: [String], completion: @escaping (CelluSiteStorage.Archive) -> Void) {
        var remaining = hosts
        var storage: [CelluSiteStorage.HostStorage] = []
        var openOnImport: [String] = []
        func next() {
            guard !remaining.isEmpty, !isAbandoned,
                  storage.count < CelluSiteStorage.Archive.maximumHosts else {
                let archive = CelluSiteStorage.Archive(hosts: storage.sorted { $0.origin < $1.origin },
                                                       openOnImport: openOnImport)
                finish()
                // Trimmed here, so the file a user shares is the trimmed one and
                // never a full sweep of everything a site keeps.
                completion(archive.trimmed())
                return
            }
            let origin = remaining.removeFirst()
            guard CelluSiteStorage.isAllowedOrigin(origin), let url = URL(string: origin) else {
                openOnImport.append(origin)
                next()
                return
            }
            load(url) { loaded in
                guard loaded else {
                    openOnImport.append(origin)
                    next()
                    return
                }
                Task { @MainActor in
                    let output = try? await Self.evaluateCelluSiteStorage(CelluSiteStorage.readerScript,
                                                                          in: self.page())
                    let indexedDB = try? await Self.evaluateCelluSiteStorage(CelluSiteStorage.indexedDBReaderScript,
                                                                             in: self.page())
                    if let host = CelluSiteStorage.host(from: output,
                                                        indexedDBOutput: indexedDB,
                                                        fallbackOrigin: origin) {
                        storage.append(host)
                    } else {
                        // A cookie but no page storage: the site's page was
                        // never opened on this device, so it has to be opened
                        // in the Cellu the file is imported into.
                        openOnImport.append(origin)
                    }
                    next()
                }
            }
        }
        next()
    }

    /// Writes every host's values back, one origin at a time, and then opens a
    /// host that had a cookie but nothing readable so the site can sign in from
    /// its cookie. `openOnImport` is opened after the writes, so a site that
    /// checks its token against storage sees it in place.
    func write(_ archive: CelluSiteStorage.Archive,
               completion: @escaping (Int) -> Void) {
        var hosts = archive.hosts
        var written = 0
        func next() {
            guard !hosts.isEmpty, !isAbandoned else {
                open(archive.openOnImport) { completion(written) }
                return
            }
            let host = hosts.removeFirst()
            guard CelluSiteStorage.isAllowedOrigin(host.origin),
                  let url = URL(string: host.origin) else { next(); return }
            load(url) { loaded in
                guard loaded else { next(); return }
                Task { @MainActor in
                    if let payload = CelluSiteStorage.writerPayload(for: host),
                       let answer = try? await Self.evaluateCelluSiteStorage(
                        CelluSiteStorage.writerScript.replacingOccurrences(of: "(payload)",
                                                                          with: "(\(Self.quoted(payload)))"),
                        in: self.page()),
                       let count = (answer as? String).flatMap(Int.init) {
                        written += count
                    }
                    let records = host.indexedDB.values.flatMap { $0 }
                    if !records.isEmpty {
                        let script = CelluSiteStorage.indexedDBWriterScript
                            .replacingOccurrences(of: "{records}", with: CelluSiteStorage.recordsJSON(records))
                        _ = try? await Self.evaluateCelluSiteStorage(script, in: self.page())
                    }
                    next()
                }
            }
        }
        next()
    }

    /// Opens each origin once, so its own pages sign in from the cookies the
    /// import wrote before the Cellu is first used.
    private func open(_ origins: [String], completion: @escaping () -> Void) {
        var remaining = origins
        func next() {
            guard !remaining.isEmpty, !isAbandoned else {
                finish()
                completion()
                return
            }
            let origin = remaining.removeFirst()
            guard CelluSiteStorage.isAllowedOrigin(origin),
                  let url = URL(string: origin) else { next(); return }
            load(url) { _ in next() }
        }
        next()
    }

    /// Loads a page and answers `true` once it has settled, or `false` if it did
    /// not within `pageTimeout` — including a page that failed to load, whose
    /// storage cannot be trusted.
    private func load(_ url: URL, completion: @escaping (Bool) -> Void) {
        var answered = false
        loadWaiter = { ok in
            guard !answered else { return }
            answered = true
            completion(ok)
        }
        page().load(URLRequest(url: url))
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pageTimeout) { [weak self] in
            guard !answered else { return }
            answered = true
            self?.loadWaiter = nil
            completion(false)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let waiter = loadWaiter
        loadWaiter = nil
        waiter?(true)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let waiter = loadWaiter
        loadWaiter = nil
        waiter?(false)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let waiter = loadWaiter
        loadWaiter = nil
        waiter?(false)
    }

    /// Runs a script in the page's own world, where its storage lives. Only
    /// `callAsyncJavaScript` has that overload, so it is what is used here.
    private static func evaluateCelluSiteStorage(_ script: String, in webView: WKWebView) async throws -> Any? {
        try await webView.callAsyncJavaScript(script,
                                              arguments: [:],
                                              in: nil,
                                              in: .page)
    }

    /// A JSON string as a JavaScript literal, so the writer page receives the
    /// values rather than a script.
    private static func quoted(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [text]),
              let array = String(data: data, encoding: .utf8) else { return "\"\"" }
        return String(array.dropFirst().dropLast())
    }

    /// Stops the hidden page, once the work it was opened for has answered.
    /// Never from `deinit`: a runner dropped mid-load would stop a live
    /// navigation, which is what closed the app before.
    func finish() {
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        loadWaiter = nil
    }
}
