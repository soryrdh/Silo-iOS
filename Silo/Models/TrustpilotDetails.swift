import Foundation

/// The Trustpilot block of one Cellu: only the Trustpilot fingerprint — the
/// visitor ID the bundled FingerprintJS agent reads on the Trustpilot page,
/// with its confidence. The business scores, the profile names, the review
/// list and the page itself are not kept: none of them says how Trustpilot's
/// protection sees this Cellu.
struct TrustpilotDetails: Codable, Hashable {
    enum State: String, Codable { case found, notFound, failed }

    var state: State = .failed
    var domain: String = ""
    var readAt: Date = Date()
    /// Why the read failed, or what the page said when no fingerprint came.
    var message: String? = nil
    /// The visitor ID of the FingerprintJS agent run on the Trustpilot page.
    var visitorId: String? = nil
    /// The agent's confidence score for that visitor ID, 0 to 1.
    var confidence: Double? = nil

    /// The Trustpilot fingerprint as one string, so the permanent record can
    /// hold it beside the Cellu fingerprint and compare it with another Cellu.
    var fingerprint: String {
        (visitorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Finds the public Trustpilot address for a Cellu's home domain.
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
}
