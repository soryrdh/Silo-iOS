import SwiftUI

struct BrowserScreen: View {
    let silo: Silo
    @EnvironmentObject private var store: SiloStore
    @Environment(\.dismiss) private var dismiss

    @StateObject private var model: BrowserModel
    @State private var address: String
    @State private var showHistory = false
    @State private var showCheck = false
    @State private var editingAddress = false

    init(silo: Silo, store: SiloStore, initialURL: String? = nil) {
        self.silo = silo
        // The persona (locale, language, time zone) follows the connection's
        // exit region.
        let resolved = silo.matched(to: store.proxy(for: silo),
                                    directRegion: store.directRegion)
        // A book that is still open resumes exactly where it was, history and
        // scroll included. One whose web view was released comes back on the
        // page it was last on instead of its home page.
        let resume = initialURL ?? store.lastPage(for: resolved)
        _model = StateObject(wrappedValue: store.sessions.model(for: resolved, startURL: resume))
        _address = State(initialValue: resume ?? silo.homeURL)
    }

    var body: some View {
        VStack(spacing: 0) {
            // The notices float over the page instead of sitting above it. A row
            // in the stack made the page box shorter while it was there, so the
            // page moved up and down each time one came or went: the loading
            // bar, an error row, and a browser-check banner with its six-second
            // "passed" line. Every book claims this phone's own screen, so the
            // page must keep one size too — it now does, from open to close.
            //
            // The page stays inside the safe area so its first line is never
            // covered by the status bar, the clock or the Dynamic Island.
            GeometryReader { proxy in
                WebContainer(model: model)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .overlay {
                        if model.isLoading && model.pageTitle.isEmpty && model.errorMessage == nil {
                            ProgressView()
                        }
                    }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemBackground))
            .overlay(alignment: .top) { notices }

            bottomBar
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            model.prepare()
            address = model.addressText
            store.markOpened(silo)
        }
        .onDisappear {
            // Leaving the screen keeps the session alive; only the page is
            // written down, so the book also resumes after a restart.
            store.rememberPage(model.currentURL, for: silo)
            // A link book that was not meant to be saved ends with the visit:
            // book, memory-only store and remembered page all go.
            store.endTemporaryBook(silo)
        }
        .onChange(of: model.addressText) { _, newValue in
            if !editingAddress {
                address = newValue
            }
        }
        .sheet(isPresented: $showCheck) {
            SelfCheckView(silo: silo, proxy: store.proxy(for: silo))
                .environmentObject(store)
        }
        .sheet(isPresented: $showHistory) {
            HistoryView(silo: silo) { url in
                model.load(url)
            }
            .environmentObject(store)
        }
    }

    // MARK: - Notices

    /// Loading, error and browser-check notices. They are drawn on top of the
    /// page, so showing or hiding one never changes the page's size or moves it.
    /// The material behind them keeps the words readable over the page.
    @ViewBuilder
    private var notices: some View {
        VStack(spacing: 0) {
            if model.isLoading {
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(Color(hex: silo.colorHex))
            }

            if let error = model.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(error)
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    Button("Retry") { model.reload() }
                        .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.yellow)
            }

            // A site's browser check has three states, and the reader is told
            // which one it is in: running, passed, or failed.
            if let verdict = model.challengeVerdict {
                HStack(spacing: 8) {
                    Image(systemName: verdict == .passed ? "checkmark.shield.fill" : "xmark.shield.fill")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verdict == .passed ? "Browser check passed" : "Browser check failed")
                            .font(.caption.weight(.semibold))
                    }
                    Spacer(minLength: 4)
                    if verdict == .failed {
                        // Compatibility mode is already plain, so there is
                        // nothing left to retry — only the note to clear.
                        if model.silo.compatibilityMode {
                            Button("Dismiss") { model.dismissChallengeVerdict() }
                                .font(.caption.weight(.semibold))
                        } else {
                            Button("Retry plainly") {
                                model.dismissChallengeVerdict()
                                model.adoptCompatibility()
                                var updated = silo
                                updated.compatibilityMode = true
                                store.update(updated)
                            }
                            .font(.caption.weight(.semibold))
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(verdict == .passed ? Color.green : Color.red)
            } else if model.challengeSuspected {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.shield.fill")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("This page is checking whether the browser is real")
                            .font(.caption.weight(.semibold))
                    }
                    Spacer(minLength: 4)
                    if !model.silo.compatibilityMode {
                        Button("Retry plainly") {
                            model.adoptCompatibility()
                            var updated = silo
                            updated.compatibilityMode = true
                            store.update(updated)
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.orange)
            }
        }
        .background(.regularMaterial)
        // Nothing is drawn and nothing is touched while no notice is up.
        .allowsHitTesting(!(model.errorMessage == nil
                            && model.challengeVerdict == nil
                            && !model.challengeSuspected))
    }

    // MARK: - Chrome

    /// One compact bar at the bottom: back, the address, minimize and the menu.
    /// The page keeps the rest of the screen.
    private var bottomBar: some View {
        HStack(spacing: 10) {
            // Back returns to the page you came from, and on the first page it
            // is the way out of the book, so the button is never a dead end.
            Button {
                if model.canGoBack { model.goBack() } else { dismiss() }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color(.secondarySystemBackground)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.canGoBack ? "Back" : "Back to Cellu")

            HStack(spacing: 6) {
                Image(systemName: model.addressText.hasPrefix("https://") ? "lock.fill" : "globe")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                KeyboardLanguageField(text: $address,
                                      placeholder: "Search or enter address",
                                      language: store.keyboardLanguageCode(for: silo),
                                      isFocused: $editingAddress,
                                      onSubmit: {
                                          model.load(address)
                                          editingAddress = false
                                      })
                    .frame(maxWidth: .infinity)

                if editingAddress || address != model.addressText {
                    Button {
                        model.load(address)
                        editingAddress = false
                    } label: {
                        Image(systemName: "arrow.right.circle.fill")
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        if model.isLoading { model.stop() } else { model.reload() }
                    } label: {
                        Image(systemName: model.isLoading ? "xmark" : "arrow.clockwise")
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Capsule().fill(Color(.secondarySystemBackground)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.06)))

            // Minimize puts the book back on the shelf and nothing more: its
            // session keeps running, keeps loading and keeps its place, so the
            // book is exactly where it was when it is opened again.
            Button {
                dismiss()
            } label: {
                Image(systemName: "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color(.secondarySystemBackground)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Minimize")

            Menu {
                pageMenu
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color(.secondarySystemBackground)))
            }
            .accessibilityLabel("Page menu")
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 2)
        .background {
            Rectangle()
                .fill(.bar)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    @ViewBuilder
    private var pageMenu: some View {
        // A proxy without a host or with a bad port cannot carry the traffic, so
        // the menu says the truth: this book leaves from the device.
        if let proxy = store.proxy(for: silo), proxy.isUsable {
            Text("Exit: \(proxy.regionLabel) · \(proxy.summary)")
        } else if let tunnel = store.phoneTunnel.summary {
            Text("Connection: this device · \(tunnel)")
        } else {
            Text("Connection: this device")
        }

        Button {
            showHistory = true
        } label: {
            Label("History", systemImage: "clock.arrow.circlepath")
        }

        Button {
            model.goHome()
        } label: {
            Label("Home page", systemImage: "house")
        }

        Button {
            showCheck = true
        } label: {
            Label("Test this Cellu", systemImage: "checkmark.seal")
        }

        if !model.silo.compatibilityMode {
            Button {
                model.adoptCompatibility()
                var updated = silo
                updated.compatibilityMode = true
                store.update(updated)
            } label: {
                Label("Retry in compatibility mode", systemImage: "shield.slash")
            }
        }

        if let url = URL(string: model.addressText) {
            Link(destination: url) {
                Label("Open in Safari", systemImage: "safari")
            }
        }
    }
}
