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

    /// The value of one named reading, so the record can compare the parts a
    /// visitor ID does not carry on its own (build #50).
    func signal(_ key: String) -> String? {
        signals.first { $0.k == key }?.v
    }
}

/// Where every check landed, kept for the life of the install so a later check
/// can answer the only question that matters: is this Cellu a repeat?
///
/// One row per Cellu: a second check of the same Cellu replaces its row. The
/// rows live in `UserDefaults` beside the other app-level records, and deleting
/// a Cellu does not erase its row — the point of the record is to remember an
/// identity that was handed out.
enum VisitorLedger {
    /// What this reading shares with the rows already in the record. The visitor
    /// ID alone is not the whole answer (build #50): two Cellus can carry one
    /// canvas hash, one audio hash, one variant or one device ID, and a page
    /// joins them on any of them.
    struct Matches: Equatable {
        var repeatVisitor: Entry?
        var retiredVisitor: Entry?
        var sameExit: Entry?
        /// Another Cellu's exit shares this one's block or ASN without being
        /// the same address (build #79).
        var sameNetwork: NetworkMatch?
        var sameCanvas: Entry?
        var sameAudio: Entry?
        var sameVariant: Entry?
        var sameDevice: Entry?
        /// Another Cellu reports the same browser string (build #84).
        var sameUserAgent: Entry?

        /// True when nothing is shared: a new visitor on a new address. A
        /// shared network block is not here on purpose (build #79): a new
        /// identity does not change the exit network, so it cannot fix it.
        var isClean: Bool {
            repeatVisitor == nil && retiredVisitor == nil && sameExit == nil
                && sameCanvas == nil && sameAudio == nil && sameVariant == nil
                && sameDevice == nil && sameUserAgent == nil
        }

        /// The first detail a page reads that another Cellu also wears, with the
        /// Cellu that wears it, so a screen can name it.
        var firstSharedDetail: (detail: String, entry: Entry)? {
            if let entry = sameVariant { return ("variant", entry) }
            if let entry = sameCanvas { return ("canvas", entry) }
            if let entry = sameAudio { return ("audio", entry) }
            if let entry = sameDevice { return ("device ID", entry) }
            if let entry = sameUserAgent { return ("user agent", entry) }
            return nil
        }
    }

    struct Entry: Codable, Hashable {
        var siloID: String
        var name: String
        var visitorID: String
        var ip: String?
        /// The ASN of the exit address, when the probe named it (build #79).
        /// Rows written before this build have none.
        var asn: Int? = nil
        var at: Date
        /// True when the Cellu that wore this ID was given a new identity. The
        /// row stays, because an ID that was handed out once is spent: the next
        /// Cellu that lands on it must not pass as new.
        var retired: Bool? = nil
        /// Which pair of phone and canvas slot the ID was read from, so a picker
        /// can tell whether the identity it is about to hand out is one of these.
        /// Rows written before n48 have none.
        var variantID: Int? = nil
        /// The details the check page read as well as the ID (build #50): the
        /// canvas hash, the audio hash, the device ID the app printed and the
        /// phone it reported. Rows written before this build have none.
        var canvas: String? = nil
        var audio: String? = nil
        var deviceID: String? = nil
        var phone: String? = nil

        var isRetired: Bool { retired == true }
    }

    /// Another Cellu's exit that shares this one's network, with a line that
    /// names what they share: "203.0.113.0/24", "AS 64500" or both.
    struct NetworkMatch: Equatable {
        let entry: Entry
        let shared: String
    }

    private static let key = "silo.visitorLedger"

    static func load() -> [Entry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let rows = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return rows
    }

