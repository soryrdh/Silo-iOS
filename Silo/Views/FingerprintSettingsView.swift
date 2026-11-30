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
                Text("A book that spoofs its user agent reports the screen, pixel ratio, canvas readback, GPU constants, audio signature and core count of the phone that agent names, because a page reads all of them and they have to describe one device. Turning the agent off reports this phone as it really is. Locale, language and time zone always stay the book's own. New books start with these settings; each book keeps its own copy, so open a book's editor afterwards to change that one without affecting the others.")
            }

            Section {
                Toggle("Disable WebRTC", isOn: fingerprintToggle(\.disableWebRTC))
                Toggle("Disable WebGPU", isOn: fingerprintToggle(\.disableWebGPU))
                Toggle("Disable WebTransport", isOn: fingerprintToggle(\.disableWebTransport))
                Toggle("Disable Apple Pay", isOn: fingerprintToggle(\.disableApplePay))
                Toggle("Disable WebAuthn", isOn: fingerprintToggle(\.disableWebAuthn))
            } header: {
                Text("Device hardening")
            } footer: {
                Text("WebRTC can reveal your real address behind a proxy, and these APIs add ways to recognise the device. They stay on independently of Anti-fingerprinting, and a book's editor can turn any of them off for that book alone.")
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
