import Combine
import Foundation
import WebKit

/// What a page sees of one Cellu, read by the bundled fingerprint agent.
///
/// The page is the app's own file, loaded in a web view built the way a book's
/// web view is built: the same agent in the request, the same injected layer,
/// the same proxy. So the reading is what a site would read, not what the app
/// believes it sends.
struct CheckReport: Decodable, Equatable {
    struct Signal: Decodable, Hashable {
        let k: String
        let v: String
    }

    let visitorId: String
    let confidence: Double?
    let signals: [Signal]
}

/// Where every check landed, kept for the life of the install so a later check
/// can answer the only question that matters: is this Cellu a repeat?
///
/// One row per Cellu: a second check of the same Cellu replaces its row. The
/// rows live in `UserDefaults` beside the other app-level records, and deleting
/// a Cellu does not erase its row — the point of the record is to remember an
/// identity that was handed out.
enum VisitorLedger {
    struct Entry: Codable, Hashable {
        var siloID: String
        var name: String
        var visitorID: String
        var ip: String?
        var at: Date
    }

    private static let key = "silo.visitorLedger"

    static func load() -> [Entry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let rows = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return rows
    }

    private static func save(_ rows: [Entry]) {
        guard let data = try? JSONEncoder().encode(rows) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    /// Writes this Cellu's row and returns the rows it matches: another Cellu
    /// wearing the same visitor identity, and a Cellu that leaves from the same
    /// address without sharing the identity.
    static func record(_ report: CheckReport, silo: Silo, ip: String?) -> (repeatVisitor: Entry?, sameExit: Entry?) {
        var rows = load().filter { $0.siloID != silo.id.uuidString && $0.visitorID != "unavailable" }
        let repeatVisitor = rows.first { $0.visitorID == report.visitorId }
        let sameExit = ip.flatMap { address in
            rows.first { $0.ip == address && $0.visitorID != report.visitorId }
        }
        rows.append(Entry(siloID: silo.id.uuidString,
                          name: silo.name,
                          visitorID: report.visitorId,
                          ip: ip,
                          at: Date()))
        save(rows)
        return (repeatVisitor, sameExit)
    }

    /// Forgets one Cellu's row, for the day the Cellu is re-rolled and the old
    /// reading no longer describes it.
    static func forget(_ siloID: UUID) {
        save(load().filter { $0.siloID != siloID.uuidString })
    }

    /// Forget everything, for the day the user wants a clean count.
    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

/// Runs the check: one throwaway web view, the Cellu's own proxy and agent, the
/// app's check page, and the JSON the page posts back.
///
/// It finishes once, after both halves have landed: the page's reading, and the
/// exit address from the probe. A probe that cannot answer does not hold the
/// check open — it gives up after eight seconds and the reading stands alone.
final class CelluCheck: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    enum Phase: Equatable {
        case reading
        case done
        case failed(String)
    }

    @Published private(set) var phase: Phase = .reading
    @Published private(set) var report: CheckReport?
    @Published private(set) var repeatVisitor: VisitorLedger.Entry?
    @Published private(set) var sameExit: VisitorLedger.Entry?
    @Published private(set) var exit: ProxyRegion?
    @Published private(set) var exitMessage: String?
    /// True once the reading, the address and the ledger row are all settled.
    @Published private(set) var isSettled = false

    /// Called once, when the reading and the address are both settled.
    var onFinish: (() -> Void)?

    private let silo: Silo
    private let proxy: ProxySettings?
    private var webView: WKWebView?
    private var timeout: DispatchWorkItem?
    private var reported = false
    private var exited = false
    private var finished = false

    init(silo: Silo, proxy: ProxySettings?) {
        self.silo = silo
        self.proxy = proxy
        super.init()
    }

    func start() {
        guard webView == nil else { return }
        readExit()
        build()
    }

    /// Where this Cellu leaves from: the proxy's own address, or this phone's
    /// when it browses direct. The same probe the app uses to find a proxy's
    /// country, so the answer is measured through the same route.
    private func readExit() {
        let completion: (Result<ProxyRegion, ProxyProbeError>) -> Void = { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let region):
                self.exit = region
                self.exitMessage = nil
            case .failure(let error):
                self.exitMessage = error.message
            }
            self.exited = true
            self.settle()
        }
        if let proxy {
            ProxyProbe.detect(proxy, completion: completion)
        } else {
            ProxyProbe.detectDirect(completion: completion)
        }
        // A check is about the visitor first. The address is a bonus, and a
        // probe that hangs must not keep a shelf of Cellus waiting.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, !self.exited else { return }
            self.exitMessage = "The address did not answer in time."
            self.exited = true
            self.settle()
        }
    }

    private func build() {
        // A check leaves nothing behind: memory-only store, thrown away with the
        // view. The proxy goes on before the view is made, as WebKit requires.
        let store = WKWebsiteDataStore.nonPersistent()
        ProxyConfigurator.apply(proxy, to: store)

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let controller = WKUserContentController()
        controller.add(self, name: "celluCheck")
        // The same layer a book's pages get, so a patched canvas stays patched
        // in the reading. Without it the check would measure the engine and call
        // two different Cellus identical.
        if let script = Fingerprint.script(for: silo) {
            controller.addUserScript(WKUserScript(source: script,
                                                  injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: false))
        }
        configuration.userContentController = controller

        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        // The agent travels in the request too, so the page and the request
        // name one browser, which is what a site compares.
        view.customUserAgent = silo.reportsSpoofedUserAgent
            ? silo.userAgent
            : UserAgentPool.deviceAgent(version: ProcessInfo.processInfo.operatingSystemVersion, iPad: false)
        webView = view

        guard let url = Bundle.main.url(forResource: "self-check", withExtension: "html") else {
            phase = .failed("The check page is missing from the app.")
            reported = true
            settle()
            return
        }
        view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.phase == .reading else { return }
            self.phase = .failed("The check page did not answer in 20 seconds.")
            self.reported = true
            self.settle()
        }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: work)
    }

    /// One reading, one record. The ledger is written once both halves are in,
    /// so each check leaves exactly one row behind.
    private func settle() {
        guard reported, exited, !finished else { return }
        finished = true
        timeout?.cancel()
        timeout = nil
        if let report {
            let match = VisitorLedger.record(report, silo: silo, ip: exit?.ip)
            repeatVisitor = match.repeatVisitor
            sameExit = match.sameExit
        }
        isSettled = true
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "celluCheck")
        onFinish?()
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == "celluCheck",
              let body = message.body as? String,
              let data = body.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(CheckReport.self, from: data) else { return }
        report = decoded
        phase = .done
        reported = true
        settle()
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fail(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail(error)
    }

    private func fail(_ error: Error) {
        guard phase == .reading else { return }
        if (error as NSError).code == NSURLErrorCancelled { return }
        phase = .failed("The check page did not load: \(error.localizedDescription)")
        reported = true
        settle()
    }
}

