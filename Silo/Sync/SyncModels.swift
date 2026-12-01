import Foundation

/// Where the account lives: the address of the account server, which is the
/// Cloudflare Worker in `Backend/`. One address, no key, because the server
/// takes a signed-in token for every read and every write.
struct SyncConfig: Codable, Equatable {
    var url: String = ""

    /// The address without a trailing slash. https only: the account's password
    /// and its tokens travel with every request, so a plain address would put
    /// them on the network in the clear. Loopback is the one exception, for a
    /// server run on the same machine while working on it.
    var base: URL? {
        var text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty, let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return nil }
        let loopback = host == "localhost" || host == "127.0.0.1" || host == "::1"
        guard scheme == "https" || (scheme == "http" && loopback) else { return nil }
        return url
    }

    var isReady: Bool { base != nil }
}

/// The signed-in account, kept between launches so the app does not ask again.
struct SyncSession: Codable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userID: String
    var email: String
}

/// Everything an account carries between devices: the books, the proxies they
/// use, the notes, and the Settings that new books are made with. Where each
/// book was left off, and which phone this device hands out, stay on the
/// device, because they describe this copy of the app rather than the account.
struct SyncSnapshot: Codable {
    var version: Int = 1
    var silos: [Silo]
    var proxies: [ProxySettings]
    var notes: [Note]
    var fingerprintDefaults: FingerprintSettings
    /// The blueprint a tapped link builds its book from. Optional so a snapshot
    /// saved before the Default Book was a blueprint still decodes.
    var defaultBook: Silo?

    /// Whether a tapped link builds a book that is dropped when it is closed.
    /// Optional so snapshots written before the setting existed still decode.
    var linksDeleteWhenClosed: Bool?
    var defaultSearchEngine: String
}

/// One saved copy of a snapshot, with the time it was written so two devices
/// can tell which copy is the newer one.
struct SyncEnvelope: Codable {
    var version: Int = 1
    var device: String
    var savedAt: Date
    var state: SyncSnapshot
}
