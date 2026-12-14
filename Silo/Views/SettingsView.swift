import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: SiloStore
    @State private var showProxies = false
    @State private var showDefaultBook = false
    @State private var showShelfCheck = false

    var body: some View {
        NavigationStack {
            Form {
                // The app is two sections. This is the one that is already
                // open when the app is, and the other is one tap away.
                Section {
                    Picker("Start in", selection: Binding(get: { store.homeSection },
                                                         set: { store.setHomeSection($0) })) {
                        ForEach(HomeSection.allCases) { section in
                            Text(section.title).tag(section)
                        }
                    }
                } header: {
                    Text("Home")
                }

                // What the browser does before a book is opened: which engine
                // the search bar asks, and the options a tapped link builds its
                // book from. Both sit at the top, under one heading.
                Section {
                    Picker("Default search engine",
                           selection: Binding(get: { store.defaultSearchEngine },
                                              set: { store.setDefaultSearchEngine($0) })) {
                        ForEach(SearchEngine.allCases) { engine in
                            Text(engine.title).tag(engine)
                        }
                    }

                    Button {
                        showDefaultBook = true
                    } label: {
                        HStack {
                            Text("Links")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                } header: {
                    Text("Browsing")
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

                    // Which connection a book's traffic leaves through is part of
                    // the same question as what the site sees, so both rows sit
                    // under Privacy.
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
                    // How many device IDs this phone has handed out. Like the
                    // variant count it only goes up, and only a reinstall sets
                    // it back to none.
                    HStack {
                        Text("Device IDs used")
                        Spacer()
                        Text("\(store.deviceIDsUsed)")
                            .foregroundStyle(.secondary)
                    }
                    // How many of the pool's variants this phone has worn. It
                    // only goes up, and only a reinstall sets it back to none.
                    HStack {
                        Text("Variants used")
                        Spacer()
                        Text("\(store.variantsUsed) of \(store.variantsTotal)")
                            .foregroundStyle(.secondary)
                    }
                    // The proof: every Cellu is read the way a page reads it,
                    // and a Cellu that matches another is fixed from there.
                    Button {
                        showShelfCheck = true
                    } label: {
                        HStack {
                            Text("Check every Cellu")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                } header: {
                    Text("Privacy")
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

                // The shelf and the notes are saved to the account on their
                // own — when the app opens and shortly after anything changes —
                // so there is nothing to press here.
                Section {
                    AccountRow(sync: store.sync)
                } header: {
                    Text("Sync")
                } footer: {
                    if case .failed(let text) = store.sync.phase {
                        Text(text).foregroundStyle(.red)
                    }
                }

                // Which build this is, read from the bundle rather than typed
                // in twice. Builds add 0.5 to it.
                Section {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(AppInfo.version)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("About")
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
            .sheet(isPresented: $showShelfCheck) {
                ShelfCheckView()
                    .environmentObject(store)
            }
            // The Default Book is set up exactly like a new book: the same
            // editor, the same options, saved instead of added to the shelf.
            .sheet(isPresented: $showDefaultBook) {
                SiloEditorView(title: "Links",
                               silo: store.defaultBookTemplate,
                               proxies: store.proxies,
                               directRegion: store.directRegion,
                               phoneTunnel: store.phoneTunnel,
                               linksDelete: Binding(get: { store.linksDeleteWhenClosed },
                                                    set: { store.setLinksDeleteWhenClosed($0) }),
                               matchConnection: Binding(get: { store.matchConnectionToProbe },
                                                        set: { store.setMatchConnectionToProbe($0) }),
                               detectExit: { store.detectDirectRegion(force: true) },
                               onProxyDetected: { store.updateProxy($0) }) { book in
                    store.setDefaultBook(book)
                }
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
