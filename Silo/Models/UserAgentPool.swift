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
/// Each entry also carries the screen and CPU that phone really has. The agent
/// and those numbers have to be one device: a page can read both, and an agent
/// for a 6.9-inch phone on a 6.1-inch screen is exactly the mismatch a bot check
/// looks for. WebKit reports the GPU as the same two constants on every iPhone,
/// so the screen and the core count are what actually differ.
///
/// No two entries share an agent string, so the store's memory of used agents
/// really does hand out a different one every time until the pool is exhausted.
enum UserAgentPool {
    /// What iOS reports about the phone the agent belongs to.
    struct Metrics {
        /// CSS pixels, portrait, as `screen.width` reports them.
        let width: Int
        let height: Int
        /// `window.devicePixelRatio`.
        let scale: Int
        /// `navigator.hardwareConcurrency`.
        let cores: Int
    }

    struct Entry {
        /// Only for reading the list; Safari itself never exposes the model.
        let device: String
        let agent: String
        let metrics: Metrics
    }

    static let entries: [Entry] = [
        // iPhone 6 shipped iOS 8 and finished on iOS 12.
        entry("iPhone 6", 375, 667, 2, 2, os: "12_0", safari: "12.0"),
        entry("iPhone 6", 375, 667, 2, 2, os: "12_5_7", safari: "12.0"),
        // iPhone 6s shipped iOS 9 and finished on iOS 15.
        entry("iPhone 6s", 375, 667, 2, 2, os: "13_3_1", safari: "13.0"),
        entry("iPhone 6s", 375, 667, 2, 2, os: "13_7", safari: "13.0"),
        // iPhone 7 shipped iOS 10 and finished on iOS 15.
        entry("iPhone 7", 375, 667, 2, 4, os: "14_4_2", safari: "14.0"),
        entry("iPhone 7", 375, 667, 2, 4, os: "14_8_1", safari: "14.0"),
        // iPhone 8 shipped iOS 11 and finished on iOS 16.
        entry("iPhone 8", 375, 667, 2, 6, os: "15_6_1", safari: "15.0"),
        entry("iPhone 8", 375, 667, 2, 6, os: "15_7_1", safari: "15.0"),
        entry("iPhone 8", 375, 667, 2, 6, os: "15_8_3", safari: "15.0"),
        // iPhone X shipped iOS 11 and finished on iOS 16.
        entry("iPhone X", 375, 812, 3, 6, os: "16_1_2", safari: "16.0"),
        entry("iPhone X", 375, 812, 3, 6, os: "16_6_1", safari: "16.0"),
        entry("iPhone X", 375, 812, 3, 6, os: "16_7_10", safari: "16.0"),
        // iPhone XR shipped iOS 12 and finished on iOS 18.
        entry("iPhone XR", 414, 896, 2, 6, os: "17_1_2", safari: "17.0"),
        entry("iPhone XR", 414, 896, 2, 6, os: "17_6_1", safari: "17.0"),
        entry("iPhone XR", 414, 896, 2, 6, os: "17_7_2", safari: "17.0"),
        // iPhone 11 shipped iOS 13 and runs iOS 26.
        entry("iPhone 11", 414, 896, 2, 6, os: "18_0", safari: "18.0"),
        // iPhone 12 shipped iOS 14 and runs iOS 26.
        entry("iPhone 12", 390, 844, 3, 6, os: "18_1_1", safari: "18.0"),
        // iPhone 13 mini shipped iOS 15 and runs iOS 26.
        entry("iPhone 13 mini", 375, 812, 3, 6, os: "18_3_1", safari: "18.0"),
        // iPhone 14 Pro shipped iOS 16 and runs iOS 26.
        entry("iPhone 14 Pro", 393, 852, 3, 6, os: "18_5", safari: "18.0"),
        // iPhone 15 Pro shipped iOS 17 and runs iOS 26.
        entry("iPhone 15 Pro", 393, 852, 3, 6, os: "18_6", safari: "18.0"),
        // iPhone 16 shipped iOS 18 and runs iOS 26.
        entry("iPhone 16", 393, 852, 3, 6, os: "18_6_2", safari: "18.0"),
        // iPhone 16 Pro Max shipped iOS 18 and runs iOS 26.
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "26_0", safari: "26.0"),
        // iPhone 17 shipped iOS 26 with the 6.3-inch screen the 16 Pro had.
        entry("iPhone 17", 402, 874, 3, 6, os: "26_0_1", safari: "26.0"),
        // iPhone 17 Pro shipped iOS 26.
        entry("iPhone 17 Pro", 402, 874, 3, 6, os: "26_1", safari: "26.0"),
        // iPhone 17 Pro Max shipped iOS 26.
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_2", safari: "26.0")
    ]

    static var count: Int { entries.count }

    /// The agent at a pool position. Out-of-range values wrap, so a silo saved
    /// by an earlier build whose index was trimmed still opens on a valid phone.
    static func agent(at index: Int) -> String {
        entries[position(index)].agent
    }

    /// The phone at a pool position, for screens that show which one a silo got.
    static func device(at index: Int) -> String {
        entries[position(index)].device
    }

    /// The screen and CPU that go with the agent, so the spoof describes one
    /// device instead of a phone agent on this phone's screen.
    static func metrics(at index: Int) -> Metrics {
        entries[position(index)].metrics
    }

    /// "iPhone 15 Pro · 393×852": the model and the screen it reports.
    static func label(at index: Int) -> String {
        let entry = entries[position(index)]
        return "\(entry.device) · \(entry.metrics.width)×\(entry.metrics.height)"
    }

    /// A stable starting position for a silo that has never been assigned one.
    static func index(for seed: Int) -> Int {
        ((seed - 1) % count + count) % count
    }

    private static func position(_ index: Int) -> Int {
        ((index % count) + count) % count
    }

    private static func entry(_ device: String, _ width: Int, _ height: Int,
                              _ scale: Int, _ cores: Int, os: String, safari: String) -> Entry {
        Entry(device: device,
              agent: agent(os: os, safari: safari),
              metrics: Metrics(width: width, height: height, scale: scale, cores: cores))
    }

    private static func agent(os: String, safari: String) -> String {
        "Mozilla/5.0 (iPhone; CPU iPhone OS \(os) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(safari) Mobile/15E148 Safari/604.1"
    }
}
