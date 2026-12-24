import SwiftUI

/// One Cellu on screen: its pages, up to five of them, and the strip that
/// switches between them.
///
/// Every tab is a page of the same Cellu — the same store, phone, proxy and
/// fingerprint — so a login made in one tab is there in the next. Only the page
/// differs. The tab's own web view is kept by `BrowserSessions`, keyed by the
/// tab, so switching back finds the page where it was left, scroll included.
struct BrowserScreen: View {
    let silo: Silo
    @EnvironmentObject private var store: SiloStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var tabs: [BrowserTabs.Tab] = []
    @State private var active: UUID?
    /// The live view of every tab opened in this visit. A tab that is not on
    /// screen keeps its web view, and so its page.
    @State private var models: [UUID: BrowserModel] = [:]
    /// Set when a probe for the exit region has finished without an answer,
    /// so the screen can say so and offer another try (build #78).
    @State private var exitProbeFailed = false

    private let initialURL: String?

    init(silo: Silo, store: SiloStore, initialURL: String? = nil) {
        self.silo = silo
        self.initialURL = initialURL
    }

    /// The Cellu with its persona matched to its exit country. Each tab is built
    /// from this copy, so no tab can disagree with another about where it is.
    private var resolved: Silo {
        silo.matched(to: store.proxy(for: silo), directRegion: store.directRegion)
    }

    /// The clock and language the pages are built with. When these move — a
    /// proxy answered where it exits, or a VPN came on — the open page is built
    /// again with the new persona instead of keeping the old clock until the
    /// Cellu is reopened (build #74).
    private var persona: String {
        resolved.timeZoneIdentifier + "|" + resolved.localeIdentifier
    }

    var body: some View {
        VStack(spacing: 0) {
            if let key = active, let model = models[key], !refusedProxy, !exitUnknown {
                BrowserPane(silo: silo,
                            model: model,
                            onDismiss: { dismiss() },
                            onAddress: { url in remember(url, for: key) },
                            onRebuild: { rebuild() })
                    .id(key)
            } else {
                ZStack {
                    Color(.systemBackground)
                    if refusedProxy {
                        refusalView
                    } else if exitUnknown {
                        waitingView
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if !tabs.isEmpty {
                tabStrip
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            store.markOpened(silo)
            // Opening the Cellu again lets its frozen pages continue and puts
            // the real proxy back on their stores (build #86).
            store.sessions.thaw(silo.id)
            // The phone's VPN may have moved since the app was last looked at,
            // so where this connection exits is asked again here. A fresh
            // answer costs nothing; a stale one names another country.
            store.detectDirectRegion()
            restore()
        }
        .onChange(of: persona) { _, _ in rebuild() }
        .onChange(of: exitUnknown) { _, waiting in
            // The exit answer landed: the held page is built now (build #78).
            if !waiting { rebuild() }
        }
        .onDisappear {
            // Leaving the screen keeps the sessions alive but frozen: the page
            // is written down for the tab that was on screen, so the Cellu also
            // comes back on that page after a restart.
            if let key = active {
                store.rememberPage(models[key]?.currentURL, for: silo)
            }
            // A link book that was not meant to be saved ends with the visit:
            // book, memory-only store and remembered page all go.
            store.endTemporaryBook(silo)
            // Minimizing freezes every page of this Cellu and cuts its internet
            // until it is opened again (build #86).
            store.sessions.freeze(silo.id)
        }
        .onChange(of: scenePhase) { _, phase in
            // Leaving the app with a Cellu on screen (the phone's home button)
            // freezes it the same way; coming back into the app lets it run.
            // Inactive is included: the app is already leaving the screen when
            // the home button is pressed or the phone is locked (build #124).
            if phase == .background || phase == .inactive {
                store.sessions.freeze(silo.id)
            } else if phase == .active {
                store.sessions.thaw(silo.id)
            }
        }
    }

    // MARK: - Exit and proxy gate

    /// True when this Cellu is bound to a proxy that cannot carry traffic: the
    /// proxy is missing, has no host or has a bad port. WebKit would install no
    /// override and the page would leave on this phone's own connection, so
    /// the Cellu refuses to open a page at all (build #78).
    private var refusedProxy: Bool {
        silo.activeProxyID != nil && store.proxy(for: silo)?.isUsable != true
    }

    /// True while this Cellu has no exit country to build a persona from. The
    /// page is held until the exit is known instead of opening on this phone's
    /// own language and clock (build #78). Device mode is this phone by design,
    /// and a Cellu with Detect the exit region off uses the fixed neutral
    /// persona, so both are ready at once.
    private var exitUnknown: Bool {
        if let proxy = store.proxy(for: silo), proxy.isUsable {
            return proxy.region == nil
        }
        if silo.deviceMode || !silo.matchesConnection { return false }
        return store.directRegion == nil
    }

    private var refusalView: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title2)
            Text("Proxy is not usable")
                .font(.headline)
            Text("This Cellu has a proxy with a missing address or a bad port. It will not open a page on this phone's own connection. Edit the proxy before you browse.")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Minimize") { dismiss() }
                .font(.footnote.weight(.semibold))
        }
        .padding(32)
    }

    private var waitingView: some View {
        VStack(spacing: 12) {
            if exitProbeFailed {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title2)
                Text("Exit region not known")
                    .font(.headline)
                Text("Cellu has not found where this connection exits. It will not open a page on this phone's own language and clock. Tap Try again.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                HStack(spacing: 16) {
                    Button("Try again") { requestExit(force: true) }
                        .font(.footnote.weight(.semibold))
                    Button("Minimize") { dismiss() }
                        .font(.footnote.weight(.semibold))
                }
            } else {
                ProgressView()
                Text("Checking exit region")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Minimize") { dismiss() }
                    .font(.footnote.weight(.semibold))
            }
        }
        .padding(32)
    }

