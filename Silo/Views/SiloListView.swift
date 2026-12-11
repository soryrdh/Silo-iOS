import SwiftUI
import UIKit

struct HomeRoute: Hashable {
    let silo: Silo
    let startURL: String?
}

struct SiloListView: View {
    /// Which section the app is showing, so the notes button can hand over.
    @Binding var section: HomeSection
    /// A link another app handed over, read once and then cleared.
    @Binding var incoming: String?

    @EnvironmentObject private var store: SiloStore
    @State private var path: [HomeRoute] = []
    @State private var newSilo: Silo?
    @State private var editingSilo: Silo?
    @State private var showSettings = false
    @State private var showVariantsExhausted = false
    @State private var query = ""
    @State private var clearAllTarget: Silo?
    @State private var deleteTarget: Silo?
    /// A Cellu whose cookies are being read for export, then the file to share.
    @State private var cookieExport: CookieExport?
    /// Which step of an export is running, and what went wrong if one did, so a
    /// failure is reported on screen instead of closing the app.
    @State private var exportStep: String?
    @State private var exportFailure: String?
    /// The cookie file this export wrote first, so the sign-ins pass can rewrite
    /// it with the same cookies rather than read them again.
    @State private var lastExport: CelluCookies.File?
    /// Which export the file being written belongs to, so a write that lands
    /// after a later export started is deleted instead of shown.
    @State private var exportGeneration = 0
    /// False once the share sheet has gone: a file finished after that belongs
    /// to an export nobody is looking at, and is deleted again.
    @State private var canShareExport = false
    /// Set when there is nothing to export, so the menu answers instead of
    /// opening an empty file.
    @State private var noCookiesTarget: Silo?

    /// The exported file, held while the share sheet is up.
    struct CookieExport: Identifiable {
        let id = UUID()
        let url: URL
    }

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Color.black.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        header

