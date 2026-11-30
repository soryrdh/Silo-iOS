import SwiftUI

/// The anti-fingerprinting defaults new silos are created with. Kept on its own
/// screen so Settings stays a short list.
struct FingerprintSettingsView: View {
    @EnvironmentObject private var store: SiloStore

    var body: some View {
        Form {
            Section {
                Toggle("Anti-fingerprinting", isOn: fingerprintToggle(\.isEnabled))
                Group {
                    Toggle("Randomise canvas", isOn: fingerprintToggle(\.randomizeCanvas))
                    Toggle("Obfuscate WebGL", isOn: fingerprintToggle(\.obfuscateWebGL))
                    Toggle("Obfuscate audio", isOn: fingerprintToggle(\.obfuscateAudio))
                    Toggle("Randomise screen size", isOn: fingerprintToggle(\.randomizeScreen))
                    Toggle("Spoof hardware", isOn: fingerprintToggle(\.spoofHardware))
                    Toggle("Obfuscate time zone", isOn: fingerprintToggle(\.obfuscateTimezone))
                    Toggle("Obfuscate locale", isOn: fingerprintToggle(\.obfuscateLocale))
                    Toggle("Obfuscate user agent", isOn: fingerprintToggle(\.obfuscateUserAgent))
                }
                .disabled(!store.fingerprintDefaults.isEnabled)
            } header: {
                Text("Anti-Fingerprinting")
            } footer: {
                Text("New silos start with these settings. Each silo keeps its own copy, so open a silo's editor afterwards to change that one without affecting the others.")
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
