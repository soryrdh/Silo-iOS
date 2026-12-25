import Foundation

/// The permanent record of every Cellu identity this install has ever handed
/// out (build #123).
///
/// A row is written the moment a Cellu is created and again whenever it takes
/// a new identity. It keeps every value that identity was made from: the phone
/// row, the Safari string, the variant, the device ID, the canvas seed and
/// strengths, the audio seed, drift and gain, the screen, cores, GPU and
/// storage pair. When the bundled check reads the real visitor ID, canvas hash
/// and audio hash, those are attached to the same row.
///
/// Rows are never deleted, not even when a Cellu leaves the shelf, so a later
/// Cellu can never wear a visitor ID, canvas noise, audio noise or browser
/// string that an earlier one already wore. Memory-only and link Cellus leave
/// nothing on disk and are not written, because they promise that.
enum CelluLedger {
    struct Identity: Codable, Hashable {
        let id: UUID
        var siloID: String
        var name: String
        var createdAt: Date
        var updatedAt: Date
        var phoneIndex: Int
        var variant: Int
        var variantID: Int
        var agent: String
        var deviceID: String
        var canvasSeed: Int
        var canvasDensityPercent: Int
        var canvasStep: Int
        var canvasTint: Int
        var audioSeed: Int
        var audioDriftMillionths: Int
        var audioGainMillionths: Int
        var width: Int
        var height: Int
        var scale: Int
        var cores: Int
        var gpuVendor: String
        var gpuRenderer: String
        var storageOffsetGB: Int
        var storageFillMegabytesPerDay: Int
        /// The real visitor ID the bundled check read for this identity.
        var visitorID: String? = nil
        var canvasHash: String? = nil
        var audioHash: String? = nil
        var verifiedAt: Date? = nil
    }

    private static let fileName = "cellu-identities.json"

    private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(fileName)
    }

    static func load() -> [Identity] {
        guard let data = try? Data(contentsOf: fileURL),
              let rows = try? JSONDecoder().decode([Identity].self, from: data) else { return [] }
        return rows
    }

    private static func save(_ rows: [Identity]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(rows) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }

    /// Saves this Cellu's identity values permanently. A repeat call for the
    /// same identity only refreshes its name and date; a new variant or phone
    /// adds a new row, so the old identity stays in the record for good.
    static func record(_ silo: Silo) {
        guard !silo.isEphemeral, !silo.isTemporary else { return }
        var rows = load()
        let profile = UserAgentPool.profile(at: silo.userAgentIndex, variant: silo.variant)
        let agent = silo.userAgent
        let key = silo.id.uuidString
        if let index = rows.lastIndex(where: { $0.siloID == key }) {
            let existing = rows[index]
            if existing.variantID == silo.variantID
                && existing.agent == agent
                && existing.canvasSeed == profile.canvasSeed
                && existing.audioSeed == profile.audioSeed
                && existing.deviceID == silo.deviceIdentifier {
                rows[index].name = silo.name
                rows[index].updatedAt = Date()
                save(rows)
                return
            }
        }
        rows.append(Identity(id: UUID(),
                             siloID: key,
                             name: silo.name,
                             createdAt: Date(),
                             updatedAt: Date(),
                             phoneIndex: silo.userAgentIndex,
                             variant: silo.variant,
                             variantID: silo.variantID,
                             agent: agent,
                             deviceID: silo.deviceIdentifier,
                             canvasSeed: profile.canvasSeed,
                             canvasDensityPercent: profile.canvasDensityPercent,
                             canvasStep: profile.canvasStep,
                             canvasTint: profile.canvasTint,
                             audioSeed: profile.audioSeed,
                             audioDriftMillionths: profile.audioDriftMillionths,
                             audioGainMillionths: profile.audioGainMillionths,
                             width: profile.width,
                             height: profile.height,
                             scale: profile.scale,
                             cores: profile.cores,
                             gpuVendor: profile.gpu.vendor,
                             gpuRenderer: profile.gpu.renderer,
                             storageOffsetGB: profile.storageOffsetGB,
                             storageFillMegabytesPerDay: profile.storageFillMegabytesPerDay))
        save(rows)
    }

    /// Attaches the real readings from the bundled check to the identity this
    /// Cellu wears now. The visitor ID, canvas hash and audio hash are stored
    /// permanently with the values that produced them.
    static func attachReading(siloID: UUID, visitorID: String, canvas: String?, audio: String?) {
        var rows = load()
        let key = siloID.uuidString
        guard let index = rows.lastIndex(where: { $0.siloID == key }) else { return }
        rows[index].visitorID = visitorID
        if let canvas { rows[index].canvasHash = canvas }
        if let audio { rows[index].audioHash = audio }
        rows[index].verifiedAt = Date()
        rows[index].updatedAt = Date()
        save(rows)
    }

    /// True when any saved identity other than `excluding` already wears this
    /// variant number.
    static func holds(variantID: Int, excluding siloID: UUID?) -> Bool {
        let key = siloID?.uuidString
        return load().contains { row in
            row.variantID == variantID && row.siloID != key
        }
    }

    /// True when any saved identity other than `excluding` already wore this
    /// Safari string (build #126). Build #130 gives each string four identities,
    /// so a string may be worn again on a free identity; this is read only to
    /// prefer a string this install has never worn, never to refuse one.
    static func holds(agent: String, excluding siloID: UUID?) -> Bool {
        let key = siloID?.uuidString
        return load().contains { row in
            row.agent == agent && row.siloID != key
        }
    }

    /// True when any saved identity other than `excluding` already reported
    /// this visitor ID.
    static func holds(visitorID: String, excluding siloID: UUID?) -> Bool {
        let key = siloID?.uuidString
        return load().contains { row in
            row.visitorID == visitorID && row.siloID != key
        }
    }

    /// What a draft would repeat from any identity in the permanent record.
    static func sharedDetails(of silo: Silo) -> [String] {
        let key = silo.id.uuidString
        let profile = UserAgentPool.profile(at: silo.userAgentIndex, variant: silo.variant)
        let device = silo.deviceIdentifier
        let variantID = silo.variantID
        var shared: [String] = []
        // Build #130: four identities share one Safari string, so the string
        // itself is not a repeat; the identity, canvas, audio, storage and
        // device ID still are.
        for row in load() where row.siloID != key {
            if row.variantID == variantID { shared.append("variant with \(row.name)") }
            if row.deviceID == device { shared.append("device ID with \(row.name)") }
            if row.canvasSeed == profile.canvasSeed
                && row.canvasDensityPercent == profile.canvasDensityPercent
                && row.canvasStep == profile.canvasStep
                && row.canvasTint == profile.canvasTint {
                shared.append("canvas with \(row.name)")
            }
            if row.audioSeed == profile.audioSeed
                && row.audioDriftMillionths == profile.audioDriftMillionths
                && row.audioGainMillionths == profile.audioGainMillionths {
                shared.append("audio with \(row.name)")
            }
            if row.storageOffsetGB == profile.storageOffsetGB
                && row.storageFillMegabytesPerDay == profile.storageFillMegabytesPerDay {
                shared.append("storage with \(row.name)")
            }
        }
        return shared
    }
}
