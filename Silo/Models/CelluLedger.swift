import Foundation

/// The permanent record of every Cellu this install has ever saved.
///
/// One row per Cellu, kept in its own file, and never deleted when the Cellu
/// leaves the shelf: the point of the record is to remember an identity that
/// was handed out once. Each row combines two things that belong to that Cellu:
///
/// - **its fingerprint** — the phone it reports, its variant, device number
///   and device ID, and the screen, canvas, audio, text and storage settings
///   that variant paints;
/// - **its Trustpilot fingerprint** — the visitor ID the fingerprint agent read
///   on the Trustpilot page, and its confidence.
///
/// The pickers in `SiloStore` compare a new Cellu against every row, so a new
/// Cellu is a brand-new browser, and a brand-new phone while the pool has one.
///
/// Memory-only and link Cellus are not written: they promise to leave nothing
/// on disk. Calls are made on the main thread; writes run in order on one queue.
enum CelluLedger {
    struct Row: Codable, Hashable {
        var siloID: String
        var name: String
        var firstSavedAt: Date
        var updatedAt: Date
        var homeURL: String
        var domain: String
        // Its own details: the phone and the browser this Cellu reports.
        var phoneIndex: Int
        var phone: String
        var variant: Int
        var variantID: Int
        var deviceNumber: Int
        var deviceID: String
        var storageID: String
        var canvasSeed: Int
        var canvasDensityPercent: Int
        // Exact per-variant values (build #113). Optional so rows written by
        // earlier builds still decode; the fields above stay as rounded copies.
        var canvasDensityHundredths: Int? = nil
        var canvasStep: Int
        var canvasTint: Int
        var audioSeed: Int
        var audioDriftMillionths: Int
        var audioDriftBillionths: Int? = nil
        var audioGainMillionths: Int
        var audioGainBillionths: Int? = nil
        var audioBaseLatencyMicroseconds: Int? = nil
        var textShiftBillionths: Int
        // The rest of the phone's fingerprint: screen, cores, GPU and storage.
        // Optional so rows written by earlier builds still decode.
        var width: Int? = nil
        var height: Int? = nil
        var scale: Int? = nil
        var cores: Int? = nil
        var gpuVendor: String? = nil
        var gpuRenderer: String? = nil
        var storageOffsetGB: Int? = nil
        var storageFillMegabytesPerDay: Int? = nil
        // The Trustpilot fingerprint: the visitor ID read on the Trustpilot page.
        var trustpilot: TrustpilotDetails? = nil
        // Trustpilot visitor IDs worn before a new identity. Retired for good.
        var retiredTrustpilotIDs: [String]? = nil
        /// True once the Cellu has left the shelf. The row stays, and so does
        /// its Trustpilot block.
        var removed: Bool? = nil
    }

    private static let fileName = "cellu-ledger.json"
    private static let ledgerQueue = DispatchQueue(label: "org.iadvocacy.silo.celluledger",
                                                   qos: .utility)

    /// Rows held in memory, read from the file on first use.
    private static var cache: [Row]? = nil

