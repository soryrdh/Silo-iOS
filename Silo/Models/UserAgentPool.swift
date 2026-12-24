import Foundation
import UIKit

/// Safari user agents for the three 6.9-inch iPhones — the 16 Pro Max, the 17
/// Pro Max and the 18 Pro Max — one entry per iOS release each of them ran.
///
/// A Safari user agent never names the phone: it carries only "iPhone", the iOS
/// version, the WebKit build, the Safari version and the mobile build. So the
/// only honest variety is the iOS release, and this pool holds one entry per
/// release, each labelled with a phone that ran it.
///
/// The pool holds only phones with this app's own screen, 440×956 at 3×. A
/// stylesheet answers (device-width) from the real phone and no script can
/// change that, so a book may only wear a phone whose screen is this one, and
/// these three are the phones that have it. On another screen the pool still
/// answers, and the page compares the phone with the screen it can see.
///
/// Every entry uses AppleWebKit/605.1.15 and Mobile/15E148, which is what iPhone
/// Safari has sent since iOS 12, with the Safari version matching the iOS major.
///
/// Each entry also carries everything a page can read about the phone behind the
/// agent: screen and pixel ratio, core count, the GPU constants, and the seeds and
/// the strength of the canvas and audio patches. The agent and those numbers have
/// to be one device — a page reads both.
///
/// Two entries share an agent string when two phones ran the same release, which
/// 27.2.1 is. That is honest and unavoidable: Safari sends the release, not the
/// model. The rows still differ, because the Cellu's canvas and audio seeds come
/// from its own device identity, not from the agent.
///
/// The pool held 76 entries until build #18, every real release/model pair from
/// the iPhone X up. The screen rule cut it to the phones that share this screen.
/// A Cellu saved on another phone keeps browsing; it wears the phone in the same
/// place among these entries.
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
        /// How many hundredths of a percent of canvas pixels this unit shifts:
        /// 400 to 1600 is 4.00% to 16.00% (build #113). Held as a whole number,
        /// so the script divides it and no decimal separator of a locale ever
        /// reaches a page, and every variant has its own value.
        let canvasDensityHundredths: Int
        /// How many steps of one it shifts them by.
        let canvasStep: Int
        /// How much extra the green and blue channels of a shifted pixel move,
        /// so two variants differ in colour, not only in brightness. A phone's
        /// panel is not neutral, so this is the one colour number a screen has.
        let canvasTint: Int
        /// How far this unit's text metrics are scaled, in billionths of a
        /// unit: the width and ink box `measureText` returns move by −200,000
        /// to +200,000 billionths (±0.02%, build #100), so two units on one
        /// iPhone do not answer with the same font measurements. Held as whole
        /// numbers, so no decimal separator of a locale ever reaches a page.
        let textShiftBillionths: Int
        /// How far this unit's audio floats drift, in billionths (a thousandth
        /// of a millionth): 5,000 to 44,018 is 5 to 44.018 millionths
        /// (build #113). Held as a whole number, and every variant has its own
        /// value.
        let audioDriftBillionths: Int
        /// How much this unit's whole rendered audio is scaled, in billionths
        /// (a thousandth of a millionth): -100,000 to +100,002 is -100 to
        /// +100.002 millionths (build #113). Every variant has its own value.
        let audioGainBillionths: Int
        /// `AudioContext.baseLatency` in microseconds: 5,000 to 20,012
        /// (build #113). The audio buffer a phone reports differs by a few
        /// microseconds between units and a fingerprint agent reads it; every
        /// variant has its own value.
        let audioBaseLatencyMicroseconds: Int
        /// How full this unit's disk was when its book was made, in whole
        /// gigabytes: the share taken off the space a page is told it may use.
        /// Two phones of one model differ here by how much their owner has put
        /// on them, so this is the one honest per-unit number the pool can carry.
        let storageOffsetGB: Int
        /// What this unit has taken in each day since: 10 to 50 MB of photos,
        /// messages and apps. A phone fills up whether or not anyone uses the
        /// browser, so a figure that never moved was the thing a patient page
        /// could still catch.
        let storageFillMegabytesPerDay: Int
        let gpu: GPU
    }

    struct Entry {
        /// Only for reading the list; Safari itself never exposes the model.
        let device: String
        let agent: String
        let profile: DeviceProfile
    }

    static let entries: [Entry] = [
        // iPhone 16 Pro Max shipped iOS 18 and runs iOS 27.
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "26_0", safari: "26.0"),
        // iPhone 17 Pro Max shipped iOS 26.
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_2", safari: "26.0"),
        // iPhone 18 Pro Max: same generation, 6.9-inch screen.
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_0", safari: "27.0"),

        // A second release for each phone.
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "26_2", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_0", safari: "26.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_1", safari: "27.0"),

        // A third: the 16 Pro Max reaches iOS 27, the 18 Pro Max 27.2.
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_0", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_2", safari: "27.0"),

        // 27.2.1, the one release all three of them run. Same agent, three rows:
        // the model is not in a Safari agent, so this is the honest shape.
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_2_1", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_2_1", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_2_1", safari: "27.0"),

        // A fourth release each, for the agent strings the rows above share:
        // 26.1, 26.0.1 and 27.0.1. Nine distinct strings instead of six, so more
        // books on one shelf can send a different agent. Appended and never
        // inserted, because a book stores its phone as a position.
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "26_1", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_0_1", safari: "26.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_0_1", safari: "27.0"),

        // The release the 16 Pro Max shipped on, and the ones it ran before 26
        // (build #53). These are real release/model pairs, not invented rows: a
        // catalogue cannot go past these three phones, because a stylesheet
        // reads the real screen and only these three have it.
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_0", safari: "18.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_1", safari: "18.1"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_3", safari: "18.3"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_5", safari: "18.5"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_6", safari: "18.6"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_7", safari: "18.7"),

        // Five more releases the 16 Pro Max really ran, appended for build #57.
        // Each is a real release/model pair, and appending leaves every saved
        // position where it was.
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_2", safari: "18.2"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_2_1", safari: "18.2"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_4", safari: "18.4"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_6_1", safari: "18.6"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_7_1", safari: "18.7"),

        // Build #58: the 17 Pro Max and the 18 Pro Max get the same depth as the
        // 16 Pro Max. Eleven more releases the 17 Pro Max ran, and the two the
        // 18 Pro Max ran that were not here. Appended, so a saved position stays.
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_1", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_1_1", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_2_1", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_3", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_4", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_5", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_6", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_0", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_0_1", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_1", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_2", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_0_2", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_1_1", safari: "27.0"),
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

    /// The model Settings can pin every new Cellu to.
    static let pinnedModelName = "iPhone 17 Pro Max"

    /// The rows of one model whose screen is this phone's. A pinned model is
    /// worn only through these, because the page is laid out in this screen and
    /// no injected script can change what a media query reads.
    static func screenMatchedPositions(ofModel model: String) -> [Int] {
        entries.indices.filter { entries[$0].device == model && matchesThisScreen($0) }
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

    /// How many variants each entry carries. A variant is not a new agent —
    /// Safari sends one string per release — it is a different canvas, audio and
    /// storage pair behind that agent, which is what a page actually hashes to
    /// tell two phones of the same model apart.
    ///
    /// Twenty-six, and every one is a different strength as well as a different
    /// seed: the owner asked for variants that are truly unlike each other, each
    /// one a brand new phone, not thousands that are nearly alike. Twenty-six
    /// slots on **thirty-eight phones** is **988 identities** (build #58): the
    /// 400 of build #56, plus 250, plus the 338 that the new releases of the 17
    /// Pro Max and the 18 Pro Max add. A shelf holds at most 20 Cellus.
    static let variantsPerEntry = 26

    /// Every variant of every entry: thirty-eight phones at twenty-six each is
    /// 988.
    static var totalVariants: Int { entries.count * variantsPerEntry }

    /// The whole-pool number a Cellu keeps: its entry's position times the slots
    /// per entry, plus its own slot. It is stored, so no slot repeats on this
    /// install while the record holds.
    static func variantID(at index: Int, variant: Int) -> Int {
        let slot = ((variant % variantsPerEntry) + variantsPerEntry) % variantsPerEntry
        return screenPosition(index) * variantsPerEntry + slot
    }

    /// The entry a whole-pool number names.
    static func entryIndex(ofVariantID id: Int) -> Int {
        min(max(id / variantsPerEntry, 0), entries.count - 1)
    }

    /// The slot inside that entry.
    static func slot(ofVariantID id: Int) -> Int { id % variantsPerEntry }

    /// The profile for one variant: the phone's screen, cores and GPU — the
    /// numbers a page can check against the agent — and that variant's own
    /// canvas and audio seeds and strength, which is the part that differs.
    static func profile(at index: Int, variant: Int) -> DeviceProfile {
        let base = entries[screenPosition(index)].profile
        let id = variantID(at: index, variant: variant)
        return DeviceProfile(width: base.width, height: base.height, scale: base.scale, cores: base.cores,
                             canvasSeed: canvasSeed(forVariantID: id),
                             audioSeed: audioSeed(forVariantID: id),
                             canvasDensityHundredths: density(forVariant: id),
                             canvasStep: step(forVariant: id),
                             canvasTint: tint(forVariant: id),
                             textShiftBillionths: textShift(forVariant: id),
                             audioDriftBillionths: drift(forVariant: id),
                             audioGainBillionths: audioGain(forVariantID: id),
                             audioBaseLatencyMicroseconds: baseLatency(forVariantID: id),
                             storageOffsetGB: storageOffset(forVariant: id),
                             storageFillMegabytesPerDay: storageFill(forVariant: id),
                             gpu: base.gpu)
    }

    /// How much of a readback this unit shifts: **4.00% to 16.00%**, walked by
    /// 457 over 1,201 values of one hundredth of a percent (build #113; build
    /// #100 had 13 whole-percent values, so 76 variants shared one share). The
    /// 1,201 is prime and larger than the pool, so all 988 variants have their
    /// own density, and every variant's canvas strength triple is different.
    private static func density(forVariant id: Int) -> Int {
        400 + (id * 457) % 1201
    }

    /// **One to three steps**, cycling with the number (build #100, was seven
    /// to twenty-four by 23 over 18). They move up or down per pixel and are
    /// clamped at 0 and 255 instead of wrapped, so a step can never turn 254
    /// into 257 or 3 into 250. Real iPhones differ by a step or two, not by
    /// twenty-four.
    private static func step(forVariant id: Int) -> Int {
        1 + (id * 23) % 3
    }

    /// The most green or blue moves past red on a moved pixel: **0 to 2 steps**
    /// (build #100, was 0 to 6 by 37 over 7). Each of the two channels picks
    /// its own sign and adds the tint to only half of the moved pixels, so two
    /// Cellus of one model still differ in colour, but no constant rule ties
    /// the three channels together.
    private static func tint(forVariant id: Int) -> Int {
        (id * 37) % 3
    }

    /// How far this unit's text metrics are scaled: **−200,000 to +200,000
    /// billionths** (±0.02%), walked by 405 from the whole-pool number
    /// (build #100). Real iPhones differ in the last digits of `measureText`,
    /// so the shift stays small enough that no line break moves, and the walk
    /// gives every one of the 988 variants its own shift.
    private static func textShift(forVariant id: Int) -> Int {
        -200000 + (id * 405) % 400001
    }

    /// The audio drift: 5 to 44.018 millionths per sample, held in billionths
    /// and walked by 13,007 over 39,019 values (build #113; build #99 had 40
    /// whole-millionth values, so 25 variants shared one drift). The 39,019 is
    /// prime, so all 988 variants have their own drift.
    private static func drift(forVariant id: Int) -> Int {
        5_000 + (id * 13_007) % 39_019
    }

    /// How much this unit's rendered audio is scaled: -100 to +100.002
    /// millionths, a hundredth of a percent either way. Held in billionths and
    /// walked by 9,301 over 200,003 values (build #113; build #100 held whole
    /// millionths over 201 values, so 5 variants shared one gain). The 200,003
    /// is prime, so all 988 variants have their own gain, and no decimal
    /// separator of a locale ever reaches a page.
    private static func audioGain(forVariantID id: Int) -> Int {
        -100_000 + (id * 9_301) % 200_003
    }

    /// `AudioContext.baseLatency` in microseconds: 5,000 to 20,012, walked by
    /// 4,001 over 15,013 values (build #113). The 15,013 is prime, so all 988
    /// variants answer with their own latency; a fingerprint agent hashes it.
    private static func baseLatency(forVariantID id: Int) -> Int {
        5_000 + (id * 4_001) % 15_013
    }

    /// How full this unit's disk reads: 5 GB to 93 GB, walked by 9 over 89
    /// values, from the whole variant number (build #113; build #99 had 38
    /// values, so the storage pair repeated every 38 ids). 89 is prime, so the
    /// starting figure of every slot of a phone is different.
    private static func storageOffset(forVariant id: Int) -> Int {
        5 + (id * 9) % 89
    }

    /// What this unit takes in each day: 11 to 47 MB, walked by 13 over 37
    /// values, from the whole variant number (build #113; build #99 had 19
    /// values). 37 is prime and shares no factor with 89, so the pair (offset,
    /// fill) is different for all 988 variants.
    private static func storageFill(forVariant id: Int) -> Int {
        11 + (id * 13) % 37
    }

    /// The space this unit has used, in bytes, as of `now`: the share it held
    /// when the book was made, plus what it has taken in since.
    ///
    /// The growth moves in six-hour steps, not continuously, for the same reason
    /// the guards exist: a page can call `estimate()` twice in one visit, and a
    /// real phone answers the same figure both times unless something wrote to
    /// the disk. A step that is a few megabytes, three times a day, is what a
    /// phone that fills up looks like from the outside.
    ///
    /// The growth is capped at 90 GB, so a book that is years old still reports a
    /// figure a real iPhone could hold, and the quota never collapses.
    static func storageOffsetBytes(_ phone: DeviceProfile, since date: Date, now: Date = Date()) -> Int {
        let step = 6 * 60 * 60.0
        let steps = max(0, now.timeIntervalSince(date)) / step
        let filled = min(steps * Double(phone.storageFillMegabytesPerDay) / 4, 90 * 1_024)
        return Int((Double(phone.storageOffsetGB) * 1_024 + filled) * 1_048_576)
    }

    /// Seeds inside the range the patches' mixing step reads, and no two
    /// variants share one: the canvas seed is 2,000 + the number (build #99,
    /// was 1,000 + the number), the audio seed a walk over 4,000,000 numbers
    /// that starts at 4,000,000. The step, 18,913 (build #99, was 14,287), is
    /// odd and not a multiple of five, so it shares no factor with 4,000,000
    /// and the walk reaches every one of them before it repeats.
    /// Spreading it this way matters more than the range: with `4,000,000 + id`
    /// two neighbouring variants were neighbours in the same sequence, which is
    /// what made their noise look alike.
    ///
    /// The patches no longer use these numbers as a linear congruential state,
    /// where a double's rounded low bits dropped every seed onto one short
    /// cycle and two variants came out one pixel apart. They are mixed into a
    /// 32-bit xorshift now, which neighbouring seeds enter far apart.
    static func canvasSeed(forVariantID id: Int) -> Int { 2_000 + id }

    static func audioSeed(forVariantID id: Int) -> Int {
        4_000_000 + (id * 18_913) % 4_000_000
    }

    /// "iPhone 17 Pro Max · 440×956": the model and the screen it reports.
    static func label(at index: Int) -> String {
        let entry = entries[screenPosition(index)]
        return "\(entry.device) · \(entry.profile.width)×\(entry.profile.height)"
    }

    /// "iPhone 17 Pro Max · iOS 26.2": a row for the picker. A phone appears once
    /// per release it ran, so the release is what tells the rows apart.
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
    /// screen this app happens to run on.
    static var allPositions: [Int] { Array(entries.indices) }

    /// The models the picker offers, oldest first. Only these three phones have
    /// this screen, so they are the only rows it can show.
    private static let pickerModels: [String] = [
        "iPhone 16 Pro Max", "iPhone 17 Pro Max", "iPhone 18 Pro Max",
    ]

    /// What the picker lists, in the order it lists it.
    ///
    /// This is deliberately not `entries` in pool order. The pool is in the
    /// order slots were handed out, because a Cellu stores its phone as a
    /// position — sorting `entries` itself would move every saved Cellu onto
    /// another phone. This order is for reading only: the 16 Pro Max, then the
    /// 17 Pro Max, then the 18 Pro Max.
    static var pickerPositions: [Int] {
        let rank = Dictionary(pickerModels.enumerated().map { ($0.element, $0.offset) },
                              uniquingKeysWith: { first, _ in first })
        let offered = entries.indices
            .filter { rank[entries[$0].device] != nil && matchesThisScreen($0) }
        // No row is offered past the release this phone runs (build #62). A
        // pool that holds none at or below it — a phone older than the pool —
        // keeps the whole list rather than an empty one: an empty picker is a
        // screen the reader cannot use.
        let reachable = offered.filter { release(at: $0) <= installedRelease }
        return (reachable.isEmpty ? offered : reachable)
            .sorted { left, right in
                let leftRank = rank[entries[left].device] ?? 0
                let rightRank = rank[entries[right].device] ?? 0
                if leftRank != rightRank { return leftRank < rightRank }
                let leftRelease = release(at: left), rightRelease = release(at: right)
                if leftRelease != rightRelease { return leftRelease < rightRelease }
                return left < right
            }
    }

    /// The release this phone really runs, in the same number `release(at:)`
    /// gives (build #62). The picker never offers a newer one: a browser told
    /// iOS 27.2 on a phone that runs 18 is the plainest edited-release tell
    /// there is, and a page reads the release from the agent, from the feature
    /// holes and from the request itself.
    static var installedRelease: Int {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return version.majorVersion * 10_000 + version.minorVersion * 100 + version.patchVersion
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
                                            canvasDensityHundredths: 520, canvasStep: 5, canvasTint: 0,
                                            textShiftBillionths: 0,
                                            audioDriftBillionths: 2_000,
                                            audioGainBillionths: 0,
                                            audioBaseLatencyMicroseconds: 10_000,
                                            storageOffsetGB: 0, storageFillMegabytesPerDay: 0,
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
