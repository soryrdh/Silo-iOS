import SwiftUI

/// What the account row in Settings opens: who is signed in, when the shelf was
/// last saved, and the server the account lives on.
struct SyncSettingsView: View {
    @ObservedObject var sync: SyncEngine

    @State private var serverURL = ""

    var body: some View {
        Form {
            Section {
                LabeledContent("Signed in as", value: sync.email ?? "Account")
                if let last = sync.lastSynced {
                    LabeledContent("Last synced", value: last.formatted(date: .abbreviated, time: .shortened))
                }
                Button {
                    Task { await sync.syncNow() }
                } label: {
                    HStack {
                        Text("Sync now")
                        Spacer()
                        if sync.phase == .working { ProgressView() }
                    }
                }
                .disabled(sync.phase == .working)
                Button {
                    Task { await sync.backUpToAccount() }
                } label: {
                    Text("Back up to the account")
                }
                .disabled(sync.phase == .working)
                if let backup = sync.lastBackup {
                    LabeledContent("Backed up",
                                   value: "\(backup.books) Cellu · \(backup.at.formatted(date: .abbreviated, time: .shortened))")
                }
                Button("Sign out", role: .destructive) {
                    Task { await sync.signOut() }
                }
            } header: {
                Text("Account")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if case .failed(let text) = sync.phase {
                        Text(text).foregroundStyle(.red)
                    } else if let summary = sync.summary {
                        Text(summary)
                    }
                    Text("The Cellu, the notes and the settings are saved to the account shortly after they change, and read back when Cellu opens. When two devices change the same thing, the newest change wins.")
                }
            }

            Section {
                TextField(SyncEngine.suggestedServer, text: $serverURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Save server") {
                    sync.configure(url: serverURL)
                }
                .disabled(SyncConfig(url: serverURL).base == nil)
            } header: {
                Text("Account server")
            } footer: {
                Text("The same address on every device. Saving a different one signs this account out.")
            }
        }
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            serverURL = sync.config.url.isEmpty ? SyncEngine.suggestedServer : sync.config.url
        }
    }
}
