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

    var body: some View {
        List {
            Section {
                if store.proxies.isEmpty {
                    Text("No proxies yet. Add one with +; it becomes available to every Cellu.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.proxies) { proxy in
                        row(for: proxy)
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
                }
            } footer: {
                Text("Ticked proxies carry this Cellu's traffic, in this order. More than one rotates: long-press the Cellu and choose Rotate Proxy to move on.")
            }

            if let proxy = activeProxy {
                Section {
                    LabeledContent("In use now", value: proxy.name)
                    LabeledContent("Exit region", value: proxy.regionLabel)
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