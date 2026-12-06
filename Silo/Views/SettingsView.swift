import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: SiloStore
    @State private var showProxies = false
    @State private var showDefaultBook = false
    @State private var backup: BackupFile?

    /// The backup written for the share sheet, held while it is up.
    struct BackupFile: Identifiable {
        let id = UUID()
        let url: URL
    }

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

                Section {
                    AccountRow(sync: store.sync)

                    // The account already takes the shelf shortly after it
                    // changes; this puts this iPhone's copy there now, on
                    // purpose, so what the person is looking at is on the
                    // server even if the next change never gets a chance.
                    if store.sync.isSignedIn {
                        Button {
                            Task { await store.sync.backUpToAccount() }
                        } label: {
                            HStack {
                                Text("Back up to the account")
                                Spacer()
                                if store.sync.phase == .working { ProgressView() }
                            }
                        }
                        .disabled(store.sync.phase == .working)
                    }

                    // The account holds the shelf too, but a copy on this phone
                    // is what is left if the account's copy is ever replaced by
                    // mistake. One tap, one file, kept wherever the person wants.
                    Button {
                        if let url = try? store.backupFile() {
                            backup = BackupFile(url: url)
                        }
                    } label: {
                        Text("Save a copy of this iPhone's Cellu and notes")
                    }
                } header: {
                    Text("Sync")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if case .failed(let text) = store.sync.phase {
                            Text(text).foregroundStyle(.red)
                        } else if let backup = store.sync.lastBackup {
                            Text("Last backup to the account: \(backup.books) Cellu and \(backup.notes) notes, \(backup.at.formatted(date: .abbreviated, time: .shortened)).")
                        }
                        Text("Back up to the account replaces the account's copy with this iPhone's, so what is here is what every other device gets next.")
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
            .sheet(item: $backup) { file in
                ActivityView(items: [file.url])
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showProxies) {
                ProxyListView()
                    .environmentObject(store)
            }
            // The Default Book is set up exactly like a new book: the same
            // editor, the same options, saved instead of added to the shelf.
            .sheet(isPresented: $showDefaultBook) {
                SiloEditorView(title: "Links",
                               silo: store.defaultBookTemplate,
                               proxies: store.proxies,
                               directRegion: store.directRegion,
                               linksDelete: Binding(get: { store.linksDeleteWhenClosed },
                                                    set: { store.setLinksDeleteWhenClosed($0) })) { book in
                    store.setDefaultBook(book)
                }
            }
        }
    }

}

/// The share sheet for one file, offered with the name it was written under.
private struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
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
