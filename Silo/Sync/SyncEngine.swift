import Foundation
import CryptoKit

/// Keeps this install’s books, notes and settings on an account, so a second
/// device that signs in gets the same shelf. It never holds a password: only
/// the session the server hands back, which is refreshed as needed.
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
    @Published private(set) var summary: String?

    private unowned let store: SiloStore
    private var session: SyncSession?
    /// Newest copy this device knows the account holds, in either direction.
    private var syncedAt: Date?
    /// The snapshot last written to or read from the account, so an unchanged
    /// shelf is never uploaded again.
    private var syncedHash: String?
    private var pushWork: DispatchWorkItem?
    private let deviceID: String

    private static let configKey = "silo.sync.config"
    private static let sessionKey = "silo.sync.session"
    private static let deviceKey = "silo.sync.device"
    private static let syncedAtKey = "silo.sync.syncedAt"
    private static let hashKey = "silo.sync.hash"
    private static let table = "silo_state"

    init(store: SiloStore) {
        self.store = store
        if let data = UserDefaults.standard.data(forKey: SyncEngine.configKey),
           let saved = try? JSONDecoder().decode(SyncConfig.self, from: data) {
            config = saved
        } else {
            config = SyncConfig()
        }
        if let data = UserDefaults.standard.data(forKey: SyncEngine.sessionKey),
           let saved = try? JSONDecoder().decode(SyncSession.self, from: data) {
            session = saved
            email = saved.email
            phase = .idle
        }
        if let saved = UserDefaults.standard.string(forKey: SyncEngine.deviceKey) {
            deviceID = saved
        } else {
            let made = UUID().uuidString
            deviceID = made
            UserDefaults.standard.set(made, forKey: SyncEngine.deviceKey)
        }
        syncedAt = UserDefaults.standard.object(forKey: SyncEngine.syncedAtKey) as? Date
        syncedHash = UserDefaults.standard.string(forKey: SyncEngine.hashKey)
    }

    var isSignedIn: Bool { session != nil }
    var isConfigured: Bool { config.isReady }

    // MARK: - Setup

    /// Points the app at the account server. Nothing is sent until a sign-in
    /// succeeds, and that session can only read its own row.
    func configure(url: String, key: String) {
        config = SyncConfig(url: url.trimmingCharacters(in: .whitespacesAndNewlines),
                            key: key.trimmingCharacters(in: .whitespacesAndNewlines))
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: SyncEngine.configKey)
        }
    }

    // MARK: - Account

    func signIn(email typed: String, password: String) async {
        guard config.isReady else {
            phase = .failed("Add your sync server first.")
            return
        }
        phase = .working
        do {
            let data = try await send("auth/v1/token?grant_type=password",
                                      method: "POST",
                                      body: ["email": typed, "password": password])
            try adopt(data, fallbackEmail: typed)
            summary = nil
            await syncNow()
        } catch {
            phase = .failed(message(for: error))
        }
    }

    func signUp(email typed: String, password: String) async {
        guard config.isReady else {
            phase = .failed("Add your sync server first.")
            return
        }
        phase = .working
        do {
            let data = try await send("auth/v1/signup",
                                      method: "POST",
                                      body: ["email": typed, "password": password])
            try adopt(data, fallbackEmail: typed)
            summary = nil
            await syncNow()
        } catch {
            phase = .failed(message(for: error))
        }
    }

    func signOut() async {
        pushWork?.cancel()
        if let token = session?.accessToken {
            _ = try? await send("auth/v1/logout", method: "POST", token: token)
        }
        session = nil
        email = nil
        summary = nil
        lastSynced = nil
        phase = .signedOut
        UserDefaults.standard.removeObject(forKey: SyncEngine.sessionKey)
        UserDefaults.standard.removeObject(forKey: SyncEngine.syncedAtKey)
        UserDefaults.standard.removeObject(forKey: SyncEngine.hashKey)
        syncedAt = nil
        syncedHash = nil
    }

    /// Runs after the shelf appears: a signed-in account catches this install
    /// up in the background, without holding up the first frame.
    func start() {
        guard isSignedIn, config.isReady else { return }
        Task { await syncNow() }
    }

    // MARK: - Syncing

    /// Called whenever something the account keeps changes. Waiting a couple of
    /// seconds means a burst of edits is one upload, and an unchanged shelf
    /// never leaves the device.
    func schedulePush() {
        guard isSignedIn, config.isReady else { return }
        pushWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Task { await self.pushIfChanged() }
        }
        pushWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    /// Reads the account copy. Same shelf, nothing happens; newer shelf, this
    /// device takes it; newer here, it uploads.
    func syncNow() async {
        guard isSignedIn else {
            phase = .signedOut
            return
        }
        guard config.isReady else {
            phase = .failed("Add your sync server first.")
            return
        }
        guard phase != .working else { return }
        phase = .working
        do {
            let remote = try await pull()
            let local = store.snapshot()
            let localHash = hash(local)
            if let remote {
                let remoteHash = hash(remote.state)
                if let remoteHash, remoteHash == localHash {
                    markSynced(at: remote.savedAt, hash: remoteHash)
                    summary = "Already up to date."
                } else if remote.savedAt > (syncedAt ?? .distantPast) {
                    // The account has a newer copy, so this device takes it.
                    store.apply(remote.state)
                    markSynced(at: remote.savedAt, hash: remoteHash)
                    summary = "Updated from your account."
                } else {
                    try await push(local)
                    summary = "Saved to your account."
                }
            } else {
                try await push(local)
                summary = "Saved to your account."
            }
            lastSynced = Date()
            phase = .idle
        } catch {
            phase = .failed(message(for: error))
        }
    }

    private func pushIfChanged() async {
        guard isSignedIn, config.isReady, phase != .working else { return }
        let snapshot = store.snapshot()
        guard let hash = hash(snapshot), hash != syncedHash else { return }
        phase = .working
        do {
            try await push(snapshot)
            summary = "Saved to your account."
            lastSynced = Date()
            phase = .idle
        } catch {
            phase = .failed(message(for: error))
        }
    }

    private func pull() async throws -> SyncEnvelope? {
        let token = try await validToken()
        guard let session else { return nil }
        let path = "rest/v1/" + SyncEngine.table + "?user_id=eq." + session.userID + "&select=payload"
        let data = try await send(path, token: token)
        struct Row: Decodable { let payload: SyncEnvelope? }
        let rows = try JSONDecoder().decode([Row].self, from: data)
        return rows.first?.payload
    }

    private func push(_ snapshot: SyncSnapshot) async throws {
        let token = try await validToken()
        guard let session else { return }
        let envelope = SyncEnvelope(device: deviceID, savedAt: Date(), state: snapshot)
        let encoded = try JSONEncoder().encode(envelope)
        guard let payload = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else { return }
        let formatter = ISO8601DateFormatter()
        let row: [String: Any] = [
            "user_id": session.userID,
            "payload": payload,
            "saved_at": formatter.string(from: envelope.savedAt),
            "device_id": deviceID
        ]
        _ = try await send("rest/v1/" + SyncEngine.table + "?on_conflict=user_id",
                           method: "POST", body: [row], token: token,
                           prefer: "resolution=merge-duplicates,return=minimal")
        markSynced(at: envelope.savedAt, hash: hash(snapshot))
    }

    private func markSynced(at date: Date, hash: String?) {
        syncedAt = date
        syncedHash = hash
        UserDefaults.standard.set(date, forKey: SyncEngine.syncedAtKey)
        if let hash {
            UserDefaults.standard.set(hash, forKey: SyncEngine.hashKey)
        } else {
            UserDefaults.standard.removeObject(forKey: SyncEngine.hashKey)
        }
    }

    private func hash(_ snapshot: SyncSnapshot) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Session

    private func adopt(_ data: Data, fallbackEmail: String) throws {
        struct Token: Decodable {
            let access_token: String?
            let refresh_token: String?
            let expires_in: Double?
            let user: User?
            struct User: Decodable { let id: String; let email: String? }
        }
        let token = try JSONDecoder().decode(Token.self, from: data)
        guard let access = token.access_token,
              let refresh = token.refresh_token,
              let user = token.user else {
            throw SyncFailure("Check your email to confirm the account, then sign in.")
        }
        let session = SyncSession(accessToken: access,
                                  refreshToken: refresh,
                                  expiresAt: Date().addingTimeInterval((token.expires_in ?? 3600) - 60),
                                  userID: user.id,
                                  email: user.email ?? fallbackEmail)
        self.session = session
        email = session.email
        if let saved = try? JSONEncoder().encode(session) {
            UserDefaults.standard.set(saved, forKey: SyncEngine.sessionKey)
        }
        phase = .idle
    }

    private func validToken() async throws -> String {
        guard let session else { throw SyncFailure("Sign in first.") }
        if session.expiresAt > Date() { return session.accessToken }
        let data = try await send("auth/v1/token?grant_type=refresh_token",
                                  method: "POST",
                                  body: ["refresh_token": session.refreshToken])
        try adopt(data, fallbackEmail: session.email)
        guard let refreshed = self.session else { throw SyncFailure("Sign in again.") }
        return refreshed.accessToken
    }

    // MARK: - Transport

    private struct SyncFailure: LocalizedError {
        let text: String
        init(_ text: String) { self.text = text }
        var errorDescription: String? { text }
    }

    private func message(for error: Error) -> String {
        if let failure = error as? SyncFailure { return failure.text }
        return error.localizedDescription
    }

    private func send(_ path: String, method: String = "GET", body: Any? = nil,
                      token: String? = nil, prefer: String? = nil) async throws -> Data {
        guard let base = config.base,
              let url = URL(string: base.absoluteString + "/" + path) else {
            throw SyncFailure("The sync server address is not valid.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue(config.key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + (token ?? config.key), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let prefer { request.setValue(prefer, forHTTPHeaderField: "Prefer") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { return data }
        guard (200..<300).contains(http.statusCode) else {
            let reason = SyncEngine.reason(from: data) ?? "The server answered " + String(http.statusCode) + "."
            throw SyncFailure(reason)
        }
        return data
    }

    /// The server words for a refusal, so a wrong password or an unconfirmed
    /// address reads as that rather than as an HTTP code.
    private static func reason(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for key in ["error_description", "msg", "message", "error"] {
            if let text = object[key] as? String, !text.isEmpty { return text }
        }
        return nil
    }
}
