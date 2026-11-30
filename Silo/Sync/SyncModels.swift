import Foundation

/// Where the account lives. The sync server is a Supabase project: its URL and
/// its public anon key. The key is safe to keep in the app because every row is
/// guarded by the account's own row-level policy.
struct SyncConfig: Codable, Equatable {
    var url: String = ""
    var key: String = ""

    /// The project URL without a trailing slash.
    var base: URL? {
        var text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty, let url = URL(string: text), url.scheme != nil else { return nil }
        return url
    }

    var isReady: Bool {
        base != nil && !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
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
    var defaultSiloID: UUID?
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

/// The one-time setup a sync server needs. The policy is what keeps every row
/// readable only by the account that wrote it, even though the key that ships
/// in the app is public.
enum SyncSetup {
    static let sql = [
        "create table if not exists public.silo_state (",
        "  user_id uuid primary key references auth.users (id) on delete cascade,",
        "  payload jsonb not null,",
        "  saved_at timestamptz not null default now(),",
        "  device_id text",
        ");",
        "",
        "alter table public.silo_state enable row level security;",
        "",
        "create policy own_row on public.silo_state",
        "  for all",
        "  using (auth.uid() = user_id)",
        "  with check (auth.uid() = user_id);"
    ].joined(separator: "\n")
}