    private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(fileName)
    }

    /// Every row the record holds, live Cellus and past ones.
    static func load() -> [Row] {
        if let cache { return cache }
        let url = fileURL
        guard let data = try? Data(contentsOf: url),
              let rows = try? JSONDecoder().decode([Row].self, from: data) else {
            cache = []
            return []
        }
        cache = rows
        return rows
    }

    /// The row of one Cellu, live or past.
    static func row(for siloID: UUID) -> Row? {
        load().first { $0.siloID == siloID.uuidString }
    }

    /// Writes a Cellu's own details into the record. An existing row keeps its
    /// first-saved date and its Trustpilot block; a new row starts with none
    /// until a block is attached.
    static func record(_ silo: Silo) {
        guard !silo.isEphemeral, !silo.isTemporary else { return }
        var rows = load()
        let key = silo.id.uuidString
        if let index = rows.firstIndex(where: { $0.siloID == key }) {
            var row = makeRow(from: silo, firstSavedAt: rows[index].firstSavedAt)
            row.trustpilot = rows[index].trustpilot
            row.retiredTrustpilotIDs = rows[index].retiredTrustpilotIDs
            row.removed = false
            rows[index] = row
        } else {
            rows.append(makeRow(from: silo, firstSavedAt: Date()))
        }
        cache = rows
        persist(rows)
    }

    /// Keeps the Trustpilot block with the Cellu's own details in its row.
    static func attachTrustpilot(_ details: TrustpilotDetails, to siloID: UUID) {
        var rows = load()
        let key = siloID.uuidString
        guard let index = rows.firstIndex(where: { $0.siloID == key }) else { return }
        rows[index].trustpilot = details
        rows[index].updatedAt = Date()
        cache = rows
        persist(rows)
    }

    static func retireTrustpilot(_ visitorID: String, for siloID: UUID) {
        let id = visitorID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        var rows = load()
        let key = siloID.uuidString
        guard let index = rows.firstIndex(where: { $0.siloID == key }) else { return }
        var retired = rows[index].retiredTrustpilotIDs ?? []
        guard !retired.contains(id) else { return }
        retired.append(id)
        rows[index].retiredTrustpilotIDs = retired
        rows[index].updatedAt = Date()
        cache = rows
        persist(rows)
    }

    /// Drops the Cellu's Trustpilot block when its identity changes.
    static func clearTrustpilot(_ siloID: UUID) {
        var rows = load()
        let key = siloID.uuidString
        guard let index = rows.firstIndex(where: { $0.siloID == key }),
              rows[index].trustpilot != nil else { return }
        rows[index].trustpilot = nil
        rows[index].updatedAt = Date()
        cache = rows
        persist(rows)
    }

    /// True when the Trustpilot ID is retired or is another Cellu's block.
    static func holds(trustpilotVisitorID: String, excluding siloID: UUID?) -> Bool {
        let id = trustpilotVisitorID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return false }
        let key = siloID?.uuidString
        return load().contains { row in
            if (row.retiredTrustpilotIDs ?? []).contains(id) { return true }
            return row.siloID != key && row.trustpilot?.visitorId == id
        }
    }

    /// Marks a Cellu that left the shelf. Its row and its Trustpilot block stay
    /// in the record for good, so no later Cellu can repeat its details.
    static func markRemoved(_ siloID: UUID) {
        var rows = load()
        let key = siloID.uuidString
        guard let index = rows.firstIndex(where: { $0.siloID == key }), rows[index].removed != true else { return }
        rows[index].removed = true
        rows[index].updatedAt = Date()
        cache = rows
        persist(rows)
    }

    // MARK: - What the pickers ask

    /// True when a cellu other than `siloID` already wears this variant, live
    /// or past.
    static func holds(variantID: Int, excluding siloID: UUID?) -> Bool {
        let key = siloID?.uuidString
        return load().contains { $0.variantID == variantID && $0.siloID != key }
    }

    /// Phone positions and browser strings the record has handed out.
    static func usedPhones(excluding siloID: UUID? = nil) -> (indices: Set<Int>, agents: Set<String>) {
        let key = siloID?.uuidString
        var indices = Set<Int>()
        var agents = Set<String>()
        for row in load() where row.siloID != key {
            indices.insert(row.phoneIndex)
            agents.insert(row.phone)
        }
        return (indices, agents)
    }

    /// True when another Cellu, live or past, reports this phone or this browser
    /// string.
    static func sharesPhone(index: Int, agent: String, excluding siloID: UUID?) -> Bool {
        let key = siloID?.uuidString
        return load().contains { row in
            row.siloID != key && (row.phone == agent || row.phoneIndex == index)
        }
    }

    /// What a Cellu's own details share with any row of the record, live or
    /// past. The device number is left out on purpose: it only names the
    /// Cellu's place on the shelf, and the device ID hash already carries the
    /// Cellu's own identifier. The phone repeat is reported only while the pool
    /// still has a phone the record has never handed out: once every phone has
    /// been used, a shared phone is the only one left and not a fault.
    static func sharedDetails(of silo: Silo, phoneIsPossible: Bool = true) -> [String] {
        let key = silo.id.uuidString
        let profile = UserAgentPool.profile(at: silo.userAgentIndex, variant: silo.variant)
        let device = silo.deviceIdentifier
        var shared: [String] = []
        for row in load() where row.siloID != key {
            let past = "past Cellu \(row.name)"
            if row.variantID == silo.variantID { shared.append("variant with \(past)") }
            let rowDensity = row.canvasDensityHundredths ?? row.canvasDensityPercent * 100
            if row.canvasSeed == profile.canvasSeed
                && rowDensity == profile.canvasDensityHundredths
                && row.canvasStep == profile.canvasStep
                && row.canvasTint == profile.canvasTint {
                shared.append("canvas with \(past)")
            }
            let rowDrift = row.audioDriftBillionths ?? row.audioDriftMillionths * 1000
            let rowGain = row.audioGainBillionths ?? row.audioGainMillionths * 1000
            if row.audioSeed == profile.audioSeed
                && rowDrift == profile.audioDriftBillionths
                && rowGain == profile.audioGainBillionths {
                shared.append("audio with \(past)")
            }
            if let latency = row.audioBaseLatencyMicroseconds,
               latency == profile.audioBaseLatencyMicroseconds {
                shared.append("audio latency with \(past)")
            }
            if row.textShiftBillionths == profile.textShiftBillionths {
                shared.append("text metrics with \(past)")
            }
            if row.storageOffsetGB == profile.storageOffsetGB
                && row.storageFillMegabytesPerDay == profile.storageFillMegabytesPerDay {
                shared.append("storage with \(past)")
            }
            if row.deviceID == device { shared.append("device ID with \(past)") }
            if phoneIsPossible, row.phone == silo.userAgent || row.phoneIndex == silo.userAgentIndex {
                shared.append("user agent with \(past)")
            }
        }
        return shared
    }

    /// Waits for every queued write, so the file is complete before the app
    /// leaves the foreground.
    static func flush() {
        ledgerQueue.sync {}
    }

    // MARK: - Row and file

    private static func makeRow(from silo: Silo, firstSavedAt: Date) -> Row {
        let profile = UserAgentPool.profile(at: silo.userAgentIndex, variant: silo.variant)
        return Row(siloID: silo.id.uuidString,
                   name: silo.name,
                   firstSavedAt: firstSavedAt,
                   updatedAt: Date(),
                   homeURL: silo.homeURL,
                   domain: TrustpilotParser.domain(from: silo.homeURL),
                   phoneIndex: silo.userAgentIndex,
                   phone: silo.userAgent,
                   variant: silo.variant,
                   variantID: silo.variantID,
                   deviceNumber: silo.deviceNumber,
                   deviceID: silo.deviceIdentifier,
                   storageID: silo.storageID.uuidString,
                   canvasSeed: profile.canvasSeed,
                   canvasDensityPercent: profile.canvasDensityHundredths / 100,
                   canvasDensityHundredths: profile.canvasDensityHundredths,
                   canvasStep: profile.canvasStep,
                   canvasTint: profile.canvasTint,
                   audioSeed: profile.audioSeed,
                   audioDriftMillionths: profile.audioDriftBillionths / 1000,
                   audioDriftBillionths: profile.audioDriftBillionths,
                   audioGainMillionths: profile.audioGainBillionths / 1000,
                   audioGainBillionths: profile.audioGainBillionths,
                   audioBaseLatencyMicroseconds: profile.audioBaseLatencyMicroseconds,
                   textShiftBillionths: profile.textShiftBillionths,
                   width: profile.width,
                   height: profile.height,
                   scale: profile.scale,
                   cores: profile.cores,
                   gpuVendor: profile.gpu.vendor,
                   gpuRenderer: profile.gpu.renderer,
                   storageOffsetGB: profile.storageOffsetGB,
                   storageFillMegabytesPerDay: profile.storageFillMegabytesPerDay)
    }

    private static func persist(_ rows: [Row]) {
        let url = fileURL
        ledgerQueue.async {
            guard let data = try? JSONEncoder().encode(rows) else { return }
            try? data.write(to: url, options: [.atomic, .completeFileProtection])
        }
    }
}
