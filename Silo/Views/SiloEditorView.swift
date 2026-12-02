import SwiftUI
import UIKit

struct SiloEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    @State private var silo: Silo
    private let proxies: [ProxySettings]
    /// Detected exit region of the device's own connection, for silos with no
    /// proxy. Persona follows it the same way it follows a proxy's region.
    private let directRegion: ProxyRegion?
    /// Shown only by the Links screen, where the book being edited is the one a
    /// tapped link builds: it decides whether that book is kept afterwards.
    private let linksDelete: Binding<Bool>?
    private let onSave: (Silo) -> Void

    init(title: String, silo: Silo, proxies: [ProxySettings], directRegion: ProxyRegion? = nil,
         linksDelete: Binding<Bool>? = nil,
         onSave: @escaping (Silo) -> Void) {
        self.title = title
        self.proxies = proxies
        self.directRegion = directRegion
        self.linksDelete = linksDelete
        self.onSave = onSave
        _silo = State(initialValue: silo)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let linksDelete {
                    Section {
                        Toggle("Delete the Cellu when I leave it", isOn: linksDelete)
                    } header: {
                        Text("Tapped links")
                    }
                }

                Section("Cellu") {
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
                    // Attribution for the bundled EasyList subset; CC BY-SA 3.0
                    // obliges us to keep the credit visible somewhere.
                    Text("Rules from easylist.to (CC BY-SA 3.0).")
                }
                .disabled(silo.compatibilityMode)

                Section {
                    Toggle("Spoof user agent", isOn: editing(\.spoofUserAgent))
                        .disabled(silo.compatibilityMode)
                    if silo.reportsSpoofedUserAgent {
                        // Every book picks the phone it claims. A new book is
                        // handed a random one, and any phone in the pool can be
                        // chosen here — while the book is being created too.
                        Picker("Reports as", selection: agentBinding) {
                            ForEach(UserAgentPool.allPositions, id: \.self) { index in
                                Text(UserAgentPool.agentLabel(at: index)).tag(index)
                            }
                        }
                        .disabled(silo.compatibilityMode)
                        LabeledContent("Screen", value: reportedScreen)
                        LabeledContent("Cores", value: "\(UserAgentPool.profile(at: silo.userAgentIndex).cores)")
                        LabeledContent("GPU", value: "Apple GPU")
                    } else {
                        LabeledContent("Reports as", value: "This iPhone")
                    }
                } header: {
                    Text("Fingerprint")
                }

                Section {
                    Toggle("Block WebRTC leaks", isOn: $silo.disableWebRTC)
                    Toggle("Disable WebGPU", isOn: $silo.disableWebGPU)
                    Toggle("Block WebTransport", isOn: $silo.disableWebTransport)
                    Toggle("Disable Apple Pay", isOn: $silo.disableApplePay)
                    Toggle("Block WebAuthn", isOn: $silo.disableWebAuthn)
                } header: {
                    Text("Device hardening")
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

    /// Any change in the Fingerprint section takes the book off the Settings
    /// defaults, so what was chosen here — including the phone a brand-new book
    /// claims — is the book's own afterwards.
    private func editing<Value>(_ keyPath: WritableKeyPath<Silo, Value>) -> Binding<Value> {
        Binding(get: { silo[keyPath: keyPath] },
                set: { value in
                    silo.usesFingerprintDefaults = false
                    silo[keyPath: keyPath] = value
                })
    }

    /// The phone picker. Choosing a phone by hand also marks it as chosen, so
    /// launch-time de-duplication never takes it away.
    private var agentBinding: Binding<Int> {
        Binding(get: { silo.userAgentIndex },
                set: { value in
                    silo.usesFingerprintDefaults = false
                    silo.userAgentChosen = true
                    silo.userAgentIndex = value
                })
    }

    private var connectionSection: some View {
        Section {
            NavigationLink {
                SiloProxiesView(silo: $silo)
            } label: {
                LabeledContent("Proxies", value: proxySelectionLabel)
            }

            if let proxy = selectedProxy {
                LabeledContent("Now using", value: proxy.name)
                LabeledContent("Exit region", value: proxy.regionLabel)
            }
        } header: {
            Text("Connection")
        }
    }

    /// What the Proxies row says without opening it.
    private var proxySelectionLabel: String {
        switch silo.proxyIDs.count {
        case 0: return "None"
        case 1: return "1"
        default: return "\(silo.proxyIDs.count) rotating"
        }
    }

    private var compatibilitySection: some View {
        Section {
            Toggle("Compatibility mode",
                   isOn: Binding(get: { silo.compatibilityMode },
                                 set: { silo.compatibilityMode = $0 }))
        } header: {
            Text("Bot checks")
        }
    }

    private var personaSection: some View {
        Section {
            LabeledContent("Locale", value: resolved.localeIdentifier.replacingOccurrences(of: "_", with: "-"))
            LabeledContent("Time zone", value: resolved.timeZoneIdentifier)
        } header: {
            Text("Persona")
        }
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
        }
    }

    // MARK: - Derived


    /// The screen and pixel ratio of the phone this book reports.
    private var reportedScreen: String {
        let phone = UserAgentPool.profile(at: silo.userAgentIndex)
        return "\(phone.width)×\(phone.height) · \(phone.scale)×"
    }

    private var selectedProxy: ProxySettings? {
        guard let id = silo.activeProxyID else { return nil }
        return proxies.first { $0.id == id }
    }

    private var resolved: Silo {
        silo.matched(to: selectedProxy, directRegion: directRegion)
    }

    private var languageName: String {
        let tag = resolved.localeIdentifier.replacingOccurrences(of: "_", with: "-")
        return Locale.current.localizedString(forIdentifier: tag) ?? tag
    }

    private var keyboardLanguage: String {
        // Same persona the pages get, so the keyboard cannot disagree with it.
        let tag = resolved.localeIdentifier.replacingOccurrences(of: "_", with: "-")
        return Locale.current.localizedString(forIdentifier: tag) ?? tag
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
