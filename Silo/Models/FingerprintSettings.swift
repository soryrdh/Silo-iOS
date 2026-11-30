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

    // The user agent switch is stored behind an optional too: settings saved by
    // earlier builds had no key and always spoofed.
    private(set) var spoofUserAgentFlag: Bool? = nil

    /// Off leaves WebKit's own user agent, the one this phone really sends.
    var spoofUserAgent: Bool {
        get { spoofUserAgentFlag ?? true }
        set { spoofUserAgentFlag = newValue }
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
        silo.spoofUserAgent = spoofUserAgent
        silo.disableWebRTC = disableWebRTC
        silo.disableWebGPU = disableWebGPU
        silo.disableWebTransport = disableWebTransport
        silo.disableApplePay = disableApplePay
        silo.disableWebAuthn = disableWebAuthn
    }
}
