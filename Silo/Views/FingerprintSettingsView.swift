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
            }

            Section {
                Toggle("Block WebRTC leaks", isOn: fingerprintToggle(\.disableWebRTC))
                Toggle("Disable WebGPU", isOn: fingerprintToggle(\.disableWebGPU))
                Toggle("Block WebTransport", isOn: fingerprintToggle(\.disableWebTransport))
                Toggle("Disable Apple Pay", isOn: fingerprintToggle(\.disableApplePay))
                Toggle("Block WebAuthn", isOn: fingerprintToggle(\.disableWebAuthn))
            } header: {
                Text("Device hardening")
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
