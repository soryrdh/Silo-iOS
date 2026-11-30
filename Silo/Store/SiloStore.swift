import Foundation
import UIKit
import WebKit

final class SiloStore: ObservableObject {
    @Published private(set) var silos: [Silo] = []
    @Published private(set) var proxies: [ProxySettings] = []

    /// Engine used by the home screen's search bar.
    @Published private(set) var defaultSearchEngine: SearchEngine

    /// The silo the home search bar starts browsing in.
    @Published private(set) var lastOpenedID: UUID?

    /// The silo every outside link and the home search bar open in. It is a
    /// silo of its own, so browsing from other apps never mixes with a silo you
    /// made for something else. Always set once the store has loaded.
    @Published private(set) var defaultSiloID: UUID?

    /// Anti-fingerprinting settings new silos are created with.
    @Published private(set) var fingerprintDefaults: FingerprintSettings

    /// Where this device's own connection exits, detected the same way a proxy's
    /// region is. It is the persona for silos that browse without a proxy, so the
    /// language and time zone describe the connection rather than the phone's
    /// region setting.
    @Published private(set) var directRegion: ProxyRegion? = nil

    private static let engineKey = "silo.defaultSearchEngine"
    private static let lastSiloKey = "silo.lastOpenedSilo"
    private static let defaultSiloKey = "silo.defaultSilo"
    private static let fingerprintKey = "silo.fingerprintDefaults"
    private static let directRegionKey = "silo.directRegion"
    private static let directRegionCheckedKey = "silo.directRegionChecked"
    private static let usedUserAgentsKey = "silo.usedUserAgents"
    private static let lastPagesKey = "silo.lastPages"

    /// Every user agent this install has already shown. A silo only ever gets one
    /// that is not in here, and the memory is wiped once the whole pool has been
    /// used, after which the pool starts again from empty.
    private var usedUserAgentIndices: Set<Int> = []

    private let fileURL: URL
    private let proxiesURL: URL

    /// One data store per silo, so clearing acts on the same store browsing uses.
    private var dataStores: [UUID: WKWebsiteDataStore] = [:]

    /// The live web views of the books. Keeping them is what lets a book reopen
    /// on the page it was left on instead of starting again at its home page.
    private(set) lazy var sessions: BrowserSessions = {
        let sessions = BrowserSessions()
        sessions.store = self
        return sessions
    }()

    init() {
        fingerprintDefaults = SiloStore.loadFingerprintDefaults()
        defaultSearchEngine = SearchEngine(rawValue: UserDefaults.standard.string(forKey: SiloStore.engineKey) ?? "") ?? .google
        lastOpenedID = UserDefaults.standard.string(forKey: SiloStore.lastSiloKey).flatMap(UUID.init(uuidString:))
        defaultSiloID = UserDefaults.standard.string(forKey: SiloStore.defaultSiloKey).flatMap(UUID.init(uuidString:))
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = directory.appendingPathComponent("silos.json")
        proxiesURL = directory.appendingPathComponent("proxies.json")
        load()
        loadProxies()
        if silos.isEmpty {
            var personal = Silo(name: "Personal", colorHex: "#0091FF", homeURL: "https://www.google.com")
            var shopping = Silo(name: "Shopping", colorHex: "#FF9F0A", homeURL: "https://www.amazon.com")
            personal.userAgentIndex = 0
            shopping.userAgentIndex = 1
            silos = [personal, shopping]
            persist()
        }
        usedUserAgentIndices = SiloStore.loadUsedUserAgents()
        let assigned = Set(silos.map(\.userAgentIndex))
        if !assigned.isSubset(of: usedUserAgentIndices) {
            usedUserAgentIndices.formUnion(assigned)
            persistUsedUserAgents()
        }
        if let data = UserDefaults.standard.data(forKey: SiloStore.directRegionKey) {
            directRegion = try? JSONDecoder().decode(ProxyRegion.self, from: data)
        }
        // Every install has a Default Silo: the browser outside links land in.
        if defaultSiloID == nil || !silos.contains(where: { $0.id == defaultSiloID }) {
            let created = Silo(name: "Default", colorHex: "#5E5CE6", homeURL: "https://www.google.com")
            add(created)
            setDefaultSilo(created.id)
        }
        normalizeUserAgents()
        detectDirectRegion()
    }

