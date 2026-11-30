import SwiftUI

struct BrowserScreen: View {
    let silo: Silo
    @EnvironmentObject private var store: SiloStore

    @StateObject private var model: BrowserModel
    @State private var address: String
    @State private var showClearConfirm = false
    @State private var editingAddress = false

    init(silo: Silo, store: SiloStore, initialURL: String? = nil) {
        self.silo = silo
        // The persona (locale, language, time zone) follows the connection's
        // exit region when the silo asks for it.
        let resolved = silo.matched(to: store.proxy(for: silo),
                                    directRegion: store.directRegion)
        _model = StateObject(wrappedValue: BrowserModel(silo: resolved,
                                                        dataStore: store.dataStore(for: silo),
                                                        startURL: initialURL))
        _address = State(initialValue: initialURL ?? silo.homeURL)
    }

    var body: some View {
        VStack(spacing: 0) {
            addressBar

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
                .background(.yellow.opacity(0.18))
            }

            if model.challengeSuspected {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.shield.fill")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("This page is checking whether the browser is real")
                            .font(.caption.weight(.semibold))
                        Text("Its check can reject spoofed canvas, screen size or user agent.")
                            .font(.caption2)
                    }
                    Spacer(minLength: 4)
                    Button("Retry plainly") {
                        model.adoptCompatibility()
                        var updated = silo
                        updated.compatibilityMode = true
                        store.update(updated)
                    }
                    .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.orange.opacity(0.18))
            }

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

            toolbar
        }
        .navigationTitle(model.pageTitle.isEmpty ? silo.name : model.pageTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let proxy = store.proxy(for: silo) {
                        Text("Exit: \(proxy.regionLabel) · \(proxy.summary)")
                    } else {
                        Text("Connection: this device")
                    }
                    Button {
                        model.goHome()
                    } label: {
                        Label("Home page", systemImage: "house")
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
                        ShareLink(item: url) {
                            Label("Share page", systemImage: "square.and.arrow.up")
                        }
                    }
                    Button {
                        DispatchQueue.main.async {
                            store.clearData(for: silo)
                            model.goHome()
                        }
                    } label: {
                        Label("Clear this silo's data", systemImage: "trash")
                    }
                    if silo.isEphemeral {
                        Text("Ephemeral silo: everything disappears on relaunch.")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .onAppear {
            model.prepare()
            store.markOpened(silo)
        }
        .onDisappear {
            // Closing a silo ends that browsing session, so it comes back on a
            // different phone next time.
            store.rotateUserAgent(for: silo)
        }
        .onChange(of: model.addressText) { _, newValue in
            if !editingAddress {
                address = newValue
            }
        }
        .confirmationDialog("Clear all cookies and storage for \(silo.name)?",
                            isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("Clear data", role: .destructive) {
                DispatchQueue.main.async {
                    store.clearData(for: silo)
                    model.goHome()
                }
            }
        }
    }

    private var addressBar: some View {
        HStack(spacing: 8) {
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
                    model.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(hex: silo.colorHex).opacity(0.10))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    private var toolbar: some View {
        HStack {
            Button { model.goBack() } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(!model.canGoBack)

            Spacer()

            Button { model.goForward() } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(!model.canGoForward)

            Spacer()

            Button {
                if model.isLoading { model.stop() } else { model.reload() }
            } label: {
                Image(systemName: model.isLoading ? "xmark" : "arrow.clockwise")
            }

            Spacer()

            Button { model.goHome() } label: {
                Image(systemName: "house")
            }

            Spacer()

            Menu {
                if let url = URL(string: model.addressText) {
                    ShareLink(item: url) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    Link(destination: url) {
                        Label("Open in Safari", systemImage: "safari")
                    }
                }
                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    Label("Clear data", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
            }
        }
        .font(.system(size: 17, weight: .medium))
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
