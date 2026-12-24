import Foundation
import Network
import UIKit
import WebKit

final class SiloStore: ObservableObject {
    @Published private(set) var silos: [Silo] = []
    @Published private(set) var proxies: [ProxySettings] = []

    /// Notes pasted by hand, newest first.
    @Published private(set) var notes: [Note] = []

    /// Engine used by the home screen's search bar.
    @Published private(set) var defaultSearchEngine: SearchEngine

    /// The silo the home search bar starts browsing in.
    @Published private(set) var lastOpenedID: UUID?

    /// The blueprint a link tapped in a note turns into: the same options the
    /// editor offers for a new book, saved in Settings. It is not a book on the
    /// shelf, so it never holds cookies of its own; every tap builds a fresh
    /// book from it.
    @Published private(set) var defaultBookTemplate: Silo = Silo(name: "Default",
                                                                colorHex: "#5E5CE6",
                                                                homeURL: "https://fingerprint.com/")

    /// A link tapped in a note builds a book that is dropped the moment the
    /// browser closes, instead of one that stays on the shelf.
    @Published private(set) var linksDeleteWhenClosed = false

    /// Which of the app's two sections opens first: the shelf of books or the
    /// notes. The other one is a tap away from the button in its corner.
    @Published private(set) var homeSection: HomeSection

    /// Anti-fingerprinting settings new silos are created with.
    @Published private(set) var fingerprintDefaults: FingerprintSettings

    /// Where this device's own connection exits, detected the same way a proxy's
    /// region is. It is the persona for silos that browse without a proxy, so the
    /// language and time zone describe the connection rather than the phone's
    /// region setting.
    @Published private(set) var directRegion: ProxyRegion? = nil

    /// Whether Cellu may ask a third party where this phone's own connection
    /// exits. Without an answer the language and time zone of a Cellu without a
    /// proxy follow the phone's region setting instead of the connection's. The
    /// ask is one request to ipwho.is made from the device's own connection, so
    /// it is the reader's to allow. Turning it on in a Cellu's editor does the
    /// same, because a book that asks is the reader asking.
    @Published private(set) var matchConnectionToProbe: Bool

    /// What this phone does with its own traffic: a VPN interface, or a system
    /// proxy. Read at launch and whenever the direct region is refreshed. A
    /// direct Cellu's persona follows the tunnel's exit, and the screens name
    /// the tunnel, so a foreign location is never read as a fault in the
    /// detector.
    @Published private(set) var phoneTunnel = PhoneTunnel()

    /// True while the exit-region request is out, so a second one cannot race
    /// it for the same saved answer.
    private var exitProbeRunning = false

    /// How many Cellu screens are on screen. Automatic exit-region searches
    /// stop while the reader is inside a Cellu (build 95).
    private var cellusOnScreen = 0

    /// Set once an automatic direct exit search has run in this launch, so the
    /// phone's own connection is asked only once (build 95).
    private var directExitSearched = false

    /// A direct exit answer that arrived while a Cellu was on screen. It is
    /// saved at once, and applied when the Cellu closes, so the page the
    /// reader is using is not rebuilt under them (build 95).
    private var pendingDirectRegion: ProxyRegion? = nil
    private var pendingDirectTunnel: String? = nil
    private var pendingDirectClear = false

    /// Screens waiting for the direct exit probe to settle, told when it does
    /// (build #78).
    private var directProbeWaiters: [(ProxyProbeError?) -> Void] = []

    /// Proxies whose exit region is being asked for right now, so a page that
    /// opens twice does not send the same probe twice.
    private var proxyProbes: Set<UUID> = []
    /// Screens waiting for one proxy's probe to settle, told when it does.
    private var proxyProbeWaiters: [UUID: [() -> Void]] = [:]

    /// How long a proxy's saved exit is trusted before a page opening through
    /// it asks again. A rotating proxy can move to another country at any time,
    /// and its saved region would otherwise keep the old clock for good
    /// (build #76).
    private static let proxyTrustWindow: TimeInterval = 6 * 3600

    /// Reads the phone's own network path and asks where the connection exits
    /// again when the path changes (build #76).
    private let pathMonitor = NWPathMonitor()
    /// The path the last reading named, and whether it has moved since.
    private var networkPath: String? = nil
    private var pathMoved = false

    /// The pages each Cellu has visited, newest first, keyed by the Cellu's id.
    /// A Cellu's list is its own: it is never shown in another Cellu, and it
    /// goes when the Cellu goes.
    @Published private(set) var history: [String: [HistoryEntry]] = [:]

    /// Trustpilot blocks, one per Cellu, keyed by the Cellu's id. Kept in its
    /// own file and apart from the Cellu's own record: the Cellu describes the
    /// browser, this describes the site the Cellu sits on.
    @Published private(set) var trustpilot: [String: TrustpilotDetails] = [:]

    /// Cellus whose Trustpilot page is being read right now.
    @Published private(set) var trustpilotReading: Set<String> = []
    /// Retries after a Trustpilot read answered with a retired visitor ID.
    private var trustpilotRetries: [String: Int] = [:]

    private static let engineKey = "silo.defaultSearchEngine"
    private static let lastSiloKey = "silo.lastOpenedSilo"
    private static let defaultBookKey = "silo.defaultBook"
    private static let linksDeleteKey = "silo.linksDeleteWhenClosed"
    private static let homeSectionKey = "silo.homeSection"
    /// Set once, when the default home page moves to fingerprint.com, so a
    /// template saved by an earlier build is repaired a single time.
    private static let homeDefaultKey = "silo.homeDefaultFingerprint"
    private static let fingerprintKey = "silo.fingerprintDefaults"
    private static let directRegionKey = "silo.directRegion"
    private static let directRegionCheckedKey = "silo.directRegionChecked"
    /// The tunnel state that answered for the saved direct region. A saved
    /// region without it, or with another state, is not trusted (build #77).
    private static let directRegionTunnelKey = "silo.directRegionTunnel"
    private static let usedUserAgentsKey = "silo.usedUserAgents"
    /// Every variant this install has ever worn, across every Cellu it has had.
    /// An app-level key, so deleting a Cellu or clearing its data does not give
    /// its pair back. Deleting the app does, which is the reset asked for.
    private static let usedVariantsKey = "silo.usedVariants"

    /// The most Cellus one install may hold at a time (build #50). The pool of
    /// identities is small on purpose, so the shelf is capped where the pool
    /// still has room: 20 live Cellus, 280 identities.
    static let maxCellus = 20
    /// The device numbers this install has handed out. An app-level key, like
    /// the variant record: deleting a Cellu does not give its number back, and
    /// deleting the app does.
    private static let usedDeviceIDsKey = "silo.usedDeviceIDs"
    private static let lastPagesKey = "silo.lastPages"
    private static let historyKey = "silo.history"
    /// How many pages one Cellu keeps. A long list is still a list a person can
    /// scroll, and the file stays small.
    static let historyLimit = 300
    private static let recycledStoresKey = "silo.recycledStores"
    private static let pendingWipesKey = "silo.pendingWipes"
    /// Launches in a row that ended before the app finished starting.
    private static let launchAttemptKey = "silo.launchAttempt"
    /// Set once a launch died just after the shelf appeared, which is when the
    /// connection probe runs: it is dropped rather than retried forever.
    private static let regionProbeOffKey = "silo.regionProbeOff"
    /// Set once the stores WebKit has on disk have been compared with the books
    /// on the shelf, so an old identifier is noticed once rather than every
    /// launch.
    /// Written by the build that deleted store files at launch. Read once, so
    /// those identifiers are recycled instead of deleted.
    private static let legacyOrphanedStoresKey = "silo.orphanedStores"
    /// Store identifiers whose folders WebKit should still sweep at launch,
    /// because a book was deleted and its own removal can leave files behind.
    private static let purgeKey = "silo.storePurges"
    /// Which hand-out order the saved positions were written in. 1 is the
    /// order before the pool was sorted by phone; 2 is the sorted list.
    private static let userAgentOrderKey = "silo.userAgentOrder"
    /// Whether the automatic connection probe may run (see
    /// `matchConnectionToProbe`).
    private static let matchConnectionKey = "silo.matchConnectionToProbe"
    private static let userAgentOrder = 2
    /// Where this install's Cellus start in the pool. Every fresh install used
    /// to open on the same two Cellus — slot 0 and slot 1 — so three phones
    /// handed out the same phone three times. The start comes from the
    /// device's vendor identifier, which is this phone's own and nobody
    /// else's, and it is written down the first time, so an identifier that
    /// changes later cannot move a shelf that already has Cellus on it.
    private static let poolStartKey = "silo.poolStart"

    /// This install's own stretch of the pool: the position its first Cellu
    /// takes, and the place new ones are handed out outwards from.
    private var poolStart = SiloStore.loadPoolStart()

    /// Every user agent this install has already shown. A silo only ever gets one
    /// that is not in here, and the memory is wiped once the whole pool has been
    /// used, after which the pool starts again from empty.
    private var usedUserAgentIndices: Set<Int> = []

    /// Variant numbers this install has already handed out.
    private var usedVariantIDs: Set<Int> = []

    /// How many variants have been worn, for Settings and for the shelf.
    @Published private(set) var variantsUsed = 0

    /// Device numbers this install has already handed out.
    private var usedDeviceNumbers: Set<Int> = []

    /// How many device IDs have been handed out, for Settings and the editor.
    @Published private(set) var deviceIDsUsed = 0

    private let fileURL: URL
    private let proxiesURL: URL
    private let notesURL: URL
    private let trustpilotURL: URL

    /// One data store per silo, so clearing acts on the same store browsing uses.
    private var dataStores: [UUID: WKWebsiteDataStore] = [:]

    /// Cookies of memory-only Cellus, kept here because their web process is
    /// gone the moment their page closes and there is no store on disk to read
    /// them from afterwards.
    private var ephemeralCookies: [UUID: [HTTPCookie]] = [:]

    /// Ephemeral books get one in-memory store each for the same reason, and it
    /// has to be the same one every time or the book's cookies are split in two.
    private var ephemeralStores: [UUID: WKWebsiteDataStore] = [:]

    /// Store identifiers whose book is gone. They are never deleted — that one
    /// WebKit call is what has taken this app down — but wiped and handed to
    /// the next new book, which frees the same bytes on disk.
    private var recycledStores: [UUID] = []

    /// Recycled stores a new book is already wearing but that have not been
    /// wiped yet. The wipe happens the first time a page needs the store, which
    /// is always after the first frame, never inside `init`.
    private var pendingWipes: Set<UUID> = []

    /// Stores whose wipe is still running, and the first loads waiting for it to
    /// end. A book that took over a deleted book's store must not send a request
    /// before that book's cookies are gone.
    private var wiping: Set<UUID> = []
    private var readyWaits: [UUID: [() -> Void]] = [:]

    /// Launches that ended before the app finished starting. Two in a row means
    /// the work done just after the shelf appears is what stopped it.
    private var launchAttempts = 0
    private var postLaunchStarted = false
    /// When each book's store object was last handed out. A few of them are
    /// kept; the coldest is let go when another arrives.
    private var storeTouched: [UUID: Date] = [:]
    /// The pending write of a note being typed in, so the file is written once
    /// the typing pauses instead of once per keystroke.
    private var notesSave: DispatchWorkItem?

    /// The account this install is signed in to, and the shelf it keeps.
    private(set) lazy var sync: SyncEngine = SyncEngine(store: self)

    /// False until the initialiser has finished, so loading the saved files at
    /// launch never reaches for the account engine.
    private var syncReady = false

    /// The live web views of the books. Keeping them is what lets a book reopen
    /// on the page it was left on instead of starting again at its home page.
    private(set) lazy var sessions: BrowserSessions = {
        let sessions = BrowserSessions()
        sessions.store = self
        return sessions
    }()

    init() {
        fingerprintDefaults = SiloStore.loadFingerprintDefaults()
        defaultSearchEngine = SearchEngine(rawValue: UserDefaults.standard.string(forKey: SiloStore.engineKey) ?? "") ?? .google
        lastOpenedID = UserDefaults.standard.string(forKey: SiloStore.lastSiloKey).flatMap(UUID.init(uuidString:))
        // Unread defaults answer true: a shelf made before the switch existed
        // kept matching its persona to the connection, and that is what it
        // goes on doing until the reader says otherwise.
        matchConnectionToProbe = UserDefaults.standard.object(forKey: SiloStore.matchConnectionKey) as? Bool ?? true
        phoneTunnel = PhoneTunnel.detect()
        defaultBookTemplate = SiloStore.loadDefaultBookTemplate()
        linksDeleteWhenClosed = UserDefaults.standard.object(forKey: SiloStore.linksDeleteKey) as? Bool ?? false
        homeSection = UserDefaults.standard.string(forKey: SiloStore.homeSectionKey)
            .flatMap(HomeSection.init(rawValue:)) ?? .books
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = directory.appendingPathComponent("silos.json")
        proxiesURL = directory.appendingPathComponent("proxies.json")
        notesURL = directory.appendingPathComponent("notes.json")
        trustpilotURL = directory.appendingPathComponent("trustpilot.json")
        load()
        loadProxies()
        removeMullvadProxies()
        loadNotes()
        loadHistory()
        loadTrustpilot()
        reconcileLedger()
        // A temporary link book that outlived its visit — the app was killed
        // while it was open — is a trace of a page the user asked to leave no
        // trace of, so it goes before anything else reads the shelf.
        if silos.contains(where: { $0.isTemporary }) {
            var pages = storedLastPages()
            for silo in silos where silo.isTemporary {
                pages.removeValue(forKey: silo.id.uuidString)
            }
            UserDefaults.standard.set(pages, forKey: SiloStore.lastPagesKey)
            silos.removeAll { $0.isTemporary }
            persist()
        }
        // An empty shelf stays empty: a new install, and a shelf the reader
        // emptied, hold no Cellu that the reader did not make. A Cellu the app
        // made by itself would be a device and a visitor nobody asked for, and
        // it would take a phone and a variant out of the pool that a real Cellu
        // then cannot wear.
        if silos.isEmpty {
            // The hand-out order still starts here, so the first Cellu the
            // reader makes begins where this install begins.
            UserDefaults.standard.set(SiloStore.userAgentOrder, forKey: SiloStore.userAgentOrderKey)
        }
        usedUserAgentIndices = SiloStore.loadUsedUserAgents()
        usedVariantIDs = SiloStore.loadUsedVariants()
        usedDeviceNumbers = SiloStore.loadUsedDeviceNumbers()
        recycledStores = SiloStore.loadRecycledStores()
        pendingWipes = SiloStore.loadPendingWipes()
        // Before anything reads or writes a position: saved ones were written
        // in the old hand-out order.
        migrateUserAgentOrderIfNeeded()
        let assigned = Set(silos.map(\.userAgentIndex))
        if !assigned.isSubset(of: usedUserAgentIndices) {
            usedUserAgentIndices.formUnion(assigned)
            persistUsedUserAgents()
        }
        if let data = UserDefaults.standard.data(forKey: SiloStore.directRegionKey) {
            directRegion = try? JSONDecoder().decode(ProxyRegion.self, from: data)
        }
        normalizeUserAgents()
        seedVariantsForExistingSilos()
        // A shelf restored from a backup, synced from another phone or saved by a
        // build before #48 can hold two Cellus on one identity, or one on an
        // identity the check record has retired. The slot moves here, before
        // anything can be read from it.
        if repairWornIdentities() { persist() }
        // WebRTC is closed for every Cellu (build #49). A book saved with the old
        // switch off answered with this phone's own address, which made every
        // such Cellu one device behind any proxy.
        var webrtcChanged = false
        for index in silos.indices where !silos[index].disableWebRTC {
            silos[index].disableWebRTC = true
            webrtcChanged = true
        }
        if webrtcChanged { persist() }
        seedDeviceNumbersForExistingSilos()
        // A book that arrived on a recycled store — restored from a backup,
        // synced from another phone, or saved by a build before handouts were
        // recorded — still has to be wiped before its first page, or it opens
        // carrying the cookies of the book the store came from.
        var owed = pendingWipes
        for silo in silos where !silo.isEphemeral && recycledStores.contains(silo.storageID) {
            owed.insert(silo.storageID)
        }
        pendingWipes = owed
        // One book, one store. A shelf restored from a backup or pulled from the
        // account can hold two books wearing the same identifier — they would
        // share a cookie jar and a process, which is the one thing a Cellu must
        // not do. Every book after the first with an identifier is given an
        // empty store (a recycled one, which is wiped before its first page),
        // and a memory-only book always gets a fresh identifier because it
        // never reads or writes a store on disk.
        if separateStores() {
            persist()
        }
        SiloStore.persistPendingWipes(pendingWipes)
        // Nothing here may build a web view or ask WebKit about its stores: a
        // launch that starts WebKit from the app's own initialiser can fail
        // before the first frame, which is an app that will not open. That work
        // waits for the shelf, in `startPostLaunchWork`.
        launchAttempts = UserDefaults.standard.integer(forKey: SiloStore.launchAttemptKey)
        UserDefaults.standard.set(launchAttempts + 1, forKey: SiloStore.launchAttemptKey)
        startPathMonitor()
        syncReady = true
    }

