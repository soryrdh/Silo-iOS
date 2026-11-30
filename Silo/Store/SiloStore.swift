import Foundation
import WebKit

final class SiloStore: ObservableObject {
    @Published private(set) var silos: [Silo] = []
    @Published private(set) var proxies: [ProxySettings] = []

    /// Engine used by the home screen's search bar.
    @Published private(set) var defaultSearchEngine: SearchEngine

    /// The silo the home search bar starts browsing in.
    @Published private(set) var lastOpenedID: UUID?

    /// The silo that opens links handed to Silo by other apps (Silo as the
    /// default browser). `nil` means use the silo browsed last.
    @Published private(set) var quickSiloID: UUID?

    private static let engineKey = "silo.defaultSearchEngine"
    private static let lastSiloKey = "silo.lastOpenedSilo"
    private static let quickSiloKey = "silo.quickSilo"

    private let fileURL: URL
    private let proxiesURL: URL

    init() {
        defaultSearchEngine = SearchEngine(rawValue: UserDefaults.standard.string(forKey: SiloStore.engineKey) ?? "") ?? .duckduckgo
        lastOpenedID = UserDefaults.standard.string(forKey: SiloStore.lastSiloKey).flatMap(UUID.init(uuidString:))
        quickSiloID = UserDefaults.standard.string(forKey: SiloStore.quickSiloKey).flatMap(UUID.init(uuidString:))
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = directory.appendingPathComponent("silos.json")
        proxiesURL = directory.appendingPathComponent("proxies.json")
        load()
        loadProxies()
        if silos.isEmpty {
            silos = [
                Silo(name: "Personal", colorHex: "#0091FF", homeURL: "https://duckduckgo.com"),
                Silo(name: "Shopping", colorHex: "#FF9F0A", homeURL: "https://www.amazon.com")
            ]
            persist()
        }
    }

    // MARK: - Silos

    func add(_ silo: Silo) {
        silos.append(silo)
        persist()
    }

    func update(_ silo: Silo) {
        guard let index = silos.firstIndex(where: { $0.id == silo.id }) else { return }
        silos[index] = silo
        persist()
    }

    func remove(_ silo: Silo) {
        silos.removeAll { $0.id == silo.id }
        persist()
        clearData(for: silo)
        if quickSiloID == silo.id { setQuickSilo(nil) }
    }