    // MARK: - Tabs

    /// The tabs this Cellu had open come back, on the tab that was on screen.
    /// A Cellu that has none opens one, on the page it was last left on.
    private func restore() {
        guard tabs.isEmpty else { return }
        if let shelf = BrowserTabs.load(silo.id) {
            tabs = shelf.tabs
            let index = min(max(shelf.active, 0), tabs.count - 1)
            activate(tabs[index])
            return
        }
        let resume = initialURL ?? store.lastPage(for: resolved)
        let first = BrowserTabs.Tab(id: UUID(), url: resume ?? silo.homeURL)
        tabs = [first]
        activate(first)
    }

    /// Puts one tab on screen, making its view the first time it is shown. A tab
    /// that was opened before is left alone, so it comes back where it was.
    private func activate(_ tab: BrowserTabs.Tab) {
        active = tab.id
        save()
        guard models[tab.id] == nil else { return }
        // A proxy that cannot carry traffic, or a Cellu with no exit country
        // yet, loads no page (build #78): the page would leave on this phone's
        // own connection or open on this phone's own language and clock.
        guard !refusedProxy else { return }
        guard !exitUnknown else {
            requestExit(force: false)
            return
        }
        open(tab)
    }

    /// Asks where this Cellu's traffic exits. A proxy is asked through
    /// `detectRegion`; a direct Cellu asks its own connection through
    /// `detectDirectRegion`. There is no timeout that opens the page without an
    /// answer: a failed probe says so and offers Try again (build #78).
    private func requestExit(force: Bool) {
        exitProbeFailed = false
        if let proxy = store.proxy(for: silo), proxy.isUsable {
            store.detectRegion(for: proxy.id, force: force) { [self] in
                DispatchQueue.main.async { [self] in
                    if self.store.proxy(for: self.silo)?.region == nil {
                        self.exitProbeFailed = true
                    } else {
                        self.openActiveTabIfNeeded()
                    }
                }
            }
        } else {
            store.detectDirectRegion(force: force) { [self] _ in
                DispatchQueue.main.async { [self] in
                    if self.store.directRegion == nil {
                        self.exitProbeFailed = true
                    } else {
                        self.openActiveTabIfNeeded()
                    }
                }
            }
        }
    }

    /// Builds one tab's view with the persona this Cellu has now. A proxy whose
    /// saved exit is old is asked again in the background; the page opens on
    /// the saved answer and is rebuilt if the exit moved (build #76).
    private func open(_ tab: BrowserTabs.Tab) {
        if let proxy = store.proxy(for: silo) {
            store.detectRegion(for: proxy.id)
        }
        // A tab that already has a live (possibly frozen) web view is shown
        // again as it is: its page, history and scroll stay where they were and
        // nothing is loaded. Only a tab with no view yet starts on its URL
        // (build #123: before this, every return to the Cellu reloaded the tab).
        if store.sessions.hasModel(for: tab.id) {
            models[tab.id] = store.sessions.model(for: resolved, tab: tab.id, startURL: nil)
        } else {
            models[tab.id] = store.sessions.model(for: resolved, tab: tab.id, startURL: tab.url)
        }
    }

