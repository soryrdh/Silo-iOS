import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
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
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    } label: {
                        HStack {
                            Text("Set as default browser")
                            Spacer()
                            Image(systemName: "arrow.up.forward.app")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                } header: {
                    Text("Default browser")
                } footer: {
                    Text("Silo is registered to open web links. Open iOS Settings, tap Default Browser App and choose Silo. iOS shows that option only for browser apps, and only after Silo has been opened once.")
                }

                Section {
                    NavigationLink {
                        StorageView()
                            .environmentObject(store)
                    } label: {
                        Text("Manage Storage")
                    }
                } header: {
                    Text("Storage")
                } footer: {
                    Text("See how much room each silo takes, then clear caches or all of its data.")
                }

                Section {
                    Picker("Quick Silo", selection: quickSiloBinding) {
                        Text("Automatic (last used)").tag(UUID?.none)
                        ForEach(store.silos) { silo in
                            Text(silo.name).tag(UUID?.some(silo.id))
                        }
                    }
                } header: {
                    Text("Quick Silo")
                } footer: {
                    Text("Links you tap in other apps open in this silo, with its proxy, cookies and persona. The search bar on the Silos screen uses it too. Automatic picks the silo you browsed last.")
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

    private var quickSiloBinding: Binding<UUID?> {
        Binding(get: { store.quickSiloID },
                set: { store.setQuickSilo($0) })
    }
}
