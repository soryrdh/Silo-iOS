import Foundation

/// Builds the WebKit content rule lists for a silo: the bundled EasyList subset,
/// the hand-picked tracker list, ping blocking and the Accept-Language header
/// rewrite that makes the silo's locale believable to servers.
///
/// WebKit compiles a rule list in one piece and degrades past a few tens of
/// thousands of rules, so EasyList is split into several lists that stack on the
/// same web view. A list that fails to compile is simply not added: the curated
/// rules and the header rewrite keep working on their own.
enum RuleBuilder {

    struct RuleSet {
        let identifier: String
        let encoded: String
    }

    /// Rules per compiled list. Bigger lists block more per compile but cost more
    /// memory and make the first load of a silo slower.
    private static let chunkSize = 10_000

    /// Resource types a page can load from another origin. `document` is absent on
    /// purpose: a silo must always be able to navigate somewhere.
    private static let allTypes = ["script", "image", "style-sheet", "font", "raw",
                                   "svg-document", "media", "popup"]

    /// The rules that were here before EasyList was added. They stay because they
    /// describe Silo's own intent, and because the list is short enough to read.
    static let trackerDomains: [String] = [
        "doubleclick.net",
        "googlesyndication.com",
        "googleadservices.com",
        "google-analytics.com",
        "analytics.google.com",
        "adservice.google.com",
        "scorecardresearch.com",
        "quantserve.com",
        "criteo.com",
        "criteo.net",
        "taboola.com",
        "outbrain.com",
        "adnxs.com",
        "adsrvr.org",
        "rubiconproject.com",
        "pubmatic.com",
        "openx.net",
        "casalemedia.com",
        "smartadserver.com",
        "3lift.com",
        "indexww.com",
        "sharethrough.com",
        "teads.tv",
        "moatads.com",
        "amazon-adsystem.com",
        "ads.linkedin.com",
        "ads.twitter.com",
        "analytics.twitter.com",
        "connect.facebook.net",
        "facebook.com/tr",
        "hotjar.com",
        "fullstory.com",
        "mixpanel.com",
        "segment.io",
        "segment.com",
        "amplitude.com",
        "heap.io",
        "mouseflow.com",
        "clarity.ms",
        "yandex.ru/metrika",
        "mc.yandex.ru",
        "matomo.cloud",
        "statcounter.com",
        "newrelic.com",
        "bugsnag.com",
        "sentry-cdn.com",
        "branch.io",
        "appsflyer.com",
        "adjust.com"
    ]

    /// Domains that browser checks and human-verification widgets load from
    /// (build #112). The bundled list blocks some of them as trackers
    /// (datadome.co, perimeterx.net, hcaptcha.com, fingerprint.com), which left
    /// a page's own check without its script and failed it. A check is never
    /// blocked: these domains and their subdomains are left out of the rules.
    static let checkVendorDomains: [String] = [
        "datadome.co",
        "captcha-delivery.com",
        "perimeterx.net",
        "px-cdn.net",
        "px-cloud.net",
        "hcaptcha.com",
        "recaptcha.net",
        "arkoselabs.com",
        "funcaptcha.com",
        "geetest.com",
        "fingerprint.com",
        "fingerprintjs.com",
        "challenges.cloudflare.com"
    ]

    /// True when a rule target is a check vendor or a subdomain of one.
    static func isCheckVendor(_ domain: String) -> Bool {
        let lower = domain.lowercased()
        return checkVendorDomains.contains { lower == $0 || lower.hasSuffix("." + $0) }
    }

    // MARK: - Rule sets

    static func ruleSets(for silo: Silo) -> [RuleSet] {
        let base = identifier(for: silo)
        var sets: [RuleSet] = []
        var core: [[String: Any]] = []

        // A challenge page can fail to finish when its own scripts are blocked,
        // so compatibility mode keeps only the header rewrite.
        if !silo.compatibilityMode {
            if silo.blockTrackers {
                for domain in trackerDomains where !isCheckVendor(domain) {
                    core.append(blockRule(domain: domain, types: allTypes))
                }
            }
            if silo.disablePing {
                core.append([
                    "trigger": ["url-filter": ".*", "resource-type": ["ping"]],
                    "action": ["type": "block"]
                ])
            }
        }

        // The silo's language is part of its identity, so the phone's own
        // Accept-Language is never allowed through.
        core.append(acceptLanguageRule(for: silo))
        if let json = encode(core) {
            sets.append(RuleSet(identifier: base + "-core", encoded: json))
        }

        guard !silo.compatibilityMode, silo.blockTrackers else { return sets }

        let list = easyList
        guard !list.rules.isEmpty else { return sets }
        var start = 0
        var chunk = 0
        while start < list.rules.count {
            let end = min(start + chunkSize, list.rules.count)
            if let json = encode(Array(list.rules[start..<end])) {
                sets.append(RuleSet(identifier: base + "-e\(chunk)-" + list.version, encoded: json))
            }
            start = end
            chunk += 1
        }
        return sets
    }