                        if store.silos.isEmpty {
                            Text("No Cellu yet.")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.5))
                                .padding(.top, 40)
                        } else {
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                                ForEach(store.silos) { silo in
                                    NavigationLink(value: HomeRoute(silo: silo, startURL: nil)) {
                                        SiloCard(silo: silo, proxy: store.proxy(for: silo))
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button {
                                            editingSilo = silo
                                        } label: {
                                            Label("Edit", systemImage: "pencil")
                                        }
                                        Button {
                                            reload(silo)
                                        } label: {
                                            Label("Reload", systemImage: "arrow.clockwise")
                                        }
                                        Button {
                                            rotateProxy(silo)
                                        } label: {
                                            Label("Rotate Proxy", systemImage: "arrow.triangle.2.circlepath")
                                        }
                                        .disabled(!store.canRotateProxy(for: silo))
                                        Button {
                                            copyURL(silo)
                                        } label: {
                                            Label("Copy URL", systemImage: "link")
                                        }
                                        Button {
                                            exportCookies(silo)
                                        } label: {
                                            Label("Export Cookies and Sign-ins", systemImage: "arrow.up.doc")
                                        }
                                        Button {
                                            duplicate(silo)
                                        } label: {
                                            Label("Duplicate Cellu", systemImage: "square.on.square")
                                        }
                                        Button {
                                            clearCache(silo)
                                        } label: {
                                            Label("Clear Cache", systemImage: "eraser")
                                        }
                                        Button(role: .destructive) {
                                            clearAllTarget = silo
                                        } label: {
                                            Label("Clear All Data", systemImage: "trash")
                                        }
                                        Button(role: .destructive) {
                                            deleteTarget = silo
                                        } label: {
                                            Label("Delete", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
                    .padding(.bottom, 16)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            // A file left by an export that was interrupted (the app was killed
            // while the sheet was up) is swept as soon as the shelf appears.
            .onAppear { SiloStore.removeExportFiles() }
            .safeAreaInset(edge: .bottom) { bottomBar }
            .confirmationDialog("Clear all data from \(clearAllTarget?.name ?? "this Cellu")?",
                                isPresented: presenting($clearAllTarget),
                                titleVisibility: .visible,
                                presenting: clearAllTarget) { silo in
                Button("Clear All Data", role: .destructive) {
                    // Let the dialog finish dismissing before touching WebKit.
                    DispatchQueue.main.async {
                        store.clearAllData(for: silo) {}
                    }
                }
            }
            .confirmationDialog("Delete \(deleteTarget?.name ?? "this Cellu")?",
                                isPresented: presenting($deleteTarget),
                                titleVisibility: .visible,
                                presenting: deleteTarget) { silo in
                Button("Delete", role: .destructive) {
                    // Let the menu and dialog close before the card disappears.
                    DispatchQueue.main.async {
                        store.remove(silo)
                    }
                }
            }
            .navigationDestination(for: HomeRoute.self) { route in
                BrowserScreen(silo: route.silo, store: store, initialURL: route.startURL)
            }
            .sheet(item: $newSilo) { draft in
                SiloEditorView(title: "New Cellu", silo: draft, proxies: store.proxies,
                               directRegion: store.directRegion,
                               phoneTunnel: store.phoneTunnel,
                               detectExit: { store.detectDirectRegion(force: true) },
                               canImportCookies: true) { saved in
                    store.add(saved)
                }
            }
            .sheet(item: $editingSilo) { draft in
                SiloEditorView(title: "Edit Cellu", silo: draft, proxies: store.proxies,
                               directRegion: store.directRegion,
                               phoneTunnel: store.phoneTunnel,
                               detectExit: { store.detectDirectRegion(force: true) }) { saved in
                    store.update(saved)
                }
            }
            .alert("Export could not finish",
                   isPresented: Binding(get: { exportFailure != nil },
                                        set: { if !$0 { exportFailure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(exportFailure ?? "")
            }
            .alert("\(noCookiesTarget?.name ?? "This Cellu") has no cookies yet",
                   isPresented: presenting($noCookiesTarget),
                   presenting: noCookiesTarget) { _ in
                Button("OK", role: .cancel) {}
            }
            .sheet(item: $cookieExport, onDismiss: {
                // Whatever is written now belongs to an export that is over.
                canShareExport = false
                SiloStore.removeExportFiles()
                lastExport = nil
            }) { export in
                ActivityView(items: [export.url],
                             onFinish: {},
                             onAppear: { canShareExport = true })
            }
            .alert("No variants left", isPresented: $showVariantsExhausted) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Cellu has worn all \(store.variantsTotal) variants on this phone. Delete Cellu and install it again to start from the first one.")
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .environmentObject(store)
            }
            // A link another app handed to Silo is opened in the book that was
            // last browsed. The app brings the shelf forward before handing it
            // over, and the link is cleared once it is on the stack.
            .task(id: incoming) {
                guard let value = incoming, let url = URL(string: value) else { return }
                incoming = nil
                handleIncoming(url)
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center) {
            Text("Cellu")
                .font(.system(size: 40, weight: .bold))
                .foregroundStyle(.white)

            Spacer()

            HStack(spacing: 12) {
                CircleButton(systemName: "plus") {
                    // A new book is handed a random phone; the sheet shows it
                    // and any phone can be chosen there instead. Once every
                    // variant is worn there is nothing left to hand out, and
                    // only a reinstall clears the record.
                    guard !store.variantsExhausted else {
                        showVariantsExhausted = true
                        return
                    }
                    newSilo = store.makeDraft(name: "Cellu \(store.silos.count + 1)",
                                              colorHex: SiloPalette.colors[store.silos.count % SiloPalette.colors.count],
                                              homeURL: "https://www.google.com")
                }
                CircleButton(systemName: "gearshape") {
                    showSettings = true
                }
            }
        }
        .padding(.top, 6)
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.white.opacity(0.45))

                TextField("Search or enter address", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.webSearch)
                    .submitLabel(.go)
                    .foregroundStyle(.white)
                    .onSubmit { search() }
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            .background(Capsule().fill(Color(white: 0.12)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.07)))

            Button {
                section = .notes
            } label: {
                Image(systemName: "note.text")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(white: 0.12)))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.07)))
                    .overlay(alignment: .topTrailing) {
                        if !store.notes.isEmpty {
                            Text(store.notes.count > 99 ? "99+" : String(store.notes.count))
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 5)
                                .frame(height: 16)
                                .background(Capsule().fill(.white))
                                .padding(3)
                        }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Notes")
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 4)
    }

    // MARK: - Opening links

    /// A link handed over by another app (Silo is set as the default browser,
    /// or a link was opened in Silo) opens straight in the Quick Silo.
    private func handleIncoming(_ url: URL) {
        newSilo = nil
        editingSilo = nil
        showSettings = false
        open(url.absoluteString)
    }

    private func open(_ destination: String) {
        guard let silo = store.externalSilo else { return }
        path.append(HomeRoute(silo: silo, startURL: destination))
    }

    // MARK: - Long-press actions

    /// Opens the silo again at its home page, like reloading a tab.
    private func reload(_ silo: Silo) {
        DispatchQueue.main.async {
            path.append(HomeRoute(silo: silo, startURL: silo.homeURL))
        }
    }

    /// Rotation happens in the store, which owns the proxy list.
    private func rotateProxy(_ silo: Silo) {
        DispatchQueue.main.async {
            store.rotateProxy(for: silo)
        }
    }

    private func copyURL(_ silo: Silo) {
        UIPasteboard.general.string = silo.homeURL
    }

    private func duplicate(_ silo: Silo) {
        DispatchQueue.main.async {
            store.duplicate(silo)
        }
    }

    /// Reads the Cellu's cookies and hands them over as a file the user can
    /// save, AirDrop or keep, the same file the editor can take back through
    /// Import Cookies. Cached files no longer travel: reading and encoding a
    /// live WebKit cache is what was ending the app on this item.
    ///
    /// Every step is wrapped so a failure is reported instead of ending the
    /// app: export is a read, and nothing it does should be able to close Cellu.
    /// The report says which step stopped, which is what names the real fault
    /// when a build still fails on a device.
    private func exportCookies(_ silo: Silo) {
        exportStep = "start"
        exportFailure = nil
        exportGeneration += 1
        let generation = exportGeneration
        let name = silo.name
        // Nothing is shared while a file is still being completed: a second
        // export replaces the first, and the first is deleted when it lands.
        canShareExport = false

        store.export(for: silo) { file in
            self.exportStep = "cookies read"
            guard !file.cookies.isEmpty else {
                self.exportStep = nil
                self.noCookiesTarget = silo
                return
            }
            // Only the cookies go in first, so a site whose saved sign-in never
            // arrives is still exported.
            self.writeAndShare(file, name: name, generation: generation)
        } knownSignIns: { signIns in
            // The same file again, now carrying each site's saved sign-in, so a
            // site that keeps its token in the page is still signed in after an
            // import. The cache is never read for an export.
            self.exportStep = "read saved sign-ins"
            DispatchQueue.main.async {
                guard self.exportGeneration == generation, let base = self.lastExport else {
                    self.exportStep = nil
                    return
                }
                let file = self.store.exportedFile(cookies: base.cookies,
                                                   cache: nil,
                                                   siteStorage: signIns,
                                                   history: base.history)
                self.writeAndShare(file, name: name, generation: generation)
            }
        }
    }

    /// Writes one step of an export and puts the share sheet up for it.
    ///
    /// The sheet is opened with the file that exists now, and opens again with
    /// the fuller file when the saved sign-ins land, so the reader is never
    /// waiting on a page that will not answer. A file that lands after the
    /// sheet has gone is deleted: it belongs to an export nobody asked for any
    /// more.
    private func writeAndShare(_ file: CelluCookies.File, name: String, generation: Int) {
        exportStep = "write file"
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let url = try SiloStore.writeExportFile(file, celluName: name)
                DispatchQueue.main.async {
                    guard self.exportGeneration == generation else {
                        try? FileManager.default.removeItem(at: url)
                        return
                    }
                    guard self.cookieExport != nil || self.canShareExport else {
                        // The sheet is gone and the reader is not looking for
                        // another: this file is a leftover.
                        try? FileManager.default.removeItem(at: url)
                        self.exportStep = nil
                        return
                    }
                    self.lastExport = file
                    self.exportStep = nil
                    self.cookieExport = CookieExport(url: url)
                }
            } catch {
                DispatchQueue.main.async {
                    self.exportStep = nil
                    self.exportFailure = "write the file: \(error)"
                }
            }
        }
    }

    /// Cached files only: cookies and logins stay, so the silo is still signed in.
    private func clearCache(_ silo: Silo) {
        DispatchQueue.main.async {
            store.clearCache(for: silo) {}
        }
    }

    /// A binding that is true while a target is set, so one dialog can describe
    /// whichever silo the menu was opened on.
    private func presenting(_ target: Binding<Silo?>) -> Binding<Bool> {
        Binding(get: { target.wrappedValue != nil },
                set: { if !$0 { target.wrappedValue = nil } })
    }

    private func search() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        query = ""
        open(trimmed)
    }
}

