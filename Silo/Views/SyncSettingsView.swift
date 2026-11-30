import SwiftUI
import UIKit

/// What the account row in Settings opens: who is signed in, when the shelf was
/// last saved, and the server the account lives on.
struct SyncSettingsView: View {
    @ObservedObject var sync: SyncEngine

    @State private var serverURL = ""
    @State private var serverKey = ""
    @State private var copied = false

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
                    Text("The books, the notes and the settings are saved to the account shortly after they change, and read back when Books opens. When two devices change the same thing, the newest change wins.")
                }
            }

            Section {
                TextField("https://your-project.supabase.co", text: $serverURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Anon key", text: $serverKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Save server") {
                    sync.configure(url: serverURL, key: serverKey)
                }
                .disabled(serverURL.isEmpty || serverKey.isEmpty)
            } header: {
                Text("Sync server")
            } footer: {
                Text("The same project on every device. The key is public by design: each row is locked to the account that wrote it.")
            }

            Section {
                Button(copied ? "Copied" : "Copy setup SQL") {
                    UIPasteboard.general.string = SyncSetup.sql
                    copied = true
                }
            } footer: {
                Text("Run it once in the project SQL editor if you have not already.")
            }
        }
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            serverURL = sync.config.url
            serverKey = sync.config.key
        }
    }
}