    /// The width a page lays this phone out at, in CSS pixels. Every silo has to
    /// report a screen at least this wide, because the viewport itself is real.
    private static var deviceScreenWidth: Int {
        let bounds = UIScreen.main.bounds
        return Int(min(bounds.width, bounds.height).rounded())
    }

    /// Moves any silo saved on a phone that does not fit this one's viewport onto
    /// one that does. Runs on every launch, so a restored backup or a build from
    /// before this rule is repaired without the user doing anything.
    private func normalizeUserAgents() {
        let fitting = Set(UserAgentPool.compatibleIndices(minWidth: SiloStore.deviceScreenWidth))
        var changed = false
        for index in silos.indices where !fitting.contains(silos[index].userAgentIndex) {
            silos[index].userAgentIndex = nextUserAgentIndex(avoiding: silos[index].userAgentIndex)
            changed = true
        }
        if changed { persist() }
    }

    // MARK: - Silos

    /// New silos start with the anti-fingerprinting settings from Settings and
    /// a phone no other silo is already reporting.
    func add(_ silo: Silo) {
        var silo = silo
        fingerprintDefaults.apply(to: &silo)
        silo.usesFingerprintDefaults = true
        silo.userAgentIndex = nextUserAgentIndex()
        silos.append(silo)
        persist()
    }

    /// A user agent from the pool that has not been shown yet. Once every one has
    /// been used the memory is wiped and the pool starts over, so no agent repeats
    /// until the whole set is exhausted.
    private func nextUserAgentIndex(avoiding current: Int? = nil) -> Int {
        if usedUserAgentIndices.count >= UserAgentPool.count {
            usedUserAgentIndices.removeAll()
        }
        // Only phones whose screen is at least as wide as this one's viewport.
        let fitting = UserAgentPool.compatibleIndices(minWidth: SiloStore.deviceScreenWidth)
        var candidates = fitting.filter { !usedUserAgentIndices.contains($0) && $0 != current }
        if candidates.isEmpty {
            candidates = fitting.filter { $0 != current }
        }
        if candidates.isEmpty {
            candidates = fitting
        }
        // Prefer one no silo is reporting right now; after a reset that may be
        // impossible, and sharing is better than reusing a just-seen agent.
        let held = Set(silos.map(\.userAgentIndex))
        let free = candidates.filter { !held.contains($0) }
        let pick = (free.isEmpty ? candidates : free).randomElement() ?? 0
        usedUserAgentIndices.insert(pick)
        persistUsedUserAgents()
        return pick
    }

    private static func loadUsedUserAgents() -> Set<Int> {
        Set(UserDefaults.standard.array(forKey: SiloStore.usedUserAgentsKey) as? [Int] ?? [])
    }

    private func persistUsedUserAgents() {
        UserDefaults.standard.set(Array(usedUserAgentIndices), forKey: SiloStore.usedUserAgentsKey)
    }

    /// The silo gets a different phone the next time it opens. Called when a
    /// silo is closed and when its data is cleared.
    func rotateUserAgent(for silo: Silo) {
        guard let index = silos.firstIndex(where: { $0.id == silo.id }) else { return }
        let current = silos[index].userAgentIndex
        silos[index].userAgentIndex = nextUserAgentIndex(avoiding: current)
        persist()
    }

    // MARK: - Where each book was left

