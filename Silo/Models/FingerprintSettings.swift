import Foundation

/// The anti-fingerprinting defaults new silos start with. They live in
/// Settings; each silo copies them when it is created and can then change its
/// own copy without touching the others.
struct FingerprintSettings: Codable, Equatable {
    var isEnabled = true

    /// A model every new Cellu reports, or `nil` for a phone from the pool.
    ///
    /// It is a default, not a promise: a book may only wear a phone whose
    /// screen is this phone's, so a model with a different screen is not worn
    /// (see `UserAgentPool.screenMatchedPositions(ofModel:)`). Each new Cellu
    /// that wears it still takes its own canvas and audio slot, so two of them
    /// are two visitors of the same model, never one.
    var pinnedModel: String? = nil

    // Everything here describes one device, and the user agent is the first
    // thing a page reads, so a spoofed page always reports a spoofed phone:
    // turning any of these on turns Spoof user agent on with it.
    var randomizeCanvas = true { didSet { if randomizeCanvas { spoofUserAgentFlag = true } } }
    var obfuscateWebGL = true { didSet { if obfuscateWebGL { spoofUserAgentFlag = true } } }
    var obfuscateAudio = true { didSet { if obfuscateAudio { spoofUserAgentFlag = true } } }
    var randomizeScreen = true { didSet { if randomizeScreen { spoofUserAgentFlag = true } } }
    var spoofHardware = true { didSet { if spoofHardware { spoofUserAgentFlag = true } } }

    // The user agent switch is stored behind an optional too: settings saved by
    // earlier builds had no key and always spoofed.
    private(set) var spoofUserAgentFlag: Bool? = nil

    /// Off leaves WebKit's own user agent, the one this phone really sends, and
    /// clears the spoofs that describe a device other than this one.
    var spoofUserAgent: Bool {
        get { spoofUserAgentFlag ?? true }
        set {
            spoofUserAgentFlag = newValue
            isEnabled = newValue
            randomizeCanvas = newValue
            obfuscateWebGL = newValue
            obfuscateAudio = newValue
            randomizeScreen = newValue
            spoofHardware = newValue
        }
    }

    // Device hardening. Stored behind optionals so settings saved by earlier
    // builds, which had no hardening keys, still decode.
    private(set) var disableWebRTCFlag: Bool? = nil
    private(set) var disableWebGPUFlag: Bool? = nil
    private(set) var disableWebTransportFlag: Bool? = nil
    private(set) var disableApplePayFlag: Bool? = nil
    private(set) var disableWebAuthnFlag: Bool? = nil

    var disableWebRTC: Bool {
        get { disableWebRTCFlag ?? true }
        set { disableWebRTCFlag = newValue }
    }

    var disableWebGPU: Bool {
        get { disableWebGPUFlag ?? true }
        set { disableWebGPUFlag = newValue }
    }

    var disableWebTransport: Bool {
        get { disableWebTransportFlag ?? true }
        set { disableWebTransportFlag = newValue }
    }

    var disableApplePay: Bool {
        get { disableApplePayFlag ?? true }
        set { disableApplePayFlag = newValue }
    }

    /// Kept so a settings file written by an earlier build still decodes. A
    /// real iPhone supports passkeys, so this build no longer refuses them: the
    /// refusal was a stronger tell than the privacy it bought.
    var disableWebAuthn: Bool {
        get { disableWebAuthnFlag ?? true }
        set { disableWebAuthnFlag = newValue }
    }

    /// Whether a silo still carries exactly these settings, which is how a
    /// silo is known to be following Settings rather than its own copy.
    func matches(_ silo: Silo) -> Bool {
        silo.antiFingerprinting == isEnabled
            && silo.randomizeCanvas == randomizeCanvas
            && silo.obfuscateWebGL == obfuscateWebGL
            && silo.obfuscateAudio == obfuscateAudio
            && silo.randomizeScreen == randomizeScreen
            && silo.spoofHardware == spoofHardware
            && silo.spoofUserAgent == spoofUserAgent
            && silo.disableWebRTC == disableWebRTC
            && silo.disableWebGPU == disableWebGPU
            && silo.disableWebTransport == disableWebTransport
            && silo.disableApplePay == disableApplePay
            && silo.disableWebAuthn == disableWebAuthn
    }

    func apply(to silo: inout Silo) {
        silo.antiFingerprinting = isEnabled
        silo.randomizeCanvas = randomizeCanvas
        silo.obfuscateWebGL = obfuscateWebGL
        silo.obfuscateAudio = obfuscateAudio
        silo.randomizeScreen = randomizeScreen
        silo.spoofHardware = spoofHardware
        // Last, so a settings copy with the user agent off clears the spoofs
        // above instead of the other way round.
        silo.spoofUserAgent = spoofUserAgent
        silo.disableWebRTC = disableWebRTC
        silo.disableWebGPU = disableWebGPU
        silo.disableWebTransport = disableWebTransport
        silo.disableApplePay = disableApplePay
        silo.disableWebAuthn = disableWebAuthn
    }
}
