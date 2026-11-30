import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: SiloStore
    @State private var showProxies = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Default search engine",
                           selection: Binding(get: { store.defaultSearchEngine },
                                              set: { store.setDefaultSearchEngine($0) })) {
                        ForEach(SearchEngine.allCases) { engine in
                            Text(engine.title).tag(engine)
                        }
                    }
                } header: {
                    Text("Search bar")
                } footer: {
                    Text("The search bar on the Silos screen searches with this engine. Each silo keeps its own engine for the address bar inside it.")
                }

                Section {
                    Button {
                        showProxies = true
                    } label: {
                        HStack {
                            Text("Proxies")
                            Spacer()
                            Text("\(store.proxies.count)")
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                } header: {
                    Text("Connection")
                } footer: {
                    Text("Add proxies here, then pick one for a silo in the silo editor. A silo left alone uses this device's connection.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showProxies) {
                ProxyListView()
                    .environmentObject(store)
            }
        }
    }
}
