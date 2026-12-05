import SwiftUI

/// The saved proxies, on their own screen under Connection.
///
/// The silo editor used to print every proxy inline, which made the form grow
/// with each one added and made the proxies look like they belonged to the silo.
/// They are shared, and the ticks are the only per-silo part: tapping a row
/// edits the proxy itself, the circle on the right decides whether this silo
/// uses it.
struct SiloProxiesView: View {
    @EnvironmentObject private var store: SiloStore
    @Binding var silo: Silo
    @State private var editing: ProxySettings?
    /// Regions whose sub-head is open. Collapsed by default: the head already
    /// says how many proxies are inside and which one is carrying traffic.
    @State private var expanded: Set<String> = []

    var body: some View {
        List {
            Section {
                directRow
                if store.proxies.isEmpty {
                    Text("No proxies yet. Add one with +; it becomes available to every Cellu.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(ownEntries) { entry in
                        entryRow(entry)
                    }
                }
            } footer: {
                Text("Direct connection sends this Cellu's traffic over the phone's own Wi-Fi or cellular network, the way Safari does; choosing it clears the ticks. Ticked proxies carry this Cellu's traffic instead, in this order. More than one rotates: long-press the Cellu and choose Rotate Proxy to move on. Proxies that exit from the same country are grouped under it — pick the country and Rotate Proxy stays inside it.")
            }

            if !mullvadEntries.isEmpty {
                Section {
                    ForEach(mullvadEntries) { entry in
                        entryRow(entry)
                    }
                } header: {
                    Text(ProxyDefaults.mullvad)
                } footer: {
                    Text("Mullvad's SOCKS5 relays, grouped by the country each one exits from: ticking a country gives this Cellu its relays and keeps Rotate Proxy inside it. They answer only a Mullvad account — open one and enter your account number as the username, with mullvad as the password.")
                }
            }

            Section {
                LabeledContent("In use now", value: activeProxy?.name ?? "Direct connection")
                if let proxy = activeProxy {
                    LabeledContent("Exit region", value: proxy.regionLabel)
                } else {
                    LabeledContent("Exit region", value: "This phone's own connection")
                }
                if let region = selectionRegion {
                    LabeledContent("Rotating in", value: region)
                }
            }
        }
        .navigationTitle("Proxies")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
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
                    guard saved.isUsable else { return }
                    if store.proxies.contains(where: { $0.id == saved.id }) {
                        store.updateProxy(saved)
                    } else {
                        store.addProxy(saved)
                        // A proxy added from here is one this silo asked for.
                        if !silo.proxyIDs.contains(saved.id) {
                            silo.proxyIDs.append(saved.id)
                        }
                    }
                }
            }
        }
    }

    /// The route every Cellu already has: no proxy at all. It is the absence of
    /// a ticked proxy, so choosing it clears the ticks instead of adding a saved
    /// entry that would need a host and a port to be a usable proxy. It is
    /// therefore also the row that is ticked in a Cellu that was never given a
    /// proxy, and the one that comes back when the last proxy is unticked.
    private var directRow: some View {
        let selected = silo.proxyIDs.isEmpty
        return HStack(spacing: 12) {
            Image(systemName: "iphone")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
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

            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture { useDirect() }
    }

    /// No proxy, and no rotation to move to: the phone's own connection is the
    /// only route left, which is what an empty list already means everywhere
    /// else in the app (`matched`, the WebRTC guard, the editor's persona).
    private func useDirect() {
        guard !silo.proxyIDs.isEmpty else { return }
        silo.proxyIDs = []
        silo.activeProxyIndex = 0
    }

    /// A proxy row, indented when it sits under its region's head.
    private func proxyRow(_ proxy: ProxySettings, indented: Bool = false) -> some View {
        row(for: proxy)
            .padding(.leading, indented ? 26 : 0)
            .contentShape(Rectangle())
            .onTapGesture { editing = proxy }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) {
                    remove(proxy)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
    }

    // MARK: - Regions

    /// One country's proxies. Two or more of them are one choice, so a Cellu set
    /// to this head rotates between them and never leaves the region.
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

    /// Saved proxies in display order: a country with two or more of them first,
    /// as a head, then the ones that stand alone — a country with one proxy, and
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
        let ids = Set(group.members.map(\.id))
        let selected = ids.isSubset(of: Set(silo.proxyIDs))
        let open = expanded.contains(group.id)
        return HStack(spacing: 12) {
            Image(systemName: open ? "chevron.down" : "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 12)

            Image(systemName: "globe")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.indigo))

            VStack(alignment: .leading, spacing: 3) {
                Text(group.title)
                    .font(.body.weight(.medium))
                Text(regionSubtitle(group))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                select(group)
            } label: {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture { toggleOpen(group.id) }
    }

    private func regionSubtitle(_ group: RegionGroup) -> String {
        let count = group.members.count == 2 ? "2 proxies" : "\(group.members.count) proxies"
        if let active = activeProxy, group.members.contains(where: { $0.id == active.id }) {
            return "\(count) · using \(active.name)"
        }
        return "\(count) · rotate inside this region"
    }

    /// Choosing a region is choosing its proxies: exactly those, in list order,
    /// so `rotateProxy` has nowhere to go but the same country. Tapping it again
    /// clears them and the Cellu falls back to Direct connection.
    private func select(_ group: RegionGroup) {
        let ids = group.members.map(\.id)
        if Set(ids).isSubset(of: Set(silo.proxyIDs)), silo.proxyIDs.count == ids.count {
            silo.proxyIDs = []
            silo.activeProxyIndex = 0
            return
        }
        silo.proxyIDs = ids
        silo.activeProxyIndex = 0
        expanded.insert(group.code)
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
                    proxyRow(proxy, indented: true)
                }
            }
        case .single(let proxy):
            proxyRow(proxy)
        }
    }

    /// The country the whole selection belongs to, when it is more than one
    /// proxy: what "Rotate Proxy" will stay within.
    private var selectionRegion: String? {
        let chosen = silo.proxyIDs.filter { id in store.proxies.contains { $0.id == id } }
        guard chosen.count > 1 else { return nil }
        let codes = Set(chosen.compactMap { id in
            store.proxies.first { $0.id == id }?.region?.countryCode.uppercased()
        })
        guard codes.count == 1, let code = codes.first else { return nil }
        return store.proxies.first { $0.region?.countryCode.uppercased() == code }?.region?.countryName ?? code
    }

    private func row(for proxy: ProxySettings) -> some View {
        let selected = silo.proxyIDs.contains(proxy.id)
        return HStack(spacing: 12) {
            Image(systemName: proxy.needsAuthentication ? "lock.shield.fill" : "network")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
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

            Button {
                toggle(proxy)
            } label: {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 2)
    }

    /// The proxy this silo is on right now, which is the one at its rotation
    /// position among the proxies it kept.
    private var activeProxy: ProxySettings? {
        let chosen = silo.proxyIDs.filter { id in store.proxies.contains { $0.id == id } }
        guard !chosen.isEmpty else { return nil }
        let index = min(max(0, silo.activeProxyIndex), chosen.count - 1)
        return store.proxies.first { $0.id == chosen[index] }
    }

    private func toggle(_ proxy: ProxySettings) {
        if let index = silo.proxyIDs.firstIndex(of: proxy.id) {
            silo.proxyIDs.remove(at: index)
            silo.activeProxyIndex = min(silo.activeProxyIndex, max(0, silo.proxyIDs.count - 1))
        } else {
            silo.proxyIDs.append(proxy.id)
            if silo.proxyIDs.count == 1 { silo.activeProxyIndex = 0 }
        }
    }

    private func remove(_ proxy: ProxySettings) {
        silo.proxyIDs.removeAll { $0 == proxy.id }
        silo.activeProxyIndex = min(silo.activeProxyIndex, max(0, silo.proxyIDs.count - 1))
        store.removeProxy(proxy)
    }
}