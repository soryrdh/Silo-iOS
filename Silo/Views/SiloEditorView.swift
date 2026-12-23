import SwiftUI
import UIKit

struct SiloEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    @State private var silo: Silo
    /// The store, watched so a proxy added or edited from the Proxies screen
    /// shows up here at once, and a detected exit region is read live (build 82).
    @ObservedObject private var store: SiloStore
    /// Shown only by the Links screen, where the book being edited is the one a
    /// tapped link builds: it decides whether that book is kept afterwards.
    private let linksDelete: Binding<Bool>?
    /// Shown only by the Links screen as well: it decides whether a Cellu that
    /// is not proxied may ask a third party where the connection exits.
    private let matchConnection: Binding<Bool>?
    private let onSave: (Silo) -> Void

    /// True while the selected proxy is being asked where it exits.
    @State private var detectingProxy = false
    /// True while this phone's own connection is being asked where it exits.
    @State private var detectingDirect = false
    /// The probe's answer or its reason, shown under the Persona rows.
    @State private var proxyDetectNote: String?
    @State private var directNote: String?

    init(title: String, silo: Silo, store: SiloStore,
         linksDelete: Binding<Bool>? = nil,
         matchConnection: Binding<Bool>? = nil,
         onSave: @escaping (Silo) -> Void) {
        self.title = title
        _store = ObservedObject(wrappedValue: store)
        self.linksDelete = linksDelete
        self.matchConnection = matchConnection
        self.onSave = onSave
        _silo = State(initialValue: silo)
    }

    /// Detected exit region of the device's own connection, for silos with no
    /// proxy. Read from the store so the Persona rows change as soon as Detect
    /// now gets an answer (build 82).
    private var directRegion: ProxyRegion? { store.directRegion }

    /// What this phone does with its own traffic. A direct Cellu follows the
    /// tunnel's exit, so the persona section says where that exit is and why it
    /// may not be the phone's own country.
    private var phoneTunnel: PhoneTunnel? { store.phoneTunnel }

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
                        // chosen here — while the book is being created too —
                        // except one another Cellu already reports (build #84).
                        Picker("Reports as", selection: agentBinding) {
                            // Listed phone by phone from the iPhone X to the 18
                            // Pro Max, each phone's own releases together, so the
                            // list reads in the order the phones shipped.
                            ForEach(phoneChoices, id: \.self) { index in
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
                trustpilotSection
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
    /// launch-time repair keeps it while no other Cellu reports the same one.
    private var agentBinding: Binding<Int> {
        Binding(get: { silo.userAgentIndex },
                set: { value in
                    silo.usesFingerprintDefaults = false
                    silo.userAgentChosen = true
                    silo.userAgentIndex = value
                })
    }

    /// The phones this book can report: the pool rows no other Cellu already
    /// reports (build #84). The book's own row stays in the list so the picker
    /// always finds its selection.
    private var phoneChoices: [Int] {
        let taken = Set(store.silos
            .filter { $0.id != silo.id }
            .map { UserAgentPool.agent(at: $0.userAgentIndex) })
        return UserAgentPool.pickerPositions.filter {
            $0 == silo.userAgentIndex || !taken.contains(UserAgentPool.agent(at: $0))
        }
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
        } footer: {
            // A proxy ticked on two Cellus is one network to a site such as
            // AWS WAF (build 93).
            let warnings = store.sharedProxyWarnings(for: silo)
            if !warnings.isEmpty {
                Label(warnings.joined(separator: " "), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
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
            store.proxies.first { $0.id == id }?.region?.countryCode.uppercased()
        })
        guard codes.count == 1, let code = codes.first else { return nil }
        return store.proxies.first { $0.region?.countryCode.uppercased() == code }?.region?.countryName ?? code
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
            if selectedProxy != nil || silo.matchesConnection {
                Button {
                    if let proxy = selectedProxy {
                        detect(proxy)
                    } else {
                        detectDirect()
                    }
                } label: {
                    HStack(spacing: 8) {
                        if detectingProxy || detectingDirect { ProgressView() }
                        Text("Detect now")
                    }
                }
                .disabled(detectingProxy || detectingDirect || !(selectedProxy?.isUsable ?? true))
            }
        } header: {
            Text("Persona")
        } footer: {
            if let proxyDetectNote {
                Text(proxyDetectNote)
            } else if selectedProxy != nil {
                Text("Detect now asks this proxy where it exits, then sets the locale, time zone and location below from that answer.")
            } else if detectingDirect {
                Text("Cellu is asking where this connection exits.")
            } else if let directNote {
                Text(directNote)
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
        directNote = nil
        ProxyProbe.detect(proxy) { result in
            detectingProxy = false
            switch result {
            case .success(let region):
                var updated = proxy
                updated.region = region
                updated.lastChecked = Date()
                silo.matchesConnection = true
                let matched = silo.matched(to: updated, directRegion: directRegion)
                silo.localeIdentifier = matched.localeIdentifier
                silo.timeZoneIdentifier = matched.timeZoneIdentifier
                store.updateProxy(updated)
                let place = region.placeLabel
                proxyDetectNote = "Detected \(place). The locale, time zone and location now match this proxy's exit."
            case .failure(let error):
                proxyDetectNote = error.message
            }
        }
    }

    /// Asks this phone's own connection where it exits and shows the answer or
    /// the reason under the Persona rows, so Detect now is never silent (build 82).
    private func detectDirect() {
        guard !detectingDirect else { return }
        detectingDirect = true
        directNote = nil
        proxyDetectNote = nil
        store.detectDirectRegion(force: true) { error in
            detectingDirect = false
            if let error {
                directNote = error.message
            } else if let region = store.directRegion {
                directNote = "Detected \(region.placeLabel). The locale, time zone and location now match this connection's exit."
            } else {
                directNote = "Cellu did not detect where this connection exits. Tap Detect now to try again."
            }
        }
    }

    /// The country a direct Cellu leaves from: the one the probe named for this
    /// phone's own connection, or nothing yet.
    private var exitLocationValue: String {
        guard silo.matchesConnection else { return "Not used" }
        guard let region = directRegion else { return "Not detected yet" }
        return region.placeLabel
    }

    /// Why that country may not be the one the reader is standing in, and what
    /// the switch above does.
    private var exitLocationNote: String? {
        guard silo.matchesConnection else {
            return "This Cellu keeps a fixed neutral language and time zone and does not ask where the connection leaves from. Turn Detect the exit region on to follow where the connection leaves from, a VPN included."
        }
        if let tunnel = phoneTunnel, tunnel.isActive, let summary = tunnel.summary {
            return summary + ". This is where the tunnel exits, not this phone's own country."
        }
        if directRegion == nil {
            return "Cellu has not detected where this connection exits. Tap Detect now. Until it answers, this Cellu does not open a page."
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

    // MARK: - Trustpilot

    /// The Trustpilot block: what the public Trustpilot page for this Cellu's
    /// home domain says. It sits in its own section, apart from the Cellu's own
    /// details above, and it is read after Save.
    @ViewBuilder
    private var trustpilotSection: some View {
        let key = silo.id.uuidString
        let details = store.trustpilot[key]
        let reading = store.trustpilotReading.contains(key)
        Section {
            if reading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Reading Trustpilot for \(trustpilotDomain)…")
                        .foregroundStyle(.secondary)
                }
            } else if let details {
                trustpilotRows(details)
            } else {
                Text("Not read yet. Save this Cellu to read the Trustpilot page of \(trustpilotDomain).")
                    .foregroundStyle(.secondary)
            }
            Button("Read Trustpilot again") {
                store.readTrustpilot(for: silo)
            }
            .disabled(reading || trustpilotDomain.isEmpty)
        } header: {
            Text("Trustpilot")
        } footer: {
            if let details, !reading {
                Text("Read \(details.readAt.formatted(date: .abbreviated, time: .shortened)). Kept apart from this Cellu's own details; the full raw response is kept with the block.")
            } else {
                Text("Read from this phone after Save, from the public page trustpilot.com/review/\(trustpilotDomain).")
            }
        }
    }

    private var trustpilotDomain: String {
        TrustpilotParser.domain(from: silo.homeURL)
    }

    @ViewBuilder
    private func trustpilotRows(_ details: TrustpilotDetails) -> some View {
        switch details.state {
        case .failed:
            Label(details.message ?? "The Trustpilot read failed.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        case .notFound:
            Text(details.message ?? "Trustpilot has no profile for this domain.")
                .foregroundStyle(.secondary)
        case .found:
            if let score = details.score {
                trustpilotScoreRows(score)
            }
            if let profile = details.profile {
                trustpilotProfileRows(profile)
            }
            trustpilotReviewRows(details.reviews)
        }
        if details.rawResponse != nil || details.rawPageData != nil || !details.rawStructuredData.isEmpty {
            NavigationLink {
                TrustpilotRawView(details: details)
            } label: {
                LabeledContent("Raw response", value: details.rawResponse.map { "\($0.count) characters" } ?? "Kept")
            }
        }
    }

    @ViewBuilder
    private func trustpilotScoreRows(_ score: TrustpilotScore) -> some View {
        if let value = score.trustScore ?? score.ratingValue {
            LabeledContent("Trust score", value: number(value, fraction: 0...2))
        }
        if let value = score.ratingValue, score.trustScore != nil {
            LabeledContent("Rating value", value: number(value, fraction: 0...2))
        }
        if let value = score.stars {
            LabeledContent("Stars", value: number(value, fraction: 0...2))
        }
        if let count = score.numberOfReviews ?? score.reviewCount {
            LabeledContent("Reviews", value: count.formatted())
        }
        if let count = score.reviewCount, let other = score.numberOfReviews, count != other {
            LabeledContent("Review count (structured data)", value: count.formatted())
        }
        if let value = score.bestRating {
            LabeledContent("Best rating", value: number(value, fraction: 0...1))
        }
        if let value = score.worstRating {
            LabeledContent("Worst rating", value: number(value, fraction: 0...1))
        }
        let stars = score.distribution.keys.sorted { (Int($0) ?? 0) > (Int($1) ?? 0) }
        if !stars.isEmpty {
            let total = score.distribution.values.reduce(0, +)
            ForEach(stars, id: \.self) { star in
                if let count = score.distribution[star] {
                    let share = total > 0 ? Double(count) / Double(total) : 0
                    LabeledContent("\(star) star\(star == "1" ? "" : "s")",
                                   value: "\(count.formatted()) · \(share.formatted(.percent.precision(.fractionLength(0...1))))")
                }
            }
        }
    }

    private func number(_ value: Double, fraction: ClosedRange<Int>) -> String {
        value.formatted(.number.precision(.fractionLength(fraction)))
    }

    @ViewBuilder
    private func trustpilotProfileRows(_ profile: TrustpilotProfile) -> some View {
        if let value = profile.displayName {
            LabeledContent("Business", value: value)
        }
        if let value = profile.identifyingName {
            LabeledContent("Trustpilot name", value: value)
        }
        if let value = profile.websiteURL {
            LabeledContent("Website", value: value)
        }
        if let value = profile.isClaimed {
            LabeledContent("Claimed", value: value ? "Yes" : "No")
        }
        if let value = profile.isVerified {
            LabeledContent("Verified", value: value ? "Yes" : "No")
        }
        if !profile.categories.isEmpty {
            LabeledContent("Categories", value: profile.categories.joined(separator: ", "))
        }
        ForEach(profile.fields) { field in
            LabeledContent(field.name, value: field.value)
        }
    }

    @ViewBuilder
    private func trustpilotReviewRows(_ reviews: [TrustpilotReview]) -> some View {
        if !reviews.isEmpty {
            LabeledContent("Reviews on the page", value: reviews.count.formatted())
            ForEach(reviews) { review in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(review.rating.map { "\($0) / 5" } ?? "No rating")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        if review.isVerified == true {
                            Label("Verified", systemImage: "checkmark.seal.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let title = review.title, !title.isEmpty {
                        Text(title)
                            .font(.subheadline)
                    }
                    if let text = review.text, !text.isEmpty {
                        Text(text)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Text(reviewAuthorLine(review))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let reply = review.replyText, !reply.isEmpty {
                        Text("Reply: \(reply)")
                            .font(.footnote)
                    }
                    ForEach(review.fields) { field in
                        Text("\(field.name): \(field.value)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func reviewAuthorLine(_ review: TrustpilotReview) -> String {
        var parts: [String] = []
        if let name = review.authorName { parts.append(name) }
        if let country = review.authorCountry { parts.append(country) }
        if let count = review.authorReviewCount { parts.append("\(count) reviews") }
        if let date = review.publishedDate ?? review.updatedDate { parts.append(date) }
        return parts.joined(separator: " · ")
    }

    // MARK: - Derived


    /// The screen and pixel ratio of the phone this book reports.
    private var reportedScreen: String {
        let phone = UserAgentPool.profile(at: silo.userAgentIndex)
        return "\(phone.width)×\(phone.height) · \(phone.scale)×"
    }

    private var selectedProxy: ProxySettings? {
        guard let id = silo.activeProxyID else { return nil }
        return store.proxies.first { $0.id == id }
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

/// The raw answers Trustpilot sent, shown as they came: the page data, the
/// structured data and the whole HTML. They sit beside the parsed block so a
/// field the parser does not name yet is still there to read.
private struct TrustpilotRawView: View {
    let details: TrustpilotDetails

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Source").font(.headline)
                    Text("Domain: \(details.domain)")
                    Text("Address: \(details.sourceURL)")
                    Text("Read: \(details.readAt.formatted(date: .abbreviated, time: .shortened))")
                    if let message = details.message {
                        Text(message).foregroundStyle(.orange)
                    }
                }
                .font(.caption)
                if let data = details.rawPageData, !data.isEmpty {
                    Text("Page data (__NEXT_DATA__)").font(.headline)
                    RawTextView(text: data)
                }
                if !details.rawStructuredData.isEmpty {
                    Text("Structured data (JSON-LD)").font(.headline)
                    ForEach(Array(details.rawStructuredData.enumerated()), id: \.offset) { _, block in
                        RawTextView(text: block)
                    }
                }
                if let raw = details.rawResponse, !raw.isEmpty {
                    Text("Raw response (HTML)").font(.headline)
                    RawTextView(text: raw)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Trustpilot raw")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A read-only, selectable text view for the long raw answers.
private struct RawTextView: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        view.textColor = .secondaryLabel
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.text = text
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
    }
}
