import SwiftUI

/// The account page: sign in, create an account, or say where the account
/// server lives.
struct LoginView: View {
    @ObservedObject var sync: SyncEngine
    @Environment(\.dismiss) private var dismiss

    @State private var email = ""
    @State private var password = ""
    @State private var serverURL = ""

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
                    Text("Books works without an account. The shelf, the notes and the settings then stay on this iPhone.")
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
                if serverURL.isEmpty {
                    serverURL = sync.config.url.isEmpty ? SyncEngine.suggestedServer : sync.config.url
                }
            }
            .onChange(of: sync.isSignedIn) { _, signedIn in
                if signedIn { dismiss() }
            }
        }
    }

    // MARK: - Before a server is saved

    @ViewBuilder
    private var setup: some View {
        Section {
            Text("An account keeps the books, the notes and the settings on one server, so a second device that signs in gets the same shelf. Type the address of that server once.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Text("Account server")
        }

        Section {
            TextField(SyncEngine.suggestedServer, text: $serverURL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Use this server") {
                sync.configure(url: serverURL)
            }
            .disabled(typedServer == nil)
        } footer: {
            Text("The address of the Books account server, which has to be an https:// one. Nothing leaves this iPhone until you sign in to it.")
        }
    }

    // MARK: - With a server saved

    @ViewBuilder
    private var account: some View {
        Section {
            TextField("Email", text: $email)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("Password", text: $password)

            Button {
                Task { await sync.signIn(email: email, password: password) }
            } label: {
                HStack {
                    Text("Sign in")
                    Spacer()
                    if sync.phase == .working { ProgressView() }
                }
            }
            .disabled(!canSubmit)

            Button("Create account") {
                Task { await sync.signUp(email: email, password: password) }
            }
            .disabled(!canSubmit)

            if case .failed(let text) = sync.phase {
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Books account")
        } footer: {
            Text("The same email and password on every device. When two devices change the same thing, the newest change wins.")
        }

        Section {
            DisclosureGroup("Account server") {
                serverField
            }
        } footer: {
            Text("The same address on every device. Saving a different one signs this account out.")
        }
    }

    private var canSubmit: Bool {
        !email.trimmingCharacters(in: .whitespaces).isEmpty && password.count >= 6
    }

    /// The address as typed, when it looks like one. The buttons wait for it.
    private var typedServer: URL? { SyncConfig(url: serverURL).base }

    @ViewBuilder
    private var serverField: some View {
        TextField(SyncEngine.suggestedServer, text: $serverURL)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        Button("Save server") {
            sync.configure(url: serverURL)
        }
        .disabled(typedServer == nil)
    }
}
