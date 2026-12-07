import SwiftUI

/// The account page: sign in, create an account, or say where the account
/// server lives.
///
/// When `required` is set the app is standing on this page rather than showing
/// it over something else: it cannot be closed, and there is no way past it
/// without a session, because a Cellu is only usable with an account.
struct LoginView: View {
    @ObservedObject var sync: SyncEngine
    /// True while this page stands in front of the app.
    var required: Bool = false

    @Environment(\.dismiss) private var dismiss

    @State private var email = ""
    @State private var password = ""
    @State private var serverURL = ""

    var body: some View {
        NavigationStack {
            Form {
                if required {
                    welcome
                }
                if sync.isConfigured {
                    account
                } else {
                    setup
                }
                if !required {
                    Section {
                        Button("Continue without an account") { dismiss() }
                    } footer: {
                        Text("Cellu needs an account. The shelf, the notes and the settings stay on this iPhone and on that account.")
                    }
                }
            }
            .navigationTitle(required ? "Cellu" : "Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .cancellationAction) {
                    if !required {
                        Button("Close") { dismiss() }
                    }
                }
            }
            .onAppear {
                if serverURL.isEmpty {
                    serverURL = sync.config.url.isEmpty ? SyncEngine.suggestedServer : sync.config.url
                }
            }
            .onChange(of: sync.isSignedIn) { _, signedIn in
                // Signed in from a sheet: the page has done its job. As the
                // gate it is replaced by the app itself, so nothing to close.
                if signedIn, !required { dismiss() }
            }
        }
    }

    // MARK: - Standing in front of the app

    @ViewBuilder
    private var welcome: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("Cellu")
                    .font(.system(size: 34, weight: .bold))
                Text("A Cellu belongs to an account. Sign in, or create one, to open yours.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        }
        .listRowBackground(Color.clear)
    }

    // MARK: - Before a server is saved

    @ViewBuilder
    private var setup: some View {
        Section {
            Text("An account keeps the Cellu, the notes and the settings on one server, so a second device that signs in gets the same shelf. Type the address of that server once.")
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
            Text("The address of the Cellu account server, which has to be an https:// one. Nothing leaves this iPhone until you sign in to it.")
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
            Text("Cellu account")
        } footer: {
            if required {
                Text("The same email and password on every device. Until the account is signed in, no Cellu on this iPhone opens and nothing is browsed.")
            } else {
                Text("The same email and password on every device. When two devices change the same thing, the newest change wins.")
            }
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