    static func save(_ rows: [Entry]) {
        guard let data = try? JSONEncoder().encode(rows) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    /// Writes this Cellu's row and returns the rows it matches: another Cellu
    /// wearing the same visitor identity, an ID this app has since retired, a
    /// Cellu that leaves from the same address without sharing the identity,
    /// and a Cellu on another address in the same /24, /64 or ASN (build #79).
    ///
    /// A retired ID answers the same as a live one: a site that saw it once
    /// counts it as the same visitor, whoever wears it now.
    static func record(_ report: CheckReport, silo: Silo, exit: ProxyRegion?) -> Matches {
        // This Cellu's own live row is replaced by the new reading; its retired
        // rows stay, because they are the record of identities it must not
        // wear again.
        let rows = load().filter { row in
            row.visitorID != "unavailable"
                && !(row.siloID == silo.id.uuidString && !row.isRetired)
        }
        // Only another Cellu's rows can be a repeat: a Cellu's own old row would
        // match every time.
        let others = rows.filter { !$0.isRetired && $0.siloID != silo.id.uuidString }
        let canvas = report.signal("Canvas")
        let audio = report.signal("Audio")
        let agent = report.signal("User agent")
        let device = silo.deviceIdentifier
        let address = ExitNetwork.normalized(exit?.ip)
        // Other Cellus whose visitor ID is new: a repeat is already named, and
        // a row the page already joins is not named twice (build #79).
        let fresh = others.filter { $0.visitorID != report.visitorId }
        let matches = Matches(
            repeatVisitor: others.first { $0.visitorID == report.visitorId },
            retiredVisitor: rows.first { $0.isRetired && $0.visitorID == report.visitorId },
            // Only another Cellu's address counts: a Cellu keeps its proxy when
            // it takes a new identity, and its own old row would match anyway.
            sameExit: address.flatMap { address in
                fresh.first { ExitNetwork.normalized($0.ip) == address }
            },
            // A different address in the same /24, /64 or ASN is still a link a
            // site can join two Cellus by (build #79).
            sameNetwork: ExitNetwork.match(exit, among: fresh),
            // The details a visitor ID does not carry (build #50).
            sameCanvas: canvas.flatMap { value in others.first { $0.canvas == value } },
            sameAudio: audio.flatMap { value in others.first { $0.audio == value } },
            sameVariant: others.first { $0.variantID == silo.variantID },
            sameDevice: others.first { $0.deviceID == device },
            // The browser string a page read, against the one another Cellu
            // reported (build #84).
            // A retired Cellu's old phone counts too (build #85): another
            // Cellu that later wears that browser string is still the same one.
            sameUserAgent: agent.flatMap { value in
                others.first { $0.phone == value }
                    ?? rows.first { $0.isRetired && $0.siloID != silo.id.uuidString && $0.phone == value }
            }
        )
        var saved = rows
        saved.append(Entry(siloID: silo.id.uuidString,
                           name: silo.name,
                           visitorID: report.visitorId,
                           ip: address,
                           asn: exit?.asn,
                           at: Date(),
                           variantID: silo.variantID,
                           canvas: canvas,
                           audio: audio,
                           deviceID: device,
                           phone: agent ?? silo.userAgent))
        save(saved)
        // The same readings go into the permanent identity record (build #123):
        // the visitor ID, canvas hash and audio hash stay with the values that
        // made that Cellu, so no newer Cellu can repeat them.
        CelluLedger.attachReading(siloID: silo.id, visitorID: report.visitorId,
                                  canvas: canvas, audio: audio)
        return matches
    }

    /// True when this identity must not be handed out again: a retired row
    /// always counts, and so does a live row worn by a Cellu other than the one
    /// asking. This is the rule every picker obeys — a Cellu that takes a new
    /// identity, a phone chosen by hand, a Cellu made from scratch.
    static func holds(variantID: Int, excluding siloID: UUID?) -> Bool {
        load().contains { row in
            guard row.variantID == variantID else { return false }
            if row.isRetired { return true }
            return row.siloID != siloID?.uuidString
        }
    }

    /// Marks every ID this Cellu wore as retired, for the day it is given a new
    /// identity. Nothing is deleted: the point of the record is that an ID
    /// handed out once can never pass as new again.
    /// Maps rows written by the old 26-slot variant scheme onto the trimmed
    /// one, once, so an identity a check saw in build 122 still blocks the same
    /// variant (build #123).
    static func migrateLegacyVariantIDs(_ transform: (Int) -> Int) {
        var rows = load()
        var changed = false
        for index in rows.indices {
            guard let old = rows[index].variantID else { continue }
            let next = transform(old)
            if next != old {
                rows[index].variantID = next
                changed = true
            }
        }
        if changed { save(rows) }
    }

    /// True when any row other than `excluding` already holds this visitor ID.
    static func holds(visitorID: String, excluding siloID: UUID?) -> Bool {
        let key = siloID?.uuidString
        return load().contains { row in
            row.visitorID == visitorID && row.siloID != key
        }
    }

    static func retire(_ siloID: UUID) {
        var rows = load()
        var changed = false
        for index in rows.indices where rows[index].siloID == siloID.uuidString && !rows[index].isRetired {
            rows[index].retired = true
            changed = true
        }
        if changed { save(rows) }
    }
}

/// Compares the zone a page read for its clock with the country the exit
/// address sits in. A clock in another country is a tell a page can set against
/// the IP it read, so both check screens name it in one line (build #75).
struct ClockExitComparison: Equatable {
    let clockZone: String
    let exit: ProxyRegion

