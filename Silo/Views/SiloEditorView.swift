import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SiloEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    @State private var silo: Silo
    private let proxies: [ProxySettings]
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
    /// Only a new Cellu imports cookies: an existing one already has its own,
    /// and reading them from a file is what a new one needs to start signed in.
    private let canImportCookies: Bool
    private let onSave: (Silo) -> Void

    @State private var showCookieReader = false
    @State private var showCookieList = false
    @State private var cookieMessage: CookieMessage?
    /// Set when Detect now was tapped, so the footer says an answer is coming.
    @State private var detectRequested = false

    struct CookieMessage: Identifiable {
        let id = UUID()
        let text: String
    }

    init(title: String, silo: Silo, proxies: [ProxySettings], directRegion: ProxyRegion? = nil,
         phoneTunnel: PhoneTunnel? = nil,
         linksDelete: Binding<Bool>? = nil,
         matchConnection: Binding<Bool>? = nil,
         detectExit: (() -> Void)? = nil,
         canImportCookies: Bool = false,
         onSave: @escaping (Silo) -> Void) {
        self.title = title
        self.proxies = proxies
        self.directRegion = directRegion
        self.phoneTunnel = phoneTunnel
        self.linksDelete = linksDelete
        self.matchConnection = matchConnection
        self.detectExit = detectExit
        self.canImportCookies = canImportCookies
        self.onSave = onSave
        _silo = State(initialValue: silo)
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

                if canImportCookies {
                    cookieSection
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
                            Text(silo.deviceIdentifier)
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        LabeledContent("Reports as", value: silo.deviceMode ? "This iPhone, as iOS reports it" : "This iPhone")
                    }
                } header: {
                    Text("Fingerprint")
                }

                Section {
                    Toggle("Block WebRTC leaks", isOn: $silo.disableWebRTC)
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

    // MARK: - Cookies

    /// What the imported file will bring, in one line. Built piece by piece:
    /// one long expression is more than the type checker will take.
    private var importSummary: String {
        guard !silo.pendingCookies.isEmpty else { return "Choose a .cellu-cookies.json file" }
        var parts = ["\(silo.pendingCookies.count) cookies"]
        if let cache = silo.pendingCache {
            parts.append("\(cache.files.count) cached files")
        }
        if let storage = silo.pendingSiteStorage {
            parts.append("\(storage.hosts.count) sites' saved sign-ins")
        }
        if let history = silo.pendingHistory {
            parts.append("\(history.count) pages of history")
        }
        return parts.joined(separator: ", ")
    }

    /// The file is only read here; the cookies reach the Cellu's store when the
    /// Cellu is saved, because a Cellu has no store until it does.
    private var cookieSection: some View {
        Section {
            Button {
                showCookieReader = true
            } label: {
                LabeledContent("Import Cookies and Cache") {
                    Text(importSummary)
                        .foregroundStyle(.secondary)
                }
            }

            if !silo.pendingCookies.isEmpty {
                Button {
                    showCookieList = true
                } label: {
                    Text("View Cookies")
                }
                Button(role: .destructive) {
                    silo.pendingCookies = []
                    silo.pendingCache = nil
                    silo.pendingSiteStorage = nil
                    silo.pendingHistory = nil
                } label: {
                    Text("Remove Imported Cookies and Cache")
                }
            }
        } header: {
            Text("Cookies")
        }
        .fileImporter(isPresented: $showCookieReader,
                      allowedContentTypes: [.json, .item],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                readCookieFile(url)
            case .failure(let error):
                cookieMessage = CookieMessage(text: "The file could not be opened: \(error.localizedDescription)")
            }
        }
        .sheet(item: $cookieMessage) { message in
            NavigationStack {
                List {
                    Text(message.text)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .navigationTitle("Cookies")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("OK") { cookieMessage = nil }
                    }
                }
            }
        }
        .sheet(isPresented: $showCookieList) {
            CookieListView(cookies: silo.pendingCookies)
        }
    }

    /// Reads the picked file as a Cellu cookie export. A file from anywhere is
    /// read only as data, so nothing it contains can run in the Cellu.
    private func readCookieFile(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            // A cookie file is a few kilobytes; one carrying a cache is capped
            // by CelluCacheArchive. Anything larger is not an export, and is
            // refused before it is read into memory.
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            if let size = values.fileSize, size > CelluCacheArchive.exportByteCap {
                cookieMessage = CookieMessage(text: "This file is too large to be a Cellu cookie export.")
                return
            }
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let file = try decoder.decode(CelluCookies.File.self, from: data)
            guard file.format == CelluCookies.format || file.format == CelluCookies.cacheFormat else {
                cookieMessage = CookieMessage(text: "This is not a cookie file Cellu wrote. Pick a .cellu-cookies.json file exported from a Cellu.")
                return
            }
            let usable = file.cookies.filter { CelluCookies.makeCookie(from: $0) != nil }
            guard !usable.isEmpty else {
                cookieMessage = CookieMessage(text: "The file has no cookies in it that this build can use.")
                return
            }
            silo.pendingCookies = usable
            // The cache travels with the cookies and is written by the store
            // once the Cellu it belongs to exists.
            silo.pendingCache = file.cache
            // Sites that keep their sign-in in the page rather than in a
            // cookie: localStorage, session storage and IndexedDB.
            silo.pendingSiteStorage = file.siteStorage
            // The pages the file's Cellu had visited, newest first. They reach
            // the new Cellu's history when the Cellu is saved.
            silo.pendingHistory = file.history
            let skipped = file.cookies.count - usable.count
            let cached = file.cache.map { " and \($0.usableFiles.count) cached files" } ?? ""
            let stored = file.siteStorage.map { " and \($0.hosts.count) sites' saved sign-ins" } ?? ""
            let pages = file.history.map { " and \($0.count) pages of history" } ?? ""
            if skipped > 0 {
                cookieMessage = CookieMessage(text: "Imported \(usable.count) cookies\(cached)\(stored)\(pages). \(skipped) could not be used because they have no name or no site.")
            }
        } catch {
            cookieMessage = CookieMessage(text: "This is not a cookie file Cellu wrote. Pick a .cellu-cookies.json file exported from a Cellu.")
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
            if selectedProxy == nil {
                LabeledContent("Location", value: exitLocationValue)
                if silo.matchesConnection, detectExit != nil {
                    Button("Detect now") {
                        detectExit?()
                        detectRequested = true
                    }
                }
            }
        } header: {
            Text("Persona")
        } footer: {
            if selectedProxy == nil, let note = exitLocationNote {
                Text(note)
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
