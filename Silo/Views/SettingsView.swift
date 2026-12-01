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
                }

                Section {
                    AccountRow(sync: store.sync)
                } header: {
                    Text("Across devices")
                }

                Section {
                    NavigationLink {
                        FingerprintSettingsView()
                            .environmentObject(store)
                    } label: {
                        HStack {
                            Text("Anti-Fingerprinting")
                            Spacer()
                            Text(store.fingerprintDefaults.isEnabled ? "On" : "Off")
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Protection")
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
                }

                Section {
                    NavigationLink {
                        DefaultSiloView()
                            .environmentObject(store)
                    } label: {
                        HStack {
                            Text("Default Book")
                            Spacer()
                            Text(store.defaultSilo?.name ?? "Not set")
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Default Book")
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

/// The Across devices row. A view of its own because it watches the account
/// engine, which the rest of Settings does not.
private struct AccountRow: View {
    @EnvironmentObject private var store: SiloStore
    @ObservedObject var sync: SyncEngine
    @State private var showLogin = false

    var body: some View {
        Group {
            if sync.isSignedIn {
                NavigationLink {
                    SyncSettingsView(sync: sync)
                } label: {
                    HStack {
                        Text("Account")
                        Spacer()
                        Text(sync.email ?? "Signed in")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } else {
                Button {
                    showLogin = true
                } label: {
                    HStack {
                        Text("Sign in")
                        Spacer()
                        Text(sync.isConfigured ? "Not signed in" : "Not set up")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .sheet(isPresented: $showLogin) {
            LoginView(sync: sync)
        }
    }
}
