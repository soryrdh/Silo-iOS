import Foundation

/// A Cellu's cached files, carried inside an exported cookie file so an import
/// brings the cache back with the sign-in.
///
/// WebKit keeps a store's cache on disk under `Library/Caches/<store id>`. The
/// files are addressed by their path inside that folder, never by a host: the
/// archive is written from one store and read into another Cellu's store, which
/// has a different identifier. Nothing is ever written to a path outside the
/// importing store's own cache folder — a path that climbs out (`..`) or an
/// entry that is not a regular file is dropped when the archive is read, so a
/// file a person edits by hand cannot place anything anywhere else.
struct CelluCacheArchive: Codable, Equatable, Hashable {
    struct Entry: Codable, Equatable, Hashable {
        /// Path inside the store's cache folder, `/`-separated.
        var path: String
        var size: Int
        var data: Data
    }

    var files: [Entry]

    static let format = "cellu-cache-1"
    /// What an export may carry. Larger caches are left out of the file rather
    /// than written into a share sheet the user has to wait on; the cookies
    /// still travel.
    /// A cap on the whole archive, not a promise that a big cache is carried:
    /// a phone's WebKit cache runs to hundreds of megabytes of media blobs, and
    /// holding that in memory as one `Data` — then encoding it again for the
    /// file — is what was ending the app on Export. The archive is assembled
    /// file by file and stops at this much, so memory stays bounded whether the
    /// cache is 4 MB or 4 GB.
    static let maximumBytes = 64 * 1024 * 1024
    /// What an exported file may carry of the cache. Half the read cap: encoding
    /// holds the file's data twice over — the entries and the JSON built from
    /// them — and the app had to fit that in what a full phone left free.
    /// Cached files the import needs are small; the rest is a re-fetch.
    static let exportCacheBytes = 32 * 1024 * 1024
    /// A ceiling on the finished file, so the encoder never has to hold both
    /// halves of a very large one.
    static let exportByteCap = 48 * 1024 * 1024
    /// A single file above this size is a media blob, not a cache entry worth
    /// carrying: sign-ins come from the small files, and one of these would use
    /// the whole allowance.
    static let maximumFileBytes = 4 * 1024 * 1024
    /// No single file is read whole into memory before it is known to count:
    /// the size is checked from the folder entry first, so a huge blob is skipped
    /// instead of loaded and then dropped.
    static let maximumFiles = 6000

    var isEmpty: Bool { files.isEmpty }

    var byteCount: Int { files.reduce(0) { $0 + $1.size } }

    // MARK: - Writing

    /// Reads a store's cache folder into an archive. `nil` when there is no
    /// cache yet, which is the usual case for a Cellu that has just opened its
    /// home page once. Runs off the main thread.
    static func read(cacheFolder: URL?) -> CelluCacheArchive? {
        guard let folder = cacheFolder else { return nil }
        let manager = FileManager.default
        guard let walker = manager.enumerator(at: folder,
                                              includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                              options: [.skipsHiddenFiles]) else { return nil }
        var files: [Entry] = []
        var total = 0
        for case let url as URL in walker {
            if files.count >= maximumFiles { break }
            // A file whose size cannot be read is skipped, never guessed at.
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile == true,
                  let size = values?.fileSize,
                  size > 0, size <= maximumFileBytes else { continue }
            guard total + size <= maximumBytes else { break }
            // Read only once its listed size is within both limits, and dropped
            // again if it grew between the listing and the read.
            guard let data = try? Data(contentsOf: url),
                  data.count <= maximumFileBytes else { continue }
            files.append(Entry(path: relativePath(of: url, in: folder), size: data.count, data: data))
            total += data.count
        }
        guard !files.isEmpty else { return nil }
        return CelluCacheArchive(files: files.sorted { $0.path < $1.path })
    }

    /// The file's path below the folder, with `/` separators on every platform.
    private static func relativePath(of url: URL, in folder: URL) -> String {
        let base = folder.standardizedFileURL.path
        let full = url.standardizedFileURL.path
        guard full.hasPrefix(base + "/") else { return url.lastPathComponent }
        return String(full.dropFirst(base.count + 1))
    }

    // MARK: - Reading

    /// The entries a store may take back: nothing with a path that could leave
    /// the folder it is written into.
    var usableFiles: [Entry] {
        files.filter { entry in
            let parts = entry.path.split(separator: "/", omittingEmptySubsequences: false)
            guard !parts.isEmpty else { return false }
            return parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
        }
    }

    /// Writes every usable entry into `cacheFolder`, which must not exist yet,
    /// so an import replaces the destination cache instead of merging into it.
    /// Returns how many files were written. Runs off the main thread.
    func write(into cacheFolder: URL) -> Int {
        let manager = FileManager.default
        guard !manager.fileExists(atPath: cacheFolder.path) else { return 0 }
        var written = 0
        do {
            try manager.createDirectory(at: cacheFolder, withIntermediateDirectories: true)
        } catch {
            return 0
        }
        // A file a person edits by hand is read under the same ceiling as one
        // this app wrote, so an import cannot fill the disk or memory.
        var total = 0
        for entry in usableFiles {
            if written >= Self.maximumFiles { break }
            guard entry.data.count <= Self.maximumFileBytes,
                  total + entry.data.count <= Self.maximumBytes else { continue }
            total += entry.data.count
            let target = cacheFolder.appendingPathComponent(entry.path, isDirectory: false)
            // Belt and braces: the sanitised path cannot climb out, and this
            // refuses it anyway if one ever could.
            guard target.standardizedFileURL.path.hasPrefix(cacheFolder.standardizedFileURL.path + "/") else { continue }
            try? manager.createDirectory(at: target.deletingLastPathComponent(),
                                         withIntermediateDirectories: true)
            if (try? entry.data.write(to: target, options: .atomic)) != nil {
                written += 1
            }
        }
        return written
    }
}
