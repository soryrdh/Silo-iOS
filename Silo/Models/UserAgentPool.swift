import Foundation

/// Safari user agents for iPhones from the iPhone 6 to the iPhone 18 series.
///
/// A Safari user agent never names the phone: it carries only "iPhone", the iOS
/// version, the WebKit build, the Safari version and the mobile build. So all the
/// variety that can exist is in the iOS version, and this pool holds one entry per
/// real iOS release, each labelled with a phone that actually ran it. Phones that
/// were supported for years therefore appear several times, with the different
/// releases they received — which is what "several versions of the same phone"
/// can honestly mean here.
///
/// Every entry uses AppleWebKit/605.1.15 and Mobile/15E148, which is what iPhone
/// Safari has sent since iOS 12, with the Safari version matching the iOS major.
/// Releases before iOS 12 used different WebKit build numbers and are left out
/// rather than guessed at.
///
/// No two entries share an agent string, so the store's memory of used agents
/// really does hand out a different one every time until the pool is exhausted.
enum UserAgentPool {
    struct Entry {
        /// Only for reading the list; Safari itself never exposes the model.
        let device: String
        let agent: String
    }

    static let entries: [Entry] = [
        // iPhone 6 shipped iOS 8 and finished on iOS 12.
        Entry(device: "iPhone 6", agent: agent(os: "12_0", safari: "12.0")),
        Entry(device: "iPhone 6", agent: agent(os: "12_5_7", safari: "12.0")),
        // iPhone 6s shipped iOS 9 and finished on iOS 15.
        Entry(device: "iPhone 6s", agent: agent(os: "13_3_1", safari: "13.0")),
        Entry(device: "iPhone 6s", agent: agent(os: "13_7", safari: "13.0")),
        // iPhone 7 shipped iOS 10 and finished on iOS 15.
        Entry(device: "iPhone 7", agent: agent(os: "14_4_2", safari: "14.0")),
        Entry(device: "iPhone 7", agent: agent(os: "14_8_1", safari: "14.0")),
        // iPhone 8 shipped iOS 11 and finished on iOS 16.
        Entry(device: "iPhone 8", agent: agent(os: "15_6_1", safari: "15.0")),
        Entry(device: "iPhone 8", agent: agent(os: "15_7_1", safari: "15.0")),
        Entry(device: "iPhone 8", agent: agent(os: "15_8_3", safari: "15.0")),
        // iPhone X shipped iOS 11 and finished on iOS 16.
        Entry(device: "iPhone X", agent: agent(os: "16_1_2", safari: "16.0")),
        Entry(device: "iPhone X", agent: agent(os: "16_6_1", safari: "16.0")),
        Entry(device: "iPhone X", agent: agent(os: "16_7_10", safari: "16.0")),
        // iPhone XR shipped iOS 12 and finished on iOS 18.
        Entry(device: "iPhone XR", agent: agent(os: "17_1_2", safari: "17.0")),
        Entry(device: "iPhone XR", agent: agent(os: "17_6_1", safari: "17.0")),
        Entry(device: "iPhone XR", agent: agent(os: "17_7_2", safari: "17.0")),
        // iPhone 11 shipped iOS 13 and runs iOS 26.
        Entry(device: "iPhone 11", agent: agent(os: "18_0", safari: "18.0")),
        // iPhone 12 shipped iOS 14 and runs iOS 26.
        Entry(device: "iPhone 12", agent: agent(os: "18_1_1", safari: "18.0")),
        // iPhone 13 mini shipped iOS 15 and runs iOS 26.
        Entry(device: "iPhone 13 mini", agent: agent(os: "18_3_1", safari: "18.0")),
        // iPhone 14 Pro shipped iOS 16 and runs iOS 26.
        Entry(device: "iPhone 14 Pro", agent: agent(os: "18_5", safari: "18.0")),
        // iPhone 15 Pro shipped iOS 17 and runs iOS 26.
        Entry(device: "iPhone 15 Pro", agent: agent(os: "18_6", safari: "18.0")),
        // iPhone 16 shipped iOS 18 and runs iOS 26.
        Entry(device: "iPhone 16", agent: agent(os: "18_6_2", safari: "18.0")),
        // iPhone 16 Pro Max shipped iOS 18 and runs iOS 26.
        Entry(device: "iPhone 16 Pro Max", agent: agent(os: "26_0", safari: "26.0")),
        // iPhone 17 shipped iOS 26.
        Entry(device: "iPhone 17", agent: agent(os: "26_0_1", safari: "26.0")),
        // iPhone 17 Pro shipped iOS 26.
        Entry(device: "iPhone 17 Pro", agent: agent(os: "26_1", safari: "26.0")),
        // iPhone 17 Pro Max shipped iOS 26.
        Entry(device: "iPhone 17 Pro Max", agent: agent(os: "26_2", safari: "26.0"))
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