/// Reads a whole shelf, one Cellu at a time, so the answer is about the shelf
/// and not about the Cellu the user happened to open.
///
/// One web view at a time on purpose: each check carries a proxy and a page, and
/// running them together would put several through the same store.
final class ShelfCheck: ObservableObject {
    struct Row: Identifiable {
        enum Verdict: Equatable {
            case waiting
            case checking
            case new
            case repeatVisitor(String)
            case sameAddress(String)
            case failed(String)
        }

        let id: UUID
        var name: String
        var visitorID: String?
        var verdict: Verdict
    }

    @Published private(set) var rows: [Row] = []
    @Published private(set) var finished = false
    @Published private(set) var progress = ""

    private var queue: [Silo] = []
    private var proxyFor: (Silo) -> ProxySettings? = { _ in nil }
    private var index = 0
    private var checks: [CelluCheck] = []

    var repeats: Int {
        rows.filter {
            if case .repeatVisitor = $0.verdict { return true }
            return false
        }.count
    }

    func run(_ silos: [Silo], proxyFor: @escaping (Silo) -> ProxySettings?) {
        self.proxyFor = proxyFor
        queue = silos
        rows = silos.map { Row(id: $0.id, name: $0.name, visitorID: nil, verdict: .waiting) }
        checks.removeAll()
        index = 0
        finished = silos.isEmpty
        progress = silos.isEmpty ? "" : "0 of \(silos.count)"
        next()
    }

    private func next() {
        guard index < queue.count else {
            finished = true
            progress = "\(rows.count) checked"
            return
        }
        let silo = queue[index]
        rows[index].verdict = .checking
        progress = "\(index + 1) of \(queue.count)"
        let check = CelluCheck(silo: silo, proxy: proxyFor(silo))
        checks.append(check)
        let rowAt = index
        check.onFinish = { [weak self, weak check] in
            guard let self, let check else { return }
            self.fill(rowAt: rowAt, from: check)
            self.index = rowAt + 1
            self.next()
        }
        check.start()
    }

    private func fill(rowAt: Int, from check: CelluCheck) {
        guard rows.indices.contains(rowAt) else { return }
        rows[rowAt].visitorID = check.report?.visitorId
        if case .failed(let message) = check.phase {
            rows[rowAt].verdict = .failed(message)
            return
        }
        if let repeatVisitor = check.repeatVisitor {
            rows[rowAt].verdict = .repeatVisitor(repeatVisitor.name)
        } else if let sameExit = check.sameExit, check.exit?.ip != nil {
            rows[rowAt].verdict = .sameAddress(sameExit.name)
        } else {
            rows[rowAt].verdict = .new
        }
    }
}