    /// True when the clock's zone is one this exit may legitimately keep: the
    /// zone the probe named, the zone of the city it named, or the country's
    /// own zone.
    var agrees: Bool { allowed.contains(clockZone) }

    var exitLabel: String {
        exit.countryName.map { "\($0) (\(exit.countryCode))" } ?? exit.countryCode
    }

    /// One line for a screen. The mismatch names both sides, so the reader can
    /// see which clock and which country disagree.
    var summary: String {
        if agrees { return "Matches: \(clockZone) belongs to \(exitLabel)." }
        let expected = allowed.first ?? "no zone"
        return "MISMATCH: the clock says \(clockZone), the exit is \(exitLabel) — expected \(expected)."
    }

    /// The zones the exit's clock may be in. UTC is never one of them: it is
    /// the value being removed, not a country's clock.
    private var allowed: [String] {
        var zones: [String] = []
        if let zone = exit.timeZoneIdentifier, !zone.isEmpty, !ClockExitComparison.isUTC(zone) {
            zones.append(zone)
        }
        if let city = exit.city,
           let zone = RegionMap.timeZone(forCity: city, countryCode: exit.countryCode),
           !zones.contains(zone) {
            zones.append(zone)
        }
        if let region = exit.regionName,
           let zone = RegionMap.timeZone(forCity: region, countryCode: exit.countryCode),
           !zones.contains(zone) {
            zones.append(zone)
        }
        if let zone = RegionMap.persona(for: exit.countryCode)?.timeZone, !zones.contains(zone) {
            zones.append(zone)
        }
        return zones
    }

    private static func isUTC(_ zone: String) -> Bool {
        let upper = zone.uppercased()
        return upper == "UTC" || upper == "GMT" || upper == "ETC/UTC" || upper == "ETC/GMT"
    }
}

/// Compares the language a page read with the country the exit address sits
/// in. A Japanese exit with an English page is a tell a page can set against
/// the IP it read, so both check screens name it in one line (build #76).
struct LanguageExitComparison: Equatable {
    let locale: String
    let exit: ProxyRegion
    /// The language the exit country's persona speaks.
    let expected: String

    /// The language a page reports, lower-cased, without the region: "en-US"
    /// and "en_US" both give "en".
    var language: String {
        let primary = locale.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? locale
        return primary.lowercased()
    }

    /// True when the language is one this exit may legitimately speak: the
    /// country's own, or one of its other national languages.
    var agrees: Bool { allowed.contains(language) }

    var exitLabel: String {
        exit.countryName.map { "\($0) (\(exit.countryCode))" } ?? exit.countryCode
    }

    var summary: String {
        if agrees { return "Matches: \(language) belongs to \(exitLabel)." }
        return "MISMATCH: the language says \(language), the exit is \(exitLabel) — expected \(expected)."
    }

