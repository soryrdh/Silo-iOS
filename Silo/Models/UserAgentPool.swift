import Foundation
import UIKit

/// Safari user agents for iPhones from the iPhone SE and X to the iPhone 18 series, in
/// the order the phones shipped: each generation, then its Pro and Pro Max.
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
/// Each entry also carries everything a page can read about the phone behind the
/// agent: screen and pixel ratio, core count, the GPU constants and the seeds the
/// canvas and audio patches use. The agent and those numbers have to be one
/// device — a page reads both, and an agent for a 6.9-inch phone on a 6.1-inch
/// screen is exactly the mismatch a bot check looks for.
///
/// No two entries share an agent string, so the store's memory of used agents
/// really does hand out a different one every time until the pool is exhausted.
/// Past the pool the agent repeats, but the Cellu does not: its canvas and audio
/// seeds come from its own device identity, so the fingerprint stays unique.
///
/// The pool holds 76 entries, every one a real release/model pair. It held 100
/// until build #98 dropped the iPhone 6, 6s, 6 Plus, 6s Plus, 7, 7 Plus, 8 and
/// 8 Plus: a phone from 2014–2017 whose newest release is iOS 16 is near enough
/// absent from real traffic that an agent naming one is worth a second look on
/// its release alone.
///
/// Removing them moved every later position down by the number of entries cut
/// before it. A Cellu stores its phone as a position, so a saved Cellu wearing
/// an iPhone X or newer now lands on the phone whose slot it moved into, and a
/// Cellu wearing a 6–8 is handed whatever sits at that position now — the
/// shipped-order table below cannot map a phone this build no longer ships, and
/// is left as it is so old slots still resolve for the phones that survived.
enum UserAgentPool {
    /// What WebKit reports about the GPU. iOS answers the debug-renderer query
    /// with the same two constants on every iPhone, and the limits below are the
    /// platform values Apple's A-series GPUs expose.
    struct GPU {
        let vendor: String
        let renderer: String
        /// `MAX_TEXTURE_SIZE`.
        let maxTextureSize: Int
        /// `MAX_RENDERBUFFER_SIZE`.
        let maxRenderbufferSize: Int
        /// Both entries of `MAX_VIEWPORT_DIMS`.
        let maxViewport: Int
        /// `MAX_VERTEX_UNIFORM_VECTORS`.
        let vertexUniforms: Int
        /// `MAX_FRAGMENT_UNIFORM_VECTORS`.
        let fragmentUniforms: Int
        /// `MAX_TEXTURE_IMAGE_UNITS`.
        let textureUnits: Int
        /// `MAX_CUBE_MAP_TEXTURE_SIZE`.
        let cubeMapSize: Int
    }

    /// Everything the page can read that belongs to the phone the agent names.
    struct DeviceProfile {
        /// CSS pixels, portrait, as `screen.width` reports them.
        let width: Int
        let height: Int
        /// `window.devicePixelRatio`.
        let scale: Int
        /// `navigator.hardwareConcurrency`.
        let cores: Int
        /// Starting value of this phone's canvas readback noise.
        let canvasSeed: Int
        /// Starting value of this phone's audio analyser noise.
        let audioSeed: Int
        let gpu: GPU
    }

    struct Entry {
        /// Only for reading the list; Safari itself never exposes the model.
        let device: String
        let agent: String
        let profile: DeviceProfile
    }

