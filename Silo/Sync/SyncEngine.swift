import Foundation
import CryptoKit

/// The account: sign in, push the shelf, pull it back.
///
/// Deliberately not `@MainActor`: the app launches without touching the
/// network, and the work runs in `Task`s started from views, which carry the
/// main actor with them.
final class SyncEngine: ObservableObject {
    enum Phase: Equatable {
        case signedOut
        case idle
        case working
        case failed(String)
    }

    @Published private(set) var phase: Phase = .signedOut
    @Published private(set) var email: String?
    @Published private(set) var config: SyncConfig
    @Published private(set) var lastSynced: Date?
    /// The sentence under the Sync now button: what the last sync did.
    @Published private(set) var summary: String?

    /// The address the account page suggests before one is saved.
    static let suggestedServer = "https://silo-api.iadvocay.workers.dev"

    private unowned let store: SiloStore
    private var session: SyncSession?
    private var syncedAt: Date?
    private var syncedHash: String?
    private var pushWork: DispatchWorkItem?
    private let deviceID: String

    /// One request at a time. A save that lands while another request is in
    /// flight waits for it instead of being dropped.
    private var busy = false
    private var pendingPush = false
    private var needsSync = false
    /// When the account was last asked for news, so coming back to the app
    /// does not turn every edit into a wait for a round trip.
    private var lastAsked: Date?
    /// The account's saved copy this install has read, and the time that copy
    /// carries. Until the first successful pull there is nothing here, and
    /// nothing may be pushed: a fresh install whose local shelf was emptied with
    /// the app would otherwise offer its own empty copy as newer than the
    /// account's and replace it, which is how a reinstall lost every book.
    private var pulled: Pulled?

    private struct Pulled {
        var savedAt: Date
        var siloIDs: Set<UUID>
    }

    /// What the last backup to the account put there: the time it was given and
    /// how many books it carried, so Settings can say it plainly.
    @Published private(set) var lastBackup: BackupResult?

    struct BackupResult: Equatable {
        var at: Date
        var books: Int
        var notes: Int
    }


    private static let configKey = "silo.sync.config"
    /// Also the account name of the keychain item holding the session.
    private static let sessionKey = "silo.sync.session"
    private static let deviceKey = "silo.sync.device"
    /// Present once this install has run. Deleting the app removes the
    /// preferences but not the keychain, so its absence is what tells a fresh
    /// install apart from a relaunch.
    private static let installedKey = "silo.sync.installed"
    private static let syncedAtKey = "silo.sync.syncedAt"
    private static let hashKey = "silo.sync.hash"

    init(store: SiloStore) {
        self.store = store
        let defaults = UserDefaults.standard
        // A newly installed Cellu starts at the sign-in page. The system keeps
        // keychain items when an app is deleted, so without this the session
        // saved by a previous install would open the new one already signed in.
        if defaults.object(forKey: Self.installedKey) == nil {
            Keychain.delete(account: Self.sessionKey)
            defaults.removeObject(forKey: Self.sessionKey)
            defaults.set(Date(), forKey: Self.installedKey)
        }
        if let data = defaults.data(forKey: Self.configKey),
           let saved = try? JSONDecoder().decode(SyncConfig.self, from: data) {
            config = saved
        } else {
            config = SyncConfig()
        }
        if let data = Self.loadSession(),
           let saved = try? JSONDecoder().decode(SyncSession.self, from: data) {
            session = saved
            email = saved.email
            // A session saved by an earlier build in the preferences moves into
            // the keychain as soon as this build reads it.
            if Keychain.read(account: Self.sessionKey) == nil {
                Self.storeSession(data)
            }
        }
        if let saved = defaults.string(forKey: Self.deviceKey) {
            deviceID = saved
        } else {
            let made = String(UUID().uuidString.prefix(8)).lowercased()
            defaults.set(made, forKey: Self.deviceKey)
            deviceID = made
        }
        if let saved = defaults.object(forKey: Self.syncedAtKey) as? Date {
            syncedAt = saved
            lastSynced = saved
        }
        syncedHash = defaults.string(forKey: Self.hashKey)
        phase = session == nil ? .signedOut : .idle
    }

    var isSignedIn: Bool { session != nil }
    var isConfigured: Bool { config.isReady }