    private var allowed: [String] {
        [expected] + RegionMap.secondaryLanguages(for: exit.countryCode)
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
    @Published private(set) var matches = VisitorLedger.Matches()

    /// The three answers a screen shows first, read from the whole comparison.
    var repeatVisitor: VisitorLedger.Entry? { matches.repeatVisitor }
    var retiredVisitor: VisitorLedger.Entry? { matches.retiredVisitor }
    var sameExit: VisitorLedger.Entry? { matches.sameExit }
    var sameNetwork: VisitorLedger.NetworkMatch? { matches.sameNetwork }
    @Published private(set) var exit: ProxyRegion?
    @Published private(set) var exitMessage: String?

    /// The clock a page read against the country the exit address sits in, or
    /// nil until the reading has a zone and the exit has an address.
    var clockVsExit: ClockExitComparison? {
        guard let report, let exit,
              let zone = report.signal("Time zone"), !zone.isEmpty else { return nil }
        return ClockExitComparison(clockZone: zone, exit: exit)
    }
    /// The language a page read against the exit country, or nil when the
    /// country has no persona of its own.
    var languageVsExit: LanguageExitComparison? {
        guard let report, let exit,
              let locale = report.signal("Locale"), !locale.isEmpty,
              let expected = RegionMap.persona(for: exit.countryCode)?.language else { return nil }
        return LanguageExitComparison(locale: locale, exit: exit, expected: expected)
    }

    /// True when the clock or the language a page read does not belong to the
    /// exit country. A saved exit that no longer answers for its address shows
    /// up here first (build #76).
    var disagreesWithExit: Bool {
        clockVsExit?.agrees == false || languageVsExit?.agrees == false
    }

    /// True once the reading, the address and the ledger row are all settled.
    @Published private(set) var isSettled = false

    /// Called once, when the reading and the address are both settled.
    var onFinish: (() -> Void)?

    /// Called with the measured exit when the clock or the language disagrees
    /// with it, so the screen can save the exit that really answered (#76).
    var onDisagreement: ((ProxyRegion) -> Void)?

    /// The Cellu as the store holds it, before its persona is matched: a second
    /// pass after a disagreement is built from it again (build #77).
    private let source: Silo
    private var silo: Silo
    private var proxy: ProxySettings?
    private var directRegion: ProxyRegion?
    private var webView: WKWebView?
    private var timeout: DispatchWorkItem?
    private var reported = false
    private var exited = false
    private var finished = false
    /// At most one second pass per check, so a stubborn disagreement cannot loop.
    private var retries = 0
    /// Bumped by a second pass, so a timeout left by the first pass is ignored.
    private var pass = 0

    init(silo: Silo, proxy: ProxySettings?, directRegion: ProxyRegion? = nil) {
        // The reading is the persona the pages are built with, not the book's
        // stored values. A check run through a proxy used to report the phone's
        // own clock, which read as a mismatch against the exit (build #74).
        self.source = silo
        self.silo = silo.matched(to: proxy, directRegion: directRegion)
        self.proxy = proxy
        self.directRegion = directRegion
        super.init()
    }

    func start() {
        guard webView == nil else { return }
        readExit()
        build()
    }

    /// Runs the check once more with the exit the first pass measured, after
    /// that exit has been saved. The second pass builds its clock from the same
    /// exit it names, so a stale saved region cannot leave a MISMATCH on screen
    /// for a Cellu that was just corrected (build #77).
    private func retry(with region: ProxyRegion) {
        pass += 1
        timeout?.cancel()
        timeout = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "celluCheck")
        webView = nil
        phase = .reading
        report = nil
        matches = VisitorLedger.Matches()
        exit = nil
        exitMessage = nil
        isSettled = false
        reported = false
        exited = false
        finished = false
        if let old = proxy {
            var updated = old
            updated.region = region
            proxy = updated
            silo = source.matched(to: updated, directRegion: directRegion)
        } else {
            directRegion = region
            silo = source.matched(to: nil, directRegion: region)
        }
        readExit()
        build()
    }

