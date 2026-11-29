import SwiftUI

struct SiloEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    @State private var silo: Silo
    private let onSave: (Silo) -> Void

    private let locales = ["en_US", "en_GB", "en_CA", "de_DE", "fr_FR", "es_ES", "pt_BR", "ja_JP"]
    private let zones = ["UTC", "America/Toronto", "America/New_York", "America/Chicago",
                         "America/Los_Angeles", "Europe/London", "Europe/Berlin", "Europe/Paris",
                         "Asia/Tokyo", "Asia/Singapore", "Australia/Sydney"]

    init(title: String, silo: Silo, onSave: @escaping (Silo) -> Void) {
        self.title = title
        self.onSave = onSave
        _silo = State(initialValue: silo)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Silo") {
                    TextField("Name", text: $silo.name)
                    TextField("Home page", text: $silo.homeURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Picker("Search engine", selection: $silo.searchEngine) {
                        ForEach(SearchEngine.allCases) { engine in
                            Text(engine.title).tag(engine)
                        }
                    }
                    Toggle("Ephemeral (memory only)", isOn: $silo.isEphemeral)
                }

                Section("Colour") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(SiloPalette.colors, id: \.self) { hex in
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 30, height: 30)
                                    .overlay {
                                        if silo.colorHex == hex {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .onTapGesture { silo.colorHex = hex }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }

                Section {
                    Toggle("Block trackers and ads", isOn: $silo.blockTrackers)
                    Toggle("Block ping tracking", isOn: $silo.disablePing)
                } header: {
                    Text("Blocking")
                } footer: {
                    Text("Uses a built-in tracker list. Sites that break usually work with blocking turned off.")
                }

                Section {
                    Toggle("Anti-fingerprinting", isOn: $silo.antiFingerprinting)
                    Group {
                        Toggle("Randomise canvas", isOn: $silo.randomizeCanvas)
                        Toggle("Obfuscate WebGL", isOn: $silo.obfuscateWebGL)
                        Toggle("Obfuscate audio", isOn: $silo.obfuscateAudio)
                        Toggle("Randomise screen size", isOn: $silo.randomizeScreen)
                        Toggle("Spoof hardware", isOn: $silo.spoofHardware)
                        Toggle("Obfuscate time zone", isOn: $silo.obfuscateTimezone)
                        Toggle("Obfuscate locale", isOn: $silo.obfuscateLocale)
                        Toggle("Obfuscate user agent", isOn: $silo.obfuscateUserAgent)
                    }
                    .disabled(!silo.antiFingerprinting)
                } header: {
                    Text("Fingerprint")
                } footer: {
                    Text("Each silo gets its own stable set of values, so the same silo looks like the same device every visit while different silos look like different devices.")
                }

                Section("Device hardening") {
                    Toggle("Disable WebRTC", isOn: $silo.disableWebRTC)
                    Toggle("Disable WebGPU", isOn: $silo.disableWebGPU)
                    Toggle("Disable WebTransport", isOn: $silo.disableWebTransport)
                    Toggle("Disable Apple Pay", isOn: $silo.disableApplePay)
                    Toggle("Disable WebAuthn", isOn: $silo.disableWebAuthn)
                }

                Section {
                    Picker("Locale", selection: $silo.localeIdentifier) {
                        ForEach(locales, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("Time zone", selection: $silo.timeZoneIdentifier) {
                        ForEach(zones, id: \.self) { Text($0).tag($0) }
                    }
                } header: {
                    Text("Persona")
                } footer: {
                    Text("Sites see this locale and time zone instead of your real ones.")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(silo)
                        dismiss()
                    }
                    .disabled(silo.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