    private func storedLastPages() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: SiloStore.lastPagesKey) as? [String: String] ?? [:]
    }

    /// The page a book was last on. Nothing is remembered for an ephemeral
    /// book, which exists to leave no trace.
    func lastPage(for silo: Silo) -> String? {
        guard !silo.isEphemeral else { return nil }
        return storedLastPages()[silo.id.uuidString]
    }

    /// Remembers the page a book is on, so it resumes there after its web view
    /// is released, the app restarts or the book is reopened. Only web pages
    /// are kept: a blank or local page is not somewhere to come back to.
    func rememberPage(_ url: String?, for silo: Silo) {
        rememberPage(url, for: silo.id)
    }

    func rememberPage(_ url: String?, for id: UUID) {
        guard let silo = silos.first(where: { $0.id == id }), !silo.isEphemeral,
              let url, let page = URL(string: url),
              page.scheme == "http" || page.scheme == "https" else { return }
        var pages = storedLastPages()
        guard pages[id.uuidString] != url else { return }
        pages[id.uuidString] = url
        UserDefaults.standard.set(pages, forKey: SiloStore.lastPagesKey)
    }

    /// Forgets where a book was, so the next visit starts at its home page.
    func forgetPage(for silo: Silo) {
        var pages = storedLastPages()
        guard pages.removeValue(forKey: silo.id.uuidString) != nil else { return }
        UserDefaults.standard.set(pages, forKey: SiloStore.lastPagesKey)
    }

    func update(_ silo: Silo) {
        guard let index = silos.firstIndex(where: { $0.id == silo.id }) else { return }
        // Settings are baked into a web view when it is made, so a changed book
        // starts a fresh one; it still returns to the page it was on.
        sessions.discard(silo.id)
        var silo = silo
        // A silo whose options no longer match Settings has its own copy and
        // stops following later changes; one saved back to the defaults starts
        // following them again.
        silo.usesFingerprintDefaults = fingerprintDefaults.matches(silo)
        silo.activeProxyIndex = min(max(silo.activeProxyIndex, 0), max(0, silo.proxyIDs.count - 1))
        silos[index] = silo
        persist()
    }

    func remove(_ silo: Silo) {
        silos.removeAll { $0.id == silo.id }
        persist()
        forgetPage(for: silo)
        sessions.discard(silo.id)
        clearData(for: silo)
        keepDefaultSilo(afterRemoving: [silo])
    }

    func delete(at offsets: IndexSet) {
        let removed = offsets.compactMap { silos.indices.contains($0) ? silos[$0] : nil }
        silos = silos.enumerated().filter { !offsets.contains($0.offset) }.map { $0.element }
        persist()
        for silo in removed {
            forgetPage(for: silo)
            clearData(for: silo)
        }
        keepDefaultSilo(afterRemoving: removed)
    }

    /// Deleting the Default Silo hands the job to another silo, so outside
    /// links always have somewhere to open.
    private func keepDefaultSilo(afterRemoving removed: [Silo]) {
        guard let id = defaultSiloID, removed.contains(where: { $0.id == id }) else { return }
        setDefaultSilo(silos.first?.id)
    }

    // MARK: - Proxies

    func addProxy(_ proxy: ProxySettings) {
        proxies.append(proxy)
        persistProxies()
        refreshSilosUsing(proxy)
    }

    func updateProxy(_ proxy: ProxySettings) {
        guard let index = proxies.firstIndex(where: { $0.id == proxy.id }) else { return }
        proxies[index] = proxy
        persistProxies()
        refreshSilosUsing(proxy)
    }

    /// Proxies that can actually carry traffic: a proxy without a host would
    /// leave the silo with no connection at all.
    private var usableProxies: [ProxySettings] {
        proxies.filter(\.isUsable)
    }

    /// The proxies a silo can rotate between: the ones assigned to it that still
    /// exist. Configured servers are preferred, so a rotation does not drop the
    /// silo onto a half-filled proxy while real ones are available.
    private func rotationPool(for silo: Silo) -> [UUID] {
        let assigned = silo.proxyIDs.filter { id in proxies.contains { $0.id == id } }
        let usable = assigned.filter { id in usableProxies.contains { $0.id == id } }
        return usable.count > 1 ? usable : assigned
    }

    /// Whether this silo has another of its own proxies to rotate to.
    func canRotateProxy(for silo: Silo) -> Bool {
        rotationPool(for: silo).count > 1
    }

    /// Moves a silo on to the next proxy in its own list, so its exit country
    /// can change without opening the editor. `nil` when the silo has only one
    /// proxy of its own.
    @discardableResult
    func rotateProxy(for silo: Silo) -> ProxySettings? {
        let pool = rotationPool(for: silo)
        guard pool.count > 1,
              let index = silos.firstIndex(where: { $0.id == silo.id }) else { return nil }
        let position = pool.firstIndex { $0 == silos[index].activeProxyID } ?? -1
        let nextID = pool[(position + 1) % pool.count]
        guard let next = proxies.first(where: { $0.id == nextID }) else { return nil }
        silos[index].activeProxyIndex = max(0, silos[index].proxyIDs.firstIndex(of: nextID) ?? 0)
        persist()
        // A proxy is bound to the web view when it is made, so the next visit
        // builds one for the new exit country.
        sessions.discard(silo.id)
        return next
    }

    /// An independent copy of a silo: same name, colour, options and proxy, but
    /// a new identifier and a new empty WebKit store, so it never shares a
    /// cookie or a login with the silo it came from. It also gets its own phone
    /// from the pool, which is what makes it a separate identity.
    @discardableResult
    func duplicate(_ silo: Silo) -> Silo {
        var copy = silo
        copy.id = UUID()
        copy.storageID = UUID()
        copy.name = "\(silo.name) copy"
        copy.createdAt = Date()
        copy.userAgentIndex = nextUserAgentIndex()
        // Same routes in the same order, starting on the same one.
        copy.proxyIDs = silo.proxyIDs
        copy.activeProxyIndex = silo.activeProxyIndex
        silos.append(copy)
        persist()
        return copy
    }

    func removeProxy(_ proxy: ProxySettings) {
        proxies.removeAll { $0.id == proxy.id }
        persistProxies()
        // A deleted proxy leaves every silo that had it, and a silo whose list
        // is now empty goes back to the device's own connection.
        for index in silos.indices where silos[index].proxyIDs.contains(proxy.id) {
            silos[index].proxyIDs.removeAll { $0 == proxy.id }
            silos[index].activeProxyIndex = min(silos[index].activeProxyIndex,
                                                max(0, silos[index].proxyIDs.count - 1))
            sessions.discard(silos[index].id)
        }
        persist()
    }

    func markOpened(_ silo: Silo) {
        lastOpenedID = silo.id
        UserDefaults.standard.set(silo.id.uuidString, forKey: SiloStore.lastSiloKey)
    }

    /// The Default Silo itself.
    var defaultSilo: Silo? {
        guard let id = defaultSiloID else { return nil }
        return silos.first { $0.id == id }
    }

    /// Where an address typed on the home screen or a link handed to Silo by
    /// another app opens: the Default Silo, then the last one browsed, then any.
    var externalSilo: Silo? {
        if let silo = defaultSilo { return silo }
        if let id = lastOpenedID, let silo = silos.first(where: { $0.id == id }) {
            return silo
        }
        return silos.first
    }

    func setDefaultSilo(_ id: UUID?) {
        defaultSiloID = id
        if let id {
            UserDefaults.standard.set(id.uuidString, forKey: SiloStore.defaultSiloKey)
        } else {
            UserDefaults.standard.removeObject(forKey: SiloStore.defaultSiloKey)
        }
    }

    /// Changing an option here changes the browser for every silo that still
    /// uses these defaults. A silo whose own editor set different options keeps
    /// them.
    func setFingerprintDefaults(_ settings: FingerprintSettings) {
        fingerprintDefaults = settings
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: SiloStore.fingerprintKey)
        }
        var changed = false
        for index in silos.indices where silos[index].usesFingerprintDefaults {
            settings.apply(to: &silos[index])
            changed = true
        }
        if changed { persist() }
    }

    private static func loadFingerprintDefaults() -> FingerprintSettings {
        guard let data = UserDefaults.standard.data(forKey: SiloStore.fingerprintKey),
              let settings = try? JSONDecoder().decode(FingerprintSettings.self, from: data) else {
            return FingerprintSettings()
        }
        return settings
    }

    func setDefaultSearchEngine(_ engine: SearchEngine) {
        defaultSearchEngine = engine
        UserDefaults.standard.set(engine.rawValue, forKey: SiloStore.engineKey)
    }

    /// The proxy carrying this silo's traffic right now, which is the one
    /// Rotate Proxy moves between.
    func proxy(for silo: Silo) -> ProxySettings? {
        guard let id = silo.activeProxyID else { return nil }
        return proxies.first { $0.id == id }
    }

    /// Language the silo types in. Taken from the same persona browsing uses, so
    /// the keyboard can never disagree with the language pages receive: the
    /// proxy's exit region, or this device's own connection's exit region.
    func keyboardLanguageCode(for silo: Silo) -> String? {
        let locale = silo.matched(to: proxy(for: silo), directRegion: directRegion).localeIdentifier
        return locale.split(separator: "_").first.map(String.init)
    }

    /// Refreshes where the device's own connection exits, at most once every six
    /// hours. A stale region is better than delaying the first page load.
    func detectDirectRegion(force: Bool = false) {
        let last = UserDefaults.standard.object(forKey: SiloStore.directRegionCheckedKey) as? Date
        if !force, directRegion != nil, let last,
           Date().timeIntervalSince(last) < 6 * 3600 {
            return
        }
        ProxyProbe.detectDirect { [weak self] result in
            guard let self, case let .success(region) = result else { return }
            DispatchQueue.main.async {
                self.directRegion = region
                if let data = try? JSONEncoder().encode(region) {
                    UserDefaults.standard.set(data, forKey: SiloStore.directRegionKey)
                }
                UserDefaults.standard.set(Date(), forKey: SiloStore.directRegionCheckedKey)
            }
        }
    }

    /// Rebinding a silo to a changed proxy: the browsing model resolves the
    /// persona at load time, so the stored silo only needs the link.
    private func refreshSilosUsing(_ proxy: ProxySettings) {
        guard silos.contains(where: { $0.proxyIDs.contains(proxy.id) }) else { return }
        // The connection is part of the web view, so each book using this proxy
        // gets a fresh one on its next visit.
        for silo in silos where silo.proxyIDs.contains(proxy.id) {
            sessions.discard(silo.id)
        }
        persist()
    }

    // MARK: - WebKit storage

    func dataStore(for silo: Silo) -> WKWebsiteDataStore {
        if silo.isEphemeral {
            let store = WKWebsiteDataStore.nonPersistent()
            ProxyConfigurator.apply(proxy(for: silo), to: store)
            return store
        }
        let store: WKWebsiteDataStore
        if let existing = dataStores[silo.storageID] {
            store = existing
        } else {
            store = WKWebsiteDataStore(forIdentifier: silo.storageID)
            dataStores[silo.storageID] = store
        }
        ProxyConfigurator.apply(proxy(for: silo), to: store)
        return store
    }

    func clearData(for silo: Silo) {
        clearAllData(for: silo) {}
    }

    // MARK: - Storage

    /// Byte counts shown by the Storage screen. WebKit has no public API for the
    /// size of a data store before iOS 26, so this measures the folders WebKit
    /// keeps for the silo's identifier inside the app's Library: site data under
    /// `Library/WebKit` and on-disk caches under `Library/Caches`. Ephemeral
    /// silos keep nothing on disk and always report zero.
    func storageSize(for silo: Silo, completion: @escaping (Int64) -> Void) {
        guard !silo.isEphemeral else {
            DispatchQueue.main.async { completion(0) }
            return
        }
        let identifier = silo.storageID
        DispatchQueue.global(qos: .userInitiated).async {
            let bytes = SiloStore.diskUsage(for: identifier)
            DispatchQueue.main.async { completion(bytes) }
        }
    }

    private static func diskUsage(for identifier: UUID) -> Int64 {
        var bytes: Int64 = 0
        for root in entries(named: identifier, inSubdirectory: "WebKit")
                    + entries(named: identifier, inSubdirectory: "Caches") {
            bytes += size(of: root)
        }
        return bytes
    }

    private static func libraryDirectory() -> URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
    }

    /// Every folder or file WebKit keeps for one store identifier under a
    /// Library subdirectory, such as `Library/WebKit` or `Library/Caches`.
    private static func entries(named identifier: UUID, inSubdirectory name: String) -> [URL] {
        let manager = FileManager.default
        guard let library = libraryDirectory() else { return [] }
        let root = library.appendingPathComponent(name, isDirectory: true)
        let target = identifier.uuidString.lowercased()
        var matches: [URL] = []
        guard let walker = manager.enumerator(at: root,
                                              includingPropertiesForKeys: [.isDirectoryKey],
                                              options: [.skipsHiddenFiles]) else { return [] }
        for case let url as URL in walker {
            if url.lastPathComponent.lowercased() == target {
                matches.append(url)
                walker.skipDescendants()
            }
        }
        return matches
    }

    private static func size(of root: URL) -> Int64 {
        let manager = FileManager.default
        let isDirectory = (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        guard isDirectory else {
            let values = try? root.resourceValues(forKeys: [.fileSizeKey])
            return Int64(values?.fileSize ?? 0)
        }
        var bytes: Int64 = 0
        guard let walker = manager.enumerator(at: root,
                                              includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                              options: [.skipsHiddenFiles]) else { return 0 }
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            if values?.isRegularFile == true, let size = values?.fileSize {
                bytes += Int64(size)
            }
        }
        return bytes
    }

    /// Clears cached files and caches but keeps cookies, localStorage and other
    /// site data, so sessions stay signed in.
    ///
    /// Uses WebKit's oldest clearing call: it needs no data records and no store
    /// lifetime, so it cannot fail on a store a page is still using. WebKit
    /// deletes its own files, so nothing here touches `Library` by hand.
    func clearCache(for silo: Silo, completion: @escaping () -> Void) {
        guard !silo.isEphemeral else {
            DispatchQueue.main.async { completion() }
            return
        }
        let store = dataStore(for: silo)
        store.removeData(ofTypes: SiloStore.cacheTypes, modifiedSince: .distantPast) {
            DispatchQueue.main.async { completion() }
        }
    }

    /// Removes everything a silo holds: cookies, caches, localStorage,
    /// IndexedDB, databases and service workers. WebKit deletes the whole store
    /// for the identifier; when a page still holds that store WebKit refuses to
    /// delete it, so the silo's records are removed instead and it is emptied
    /// either way. The silo comes back on a new phone once it is empty.
    func clearAllData(for silo: Silo, completion: @escaping () -> Void) {
        // Clearing data is the one thing that ends a session: this book starts
        // again at its home page with a new phone.
        forgetPage(for: silo)
        sessions.discard(silo.id)
        guard !silo.isEphemeral else {
            DispatchQueue.main.async {
                self.rotateUserAgent(for: silo)
                completion()
            }
            return
        }
        dataStores[silo.storageID] = nil
        let identifier = silo.storageID
        // Only remove a store that exists on disk: asking WebKit to delete one
        // it never created is what a silo that was never opened would do.
        WKWebsiteDataStore.fetchAllDataStoreIdentifiers { identifiers in
            DispatchQueue.main.async {
                guard identifiers.contains(identifier) else {
                    // Nothing ever reached disk, so the silo is already empty.
                    self.rotateUserAgent(for: silo)
                    completion()
                    return
                }
                WKWebsiteDataStore.remove(forIdentifier: identifier) { error in
                    DispatchQueue.main.async {
                        if error == nil {
                            self.rotateUserAgent(for: silo)
                            completion()
                        } else {
                            self.clearEveryRecord(of: silo, completion: completion)
                        }
                    }
                }
            }
        }
    }

    /// Fallback when the silo's store cannot be deleted because something still
    /// holds it: clear every kind of site data it contains instead.
    private func clearEveryRecord(of silo: Silo, completion: @escaping () -> Void) {
        let store = dataStore(for: silo)
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                         modifiedSince: .distantPast) {
            DispatchQueue.main.async {
                self.rotateUserAgent(for: silo)
                completion()
            }
        }
    }

    private static let cacheTypes: Set<String> = [
        WKWebsiteDataTypeDiskCache,
        WKWebsiteDataTypeMemoryCache,
        WKWebsiteDataTypeOfflineWebApplicationCache,
        WKWebsiteDataTypeFetchCache,
        WKWebsiteDataTypeServiceWorkerRegistrations
    ]

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        silos = (try? JSONDecoder().decode([Silo].self, from: data)) ?? []
        // Silos saved by earlier builds have no follow flag. One that matches
        // the stored defaults keeps following them; one that differs already
        // had its own copy, so it keeps that.
        for index in silos.indices where silos[index].customFingerprintFlag == nil {
            silos[index].usesFingerprintDefaults = fingerprintDefaults.matches(silos[index])
        }
        var migrated = false
        // A file saved before these rules existed can hold half a device: the
        // agent on with the hardware off, or the hardware on with the agent
        // off. Both are the mismatch the rules exist to stop, so the agent
        // decides here and the rest follows it.
        for index in silos.indices {
            if silos[index].spoofUserAgent, !silos[index].hasEverySpoof {
                silos[index].spoofUserAgent = true
                migrated = true
            } else if !silos[index].spoofUserAgent, silos[index].hasActiveSpoof {
                silos[index].spoofUserAgent = false
                migrated = true
            }
        }
        // A silo saved when it could hold only one proxy keeps that proxy.
        for index in silos.indices where silos[index].proxyIDs.isEmpty {
            if let legacy = silos[index].proxyID {
                silos[index].proxyIDs = [legacy]
                migrated = true
            }
        }
        if migrated { persist() }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(silos) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    private func loadProxies() {
        guard let data = try? Data(contentsOf: proxiesURL) else { return }
        proxies = (try? JSONDecoder().decode([ProxySettings].self, from: data)) ?? []
    }

    private func persistProxies() {
        guard let data = try? JSONEncoder().encode(proxies) else { return }
        try? data.write(to: proxiesURL, options: .atomic)
    }
}
