import Foundation
import Network
import WebKit

/// Turns a `ProxySettings` into the WebKit proxy configuration for one silo's
/// data store. An empty array is WebKit's "no override" value, which means the
/// WKWebView uses the device's own connection.
enum ProxyConfigurator {

    static func configurations(for proxy: ProxySettings?) -> [ProxyConfiguration] {
        guard let proxy, proxy.isUsable,
              let port = NWEndpoint.Port(rawValue: UInt16(clamping: proxy.port)) else {
            return []
        }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(proxy.trimmedHost), port: port)
        var configuration: ProxyConfiguration
        switch proxy.kind {
        case .socks5:
            configuration = ProxyConfiguration(socksv5Proxy: endpoint)
        case .http:
            configuration = ProxyConfiguration(httpCONNECTProxy: endpoint, tlsOptions: nil)
        }
        // Handed over up front, so a proxy that asks for a sign-in answers the
        // challenge itself instead of stopping the page on a system alert.
        if proxy.needsAuthentication {
            configuration.applyCredential(username: proxy.trimmedUsername,
                                           password: proxy.password ?? "")
        }
        return [configuration]
    }

    /// Applies the proxy before the first page load, as WebKit requires.
    ///
    /// WebKit takes the configuration on the main thread. An off-main call used
    /// to return silently, leaving the store with no override and the traffic on
    /// the device's own connection while the book believed it was proxied: it is
    /// now a debug failure that still applies the proxy, on the main queue, so
    /// no path can quietly browse direct.
    static func apply(_ proxy: ProxySettings?, to store: WKWebsiteDataStore) {
        let configurations = configurations(for: proxy)
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                store.proxyConfigurations = configurations
            }
            return
        }
        assertionFailure("ProxyConfigurator.apply must run on the main thread")
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                store.proxyConfigurations = configurations
            }
        }
    }

    /// A proxy that leads nowhere, for a minimized Cellu (build #86). The
    /// Cellu's store gets this instead of its real proxy while the Cellu is
    /// frozen, so any request that still tries to leave dies at once on the
    /// closed local port instead of reaching the site. Failover is off, so
    /// WebKit never falls back to the device's own connection.
    static var blocked: [ProxyConfiguration] {
        let port = NWEndpoint.Port(rawValue: 9)!
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host("127.0.0.1"), port: port)
        var configuration = ProxyConfiguration(httpCONNECTProxy: endpoint, tlsOptions: nil)
        configuration.allowFailover = false
        return [configuration]
    }

    /// Puts the dead proxy on a store while its Cellu is minimized.
    static func block(_ store: WKWebsiteDataStore) {
        let apply = {
            MainActor.assumeIsolated {
                store.proxyConfigurations = blocked
            }
        }
        if Thread.isMainThread {
            apply()
            return
        }
        DispatchQueue.main.async(execute: apply)
    }
}

/// Loads a small IP-echo page through a candidate proxy to learn where it
/// exits. Runs in a throwaway data store so probe cookies never touch a silo.
struct ProxyProbeError: Error {
    let message: String
}

enum ProxyProbe {
    /// The account server this build is set to. It answers `/v1/ip` with the
    /// caller's own address and country, in the shape the probe parses.
    static var ownServer: String { SyncEngine.suggestedServer }

    private static var sessions: [UUID: ProxyProbeSession] = [:]

    static func detect(_ proxy: ProxySettings, completion: @escaping (Result<ProxyRegion, ProxyProbeError>) -> Void) {
        run(proxy: proxy, completion: completion)
    }

    /// Where this device's own connection exits, for silos without a proxy.
    /// Uses the same throwaway store as a proxy probe, so no silo sees it.
    static func detectDirect(completion: @escaping (Result<ProxyRegion, ProxyProbeError>) -> Void) {
        run(proxy: nil, completion: completion)
    }

    private static func run(proxy: ProxySettings?,
                            completion: @escaping (Result<ProxyRegion, ProxyProbeError>) -> Void) {
        // Keyed by a fresh id: the completion no longer captures the session, so
        // the session can be freed as soon as the probe settles (build 82).
        let id = UUID()
        let session = ProxyProbeSession(proxy: proxy) { result in
            sessions.removeValue(forKey: id)
            completion(result)
        }
        sessions[id] = session
        session.start()
    }
}

final class ProxyProbeSession: NSObject, WKNavigationDelegate {
    private let proxy: ProxySettings?
    private let store: WKWebsiteDataStore
    private let webView: WKWebView
    private let completion: (Result<ProxyRegion, ProxyProbeError>) -> Void
    private let endpoints: [URL]
    private var index = 0
    private var finished = false
    private var timeout: DispatchWorkItem?