    /// Where this Cellu leaves from: the proxy's own address, or this phone's
    /// when it browses direct. The same probe the app uses to find a proxy's
    /// country, so the answer is measured through the same route.
    private func readExit() {
        let current = pass
        let completion: (Result<ProxyRegion, ProxyProbeError>) -> Void = { [weak self] result in
            guard let self, self.pass == current else { return }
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
            guard let self, self.pass == current, !self.exited else { return }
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
        view.overrideUserInterfaceStyle = silo.variant % 2 == 0 ? .dark : .light
        view.navigationDelegate = self
        // The agent travels in the request too, so the page and the request
        // name one browser, which is what a site compares.
        view.customUserAgent = silo.reportsSpoofedUserAgent
            ? silo.userAgent
            : UserAgentPool.deviceAgent(version: ProcessInfo.processInfo.operatingSystemVersion, iPad: false)
        webView = view

        // The check page and its script live in their own folder, so the web
        // view can read that folder and not the whole app bundle (build 80).
        guard let url = Bundle.main.url(forResource: "self-check", withExtension: "html",
                                        subdirectory: "SelfCheck") else {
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
            matches = VisitorLedger.record(report, silo: silo, exit: exit)
        }
        if let exit, disagreesWithExit {
            onDisagreement?(exit)
            // One second pass with the exit just saved, so the reading shown is
            // built from the same exit it is compared with (build #77).
            if retries == 0 {
                retries = 1
                retry(with: exit)
                return
            }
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
            case retiredVisitor(String)
            case sameAddress(String)
            /// A new visitor on another address in the same network or ASN
            /// (build #79).
            case sameNetwork(String, String)
            /// A detail a page reads, shared with another Cellu (build #50).
            case sharedDetail(String, String)
            case failed(String)
        }

        let id: UUID
        var name: String
        var visitorID: String?
        var verdict: Verdict
        /// The clock against the exit, when both were read.
        var clock: ClockExitComparison? = nil
        /// The language against the exit, when both were read (build #76).
        var language: LanguageExitComparison? = nil
    }

    @Published private(set) var rows: [Row] = []
    @Published private(set) var finished = false
    @Published private(set) var progress = ""

    private var queue: [Silo] = []
    private var proxyFor: (Silo) -> ProxySettings? = { _ in nil }
    /// Where this phone's own connection exits, for the books without a proxy.
    private var directRegion: ProxyRegion? = nil
    /// Saves an exit a check measured when it disagrees with its page (#76).
    private var adopt: ((Silo, ProxyRegion) -> Void)? = nil
    private var index = 0
    private var checks: [CelluCheck] = []

    var repeats: Int {
        rows.filter {
            if case .repeatVisitor = $0.verdict { return true }
            if case .retiredVisitor = $0.verdict { return true }
            if case .sharedDetail = $0.verdict { return true }
            return false
        }.count
    }

    func run(_ silos: [Silo],
             proxyFor: @escaping (Silo) -> ProxySettings?,
             directRegion: ProxyRegion? = nil,
             adopt: ((Silo, ProxyRegion) -> Void)? = nil) {
        self.proxyFor = proxyFor
        self.directRegion = directRegion
        self.adopt = adopt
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
        let check = CelluCheck(silo: silo, proxy: proxyFor(silo), directRegion: directRegion)
        checks.append(check)
        let rowAt = index
        check.onDisagreement = { [weak self] region in
            guard let self else { return }
            // A direct Cellu reads the rest of the shelf with the new country.
            if self.proxyFor(silo) == nil { self.directRegion = region }
            self.adopt?(silo, region)
        }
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
        rows[rowAt].clock = check.clockVsExit
        rows[rowAt].language = check.languageVsExit
        if case .failed(let message) = check.phase {
            rows[rowAt].verdict = .failed(message)
            return
        }
        if let repeatVisitor = check.repeatVisitor {
            rows[rowAt].verdict = .repeatVisitor(repeatVisitor.name)
        } else if let retired = check.retiredVisitor {
            rows[rowAt].verdict = .retiredVisitor(retired.name)
        } else if let shared = check.matches.firstSharedDetail {
            rows[rowAt].verdict = .sharedDetail(shared.detail, shared.entry.name)
        } else if let sameExit = check.sameExit, check.exit?.ip != nil {
            rows[rowAt].verdict = .sameAddress(sameExit.name)
        } else if let network = check.sameNetwork {
            rows[rowAt].verdict = .sameNetwork(network.entry.name, network.shared)
        } else {
            rows[rowAt].verdict = .new
        }
    }
}
