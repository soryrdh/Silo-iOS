import Foundation

/// Complete Safari user agents for iPhones from the iPhone 6 to the iPhone 18
/// Pro Max. Safari never names the model in a user agent, so a device is only
/// visible through the iOS version it runs; each entry pairs a phone with an iOS
/// version that phone actually ran, which keeps the version, the WebKit build
/// and the Safari version in a combination real phones sent.
///
/// Several phones share an iOS version and therefore share a user agent
/// string. That is intended: the extra entries weight the pool towards the
/// versions most iPhones are on, instead of making every silo look equally
/// likely to be an iPhone 6.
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
        Entry(device: "iPhone 11", agent: agent(os: "18_6", safari: "18.0")),
        Entry(device: "iPhone 11 Pro Max", agent: agent(os: "18_6_2", safari: "18.0")),
        Entry(device: "iPhone 12", agent: agent(os: "18_6_2", safari: "18.0")),
        Entry(device: "iPhone 12 Pro Max", agent: agent(os: "18_6", safari: "18.0")),
        Entry(device: "iPhone 13 mini", agent: agent(os: "26_0", safari: "26.0")),
        Entry(device: "iPhone 14 Pro", agent: agent(os: "26_0_1", safari: "26.0")),
        Entry(device: "iPhone 14 Pro Max", agent: agent(os: "26_1", safari: "26.0")),
        Entry(device: "iPhone 15 Pro", agent: agent(os: "26_1", safari: "26.0")),
        Entry(device: "iPhone 15 Pro Max", agent: agent(os: "26_2", safari: "26.0")),
        Entry(device: "iPhone 16", agent: agent(os: "26_2", safari: "26.0")),
        Entry(device: "iPhone 16 Plus", agent: agent(os: "26_2", safari: "26.0")),
        Entry(device: "iPhone 16 Pro Max", agent: agent(os: "26_0_1", safari: "26.0")),
        Entry(device: "iPhone 17", agent: agent(os: "26_2", safari: "26.0")),
        Entry(device: "iPhone 17 Pro", agent: agent(os: "26_1", safari: "26.0")),
        Entry(device: "iPhone 17 Pro Max", agent: agent(os: "26_2", safari: "26.0")),
        Entry(device: "iPhone 17 Air", agent: agent(os: "26_0", safari: "26.0")),
        Entry(device: "iPhone 18", agent: agent(os: "26_2", safari: "26.0")),
        Entry(device: "iPhone 18 Pro", agent: agent(os: "26_2", safari: "26.0")),
        Entry(device: "iPhone 18 Pro Max", agent: agent(os: "26_2", safari: "26.0"))
    ]

    static var count: Int { entries.count }

    /// The agent at a pool position. Out-of-range values wrap, so a silo saved
    /// by an earlier build whose index was trimmed still opens on a valid phone.
    static func agent(at index: Int) -> String {
        entries[((index % count) + count) % count].agent
    }

    /// The phone at a pool position, for screens that show which one a silo got.
    static func device(at index: Int) -> String {
        entries[((index % count) + count) % count].device
    }

    /// A stable starting position for a silo that has never been assigned one.
    static func index(for seed: Int) -> Int {
        ((seed - 1) % count + count) % count
    }

    private static func agent(os: String, safari: String) -> String {
        "Mozilla/5.0 (iPhone; CPU iPhone OS \(os) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(safari) Mobile/15E148 Safari/604.1"
    }
}