    static let entries: [Entry] = [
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
        // iPhone 12 Pro shipped iOS 14 and runs iOS 26.
        entry("iPhone 12 Pro", 390, 844, 3, 6, os: "18_2", safari: "18.0"),
        // iPhone 12 Pro Max: same generation, 6.7-inch screen.
        entry("iPhone 12 Pro Max", 428, 926, 3, 6, os: "18_4", safari: "18.0"),
        // iPhone 13 mini shipped iOS 15 and runs iOS 26.
        entry("iPhone 13 mini", 375, 812, 3, 6, os: "18_3_1", safari: "18.0"),
        // iPhone 14 Pro shipped iOS 16 and runs iOS 26.
        entry("iPhone 14 Pro", 393, 852, 3, 6, os: "18_5", safari: "18.0"),
        // iPhone 14 Pro Max: same generation, 6.7-inch screen.
        entry("iPhone 14 Pro Max", 430, 932, 3, 6, os: "18_7", safari: "18.0"),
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
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_2", safari: "26.0"),
        // iPhone 18 Pro shipped iOS 27.
        entry("iPhone 18 Pro", 402, 874, 3, 6, os: "27_0_1", safari: "27.0"),
        // iPhone 18 Pro Max: same generation, 6.9-inch screen.
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_0", safari: "27.0"),

        // MARK: Appended — real release/model pairs, in iOS order.
        // Appended rather than inserted, so a saved pool position kept meaning
        // the same phone. Each iOS release string is unique here, which is what
        // keeps every agent string unique.

        // iOS 12, still supported by the iPhone SE (1st generation) and the X.
        entry("iPhone SE", 320, 568, 2, 2, os: "12_4", safari: "12.0"),
        entry("iPhone X", 375, 812, 3, 6, os: "12_5", safari: "12.0"),
        entry("iPhone XS", 375, 812, 3, 6, os: "12_5_1", safari: "12.0"),
        entry("iPhone XS Max", 414, 896, 3, 6, os: "12_5_2", safari: "12.0"),
        entry("iPhone XR", 414, 896, 2, 6, os: "12_5_3", safari: "12.0"),

        // iOS 13, which the iPhone 11 series shipped with.
        entry("iPhone 11", 414, 896, 2, 6, os: "13_0", safari: "13.0"),
        entry("iPhone 11 Pro", 375, 812, 3, 6, os: "13_1", safari: "13.0"),
        entry("iPhone 11 Pro Max", 414, 896, 3, 6, os: "13_2", safari: "13.0"),
        entry("iPhone SE (2nd generation)", 375, 667, 2, 6, os: "13_4", safari: "13.0"),
        entry("iPhone XS", 375, 812, 3, 6, os: "13_6", safari: "13.0"),

        // iOS 14, which the iPhone 12 series shipped with.
        entry("iPhone XR", 414, 896, 2, 6, os: "14_0", safari: "14.0"),
        entry("iPhone 12 mini", 375, 812, 3, 6, os: "14_1", safari: "14.0"),
        entry("iPhone 12 Pro Max", 428, 926, 3, 6, os: "14_2", safari: "14.0"),
        entry("iPhone XS Max", 414, 896, 3, 6, os: "14_3", safari: "14.0"),
        entry("iPhone 11 Pro", 375, 812, 3, 6, os: "14_5", safari: "14.0"),

        // iOS 15, which the iPhone 13 series shipped with.
        entry("iPhone 13", 390, 844, 3, 6, os: "15_0", safari: "15.0"),
        entry("iPhone 13 Pro", 390, 844, 3, 6, os: "15_1", safari: "15.0"),
        entry("iPhone 13 Pro Max", 428, 926, 3, 6, os: "15_2", safari: "15.0"),
        entry("iPhone SE (2nd generation)", 375, 667, 2, 6, os: "15_3", safari: "15.0"),
        entry("iPhone SE (3rd generation)", 375, 667, 2, 6, os: "15_4", safari: "15.0"),
        entry("iPhone XS", 375, 812, 3, 6, os: "15_5", safari: "15.0"),

        // iOS 16, the last release the iPhone X ran.
        entry("iPhone 14", 390, 844, 3, 6, os: "16_0_2", safari: "16.0"),
        entry("iPhone 14 Plus", 428, 926, 3, 6, os: "16_2", safari: "16.0"),
        entry("iPhone XS Max", 414, 896, 3, 6, os: "16_3", safari: "16.0"),
        entry("iPhone XR", 414, 896, 2, 6, os: "16_4", safari: "16.0"),
        entry("iPhone 11", 414, 896, 2, 6, os: "16_4_1", safari: "16.0"),
        entry("iPhone SE (3rd generation)", 375, 667, 2, 6, os: "16_5", safari: "16.0"),
        entry("iPhone SE (2nd generation)", 375, 667, 2, 6, os: "16_6", safari: "16.0"),
        entry("iPhone X", 375, 812, 3, 6, os: "16_7", safari: "16.0"),

        // iOS 17, the last release the iPhone XS and XR ran.
        entry("iPhone 15", 393, 852, 3, 6, os: "17_0", safari: "17.0"),
        entry("iPhone 15 Pro", 393, 852, 3, 6, os: "17_0_3", safari: "17.0"),
        entry("iPhone 12 Pro Max", 428, 926, 3, 6, os: "17_1", safari: "17.0"),
        entry("iPhone 15 Plus", 430, 932, 3, 6, os: "17_2", safari: "17.0"),
        entry("iPhone SE (2nd generation)", 375, 667, 2, 6, os: "17_2_1", safari: "17.0"),
        entry("iPhone 15 Pro Max", 430, 932, 3, 6, os: "17_3", safari: "17.0"),
        entry("iPhone 15", 393, 852, 3, 6, os: "17_3_1", safari: "17.0"),
        entry("iPhone 13", 390, 844, 3, 6, os: "17_4", safari: "17.0"),
        entry("iPhone 13 Pro", 390, 844, 3, 6, os: "17_4_1", safari: "17.0"),
        entry("iPhone 12 Pro", 390, 844, 3, 6, os: "17_5", safari: "17.0"),
        entry("iPhone 14 Plus", 428, 926, 3, 6, os: "17_5_1", safari: "17.0"),
        entry("iPhone 13 Pro Max", 428, 926, 3, 6, os: "17_6", safari: "17.0"),
        entry("iPhone XS Max", 414, 896, 3, 6, os: "17_7", safari: "17.0"),

        // iOS 18, the last release the XS and XR families ran.
        entry("iPhone 16", 393, 852, 3, 6, os: "18_0_1", safari: "18.0"),
        entry("iPhone 16 Plus", 430, 932, 3, 6, os: "18_1", safari: "18.0"),
        entry("iPhone 16 Pro", 402, 874, 3, 6, os: "18_2_1", safari: "18.0"),
        entry("iPhone 16e", 390, 844, 3, 6, os: "18_3", safari: "18.0"),
        entry("iPhone 11", 414, 896, 2, 6, os: "18_4_1", safari: "18.0"),
        entry("iPhone SE (3rd generation)", 375, 667, 2, 6, os: "18_5_1", safari: "18.0"),
        entry("iPhone 13 mini", 375, 812, 3, 6, os: "18_6_1", safari: "18.0"),
        entry("iPhone XS", 375, 812, 3, 6, os: "18_7_1", safari: "18.0"),
        entry("iPhone 12 mini", 375, 812, 3, 6, os: "18_7_2", safari: "18.0"),

        // iOS 26, which runs on the iPhone 11 and later.
        entry("iPhone 17 Pro", 402, 874, 3, 6, os: "26_0_2", safari: "26.0"),
        entry("iPhone Air", 420, 912, 3, 6, os: "26_1_1", safari: "26.0"),
        entry("iPhone 11 Pro Max", 414, 896, 3, 6, os: "26_2_1", safari: "26.0"),
        entry("iPhone 17", 402, 874, 3, 6, os: "26_3", safari: "26.0")
    ]

