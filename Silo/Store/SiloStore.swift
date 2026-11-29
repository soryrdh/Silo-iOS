import Foundation
import WebKit

final class SiloStore: ObservableObject {
    @Published private(set) var silos: [Silo] = []
    @Published private(set) var proxies: [ProxySettings] = []

    private let fileURL: URL
    private let proxiesURL: URL

    init() {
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
    }

    func delete(at offsets: IndexSet) {
        let removed = offsets.compactMap { silos.indices.contains($0) ? silos[$0] : nil }
        silos = silos.enumerated().filter { !offsets.contains($0.offset) }.map { $0.element }
        persist()
        for silo in removed {
            clearData(for: silo)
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
        let store = dataStore(for: silo)
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        store.fetchDataRecords(ofTypes: types) { records in
            store.removeData(ofTypes: types, for: records) {}
        }
    }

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