    func delete(at offsets: IndexSet) {
        let removed = offsets.compactMap { silos.indices.contains($0) ? silos[$0] : nil }
        silos = silos.enumerated().filter { !offsets.contains($0.offset) }.map { $0.element }
        persist()
        for silo in removed {
            clearData(for: silo)
        }
        if let id = quickSiloID, removed.contains(where: { $0.id == id }) {
            setQuickSilo(nil)
        }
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

    func removeProxy(_ proxy: ProxySettings) {
        proxies.removeAll { $0.id == proxy.id }
        persistProxies()
        for index in silos.indices where silos[index].proxyID == proxy.id {
            silos[index].proxyID = nil
        }
        persist()
    }

    func markOpened(_ silo: Silo) {
        lastOpenedID = silo.id
        UserDefaults.standard.set(silo.id.uuidString, forKey: SiloStore.lastSiloKey)
    }

    /// Where an address typed on the home screen or a link handed to Silo
    /// opens: the chosen Quick Silo, then the last silo browsed, then any.
    var quickSilo: Silo? {
        if let id = quickSiloID, let silo = silos.first(where: { $0.id == id }) {
            return silo
        }
        if let id = lastOpenedID, let silo = silos.first(where: { $0.id == id }) {
            return silo
        }
        return silos.first
    }

    func setQuickSilo(_ id: UUID?) {
        quickSiloID = id
        if let id {
            UserDefaults.standard.set(id.uuidString, forKey: SiloStore.quickSiloKey)
        } else {
            UserDefaults.standard.removeObject(forKey: SiloStore.quickSiloKey)
        }
    }

    func setDefaultSearchEngine(_ engine: SearchEngine) {
        defaultSearchEngine = engine
        UserDefaults.standard.set(engine.rawValue, forKey: SiloStore.engineKey)
    }

    func proxy(for silo: Silo) -> ProxySettings? {
        guard let id = silo.proxyID else { return nil }
        return proxies.first { $0.id == id }
    }

    /// Rebinding a silo to a changed proxy: the browsing model resolves the
    /// persona at load time, so the stored silo only needs the link.
    private func refreshSilosUsing(_ proxy: ProxySettings) {
        guard silos.contains(where: { $0.proxyID == proxy.id }) else { return }
        persist()
    }

    // MARK: - WebKit storage

    func dataStore(for silo: Silo) -> WKWebsiteDataStore {
        let store: WKWebsiteDataStore = silo.isEphemeral
            ? .nonPersistent()
            : WKWebsiteDataStore(forIdentifier: silo.storageID)
        ProxyConfigurator.apply(proxy(for: silo), to: store)
        return store
    }

    func clearData(for silo: Silo) {
        clearAllData(for: silo) {}
    }

    // MARK: - Storage

    /// Byte counts shown by the Storage screen. WebKit has no public API for the
    /// size of a data store before iOS 26, so this measures the folders WebKit
    /// keeps for the silo's identifier inside the app's Library. Ephemeral silos
    /// keep nothing on disk and always report zero.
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
        let manager = FileManager.default
        guard let library = manager.urls(for: .libraryDirectory, in: .userDomainMask).first else { return 0 }
        let webKit = library.appendingPathComponent("WebKit", isDirectory: true)
        let target = identifier.uuidString.lowercased()

        var matches: [URL] = []
        if let walker = manager.enumerator(at: webKit,
                                           includingPropertiesForKeys: [.isDirectoryKey],
                                           options: [.skipsHiddenFiles]) {
            for case let url as URL in walker {
                let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDirectory, url.lastPathComponent.lowercased() == target {
                    matches.append(url)
                    walker.skipDescendants()
                }
                if matches.count == 4 { break }
            }
        }

        var bytes: Int64 = 0
        for root in matches {
            guard let walker = manager.enumerator(at: root,
                                                  includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                                  options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in walker {
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                if values?.isRegularFile == true, let size = values?.fileSize {
                    bytes += Int64(size)
                }
            }
        }
        return bytes
    }

    /// Clears cached files and caches but keeps cookies, localStorage and other
    /// site data, so sessions stay signed in.
    func clearCache(for silo: Silo, completion: @escaping () -> Void) {
        guard !silo.isEphemeral else {
            DispatchQueue.main.async { completion() }
            return
        }
        let dataStore = WKWebsiteDataStore(forIdentifier: silo.storageID)
        let types = SiloStore.cacheTypes
        dataStore.fetchDataRecords(ofTypes: types) { records in
            dataStore.removeData(ofTypes: types, for: records) {
                DispatchQueue.main.async { completion() }
            }
        }
    }

    /// Removes everything a silo holds: cookies, caches, localStorage,
    /// IndexedDB and databases.
    func clearAllData(for silo: Silo, completion: @escaping () -> Void) {
        guard !silo.isEphemeral else {
            DispatchQueue.main.async { completion() }
            return
        }
        let dataStore = WKWebsiteDataStore(forIdentifier: silo.storageID)
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        dataStore.fetchDataRecords(ofTypes: types) { records in
            dataStore.removeData(ofTypes: types, for: records) {
                DispatchQueue.main.async { completion() }
            }
        }
    }

    private static let cacheTypes: Set<String> = [
        WKWebsiteDataTypeDiskCache,
        WKWebsiteDataTypeMemoryCache,
        WKWebsiteDataTypeOfflineWebApplicationCache,
        WKWebsiteDataTypeFetchCache
    ]

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        silos = (try? JSONDecoder().decode([Silo].self, from: data)) ?? []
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