    static var count: Int { entries.count }

    // MARK: - The screen this device really has

    /// The screen of this phone. The page is laid out in it, a stylesheet
    /// answers (device-width) from it, and no injected script can change that,
    /// so these numbers are not claimable: a book may only wear a phone whose
    /// screen is this one. Every other value in a profile is the same on all
    /// iPhones, and the two that vary — canvas and audio — are seeded per book.
    static var deviceScreen: (width: Int, height: Int, scale: Int) {
        let bounds = UIScreen.main.bounds
        return (Int(bounds.width.rounded()), Int(bounds.height.rounded()), Int(UIScreen.main.scale.rounded()))
    }

    static func matchesThisScreen(_ index: Int) -> Bool {
        let screen = deviceScreen
        let profile = entries[index].profile
        return profile.width == screen.width
            && profile.height == screen.height
            && profile.scale == screen.scale
    }

    /// The pool positions whose phone has this screen, or every position when
    /// the pool holds no phone with it (an iPad, or a screen newer than the
    /// pool) — a book still browses, it just wears a phone the page can compare.
    static var screenMatchedPositions: [Int] {
        let matched = entries.indices.filter { matchesThisScreen($0) }
        return matched.isEmpty ? Array(entries.indices) : matched
    }

    /// The phone a book really wears: its own when that phone has this screen,
    /// otherwise the one in the same place among the phones that do.
    static func screenPosition(_ index: Int) -> Int {
        let matched = screenMatchedPositions
        let wrapped = ((index % matched.count) + matched.count) % matched.count
        return matched[wrapped]
    }

