import Foundation

/// One silo: an isolated browsing identity. Each silo owns its own WebKit data
/// store (cookies, localStorage, IndexedDB, caches), its own search engine, its
/// own locale/timezone and its own anti-fingerprinting configuration.
struct Silo: Identifiable, Codable, Hashable {
    var id: UUID = UUID()

    // Identity
    var name: String = "New Silo"
    var colorHex: String = "#0091FF"
    var homeURL: String = "https://duckduckgo.com"
    var searchEngine: SearchEngine = .duckduckgo
    var createdAt: Date = Date()

    /// Stable identifier of the WebKit data store. Kept across edits so a silo
    /// does not lose its cookies when it is renamed or recoloured.
    var storageID: UUID = UUID()

    /// Ephemeral silos live in memory only and lose everything on relaunch.
    var isEphemeral: Bool = false

    // Blocking
    var blockTrackers: Bool = true
    var disablePing: Bool = true

    // Anti-fingerprinting
    var antiFingerprinting: Bool = true
    var randomizeCanvas: Bool = true
    var obfuscateWebGL: Bool = true
    var obfuscateAudio: Bool = true
    var randomizeScreen: Bool = true
    var spoofHardware: Bool = true
    var obfuscateTimezone: Bool = true
    var obfuscateLocale: Bool = true
    var obfuscateUserAgent: Bool = true

    // Hardening
    var disableWebRTC: Bool = true
    var disableWebGPU: Bool = true
    var disableWebTransport: Bool = true
    var disableApplePay: Bool = true
    var disableWebAuthn: Bool = true

    // Per-silo persona
    var localeIdentifier: String = "en_US"
    var timeZoneIdentifier: String = "UTC"

    /// Deterministic seed so a silo keeps one consistent "device" between
    /// launches while every silo looks different from every other one.
    var fingerprintSeed: Int {
        var hash = 5381
        for scalar in storageID.uuidString.unicodeScalars {
            hash = (hash &* 33) &+ Int(scalar.value)
        }
        return abs(hash % 100003) + 1
    }

    var acceptLanguage: String {
        let parts = localeIdentifier.split(separator: "_")
        guard let language = parts.first else { return "en-US,en;q=0.9" }
        let region = parts.count > 1 ? "-" + parts[1] : ""
        let tag = language + region
        return "\(tag),\(language);q=0.9"
    }

    /// A frozen, generic Safari user agent. Browsers that report the real OS
    /// version hand out extra entropy for no benefit.
    static let frozenUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
}

enum SiloPalette {
    static let colors: [String] = [
        "#0091FF", "#5E5CE6", "#FF375F", "#FF9F0A",
        "#30D158", "#40C8E0", "#BF5AF2", "#8E8E93"
    ]
}