    init(proxy: ProxySettings?, completion: @escaping (Result<ProxyRegion, ProxyProbeError>) -> Void) {
        self.proxy = proxy
        self.completion = completion
        // This account's own server is the only endpoint (builds #52, #78): the
        // exit is read from the same Worker the shelf is synced with, so a
        // Cellu's address is never shown to a third party just to learn its
        // country. A failed probe keeps the exit unknown and the page held.
        self.endpoints = [
            URL(string: ProxyProbe.ownServer + "/v1/ip")
        ].compactMap { $0 }

        // A probe gets a memory-only store: it is thrown away with the web
        // view that made it, so nothing has to be deleted later and no silo
        // ever sees the probe's cookies. Deleting a store while a web view
        // still holds it is what used to take the app down.
        let probeStore = WKWebsiteDataStore.nonPersistent()
        // The proxy goes on before the web view is made: WebKit reads the
        // store's configuration when the view is created, so applying it
        // afterwards let the probe's first — and here only — request leave over
        // the device's own connection and name the phone's real country.
        if let proxy {
            ProxyConfigurator.apply(proxy, to: probeStore)
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = probeStore
        store = probeStore
        webView = WKWebView(frame: .zero, configuration: configuration)

        super.init()
        webView.navigationDelegate = self
    }

    /// What the probe says when its request does not complete: a proxy probe
    /// blames the proxy, a direct probe blames the connection (build 82).
    private var noAnswerMessage: String {
        proxy != nil
            ? "The proxy did not answer. Check the host, port and protocol."
            : "The connection did not answer. Check your internet connection and try again."
    }

    /// What the probe says when the server answers but the page is not a place.
    private var badAnswerMessage: String {
        proxy != nil
            ? "The proxy answered, but not with a location."
            : "The server answered, but not with a location."
    }

    func start() {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.finish(.failure(ProxyProbeError(message: self.noAnswerMessage)))
        }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: work)
        loadNext()
    }

    private func loadNext() {
        guard index < endpoints.count else {
            finish(.failure(ProxyProbeError(message: badAnswerMessage)))
            return
        }
        let url = endpoints[index]
        index += 1
        webView.load(URLRequest(url: url))
    }

    private func finish(_ result: Result<ProxyRegion, ProxyProbeError>) {
        guard !finished else { return }
        finished = true
        timeout?.cancel()
        timeout = nil
        webView.stopLoading()
        webView.navigationDelegate = nil
        completion(result)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript("document.body ? document.body.innerText : ''") { [weak self] value, _ in
            guard let self, !self.finished else { return }
            if let text = value as? String, let region = ProxyProbeSession.parse(text) {
                self.finish(.success(region))
            } else {
                self.loadNext()
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard !finished else { return }
        finish(.failure(ProxyProbeError(message: noAnswerMessage)))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard !finished else { return }
        if (error as NSError).code == NSURLErrorCancelled { return }
        finish(.failure(ProxyProbeError(message: noAnswerMessage)))
    }

    static func parse(_ text: String) -> ProxyRegion? {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        guard let code = object["country_code"] as? String, code.count == 2 else { return nil }

        var name = (object["country_name"] as? String) ?? (object["country"] as? String)
        if let candidate = name, candidate.count == 2 { name = nil }

        var zone: String?
        if let dictionary = object["timezone"] as? [String: Any] {
            zone = dictionary["id"] as? String
        } else if let string = object["timezone"] as? String {
            zone = string
        }

        // The own server answers with the address as "ip", and with the
        // network it belongs to as "asn" (build #79). The address is kept in
        // one plain form, so the same machine seen as IPv4 and as an
        // IPv4-mapped IPv6 address still compares equal.
        let address = ExitNetwork.normalized(object["ip"] as? String)

        var asn: Int?
        if let number = object["asn"] as? Int {
            asn = number
        } else if let number = object["asn"] as? NSNumber {
            asn = number.intValue
        } else if let text = object["asn"] as? String {
            asn = Int(text.uppercased().replacingOccurrences(of: "AS", with: "")
                .trimmingCharacters(in: .whitespaces))
        }

        // This account's own server names the town the address sits in as
        // "city" and its state as "region". The Cellu's clock follows the
        // probe's own IANA zone first, then these names (builds #62, #123).
        var town = (object["city"] as? String)?.trimmingCharacters(in: .whitespaces)
        if town?.isEmpty == true { town = nil }
        var subdivision = (object["region"] as? String)?.trimmingCharacters(in: .whitespaces)
        if subdivision?.isEmpty == true { subdivision = nil }
        // Only an IANA zone the system knows is kept: "UTC" or "GMT" is the
        // value being removed, not the clock of an IP location.
        if let candidate = zone {
            let lowered = candidate.lowercased()
            if lowered == "utc" || lowered == "gmt" || lowered == "etc/utc" || lowered == "etc/gmt"
                || TimeZone(identifier: candidate) == nil {
                zone = nil
            }
        }

        return ProxyRegion(countryCode: code.uppercased(), countryName: name,
                           timeZoneIdentifier: zone, city: town, regionName: subdivision,
                           ip: address, asn: asn)
    }
}
