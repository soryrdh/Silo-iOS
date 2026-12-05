import SwiftUI

/// Every saved proxy, from Settings → Privacy.
///
/// This screen edits and deletes the list; which proxies a Cellu uses is ticked
/// on the per-Cellu screen. Proxies that exit from the same country are folded
/// under one region head here too, so the list reads the same in both places,
/// and Direct connection — no proxy at all — heads it the same way.
struct ProxyListView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: SiloStore
    @State private var editing: ProxySettings?
    /// Countries whose sub-head is open. Collapsed by default: the head already
    /// says how many proxies are inside it.
    @State private var expanded: Set<String> = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    directRow
                    if store.proxies.isEmpty {
                        Text("No proxies yet.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(ownEntries) { entry in
                        entryRow(entry)
                    }
                } footer: {
                    Text("Each Cellu can use a different proxy, so every Cellu gets its own exit address. A proxy that asks for a sign-in takes a username and password; one that authorises by IP address leaves them empty. A Cellu with no proxy ticked uses Direct connection — the phone's own Wi-Fi or cellular network. Proxies that exit from the same country are grouped under it.")
                }

                if !mullvadEntries.isEmpty {
                    Section {
                        ForEach(mullvadEntries) { entry in
                            entryRow(entry)
                        }
                    } header: {
                        Text(ProxyDefaults.mullvad)
                    } footer: {
                        Text("Mullvad's SOCKS5 relays, grouped by the country each one exits from. They are Mullvad's own servers and answer only a Mullvad account: open one and enter your account number as the username, with mullvad as the password.")
                    }
                }
            }
            .navigationTitle("Proxies")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editing = ProxySettings(name: "Proxy \(store.proxies.count + 1)")
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(item: $editing) { draft in
                NavigationStack {
                    ProxyEditorView(proxy: draft) { saved in
                        if store.proxies.contains(where: { $0.id == saved.id }) {
                            store.updateProxy(saved)
                        } else {
                            store.addProxy(saved)
                        }
                    }
                }
            }
        }
    }

    /// The route a Cellu takes when it has no proxy ticked. It is not a saved
    /// proxy, so there is nothing here to edit, delete or tick: this screen
    /// shows it so the list says what "no proxy" means.
    private var directRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "iphone")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.green))

            VStack(alignment: .leading, spacing: 3) {
                Text("Direct connection")
                    .font(.body.weight(.medium))
                Text("This phone's Wi-Fi or cellular network")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Text("—")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    // MARK: - Regions

    /// One country's proxies, folded under a head. Two or more of them are what
    /// a Cellu rotates between when it is set to that country.
    private struct RegionGroup: Identifiable {
        let code: String
        let title: String
        let provider: String?
        let members: [ProxySettings]
        /// A country can appear under each provider that has relays there, so
        /// the head carries the provider and the two never open together.
        var id: String { (provider ?? "own") + "-" + code }
    }

    private enum Entry: Identifiable {
        case group(RegionGroup)
        case single(ProxySettings)

        var id: String {
            switch self {
            case .group(let group): return "region-" + group.code
            case .single(let proxy): return "proxy-" + proxy.id.uuidString
            }
        }
    }

    /// Saved proxies in display order: a country with two or more of them as a
    /// head, then the ones that stand alone — a country with one proxy, and
    /// every proxy whose exit region has not been detected, which cannot be
    /// grouped because there is no country to group it under.
    private var ownEntries: [Entry] { entries(for: nil) }

    /// The built-in proxies, under their own head instead of mixed in with the
    /// ones this install added.
    private var mullvadEntries: [Entry] { entries(for: ProxyDefaults.mullvad) }

    private func entries(for provider: String?) -> [Entry] {
        var byCountry: [String: [ProxySettings]] = [:]
        var order: [String] = []
        var alone: [ProxySettings] = []
        for proxy in store.proxies where proxy.provider == provider {
            guard let code = proxy.region?.countryCode.uppercased(), !code.isEmpty else {
                alone.append(proxy)
                continue
            }
            if byCountry[code] == nil { order.append(code) }
            byCountry[code, default: []].append(proxy)
        }
        var result: [Entry] = []
        for code in order {
            let members = byCountry[code] ?? []
            if members.count > 1 {
                let title = members.first?.region?.countryName ?? code
                result.append(.group(RegionGroup(code: code,
                                                title: title,
                                                provider: provider,
                                                members: members)))
            } else {
                result.append(contentsOf: members.map(Entry.single))
            }
        }
        result.append(contentsOf: alone.map(Entry.single))
        return result
    }

    private func regionRow(_ group: RegionGroup) -> some View {
        let open = expanded.contains(group.id)
        return HStack(spacing: 12) {
            Image(systemName: open ? "chevron.down" : "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 12)

            Image(systemName: "globe")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.indigo))

            VStack(alignment: .leading, spacing: 3) {
                Text(group.title)
                    .font(.body.weight(.medium))
                Text(group.members.count == 2 ? "2 proxies" : "\(group.members.count) proxies")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Text(group.code)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
        .onTapGesture { toggleOpen(group.id) }
    }

    private func toggleOpen(_ key: String) {
        if expanded.contains(key) {
            expanded.remove(key)
        } else {
            expanded.insert(key)
        }
    }

    /// A head, and the proxies inside it once it is open.
    @ViewBuilder
    private func entryRow(_ entry: Entry) -> some View {
        switch entry {
        case .group(let group):
            regionRow(group)
            if expanded.contains(group.id) {
                ForEach(group.members) { proxy in
                    row(proxy, indented: true)
                }
            }
        case .single(let proxy):
            row(proxy)
        }
    }

    private func row(_ proxy: ProxySettings, indented: Bool = false) -> some View {
        Button {
            editing = proxy
        } label: {
            ProxyRow(proxy: proxy, indented: indented)
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                store.removeProxy(proxy)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}

private struct ProxyRow: View {
    let proxy: ProxySettings
    var indented: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: proxy.needsAuthentication ? "lock.shield.fill" : "network")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.blue))

            VStack(alignment: .leading, spacing: 3) {
                Text(proxy.name)
                    .font(.body.weight(.medium))
                Text(proxy.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Text(proxy.region?.countryCode ?? "—")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
        .padding(.leading, indented ? 20 : 0)
    }
}

struct ProxyEditorView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var proxy: ProxySettings
    @State private var detecting = false
    @State private var message: String?
    private let onSave: (ProxySettings) -> Void

    private let protocols = ProxyProtocolKind.allCases

    init(proxy: ProxySettings, onSave: @escaping (ProxySettings) -> Void) {
        _proxy = State(initialValue: proxy)
        self.onSave = onSave
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $proxy.name)
            }

            Section {
                Picker("Protocol", selection: $proxy.kind) {
                    ForEach(protocols) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .onChange(of: proxy.kind) { _, newValue in
                    proxy.port = newValue.defaultPort
                }
                TextField("Host", text: $proxy.host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                TextField("Port", value: $proxy.port, format: .number)
                    .keyboardType(.numberPad)
            } header: {
                Text("Server")
            } footer: {
                Text("SOCKS5 or an HTTP CONNECT proxy.")
            }

            Section {
                TextField("Username", text: Binding(
                    get: { proxy.username ?? "" },
                    set: { proxy.username = $0.isEmpty ? nil : $0 }))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: Binding(
                    get: { proxy.password ?? "" },
                    set: { proxy.password = $0.isEmpty ? nil : $0 }))
            } header: {
                Text("Authentication")
            } footer: {
                Text("Only for proxies that ask for a sign-in. Leave both empty when the proxy authorises by IP address.")
            }

            Section {
                LabeledContent("Exit region", value: proxy.regionLabel)
                if let zone = proxy.region?.timeZoneIdentifier {
                    LabeledContent("Time zone", value: zone)
                }
                Button {
                    detect()
                } label: {
                    if detecting {
                        HStack {
                            ProgressView()
                            Text("Checking the proxy…")
                        }
                    } else {
                        Text("Detect exit region")
                    }
                }
                .disabled(detecting || !proxy.isUsable)
            } header: {
                Text("Location")
            } footer: {
                Text("Connects through the proxy once and reads the country it exits from. Cellu set to match their connection take this country's time zone, language and locale from it.")
            }

            if let message {
                Section {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(proxy.name.isEmpty ? "Proxy" : proxy.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    onSave(proxy)
                    dismiss()
                }
                .disabled(!proxy.isUsable)
            }
        }
    }

    private func detect() {
        detecting = true
        message = nil
        ProxyProbe.detect(proxy) { result in
            detecting = false
            switch result {
            case .success(let region):
                proxy.region = region
                proxy.lastChecked = Date()
                message = "Exits from \(region.countryName ?? region.countryCode)"
                    + (region.timeZoneIdentifier.map { " (\($0))" } ?? "")
                onSave(proxy)
            case .failure(let error):
                message = error.message
            }
        }
    }
}