    /// The order slots were handed out before the list was sorted by phone.
    /// A book saves its phone as a position, so the store reads this once to
    /// move every book to where its own phone sits now — a book keeps the
    /// phone it was wearing instead of silently inheriting another one. Each
    /// entry is "model|iOS", the two parts an agent string is built from.
    static let shippedOrder: [String] = [
        "iPhone 6|12_0",
        "iPhone 6|12_5_7",
        "iPhone 6s|13_3_1",
        "iPhone 6s|13_7",
        "iPhone 7|14_4_2",
        "iPhone 7|14_8_1",
        "iPhone 8|15_6_1",
        "iPhone 8|15_7_1",
        "iPhone 8|15_8_3",
        "iPhone X|16_1_2",
        "iPhone X|16_6_1",
        "iPhone X|16_7_10",
        "iPhone XR|17_1_2",
        "iPhone XR|17_6_1",
        "iPhone XR|17_7_2",
        "iPhone 11|18_0",
        "iPhone 12|18_1_1",
        "iPhone 13 mini|18_3_1",
        "iPhone 14 Pro|18_5",
        "iPhone 15 Pro|18_6",
        "iPhone 16|18_6_2",
        "iPhone 16 Pro Max|26_0",
        "iPhone 17|26_0_1",
        "iPhone 17 Pro|26_1",
        "iPhone 17 Pro Max|26_2",
        "iPhone 12 Pro|18_2",
        "iPhone 12 Pro Max|18_4",
        "iPhone 14 Pro Max|18_7",
        "iPhone 18 Pro|27_0_1",
        "iPhone 18 Pro Max|27_0",
    ]

