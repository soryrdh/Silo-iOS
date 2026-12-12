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
                Toggle("Every new Cellu reports the \(UserAgentPool.pinnedModelName)", isOn: pinnedModelToggle)
                    .disabled(!store.fingerprintDefaults.spoofUserAgent)
            } header: {
                Text("Anti-Fingerprinting")
            } footer: {
                Text("On, each new Cellu reports that phone, and each one still takes its own canvas and audio, so every new Cellu is its own visitor. The screen stays this phone's own, so the phone is only used when its screen matches this one.")
            }

            Section {
                // Always on since build #49: a Cellu that answered with the
                // phone's own address was one device to a page behind any proxy.
                Toggle("Block WebRTC leaks", isOn: .constant(true))
                    .disabled(true)
                Toggle("Disable WebGPU", isOn: fingerprintToggle(\.disableWebGPU))
                Toggle("Block WebTransport", isOn: fingerprintToggle(\.disableWebTransport))
                Toggle("Disable Apple Pay", isOn: fingerprintToggle(\.disableApplePay))
            } header: {
                Text("Device hardening")
            }
        }
        .navigationTitle("Anti-Fingerprinting")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// On pins every new Cellu to one model, off lets the pool pick again.
    private var pinnedModelToggle: Binding<Bool> {
        Binding(get: { store.fingerprintDefaults.pinnedModel != nil },
                set: { on in
                    var settings = store.fingerprintDefaults
                    settings.pinnedModel = on ? UserAgentPool.pinnedModelName : nil
                    store.setFingerprintDefaults(settings)
                })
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
