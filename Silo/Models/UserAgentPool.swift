import Foundation

/// Complete Safari user agents for iPhones from the iPhone 6 to the iPhone 18
/// Pro Max. Safari never names the model in a user agent, so a device is only
/// visible through the iOS version it runs; each entry here is the newest iOS
/// that phone can run, which keeps the version and the WebKit build in step
/// instead of producing a combination no real phone ever sent.
///
/// A silo picks one entry from its own seed: the same silo keeps the same phone
/// between launches, and different silos look like different phones.
enum UserAgentPool {
    struct Entry {
        /// Only for reading the list; Safari itself never exposes the model.
        let device: String
        let agent: String
    }

    static let entries: [Entry] = [
        Entry(device: "iPhone 6", agent: agent(os: "12_5_7", safari: "12.0")),
        Entry(device: "iPhone 6s", agent: agent(os: "13_7", safari: "13.1")),
        Entry(device: "iPhone 7", agent: agent(os: "14_8_1", safari: "14.0")),
        Entry(device: "iPhone 8", agent: agent(os: "15_8_3", safari: "15.0")),
        Entry(device: "iPhone X", agent: agent(os: "16_7_10", safari: "16.0")),
        Entry(device: "iPhone XR", agent: agent(os: "17_7_2", safari: "17.0")),
        Entry(device: "iPhone 13 Pro Max", agent: agent(os: "18_6", safari: "18.0")),
        Entry(device: "iPhone 18 Pro Max", agent: agent(os: "26_0", safari: "26.0"))
    ]

    /// The agent a silo reports everywhere: the header WebKit sends and the
    /// `navigator.userAgent` its pages read.
    static func agent(for seed: Int) -> String {
        entries[(seed - 1) % entries.count].agent
    }

    private static func agent(os: String, safari: String) -> String {
        "Mozilla/5.0 (iPhone; CPU iPhone OS \(os) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(safari) Mobile/15E148 Safari/604.1"
    }
}