    /// Builds the tab on screen when it has no view yet.
    private func openActiveTabIfNeeded() {
        guard !refusedProxy, !exitUnknown else { return }
        guard let key = active, models[key] == nil,
              let current = tabs.first(where: { $0.id == key }) else { return }
        open(current)
    }

    private func addTab() {
        guard tabs.count < BrowserTabs.limit else { return }
        let tab = BrowserTabs.Tab(id: UUID(), url: silo.homeURL)
        tabs.append(tab)
        activate(tab)
    }

    /// Closing the last tab leaves the Cellu, the way closing the last tab leaves
    /// a browser: a book with nothing open is a book that is not open.
    private func close(_ tab: BrowserTabs.Tab) {
        guard tabs.count > 1 else {
            dismiss()
            return
        }
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tabs.remove(at: index)
        models[tab.id] = nil
        if active == tab.id {
            activate(tabs[min(index, tabs.count - 1)])
        } else {
            save()
        }
    }

    /// The Cellu's own settings changed, so the store replaced every view it
    /// held: the views on hand are the old ones. They are dropped, and the tab on
    /// screen is opened again in the rebuilt Cellu.
    private func rebuild() {
        models.removeAll()
        guard let tab = tabs.first(where: { $0.id == active }) else { return }
        activate(tab)
    }

    /// A tab's page moved: the tab keeps the page, so it comes back on it.
    private func remember(_ url: String, for key: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == key }),
              tabs[index].url != url else { return }
        tabs[index].url = url
        save()
    }

    private func save() {
        guard !tabs.isEmpty else { return }
        let index = tabs.firstIndex { $0.id == active } ?? 0
        BrowserTabs.save(BrowserTabs.Shelf(tabs: tabs, active: index), for: silo.id)
    }

    private func label(for tab: BrowserTabs.Tab) -> String {
        guard let host = URL(string: tab.url)?.host else { return "New tab" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private var tabStrip: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tabs) { tab in
                        tabChip(tab)
                    }
                }
                .padding(.horizontal, 2)
            }

            if tabs.count < BrowserTabs.limit {
                Button {
                    addTab()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 28)
                        .background(Capsule().fill(Color(.secondarySystemBackground)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New tab")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 4)
        .background {
            Rectangle()
                .fill(.bar)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private func tabChip(_ tab: BrowserTabs.Tab) -> some View {
        let isActive = tab.id == active
        return Button {
            activate(tab)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.on.square")
                    .font(.system(size: 10, weight: .semibold))
                Text(label(for: tab))
                    .font(.caption.weight(isActive ? .semibold : .regular))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .foregroundStyle(isActive ? .primary : .secondary)
            .background(Capsule().fill(isActive
                                       ? Color(hex: silo.colorHex).opacity(0.28)
                                       : Color(.secondarySystemBackground)))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) {
                close(tab)
            } label: {
                Label("Close tab", systemImage: "xmark")
            }
        }
        .accessibilityLabel("Tab \(label(for: tab))")
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }
}

/// The page of one tab: the web view, its notices and the bar under it.
struct BrowserPane: View {
    let silo: Silo
    @ObservedObject var model: BrowserModel
    var onDismiss: () -> Void
    /// Called with the page when the tab moves, so the tab remembers where it is.
    var onAddress: (String) -> Void
    /// Called when the Cellu was changed in a way that replaces every web view it
    /// has — compatibility mode, a new proxy, another phone.
    var onRebuild: () -> Void

    @EnvironmentObject private var store: SiloStore
    @State private var address = ""
    @State private var showHistory = false
    @State private var showCheck = false
    @State private var editingAddress = false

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
        .onAppear {
            model.prepare()
            address = model.addressText
            if let url = model.webView.url?.absoluteString {
                onAddress(url)
            }
        }
        .onChange(of: model.addressText) { _, newValue in
            if !editingAddress {
                address = newValue
            }
            if let url = model.webView.url?.absoluteString {
                onAddress(url)
            } else {
                onAddress(newValue)
            }
        }
        .sheet(isPresented: $showCheck) {
            SelfCheckView(silo: silo, proxy: store.proxy(for: silo), directRegion: store.directRegion)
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
                                onRebuild()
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
                            onRebuild()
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
                if model.canGoBack { model.goBack() } else { onDismiss() }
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

            // Minimize puts the book back on the shelf and freezes it: its
            // pages stop, its internet is cut, and nothing goes to the Cellu
            // until it is opened again, where it resumes exactly where it was
            // (build #86).
            Button {
                onDismiss()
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
                onRebuild()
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
