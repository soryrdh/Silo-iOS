import Foundation
import WebKit

final class SiloStore: ObservableObject {
    @Published private(set) var silos: [Silo] = []

    private let fileURL: URL

    init() {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = directory.appendingPathComponent("silos.json")
        load()
        if silos.isEmpty {
            silos = [
                Silo(name: "Personal", colorHex: "#0091FF", homeURL: "https://duckduckgo.com"),
                Silo(name: "Shopping", colorHex: "#FF9F0A", homeURL: "https://www.amazon.com")
            ]
            persist()
        }
    }

    // MARK: - CRUD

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

    // MARK: - WebKit storage

    func dataStore(for silo: Silo) -> WKWebsiteDataStore {
        if silo.isEphemeral {
            return .nonPersistent()
        }
        return WKWebsiteDataStore(forIdentifier: silo.storageID)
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
}