    /// Where the phone that used to sit at `slot` sits in the sorted list, or
    /// nil when that slot names nothing this build still ships.
    static func position(ofShippedSlot slot: Int) -> Int? {
        guard shippedOrder.indices.contains(slot) else { return nil }
        let parts = shippedOrder[slot].split(separator: "|", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let device = String(parts[0])
        let os = String(parts[1])
        return entries.firstIndex { $0.device == device && $0.agent.contains("OS \(os) like") }
    }

    /// The agent at a pool position. Out-of-range values wrap, so a silo saved
    /// by an earlier build whose index was trimmed still opens on a valid phone.
    static func agent(at index: Int) -> String {
        entries[screenPosition(index)].agent
    }

    /// The phone at a pool position, for screens that show which one a silo got.
    static func device(at index: Int) -> String {
        entries[screenPosition(index)].device
    }

    /// The iOS major release an entry's agent names, for the checks that have
    /// to stay inside what the engine backing this book can actually do.
    static func iosMajor(at index: Int) -> Int {
        iosMajor(in: entries[screenPosition(index)].agent)
    }

    /// The iOS major an agent string names, or 0 when it names none.
    static func iosMajor(in agent: String) -> Int {
        guard let marker = agent.range(of: "OS ") else { return 0 }
        let digits = agent[marker.upperBound...].prefix { $0.isNumber }
        return Int(digits) ?? 0
    }

    /// The iOS release an agent string names, as major and minor, or 0/0 when it
    /// names none. The minor matters: Safari's WebGPU arrived in 26.0 and its
    /// WebTransport in 26.4, so a capability cannot be judged from the major alone.
    static func iosRelease(in agent: String) -> (major: Int, minor: Int) {
        guard let marker = agent.range(of: "OS ") else { return (0, 0) }
        let digits = agent[marker.upperBound...].prefix { $0.isNumber || $0 == "_" }
        let parts = digits.split(separator: "_")
        let major = parts.first.flatMap { Int($0) } ?? 0
        let minor = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
        return (major, minor)
    }

    /// The agent this phone's own Safari sends.
    ///
    /// A Cellu in compatibility mode claims no other phone, so the honest agent
    /// for it is this device's. Leaving WebKit's in-app agent in place does not
    /// give that: it carries `Mobile/15E148` and no `Version/… Safari/…` tokens,
    /// which is the single string a site uses to separate a browser from an
    /// app's web view. This is the pool's own shape with this release's
    /// numbers — Safari keeps the minor version in the OS token and the Safari
    /// version on the major, so both are built from what the phone reports.
    static func deviceAgent(version: OperatingSystemVersion, iPad: Bool) -> String {
        let major = max(version.majorVersion, 12)
        let minor = max(version.minorVersion, 0)
        let patch = max(version.patchVersion, 0)
        let os = patch > 0 ? "\(major)_\(minor)_\(patch)" : "\(major)_\(minor)"
        let platform = iPad ? "iPad; CPU OS \(os)" : "iPhone; CPU iPhone OS \(os)"
        return "Mozilla/5.0 (\(platform) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(major).0 Mobile/15E148 Safari/604.1"
    }

    /// Everything the page may read about the phone behind the agent.
    static func profile(at index: Int) -> DeviceProfile {
        entries[screenPosition(index)].profile
    }

    /// The same profile with the canvas and audio noise seeded from a Cellu's
    /// own device identity instead of the agent alone. The screen, pixel ratio,
    /// core count and GPU constants still belong to the phone the agent names,
    /// so the identity matches its UA; only the two values a real phone varies
    /// by are the Cellu's. That is what makes two Cellus on the same iPhone two
    /// devices, and the same Cellu the same device on every launch.
    ///
    /// The space is 8,000,003 values per surface, 6.4×10^13 for the pair — far
    /// more than the pool of agents alone, which ran out after 30 Cellus.
    static func profile(at index: Int, device: UInt64) -> DeviceProfile {
        let base = entries[screenPosition(index)].profile
        return DeviceProfile(width: base.width, height: base.height, scale: base.scale, cores: base.cores,
                             canvasSeed: deviceSeed(device, high: false),
                             audioSeed: deviceSeed(device, high: true),
                             gpu: base.gpu)
    }

    /// A seed in 1...8,000,003. The canvas and audio patches multiply it by
    /// 1,103,515,245 in JavaScript, so the product stays below 2^53 and the
    /// arithmetic is exact; a larger seed would lose precision and collapse the
    /// sequence.
    private static func deviceSeed(_ device: UInt64, high: Bool) -> Int {
        let word = high ? UInt32(truncatingIfNeeded: device >> 32) : UInt32(truncatingIfNeeded: device)
        return Int(word % 8_000_003) + 1
    }

    /// "iPhone 15 Pro · 393×852": the model and the screen it reports.
    static func label(at index: Int) -> String {
        let entry = entries[screenPosition(index)]
        return "\(entry.device) · \(entry.profile.width)×\(entry.profile.height)"
    }

    /// "iPhone X · iOS 16.6.1": a row for the picker. Several entries share
    /// a phone and only the iOS release tells them apart, so the release is
    /// what makes each row unique.
    static func agentLabel(at index: Int) -> String {
        let entry = entries[screenPosition(index)]
        let tokens = entry.agent.split(separator: " ")
        if let marker = tokens.firstIndex(where: { $0 == "OS" }) {
            let next = tokens.index(after: marker)
            if next < tokens.endIndex {
                let release = tokens[next].replacingOccurrences(of: "_", with: ".")
                return "\(entry.device) · iOS \(release)"
            }
        }
        return entry.device
    }

    /// Every pool position, in order. Any book may wear any of them: which
    /// phone a book claims is the user's choice, not a side effect of the
    /// screen this app happens to run on. The screen patch keeps the claim
    /// believable on a wider phone by never reporting a screen smaller than
    /// the window looking at it.
    static var allPositions: [Int] { Array(entries.indices) }

    /// The models the picker offers, oldest first: iPhone X through iPhone 18
    /// Pro Max, each generation in the order Apple shipped it, with the SE at
    /// the two points it was released. A phone older than the X — the 2016
    /// iPhone SE, the only one this pool still holds — is not offered, because
    /// an agent naming a phone that old is the same second look the 6-to-8
    /// cull removed; a Cellu already wearing it keeps it.
    private static let pickerModels: [String] = [
        "iPhone X", "iPhone XS", "iPhone XS Max", "iPhone XR",
        "iPhone 11", "iPhone 11 Pro", "iPhone 11 Pro Max",
        "iPhone SE (2nd generation)",
        "iPhone 12 mini", "iPhone 12", "iPhone 12 Pro", "iPhone 12 Pro Max",
        "iPhone 13 mini", "iPhone 13", "iPhone 13 Pro", "iPhone 13 Pro Max",
        "iPhone SE (3rd generation)",
        "iPhone 14", "iPhone 14 Plus", "iPhone 14 Pro", "iPhone 14 Pro Max",
        "iPhone 15", "iPhone 15 Plus", "iPhone 15 Pro", "iPhone 15 Pro Max",
        "iPhone 16", "iPhone 16 Plus", "iPhone 16 Pro", "iPhone 16 Pro Max",
        "iPhone 16e",
        "iPhone 17", "iPhone Air", "iPhone 17 Pro", "iPhone 17 Pro Max",
        "iPhone 18 Pro", "iPhone 18 Pro Max",
    ]

    /// What the picker lists, in the order it lists it.
    ///
    /// This is deliberately not `entries` in pool order. The pool is in the
    /// order slots were handed out, because a Cellu stores its phone as a
    /// position — sorting `entries` itself would move every saved Cellu onto
    /// another phone. This order is for reading only: phone by phone from the X
    /// up to the 18 Pro Max, and within one phone the releases it actually ran,
    /// oldest first.
    static var pickerPositions: [Int] {
        let rank = Dictionary(pickerModels.enumerated().map { ($0.element, $0.offset) },
                              uniquingKeysWith: { first, _ in first })
        return entries.indices
            .filter { rank[entries[$0].device] != nil && matchesThisScreen($0) }
            .sorted { left, right in
                let leftRank = rank[entries[left].device] ?? 0
                let rightRank = rank[entries[right].device] ?? 0
                if leftRank != rightRank { return leftRank < rightRank }
                let leftRelease = release(at: left), rightRelease = release(at: right)
                if leftRelease != rightRelease { return leftRelease < rightRelease }
                return left < right
            }
    }

    /// The release an entry names, as major·10,000 + minor·100 + patch, so the
    /// rows for one phone sort in the order iOS actually shipped them.
    static func release(at index: Int) -> Int {
        release(in: entries[screenPosition(index)].agent)
    }

    private static func release(in agent: String) -> Int {
        guard let marker = agent.range(of: "OS ") else { return 0 }
        let token = agent[marker.upperBound...].prefix { $0.isNumber || $0 == "_" }
        let parts = token.split(separator: "_").compactMap { Int($0) }
        guard let major = parts.first else { return 0 }
        let minor = parts.count > 1 ? parts[1] : 0
        let patch = parts.count > 2 ? parts[2] : 0
        return major * 10_000 + minor * 100 + patch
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
        let agent = agent(os: os, safari: safari)
        return Entry(device: device,
                     agent: agent,
                     profile: DeviceProfile(width: width, height: height, scale: scale, cores: cores,
                                            canvasSeed: seed(agent, "canvas", 100_003),
                                            audioSeed: seed(agent, "audio", 100_003),
                                            gpu: appleGPU))
    }

    /// The platform values iOS reports for an Apple GPU.
    private static let appleGPU = GPU(vendor: "Apple Inc.", renderer: "Apple GPU",
                                      maxTextureSize: 16384, maxRenderbufferSize: 16384,
                                      maxViewport: 16384, vertexUniforms: 1024,
                                      fragmentUniforms: 1024, textureUnits: 16, cubeMapSize: 16384)

    /// djb2 over the agent, so a seed stays the same when the table is reordered
    /// and two phones do not share one. The range is wide because a shared seed
    /// would give two phones the same canvas and audio signature.
    private static func seed(_ text: String, _ kind: String, _ modulus: Int) -> Int {
        var hash = 5381
        for byte in (text + kind).utf8 {
            hash = (hash &* 33) &+ Int(byte)
        }
        return (hash & 0x7FFF_FFFF) % modulus
    }

    private static func agent(os: String, safari: String) -> String {
        "Mozilla/5.0 (iPhone; CPU iPhone OS \(os) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(safari) Mobile/15E148 Safari/604.1"
    }
}
