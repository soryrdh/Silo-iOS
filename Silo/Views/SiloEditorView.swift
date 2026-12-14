import SwiftUI
import UIKit

struct SiloEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    @State private var silo: Silo
    /// The saved proxies, held here as a copy so a proxy whose exit is detected
    /// from the Persona section shows its new country without closing the sheet.
    @State private var proxies: [ProxySettings]
    /// Detected exit region of the device's own connection, for silos with no
    /// proxy. Persona follows it the same way it follows a proxy's region.
    private let directRegion: ProxyRegion?
    /// What this phone does with its own traffic. A direct Cellu follows the
    /// tunnel's exit, so the persona section says where that exit is and why it
    /// may not be the phone's own country.
    private let phoneTunnel: PhoneTunnel?
    /// Shown only by the Links screen, where the book being edited is the one a
    /// tapped link builds: it decides whether that book is kept afterwards.
    private let linksDelete: Binding<Bool>?
    /// Shown only by the Links screen as well: it decides whether a Cellu that
    /// is not proxied may ask a third party where the connection exits.
    private let matchConnection: Binding<Bool>?
    /// Asks where this phone's own connection exits right now, for the Detect
    /// now button in the Persona section. Without it the row only reports.
    private let detectExit: (() -> Void)?
    /// Saves a proxy whose exit was detected from the Persona section, so the
    /// answer outlives the editor and every Cellu that uses the proxy follows it.
    private let onProxyDetected: ((ProxySettings) -> Void)?
    private let onSave: (Silo) -> Void

    /// Set when Detect now was tapped, so the footer says an answer is coming.
    @State private var detectRequested = false
    /// True while the selected proxy is being asked where it exits.
    @State private var detectingProxy = false
    /// The probe's answer or its reason, shown under the Persona rows.
    @State private var proxyDetectNote: String?

    init(title: String, silo: Silo, proxies: [ProxySettings], directRegion: ProxyRegion? = nil,
         phoneTunnel: PhoneTunnel? = nil,
         linksDelete: Binding<Bool>? = nil,
         matchConnection: Binding<Bool>? = nil,
         detectExit: (() -> Void)? = nil,
         onProxyDetected: ((ProxySettings) -> Void)? = nil,
         onSave: @escaping (Silo) -> Void) {
        self.title = title
        self.directRegion = directRegion
        self.phoneTunnel = phoneTunnel
        self.linksDelete = linksDelete
        self.matchConnection = matchConnection
        self.detectExit = detectExit
        self.onProxyDetected = onProxyDetected
        self.onSave = onSave
        _silo = State(initialValue: silo)
        _proxies = State(initialValue: proxies)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let linksDelete {
                    Section {
                        Toggle("Delete the Cellu when I leave it", isOn: linksDelete)
                        if let matchConnection {
                            Toggle("Match language and time zone to my connection",
                                   isOn: matchConnection)
                        }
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
                            Text(silo.deviceIDLabel)
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        LabeledContent("Reports as", value: silo.deviceMode ? "This iPhone, as iOS reports it" : "This iPhone")
                        // What a fingerprinting service makes of this book. The
                        // canvas and audio noise is the book's own, so two Cellus
                        // are two visitors even when both report this phone.
                        LabeledContent("Visitor ID", value: visitorIDValue)
                    }
                } header: {
                    Text("Fingerprint")
                }

                Section {
                    // Always on since build #49, for the same reason.
                    Toggle("Block WebRTC leaks", isOn: .constant(true))
                        .disabled(true)
                    Toggle("Disable WebGPU", isOn: $silo.disableWebGPU)
                    Toggle("Block WebTransport", isOn: $silo.disableWebTransport)
                    Toggle("Disable Apple Pay", isOn: $silo.disableApplePay)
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

    /// What a fingerprinting service makes of this book, in the words the row
    /// has room for.
    private var visitorIDValue: String {
        // Device mode turns the privacy layer off by design, and still takes the
        // book's own canvas and audio noise, so it is checked before the layer.
        guard !silo.compatibilityMode else { return "Plain WebKit" }
        return silo.deviceMode || silo.antiFingerprinting ? "This Cellu's own" : "This iPhone's own"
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
        }
    }

    private var personaSection: some View {
        Section {
            // A Cellu on its own connection chooses whether it follows where
            // that connection leaves from. On, a VPN moves the persona with it;
            // off, this phone's own language and time zone are kept.
            if selectedProxy == nil {
                Toggle("Detect the exit region",
                       isOn: Binding(get: { silo.matchesConnection },
                                     set: { silo.matchesConnection = $0 }))
            }
            LabeledContent("Locale", value: resolved.localeIdentifier.replacingOccurrences(of: "_", with: "-"))
            LabeledContent("Time zone", value: resolved.timeZoneIdentifier)
            LabeledContent("Location", value: personaLocationValue)
            // One button for either kind of connection. With a proxy selected it
            // asks that proxy where it exits and sets the Cellu to match; a
            // direct Cellu asks the phone's own connection, as before.
            if selectedProxy != nil || (silo.matchesConnection && detectExit != nil) {
                Button {
                    if let proxy = selectedProxy {
                        detect(proxy)
                    } else {
                        detectExit?()
                        detectRequested = true
                    }
                } label: {
                    HStack(spacing: 8) {
                        if detectingProxy { ProgressView() }
                        Text("Detect now")
                    }
                }
                .disabled(detectingProxy || !(selectedProxy?.isUsable ?? true))
            }
        } header: {
            Text("Persona")
        } footer: {
            if let proxyDetectNote {
                Text(proxyDetectNote)
            } else if selectedProxy != nil {
                Text("Detect now asks this proxy where it exits, then sets the locale, time zone and location below from that answer.")
            } else if let note = exitLocationNote {
                Text(note)
            }
        }
    }

    /// The place this Cellu says it is: the proxy's exit country when one is
    /// selected, else the phone's own connection.
    private var personaLocationValue: String {
        if let proxy = selectedProxy {
            return proxy.regionLabel
        }
        return exitLocationValue
    }

    /// Asks the selected proxy where it exits and makes this Cellu match the
    /// answer: the proxy keeps the detected region, and the Cellu's own locale
    /// and zone are set from it so both agree even if the proxy is removed.
    private func detect(_ proxy: ProxySettings) {
        guard !detectingProxy else { return }
        detectingProxy = true
        proxyDetectNote = nil
        ProxyProbe.detect(proxy) { result in
            detectingProxy = false
            switch result {
            case .success(let region):
                var updated = proxy
                updated.region = region
                updated.lastChecked = Date()
                proxies = proxies.map { $0.id == updated.id ? updated : $0 }
                silo.matchesConnection = true
                let matched = silo.matched(to: updated, directRegion: directRegion)
                silo.localeIdentifier = matched.localeIdentifier
                silo.timeZoneIdentifier = matched.timeZoneIdentifier
                onProxyDetected?(updated)
                let place = region.countryName ?? region.countryCode
                proxyDetectNote = "Detected \(place). The locale, time zone and location now match this proxy's exit."
            case .failure(let error):
                proxyDetectNote = error.message
            }
        }
    }

    /// The country a direct Cellu leaves from: the one the probe named for this
    /// phone's own connection, or nothing yet.
    private var exitLocationValue: String {
        guard silo.matchesConnection else { return "Not used" }
        guard let region = directRegion else { return "Not detected yet" }
        return region.countryName ?? region.countryCode
    }

    /// Why that country may not be the one the reader is standing in, and what
    /// the switch above does.
    private var exitLocationNote: String? {
        guard silo.matchesConnection else {
            return "This Cellu keeps this phone's own language and time zone. Turn Detect the exit region on to follow where the connection leaves from, a VPN included."
        }
        if let tunnel = phoneTunnel, tunnel.isActive, let summary = tunnel.summary {
            return summary + ". This is where the tunnel exits, not this phone's own country."
        }
        if directRegion == nil {
            if detectRequested {
                return "Cellu is asking where this connection exits. This screen shows the answer the next time it opens."
            }
            return "Cellu has not detected where this connection exits. Tap Detect now. Until it answers, this Cellu uses this phone's own language and time zone."
        }
        return "Language, time zone and keyboard follow this country. Cellu asks again when the phone's VPN or proxy changes."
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
