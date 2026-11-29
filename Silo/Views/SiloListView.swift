import SwiftUI

struct SiloListView: View {
    @EnvironmentObject private var store: SiloStore
    @State private var newSilo: Silo?
    @State private var editingSilo: Silo?
    @State private var showProxies = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.silos) { silo in
                        NavigationLink(value: silo) {
                            SiloRow(silo: silo)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                store.remove(silo)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            Button {
                                editingSilo = silo
                            } label: {
                                Label("Edit", systemImage: "slider.horizontal.3")
                            }
                            .tint(.blue)
                        }
                    }
                    .onDelete { offsets in
                        store.delete(at: offsets)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Each silo keeps its own cookies, storage, cache and fingerprint, and can route through its own proxy. Nothing is shared between silos unless you open it in the same one.")
                        Text("No account, no subscription.")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 8)
                }
            }
            .navigationTitle("Silos")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showProxies = true
                    } label: {
                        Image(systemName: "network")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        newSilo = Silo(name: "Silo \(store.silos.count + 1)",
                                       colorHex: SiloPalette.colors[store.silos.count % SiloPalette.colors.count],
                                       homeURL: "https://duckduckgo.com")
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .navigationDestination(for: Silo.self) { silo in
                BrowserScreen(silo: silo, store: store)
            }
            .sheet(isPresented: $showProxies) {
                ProxyListView()
                    .environmentObject(store)
            }
            .sheet(item: $newSilo) { draft in
                SiloEditorView(title: "New Silo", silo: draft, proxies: store.proxies) { saved in
                    store.add(saved)
                }
            }
            .sheet(item: $editingSilo) { draft in
                SiloEditorView(title: "Edit Silo", silo: draft, proxies: store.proxies) { saved in
                    store.update(saved)
                }
            }
        }
    }
}

private struct SiloRow: View {
    let silo: Silo

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(hex: silo.colorHex))
                .frame(width: 34, height: 34)
                .overlay {
                    Image(systemName: silo.isEphemeral ? "eye.slash" : "shield.lefthalf.filled")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                }

            VStack(alignment: .leading, spacing: 3) {
                Text(silo.name)
                    .font(.body.weight(.medium))
                Text(host)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if silo.antiFingerprinting {
                Image(systemName: "hand.raised.fill")
                    .font(.caption)
                    .foregroundStyle(Color(hex: silo.colorHex))
            }
        }
        .padding(.vertical, 4)
    }

    private var host: String {
        URL(string: silo.homeURL)?.host ?? silo.homeURL
    }
}
