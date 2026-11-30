import SwiftUI

/// The anti-fingerprinting defaults new silos are created with. Kept on its own
/// screen so Settings stays a short list.
struct FingerprintSettingsView: View {
    @EnvironmentObject private var store: SiloStore

    var body: some View {
        Form {
            Section {
                Toggle("Spoof user agent", isOn: fingerprintToggle(\.spoofUserAgent))
                Toggle("Anti-fingerprinting", isOn: fingerprintToggle(\.isEnabled))
                Group {
                    Toggle("Randomise canvas", isOn: fingerprintToggle(\.randomizeCanvas))
                    Toggle("Obfuscate WebGL", isOn: fingerprintToggle(\.obfuscateWebGL))
                    Toggle("Obfuscate audio", isOn: fingerprintToggle(\.obfuscateAudio))
                    Toggle("Randomise screen size", isOn: fingerprintToggle(\.randomizeScreen))
                    Toggle("Spoof hardware", isOn: fingerprintToggle(\.spoofHardware))
                }
                .disabled(!store.fingerprintDefaults.isEnabled)
            } header: {
                Text("Anti-Fingerprinting")
            } footer: {
                Text("Locale, language and time zone always stay the book's own. Spoof user agent gives a book one of the pool's iPhones; with it off WebKit sends its own agent, the phone it really runs on, and some sites may show an unsupported-browser notice. New books start with these settings; each book keeps its own copy, so open a book's editor afterwards to change that one without affecting the others.")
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
