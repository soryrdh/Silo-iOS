import Foundation

/// Reads the public Trustpilot page for one Cellu's home domain, from this
/// phone directly. The answer becomes that Cellu's Trustpilot block.
enum TrustpilotReader {
    /// A current iPhone Safari agent, so the public page is asked the way a
    /// browser asks it. It is not the Cellu's agent: this request is the app's
    /// own, not a page the Cellu visits.
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1"

    static let timeout: TimeInterval = 25

    /// One request to `trustpilot.com/review/<domain>`. The completion always
    /// runs on the main queue and always carries the raw answer when one came.
    static func read(domain: String, completion: @escaping (TrustpilotDetails) -> Void) {
        guard let url = TrustpilotParser.address(for: domain) else {
            let details = TrustpilotDetails(state: .failed, domain: domain, sourceURL: "",
                                            readAt: Date(),
                                            message: "This Cellu has no home page address to look up.")
            DispatchQueue.main.async { completion(details) }
            return
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                                 timeoutInterval: timeout)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = 40
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: configuration)
        session.dataTask(with: request) { data, response, error in
            defer { session.finishTasksAndInvalidate() }
            var details: TrustpilotDetails
            if let error {
                details = TrustpilotDetails(state: .failed, domain: domain, sourceURL: url.absoluteString,
                                            readAt: Date(),
                                            message: "The read did not finish: \(error.localizedDescription)")
            } else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let html = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                details = TrustpilotParser.parse(html: html, sourceURL: url.absoluteString,
                                                 domain: domain, status: status)
            }
            details.readAt = Date()
            DispatchQueue.main.async { completion(details) }
        }.resume()
    }
}
