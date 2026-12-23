import Foundation

/// The Trustpilot block of one Cellu: only the Trustpilot fingerprint data —
/// what names the business on Trustpilot and the scores it shows. The raw
/// HTML, the page data, the review list and the unnamed extra fields are not
/// kept: nothing that does not identify the profile is stored.
struct TrustpilotDetails: Codable, Hashable {
    enum State: String, Codable { case found, notFound, failed }

    var state: State = .failed
    var domain: String = ""
    var readAt: Date = Date()
    /// Why the read failed, or what the page said when it has no profile.
    var message: String? = nil
    var score: TrustpilotScore? = nil
    var profile: TrustpilotProfile? = nil

    /// The Trustpilot fingerprint: the profile's identity on one line, so the
    /// permanent record can hold it and compare it with another Cellu.
    var fingerprint: String {
        guard let profile else { return "" }
        let parts = [profile.websiteURL ?? "", profile.identifyingName ?? "", profile.displayName ?? ""]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? "" : domain.lowercased() + "|" + parts.joined(separator: "|")
    }
}

/// Every score the page gives: the trust score the header shows, the star
/// value, the counts, and the star-by-star distribution when the page has it.
struct TrustpilotScore: Codable, Hashable {
    var trustScore: Double? = nil
    var stars: Double? = nil
    var ratingValue: Double? = nil
    var numberOfReviews: Int? = nil
    var reviewCount: Int? = nil
    var bestRating: Double? = nil
    var worstRating: Double? = nil
    /// Star -> number of reviews, keys "1" to "5".
    var distribution: [String: Int] = [:]
}

/// The profile's own identity: the names, the site and the Trustpilot marks.
struct TrustpilotProfile: Codable, Hashable {
    var displayName: String? = nil
    var identifyingName: String? = nil
    var websiteURL: String? = nil
    var isClaimed: Bool? = nil
    var isVerified: Bool? = nil
    var categories: [String] = []
}

/// Reads the public Trustpilot page: its JSON-LD score block and its own page
/// data, and keeps only the Trustpilot fingerprint data it finds there.
enum TrustpilotParser {
    /// The host the Trustpilot page is read for: the Cellu's home page domain.
    static func domain(from homeURL: String) -> String {
        let trimmed = homeURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let candidate = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard var host = URL(string: candidate)?.host?.lowercased() else { return "" }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        guard host.contains("."), !host.contains(" "), !host.isEmpty else { return "" }
        return host
    }

    /// The public page for a domain, in every language Trustpilot shows.
    static func address(for domain: String) -> URL? {
        guard !domain.isEmpty else { return nil }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "www.trustpilot.com"
        parts.path = "/review/" + domain
        parts.queryItems = [URLQueryItem(name: "languages", value: "all")]
        return parts.url
    }

    static func parse(html: String, domain: String, status: Int) -> TrustpilotDetails {
        var details = TrustpilotDetails(state: .failed, domain: domain, readAt: Date())

        let pageData = firstMatch("<script[^>]*\\bid=[\"']__NEXT_DATA__[\"'][^>]*>([\\s\\S]*?)</script>", in: html)
        let structuredBlocks = allMatches("<script[^>]*\\btype=[\"']application/ld\\+json[\"'][^>]*>([\\s\\S]*?)</script>", in: html)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if status == 404 {
            details.state = .notFound
            details.message = "Trustpilot has no profile for \(domain)."
            return details
        }
        if status == 403 {
            details.state = .failed
            details.message = "Trustpilot refused the request (HTTP 403)."
            return details
        }
        guard status == 200 else {
            details.state = .failed
            details.message = status == 0 ? "Trustpilot did not answer." : "Trustpilot answered HTTP \(status)."
            return details
        }
        // The page's own browser check is not the page: it carries no data.
        if html.contains("Verifying Connection") || html.contains("aws-waf") {
            details.state = .failed
            details.message = "Trustpilot asked for a browser check instead of the page."
            return details
        }

        var page: [String: Any] = [:]
        if let pageData, let data = pageData.data(using: .utf8),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            page = (root["props"] as? [String: Any])?["pageProps"] as? [String: Any] ?? [:]
        }

        var unit = page["businessUnit"] as? [String: Any]
        if unit == nil {
            unit = firstDictionary(in: page) { dict in
                dict["trustScore"] != nil && dict["numberOfReviews"] != nil
            }
        }

