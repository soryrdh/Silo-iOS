import Foundation

/// Builds the WebKit content rule list for a silo: tracker blocking, ping
/// blocking and the Accept-Language header rewrite that makes the silo's
/// locale believable to servers.
enum RuleBuilder {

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

    static func identifier(for silo: Silo) -> String {
        // The locale is part of the key so changing it recompiles the rules
        // that rewrite Accept-Language.
        let localeHash = silo.acceptLanguage.unicodeScalars.reduce(0) { partial, scalar in
            (partial &* 31 &+ Int(scalar.value)) % 1000000
        }
        return "silo-\(silo.storageID.uuidString)-\(silo.blockTrackers ? 1 : 0)\(silo.disablePing ? 1 : 0)-\(localeHash)\(silo.compatibilityMode ? "c" : "n")"
    }

    static func encodedRules(for silo: Silo) -> String? {
        var rules: [[String: Any]] = []

        // A challenge page can fail to finish when its own scripts are blocked,
        // so compatibility mode keeps only the header rewrite.
        if !silo.compatibilityMode {
            if silo.blockTrackers {
                for domain in trackerDomains {
                    let pattern = escaped(domain)
                    rules.append([
                        "trigger": [
                            "url-filter": "https?://([^/]*\\.)?\(pattern)/",
                            "resource-type": ["script", "image", "style-sheet", "font", "raw", "svg-document", "media", "popup"]
                        ],
                        "action": ["type": "block"]
                    ])
                }
            }

            if silo.disablePing {
                rules.append([
                    "trigger": ["url-filter": ".*", "resource-type": ["ping"]],
                    "action": ["type": "block"]
                ])
            }
        }

        // The silo's language is part of its identity, so the phone's own
        // Accept-Language is never allowed through.
        rules.append([
            "trigger": ["url-filter": ".*"],
            "action": [
                "type": "modify-headers",
                "priority": 0,
                "request-headers": [
                    ["operation": "set", "header": "accept-language", "value": silo.acceptLanguage]
                ]
            ]
        ])

        guard !rules.isEmpty else { return nil }
        guard let data = try? JSONSerialization.data(withJSONObject: rules, options: []),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return json
    }

    private static func escaped(_ domain: String) -> String {
        domain
            .replacingOccurrences(of: ".", with: "\\.")
            .replacingOccurrences(of: "/", with: "\\/")
    }
}
