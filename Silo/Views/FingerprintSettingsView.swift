import SwiftUI

/// The anti-fingerprinting defaults new silos are created with. Kept on its own
/// screen so Settings stays a short list.
struct FingerprintSettingsView: View {
    @EnvironmentObject private var store: SiloStore

    var body: some View {
        Form {
            Section {
                Toggle("Spoof user agent", isOn: fingerprintToggle(\.spoofUserAgent))
                LabeledContent("Agents", value: "\(UserAgentPool.count) iPhones")
            } header: {
                Text("Anti-Fingerprinting")
            } footer: {
                Text("A Cellu that spoofs its user agent reports the screen, pixel ratio, canvas readback, GPU constants, audio signature and core count of the phone that agent names, because a page reads all of them and they have to describe one device. Turning the agent off reports this phone as it really is. Locale, language and time zone always stay the Cellu's own. New Cellu start with these settings; each Cellu keeps its own copy, so open a Cellu's editor afterwards to change that one without affecting the others.")
            }

            Section {
                Toggle("Block WebRTC leaks", isOn: fingerprintToggle(\.disableWebRTC))
                Toggle("Disable WebGPU", isOn: fingerprintToggle(\.disableWebGPU))
                Toggle("Block WebTransport", isOn: fingerprintToggle(\.disableWebTransport))
                Toggle("Disable Apple Pay", isOn: fingerprintToggle(\.disableApplePay))
                Toggle("Block WebAuthn", isOn: fingerprintToggle(\.disableWebAuthn))
            } header: {
                Text("Device hardening")
            } footer: {
                Text("Each of these APIs stays visible to pages, because a browser missing one is itself a signal that it was edited. Blocking removes what the API would expose instead: WebRTC connections are relayed with no ICE servers, WebGPU is absent on a phone from before iOS 26 and left to the real adapter on one that has it, WebTransport refuses to open, WebAuthn refuses passkeys, and Apple Pay is removed. Password sign-in keeps working. They stay on independently of Anti-fingerprinting, and a Cellu's editor can turn any of them off for that Cellu alone.")
            }
        }
        .navigationTitle("Anti-Fingerprinting")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func fingerprintToggle(_ keyPath: WritableKeyPath<FingerprintSettings, Bool>) -> Binding<Bool> {
        Binding(get: { store.fingerprintDefaults[keyPath: keyPath] },
                set: { value in
                    var settings = store.fingerprintDefaults
                    settings[keyPath: keyPath] = value
                    store.setFingerprintDefaults(settings)
                })
    }
}
