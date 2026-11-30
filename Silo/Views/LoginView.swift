import SwiftUI
import UIKit

/// The account page: sign in, make an account, or point the app at the sync
/// server the account lives on. It is the first thing a new install sees, and
/// it stays reachable from Settings afterwards.
struct LoginView: View {
    @ObservedObject var sync: SyncEngine
    @Environment(\.dismiss) private var dismiss

    @State private var email = ""
    @State private var password = ""
    @State private var serverURL = ""
    @State private var serverKey = ""
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Form {
                if sync.isConfigured {
                    account
                } else {
                    setup
                }

                Section {
                    Button("Continue without an account") { dismiss() }
                } footer: {
                    Text("Everything stays on this iPhone until you sign in. Signing in keeps the books, the notes and the settings on your account, so another device that signs in gets the same shelf.")
                }
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                serverURL = sync.config.url
                serverKey = sync.config.key
            }
            // Signing in is the whole job of this page, so it closes on its own
            // and leaves the shelf in view.
            .onChange(of: sync.isSignedIn) { _, signedIn in
                if signedIn { dismiss() }
            }
        }
    }

    private var canSignIn: Bool {
        !email.trimmingCharacters(in: .whitespaces).isEmpty
            && !password.isEmpty
            && sync.phase != .working
    }

    private var canCreate: Bool {
        canSignIn && password.count >= 6
    }

    // MARK: - Signed-out

    private var setup: some View {
        Group {
            Section {
                Text("An account needs one place to keep it. Point Books at a free Supabase project once: paste its URL and public key below, then run the setup SQL in that project.")
                    .font(.footnote)
                Link("Open Supabase", destination: URL(string: "https://supabase.com/dashboard")!)
            } header: {
                Text("Sync server")
            }

            Section {
                serverFields
            } footer: {
                Text("The key is public by design: every row is locked to the account that wrote it. Nothing is sent until you sign in.")
            }

            Section {
                Button(copied ? "Copied" : "Copy setup SQL") {
                    UIPasteboard.general.string = SyncSetup.sql
                    copied = true
                }
            } footer: {
                Text("Run it once in the project SQL editor. Then add an Email provider in Authentication and turn Confirm email off, so a new account starts signed in.")
            }
        }
    }

    @ViewBuilder
    private var account: some View {
        Section {
            TextField("Email", text: $email)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.username)
            SecureField("Password", text: $password)
                .textContentType(.password)

            Button {
                Task { await sync.signIn(email: email, password: password) }
            } label: {
                HStack {
                    Text("Sign in")
                    Spacer()
                    if sync.phase == .working { ProgressView() }
                }
            }
            .disabled(!canSignIn)

            Button {
                Task { await sync.signUp(email: email, password: password) }
            } label: {
                Text("Create account")
            }
            .disabled(!canCreate)

            if case .failed(let text) = sync.phase {
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Books account")
        } footer: {
            Text("Signed in, this shelf is saved to the account, and a device that signs in with the same email gets it back. When two devices change the same thing, the newest change wins.")
        }

        Section {
            DisclosureGroup("Sync server") {
                serverFields
            }
        } footer: {
            Text("The same project on every device. Saving a different one signs this account out.")
        }
    }

    /// The project the account lives on. Shown while signed out, and folded
    /// away under the account once signed in, so the same page can move the
    /// account to another server without a separate screen.
    @ViewBuilder
    private var serverFields: some View {
        TextField("https://your-project.supabase.co", text: $serverURL)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        TextField("Anon key", text: $serverKey)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        Button("Save server") {
            let moved = serverURL != sync.config.url || serverKey != sync.config.key
            sync.configure(url: serverURL, key: serverKey)
            if moved && sync.isSignedIn {
                Task { await sync.signOut() }
            }
        }
        .disabled(serverURL.isEmpty || serverKey.isEmpty)
    }
}
