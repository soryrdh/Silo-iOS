import Foundation

/// The anti-fingerprinting defaults new silos start with. They live in
/// Settings; each silo copies them when it is created and can then change its
/// own copy without touching the others.
struct FingerprintSettings: Codable, Equatable {
    var isEnabled = true
    var randomizeCanvas = true
    var obfuscateWebGL = true
    var obfuscateAudio = true
    var randomizeScreen = true
    var spoofHardware = true
    var obfuscateTimezone = true
    var obfuscateLocale = true
    var obfuscateUserAgent = true

    /// Whether a silo still carries exactly these settings, which is how a
    /// silo is known to be following Settings rather than its own copy.
    func matches(_ silo: Silo) -> Bool {
        silo.antiFingerprinting == isEnabled
            && silo.randomizeCanvas == randomizeCanvas
            && silo.obfuscateWebGL == obfuscateWebGL
            && silo.obfuscateAudio == obfuscateAudio
            && silo.randomizeScreen == randomizeScreen
            && silo.spoofHardware == spoofHardware
            && silo.obfuscateTimezone == obfuscateTimezone
            && silo.obfuscateLocale == obfuscateLocale
            && silo.obfuscateUserAgent == obfuscateUserAgent
    }

    func apply(to silo: inout Silo) {
        silo.antiFingerprinting = isEnabled
        silo.randomizeCanvas = randomizeCanvas
        silo.obfuscateWebGL = obfuscateWebGL
        silo.obfuscateAudio = obfuscateAudio
        silo.randomizeScreen = randomizeScreen
        silo.spoofHardware = spoofHardware
        silo.obfuscateTimezone = obfuscateTimezone
        silo.obfuscateLocale = obfuscateLocale
        silo.obfuscateUserAgent = obfuscateUserAgent
    }
}