// MARK: - Pieces

/// The share sheet for one file. ShareLink is SwiftUI's own sheet but names the
/// item by its file name; the plain activity controller is used here so the
/// file is offered with the name it was written under.
/// The share sheet for one file, and the place the file is deleted again.
///
/// The export file holds live sign-ins, so it must not outlive the share: the
/// system clears the temporary folder when it likes, which is not soon enough.
/// The completion is asked about the share's own dismissal; the sheet is
/// gone by then, so the sheet's `onDisappear` is what actually deletes it.
private struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    let onFinish: () -> Void
    /// Called once the sheet is really on screen, so a file finished before
    /// then is known to be for an export the reader has not closed.
    let onAppear: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onFinish() }
        DispatchQueue.main.async { onAppear() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct CircleButton: View {
    let systemName: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(Circle().fill(Color(white: 0.14)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }
}

struct SiloCard: View {
    let silo: Silo
    let proxy: ProxySettings?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                flag
                Spacer(minLength: 2)
                Text(connectionLabel)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            Spacer(minLength: 2)

            Image(systemName: "globe")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Color(hex: silo.colorHex))

            Spacer(minLength: 2)

            Text(silo.name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(URL(string: silo.homeURL)?.host ?? silo.homeURL)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .frame(height: 112)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: silo.colorHex).opacity(0.30), Color(white: 0.08)],
                                     startPoint: .top, endPoint: .bottom))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.06))
        )
    }

    @ViewBuilder
    private var flag: some View {
        if let emoji = flagEmoji {
            Text(emoji)
                .font(.system(size: 14))
        } else {
            Image(systemName: "wifi")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.4))
        }
    }

    /// The proxy is only named while it can carry traffic: a proxy with no host
    /// or a bad port leaves the book on the device's own connection, and the
    /// card must never read as if the traffic went somewhere it does not.
    private var connectionLabel: String {
        guard let proxy, proxy.isUsable else { return "Local" }
        return proxy.name
    }

    private var flagEmoji: String? {
        guard let proxy, proxy.isUsable,
              let code = proxy.region?.countryCode, code.count == 2 else { return nil }
        let base: UInt32 = 127397
        var emoji = ""
        for scalar in code.uppercased().unicodeScalars {
            guard let flag = UnicodeScalar(base + scalar.value) else { return nil }
            emoji.unicodeScalars.append(flag)
        }
        return emoji
    }
}