    /// Watches the phone's own network path and asks where it exits again when
    /// the path changes: a plain connection's country was otherwise trusted for
    /// the whole window, so a move from Wi-Fi to cellular, or onto another
    /// country's network, kept the old clock (build #76). The first reading is
    /// the state at launch, which the launch probe already covers, so only a
    /// later change asks again.
    private func startPathMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let signature = SiloStore.pathSignature(path)
            DispatchQueue.main.async {
                guard let self else { return }
                let previous = self.networkPath
                self.networkPath = signature
                guard let previous, previous != signature else { return }
                self.pathMoved = true
                self.detectDirectRegion()
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "silo.network.path"))
    }

    /// One word for the kind of path the phone is on. A path that is down says
    /// nothing about the country, so only the interface kinds are kept.
    private static func pathSignature(_ path: NWPath) -> String {
        guard path.status == .satisfied else { return "offline" }
        var kinds: [String] = []
        if path.usesInterfaceType(.wifi) { kinds.append("wifi") }
        if path.usesInterfaceType(.cellular) { kinds.append("cellular") }
        if path.usesInterfaceType(.wiredEthernet) { kinds.append("wired") }
        if path.usesInterfaceType(.other) { kinds.append("other") }
        return kinds.isEmpty ? "online" : kinds.joined(separator: "+")
    }

    /// Gives every book a store of its own. Returns true when anything changed.
    ///
    /// The first book to claim an identifier keeps it, so a normal shelf is
    /// untouched; a memory-only book never claims one, because its store is in
    /// memory and an identifier it kept could only be handed out again.
    private func separateStores() -> Bool {
        var claimed = Set<UUID>()
        var changed = false
        for index in silos.indices {
            if silos[index].isEphemeral {
                guard claimed.contains(silos[index].storageID) else {
                    claimed.insert(silos[index].storageID)
                    continue
                }
                silos[index].storageID = UUID()
                changed = true
                continue
            }
            guard claimed.contains(silos[index].storageID) else {
                claimed.insert(silos[index].storageID)
                continue
            }
            silos[index].storageID = freshStore()
            claimed.insert(silos[index].storageID)
            changed = true
        }
        return changed
    }

    /// Every book wears a phone of its own: two books reporting the same one
    /// are two books that look like the same browser. This repairs a file
    /// written by an earlier build, or by a copy that landed on an agent
    /// another book already had, so no book shares a phone after a launch.
    ///
    /// The comparison is on the agent string, not on the pool position. Three
    /// rows send one string — 27.2.1 ran on all three phones — so two books on
    /// two positions were still one browser to a page. As of build #40 a free
    /// position must also carry a string no other book wears, which is what
    /// makes the second Cellu a second device.
    private func normalizeUserAgents() {
        guard silos.count > 1 else { return }
        var taken = Set<Int>()
        var takenAgents = Set<String>()
        var changed = false
        for index in silos.indices {
            let position = silos[index].userAgentIndex
            let agent = UserAgentPool.agent(at: position)
            guard takenAgents.contains(agent) else {
                taken.insert(position)
                takenAgents.insert(agent)
                continue
            }
            // A phone picked by hand never lets two Cellus share one browser
            // (build #84): a duplicate moves to a free phone like any other.
            // The book no longer counts as hand-picked after the move.
            if silos[index].userAgentChosen { silos[index].userAgentChosen = false }
            let free = UserAgentPool.allPositions.filter {
                !taken.contains($0) && !takenAgents.contains(UserAgentPool.agent(at: $0))
            }
            guard let pick = free.randomElement() else { continue }
            silos[index].userAgentIndex = pick
            taken.insert(pick)
            takenAgents.insert(UserAgentPool.agent(at: pick))
            changed = true
        }
        if changed { persist() }
    }

    // MARK: - Silos

    /// A blank book for the editor: the anti-fingerprinting settings from
    /// Settings are applied now, so the sheet shows the fingerprint the book
    /// will really have, and it is handed a random phone from the pool. The
    /// editor can change any of it before the book is saved, and `add` keeps
    /// whatever the sheet ends on.
    func makeDraft(name: String, colorHex: String, homeURL: String) -> Silo {
        var draft = Silo(name: name, colorHex: colorHex, homeURL: homeURL)
        fingerprintDefaults.apply(to: &draft)
        draft.usesFingerprintDefaults = true
        if let pinned = pinnedPhoneIndex() {
            // The setting picked this phone, so launch-time de-duplication
            // leaves it alone even when another book reports the same model.
            draft.userAgentIndex = pinned
            draft.userAgentChosen = true
        } else {
            draft.userAgentIndex = nextUserAgentIndex()
        }
        // A fresh canvas and audio slot whatever the phone is, so a new Cellu of
        // a pinned model is a new visitor of it and not a copy of the last one.
        assignVariant(to: &draft)
        // A slot the record has retired is worn, and a worn slot is not free:
        // the picker moves to another one rather than enlist it (build #48).
        for _ in 0..<3 where !identityIsFree(draft) {
            assignVariant(to: &draft)
        }
        claimDeviceNumber(for: &draft)
        // The draft is tested before it exists (build #50): the same details the
        // check page reads, compared with the shelf and with the check record.
        // Anything that repeats is rolled again, so a new Cellu never repeats a
        // variant, a device number, a canvas or an audio pair. A phone may repeat
        // once every pool entry is worn; that is a phone, not an identity.
        var attempts = 0
        while !sharedDetails(of: draft).isEmpty && attempts < 80 {
            rerollIdentity(of: &draft)
            claimDeviceNumber(for: &draft)
            attempts += 1
        }
        return draft
    }

    /// Gives a fresh slot to every Cellu whose identity another Cellu wears or
    /// the check record has retired. Returns true when anything changed.
    private func repairWornIdentities() -> Bool {
        var changed = false
        for index in silos.indices where !identityIsFree(silos[index]) {
            if assignVariant(to: &silos[index]) { changed = true }
        }
        return changed
    }

    /// True when no Cellu on the shelf and no row in the check record wears this
    /// identity. A retired ID is never free: it was handed out once, so a later
    /// Cellu that lands on it is the same visitor to the site that saw it.
    private func identityIsFree(_ silo: Silo) -> Bool {
        if silos.contains(where: { $0.id != silo.id && $0.variantID == silo.variantID }) {
            return false
        }
        if VisitorLedger.holds(variantID: silo.variantID, excluding: silo.id) {
            return false
        }
        // The permanent record keeps every Cellu this install ever saved, live
        // or gone, with its Trustpilot block. A detail any row already holds is
        // never handed out again.
        if CelluLedger.holds(variantID: silo.variantID, excluding: silo.id) {
            return false
        }
        if !CelluLedger.sharedDetails(of: silo, phoneIsPossible: freshPhoneExists(excluding: silo.id)).isEmpty {
            return false
        }
        return true
    }

    /// True when the shelf holds as many Cellus as it may (build #50). A link
    /// book is a visit, not a place on the shelf, so it does not count.
    var cellusFull: Bool {
        silos.filter { !$0.isTemporary }.count >= SiloStore.maxCellus
    }

    /// What a page would read of this draft that another Cellu already wears
    /// (build #50). An empty list means the draft repeats nothing.
    ///
    /// The check page reports these same details, so this is the same comparison
    /// made before the Cellu exists: the variant, the canvas and audio pair that
    /// variant draws, the device number and the device ID. The check's own record
    /// is asked as well, so a detail a check has seen is never handed out again.
    func sharedDetails(of silo: Silo) -> [String] {
        let profile = UserAgentPool.profile(at: silo.userAgentIndex, variant: silo.variant)
        let device = silo.deviceIdentifier
        var shared: [String] = []
        for other in silos where other.id != silo.id {
            let worn = UserAgentPool.profile(at: other.userAgentIndex, variant: other.variant)
            if other.storageID == silo.storageID { shared.append("store with \(other.name)") }
            if other.userAgent == silo.userAgent { shared.append("user agent with \(other.name)") }
            if other.variantID == silo.variantID { shared.append("variant with \(other.name)") }
            if other.deviceNumber == silo.deviceNumber { shared.append("device number with \(other.name)") }
            if other.deviceIdentifier == device { shared.append("device ID with \(other.name)") }
            // The canvas reading is the seed and the three strengths together
            // (build #57): the seed picks the pixel pattern, the density how
            // much of the picture it covers, the step how far it moves and the
            // tint how the colour of it shifts, and two Cellus that agree on all
            // four are the same picture.
            if worn.canvasSeed == profile.canvasSeed
                && worn.canvasDensityHundredths == profile.canvasDensityHundredths
                && worn.canvasStep == profile.canvasStep
                && worn.canvasTint == profile.canvasTint {
                shared.append("canvas with \(other.name)")
            }
            // The audio reading is the seed, the drift and the gain together:
            // the seed sets the drift laid on each float, the drift how far it
            // moves, the gain how loud the whole render is, and a page's audio
            // hash comes from all three.
            if worn.audioSeed == profile.audioSeed
                && worn.audioDriftBillionths == profile.audioDriftBillionths
                && worn.audioGainBillionths == profile.audioGainBillionths {
                shared.append("audio with \(other.name)")
            }
            if worn.audioBaseLatencyMicroseconds == profile.audioBaseLatencyMicroseconds {
                shared.append("audio latency with \(other.name)")
            }
            // The text reading is this unit's metric shift (build #100): two
            // units that agree on it answer measureText and span boxes with
            // the same numbers.
            if worn.textShiftBillionths == profile.textShiftBillionths {
                shared.append("text metrics with \(other.name)")
            }
            // The storage reading is the starting figure and the daily fill
            // together (build #113).
            if worn.storageOffsetGB == profile.storageOffsetGB
                && worn.storageFillMegabytesPerDay == profile.storageFillMegabytesPerDay {
                shared.append("storage with \(other.name)")
            }
        }
        for row in VisitorLedger.load() where row.siloID != silo.id.uuidString {
            if row.variantID == silo.variantID { shared.append("variant ID with \(row.name)") }
            if let recorded = row.deviceID, recorded == device {
                shared.append("device ID with \(row.name)")
            }
        }
        // And every Cellu this install ever saved, including the ones that have
        // left the shelf: the record combines their own details with their
        // Trustpilot block, so a new Cellu never repeats a past one. A shared
        // phone counts only while the pool still has a phone never handed out.
        let freshPhone = freshPhoneExists(excluding: silo.id)
        shared.append(contentsOf: CelluLedger.sharedDetails(of: silo, phoneIsPossible: freshPhone))
        return shared
    }

    /// Checks a Cellu that was just made, by itself, and repairs it when the
    /// reading shares a detail with another Cellu (build #50). One web view with
    /// this Cellu's own agent, proxy and injected layer, thrown away when it
    /// answers; the record keeps the row.
    private func checkNewCellu(_ silo: Silo) {
        let check = CelluCheck(silo: silo, proxy: proxy(for: silo), directRegion: directRegion)
        newCelluChecks.append(check)
        check.onFinish = { [weak self, weak check] in
            guard let self, let check else { return }
            self.newCelluChecks.removeAll { $0 === check }
            guard check.phase == .done, !check.matches.isClean else { return }
            // A shared detail is a leak, so the Cellu takes a new identity
            // straight away: the reader never holds a Cellu that repeats one.
            self.giveNewIdentity(to: silo)
        }
        check.start()
    }

    /// Holds the checks of new Cellus for as long as they run.
    private var newCelluChecks: [CelluCheck] = []

    /// The row a new book wears when Settings pins a model, or nil when nothing
    /// is pinned or this phone's screen has no row of that model.
    ///
    /// The screen is the one value a book cannot claim: the page is laid out in
    /// it, and `(device-width)` in CSS is not something an injected script can
    /// change. So a pinned model is worn only through the rows whose screen is
    /// this phone's, and a model with another screen is left alone.
    private func pinnedPhoneIndex() -> Int? {
        guard let model = fingerprintDefaults.pinnedModel else { return nil }
        let engine = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let rows = UserAgentPool.screenMatchedPositions(ofModel: model)
            .filter { UserAgentPool.iosMajor(at: $0) <= engine }
        guard !rows.isEmpty else { return nil }
        // A release no other book wears is preferred, so two books of one model
        // look like two units of it; their slots differ in any case.
        let held = Set(silos.map { UserAgentPool.agent(at: $0.userAgentIndex) })
        let fresh = rows.filter { !held.contains(UserAgentPool.agent(at: $0)) }
        // No unused release of this model is left, so the pin gives way: the
        // new book takes an unused phone from the rest of the pool instead of
        // a copy of a book already on the shelf. Until build #40 this returned
        // `rows[0]` here, so every Cellu after the pinned model's fourth wore
        // the same model and the same release as one already there — one
        // browser twice, which is what the shelf must never hold.
        // Random among the free releases of that model, so the next Cellu of
        // the pinned model is not the one a reader of the shelf would predict.
        guard let pick = fresh.randomElement() else { return nil }
        usedUserAgentIndices.insert(pick)
        persistUsedUserAgents()
        return pick
    }

    /// New silos start with the anti-fingerprinting settings from Settings and
    /// the phone the editor was showing — a random one, unless it was changed.
    //
    /// A book always gets a store of its own here. A stored book takes the
    /// empty shell of a deleted one (which is wiped before its first page); a
    /// memory-only book gets a fresh identifier, so switching a book to memory
    /// only and back cannot put it on the store another book is using.
    @discardableResult
    func add(_ silo: Silo) -> Bool {
        // The shelf holds at most 20 Cellus (build #50). A link book is a visit,
        // not a place on the shelf, so it may still open when the shelf is full.
        guard silo.isTemporary || !cellusFull else { return false }
        var silo = silo
        // A Cellu never answers with the phone's own address (build #49).
        silo.disableWebRTC = true
        if silo.customFingerprintFlag == nil {
            fingerprintDefaults.apply(to: &silo)
            silo.usesFingerprintDefaults = true
        }
        if silo.userAgentIndexFlag == nil {
            silo.userAgentIndex = nextUserAgentIndex()
        } else {
            // A phone picked by hand is the reader's choice, but never one
            // another Cellu already reports (build #84): a duplicate takes a
            // free phone instead.
            let heldAgents = Set(silos.map { UserAgentPool.agent(at: $0.userAgentIndex) })
            let pastPhone = freshPhoneExists(excluding: silo.id)
                && CelluLedger.sharesPhone(index: silo.userAgentIndex, agent: silo.userAgent, excluding: silo.id)
            if heldAgents.contains(UserAgentPool.agent(at: silo.userAgentIndex)) || pastPhone {
                silo.userAgentIndex = nextUserAgentIndex(avoiding: silo.userAgentIndex)
                silo.userAgentChosen = false
            } else {
                // The phone is remembered as used, so the next new book gets a
                // different one even though this one was chosen by hand.
                usedUserAgentIndices.insert(silo.userAgentIndex)
                persistUsedUserAgents()
            }
        }
        if let slot = silo.variantFlag {
            // A Cellu that arrived with a slot keeps it only when it has never
            // been worn and the check record does not hold it (build #89): a
            // synced shelf or a blueprint can carry a retired slot. Either
            // way the pair is marked used, so a new Cellu never wears it.
            let id = UserAgentPool.variantID(at: silo.userAgentIndex, variant: slot)
            let worn = silos.contains { $0.variantID == id }
            if worn || VisitorLedger.holds(variantID: id, excluding: silo.id)
                || CelluLedger.holds(variantID: id, excluding: silo.id) {
                assignVariant(to: &silo)
            } else {
                usedVariantIDs.insert(id)
                persistUsedVariants()
            }
        } else {
            assignVariant(to: &silo)
        }
        // A device number of its own, whatever phone it reports: two books of
        // one model are two devices, not one counted twice.
        claimDeviceNumber(for: &silo)
        // A new book can wear the empty shell of a deleted one, so WebKit's
        // store count stays flat without ever deleting a store.
        // A temporary book keeps nothing on disk, so it has no use for a
        // recycled store; taking one would only burn it.
        let claimed = Set(silos.map(\.storageID))
        if !silo.isEphemeral {
            silo.storageID = freshStore()
        } else {
            // An identifier another book already wears is never shared: the
            // identifier a memory-only book holds costs nothing to replace.
            while claimed.contains(silo.storageID) {
                silo.storageID = UUID()
            }
        }
        // Cookies imported in the editor are written only once the store is
        // safe. A store taken over from a deleted book is emptied on its way to
        // its first page, so writing before that wipe would have thrown them
        // away.
        let imported = silo.pendingCookies
        let importedCache = silo.pendingCache
        let importedSiteStorage = silo.pendingSiteStorage
        let importedHistory = silo.pendingHistory
        silo.pendingCookies = []
        silo.pendingCache = nil
        silo.pendingSiteStorage = nil
        silo.pendingHistory = nil
        silos.append(silo)
        persist()
        // The permanent record keeps this Cellu's own details with its
        // Trustpilot block, so no later Cellu can repeat them.
        CelluLedger.record(silo)
        // The history goes in under the new Cellu's identifier, newest first
        // and cut to the same limit a visit keeps. A memory-only Cellu keeps
        // its list in memory only, which `persistHistory` already respects.
        if let importedHistory, !importedHistory.isEmpty {
            history[silo.id.uuidString] = Array(importedHistory.prefix(SiloStore.historyLimit))
            persistHistory()
        }
        if !imported.isEmpty || importedCache != nil || importedSiteStorage != nil {
            whenStoreReady(for: silo) { [weak self] in
                guard let self else { return }
                // Order matters: the cache and then each site's own storage, so
                // a page that trusts a stored token finds it before the cookies
                // send it to that page at all.
                self.writeCache(importedCache, for: silo) { _ in
                    self.writeSiteStorage(importedSiteStorage, for: silo) { _ in
                        guard !imported.isEmpty else { return }
                        self.writeCookies(imported, for: silo, replacingDomainCookies: false) { _ in }
                    }
                }
            }
        }
        // A Cellu that was just made is read once, by itself, and repaired if the
        // reading shares a detail with another Cellu (build #50).
        if !silo.isTemporary {
            checkNewCellu(silo)
        }
        return true
    }

    /// The origins a Cellu may keep page storage for: the hosts its cookies
    /// belong to. A page outside them is never opened, so an export can never
    /// make the app visit a site the Cellu does not already use.
    ///
    /// A host serving both http and https would keep two copies of the same
    /// page's storage; only the secure one is read, because the trip through the
    /// network during an export must not be over plain http.
    private static func hosts(in cookies: [CelluCookies.Stored]) -> [String] {
        var hosts = Set<String>()
        for cookie in cookies {
            let host = CelluCookies.bareHost(cookie.domain).lowercased()
            guard !host.isEmpty, host.contains(".") else { continue }
            hosts.insert("https://" + host)
        }
        return hosts.sorted()
    }

    /// Writes each host's page storage into the Cellu that imported it, before
    /// the cookies are written, so a site that signs in with a stored token
    /// finds it in place.
    private func writeSiteStorage(_ archive: CelluSiteStorage.Archive?,
                                  for silo: Silo,
                                  completion: @escaping (Int) -> Void) {
        guard let archive, !archive.isEmpty, !silo.isEphemeral else {
            completion(0)
            return
        }
        // Held by the store for as long as the write lasts: a runner owned only
        // by this call is deallocated the moment the write starts, taking its
        // web view down mid-load.
        let runner = CelluSiteStorageRunner(silo: silo.matched(to: proxy(for: silo), directRegion: directRegion), dataStore: dataStore(for: silo))
        siteStorageRunner = runner
        runner.owner = self
        runner.write(archive) { written in
            if self.siteStorageRunner === runner { self.siteStorageRunner = nil }
            completion(written)
        }
    }

    /// The runner a page-storage read or write is using. One at a time: two
    /// hidden pages in one Cellu's store would read each other's visit.
    private var siteStorageRunner: CelluSiteStorageRunner?

    // MARK: - Cache

    /// The folder WebKit keeps a store's cached files in, the one the Storage
    /// screen measures under `Library/Caches`. Ephemeral Cellus keep nothing on
    /// disk, so they have none.
    private func cacheFolder(for silo: Silo) -> URL? {
        guard let folder = cacheFolderPath(for: silo),
              FileManager.default.fileExists(atPath: folder.path) else { return nil }
        return folder
    }

    /// The cache folder a store's files will be written into when it has never
    /// been used, so an import has somewhere to land.
    private func cacheFolderToCreate(for silo: Silo) -> URL? {
        cacheFolderPath(for: silo)
    }

    /// Where a store's cache folder is, whether or not it exists yet. Only this
    /// function builds the path: `cacheFolder(for:)` asks it and then checks the
    /// disk, so a version of it that asked `cacheFolder(for:)` back would call
    /// itself with no way out until the stack guard faults. That is what ended
    /// the app on Duplicate in build 34.5.
    private func cacheFolderPath(for silo: Silo) -> URL? {
        guard !silo.isEphemeral,
              let library = SiloStore.libraryDirectory() else { return nil }
        let root = library.appendingPathComponent("Caches", isDirectory: true)
        return root.appendingPathComponent(silo.storageID.uuidString.lowercased(), isDirectory: true)
    }

    /// Reads the Cellu's cached files so they can travel with an export. The
    /// cookies are what a page signs in to; the cache is what lets it open the
    /// page signed in without fetching it again.
    ///
    /// The file is handed over as soon as the cookies and the cache are in it.
    /// Each site's own storage is read after that and the file written again
    /// with it: a page that refuses to load, or a web view that will not open,
    /// leaves an export without saved sign-ins rather than no export at all.
    /// Both closures run on the main thread.
    /// Cookies, and then each site's saved sign-in.
    ///
    /// **No cache.** Reading a live WebKit cache and encoding it is what ended
    /// the app on Export (#117–#120), so the cache folder is never opened here.
    /// What travels instead is the sign-in a page keeps for itself —
    /// `localStorage`, session storage and IndexedDB — which is small (tokens
    /// and ids, not media) and is what makes a site stay signed in.
    ///
    /// The cookie file is handed over first and shared at once; the page storage
    /// is read after that through a hidden page and the same file rewritten with
    /// it. A page that will not load leaves a cookie-only export rather than none.
    func export(for silo: Silo,
                completion: @escaping (CelluCookies.File) -> Void,
                knownSignIns: @escaping (CelluSiteStorage.Archive) -> Void = { _ in }) {
        cookies(for: silo) { cookies in
            DispatchQueue.main.async {
                let plain = self.exportedFile(cookies: cookies,
                                              cache: nil,
                                              siteStorage: nil,
                                              history: self.history(for: silo))
                completion(plain)
                self.readSiteStorage(for: silo, cookies: cookies) { archive in
                    guard let archive else { return }
                    knownSignIns(archive)
                }
            }
        }
    }

    /// Writes an export to a temporary file the share sheet can hand over, and
    /// answers its URL. Runs off the main thread and throws instead of returning
    /// silence, so the view can report which step failed. The file is cookies
    /// and nothing else, so the encode is a few kilobytes, never a cache.
    nonisolated static func writeExportFile(_ file: CelluCookies.File, celluName: String) throws -> URL {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(CelluCookies.fileName(for: file.cookies, celluName: celluName))
        // The cache is stripped before encoding either way; saved sign-ins are
        // kept, since they are small and they are the point of the file.
        var bare = file
        bare.cache = nil
        let data = try encoder.encode(bare)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// The file an export writes, with or without the saved sign-ins. Read as a
    /// copy: an export is a read of a Cellu, and a view must not have to write to
    /// the store's published state to hand the file over.
    func exportedFile(cookies: [CelluCookies.Stored],
                      cache: CelluCacheArchive?,
                      siteStorage: CelluSiteStorage.Archive?,
                      history: [HistoryEntry]? = nil) -> CelluCookies.File {
        let carriesCache = cache != nil
        let carriesSignIns = !(siteStorage?.isEmpty ?? true)
        let carriesHistory = !(history?.isEmpty ?? true)
        return CelluCookies.File(format: carriesCache || carriesSignIns ? CelluCookies.cacheFormat : CelluCookies.format,
                                 exportedAt: Date(),
                                 cookies: cookies,
                                 cache: cache,
                                 siteStorage: carriesSignIns ? siteStorage : nil,
                                 history: carriesHistory ? history : nil)
    }

    /// Reads the page storage behind the given cookies. Answers `nil` when none
    /// of the hosts keeps any, so the file stays as it was for the common case
    /// of a site that signs in with cookies only.
    private func readSiteStorage(for silo: Silo,
                                 cookies: [CelluCookies.Stored],
                                 completion: @escaping (CelluSiteStorage.Archive?) -> Void) {
        let hosts = SiloStore.hosts(in: cookies)
        guard !hosts.isEmpty, !silo.isEphemeral else {
            completion(nil)
            return
        }
        // Held by the store for as long as the read lasts, for the same reason
        // as the write above.
        let runner = CelluSiteStorageRunner(silo: silo.matched(to: proxy(for: silo), directRegion: directRegion), dataStore: dataStore(for: silo))
        siteStorageRunner = runner
        runner.owner = self
        runner.read(hosts: hosts) { archive in
            if self.siteStorageRunner === runner { self.siteStorageRunner = nil }
            completion(archive.hosts.isEmpty ? nil : archive)
        }
    }

    /// Cache files are read and written here, off the main thread, one job at a
    /// time: a page still writing its cache would otherwise be read halfway
    /// through a file, and two imports would write into the same folder at once.
    private let cacheQueue = DispatchQueue(label: "silo.store.cache", qos: .userInitiated)

    /// Writes an imported cache into the Cellu's own cache folder, replacing
    /// what is there so the file's cache is the one the pages start from.
    /// `nil` writes nothing and still calls back, so the cookie step always
    /// runs.
    func writeCache(_ cache: CelluCacheArchive?, for silo: Silo, completion: @escaping (Int) -> Void) {
        guard let cache, !cache.isEmpty,
              let folder = cacheFolderToCreate(for: silo) else {
            completion(0)
            return
        }
        cacheQueue.async {
            // Replaced, not merged: the file is one Cellu's cache, and a merge
            // would leave another Cellu's entries beside it.
            try? FileManager.default.removeItem(at: folder)
            let written = cache.write(into: folder)
            DispatchQueue.main.async { completion(written) }
        }
    }

    /// Copies one Cellu's cached files into another Cellu's cache folder, for a
    /// duplicate that should open the pages the original already loaded.
    ///
    /// The files are copied on disk with `FileManager`, never read into memory:
    /// a phone's WebKit cache runs to hundreds of megabytes, and holding it as
    /// `Data` is what ended the app on the old Export item (#117–#120). Only
    /// regular files below the source folder are copied, each under its own
    /// path inside the destination, so nothing is placed outside it, and a file
    /// the source is still writing is simply skipped. `completion` answers how
    /// many files were copied, on the main thread.
    func copyCache(from source: Silo, to destination: Silo, completion: @escaping (Int) -> Void) {
        guard !source.isEphemeral, !destination.isEphemeral,
              source.storageID != destination.storageID,
              let from = cacheFolder(for: source),
              let to = cacheFolderToCreate(for: destination) else {
            completion(0)
            return
        }
        cacheQueue.async {
            let manager = FileManager.default
            // Replaced, not merged: the copy starts from the original's cache,
            // never from what a recycled folder still held.
            try? manager.removeItem(at: to)
            guard let walker = manager.enumerator(at: from,
                                                   includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                                   options: [.skipsHiddenFiles]) else {
                DispatchQueue.main.async { completion(0) }
                return
            }
            let base = from.standardizedFileURL.path
            let root = to.standardizedFileURL.path
            var copied = 0
            for case let url as URL in walker {
                if copied >= CelluCacheArchive.maximumFiles { break }
                // The size is checked from the folder entry first, so a media
                // blob is skipped instead of copied.
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard values?.isRegularFile == true,
                      let size = values?.fileSize,
                      size > 0, size <= CelluCacheArchive.maximumFileBytes else { continue }
                let full = url.standardizedFileURL.path
                guard full.hasPrefix(base + "/") else { continue }
                let relative = String(full.dropFirst(base.count + 1))
                let target = to.appendingPathComponent(relative, isDirectory: false)
                // Belt and braces: the path comes from inside the source folder,
                // and this refuses anything that could still climb out.
                guard target.standardizedFileURL.path.hasPrefix(root + "/") else { continue }
                try? manager.createDirectory(at: target.deletingLastPathComponent(),
                                             withIntermediateDirectories: true)
                if (try? manager.copyItem(at: url, to: target)) != nil {
                    copied += 1
                }
            }
            DispatchQueue.main.async { completion(copied) }
        }
    }

    // MARK: - Cookies

    /// Every cookie the Cellu's web process holds right now, read from the store
    /// the pages actually use, so an export is the site's sign-in as the pages
    /// see it and not a copy of some file.
    func cookies(for silo: Silo, completion: @escaping ([CelluCookies.Stored]) -> Void) {
        guard !silo.isEphemeral else {
            // The in-memory store belongs to pages that have already closed, so
            // the copy kept beside it is the one that still exists.
            let cookies = ephemeralCookies[silo.id] ?? []
            DispatchQueue.main.async {
                completion(CelluCookies.sorted(cookies.map { CelluCookies.stored(from: $0) }))
            }
            return
        }
        dataStore(for: silo).httpCookieStore.getAllCookies { cookies in
            DispatchQueue.main.async {
                completion(CelluCookies.sorted(cookies.map { CelluCookies.stored(from: $0) }))
            }
        }
    }

    /// Writes cookies into the Cellu's store the way a page's own `Set-Cookie`
    /// would: one at a time, so each is on disk before the completion runs.
    /// `replacingDomainCookies` clears the same domains first, which is what an
    /// import means — the file is that site's sign-in, not an addition to
    /// whatever the Cellu already had.
    func writeCookies(_ stored: [CelluCookies.Stored],
                      for silo: Silo,
                      replacingDomainCookies: Bool,
                      completion: @escaping (Int) -> Void) {
        whenStoreReady(for: silo) { [weak self] in
            guard let self else { return }
            let store = self.dataStore(for: silo)
            let cookies = stored.compactMap(CelluCookies.makeCookie(from:))
            let domains = Set(cookies.map { CelluCookies.bareHost($0.domain).lowercased() })
            if silo.isEphemeral {
                // A memory-only Cellu has no disk to wait for, so its cookies
                // are kept here alongside its store, which is what lets them be
                // exported before the app closes.
                self.ephemeralCookies[silo.id, default: []].removeAll {
                    replacingDomainCookies && domains.contains(CelluCookies.bareHost($0.domain).lowercased())
                }
                self.ephemeralCookies[silo.id, default: []].append(contentsOf: cookies)
                completion(cookies.count)
                return
            }
            let httpCookies = store.httpCookieStore
            httpCookies.getAllCookies { existing in
                let stale = replacingDomainCookies
                    ? existing.filter { domains.contains(CelluCookies.bareHost($0.domain).lowercased()) }
                    : []
                SiloStore.delete(stale, from: httpCookies) {
                    SiloStore.set(cookies, in: httpCookies, written: 0) { written in
                        DispatchQueue.main.async { completion(written) }
                    }
                }
            }
        }
    }

    /// Removes cookies one at a time, so a cookie is gone before the
    /// replacement for it is written, and a cleared store is really cleared.
    private static func delete(_ cookies: [HTTPCookie],
                               from store: WKHTTPCookieStore,
                               completion: @escaping () -> Void) {
        guard let cookie = cookies.first else {
            completion()
            return
        }
        store.delete(cookie) {
            delete(Array(cookies.dropFirst()), from: store, completion: completion)
        }
    }

    private static func set(_ cookies: [HTTPCookie],
                           in store: WKHTTPCookieStore,
                           written: Int,
                           completion: @escaping (Int) -> Void) {
        guard let cookie = cookies.first else {
            completion(written)
            return
        }
        store.setCookie(cookie) {
            set(Array(cookies.dropFirst()), in: store, written: written + 1, completion: completion)
        }
    }

    /// The whole pool is available to every book. This picks a phone no other
    /// book is reporting, preferring one this install has not shown yet, so a
    /// new book looks new and the two books side by side are never the same
    /// browser. When every phone is already taken the shelf asks for another book, so
    /// a shared phone is better than a refused one; the record of shown phones stays.
    ///
    /// Within that, the phone is drawn at random from the ones still free, so
    /// nobody can say which phone the next Cellu will wear. Until build #41 the
    /// pick was the nearest unseen phone to this install's start, a fixed walk
    /// down the pool: whoever held the shelf knew what the next Cellu would be.
    /// The collision that walk was written to avoid cannot happen here, because
    /// the candidates are already the positions no book holds and no book's
    /// string matches, so a random draw from them is a new phone every time.
    private func nextUserAgentIndex(avoiding current: Int? = nil) -> Int {
        // The record of shown phones is never cleared (build #49). It used to be
        // wiped once every pool entry was worn, so a later Cellu sent a user
        // agent another Cellu already sent; one screen, one GPU and one core
        // count then left two books apart only by their canvas noise.
        // A phone newer than the WebKit build running this app claims APIs
        // that build does not have — an iOS 26 iPhone on an iOS 18 engine has
        // no WebGPU at all — so a new book is never handed one. Saved books
        // keep the phone they already wear.
        let engine = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let supported = UserAgentPool.allPositions.filter { UserAgentPool.iosMajor(at: $0) <= engine }
        let all = supported.isEmpty ? UserAgentPool.allPositions : supported
        let held = Set(silos.map(\.userAgentIndex))
        let shelfAgents = Set(silos.map { UserAgentPool.agent(at: $0.userAgentIndex) })
        // The permanent record's phones, live or gone: the first choice is a
        // phone it has never handed out, so a new Cellu is a brand-new phone
        // while the pool has one.
        let past = CelluLedger.usedPhones(excluding: nil)
        let offShelf = all.filter { !held.contains($0) && $0 != current }
        var candidates = offShelf.filter {
            !past.indices.contains($0) && !past.agents.contains(UserAgentPool.agent(at: $0))
        }
        if candidates.isEmpty {
            candidates = offShelf.filter { !past.agents.contains(UserAgentPool.agent(at: $0)) }
        }
        if candidates.isEmpty {
            candidates = offShelf.filter { !shelfAgents.contains(UserAgentPool.agent(at: $0)) }
        }
        if candidates.isEmpty {
            candidates = offShelf
        }
        if candidates.isEmpty {
            candidates = all.filter { $0 != current }
        }
        if candidates.isEmpty {
            candidates = all
        }
        // Two rows can carry one agent string — 27.2.1 ran on all three phones —
        // so a free position can still send the agent another book already
        // wears. A book takes a free position with an unused string while one
        // exists, so two Cellus look like two phones and not one phone twice.
        let distinct = candidates.filter { !shelfAgents.contains(UserAgentPool.agent(at: $0)) }
        if !distinct.isEmpty { candidates = distinct }
        // A phone this install has never shown is preferred, and among those
        // the choice is random: a known order is a device anyone holding the
        // shelf can name before the Cellu exists.
        let unseen = candidates.filter { !usedUserAgentIndices.contains($0) }
        let pick = (unseen.isEmpty ? candidates : unseen).randomElement() ?? poolStart
        usedUserAgentIndices.insert(pick)
        persistUsedUserAgents()
        return pick
    }

    /// The pool is sorted by phone now, so every saved position means a
    /// different phone than it did. This moves each book, and the memory of
    /// which phones have been shown, onto the positions their phones sit at
    /// now, once: a book keeps the phone it was wearing, hand-picked or not.
    private func migrateUserAgentOrderIfNeeded() {
        let saved = UserDefaults.standard.integer(forKey: SiloStore.userAgentOrderKey)
        guard saved < SiloStore.userAgentOrder else { return }
        var changed = false
        for index in silos.indices {
            let slot = silos[index].userAgentIndex
            guard let moved = UserAgentPool.position(ofShippedSlot: slot), moved != slot else { continue }
            silos[index].userAgentIndex = moved
            changed = true
        }
        // The same move for the slots already shown, so the next new book
        // still avoids the phones this install has really used.
        let movedUsed = usedUserAgentIndices.compactMap { UserAgentPool.position(ofShippedSlot: $0) }
        if Set(movedUsed) != usedUserAgentIndices {
            usedUserAgentIndices = Set(movedUsed)
            persistUsedUserAgents()
        }
        if changed { persist() }
        UserDefaults.standard.set(SiloStore.userAgentOrder, forKey: SiloStore.userAgentOrderKey)
    }

    private static func loadUsedVariants() -> Set<Int> {
        Set(UserDefaults.standard.array(forKey: SiloStore.usedVariantsKey) as? [Int] ?? [])
    }

    private func persistUsedVariants() {
        UserDefaults.standard.set(Array(usedVariantIDs).sorted(), forKey: SiloStore.usedVariantsKey)
        variantsUsed = usedVariantIDs.count
    }

    /// Whether every variant of every entry has been worn on this install. Only
    /// deleting and reinstalling the app clears the record.
    var variantsExhausted: Bool { variantsUsed >= UserAgentPool.totalVariants }

    var variantsTotal: Int { UserAgentPool.totalVariants }

    private static func loadUsedDeviceNumbers() -> Set<Int> {
        Set(UserDefaults.standard.array(forKey: SiloStore.usedDeviceIDsKey) as? [Int] ?? [])
    }

    private func persistUsedDeviceNumbers() {
        UserDefaults.standard.set(Array(usedDeviceNumbers).sorted(), forKey: SiloStore.usedDeviceIDsKey)
        deviceIDsUsed = usedDeviceNumbers.count
    }

    /// The lowest number 1...maxCellus that no Cellu on the shelf wears (build
    /// #50), marked in the record as it is handed out, so two books never print
    /// the same device ID — not even two books that report the same phone.
    private func claimDeviceNumber(for silo: inout Silo) {
        if let held = silo.deviceNumberFlag, held >= 1, held <= SiloStore.maxCellus {
            usedDeviceNumbers.insert(held)
            persistUsedDeviceNumbers()
            return
        }
        // Numbers run 1...maxCellus and name the Cellu on the shelf, so two books
        // on the shelf never print the same one (build #50). The record of every
        // number ever handed out is kept for the count only.
        let worn = Set(silos.filter { $0.id != silo.id }.map(\.deviceNumber))
        let number = (1...SiloStore.maxCellus).first { !worn.contains($0) } ?? 1
        usedDeviceNumbers.insert(number)
        silo.deviceNumber = number
        persistUsedDeviceNumbers()
    }

    /// A book saved before numbers existed gets one, so every book on the shelf
    /// counts and no two of them print the same device ID.
    private func seedDeviceNumbersForExistingSilos() {
        var changed = false
        for index in silos.indices where silos[index].deviceNumberFlag == nil {
            claimDeviceNumber(for: &silos[index])
            changed = true
        }
        if changed { persist() }
    }

    /// The lowest slot of this entry that no Cellu has worn, marked used.
    private func claimVariant(forAgent index: Int) -> Int? {
        for slot in 0..<UserAgentPool.variantsPerEntry {
            let id = UserAgentPool.variantID(at: index, variant: slot)
            // A variant the check record already holds, live or retired, is
            // never handed out again (build #89), even when this install's own
            // used list has lost it (a synced shelf, a restored backup).
            if VisitorLedger.holds(variantID: id, excluding: nil) { continue }
            // Nor a variant any row of the permanent record holds, live or
            // past: that record keeps every Cellu's own details with its
            // Trustpilot block, so a new Cellu is a brand-new browser.
            if CelluLedger.holds(variantID: id, excluding: nil) { continue }
            // A variant another Cellu on the shelf wears is never handed out
            // either, whether or not the used list still holds it (build #89).
            if silos.contains(where: { $0.variantID == id }) { continue }
            if usedVariantIDs.insert(id).inserted {
                persistUsedVariants()
                return slot
            }
        }
        return nil
    }

    /// The first unused variant anywhere, for when the chosen phone is used up
    /// but the pool is not.
    private func claimAnyVariant() -> (agent: Int, slot: Int)? {
        for index in UserAgentPool.allPositions {
            if let slot = claimVariant(forAgent: index) { return (index, slot) }
        }
        return nil
    }

    /// Gives a Cellu its slot. Returns false when all of them have been worn.
    @discardableResult
    private func assignVariant(to silo: inout Silo) -> Bool {
        if let slot = claimVariant(forAgent: silo.userAgentIndex) {
            silo.variant = slot
            return true
        }
        guard let picked = claimAnyVariant() else { return false }
        silo.userAgentIndex = picked.agent
        silo.variant = picked.slot
        return true
    }

    /// Moves a Cellu to a phone the permanent record has never handed out when
    /// one is left, and to a variant no record holds. The phone is kept when the
    /// record has no other Cellu on it, so editing a Cellu does not change its
    /// phone. Returns false when every variant has been worn.
    @discardableResult
    private func rerollIdentity(of silo: inout Silo) -> Bool {
        if freshPhoneExists(excluding: silo.id),
           CelluLedger.sharesPhone(index: silo.userAgentIndex, agent: silo.userAgent, excluding: silo.id) {
            let chosen = nextUserAgentIndex(avoiding: silo.userAgentIndex)
            if chosen != silo.userAgentIndex {
                silo.userAgentIndex = chosen
                silo.userAgentChosen = false
            }
        }
        return assignVariant(to: &silo)
    }

    /// True when some phone of the pool is neither worn on the shelf by another
    /// Cellu nor recorded with a past Cellu, so a new Cellu can take a phone no
    /// one has seen. This is what "a new phone when possible" means: once every
    /// phone has been handed out, a shared phone is the only one left.
    private func freshPhoneExists(excluding siloID: UUID? = nil) -> Bool {
        let engine = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let supported = UserAgentPool.allPositions.filter { UserAgentPool.iosMajor(at: $0) <= engine }
        let pool = supported.isEmpty ? UserAgentPool.allPositions : supported
        let past = CelluLedger.usedPhones(excluding: siloID)
        let shelf = silos.filter { $0.id != siloID }
        let shelfPositions = Set(shelf.map(\.userAgentIndex))
        let shelfAgents = Set(shelf.map { UserAgentPool.agent(at: $0.userAgentIndex) })
        return pool.contains { position in
            !shelfPositions.contains(position)
                && !past.indices.contains(position)
                && !past.agents.contains(UserAgentPool.agent(at: position))
                && !shelfAgents.contains(UserAgentPool.agent(at: position))
        }
    }

    /// A Cellu saved before variants existed has no slot. It keeps the pair its
    /// own seed gave it when that pair is free, otherwise takes one never
    /// used; every shelf Cellu's pair is marked used, so a synced or restored
    /// Cellu's variant is never handed to another one (build #89).
    private func seedVariantsForExistingSilos() {
        var changed = false
        var usedChanged = false
        for index in silos.indices {
            if silos[index].variantFlag == nil {
                let slot = silos[index].fingerprintSeed % UserAgentPool.variantsPerEntry
                silos[index].variant = slot
                if !identityIsFree(silos[index]) {
                    assignVariant(to: &silos[index])
                }
                changed = true
                usedChanged = true
            }
            if usedVariantIDs.insert(silos[index].variantID).inserted { usedChanged = true }
        }
        if usedChanged { persistUsedVariants() }
        if changed { persist() }
        variantsUsed = usedVariantIDs.count
    }

    private static func loadUsedUserAgents() -> Set<Int> {
        Set(UserDefaults.standard.array(forKey: SiloStore.usedUserAgentsKey) as? [Int] ?? [])
    }

    /// The pool position this install starts from. FNV-1a over the vendor
    /// identifier: a stable hash, unlike `hashValue`, which Swift seeds per
    /// launch, so the same phone opens on the same Cellu every time it starts.
    /// The result is written down, so the start survives a vendor identifier
    /// that iOS later hands out differently.
    private static func loadPoolStart() -> Int {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: poolStartKey) != nil {
            return min(max(defaults.integer(forKey: poolStartKey), 0), UserAgentPool.count - 1)
        }
        // A device with no vendor identifier yet gets a random start rather
        // than a shared one, and keeps it from the moment it is written.
        let vendor = UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in vendor.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        let start = Int(hash % UInt64(UserAgentPool.count))
        defaults.set(start, forKey: poolStartKey)
        return start
    }

    private func persistUsedUserAgents() {
        UserDefaults.standard.set(Array(usedUserAgentIndices), forKey: SiloStore.usedUserAgentsKey)
    }

    /// The silo gets a different phone the next time it opens. Called when a
    /// silo is closed and when its data is cleared.
    func rotateUserAgent(for silo: Silo) {
        guard let index = silos.firstIndex(where: { $0.id == silo.id }) else { return }
        retireIdentity(of: silo.id)
        let current = silos[index].userAgentIndex
        // The store picks this one, so it is no longer a hand-picked phone.
        silos[index].userAgentChosen = false
        silos[index].userAgentIndex = nextUserAgentIndex(avoiding: current)
        assignVariant(to: &silos[index])
        persist()
    }

    // MARK: - Where each book was left

    /// The page itself, without the query or the fragment: a search term or a
    /// token in a URL has no place in the preferences file or a backup.
    static func pageWithoutSecrets(_ url: String?) -> String? {
        guard let url, let page = URL(string: url),
              var parts = URLComponents(url: page, resolvingAgainstBaseURL: false) else { return url }
        parts.query = nil
        parts.fragment = nil
        return parts.url?.absoluteString ?? url
    }

    private func storedLastPages() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: SiloStore.lastPagesKey) as? [String: String] ?? [:]
    }

    /// The page a book was last on. Nothing is remembered for an ephemeral
    /// book, which exists to leave no trace.
    func lastPage(for silo: Silo) -> String? {
        guard !silo.isEphemeral else { return nil }
        return storedLastPages()[silo.id.uuidString]
    }

    /// Remembers the page a book is on, so it resumes there after its web view
    /// is released, the app restarts or the book is reopened. Only web pages
    /// are kept: a blank or local page is not somewhere to come back to.
    func rememberPage(_ url: String?, for silo: Silo) {
        rememberPage(url, for: silo.id)
    }

    func rememberPage(_ url: String?, for id: UUID) {
        guard let silo = silos.first(where: { $0.id == id }), !silo.isEphemeral,
              let url, let page = URL(string: SiloStore.pageWithoutSecrets(url) ?? url),
              page.scheme == "http" || page.scheme == "https" else { return }
        var pages = storedLastPages()
        guard pages[id.uuidString] != page.absoluteString else { return }
        pages[id.uuidString] = page.absoluteString
        UserDefaults.standard.set(pages, forKey: SiloStore.lastPagesKey)
    }

    /// Forgets where a book was, so the next visit starts at its home page.
    func forgetPage(for silo: Silo) {
        var pages = storedLastPages()
        guard pages.removeValue(forKey: silo.id.uuidString) != nil else { return }
        UserDefaults.standard.set(pages, forKey: SiloStore.lastPagesKey)
    }

    // MARK: - History

    /// The pages one Cellu has visited, newest first.
    func history(for silo: Silo) -> [HistoryEntry] {
        history[silo.id.uuidString] ?? []
    }

    /// Writes a page into the Cellu's history. A page that is already the newest
    /// entry is moved to now instead of being listed twice, so a reload does not
    /// fill the list with one address.
    ///
    /// An ephemeral Cellu keeps its list in memory only: it exists to leave no
    /// trace, and a history on disk would be one.
    func recordVisit(_ url: String?, title: String, for silo: Silo) {
        guard let url, let page = URL(string: url),
              page.scheme == "http" || page.scheme == "https" else { return }
        let key = silo.id.uuidString
        var entries = history[key] ?? []
        let address = SiloStore.pageWithoutSecrets(page.absoluteString) ?? page.absoluteString
        if let first = entries.first, first.url == address {
            entries[0].visitedAt = Date()
            if !title.isEmpty { entries[0].title = title }
        } else {
            entries.insert(HistoryEntry(url: address, title: title, visitedAt: Date()), at: 0)
            if entries.count > SiloStore.historyLimit {
                entries.removeLast(entries.count - SiloStore.historyLimit)
            }
        }
        history[key] = entries
        persistHistory()
    }

    /// Empties one Cellu's history. The pages themselves are untouched.
    func clearHistory(for silo: Silo) {
        guard history.removeValue(forKey: silo.id.uuidString) != nil else { return }
        persistHistory()
    }

    private func loadHistory() {
        guard let data = UserDefaults.standard.data(forKey: SiloStore.historyKey),
              let saved = try? JSONDecoder().decode([String: [HistoryEntry]].self, from: data) else { return }
        history = saved
    }

    /// Saves every list except the memory-only ones, which must not reach disk.
    private func persistHistory() {
        let ephemeral = Set(silos.filter(\.isEphemeral).map(\.id.uuidString))
        let saved = history.filter { !ephemeral.contains($0.key) }
        guard let data = try? JSONEncoder().encode(saved) else { return }
        UserDefaults.standard.set(data, forKey: SiloStore.historyKey)
    }

    // MARK: - Trustpilot

    /// Reads the public Trustpilot page for this Cellu's home domain, from this
    /// phone directly, and stores the answer as the Cellu's own Trustpilot
    /// block. The details form calls this after Save: the save is already done,
    /// the read runs apart from it, and the block shows the last read.
    func readTrustpilot(for silo: Silo) {
        let key = silo.id.uuidString
        guard !trustpilotReading.contains(key) else { return }
        let domain = TrustpilotParser.domain(from: silo.homeURL)
        guard !domain.isEmpty else {
            let details = TrustpilotDetails(state: .failed, domain: "",
                                            readAt: Date(),
                                            message: "This Cellu has no home page address to look up.")
            trustpilot[key] = details
            persistTrustpilot()
            CelluLedger.attachTrustpilot(details, to: silo.id)
            return
        }
        trustpilotReading.insert(key)
        TrustpilotReader.read(for: silo, proxy: proxy(for: silo)) { [weak self] details in
            guard let self else { return }
            self.trustpilotReading.remove(key)
            // A Cellu deleted while its read was out keeps nothing.
            guard self.silos.contains(where: { $0.id == silo.id }) else { return }
            // A retired or already-worn visitor ID is never kept (build #109).
            if details.state == .found, let visitorID = details.visitorId,
               self.visitorIDIsHeld(visitorID, excluding: silo.id) {
                self.retireIdentity(of: silo.id)
                let tries = self.trustpilotRetries[key, default: 0]
                if tries < 3, let fresh = self.giveNewIdentity(to: silo) {
                    self.trustpilotRetries[key] = tries + 1
                    self.readTrustpilot(for: fresh)
                    return
                }
                self.trustpilotRetries.removeValue(forKey: key)
                let failed = TrustpilotDetails(state: .failed, domain: details.domain,
                                               readAt: Date(),
                                               message: "The Trustpilot fingerprint repeated a visitor ID that is retired or already worn.")
                self.trustpilot[key] = failed
                self.persistTrustpilot()
                CelluLedger.attachTrustpilot(failed, to: silo.id)
                return
            }
            self.trustpilotRetries.removeValue(forKey: key)
            self.trustpilot[key] = details
            self.persistTrustpilot()
            // The Trustpilot block is saved with the Cellu's own details in
            // the permanent record, so it stays after the Cellu is gone.
            CelluLedger.attachTrustpilot(details, to: silo.id)
        }
    }

    /// True when the visitor ID is retired or another Cellu's block has it.
    private func visitorIDIsHeld(_ visitorID: String, excluding siloID: UUID) -> Bool {
        let id = visitorID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return false }
        if VisitorLedger.holds(visitorID: id, excluding: siloID) { return true }
        if CelluLedger.holds(trustpilotVisitorID: id, excluding: siloID) { return true }
        for (key, details) in trustpilot where key != siloID.uuidString {
            if details.visitorId == id { return true }
        }
        return false
    }

    /// Retires the Cellu's check rows and its Trustpilot block.
    private func retireIdentity(of siloID: UUID) {
        VisitorLedger.retire(siloID)
        let key = siloID.uuidString
        if let old = trustpilot[key], old.state == .found,
           let visitorID = old.visitorId, !visitorID.isEmpty {
            CelluLedger.retireTrustpilot(visitorID, for: siloID)
        }
        if trustpilot.removeValue(forKey: key) != nil { persistTrustpilot() }
        CelluLedger.clearTrustpilot(siloID)
    }

    /// Brings the permanent record up to date with this install: every Cellu on
    /// the shelf has a row with its own details, and every Trustpilot block is
    /// kept in that row. Rows of Cellus that are gone are left as they are.
    private func reconcileLedger() {
        for silo in silos {
            CelluLedger.record(silo)
        }
        for (key, details) in trustpilot {
            if let id = UUID(uuidString: key) {
                CelluLedger.attachTrustpilot(details, to: id)
            }
        }
    }

    /// Drops the Trustpilot blocks of Cellus that are no longer on the shelf.
    private func dropTrustpilot(keeping keep: Set<UUID>) {
        let before = trustpilot.count
        trustpilot = trustpilot.filter { key, _ in
            guard let id = UUID(uuidString: key) else { return false }
            return keep.contains(id)
        }
        if trustpilot.count != before { persistTrustpilot() }
    }

    private func loadTrustpilot() {
        guard let data = try? Data(contentsOf: trustpilotURL),
              let saved = try? JSONDecoder().decode([String: TrustpilotDetails].self, from: data) else { return }
        let live = Set(silos.map(\.id.uuidString))
        trustpilot = saved.filter { live.contains($0.key) }
    }

    /// Writes the Trustpilot blocks in their own file, apart from silos.json.
    /// Memory-only and link Cellus stay out, as they do from the shelf file.
    private func persistTrustpilot() {
        let live = Set(silos.filter { !$0.isTemporary && !$0.isEphemeral }.map(\.id.uuidString))
        let saved = trustpilot.filter { live.contains($0.key) }
        let url = trustpilotURL
        SiloStore.writeQueue.async {
            guard let data = try? JSONEncoder().encode(saved) else { return }
            try? data.write(to: url, options: [.atomic, .completeFileProtection])
        }
    }

    /// Writes the Trustpilot blocks before the app leaves the foreground.
    func flushTrustpilot() {
        let live = Set(silos.filter { !$0.isTemporary && !$0.isEphemeral }.map(\.id.uuidString))
        let saved = trustpilot.filter { live.contains($0.key) }
        guard let data = try? JSONEncoder().encode(saved) else { return }
        let url = trustpilotURL
        SiloStore.writeQueue.sync {
            try? data.write(to: url, options: [.atomic, .completeFileProtection])
        }
        CelluLedger.flush()
    }

    /// Gives one Cellu a new identity: a phone no other Cellu wears when the
    /// pool has one, and a fresh canvas and audio pair whatever happens.
    ///
    /// The self-check ends with this: a reading that matches another Cellu is a
    /// repeat, and the only honest fix is to hand the Cellu another identity
    /// instead of leaving two books a site counts as one. The Cellu keeps its
    /// name, its colour, its cookies and its device number — only what a page
    /// reads changes.
    @discardableResult
    func giveNewIdentity(to silo: Silo) -> Silo? {
        guard let index = silos.firstIndex(where: { $0.id == silo.id }) else { return nil }
        // The old ID is not thrown away: it is retired, so a later Cellu that
        // lands on it is named a repeat instead of passing as new.
        VisitorLedger.retire(silo.id)
        var copy = silos[index]
        copy.userAgentIndex = nextUserAgentIndex(avoiding: copy.userAgentIndex)
        assignVariant(to: &copy)
        // A fresh slot is normally enough, but the record is asked as well: an
        // identity it has retired is never handed out again, so a new identity
        // that happened to match one is rolled again before it is saved.
        for _ in 0..<3 where !identityIsFree(copy) {
            assignVariant(to: &copy)
        }
        update(copy)
        return copy
    }

    func update(_ silo: Silo) {
        guard let index = silos.firstIndex(where: { $0.id == silo.id }) else { return }
        // Settings are baked into a web view when it is made, so a changed book
        // starts a fresh one; it still returns to the page it was on.
        sessions.discard(silo.id)
        var silo = silo
        // A Cellu never answers with the phone's own address (build #49).
        silo.disableWebRTC = true
        // Two Cellus never report the same browser (build #84): a phone picked
        // by hand that another Cellu already reports is replaced by a free one.
        let wornAgents = Set(silos.filter { $0.id != silo.id }.map { UserAgentPool.agent(at: $0.userAgentIndex) })
        let pastPhone = freshPhoneExists(excluding: silo.id)
            && CelluLedger.sharesPhone(index: silo.userAgentIndex, agent: silo.userAgent, excluding: silo.id)
        if wornAgents.contains(UserAgentPool.agent(at: silo.userAgentIndex)) || pastPhone {
            silo.userAgentIndex = nextUserAgentIndex(avoiding: silo.userAgentIndex)
            silo.userAgentChosen = false
            // The new phone is a new pair: take a free slot and record it as
            // used, so no later Cellu gets the same variant on it (build #85).
            assignVariant(to: &silo)
        }
        // A silo whose options no longer match Settings has its own copy and
        // stops following later changes; one saved back to the defaults starts
        // following them again.
        silo.usesFingerprintDefaults = fingerprintDefaults.matches(silo)
        silo.activeProxyIndex = min(max(silo.activeProxyIndex, 0), max(0, silo.proxyIDs.count - 1))
        // One book, one store. Turning memory only on or off moves the book to a
        // store of its own: the one it browsed in is not handed to another book,
        // and an identifier another book wears is never taken.
        let previous = silos[index]
        if silo.isEphemeral != previous.isEphemeral || silo.storageID != previous.storageID {
            let claimed = Set(silos.enumerated().filter { $0.offset != index }.map(\.element.storageID))
            if silo.isEphemeral || claimed.contains(silo.storageID) {
                silo.storageID = silo.isEphemeral ? SiloStore.freshIdentifier(avoiding: claimed)
                                                   : freshStore()
            }
        }
        // A phone picked by hand keeps its phone, but never at the price of an
        // identity: if that phone and this slot are an identity another Cellu
        // wears, or one the check record has retired, the slot moves instead
        // (build #48). Without this, choosing a phone in the editor could hand a
        // Cellu the very identity that was retired for being a repeat.
        if !silo.isEphemeral && !identityIsFree(silo) {
            rerollIdentity(of: &silo)
        }
        // A changed identity retires its old visitor IDs and Trustpilot block.
        if previous.variantID != silo.variantID || previous.userAgent != silo.userAgent {
            retireIdentity(of: silo.id)
        }
        silos[index] = silo
        persist()
        // The record follows the edit: the same row, with the Cellu's own
        // details as they are now and its Trustpilot block kept.
        CelluLedger.record(silo)
        // A Cellu that asks for its exit region is the reader's consent for the
        // one request that answers it, so saving that switch on grants the
        // app-wide permission the Links screen shows and asks straight away.
        if silo.matchesConnection, proxy(for: silo) == nil {
            if matchConnectionToProbe {
                detectDirectRegion()
            } else {
                setMatchConnectionToProbe(true)
            }
        }
    }

    /// An identifier nothing on the shelf wears.
    private static func freshIdentifier(avoiding claimed: Set<UUID>) -> UUID {
        var fresh = UUID()
        while claimed.contains(fresh) { fresh = UUID() }
        return fresh
    }

    func remove(_ silo: Silo) {
        silos.removeAll { $0.id == silo.id }
        persist()
        // The Cellu leaves the shelf, but its row in the permanent record stays
        // with its Trustpilot block, so no later Cellu repeats its details.
        CelluLedger.markRemoved(silo.id)
        forgetPage(for: silo)
        // The pages it had open go with it: a tab is a page that Cellu was on,
        // not something to hand on.
        BrowserTabs.forget(silo.id)
        history.removeValue(forKey: silo.id.uuidString)
        persistHistory()
        dropTrustpilot(keeping: Set(silos.map(\.id)))
        discardStore(of: silo)
    }

    func delete(at offsets: IndexSet) {
        let removed = offsets.compactMap { silos.indices.contains($0) ? silos[$0] : nil }
        silos = silos.enumerated().filter { !offsets.contains($0.offset) }.map { $0.element }
        persist()
        for silo in removed {
            forgetPage(for: silo)
            BrowserTabs.forget(silo.id)
            history.removeValue(forKey: silo.id.uuidString)
            CelluLedger.markRemoved(silo.id)
            discardStore(of: silo)
        }
        persistHistory()
        dropTrustpilot(keeping: Set(silos.map(\.id)))
    }

    /// Deletes every book at once, from Manage Storage. The shelf is left
    /// empty on purpose: every book's store is emptied and recycled for a
    /// future book. The Default Book is a blueprint, not a book, so it stays.
    func removeAll() {
        let removed = silos
        guard !removed.isEmpty else { return }
        silos.removeAll()
        lastOpenedID = nil
        UserDefaults.standard.removeObject(forKey: SiloStore.lastSiloKey)
        persist()
        for silo in removed {
            forgetPage(for: silo)
            history.removeValue(forKey: silo.id.uuidString)
            CelluLedger.markRemoved(silo.id)
            discardStore(of: silo)
        }
        persistHistory()
        dropTrustpilot(keeping: [])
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

    /// Proxies that can actually carry traffic: a proxy without a host would
    /// leave the silo with no connection at all.
    private var usableProxies: [ProxySettings] {
        proxies.filter(\.isUsable)
    }

    /// The proxies a silo can rotate between: the ones assigned to it that still
    /// exist. Configured servers are preferred, so a rotation does not drop the
    /// silo onto a half-filled proxy while real ones are available.
    private func rotationPool(for silo: Silo) -> [UUID] {
        let assigned = silo.proxyIDs.filter { id in proxies.contains { $0.id == id } }
        let usable = assigned.filter { id in usableProxies.contains { $0.id == id } }
        return usable.count > 1 ? usable : assigned
    }

    /// Whether this silo has another of its own proxies to rotate to.
    func canRotateProxy(for silo: Silo) -> Bool {
        rotationPool(for: silo).count > 1
    }

    /// Moves a silo on to the next proxy in its own list, so its exit country
    /// can change without opening the editor. `nil` when the silo has only one
    /// proxy of its own.
    @discardableResult
    func rotateProxy(for silo: Silo) -> ProxySettings? {
        let pool = rotationPool(for: silo)
        guard pool.count > 1,
              let index = silos.firstIndex(where: { $0.id == silo.id }) else { return nil }
        let position = pool.firstIndex { $0 == silos[index].activeProxyID } ?? -1
        let nextID = pool[(position + 1) % pool.count]
        guard let next = proxies.first(where: { $0.id == nextID }) else { return nil }
        silos[index].activeProxyIndex = max(0, silos[index].proxyIDs.firstIndex(of: nextID) ?? 0)
        persist()
        // A proxy is bound to the web view when it is made, so the next visit
        // builds one for the new exit country.
        sessions.discard(silo.id)
        return next
    }

    /// A copy of a silo, carrying its history and its settings, with a store of its own.
    ///
    /// The copy is a second Cellu, not a second window on the first one: it
    /// keeps the pages the original visited, and nothing a page can read. Its
    /// store starts empty, so it meets every site as a new visitor (build #49):
    /// copying the cookies and the cache made the copy the same visitor, with
    /// the same sign-in, from any address. It wears the app's fingerprint
    /// defaults, takes its own phone from the pool and its own canvas and audio
    /// pair, and has none of the original's proxies.
    ///
    /// The name, the colour, the search engine, the link and whether the book
    /// keeps nothing on disk come across as well.
    @discardableResult
    func duplicate(_ silo: Silo) -> Silo? {
        // A copy is a Cellu of its own, so it needs a free place on the shelf.
        guard !cellusFull else { return nil }
        var copy = Silo(name: "\(silo.name) copy",
                        colorHex: silo.colorHex,
                        homeURL: silo.homeURL)
        copy.searchEngine = silo.searchEngine
        copy.createdAt = Date()
        // A memory-only book stays memory-only: that is a privacy choice, not
        // something a page reads.
        copy.isEphemeral = silo.isEphemeral
        fingerprintDefaults.apply(to: &copy)
        copy.usesFingerprintDefaults = true
        copy.userAgentIndex = nextUserAgentIndex()
        copy.userAgentChosen = false
        assignVariant(to: &copy)
        claimDeviceNumber(for: &copy)
        // A stored book can take the empty shell of a deleted one; a memory-only
        // one gets a plain new identifier, since it keeps nothing on disk.
        copy.storageID = silo.isEphemeral ? UUID() : freshStore()
        silos.append(copy)
        persist()
        // The copy is a Cellu of its own: a new row in the permanent record,
        // with no Trustpilot block until its page is read.
        CelluLedger.record(copy)
        // The pages the original visited, newest first and under the copy's own
        // identifier. The two lists are separate from here on: a visit in one
        // book is not a visit in the other.
        let pages = history[silo.id.uuidString] ?? []
        if !pages.isEmpty {
            history[copy.id.uuidString] = pages
            persistHistory()
        }
        // The original's cookies and cache stay with the original (build #49).
        // Copying them made the copy one visitor with the original to every site
        // it was signed in to - the same session cookie, the same tracking
        // cookie - even from another address.
        return copy
    }

    func removeProxy(_ proxy: ProxySettings) {
        proxies.removeAll { $0.id == proxy.id }
        persistProxies()
        // A deleted proxy leaves every silo that had it, and a silo whose list
        // is now empty goes back to the device's own connection.
        for index in silos.indices where silos[index].proxyIDs.contains(proxy.id) {
            silos[index].proxyIDs.removeAll { $0 == proxy.id }
            silos[index].activeProxyIndex = min(silos[index].activeProxyIndex,
                                                max(0, silos[index].proxyIDs.count - 1))
            sessions.discard(silos[index].id)
        }
        persist()
    }

    // MARK: - Notes

    /// A new, empty note at the top of the list, already open for typing. A
    /// links note is read as links and saved from its editor.
    @discardableResult
    func addNote(kind: NoteKind = .note) -> Note {
        var note = Note()
        note.kind = kind
        notes.insert(note, at: 0)
        persistNotes()
        return note
    }

    /// Writes what the editor holds. A note is saved as it is typed, so
    /// opening it again can never show an older copy of the text.
    func updateNote(_ id: UUID, title: String? = nil, text: String? = nil) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        if let title = title { notes[index].title = title }
        if let text = text { notes[index].text = text }
        notes[index].updatedAt = Date()
        scheduleNotesSave()
    }

    func removeNote(_ note: Note) {
        notes.removeAll { $0.id == note.id }
        persistNotes()
    }

    /// Writes anything still waiting on the typing delay, for when the app
    /// leaves the foreground.
    func flushNotes() {
        notesSave?.cancel()
        notesSave = nil
        persistNotes(synchronously: true)
    }

    /// A book whose home page is `url`, so a link in a note opens inside Silo
    /// as a book of its own instead of leaving the app.
    func book(for url: URL) -> Silo {
        let host = NoteLink(url: url).host
        let name = host.isEmpty ? "Link" : String(host.prefix(16))
        // The Default Book is the blueprint: its options, its proxies and its
        // colour, with an identity of its own. A new store and a new phone are
        // what keep this book from sharing a cookie or an agent with any other.
        var draft = defaultBookTemplate
        draft.id = UUID()
        // A random store of its own, never one another book already wears; `add`
        // replaces it for a book that is kept, so two books never share.
        draft.storageID = SiloStore.freshIdentifier(avoiding: Set(silos.map(\.storageID)))
        draft.createdAt = Date()
        draft.name = name
        draft.homeURL = url.absoluteString
        draft.activeProxyIndex = 0
        // The Links setting decides whether this book survives the visit. A
        // temporary one is ephemeral as well, so its cookies never reach disk.
        draft.isTemporary = linksDeleteWhenClosed
        if draft.isTemporary { draft.isEphemeral = true }
        // The phone picked in the blueprint is kept where it is still free, so
        // a deliberate choice survives; a phone another book already reports is
        // replaced, because two books must never look like one browser. A model
        // pinned in Settings wins over the blueprint.
        if let pinned = pinnedPhoneIndex() {
            draft.userAgentIndex = pinned
            draft.userAgentChosen = true
        } else {
            let held = Set(silos.map(\.userAgentIndex))
            let past = CelluLedger.usedPhones()
            let chosen = defaultBookTemplate.userAgentIndex
            let chosenAgent = UserAgentPool.agent(at: chosen)
            let free = !held.contains(chosen) && !past.indices.contains(chosen)
                && !past.agents.contains(chosenAgent)
            draft.userAgentIndex = free ? chosen : nextUserAgentIndex()
        }
        // A fresh canvas and audio pair (build #89): the blueprint's slot is
        // its own and was already worn, so a link book takes one never used.
        assignVariant(to: &draft)
        add(draft)
        // The new book may have taken a recycled store, so it is read back
        // from the list rather than returned as the draft.
        return silos.last ?? draft
    }

    /// Ends a temporary link book: leaving it takes the book, its memory-only
    /// store and anything remembered about it with it.
    func endTemporaryBook(_ silo: Silo) {
        guard silo.isTemporary else { return }
        sessions.discard(silo.id)
        forgetPage(for: silo)
        discardStore(of: silo)
        silos.removeAll { $0.id == silo.id }
        persist()
        dropTrustpilot(keeping: Set(silos.map(\.id)))
    }

    private func scheduleNotesSave() {
        notesSave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.notesSave = nil
            self?.persistNotes()
        }
        notesSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func markOpened(_ silo: Silo) {
        // A temporary book is not somewhere a later link should land.
        guard !silo.isTemporary else { return }
        lastOpenedID = silo.id
        UserDefaults.standard.set(silo.id.uuidString, forKey: SiloStore.lastSiloKey)
    }

    /// Where an address typed on the home screen or a link handed to Silo by
    /// another app opens: the book last browsed, then any. The Default Book is a
    /// blueprint rather than a book, so there is nothing else to fall back to.
    var externalSilo: Silo? {
        if let id = lastOpenedID, let silo = silos.first(where: { $0.id == id }) {
            return silo
        }
        return silos.first
    }

    /// Saves the blueprint. Every link tapped in a note afterwards builds its
    /// book out of these options.
    func setDefaultBook(_ book: Silo) {
        // A blueprint is a set of options, not a history: a cookie file imported
        // in its editor stays out of the preferences and out of the account.
        let book = book.clearedImports
        defaultBookTemplate = book
        if let data = try? JSONEncoder().encode(book) {
            UserDefaults.standard.set(data, forKey: SiloStore.defaultBookKey)
        }
        notifySync()
    }

    /// The home page a new Cellu starts on: the link saved in Settings >
    /// Links (build #118). It is the same link a tapped note opens with the
    /// Default Book's options, so both ways of making a Cellu start alike.
    var defaultHomeURL: String {
        let saved = defaultBookTemplate.homeURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return saved.isEmpty ? "https://fingerprint.com/" : saved
    }

    /// Whether a tapped link builds a book that disappears when it is closed.
    func setLinksDeleteWhenClosed(_ value: Bool) {
        linksDeleteWhenClosed = value
        UserDefaults.standard.set(value, forKey: SiloStore.linksDeleteKey)
        notifySync()
    }

    /// The section the app opens on. It is remembered on this device only: the
    /// order the two sections are read in is a habit, not part of the account.
    func setHomeSection(_ section: HomeSection) {
        homeSection = section
        UserDefaults.standard.set(section.rawValue, forKey: SiloStore.homeSectionKey)
    }

    private static func loadDefaultBookTemplate() -> Silo {
        let fallback = Silo(name: "Default", colorHex: "#5E5CE6", homeURL: "https://fingerprint.com/")
        guard let data = UserDefaults.standard.data(forKey: SiloStore.defaultBookKey),
              var book = try? JSONDecoder().decode(Silo.self, from: data) else { return fallback }
        // Build #42 moved the default home page from Google to fingerprint.com.
        // A template saved by an earlier build still holds the old default, and
        // a link tapped in a note would open Google with no sign that the
        // default moved. The exact old default is replaced once; a page the
        // user typed into the editor is left alone.
        if !UserDefaults.standard.bool(forKey: SiloStore.homeDefaultKey) {
            if book.homeURL == "https://www.google.com" { book.homeURL = "https://fingerprint.com/" }
            UserDefaults.standard.set(true, forKey: SiloStore.homeDefaultKey)
        }
        return book
    }

    /// Changing an option here changes the browser for every silo that still
    /// uses these defaults. A silo whose own editor set different options keeps
    /// them.
    func setFingerprintDefaults(_ settings: FingerprintSettings) {
        fingerprintDefaults = settings
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: SiloStore.fingerprintKey)
        }
        var changed = false
        for index in silos.indices where silos[index].usesFingerprintDefaults {
            settings.apply(to: &silos[index])
            changed = true
        }
        if changed { persist() }
        notifySync()
    }

    private static func loadFingerprintDefaults() -> FingerprintSettings {
        guard let data = UserDefaults.standard.data(forKey: SiloStore.fingerprintKey),
              let settings = try? JSONDecoder().decode(FingerprintSettings.self, from: data) else {
            return FingerprintSettings()
        }
        return settings
    }

    func setDefaultSearchEngine(_ engine: SearchEngine) {
        defaultSearchEngine = engine
        UserDefaults.standard.set(engine.rawValue, forKey: SiloStore.engineKey)
        notifySync()
    }

    /// The proxy carrying this silo's traffic right now, which is the one
    /// Rotate Proxy moves between.
    func proxy(for silo: Silo) -> ProxySettings? {
        guard let id = silo.activeProxyID else { return nil }
        return proxies.first { $0.id == id }
    }

    /// Other Cellus that have this proxy assigned. A proxy chosen for one Cellu
    /// and left ticked on another puts two Cellus on one network, which a
    /// bot check such as AWS WAF scores as one visitor (build 93). Empty when
    /// only this Cellu uses it.
    func proxySharers(of proxyID: UUID, excluding siloID: UUID? = nil) -> [Silo] {
        silos.filter {
            !$0.isTemporary && $0.id != siloID && $0.proxyIDs.contains(proxyID)
        }
    }

    /// One warning per proxy this Cellu has assigned that another Cellu also
    /// has, naming both. Empty when no proxy is shared. A direct Cellu is not
    /// named here: its shared exit is caught by the same-address warning on
    /// the check screens.
    func sharedProxyWarnings(for silo: Silo) -> [String] {
        var lines: [String] = []
        for id in silo.proxyIDs {
            let owners = proxySharers(of: id, excluding: silo.id)
            guard !owners.isEmpty else { continue }
            let name = proxies.first { $0.id == id }?.name ?? "A proxy"
            let names = owners.map(\.name).joined(separator: ", ")
            lines.append("\(name) is also assigned to \(names). Two Cellus on one proxy leave from one network, and a site can score them as one visitor.")
        }
        return lines
    }

    /// The same warning for the proxy carrying this Cellu's traffic right now,
    /// or nil when that proxy is this Cellu's alone (build 93).
    func sharedActiveProxyWarning(for silo: Silo) -> String? {
        guard let id = silo.activeProxyID else { return nil }
        let owners = proxySharers(of: id, excluding: silo.id)
        guard !owners.isEmpty else { return nil }
        let name = proxies.first { $0.id == id }?.name ?? "This proxy"
        let names = owners.map(\.name).joined(separator: ", ")
        return "\(name) is also assigned to \(names). Two Cellus on one proxy leave from one network, and a site can score them as one visitor."
    }

    /// Language the silo types in. Taken from the same persona browsing uses, so
    /// the keyboard can never disagree with the language pages receive: the
    /// proxy's exit region, or this device's own connection's exit region.
    func keyboardLanguageCode(for silo: Silo) -> String? {
        let locale = silo.matched(to: proxy(for: silo), directRegion: directRegion).localeIdentifier
        return locale.split(separator: "_").first.map(String.init)
    }

    /// Turns the automatic connection probe on or off. Turning it on detects
    /// at once rather than waiting for the next launch.
    func setMatchConnectionToProbe(_ on: Bool) {
        guard on != matchConnectionToProbe else { return }
        matchConnectionToProbe = on
        UserDefaults.standard.set(on, forKey: SiloStore.matchConnectionKey)
        if on { detectDirectRegion() }
    }

    /// Refreshes where the device's own connection exits. The answer is trusted
    /// for an hour on a plain connection; while the phone has a tunnel or a
    /// system proxy it is trusted for one minute only, because the reader can
    /// move a VPN to another country without its interface name changing
    /// (builds #74, #76, #77). A changed tunnel, a saved region whose tunnel
    /// state no longer matches the phone, or a changed network path makes the
    /// saved answer describe a connection the phone no longer has, so it is
    /// asked again at once (builds #74, #76, #77). A search the reader did not
    /// ask for never runs while a Cellu is on screen, and runs only once in a
    /// launch (build 95); `required` is the page waiting for its first exit,
    /// and `force` is a person asking. A stale region is better than delaying
    /// the first page load.
    func detectDirectRegion(force: Bool = false, required: Bool = false,
                            completion: ((ProxyProbeError?) -> Void)? = nil) {
        // An automatic search never starts while a Cellu is on screen, and only
        // the first one in a launch is made (build 95).
        if !force, !required {
            guard !isInsideCellu, !directExitSearched else {
                completion?(nil)
                return
            }
        }
        // The phone's own tunnel state costs nothing to read and changes when the
        // reader turns a VPN on or off, so it is refreshed on every call, before
        // the early returns below.
        let tunnel = PhoneTunnel.detect()
        let tunnelChanged = tunnel != phoneTunnel
        if tunnelChanged { phoneTunnel = tunnel }
        let savedTunnel = UserDefaults.standard.string(forKey: SiloStore.directRegionTunnelKey)
        let tunnelMoved = savedTunnel != tunnel.signature
        let pathChanged = pathMoved
        pathMoved = false
        let last = UserDefaults.standard.object(forKey: SiloStore.directRegionCheckedKey) as? Date
        let trustWindow: TimeInterval = tunnel.isActive ? 60 : 3600
        // A tunnel that came on or went away, a saved region whose tunnel state
        // no longer matches the phone, or a network path that changed makes the
        // last answer describe a connection the phone may no longer have, so the
        // wait is skipped (builds #74, #76, #77).
        if !force, !required, !tunnelChanged, !tunnelMoved, !pathChanged,
           directRegion != nil, let last,
           Date().timeIntervalSince(last) < trustWindow {
            completion?(nil)
            return
        }
        // Only the automatic probe is filtered: a person asking from a Cellu's
        // editor or from Settings gets an answer whichever books exist.
        if !force, needsDirectRegion == false {
            completion?(nil)
            return
        }
        // The automatic probe is one request from the phone's own connection to
        // this account's own server, so it happens only while the reader has
        // left the switch on. Asking for one (Detect now, Try again) is the
        // reader asking.
        if !force, !matchConnectionToProbe {
            completion?(nil)
            return
        }
        // This launch's one automatic search is now used.
        if !force, !required { directExitSearched = true }
        guard !exitProbeRunning else {
            if let completion { directProbeWaiters.append(completion) }
            return
        }
        exitProbeRunning = true
        ProxyProbe.detectDirect { [weak self] result in
            guard let self else { return }
            DispatchQueue.main.async {
                self.exitProbeRunning = false
                var outcome: ProxyProbeError? = nil
                switch result {
                case .success(let region):
                    self.recordDirectRegion(region, tunnel: tunnel.signature)
                case .failure(let error):
                    if tunnelChanged || tunnelMoved || pathChanged {
                        // The country Cellu held was the exit of a tunnel that has
                        // gone, or of the connection a tunnel or a new network path
                        // now replaces, so it goes too instead of outliving what
                        // answered it. While a Cellu is on screen it goes when the
                        // reader leaves the Cellu (build 95).
                        if self.directRegion != nil, self.isInsideCellu {
                            self.pendingDirectClear = true
                            self.pendingDirectRegion = nil
                            self.pendingDirectTunnel = nil
                        } else {
                            self.clearDirectRegion()
                        }
                    }
                    outcome = error
                }
                let waiters = self.directProbeWaiters
                self.directProbeWaiters.removeAll()
                for waiter in waiters { waiter(outcome) }
            }
        }
    }

    /// True while a Cellu's browser screen is on screen.
    var isInsideCellu: Bool { cellusOnScreen > 0 }

    /// Called when a Cellu's browser screen opens. No automatic exit-region
    /// search runs while a Cellu is on screen (build 95).
    func enterCellu() {
        cellusOnScreen += 1
    }

    /// Called when a Cellu's browser screen closes. An exit answer saved while
    /// it was open is applied here, so the open page was never rebuilt under
    /// the reader (build 95).
    func leaveCellu() {
        cellusOnScreen = max(0, cellusOnScreen - 1)
        guard cellusOnScreen == 0 else { return }
        if let region = pendingDirectRegion {
            let tunnel = pendingDirectTunnel ?? PhoneTunnel.detect().signature
            pendingDirectRegion = nil
            pendingDirectTunnel = nil
            pendingDirectClear = false
            applyDirectRegion(region, tunnelSignature: tunnel)
        } else if pendingDirectClear {
            pendingDirectClear = false
            clearDirectRegion()
        }
    }

    /// Saves a direct exit answer. When a Cellu is already on screen and the
    /// country moved, the answer is saved now and applied when the Cellu closes,
    /// so the page the reader is using is not rebuilt (build 95).
    private func recordDirectRegion(_ region: ProxyRegion, tunnel: String) {
        if directRegion != nil, directRegion != region, isInsideCellu {
            pendingDirectRegion = region
            pendingDirectTunnel = tunnel
            pendingDirectClear = false
            if let data = try? JSONEncoder().encode(region) {
                UserDefaults.standard.set(data, forKey: SiloStore.directRegionKey)
            }
            UserDefaults.standard.set(Date(), forKey: SiloStore.directRegionCheckedKey)
            UserDefaults.standard.set(tunnel, forKey: SiloStore.directRegionTunnelKey)
            return
        }
        applyDirectRegion(region, tunnelSignature: tunnel)
    }

    /// Puts a direct exit answer into the store and rebuilds the direct books
    /// when the country moved.
    private func applyDirectRegion(_ region: ProxyRegion, tunnelSignature: String) {
        let old = directRegion
        directRegion = region
        if let data = try? JSONEncoder().encode(region) {
            UserDefaults.standard.set(data, forKey: SiloStore.directRegionKey)
        }
        UserDefaults.standard.set(Date(), forKey: SiloStore.directRegionCheckedKey)
        // The tunnel state goes with the region, so a VPN that came on while
        // Cellu was not running is noticed at the next launch and the old
        // region is not trusted (build #77).
        UserDefaults.standard.set(tunnelSignature, forKey: SiloStore.directRegionTunnelKey)
        // The country moved: the books on the phone's own connection get a
        // fresh view, so the open page is built again with the exit's own
        // clock (build #76).
        if old != region { refreshDirectSilos() }
    }

    /// Drops the direct exit answer when the connection it described is gone.
    private func clearDirectRegion() {
        directRegion = nil
        UserDefaults.standard.removeObject(forKey: SiloStore.directRegionKey)
        UserDefaults.standard.removeObject(forKey: SiloStore.directRegionCheckedKey)
        UserDefaults.standard.removeObject(forKey: SiloStore.directRegionTunnelKey)
        refreshDirectSilos()
    }

    /// Asks a proxy where it exits, and saves the answer. Called as a page
    /// opens through that proxy (build #74). A proxy that has never answered is
    /// asked at once; one that answered before is asked again once its answer
    /// is old, because a rotating exit moves to another country and the saved
    /// region would keep the old clock for good (build #76). The answer goes to
    /// the proxy list, and the books using that proxy get a fresh view, so the
    /// page is rebuilt with the exit's own clock. `completion` is called when
    /// the probe settles, so a page can wait for it before its first load.
    func detectRegion(for proxyID: UUID, force: Bool = false, required: Bool = false,
                      completion: (() -> Void)? = nil) {
        guard let index = proxies.firstIndex(where: { $0.id == proxyID }) else {
            completion?()
            return
        }
        let proxy = proxies[index]
        // No automatic exit search runs while a Cellu is on screen (build 95).
        if !force, !required, isInsideCellu {
            completion?()
            return
        }
        // A proxy asked within the trust window is not asked again: the page
        // opens on the saved answer. A failing probe still records when it was
        // tried, so it is not sent on every page open.
        if !force, !required, let last = proxy.lastProbed ?? proxy.lastChecked,
           Date().timeIntervalSince(last) < SiloStore.proxyTrustWindow {
            completion?()
            return
        }
        if let completion { proxyProbeWaiters[proxyID, default: []].append(completion) }
        guard !proxyProbes.contains(proxyID) else { return }
        proxyProbes.insert(proxyID)
        ProxyProbe.detect(proxy) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.proxyProbes.remove(proxyID)
                let waiters = self.proxyProbeWaiters.removeValue(forKey: proxyID) ?? []
                if let at = self.proxies.firstIndex(where: { $0.id == proxyID }) {
                    self.proxies[at].lastProbed = Date()
                    switch result {
                    case .success(let region):
                        let old = self.proxies[at].region
                        self.proxies[at].region = region
                        self.proxies[at].lastChecked = Date()
                        self.persistProxies()
                        if old != region { self.refreshSilosUsing(self.proxies[at]) }
                    case .failure:
                        self.persistProxies()
                    }
                }
                for waiter in waiters { waiter() }
            }
        }
    }

    /// Saves an exit address a check measured when the clock or the language a
    /// page read did not belong to it. A proxy whose exit moved takes its new
    /// region; a Cellu on the phone's own connection takes a new direct region.
    /// Both then get a fresh view, so the open page is built again with the
    /// exit's own clock (build #76).
    func adoptMeasuredExit(_ region: ProxyRegion, for silo: Silo) {
        if let id = silo.activeProxyID, let at = proxies.firstIndex(where: { $0.id == id }) {
            let old = proxies[at].region
            proxies[at].region = region
            proxies[at].lastChecked = Date()
            proxies[at].lastProbed = Date()
            persistProxies()
            if old != region { refreshSilosUsing(proxies[at]) }
            return
        }
        let tunnel = PhoneTunnel.detect()
        phoneTunnel = tunnel
        UserDefaults.standard.set(tunnel.signature, forKey: SiloStore.directRegionTunnelKey)
        guard directRegion != region else { return }
        directRegion = region
        if let data = try? JSONEncoder().encode(region) {
            UserDefaults.standard.set(data, forKey: SiloStore.directRegionKey)
        }
        UserDefaults.standard.set(Date(), forKey: SiloStore.directRegionCheckedKey)
        refreshDirectSilos()
    }

    /// A book that browses on the phone's own connection gets a fresh view when
    /// that connection's exit moves, so a page on screen is built again with
    /// the exit's own clock (build #76).
    private func refreshDirectSilos() {
        for silo in silos where proxy(for: silo) == nil && !silo.isTemporary && silo.matchesConnection {
            sessions.discard(silo.id)
        }
    }

    /// Rebinding a silo to a changed proxy: the browsing model resolves the
    /// persona at load time, so the stored silo only needs the link.
    private func refreshSilosUsing(_ proxy: ProxySettings) {
        guard silos.contains(where: { $0.proxyIDs.contains(proxy.id) }) else { return }
        // The connection is part of the web view, so each book using this proxy
        // gets a fresh one on its next visit.
        for silo in silos where silo.proxyIDs.contains(proxy.id) {
            sessions.discard(silo.id)
        }
        persist()
    }

    // MARK: - WebKit storage

    /// The store one Cellu browses in.
    ///
    /// This is also the process boundary. WebKit gives web views that share a
    /// data store the same network and content processes, and keeps web views
    /// with different stores apart, so one Cellu per store is one Cellu per
    /// process set. That is why the object is cached and handed back rather than
    /// built again: a second `WKWebsiteDataStore(forIdentifier:)` for the same
    /// identifier is a different store as far as WebKit is concerned, so it
    /// would split the processes while still pointing at the same files.
    ///
    /// `WKProcessPool` is deliberately not used for this. It has been deprecated
    /// since iOS 15 and creating instances of it no longer has any effect, so a
    /// pool per Cellu would look like isolation and give none.
    func dataStore(for silo: Silo) -> WKWebsiteDataStore {
        let silo = claimingStore(guarded: silo)
        if silo.isEphemeral {
            let store: WKWebsiteDataStore
            if let existing = ephemeralStores[silo.id] {
                store = existing
            } else {
                store = WKWebsiteDataStore.nonPersistent()
                ephemeralStores[silo.id] = store
            }
            ProxyConfigurator.apply(proxy(for: silo), to: store)
            return store
        }
        let store: WKWebsiteDataStore
        if let existing = dataStores[silo.storageID] {
            store = existing
        } else {
            store = WKWebsiteDataStore(forIdentifier: silo.storageID)
            dataStores[silo.storageID] = store
            // Tracked so a store nothing has opened in a long time can be let
            // go: WebKit keeps what is on disk without the object in memory.
            storeTouched[silo.storageID] = Date()
            if storeTouched.count > 6 {
                releaseColdStores(keeping: silo.storageID)
            }
            // A recycled store is wiped before anything can use it. This is
            // asked here, at the moment the object is made, so no path that
            // reaches a pending store can skip the wipe.
            wipeIfPending(store, identifier: silo.storageID)
        }
        ProxyConfigurator.apply(proxy(for: silo), to: store)
        return store
    }

    /// The one place a store is matched to a book.
    ///
    /// A book that is on screen browses in the store it opened with, whatever
    /// the editor or an incoming shelf has done to it since: it is never handed
    /// another book's store. Every other book is on the shelf's terms, and a
    /// copy that lags behind the shelf — a route made before an edit — is
    /// replaced by what the shelf holds, because the store the book has left
    /// belongs to no one now and must not be picked up again.
    private func claimingStore(guarded silo: Silo) -> Silo {
        if openBookIDs.contains(silo.id) {
            var claimed = silo
            claimed.storageID = pinnedStores[silo.id] ?? silo.storageID
            return claimed
        }
        if let current = silos.first(where: { $0.id == silo.id }) {
            return current
        }
        return silo
    }

    /// Runs `completion` when the book's store is safe for its first page: it
    /// exists, and a store recycled from a deleted book has finished being wiped.
    /// Loading before that wipe ends would let the new book arrive carrying the
    /// old one's cookies.
    func whenStoreReady(for silo: Silo, completion: @escaping () -> Void) {
        let silo = claimingStore(guarded: silo)
        _ = dataStore(for: silo)
        guard wiping.contains(silo.storageID) else {
            completion()
            return
        }
        readyWaits[silo.storageID, default: []].append(completion)
    }

    func clearData(for silo: Silo) {
        clearAllData(for: silo) {}
    }

    /// Lets go of cached store objects for books that are still on the shelf,
    /// keeping the one just asked for and the four most recently used. A
    /// released store is made again by the next visit and opens on the same
    /// files, so nothing is lost; holding every store alive kept a small amount
    /// of state per book for the whole session.
    private func releaseColdStores(keeping identifier: UUID) {
        let open = liveStoreIDs
        let candidates = storeTouched
            .filter { $0.key != identifier && !open.contains($0.key) }
            .sorted { $0.value < $1.value }
        for (id, _) in candidates.dropLast(4) {
            // A store being wiped, or waited on, is never dropped halfway
            // through: the wipe itself belongs to the object.
            guard !wiping.contains(id), readyWaits[id] == nil else { continue }
            dataStores.removeValue(forKey: id)
            storeTouched.removeValue(forKey: id)
        }
    }

    /// Store identifiers with a live web view, so releasing a store never
    /// strands a page that is on screen. The open sessions are read from the
    /// set of open books rather than the books themselves: `sessions` is a lazy
    /// property that hands itself this store, and a release that asked it
    /// during the store's own initialisation would build it before `init` was
    /// done.
    private var liveStoreIDs: Set<UUID> {
        let open = openBookIDs
        return Set(silos.filter { open.contains($0.id) }.map(\.storageID))
    }

    /// The books with a live web view, published by `BrowserSessions` as they
    /// open and close so nothing here needs to reach for it.
    private(set) var openBookIDs: Set<UUID> = []

    /// How many of a book's views are live. A book can have five, one per tab,
    /// so the book stays open until the last of them is finished — a store that
    /// was let go while a tab still showed would lose that tab's page.
    private var openCounts: [UUID: Int] = [:]

    /// Marks a book as having a live web view, called by `BrowserSessions`.
    func openBook(_ id: UUID) {
        openCounts[id, default: 0] += 1
        openBookIDs.insert(id)
    }

    /// Marks one of a book's web views as finished, called by `BrowserSessions`.
    func closeBook(_ id: UUID) {
        let left = max(0, (openCounts[id] ?? 1) - 1)
        if left == 0 {
            openCounts[id] = nil
            openBookIDs.remove(id)
        } else {
            openCounts[id] = left
        }
    }

    /// Pins a running book to the store it opened with for the rest of its
    /// visit, so an edit that changes its identifier (memory only, on or off)
    /// leaves the page in the store it is already reading from. The session is
    /// replaced on the next visit, which opens on the new identifier.
    func pinStore(_ identifier: UUID, for id: UUID) {
        pinnedStores[id] = identifier
    }

    /// The store a running book is in right now, or nothing when it has no
    /// session.
    func openStore(for id: UUID) -> UUID? {
        pinnedStores[id]
    }

    /// The store each running book opened with.
    private var pinnedStores: [UUID: UUID] = [:]

    /// The stores whose objects are cached right now, for the one launch pass
    /// that reconciles them with what WebKit has on disk.
    var cachedStoreIDs: Set<UUID> { Set(dataStores.keys) }

    // MARK: - Storage

    /// Byte counts shown by the Storage screen. WebKit has no public API for the
    /// size of a data store before iOS 26, so this measures the folders WebKit
    /// keeps for the silo's identifier inside the app's Library: site data under
    /// `Library/WebKit` and on-disk caches under `Library/Caches`. Ephemeral
    /// silos keep nothing on disk and always report zero.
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
        var bytes: Int64 = 0
        for root in entries(named: identifier, inSubdirectory: "WebKit")
                    + entries(named: identifier, inSubdirectory: "Caches") {
            bytes += size(of: root)
        }
        return bytes
    }

    private static func libraryDirectory() -> URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
    }

    /// Every folder or file WebKit keeps for one store identifier under a
    /// Library subdirectory, such as `Library/WebKit` or `Library/Caches`.
    private static func entries(named identifier: UUID, inSubdirectory name: String) -> [URL] {
        let manager = FileManager.default
        guard let library = libraryDirectory() else { return [] }
        let root = library.appendingPathComponent(name, isDirectory: true)
        let target = identifier.uuidString.lowercased()
        var matches: [URL] = []
        guard let walker = manager.enumerator(at: root,
                                              includingPropertiesForKeys: [.isDirectoryKey],
                                              options: [.skipsHiddenFiles]) else { return [] }
        for case let url as URL in walker {
            if url.lastPathComponent.lowercased() == target {
                matches.append(url)
                walker.skipDescendants()
            }
        }
        return matches
    }

    private static func size(of root: URL) -> Int64 {
        let manager = FileManager.default
        let isDirectory = (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        guard isDirectory else {
            let values = try? root.resourceValues(forKeys: [.fileSizeKey])
            return Int64(values?.fileSize ?? 0)
        }
        var bytes: Int64 = 0
        guard let walker = manager.enumerator(at: root,
                                              includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                              options: [.skipsHiddenFiles]) else { return 0 }
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            if values?.isRegularFile == true, let size = values?.fileSize {
                bytes += Int64(size)
            }
        }
        return bytes
    }

    /// Clears cached files and caches but keeps cookies, localStorage and other
    /// site data, so sessions stay signed in.
    ///
    /// The book's session ends first, exactly as clearing all its data does. A
    /// page that is still open keeps writing its cache into
    /// `Library/Caches/<id>` while WebKit empties the store, and the folder is
    /// removed below once the store is empty — so nothing may still be writing
    /// in it. Cookies and site storage stay: the book is still signed in.
    func clearCache(for silo: Silo, completion: @escaping () -> Void) {
        guard !silo.isEphemeral else {
            DispatchQueue.main.async { completion() }
            return
        }
        sessions.discard(silo.id)
        let store = dataStore(for: silo)
        let identifier = silo.storageID
        store.removeData(ofTypes: SiloStore.cacheTypes, modifiedSince: .distantPast) {
            // WebKit's own clearing can leave the store's cache folder on
            // disk, which the Storage screen measures. Only the cache is
            // touched here: cookies and site storage stay, which is the whole
            // point of clearing a cache. No session is left in this store, so
            // no page is mid-write.
            SiloStore.purgeStoreFiles(identifier, roots: ["Caches"]) {
                completion()
            }
        }
    }

    /// Removes everything a silo holds: cookies, cached files, localStorage,
    /// IndexedDB, databases and service workers. The silo keeps its store and
    /// simply starts empty, and it comes back on a new phone.
    ///
    /// Emptying a store does not always empty its cache folder, so that folder
    /// is removed as well: the Storage screen measures it, and a cleared book
    /// that still shows megabytes was never really cleared.
    ///
    /// The store's own folder is **not** removed. The book goes on browsing in
    /// this store, and WebKit writes a cookie into files it already holds open:
    /// deleting the folder under it leaves those writes in files with no name,
    /// which are gone when the app ends — a Cellu that behaves like a private
    /// window until the next launch builds a store again.
    ///
    /// This never deletes the store itself. WebKit's remove(forIdentifier:)
    /// invalidates a store that a web view may still be holding — the page on
    /// screen, a web view being torn down, or one the session cache released a
    /// moment ago — and the browser that goes on using an invalidated store
    /// crashes the app. Emptying a store that is handed back to the caller is
    /// safe while it is in use, and a store nobody needs again is emptied and
    /// kept for the next book instead of being deleted.
    func clearAllData(for silo: Silo, completion: @escaping () -> Void) {
        // Clearing data is the one thing that ends a session: this book starts
        // again at its home page with a new phone.
        forgetPage(for: silo)
        sessions.discard(silo.id)
        BrowserTabs.forget(silo.id)
        guard !silo.isEphemeral else {
            // A memory-only book keeps nothing on disk, but its localStorage,
            // session storage and IndexedDB live in the web content process its
            // store is part of, and throwing the store object away does not
            // clear them. The store is emptied here, before it is let go, so
            // the next page in this book cannot read what the cleared one
            // wrote.
            let store = ephemeralStores[silo.id]
            ephemeralCookies.removeValue(forKey: silo.id)
            guard let store else {
                DispatchQueue.main.async {
                    self.rotateUserAgent(for: silo)
                    completion()
                }
                return
            }
            // Its cookies are in the store's own cookie store as well as in the
            // mirror above, and `removeData` leaves the cookie store alone.
            store.httpCookieStore.getAllCookies { cookies in
                SiloStore.delete(cookies, from: store.httpCookieStore) {
                    store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                     modifiedSince: .distantPast) { [weak self] in
                        DispatchQueue.main.async {
                            guard let self else { return }
                            if let current = self.ephemeralStores[silo.id], current === store {
                                self.ephemeralStores.removeValue(forKey: silo.id)
                            }
                            self.rotateUserAgent(for: silo)
                            completion()
                        }
                    }
                }
            }
            return
        }
        // The store the book is actually browsing in, so the empty one is the
        // one the next page lands in.
        let store = dataStore(for: silo)
        let identifier = silo.storageID
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                         modifiedSince: .distantPast) {
            // WebKit removes the records, not always the cache folder: the
            // cache survives and the Storage screen counts it, so a cleared
            // book never looks cleared. The book's session is already gone, so
            // nothing is reading those files. Only the cache goes — the store's
            // own folder stays, because this book keeps browsing in this store
            // and a store whose folder is deleted writes into nothing.
            SiloStore.purgeStoreFiles(identifier, roots: ["Caches"]) {
                self.rotateUserAgent(for: silo)
                completion()
            }
        }
    }

    /// A book that is gone for good. Its store is emptied now and its identifier
    /// goes back into the pool, so a new book can start from an empty store
    /// without WebKit ever being asked to delete one.
    private func discardStore(of silo: Silo) {
        sessions.discard(silo.id)
        BrowserTabs.forget(silo.id)
        ephemeralStores.removeValue(forKey: silo.id)
        ephemeralCookies.removeValue(forKey: silo.id)
        guard !silo.isEphemeral else { return }
        let identifier = silo.storageID
        // One book, one store: an identifier another book wears is that book's
        // store, and a deleted book may be the copy `apply` is diffing against
        // while the live book is open under the same identifier.
        guard !storeIsOwned(identifier) else { return }
        SiloStore.rememberPurge(identifier)
        if let store = dataStores.removeValue(forKey: identifier) {
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                             modifiedSince: .distantPast) {
                self.purgeDeletedStore(identifier)
            }
        } else {
            purgeDeletedStore(identifier)
        }
        recycle(identifier)
    }

    /// An empty store for a new book, or a fresh identifier when none is
    /// waiting. The emptiest is handed out first: a store this book has never
    /// worn, so a new Cellu starts on the one nothing has been near since it
    /// was wiped, not on whichever happened to be at the end of the list.
    ///
    /// Every handout is written down as a pending wipe before it is returned,
    /// so no path — an add, a link book, a hydrated shelf — can reach the store
    /// without the wipe that runs before its first page.
    private func freshStore() -> UUID {
        // A new book never takes the identifier of a deleted one (build #49).
        // The wipe that guarded the hand-out only asked WebKit to remove the
        // data, and a page of the deleted book could still write a cookie after
        // that, so a new Cellu could open on the old one's sign-in. The empty
        // shell bought nothing that a fresh identifier does not: WebKit's
        // remove(forIdentifier:) is what crashes, never a new identifier.
        UUID()
    }

    private func recycle(_ identifier: UUID) {
        // A deleted book's identifier is purged, never kept for a new book
        // (build #49). Keeping it bought a flat store count and cost the one
        // thing a Cellu promises: its own cookies.
        guard !silos.contains(where: { $0.storageID == identifier }) else { return }
        SiloStore.rememberPurge(identifier)
    }

    /// Wipes a store a book is wearing for the first time. Runs on the way to
    /// the first page load, never during `init`, so a launch has no WebKit work
    /// in it at all.
    private func wipeIfPending(_ store: WKWebsiteDataStore, identifier: UUID) {
        guard pendingWipes.contains(identifier) else { return }
        pendingWipes.remove(identifier)
        SiloStore.persistPendingWipes(pendingWipes)
        // The wipe is waited for, not fire-and-forget: the first page of the book
        // wearing this store has to be loaded after it, or that page goes out
        // with the cookies of the book the store came from.
        wiping.insert(identifier)
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                         modifiedSince: .distantPast) { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.wiping.remove(identifier)
                for work in self.readyWaits.removeValue(forKey: identifier) ?? [] {
                    work()
                }
            }
        }
    }

    private static func loadRecycledStores() -> [UUID] {
        let stored = UserDefaults.standard.array(forKey: SiloStore.recycledStoresKey) as? [String] ?? []
        let legacy = UserDefaults.standard.array(forKey: SiloStore.legacyOrphanedStoresKey) as? [String] ?? []
        UserDefaults.standard.removeObject(forKey: SiloStore.legacyOrphanedStoresKey)
        return (stored + legacy).compactMap(UUID.init(uuidString:))
    }

    private static func loadPendingWipes() -> Set<UUID> {
        Set((UserDefaults.standard.array(forKey: SiloStore.pendingWipesKey) as? [String] ?? [])
            .compactMap(UUID.init(uuidString:)))
    }

    private static func persistPendingWipes(_ identifiers: Set<UUID>) {
        UserDefaults.standard.set(identifiers.map(\.uuidString), forKey: SiloStore.pendingWipesKey)
    }

    /// Deletes the folders WebKit keeps for one store, off the main thread and
    /// finishing on it. Callers only get here after WebKit has finished
    /// emptying that store, so nothing is mid-write, and the paths come from the
    /// same measurement the Storage screen uses: what disappears is exactly what
    /// was being counted.
    private static func purgeStoreFiles(_ identifier: UUID,
                                        roots: [String],
                                        completion: @escaping () -> Void) {
        DispatchQueue.global(qos: .utility).async {
            deleteStoreFiles(identifier: identifier, roots: roots)
            DispatchQueue.main.async { completion() }
        }
    }

    private static func deleteStoreFiles(identifier: UUID, roots: [String]) {
        let manager = FileManager.default
        for root in roots {
            for url in entries(named: identifier, inSubdirectory: root) {
                try? manager.removeItem(at: url)
            }
        }
    }

    /// A deleted book's folder, looked at again at the next launch: its store
    /// was emptied while a web view was still letting go, which can leave files
    /// behind. Only books that are gone are remembered, so a book that was just
    /// cleared keeps everything it collects afterwards.
    private static func rememberPurge(_ identifier: UUID) {
        var identifiers = loadPurges()
        guard !identifiers.contains(identifier) else { return }
        identifiers.append(identifier)
        persistPurges(Array(identifiers.suffix(64)))
    }

    private static func loadPurges() -> [UUID] {
        (UserDefaults.standard.array(forKey: SiloStore.purgeKey) as? [String] ?? [])
            .compactMap(UUID.init(uuidString:))
    }

    private static func persistPurges(_ identifiers: [UUID]) {
        UserDefaults.standard.set(identifiers.map(\.uuidString), forKey: SiloStore.purgeKey)
    }

    /// Deletes a deleted book's folders now and keeps trying until they are
    /// gone.
    ///
    /// WebKit lets go of a store asynchronously: the web view that was using it
    /// can still hold a file open when the delete runs, and a single pass is
    /// how a deleted book's cookies used to sit on disk until the next launch.
    /// Each pass is repeated, and the identifier comes off the purge list as
    /// soon as its folders are gone, so the next launch has nothing left to
    /// finish. If the retries run out, it stays on that list and
    /// `sweepClearedStores` closes the job then.
    private func purgeDeletedStore(_ identifier: UUID) {
        DispatchQueue.global(qos: .utility).async {
            let manager = FileManager.default
            let roots = ["WebKit", "Caches"]
            for attempt in 0..<6 {
                // A book can take this identifier back while the retries run —
                // a shelf pulled from the account, or a file restored from a
                // backup — and deleting it then takes a live book's cookies
                // and files with it, so ownership is asked again each pass.
                guard !self.storeIsOwned(identifier) else { return }
                var remaining = 0
                for root in roots {
                    for url in SiloStore.entries(named: identifier, inSubdirectory: root) {
                        do {
                            try manager.removeItem(at: url)
                        } catch {
                            remaining += 1
                        }
                    }
                }
                guard remaining > 0 else {
                    SiloStore.forgetPurge(identifier)
                    return
                }
                // A third of a second, then longer: long enough for the web
                // view being torn down to close what it still holds.
                Thread.sleep(forTimeInterval: attempt == 0 ? 0.3 : 0.7)
            }
        }
    }

    /// Whether a book on the shelf wears this store right now. Asked on the main
    /// thread, because the delete that asks runs off it.
    private func storeIsOwned(_ identifier: UUID) -> Bool {
        let check = { self.silos.contains { $0.storageID == identifier } }
        return Thread.isMainThread ? check() : DispatchQueue.main.sync(execute: check)
    }

    /// Drops a book off the purge list once its folders are really gone, so the
    /// next launch does not look for them again.
    private static func forgetPurge(_ identifier: UUID) {
        var identifiers = loadPurges()
        guard let index = identifiers.firstIndex(of: identifier) else { return }
        identifiers.remove(at: index)
        persistPurges(identifiers)
    }

    // MARK: - After the first frame

    /// Work that needs WebKit, run once the shelf is on screen instead of from
    /// `init`. A launch that died before this ran twice in a row is a launch
    /// this work is stopping, so it is dropped and the app is allowed to open:
    /// a browser that will not start is worse than one that has not learned
    /// where its connection exits.
    func startPostLaunchWork() {
        guard !postLaunchStarted else { return }
        postLaunchStarted = true
        // A cookie file holding live sign-ins that outlived the share sheet —
        // the app was killed while it was up — is swept here as well as on the
        // shelf, because Settings can be opened without a shelf ever appearing.
        SiloStore.removeExportFiles()
        // Before the browser has made a web view, and so before any store is
        // in use, the folders a deleted book left behind can be removed.
        //
        // Nothing here asks WebKit to list its stores. `fetchAllDataStoreIdentifiers`
        // was called at this point once, to find identifiers an older build had
        // orphaned, and it ended the app on launch: WebKit dispatched its answer
        // onto a run loop that was already gone (build 22.0, crash
        // A0CEBC99-EFBF-4239-8DAB-C3C4A93AD5FF, thread
        // com.apple.WebKit.WebsiteDataStoreIO). The purge list and this sweep
        // already remove what a deleted book leaves behind, so the call is gone.
        sweepClearedStores()
        // Two launches that died before this ran mean this sensor is suspect,
        // so this launch leaves it alone (see `markLaunchHealthy`). The probe
        // costs a third-party request that no Cellu without a proxy needs, so
        // it only runs when a book actually matches its connection to it.
        let sensorIsSuspect = launchAttempts >= 2
        guard !sensorIsSuspect else {
            markLaunchHealthy()
            return
        }
        guard needsDirectRegion, matchConnectionToProbe else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.detectDirectRegion()
        }
        // The launch only counts as healthy once the probe has had its moment.
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            self?.markLaunchHealthy()
        }
        // The automatic probe is only for the launch window, which closes
        // after this; from then on a `detectDirectRegion` call is a person
        // asking from Settings.
    }

    /// Folders still on disk for books that no longer exist. An identifier a
    /// book owns now is dropped from the list instead of touched: only a book
    /// that is gone can lose its folder.
    private func sweepClearedStores() {
        var identifiers = SiloStore.loadPurges()
        guard !identifiers.isEmpty else { return }
        let owned = Set(silos.map(\.storageID))
        identifiers.removeAll { owned.contains($0) }
        guard !identifiers.isEmpty else {
            SiloStore.persistPurges([])
            return
        }
        DispatchQueue.global(qos: .utility).async {
            var remaining: [UUID] = []
            for identifier in identifiers {
                SiloStore.deleteStoreFiles(identifier: identifier, roots: ["WebKit", "Caches"])
                // A folder that survived the pass stays on the list, so the next
                // launch closes the job instead of forgetting about it.
                if !SiloStore.entries(named: identifier, inSubdirectory: "WebKit").isEmpty ||
                   !SiloStore.entries(named: identifier, inSubdirectory: "Caches").isEmpty {
                    remaining.append(identifier)
                }
            }
            DispatchQueue.main.async { SiloStore.persistPurges(remaining) }
        }
    }

    /// A cookie file an export wrote, once the share sheet has gone. It lives at
    /// the top level here so the launch pass can sweep it before a shelf has
    /// appeared — Settings opens with no shelf at all.
    ///
    /// It is in the temporary folder, which the system empties when it chooses;
    /// a file holding live sign-ins must not wait for that. Only Cellu's own
    /// export files are touched.
    static func removeExportFiles() {
        let folder = FileManager.default.temporaryDirectory
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names where name.hasSuffix(".\(CelluCookies.extensionName).json") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    private func markLaunchHealthy() {
        UserDefaults.standard.set(0, forKey: SiloStore.launchAttemptKey)
        UserDefaults.standard.set(false, forKey: SiloStore.regionProbeOffKey)
    }

    /// Whether any book uses the device's own connection to pick its locale,
    /// language or time zone. When none does, the exit-region probe (an
    /// ipwho.is/ipapi.co request naming this phone's real country) has nothing
    /// to feed and is not made at all.
    private var needsDirectRegion: Bool {
        silos.contains { !$0.isTemporary && proxy(for: $0) == nil && $0.matchesConnection }
    }

    private static let cacheTypes: Set<String> = [
        WKWebsiteDataTypeDiskCache,
        WKWebsiteDataTypeMemoryCache,
        WKWebsiteDataTypeOfflineWebApplicationCache,
        WKWebsiteDataTypeFetchCache,
        WKWebsiteDataTypeServiceWorkerRegistrations
    ]

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        silos = (try? JSONDecoder().decode([Silo].self, from: data)) ?? []
        // Silos saved by earlier builds have no follow flag. One that matches
        // the stored defaults keeps following them; one that differs already
        // had its own copy, so it keeps that.
        for index in silos.indices where silos[index].customFingerprintFlag == nil {
            silos[index].usesFingerprintDefaults = fingerprintDefaults.matches(silos[index])
        }
        var migrated = false
        // A file saved before these rules existed can hold half a device: the
        // agent on with the hardware off, or the hardware on with the agent
        // off. Both are the mismatch the rules exist to stop, so the agent
        // decides here and the rest follows it.
        for index in silos.indices {
            if silos[index].spoofUserAgent, !silos[index].hasEverySpoof {
                silos[index].spoofUserAgent = true
                migrated = true
            } else if !silos[index].spoofUserAgent, silos[index].hasActiveSpoof {
                silos[index].spoofUserAgent = false
                migrated = true
            }
        }
        // A silo saved when it could hold only one proxy keeps that proxy.
        for index in silos.indices where silos[index].proxyIDs.isEmpty {
            if let legacy = silos[index].proxyID {
                silos[index].proxyIDs = [legacy]
                migrated = true
            }
        }
        if migrated { persist() }
    }

    /// Files are written on their own queue, so saving never waits on the
    /// shelf redrawing. The queue is serial, so writes land in the order they
    /// were asked for and the newest copy is the one left on disk.
    private static let writeQueue = DispatchQueue(label: "org.iadvocacy.silo.writes",
                                                  qos: .utility)

    private func persist() {
        // A book made for one tapped link is never written to a file: it exists
        // for the length of its visit, and a copy left on disk is exactly the
        // trace that book promises not to leave.
        let silos = self.silos.filter { !$0.isTemporary && !$0.isEphemeral }
            .map { $0.clearedImports }
        let url = fileURL
        SiloStore.writeQueue.async {
            SiloStore.writeBooks(silos, to: url)
        }
        notifySync()
    }

    /// Writes the shelf before the app leaves the foreground, so a kill from
    /// the app switcher cannot land between an edit and its save.
    func flushBooks() {
        let silos = self.silos.filter { !$0.isTemporary && !$0.isEphemeral }
            .map { $0.clearedImports }
        let url = fileURL
        // Waiting on the queue also finishes any save already queued, in order,
        // so the file left behind is the newest shelf.
        SiloStore.writeQueue.sync {
            SiloStore.writeBooks(silos, to: url)
        }
    }

    private static func writeBooks(_ silos: [Silo], to url: URL) {
        guard let data = try? JSONEncoder().encode(silos) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    private func loadProxies() {
        guard let data = try? Data(contentsOf: proxiesURL) else { return }
        proxies = (try? JSONDecoder().decode([ProxySettings].self, from: data)) ?? []
    }

    /// Removes the built-in Mullvad relays from the saved list and from every
    /// Cellu that used one (build 83). They shipped with the app until build 82;
    /// the list is gone now, so any copy still saved here or pulled from the
    /// account is dropped, and a Cellu left with none goes back to the device's
    /// own connection.
    private func removeMullvadProxies() {
        let gone = Set(proxies.filter { SiloStore.isMullvad($0) }.map(\.id))
        guard !gone.isEmpty else { return }
        proxies.removeAll { gone.contains($0.id) }
        persistProxies()
        for index in silos.indices where silos[index].proxyIDs.contains(where: { gone.contains($0) }) {
            silos[index].proxyIDs.removeAll { gone.contains($0) }
            silos[index].activeProxyIndex = min(silos[index].activeProxyIndex,
                                                max(0, silos[index].proxyIDs.count - 1))
            sessions.discard(silos[index].id)
        }
        persist()
    }

    /// True for a built-in Mullvad relay: the provider tag it was saved with, or
    /// a host under the Mullvad relay domain.
    private static func isMullvad(_ proxy: ProxySettings) -> Bool {
        if proxy.provider?.uppercased() == "MULLVAD" { return true }
        return proxy.trimmedHost.lowercased().hasSuffix(".relays.mullvad.net")
    }

    private func persistProxies() {
        let proxies = self.proxies
        let url = proxiesURL
        SiloStore.writeQueue.async {
            guard let data = try? JSONEncoder().encode(proxies) else { return }
            // This is the only file that holds a password, so it is sealed while
            // the phone is locked as well. It is only written while the app is
            // open, which is always after the first unlock.
            try? data.write(to: url, options: [.atomic, .completeFileProtection])
        }
        notifySync()
    }

    private func loadNotes() {
        guard let data = try? Data(contentsOf: notesURL) else { return }
        notes = (try? JSONDecoder().decode([Note].self, from: data)) ?? []
    }

    private func persistNotes(synchronously: Bool = false) {
        let notes = self.notes
        let url = notesURL
        let write = {
            guard let data = try? JSONEncoder().encode(notes) else { return }
            try? data.write(to: url, options: [.atomic, .completeFileProtection])
        }
        // Leaving the app waits for the write: after that the system may stop
        // the app, and anything still queued would be lost.
        if synchronously {
            SiloStore.writeQueue.sync(execute: write)
        } else {
            SiloStore.writeQueue.async(execute: write)
        }
        notifySync()
    }

    // MARK: - Account

    /// Everything the account keeps. Where each book was left off, and which
    /// phone this install hands out, are left out: they describe this copy of
    /// the app rather than the account.
    func snapshot() -> SyncSnapshot {
        // The account carries the shelf, never this device's throwaway books and
        // never a proxy's password: a memory-only book and a link that leaves no
        // trace must not reach the server, and a sign-in belongs to the phone it
        // was typed on.
        let shared = silos.filter { !$0.isEphemeral && !$0.isTemporary }
            .map { $0.clearedImports }
        // The password goes here, in the one place every save and every push
        // builds its copy from. A later push (`pushIfChanged`) takes
        // `snapshot()` too, so stripping it anywhere else left that one
        // carrying the password to the server.
        let sharedProxies = proxies.filter { !SiloStore.isMullvad($0) }.map { proxy -> ProxySettings in
            var copy = proxy
            copy.password = nil
            return copy
        }
        return SyncSnapshot(silos: shared,
                     proxies: sharedProxies,
                     notes: notes,
                     fingerprintDefaults: fingerprintDefaults,
                     defaultBook: defaultBookTemplate.clearedImports,
                     linksDeleteWhenClosed: linksDeleteWhenClosed,
                     defaultSearchEngine: defaultSearchEngine.rawValue)
    }

    /// Replaces this install with the account copy: the shelf, the proxies and
    /// the notes become the ones saved on the other device.
    func apply(_ snapshot: SyncSnapshot) {
        let previous = silos
        // A book the account does not carry is never put back on this shelf: a
        // link book lives for its visit and a memory-only book is this device's
        // alone. Those books stay where they are, unless this very snapshot
        // holds the same one.
        let incoming = snapshot.silos.filter { !$0.isTemporary }
        let localOnly = previous.filter { book in
            book.isEphemeral && !incoming.contains { $0.id == book.id }
        }
        silos = incoming + localOnly
        dropTrustpilot(keeping: Set(silos.map(\.id)))
        // A pulled shelf can hold two Cellus on one phone (build #85): the same
        // repair a saved shelf gets at launch runs here too.
        normalizeUserAgents()
        // A shelf pulled from the account gets the same repair a saved one gets
        // at launch (build #49). Without it two books could wear one identifier
        // - one cookie jar and one process - or one variant, which is one canvas
        // and audio pair, until the app was restarted.
        seedVariantsForExistingSilos()
        _ = separateStores()
        _ = repairWornIdentities()

        // A proxy's password is the one part of it that stays on the phone that
        // typed it: an incoming copy never carries one, and an address already
        // known here keeps the password it has. A proxy only in the account is
        // saved with no password, so a pull cannot import one either.
        var knownPasswords: [UUID: String] = [:]
        for proxy in proxies {
            if let password = proxy.password { knownPasswords[proxy.id] = password }
        }
        proxies = snapshot.proxies.map { saved in
            var proxy = saved
            proxy.password = knownPasswords[proxy.id]
            return proxy
        }
        // The built-in Mullvad relays are gone (build 83): a snapshot saved on
        // an earlier build must not bring them back.
        removeMullvadProxies()

        notes = snapshot.notes
        fingerprintDefaults = snapshot.fingerprintDefaults
        if let data = try? JSONEncoder().encode(snapshot.fingerprintDefaults) {
            UserDefaults.standard.set(data, forKey: SiloStore.fingerprintKey)
        }
        let engine = SearchEngine(rawValue: snapshot.defaultSearchEngine) ?? .google
        defaultSearchEngine = engine
        UserDefaults.standard.set(engine.rawValue, forKey: SiloStore.engineKey)
        // The account can hold an empty shelf, and an empty shelf is a shelf:
        // no Cellu is made to fill it.
        if let book = snapshot.defaultBook {
            setDefaultBook(book)
        }
        if let deletes = snapshot.linksDeleteWhenClosed {
            setLinksDeleteWhenClosed(deletes)
        }
        usedUserAgentIndices.formUnion(silos.map(\.userAgentIndex))
        persistUsedUserAgents()
        persist()
        persistProxies()
        persistNotes()
        // A book this device had and the account no longer does is gone for
        // good: its store and the page it was left on go with it. Left behind,
        // its cookies and logins would sit on disk with no book to clear them.
        // The store is looked up by identifier, so a book that kept its
        // identifier under a new one from the account is not deleted.
        let kept = Set(silos.map(\.id))
        let storesInUse = Set(silos.map(\.storageID))
        // A book the account no longer carries keeps its row in the permanent
        // record, with its Trustpilot block, so no later Cellu repeats it.
        for book in previous where !kept.contains(book.id) {
            CelluLedger.markRemoved(book.id)
        }
        for book in previous
        where !kept.contains(book.id) && !storesInUse.contains(book.storageID) {
            forgetPage(for: book)
            discardStore(of: book)
        }
        // The shelf that arrived from the account goes into the record too.
        reconcileLedger()
    }

    /// Tells the account that something it keeps has changed. Nothing is sent
    /// until the shelf settles, and a signed-out install never talks to a
    /// server at all.
    private func notifySync() {
        guard syncReady else { return }
        sync.schedulePush()
    }
}
