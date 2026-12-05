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
                    Text("Blocks the bundled EasyList subset plus a built-in tracker list. Rules from easylist.to (CC BY-SA 3.0). Sites that break usually work with blocking turned off.")
                }
                .disabled(silo.compatibilityMode)

                Section {
                    // One tap back to the phone itself. The rest of this
                    // section describes a claimed phone, so it stands down
                    // while this is on.
                    Toggle("Use this device, like a normal browser", isOn: editing(\.deviceMode))
                        .disabled(silo.compatibilityMode)
                    Toggle("Spoof user agent", isOn: editing(\.spoofUserAgent))
                        .disabled(silo.compatibilityMode)
                    if silo.reportsSpoofedUserAgent {
                        // Every book picks the phone it claims. A new book is
                        // handed a random one, and any phone in the pool can be
                        // chosen here — while the book is being created too.
                        Picker("Reports as", selection: agentBinding) {
                            // Listed phone by phone from the iPhone X to the 18
                            // Pro Max, each phone's own releases together, so the
                            // list reads in the order the phones shipped.
                            ForEach(UserAgentPool.pickerPositions, id: \.self) { index in
                                Text(UserAgentPool.agentLabel(at: index)).tag(index)
                            }
                        }
                        .disabled(silo.compatibilityMode)
                        LabeledContent("Screen", value: reportedScreen)
                        LabeledContent("Cores", value: "\(UserAgentPool.profile(at: silo.userAgentIndex).cores)")
                        LabeledContent("GPU", value: "Apple GPU")
                        LabeledContent("Device ID") {
                            Text(silo.deviceIdentifier)
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        LabeledContent("Reports as", value: silo.deviceMode ? "This iPhone, as iOS reports it" : "This iPhone")
                    }
                } header: {
                    Text("Fingerprint")
                } footer: {
                    Text("The user agent, screen, pixel ratio, canvas, GPU, audio and core count are one phone's, so they always travel together: a Cellu that reports an iPhone reports that iPhone's hardware as well, and turning the agent off reports this phone as it really is. Use this device goes all the way: nothing at all is spoofed, and on the device's own connection the phone's own language and time zone are reported too. That Cellu still keeps its own cookies, history and sign-ins, but a page sees the same phone as Safari and as every other Cellu in this mode, so a fingerprinting service gives them all one visitor ID — it is a separate browser profile, not a separate device. Behind a proxy the language and time zone still follow the exit country, because one country's clock behind another country's address is a tell. A new Cellu is handed a random phone from the pool, and Reports as changes which one it claims — here, as the Cellu is created, or any time after. A site that checks the browser is told the phone you picked, with everything else left as iOS built it, so the check is answered instead of blocked. Every Cellu also derives its own Device ID from its identity and the phone it reports, and the canvas and audio signatures are seeded from it: two Cellus that report the same iPhone are still two different devices, the ID never repeats, it stays the same on every launch, and it changes when you change the phone. It is a number for telling Cellus apart — iOS gives no page a device ID, and Cellu does not invent one. This Cellu follows the defaults in Settings until you change one here; after that it keeps its own copy.")
                }

                Section {
                    Toggle("Block WebRTC leaks", isOn: $silo.disableWebRTC)
                    Toggle("Disable WebGPU", isOn: $silo.disableWebGPU)
                    Toggle("Block WebTransport", isOn: $silo.disableWebTransport)
                    Toggle("Disable Apple Pay", isOn: $silo.disableApplePay)
                    Toggle("Block WebAuthn", isOn: $silo.disableWebAuthn)
                } header: {
                    Text("Device hardening")
                } footer: {
                    Text("Each of these APIs stays visible to pages, because a browser missing one is itself a signal that it was edited. Blocking removes what the API would expose instead: WebRTC connections are relayed with no ICE servers, WebGPU is absent on a phone from before iOS 26 and left to the real adapter on one that has it, WebTransport refuses to open, WebAuthn refuses passkeys, and Apple Pay stays a constructor that will not pay. Password sign-in keeps working.")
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
                if proxy.region == nil {
                    Text("Open Proxies and run Detect exit region so this proxy's country is known.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Connection")
        } footer: {
            Text(connectionFooter)
        }
    }

    private var connectionFooter: String {
        if silo.proxyIDs.isEmpty {
            return "Traffic follows the device's own Wi-Fi or cellular connection."
        }
        if silo.proxyIDs.count == 1 {
            return "This Cellu's traffic goes through this proxy. Add a second one to rotate between them."
        }
        return "This Cellu rotates through the proxies you chose. Long-press the Cellu and choose Rotate Proxy to move to the next one."
    }

    /// What the Proxies row says without opening it.
    private var proxySelectionLabel: String {
        switch silo.proxyIDs.count {
        case 0: return "Direct connection"
        case 1: return "1"
        default:
            // A rotation that never leaves one country is named by it, which is
            // what picking a region's head in Proxies sets up.
            if let region = rotationRegion { return "\(region) · \(silo.proxyIDs.count)" }
            return "\(silo.proxyIDs.count) rotating"
        }
    }

    private var rotationRegion: String? {
        let codes = Set(silo.proxyIDs.compactMap { id in
            proxies.first { $0.id == id }?.region?.countryCode.uppercased()
        })
        guard codes.count == 1, let code = codes.first else { return nil }
        return proxies.first { $0.region?.countryCode.uppercased() == code }?.region?.countryName ?? code
    }

    private var compatibilitySection: some View {
        Section {
            Toggle("Compatibility mode",
                   isOn: Binding(get: { silo.compatibilityMode },
                                 set: { silo.compatibilityMode = $0 }))
        } header: {
            Text("Bot checks")
        } footer: {
            Text("Sites that ask \"verify you are human\" reject a browser whose canvas, screen size or user agent has been edited. When one of them answers with its check, Cellu reloads that page as a plain browser, so the check sees what the phone really is and passes; every other site keeps this Cellu's settings. Compatibility mode does it for every page.")
        }
    }

    private var personaSection: some View {
        Section {
            LabeledContent("Locale", value: resolved.localeIdentifier.replacingOccurrences(of: "_", with: "-"))
            LabeledContent("Time zone", value: resolved.timeZoneIdentifier)
        } header: {
            Text("Persona")
        } footer: {
            Text("The persona always follows the connection, so it can never disagree with where the traffic leaves from: \(personaSource). Change the route in Connection to change it.")
        }
    }

    private var personaSource: String {
        if let proxy = selectedProxy {
            return proxy.region == nil
                ? "this proxy has no detected exit region yet, so the Cellu's own values are used"
                : "the proxy's exit region"
        }
        return directRegion == nil
            ? "this device's own region is used until the connection's exit region is detected"
            : "this device's own connection"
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