    /// The header rewrite on its own. This is what a plain web view gets while
    /// a site verifies the browser: nothing is blocked, and the request still
    /// carries the silo's language, so the page and its headers agree.
    static func plainRuleSets(for silo: Silo) -> [RuleSet] {
        let core: [[String: Any]] = [acceptLanguageRule(for: silo)]
        guard let json = encode(core) else { return [] }
        return [RuleSet(identifier: identifier(for: silo) + "-plain", encoded: json)]
    }

    static func identifier(for silo: Silo) -> String {
        // The locale is part of the key so changing it recompiles the rules
        // that rewrite Accept-Language. The store's UUID is hashed rather than
        // written out (build 80): WebKit keeps the identifier on disk, and the
        // raw UUID has no reason to sit there in plain text.
        let localeHash = silo.acceptLanguage.unicodeScalars.reduce(0) { partial, scalar in
            (partial &* 31 &+ Int(scalar.value)) % 1000000
        }
        let key = "\(silo.storageID.uuidString)-\(silo.blockTrackers ? 1 : 0)\(silo.disablePing ? 1 : 0)-\(localeHash)\(silo.compatibilityMode ? "c" : "n")"
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return "silo-" + String(hash, radix: 16)
    }

    // MARK: - EasyList

    /// Parsed once per process: the file holds ~49k domains, which expand to as
    /// many rules. Parsing happens off the main thread the first time it is used.
    private static let easyList: (version: String, rules: [[String: Any]]) = loadEasyList()

    private static func loadEasyList() -> (version: String, rules: [[String: Any]]) {
        guard let url = Bundle.main.url(forResource: "easylist-rules", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return ("0", [])
        }
        var version = "0"
        var rules: [[String: Any]] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("!version") {
                version = line.split(separator: " ", maxSplits: 1).last.map(String.init) ?? "0"
                continue
            }
            if line.hasPrefix("!") || line.hasPrefix("#") { continue }
            guard let bar = line.firstIndex(of: "|") else { continue }
            let key = String(line[line.startIndex..<bar])
            let types = resourceTypes(forKey: key)
            for domain in line[line.index(after: bar)...].split(separator: " ") {
                // A check vendor is never blocked, even when the list carries it.
                if isCheckVendor(String(domain)) { continue }
                rules.append(blockRule(domain: String(domain), types: types))
            }
        }
        return (version, rules)
    }

    private static func resourceTypes(forKey key: String) -> [String] {
        if key == "*" { return allTypes }
        var types: [String] = []
        for character in key {
            switch character {
            case "s": types.append("script")
            case "i": types.append("image")
            case "c": types.append("style-sheet")
            case "m": types.append("media")
            case "p": types.append("popup")
            case "f": types.append("font")
            case "r": types.append("raw")
            default: break
            }
        }
        return types.isEmpty ? allTypes : types
    }

    // MARK: - Rules

    private static func blockRule(domain: String, types: [String]) -> [String: Any] {
        [
            "trigger": [
                "url-filter": "https?://([^/]*\\.)?\(escaped(domain))/",
                "resource-type": types
            ],
            "action": ["type": "block"]
        ]
    }

    private static func acceptLanguageRule(for silo: Silo) -> [String: Any] {
        [
            "trigger": ["url-filter": ".*"],
            "action": [
                "type": "modify-headers",
                "priority": 0,
                "request-headers": [
                    ["operation": "set", "header": "accept-language", "value": silo.acceptLanguage]
                ]
            ]
        ]
    }

    private static func encode(_ rules: [[String: Any]]) -> String? {
        guard !rules.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: rules),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return json
    }

    private static func escaped(_ domain: String) -> String {
        domain
            .replacingOccurrences(of: ".", with: "\\.")
            .replacingOccurrences(of: "/", with: "\\/")
    }
}