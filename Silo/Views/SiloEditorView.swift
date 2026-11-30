import SwiftUI
import UIKit

struct SiloEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    /// A new silo takes its anti-fingerprinting settings from Settings, so the
    /// section only appears once the silo exists and can be edited on its own.
    private let isNew: Bool
    @State private var silo: Silo
    private let proxies: [ProxySettings]
    private let onSave: (Silo) -> Void

    private let locales = ["en_US", "en_GB", "en_CA", "de_DE", "fr_FR", "es_ES", "pt_BR", "ja_JP"]
    private let zones = ["UTC", "America/Toronto", "America/New_York", "America/Chicago",
                         "America/Los_Angeles", "Europe/London", "Europe/Berlin", "Europe/Paris",
                         "Asia/Tokyo", "Asia/Singapore", "Australia/Sydney"]

    init(title: String, silo: Silo, proxies: [ProxySettings], isNew: Bool = false, onSave: @escaping (Silo) -> Void) {
        self.title = title
        self.isNew = isNew
        self.proxies = proxies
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

                connectionSection
                compatibilitySection

                Section {
                    Toggle("Block trackers and ads", isOn: $silo.blockTrackers)
                    Toggle("Block ping tracking", isOn: $silo.disablePing)
                } header: {
                    Text("Blocking")
                } footer: {
                    Text("Uses a built-in tracker list. Sites that break usually work with blocking turned off.")
                }
                .disabled(silo.compatibilityMode)

                if !isNew {
                    Section {
                        LabeledContent("Reports as", value: UserAgentPool.device(at: silo.userAgentIndex))
                        Toggle("Anti-fingerprinting", isOn: $silo.antiFingerprinting)
                        Group {
                            Toggle("Randomise canvas", isOn: $silo.randomizeCanvas)
                            Toggle("Obfuscate WebGL", isOn: $silo.obfuscateWebGL)
                            Toggle("Obfuscate audio", isOn: $silo.obfuscateAudio)
                            Toggle("Randomise screen size", isOn: $silo.randomizeScreen)
                            Toggle("Spoof hardware", isOn: $silo.spoofHardware)
                        }
                        .disabled(!silo.antiFingerprinting || silo.compatibilityMode)
                    } header: {
                        Text("Fingerprint")
                    } footer: {
                        Text("Each silo gets its own stable set of values, so the same silo looks like the same device every visit while different silos look like different devices. This silo follows the defaults in Settings until you change one here; after that it keeps its own copy.")
                    }
                }

                Section("Device hardening") {
                    Toggle("Disable WebRTC", isOn: $silo.disableWebRTC)
                    Toggle("Disable WebGPU", isOn: $silo.disableWebGPU)
                    Toggle("Disable WebTransport", isOn: $silo.disableWebTransport)
                    Toggle("Disable Apple Pay", isOn: $silo.disableApplePay)
                    Toggle("Disable WebAuthn", isOn: $silo.disableWebAuthn)
                }

                personaSection
                languageSection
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

    // MARK: - Sections

    private var connectionSection: some View {
        Section {
            Picker("Route", selection: $silo.proxyID) {
                Text("This device's connection").tag(UUID?.none)
                ForEach(proxies) { proxy in
                    Text(proxy.name).tag(UUID?.some(proxy.id))
                }
            }

            if let proxy = selectedProxy {
                LabeledContent("Server", value: proxy.summary)
                LabeledContent("Exit region", value: proxy.regionLabel)
                if proxy.region == nil {
                    Text("Open Proxies and run Detect exit region so this proxy's country is known.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle("Match time zone, language and locale to the connection",
                   isOn: Binding(get: { silo.matchesConnection },
                                 set: { silo.matchesConnection = $0 }))
        } header: {
            Text("Connection")
        } footer: {
            Text(selectedProxy == nil
                 ? "Traffic follows the device's own Wi-Fi or cellular connection."
                 : "This silo's traffic goes through the proxy. Other silos are unaffected.")
        }
    }

    private var compatibilitySection: some View {
        Section {
            Toggle("Compatibility mode",
                   isOn: Binding(get: { silo.compatibilityMode },
                                 set: { silo.compatibilityMode = $0 }))
        } header: {
            Text("Bot checks")
        } footer: {
            Text("Sites that ask \"verify you are human\" reject a browser whose canvas, screen size or user agent has been edited, and can stall when the page's scripts are blocked. Compatibility mode turns all of that off for this silo and keeps only the language and time zone that match the connection.")
        }
    }

    private var personaSection: some View {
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
            Text(followsConnection
                 ? "Sites see this locale and time zone instead of your real ones, matched to \(selectedProxy == nil ? "this device's own connection" : "the proxy's exit region"). Turn off Match in Connection to choose them yourself."
                 : "Sites see this locale and time zone instead of your real ones.")
        }
        .disabled(followsConnection)
    }

    private var languageSection: some View {
        Section {
            LabeledContent("Language", value: languageName)
            LabeledContent("Keyboard language", value: keyboardLanguage)
            Button("Open keyboard settings") {
                openKeyboardSettings()
            }
        } header: {
            Text("Language")
        } footer: {
            Text("Pages receive this language in Accept-Language and in navigator.language. The address bar asks the keyboard for the same language. iOS only offers keyboards you have added in Settings, so add it there to type in it.")
        }
    }

    // MARK: - Derived

    private var selectedProxy: ProxySettings? {
        guard let id = silo.proxyID else { return nil }
        return proxies.first { $0.id == id }
    }

    /// Whether the connection decides the persona, which is what browsing uses
    /// whenever the match toggle is on and the region is known.
    private var followsConnection: Bool {
        guard silo.matchesConnection else { return false }
        if selectedProxy != nil { return selectedProxy?.region != nil }
        return RegionMap.deviceCountryCode != nil
    }

    private var resolved: Silo {
        silo.matched(to: selectedProxy)
    }

    private var languageName: String {
        let tag = resolved.localeIdentifier.replacingOccurrences(of: "_", with: "-")
        return Locale.current.localizedString(forIdentifier: tag) ?? tag
    }

    private var keyboardLanguage: String {
        if let code = selectedProxy?.region?.countryCode,
           let name = RegionMap.keyboardLanguage(for: code) {
            return name
        }
        if selectedProxy == nil, let code = RegionMap.deviceCountryCode,
           let name = RegionMap.keyboardLanguage(for: code) {
            return name
        }
        // Same source as the language, so the two cannot disagree.
        let language = resolved.localeIdentifier.split(separator: "_").first.map(String.init) ?? "en"
        return Locale.current.localizedString(forIdentifier: language) ?? language
    }

    private func openKeyboardSettings() {
        guard let url = URL(string: "App-Prefs:root=General&path=Keyboard/KEYBOARDS") else { return }
        if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        } else if let settings = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(settings)
        }
    }
}