        var structured: [[String: Any]] = []
        for block in structuredBlocks {
            if let data = block.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data),
               let dict = object as? [String: Any] {
                if let graph = dict["@graph"] as? [[String: Any]] {
                    structured.append(contentsOf: graph)
                } else {
                    structured.append(dict)
                }
            }
        }
        let aggregate = structured.compactMap { $0["aggregateRating"] as? [String: Any] }.first

        var score = TrustpilotScore()
        if let unit {
            score.trustScore = double(unit["trustScore"])
            score.stars = double(unit["stars"])
            score.numberOfReviews = int(unit["numberOfReviews"])
            score.distribution = distribution(in: unit)
            if score.distribution.isEmpty {
                score.distribution = distribution(in: page)
            }
        }
        if let aggregate {
            score.ratingValue = double(aggregate["ratingValue"])
            score.reviewCount = int(aggregate["reviewCount"]) ?? int(aggregate["ratingCount"])
            score.bestRating = double(aggregate["bestRating"])
            score.worstRating = double(aggregate["worstRating"])
        }
        let hasScore = score.trustScore != nil || score.ratingValue != nil || score.stars != nil
            || score.numberOfReviews != nil || score.reviewCount != nil || !score.distribution.isEmpty
        if hasScore { details.score = score }

        if let unit { details.profile = profile(from: unit) }

        if hasScore || details.profile != nil {
            details.state = .found
        } else {
            details.state = .failed
            details.message = "The Trustpilot page had no fingerprint data. Trustpilot may have changed the page."
        }
        return details
    }

    // MARK: - Profile and score

    private static func profile(from unit: [String: Any]) -> TrustpilotProfile {
        var profile = TrustpilotProfile()
        profile.displayName = string(unit["displayName"])
        profile.identifyingName = string(unit["identifyingName"])
        profile.websiteURL = string(unit["websiteUrl"]) ?? string(unit["websiteURL"])
        let labels = unit["labels"] as? [String: Any] ?? [:]
        let verification = labels["verification"] as? [String: Any] ?? [:]
        profile.isClaimed = bool(unit["isClaimed"])
        profile.isVerified = bool(unit["isVerified"]) ?? bool(verification["isVerified"])
        profile.categories = categoryNames(unit["categories"])
        return profile
    }

    private static func categoryNames(_ value: Any?) -> [String] {
        guard let value else { return [] }
        guard let array = value as? [Any] else {
            return string(value).map { [$0] } ?? []
        }
        var names: [String] = []
        for item in array {
            if let name = string(item) {
                names.append(name)
            } else if let dict = item as? [String: Any],
                      let name = string(dict["categoryName"]) ?? string(dict["name"]) {
                names.append(name)
            }
        }
        return names
    }

    /// A star-by-star count the page may carry under any name that says so.
    private static func distribution(in value: Any) -> [String: Int] {
        if let dict = value as? [String: Any] {
            for key in dict.keys.sorted() {
                let lowered = key.lowercased()
                if lowered.contains("distribution") || lowered.contains("ratingcount") || lowered.contains("starcount") {
                    let parsed = starCounts(dict[key])
                    if !parsed.isEmpty { return parsed }
                }
            }
            for key in dict.keys.sorted() {
                guard let child = dict[key] else { continue }
                let parsed = distribution(in: child)
                if !parsed.isEmpty { return parsed }
            }
        } else if let array = value as? [Any] {
            for child in array {
                let parsed = distribution(in: child)
                if !parsed.isEmpty { return parsed }
            }
        }
        return [:]
    }

    private static func starCounts(_ value: Any?) -> [String: Int] {
        guard let value else { return [:] }
        if let dict = value as? [String: Any] {
            var counts: [String: Int] = [:]
            for (key, child) in dict {
                let cleaned = key.lowercased()
                    .replacingOccurrences(of: "star", with: "")
                    .replacingOccurrences(of: "s", with: "")
                    .trimmingCharacters(in: .whitespaces)
                guard let star = Int(cleaned), (1...5).contains(star) else { continue }
                if let count = int(child) {
                    counts[String(star)] = count
                } else if let nested = child as? [String: Any],
                          let count = int(nested["count"]) ?? int(nested["numberOfReviews"]) {
                    counts[String(star)] = count
                }
            }
            return counts
        }
        if let array = value as? [[String: Any]] {
            var counts: [String: Int] = [:]
            for item in array {
                guard let star = int(item["stars"]) ?? int(item["rating"]) ?? int(item["star"]),
                      (1...5).contains(star),
                      let count = int(item["count"]) ?? int(item["numberOfReviews"]) else { continue }
                counts[String(star)] = count
            }
            return counts
        }
        return [:]
    }

    // MARK: - Reading JSON

    private static func firstDictionary(in value: Any, where test: ([String: Any]) -> Bool) -> [String: Any]? {
        if let dict = value as? [String: Any] {
            if test(dict) { return dict }
            for key in dict.keys.sorted() {
                if let child = dict[key], let found = firstDictionary(in: child, where: test) {
                    return found
                }
            }
        } else if let array = value as? [Any] {
            for child in array {
                if let found = firstDictionary(in: child, where: test) { return found }
            }
        }
        return nil
    }

    private static func string(_ any: Any?) -> String? {
        guard let any, !(any is NSNull) else { return nil }
        if let text = any as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let number = any as? NSNumber {
            if isBoolean(number) { return number.boolValue ? "true" : "false" }
            return number.stringValue
        }
        return nil
    }

    private static func int(_ any: Any?) -> Int? {
        if let value = any as? NSNumber {
            if isBoolean(value) { return nil }
            return value.intValue
        }
        if let text = any as? String { return Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func double(_ any: Any?) -> Double? {
        if let value = any as? NSNumber {
            if isBoolean(value) { return nil }
            return value.doubleValue
        }
        if let text = any as? String { return Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func bool(_ any: Any?) -> Bool? {
        if let value = any as? NSNumber {
            if isBoolean(value) { return value.boolValue }
            return nil
        }
        if let text = any as? String {
            switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "yes": return true
            case "false", "no": return false
            default: return nil
            }
        }
        return nil
    }

    private static func isBoolean(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    // MARK: - Page scanning

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        allMatches(pattern, in: text).first
    }

    private static func allMatches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }
        let source = text as NSString
        let range = NSRange(location: 0, length: source.length)
        return regex.matches(in: text, options: [], range: range).compactMap { match in
            guard match.numberOfRanges > 1 else { return nil }
            return source.substring(with: match.range(at: 1))
        }
    }
}