    // MARK: - Setting up the server

    /// Saves the server address. A different address signs this account out,
    /// so its token is never offered to another host.
    func configure(url: String) {
        let next = SyncConfig(url: url.trimmingCharacters(in: .whitespacesAndNewlines))
        let moved = next.base != config.base
        config = next
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: Self.configKey)
        }
        // An address this app will not talk to says why, instead of looking
        // saved and then failing at the sign-in.
        if !next.url.isEmpty, !next.isReady {
            summary = "The account server has to be an https:// address."
        }
        guard moved, session != nil else { return }
        session = nil
        email = nil
        summary = "The server address changed. Sign in again."
        syncedAt = nil
        syncedHash = nil
        lastSynced = nil
        phase = .signedOut
        clearSyncedState()
    }

    // MARK: - Signing in

    func signIn(email: String, password: String) async {
        await authenticate("v1/login", email: email, password: password)
    }

    func signUp(email: String, password: String) async {
        await authenticate("v1/signup", email: email, password: password)
    }

    private func authenticate(_ path: String, email address: String, password: String) async {
        guard config.isReady else {
            phase = .failed("Save the account server first.")
            return
        }
        let clean = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, password.count >= 6 else {
            phase = .failed("Use an email address and a password of at least six characters.")
            return
        }
        phase = .working
        summary = nil
        do {
            let data = try await send(path, method: "POST",
                                      body: ["email": clean, "password": password])
            try adopt(data, fallbackEmail: clean)
            await syncNow()
        } catch {
            phase = .failed(message(for: error))
        }
    }

    func signOut() async {
        pushWork?.cancel()
        if let token = session?.accessToken {
            _ = try? await send("v1/logout", method: "POST", token: token)
        }
        endSession(note: nil)
    }

    /// Ends the session on this iPhone. The app reads `isSignedIn` to decide
    /// whether a Cellu can open at all, so this is also how a session the
    /// account server refuses hands the person back the sign-in page.
    private func endSession(note: String?) {
        pushWork?.cancel()
        session = nil
        email = nil
        summary = note
        lastSynced = nil
        syncedAt = nil
        syncedHash = nil
        phase = .signedOut
        clearSyncedState()
    }

    private func clearSyncedState() {
        // A different account starts from nothing known: keeping the last pull
        // would let this phone push its shelf into an account it never read.
        pulled = nil
        lastAsked = nil
        lastBackup = nil
        pendingPush = false
        needsSync = false
        let defaults = UserDefaults.standard
        Keychain.delete(account: Self.sessionKey)
        defaults.removeObject(forKey: Self.sessionKey)
        defaults.removeObject(forKey: Self.syncedAtKey)
        defaults.removeObject(forKey: Self.hashKey)
    }

    // MARK: - Keeping the shelf in step

    /// Called when the app comes to the foreground or a Settings screen opens.
    /// It asks the account at most every twenty seconds: asking on every screen
    /// change made every edit wait behind a round trip.
    func start() {
        guard isSignedIn, isConfigured else { return }
        if let asked = lastAsked, Date().timeIntervalSince(asked) < 20 { return }
        // Every launch, and every return to the app, puts this iPhone's Cellu and
        // notes on the account before the ordinary sync runs. There is no button
        // for it: a backup the person has to remember is one that is missing the
        // day it matters.
        Task {
            await backUpToAccount()
            await syncNow()
        }
    }

    /// Reads the account once, before anything can be written to it. Sign-in
    /// runs this on its own, but a session restored from a relaunch may reach
    /// the shelf before any pull has run; this makes that first read happen
    /// before an edit is offered as a save. A failed read leaves nothing
    /// behind, so the next attempt tries again rather than assuming the
    // account is empty.
    private func pullIfNeeded() async {
        guard pulled == nil else { return }
        pulled = try? await fetchPulled()
    }

    /// The account's copy as this install knows it. An account that has never
    /// been written answers with nothing, which is a successful read of the empty
    /// shelf, not an unknown one: without that a new account would never be
    /// offered this phone's books.
    private func fetchPulled() async throws -> Pulled {
        let remote = try await fetch()
        return Pulled(savedAt: remote?.savedAt ?? .distantPast,
                      siloIDs: Set(remote?.state.silos.map(\.id) ?? []))
    }

    /// A change happened: write it shortly after the last change, not on every
    /// keystroke.
    func schedulePush() {
        guard isSignedIn, isConfigured else { return }
        pushWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Task { await self.pushIfChanged() }
        }
        pushWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    /// Writes this iPhone's books, proxies and notes over the account's copy, at
    /// once. `start` runs it on every launch and every return to the app, so the
    /// backup is automatic; this is never offered as a button. The account is read first so the save knows what it
    /// is replacing and can carry a later time — nothing is taken from it, so a
    /// phone holding the books that matter can put them there whatever the
    /// account holds. Not a merge: this iPhone's shelf is the one that survives.
    func backUpToAccount() async {
        guard isSignedIn, isConfigured else {
            phase = .failed("Sign in first: the account is where the backup goes.")
            return
        }
        guard !busy else {
            needsSync = true
            return
        }
        busy = true
        phase = .working
        summary = nil
        defer {
            busy = false
            runPendingWork()
        }
        do {
            if pulled == nil {
                // Read first, and count an empty answer as the empty shelf: a
                // new account still has to receive this phone's books.
                pulled = try await fetchPulled()
            }
            let snapshot = store.snapshot()
            let localHash = hash(snapshot)
            // A shelf that has not changed since it was last saved is already on
            // the account, so a launch that changed nothing costs one read.
            if localHash != syncedHash || pulled == nil {
                // Stamped now, on top of whatever the account held, so this copy
                // is the newest one the account has by the time it answers.
                try await push(snapshot, hash: localHash, stampedAt: Date())
                pulled = Pulled(savedAt: Date(), siloIDs: Set(snapshot.silos.map(\.id)))
                lastBackup = BackupResult(at: Date(), books: snapshot.silos.count, notes: snapshot.notes.count)
                summary = "Backed up \(snapshot.silos.count) Cellu and \(snapshot.notes.count) notes to the account."
            }
            phase = .idle
        } catch {
            phase = .failed(message(for: error))
        }
    }

    func syncNow() async {
        guard isSignedIn, isConfigured else { return }
        lastAsked = Date()
        guard !busy else {
            // Asked while a save was in flight: run once more when it finishes
            // instead of doing nothing.
            needsSync = true
            return
        }
        busy = true
        phase = .working
        do {
            let local = store.snapshot()
            let remote = try await pull()
            if pulled == nil {
                // The read worked and the account has no copy yet: that is the
                // empty shelf, not an unknown one, so this phone's books may be
                // offered as the first save.
                pulled = Pulled(savedAt: remote?.savedAt ?? .distantPast,
                                siloIDs: Set(remote?.state.silos.map(\.id) ?? []))
            }
            let localHash = hash(local)
            let stamp = Date()

            // The account's copy is newer when it was written after this
            // device's last save, or when it holds a book this device has never
            // seen. A shelf that lost its books — a reinstall, a wiped app — has
            // nothing to say about books it no longer has, and offering its own
            // empty copy as a save is exactly how those books would vanish.
            let seen = pulled?.siloIDs ?? []
            // A book this install made since its last completed sync, and has
            // never let the account see, is not something a pull may delete: no
            // other device has it, so this phone's copy is the one to keep.
            let localWins = syncedAt != nil && localHash != syncedHash
                && local.silos.contains { !$0.isEphemeral && !seen.contains($0.id) }
            let unseenBook = remote.map { copy in
                copy.state.silos.contains { !seen.contains($0.id) }
            } ?? false
            let accountIsNewer = remote.map {
                $0.savedAt > (syncedAt ?? .distantPast) || unseenBook
            } ?? false

            if let remote, hash(remote.state) == localHash {
                markSynced(at: remote.savedAt, hash: localHash)
                pulled = Pulled(savedAt: remote.savedAt, siloIDs: Set(remote.state.silos.map(\.id)))
                summary = "Already up to date."
            } else if let remote, accountIsNewer, !localWins {
                store.apply(remote.state)
                markSynced(at: remote.savedAt, hash: hash(remote.state))
                pulled = Pulled(savedAt: remote.savedAt, siloIDs: Set(remote.state.silos.map(\.id)))
                summary = "Updated from your account."
            } else {
                // Only a shelf that is known to be the account's can replace it.
                guard pulled != nil else {
                    phase = .idle
                    busy = false
                    runPendingWork()
                    return
                }
                try await push(local, hash: localHash)
                pulled = Pulled(savedAt: Date(), siloIDs: Set(local.silos.map(\.id)))
                summary = "Saved to your account."
            }
            lastSynced = stamp
            phase = .idle
        } catch {
            phase = .failed(message(for: error))
        }
        busy = false
        runPendingWork()
    }

    private func pushIfChanged() async {
        guard isSignedIn, isConfigured else { return }
        await pullIfNeeded()
        let snapshot = store.snapshot()
        // Nothing may reach an account this install has never read.
        guard pulled != nil else { return }
        let localHash = hash(snapshot)
        guard localHash != syncedHash else { return }
        guard !busy else {
            // What was just changed is written when the request in flight ends.
            pendingPush = true
            return
        }
        busy = true
        phase = .working
        do {
            try await push(snapshot, hash: localHash)
            summary = "Saved to your account."
            lastSynced = Date()
            phase = .idle
        } catch {
            phase = .failed(message(for: error))
        }
        busy = false
        runPendingWork()
    }

    /// Work that arrived while a request was running, done now that it ended.
    private func runPendingWork() {
        if pendingPush {
            pendingPush = false
            Task { await pushIfChanged() }
        } else if needsSync {
            needsSync = false
            Task { await syncNow() }
        }
    }

    // MARK: - The wire

    private func pull() async throws -> SyncEnvelope? {
        try await fetch()
    }

    private func fetch() async throws -> SyncEnvelope? {
        guard let token = try await validToken() else { return nil }
        let data = try await send("v1/state", token: token)
        struct Answer: Decodable { let payload: SyncEnvelope? }
        do {
            return try JSONDecoder().decode(Answer.self, from: data).payload
        } catch {
            // A payload this build cannot read was written by a newer one.
            // Refusing the pull leaves it alone instead of overwriting it.
            throw SyncFailure("This account holds a newer format than this version of Cellu understands. Update the app, then sync again.")
        }
    }

    private func push(_ snapshot: SyncSnapshot, hash localHash: String, stampedAt forced: Date? = nil) async throws {
        guard let token = try await validToken() else { return }
        // A copied shelf keeps the time it was last changed by the device that
        // changed it, but never moves backwards: a phone whose clock runs behind
        // must still count as the most recent change.
        let stamp = max(forced ?? Date(), (pulled?.savedAt ?? .distantPast).addingTimeInterval(1))
        let envelope = SyncEnvelope(device: deviceID, savedAt: stamp, state: snapshot)
        let encoded = try JSONEncoder().encode(envelope)
        guard let payload = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else { return }
        _ = try await send("v1/state", method: "PUT", body: [
            "payload": payload,
            "savedAt": envelope.savedAt.timeIntervalSince1970,
            "device": deviceID
        ], token: token)
        markSynced(at: envelope.savedAt, hash: localHash)
    }

    /// The saved session: the keychain first, then the preferences copy an
    /// earlier build left there.
    private static func loadSession() -> Data? {
        Keychain.read(account: sessionKey) ?? UserDefaults.standard.data(forKey: sessionKey)
    }

    /// Keeps the session out of the preferences when the keychain takes it. A
    /// build that cannot use the keychain still has to stay signed in, so the
    /// preferences copy is the fallback rather than a failure.
    private static func storeSession(_ data: Data) {
        // The keychain or nothing: a plaintext preferences copy is readable by
        // anything that gets the app container and travels in every backup. A
        // build whose keychain refuses keeps the session in memory only, and
        // asks for the password again on the next launch.
        Keychain.save(data, account: sessionKey)
        UserDefaults.standard.removeObject(forKey: sessionKey)
    }

    private func markSynced(at date: Date, hash value: String) {
        syncedAt = date
        syncedHash = value
        lastSynced = date
        let defaults = UserDefaults.standard
        defaults.set(date, forKey: Self.syncedAtKey)
        defaults.set(value, forKey: Self.hashKey)
    }

    private func hash(_ snapshot: SyncSnapshot) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return "" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The session, refreshed when its hour is nearly up.
    /// One refresh at a time. Two requests that refresh together rotate the same
    /// token twice; the second rotation stores nothing, and the pair it hands
    /// back would sign this iPhone out on the request after it.
    private var refreshTask: Task<Data, Error>?

    private func refreshSession(_ current: SyncSession) async throws -> Data {
        if let task = refreshTask { return try await task.value }
        let task = Task { [self] in
            try await send("v1/refresh", method: "POST",
                           body: ["refreshToken": current.refreshToken])
        }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }

    private func validToken() async throws -> String? {
        guard let current = session else { return nil }
        if current.expiresAt > Date().addingTimeInterval(60) { return current.accessToken }
        let data = try await refreshSession(current)
        try adopt(data, fallbackEmail: current.email)
        return session?.accessToken
    }

    private func adopt(_ data: Data, fallbackEmail: String) throws {
        struct Answer: Decodable {
            struct User: Decodable {
                let id: String
                let email: String?
            }
            let token: String?
            let refreshToken: String?
            let expiresAt: Double?
            let user: User?
        }
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        guard let token = answer.token,
              let renew = answer.refreshToken,
              let user = answer.user else {
            throw SyncFailure("The account server did not answer with a session.")
        }
        let expiry = Date(timeIntervalSince1970: answer.expiresAt ?? Date().timeIntervalSince1970 + 3600)
        let adopted = SyncSession(accessToken: token,
                                  refreshToken: renew,
                                  expiresAt: expiry,
                                  userID: user.id,
                                  email: user.email ?? fallbackEmail)
        session = adopted
        email = adopted.email
        if let saved = try? JSONEncoder().encode(adopted) {
            Self.storeSession(saved)
        }
        phase = .idle
    }

    private struct SyncFailure: LocalizedError {
        let text: String
        init(_ text: String) { self.text = text }
        var errorDescription: String? { text }
    }

    private func message(for error: Error) -> String {
        if let failure = error as? SyncFailure { return failure.text }
        let problem = error as NSError
        if problem.domain == NSURLErrorDomain {
            switch problem.code {
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed:
                return "No account server answers at \(config.url). Check the address."
            case NSURLErrorNotConnectedToInternet:
                return "This iPhone is offline."
            case NSURLErrorTimedOut:
                return "The account server took too long to answer."
            case NSURLErrorAppTransportSecurityRequiresSecureConnection:
                return "The account server has to use https."
            default:
                break
            }
        }
        let text = error.localizedDescription
        if text.isEmpty { return "The account server could not be reached." }
        return text
    }

    /// One request. The server answers JSON on success and on failure, and
    /// every failure carries a sentence meant for the person using the app.
    private func send(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                      token: String? = nil) async throws -> Data {
        guard let base = config.base,
              let url = URL(string: base.absoluteString + "/" + path) else {
            throw SyncFailure("The account server address is not valid.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SyncFailure("The account server did not answer.")
        }
        guard (200..<300).contains(http.statusCode) else {
            // A refused token is not a passing failure: the account is no
            // longer active, so nothing on this iPhone may keep using it. A
            // refused refresh token ends the session in the same way.
            //
            // Only the account server's own answer counts: a 401/403 page from
            // an intermediary (a WAF, a rate limit) did not refuse the account
            // and must not clear the keychain.
            let reason = Self.reason(from: data)
            let code = Self.code(from: data)
            // Only the account server's own codes end a session (build #85): a
            // proxy or firewall 403 that happens to carry JSON must not wipe
            // the keychain.
            if (http.statusCode == 401 || http.statusCode == 403),
               code == "session_invalid" || code == "blocked",
               token != nil || path == "v1/refresh" {
                endSession(note: "This account is no longer active. Sign in again.")
            }
            throw SyncFailure(reason ?? "The account server answered \(http.statusCode).")
        }
        return data
    }

    private static func reason(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for key in ["error", "message", "error_description", "msg"] {
            if let text = object[key] as? String, !text.isEmpty { return text }
        }
        return nil
    }

    /// The machine-readable code the account server puts beside the sentence
    /// (build #85): `session_invalid` or `blocked` ends the session, nothing
    /// else does.
    private static func code(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object["code"] as? String
    }
}
