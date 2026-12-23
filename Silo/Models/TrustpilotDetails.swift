import Foundation

/// The Trustpilot block of one Cellu: the Trustpilot fingerprint — the visitor
/// ID that Trustpilot's own Fingerprint Pro check keeps in
/// sessionStorage["TP.fp"] on the Trustpilot page, with all the values of that
/// result. When the page kept none, the visitor ID of the bundled FingerprintJS
/// agent read on that page is used instead. The business scores, the profile
/// names, the review list and the page itself are not kept: none of them says
/// how Trustpilot's protection sees this Cellu.
struct TrustpilotDetails: Codable, Hashable {
    enum State: String, Codable { case found, notFound, failed }

    var state: State = .failed
    var domain: String = ""
    var readAt: Date = Date()
    /// Why the read failed, or what the page said when no fingerprint came.
    var message: String? = nil
    /// The visitor ID of Trustpilot's own Fingerprint Pro result
    /// (sessionStorage["TP.fp"]), or of the bundled agent when the page had none.
    var visitorId: String? = nil
    /// The confidence score for that visitor ID, 0 to 1.
    var confidence: Double? = nil
    /// The rest of the values of Trustpilot's Fingerprint Pro result (TP.fp).
    /// Optional so blocks written by earlier builds still decode.
    var visitorFound: Bool? = nil
    var requestId: String? = nil
    var confidenceRevision: String? = nil
    var agentVersion: String? = nil
    /// Where the visitor ID came from: "TP.fp" (Trustpilot's own check) or
    /// "agent" (the bundled agent read it as the fallback).
    var source: String? = nil

    /// The Trustpilot fingerprint as one string, so the permanent record can
    /// hold it beside the Cellu fingerprint and compare it with another Cellu.
    var fingerprint: String {
        (visitorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Reads all the values Trustpilot's own Fingerprint Pro result keeps in
    /// sessionStorage["TP.fp"]. Nil when the text has no visitor ID.
    static func fromTPfp(_ raw: String, domain: String) -> TrustpilotDetails? {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any] else { return nil }
        let visitorId = (root["visitorId"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !visitorId.isEmpty else { return nil }
        var details = TrustpilotDetails(state: .found, domain: domain, readAt: Date())
        details.visitorId = visitorId
        if let confidence = root["confidence"] as? [String: Any] {
            details.confidence = confidence["score"] as? Double
            details.confidenceRevision = confidence["revision"] as? String
        }
        details.visitorFound = root["visitorFound"] as? Bool
        details.requestId = root["requestId"] as? String
        if let meta = root["meta"] as? [String: Any] {
            details.agentVersion = meta["version"] as? String
        }
        details.source = "TP.fp"
        return details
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
