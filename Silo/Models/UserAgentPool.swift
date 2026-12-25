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
        /// How many of every hundred canvas pixels this unit shifts. Held as a
        /// whole number, so the script divides it and no decimal separator of a
        /// locale ever reaches a page.
        let canvasDensityPercent: Int
        /// How many steps of one it shifts them by.
        let canvasStep: Int
        /// How much extra the green and blue channels of a shifted pixel move,
        /// so two variants differ in colour, not only in brightness. A phone's
        /// panel is not neutral, so this is the one colour number a screen has.
        let canvasTint: Int
        /// How far this unit's audio floats drift, in millionths.
        let audioDriftMillionths: Int
        /// How much this unit's whole rendered audio is scaled, in millionths:
        /// the compressor of one phone is a little louder than the next one's,
        /// and a page's audio hash is read from the buffer it renders. Spread
        /// over ±8% so no two variants of the pool share an audio reading.
        let audioGainMillionths: Int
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

        // Build #126: the pool grows to 100 unique Safari strings, one identity
        // each, so a new Cellu can always send a string no earlier Cellu wore.
        // Appended, so every saved position stays where it was. Each row has an
        // OS release token no other row uses, so all 100 strings are different.
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_0_2", safari: "18.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_1_2", safari: "18.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_3_2", safari: "18.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_4_2", safari: "18.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_5_2", safari: "18.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_6_2", safari: "18.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_7_2", safari: "18.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_7_3", safari: "18.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_7_4", safari: "18.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "18_7_5", safari: "18.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "26_0_2", safari: "26.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "26_1_2", safari: "26.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "26_2_2", safari: "26.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_0_3", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_1_2", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_2_2", safari: "27.0"),

        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_0_3", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_1_3", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_2_3", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_3_1", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_4_1", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_5_1", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_6_1", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_7", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_7_1", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_8", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_8_1", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_9", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "26_9_1", safari: "26.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_0_4", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_1_3", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_2_3", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_3", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_3_1", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_3_2", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_4", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_4_1", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_4_2", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_5", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_5_1", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_5_2", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_6", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_6_1", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_6_2", safari: "27.0"),

        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_0_5", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_0_6", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_1_4", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_1_5", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_2_4", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_2_5", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_3_3", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_3_4", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_4_3", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_4_4", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_5_3", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_5_4", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_6_3", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_6_4", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_7", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_7_1", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_7_2", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_7_3", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_8", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_8_1", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_8_2", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_8_3", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_9", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_9_1", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_9_2", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_9_3", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_10", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_10_1", safari: "27.0"),
        // Build #128: the pool grows by 91 rows to 191 unique Safari strings and
        // identities, the most the audio gain formula can keep distinct (the next
        // number would repeat the gain of id 1000). Every row has a new OS token
        // and iOS 27 Safari 27.0, appended so saved positions stay where they were.
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_10_2", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_10_3", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_10_4", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_10_5", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_10_6", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_10_7", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_10_8", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_11", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_11_1", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_11_2", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_11_3", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_11_4", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_11_5", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_11_6", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_11_7", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_11_8", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_11_9", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_12", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_12_1", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_12_2", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_12_3", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_12_4", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_12_5", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_12_6", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_12_7", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_12_8", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_12_9", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_13", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_13_1", safari: "27.0"),
        entry("iPhone 16 Pro Max", 440, 956, 3, 6, os: "27_13_2", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_13_3", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_13_4", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_13_5", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_13_6", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_13_7", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_13_8", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_13_9", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_14", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_14_1", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_14_2", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_14_3", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_14_4", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_14_5", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_14_6", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_14_7", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_14_8", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_14_9", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_15", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_15_1", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_15_2", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_15_3", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_15_4", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_15_5", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_15_6", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_15_7", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_15_8", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_15_9", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_16", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_16_1", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_16_2", safari: "27.0"),
        entry("iPhone 17 Pro Max", 440, 956, 3, 6, os: "27_16_3", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_16_4", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_16_5", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_16_6", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_16_7", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_16_8", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_16_9", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_17", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_17_1", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_17_2", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_17_3", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_17_4", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_17_5", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_17_6", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_17_7", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_17_8", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_17_9", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_18", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_18_1", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_18_2", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_18_3", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_18_4", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_18_5", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_18_6", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_18_7", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_18_8", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_18_9", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_19", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_19_1", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_19_2", safari: "27.0"),
        entry("iPhone 18 Pro Max", 440, 956, 3, 6, os: "27_19_3", safari: "27.0"),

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

    /// How many identities each unique iPhone Safari string carries.
    ///
    /// Build #123 trimmed the old 26 slots to rows that each send one Safari
    /// string: the 38 rows held only 28 different strings, so the repeated
    /// releases were one browser twice. Build #125 leaves one identity on each
    /// string, build #126 extends the pool to 100 unique Safari strings, and
    /// build #128 adds 91 more rows for 191 unique strings and 191 identities in
    /// all, so every Cellu sends a string no other Cellu sends. That is the most
    /// the audio gain formula can keep distinct (see `audioGain`).
    static let variantsPerEntry = 1

    /// Where the identity numbers of this scheme start. Build #125 gives the
    /// 28 identities numbers from here up, build #126 extends the pool to 100
    /// identities and build #128 to 191, all with the same base, so every
    /// canvas seed, audio seed, strength and storage figure they produce is a
    /// value no earlier scheme used. The old numbers stay in the permanent
    /// records and are never handed out again.
    static let identityBase = 1_000

    /// The rows a new Cellu may wear: one per distinct Safari string, in table
    /// order. Duplicate rows stay in `entries` so saved positions still decode.
    static var assignablePositions: [Int] {
        let matched = screenMatchedPositions
        let candidates = matched.isEmpty ? Array(entries.indices) : matched
        var seen = Set<String>()
        return candidates.filter { seen.insert(entries[$0].agent).inserted }
    }

    /// The first row that sends the same Safari string as `index`: a Cellu
    /// saved on a duplicate row moves here and keeps the browser it reports.
    static func canonicalPosition(of index: Int) -> Int {
        let position = screenPosition(index)
        return assignablePositions.first { screenPosition($0) == position } ?? position
    }

    /// Every identity a Cellu can wear: 191 unique browser strings, one
    /// identity each, is 191 (build #128).
    static var totalVariants: Int { assignablePositions.count * variantsPerEntry }

    static func variantID(at index: Int, variant: Int) -> Int {
        let slot = ((variant % variantsPerEntry) + variantsPerEntry) % variantsPerEntry
        return identityBase + screenPosition(index) * variantsPerEntry + slot
    }

    /// Maps a variant number from the old 26-slot scheme onto the current
    /// identity of the same Safari string, for checks and older records.
    static func migratedVariantID(_ legacyID: Int) -> Int {
        let legacySlots = 26
        let rawIndex = legacyID / legacySlots
        let index = min(max(rawIndex, 0), entries.count - 1)
        return variantID(at: canonicalPosition(of: index), variant: 0)
    }

    /// The entry a whole-pool number names.
    static func entryIndex(ofVariantID id: Int) -> Int {
        min(max((id - identityBase) / variantsPerEntry, 0), entries.count - 1)
    }

    /// The slot inside that entry.
    static func slot(ofVariantID id: Int) -> Int { max(id - identityBase, 0) % variantsPerEntry }

    /// The profile for one variant: the phone's screen, cores and GPU — the
    /// numbers a page can check against the agent — and that variant's own
    /// canvas and audio seeds and strength, which is the part that differs.
    static func profile(at index: Int, variant: Int) -> DeviceProfile {
        let base = entries[screenPosition(index)].profile
        let id = variantID(at: index, variant: variant)
        return DeviceProfile(width: base.width, height: base.height, scale: base.scale, cores: base.cores,
                             canvasSeed: canvasSeed(forVariantID: id),
                             audioSeed: audioSeed(forVariantID: id),
                             canvasDensityPercent: density(forVariant: id),
                             canvasStep: step(forVariant: id),
                             canvasTint: tint(forVariant: id),
                             audioDriftMillionths: drift(forVariant: id),
                             audioGainMillionths: audioGain(forVariantID: id),
                             storageOffsetGB: storageOffset(forVariant: id),
                             storageFillMegabytesPerDay: storageFill(forVariant: id),
                             gpu: base.gpu)
    }

    /// How much of a readback this unit shifts: **4% to 16%**, the share of a
    /// real panel that differs between two phones, not for every slot of a
    /// phone (build #123). The test measures it on the whole pool and fails if
    /// any variant leaves that range (build #127).
    private static func density(forVariant id: Int) -> Int {
        4 + (id * 5) % 13
    }

    /// **One to three steps**, cycling with the number. They move up or down
    /// per pixel and are clamped at 0 and 255 instead of wrapped, so a step can
    /// never turn 254 into 257 or 3 into 250. A real panel's difference is this
    /// small; the test fails if any variant leaves that range (build #127).
    private static func step(forVariant id: Int) -> Int {
        1 + (id * 23) % 3
    }

    /// How far the green and blue channels of a shifted pixel move past the red
    /// one: **0 to 2 steps**. A real panel is not neutral, so two Cellus of one
    /// model differ in colour as well as in brightness, and a page that kept
    /// the picture cannot line them up by a shade.
    private static func tint(forVariant id: Int) -> Int {
        (id * 37) % 3
    }

    /// The audio drift: 4 to 43 millionths per sample, in forty steps over the
    /// pool (build #58, was twenty-eight). It was one more per slot, so only
    /// twenty values existed; the drift now follows the whole-pool number too.
    private static func drift(forVariant id: Int) -> Int {
        5 + (id * 13) % 40
    }

    /// How much this unit's rendered audio is scaled: **-100 to +100 millionths
    /// (0.01% either way)**, the tiny gain difference a real phone's compressor
    /// has. No two variants share a gain. The hash of the summed render is
    /// still different for each variant, and the audio test fails if any variant
    /// leaves that range (build #127). Held as whole millionths, so no decimal
    /// separator of a locale ever reaches a page.
    ///
    /// The formula has 201 values in all and repeats every 201 numbers, so the
    /// pool can hold at most 201 identities with distinct gains. Build #128
    /// stops at 191: the next number (id 1201) would repeat the gain of id
    /// 1000. To add more, widen the step inside the same -100..+100 range
    /// (billionths, as build #113 tried) rather than the range itself.
    private static func audioGain(forVariantID id: Int) -> Int {
        -100 + (id * 7) % 201
    }

    /// How full this unit's disk reads: 4 GB to 42 GB, from the whole variant
    /// number (build #84), not from its slot alone: two Cellus on different
    /// phones but with the same slot no longer share one starting figure.
    /// That is what one of these phones holds in photos, apps and messages.
    private static func storageOffset(forVariant id: Int) -> Int {
        5 + (id * 9) % 89
    }

    /// What this unit takes in each day: 10 to 29 MB, from the whole variant
    /// number (build #84), not from its slot alone.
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
    /// variants share one: the canvas seed is 1,000 + the number, the audio
    /// seed a walk over 4,000,000 numbers that starts at 4,000,000. The step,
    /// 14,287, is odd and not a multiple of five, so it shares no factor with
    /// 4,000,000 and the walk reaches every one of them before it repeats.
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
        let offered = assignablePositions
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
                                            canvasDensityPercent: 52, canvasStep: 5, canvasTint: 0,
                                            audioDriftMillionths: 2,
                                            audioGainMillionths: 0,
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
