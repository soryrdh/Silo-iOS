import Foundation

/// One silo: an isolated browsing identity. Each silo owns its own WebKit data
/// store (cookies, localStorage, IndexedDB, caches), its own search engine, its
/// own locale/timezone and its own anti-fingerprinting configuration.
struct Silo: Identifiable, Codable, Hashable {
    var id: UUID = UUID()

    // Identity
    var name: String = "New Cellu"
    var colorHex: String = "#0091FF"
    var homeURL: String = "https://fingerprint.com/"
    var searchEngine: SearchEngine = .google
    var createdAt: Date = Date()

    /// Stable identifier of the WebKit data store. Kept across edits so a silo
    /// does not lose its cookies when it is renamed or recoloured.
    var storageID: UUID = UUID()

    /// Ephemeral silos live in memory only and lose everything on relaunch.
    var isEphemeral: Bool = false

    /// Cookies imported while a new Cellu is being made. They are written into
    /// the Cellu's WebKit store by the store as it saves the book, never to the
    /// book's own file: cookies belong to the WebKit store, and a copy here
    /// would be a second, stale set. Every writer drops it (see
    /// `clearedImports`), so an imported cookie is never written into any Cellu
    /// that was not given it — not to a file, and not to the account.
    var pendingCookies: [CelluCookies.Stored] = []

    /// The cached files that came with those cookies. They reach the Cellu's own
    /// cache folder when the store is ready for its first page, never to the
    /// book's own file: a cache belongs to the store, and a copy here would be a
    /// second, stale set. Dropped on every save, for the same reason as the
    /// cookies.
    var pendingCache: CelluCacheArchive? = nil

    /// The page-side sign-in state that came with those cookies and cache.
    /// Written into the Cellu's own store by the app once it exists, never to
    /// the book's own file, for the same reason as the cookies.
    var pendingSiteStorage: CelluSiteStorage.Archive? = nil

    /// The pages that came with those cookies, newest first. Written into the
    /// Cellu's own history by the store once the book has an identifier, never
    /// to the book's own file, for the same reason as the cookies.
    var pendingHistory: [HistoryEntry]? = nil

    /// The same Cellu with its transient imports dropped. Every file write and
    /// every account save carries this copy: an imported cookie lives in
    /// WebKit's store, never in the book's own record.
    var clearedImports: Silo {
        var copy = self
        copy.pendingCookies = []
        copy.pendingCache = nil
        copy.pendingSiteStorage = nil
        copy.pendingHistory = nil
        return copy
    }

    /// Stored as an optional so files written before a book could be temporary
    /// still decode.
    private(set) var temporaryFlag: Bool? = nil

    /// A book made for one tapped link, never meant to outlive its visit: it is
    /// taken off the shelf and every trace of it is dropped when the browser
    /// closes. That is also why it is ephemeral — nothing reaches the disk.
    var isTemporary: Bool {
        get { temporaryFlag ?? false }
        set { temporaryFlag = newValue }
    }

    // Connection

    /// Written by earlier builds, which allowed one proxy per silo. Migrated
    /// into `proxyIDs` when the store loads; nothing reads it afterwards.
    var proxyID: UUID? = nil

    /// Optional-backed so silos saved before a silo could hold more than one
    /// proxy still decode instead of failing on a missing key.
    private(set) var proxyIDsFlag: [UUID]? = nil

    /// The proxies this silo can browse through, in rotation order. Empty uses
    /// the device's own connection.
    var proxyIDs: [UUID] {
        get { proxyIDsFlag ?? [] }
        set { proxyIDsFlag = newValue }
    }

    private(set) var activeProxyIndexFlag: Int? = nil

    /// Position in `proxyIDs` carrying the traffic right now. Long-pressing the
    /// silo and choosing Rotate Proxy moves it to the next entry.
    var activeProxyIndex: Int {
        get { activeProxyIndexFlag ?? 0 }
        set { activeProxyIndexFlag = newValue }
    }

    /// The proxy this silo browses through at the moment. `nil` uses the
    /// device's own connection.
    var activeProxyID: UUID? {
        guard !proxyIDs.isEmpty else { return nil }
        return proxyIDs[min(max(activeProxyIndex, 0), proxyIDs.count - 1)]
    }

    /// Stored as an optional so silos saved by earlier builds still decode.
    private(set) var matchesConnectionFlag: Bool? = nil

    /// Keep time zone, language and locale in step with the connection's exit
    /// region instead of the hand-picked values below. On a Cellu with no proxy
    /// this is the editor's "Detect the exit region" switch: on, the phone's own
    /// connection is asked where it exits and that country names the language,
    /// zone and keyboard; off, the phone's own persona is used.
    var matchesConnection: Bool {
        get { matchesConnectionFlag ?? true }
        set { matchesConnectionFlag = newValue }
    }

    private(set) var compatibilityModeFlag: Bool? = nil

    /// Bot checks reject a browser whose canvas, screen, user agent or
    /// time zone have been edited. Compatibility mode keeps the locale and
    /// time zone (so a proxy still looks local) and drops everything else.
    var compatibilityMode: Bool {
        get { compatibilityModeFlag ?? false }
        set { compatibilityModeFlag = newValue }
    }

    private(set) var deviceModeFlag: Bool? = nil

    /// Report this iPhone as it is, with nothing about the phone invented: the
    /// real user agent, screen, GPU and core count, and on the device's own
    /// connection the phone's own language and time zone. The canvas and the
    /// audio carry this Cellu's own noise, seeded by its variant, so every new
    /// Cellu is a new visitor ID to a fingerprinting service. Behind a proxy the
    /// persona still follows the exit region. (Build #36.5 / 37.0: this mode
    /// used to leave the canvas and the audio as the engine built them, so every
    /// Cellu in it, and Safari, were one visitor. The owner asked for a new
    /// visitor ID from every new Cellu, so the noise is here now. Only
    /// compatibility mode, which asks for plain WebKit, is left without it.)
    var deviceMode: Bool {
        get { deviceModeFlag ?? false }
        set {
            deviceModeFlag = newValue
            // Claiming no phone and claiming this one are one switch, so
            // turning this on clears every spoof instead of leaving a mix.
            if newValue { spoofUserAgent = false }
        }
    }

    // Blocking
    var blockTrackers: Bool = true
    var disablePing: Bool = true

    // Anti-fingerprinting

    /// `nil` in files written by earlier builds; those are resolved on load.
    private(set) var customFingerprintFlag: Bool? = nil

    /// A silo that still uses the defaults follows changes made in Settings.
    /// Editing its own options in the silo editor takes it off the defaults, so
    /// the two never disagree about which one wins.
    var usesFingerprintDefaults: Bool {
        get { customFingerprintFlag ?? true }
        set { customFingerprintFlag = newValue }
    }

    var antiFingerprinting: Bool = true

    // Everything here describes one device, and the user agent is the first
    // thing a page reads, so a spoofed page always reports a spoofed phone:
    // turning any of these on turns Spoof user agent on with it.
    var randomizeCanvas: Bool = true { didSet { if randomizeCanvas { spoofUserAgentFlag = true } } }
    var obfuscateWebGL: Bool = true { didSet { if obfuscateWebGL { spoofUserAgentFlag = true } } }
    var obfuscateAudio: Bool = true { didSet { if obfuscateAudio { spoofUserAgentFlag = true } } }
    var randomizeScreen: Bool = true { didSet { if randomizeScreen { spoofUserAgentFlag = true } } }
    var spoofHardware: Bool = true { didSet { if spoofHardware { spoofUserAgentFlag = true } } }

    /// True when any of the device spoofs is on. A file saved before the rule
    /// existed can hold these with the agent off; the store repairs that on load.
    var hasActiveSpoof: Bool {
        randomizeCanvas || obfuscateWebGL || obfuscateAudio || randomizeScreen || spoofHardware
    }

    /// True only when every surface is spoiled, which is what a spoofed agent
    /// requires: a page told another phone's name must not still see this
    /// phone's canvas, GPU, audio or screen. The store repairs older files.
    var hasEverySpoof: Bool {
        randomizeCanvas && obfuscateWebGL && obfuscateAudio && randomizeScreen && spoofHardware
    }

    // Hardening
    var disableWebRTC: Bool = true
    var disableWebGPU: Bool = true
    var disableWebTransport: Bool = true
    var disableApplePay: Bool = true
    var disableWebAuthn: Bool = true

    // Per-silo persona
    var localeIdentifier: String = "en_US"
    /// The phone's own zone until a connection's exit region is known. Never
    /// "UTC": no iPhone reports it unless it is set to it, so it announces an
    /// edited clock. Browsing always uses the resolved copy from
    /// `matched(to:directRegion:)`; this stored value is only what an unknown
    /// country falls back to.
    var timeZoneIdentifier: String = TimeZone.current.identifier

    /// This Cellu's number among the device IDs this install has handed out.
    ///
    /// The store gives one out when the book is made and never reuses it, the
    /// way a variant slot is never reused, so two books that report the same
    /// phone are still two devices and never print the same ID. A Cellu saved
    /// before numbers existed has none until the store fills it in at launch.
    private(set) var deviceNumberFlag: Int? = nil

    var deviceNumber: Int {
        get { deviceNumberFlag ?? 0 }
        set { deviceNumberFlag = newValue }
    }

    /// The identity above with the book's number, which is what the editor
    /// shows: `3F7A-91C2-0B44-D8E9 · no. 4`.
    var deviceIDLabel: String {
        deviceNumber > 0 ? "\(deviceIdentifier) · no. \(deviceNumber)" : deviceIdentifier
    }

    /// This Cellu's own device identity: 64 bits derived from its identifier
    /// and the phone it reports. It is not a number iOS exposes to a page — no
    /// iPhone hands one out — so it is used where a device really does differ:
    /// the canvas and audio noise are seeded from it (see
    /// `UserAgentPool.profile(at:device:)`).
    ///
    /// It is derived rather than stored, so it survives a sync, a restore and an
    /// app update, and it cannot be handed to another Cellu: `id` is made once
    /// per Cellu, and duplicating one gives the copy a new `id`. Because the
    /// agent is part of the hash, changing the phone gives the Cellu a different
    /// device identity, the way changing the hardware would.
    var deviceIdentity: UInt64 {
        // FNV-1a over the Cellu's own id and the agent it reports.
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in (id.uuidString + "|" + userAgent + "|" + String(deviceNumber)).utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        return hash == 0 ? 1 : hash
    }

    /// The identity above in the form the editor shows: sixteen hex digits in
    /// four groups, e.g. `3F7A-91C2-0B44-D8E9`. Two Cellus never print the same
    /// one because their `id`s differ; the same Cellu always prints this one.
    var deviceIdentifier: String {
        let hex = String(deviceIdentity, radix: 16, uppercase: true)
        let padded = String(repeating: "0", count: max(0, 16 - hex.count)) + hex
        var groups: [String] = []
        var rest = padded.suffix(16)
        while rest.count >= 4 {
            groups.append(String(rest.prefix(4)))
            rest = rest.dropFirst(4)
        }
        return groups.joined(separator: "-")
    }

    /// Deterministic seed so a silo keeps one consistent "device" between
    /// launches while every silo looks different from every other one.
    var fingerprintSeed: Int {
        var hash = 5381
        for scalar in storageID.uuidString.unicodeScalars {
            hash = (hash &* 33) &+ Int(scalar.value)
        }
        return abs(hash % 100003) + 1
    }

    var acceptLanguage: String {
        let parts = localeIdentifier.split(separator: "_")
        guard let language = parts.first else { return "en-US,en;q=0.9" }
        let region = parts.count > 1 ? "-" + parts[1] : ""
        let tag = language + region
        return "\(tag),\(language);q=0.9"
    }

    /// A copy of this silo with locale, language and time zone matched to the
    /// connection it browses through: the proxy's exit region, or the exit
    /// region of this device's own connection when there is no proxy. Browsing
    /// uses this copy, so moving a proxy to another country changes the persona
    /// without editing the silo.
    ///
    /// With no proxy of its own, the phone's own connection is the exit, and its
    /// detected country supplies the persona — language, zone and keyboard — the
    /// same way a proxy's exit does. That is the address a page's own lookup
    /// reads, so the two agree. A VPN or system proxy running on the phone moves
    /// that exit too, and this follows it without a setting of its own (build
    /// #27; builds #100, #101 had left the phone's own language here).
    ///
    /// When nothing has been detected — the probe is off, or it has not answered
    /// yet — a fixed neutral persona is used, never the phone's own language and
    /// zone (build #78). BrowserScreen holds the page until an exit country is
    /// known, so this fallback is only seen in previews.
    func matched(to proxy: ProxySettings?, directRegion: ProxyRegion? = nil) -> Silo {
        var copy = self

        // A proxy with no host or a bad port is not a proxy: WebKit installs no
        // override for it, so its traffic leaves over the phone's own
        // connection. Treating it as one left the phone's own zone behind the
        // connection's foreign address (build #77).
        let usableProxy = (proxy?.isUsable == true) ? proxy : nil

        // A Cellu in device mode reports the phone's own language and time
        // zone, not a country's copy of them, so a page sees exactly what
        // Safari on this iPhone reports. A proxy still supplies the persona:
        // one country's clock behind another country's address is itself the
        // tell this mode exists to avoid. This is the one path that reports
        // the real phone, and it is the point of device mode (build #78).
        if deviceMode, usableProxy == nil {
            copy.localeIdentifier = Locale.current.identifier
            copy.timeZoneIdentifier = TimeZone.current.identifier
            return copy
        }

        // Where the traffic leaves from: the proxy's detected exit region. A
        // proxy whose answer has not landed gets the fixed neutral persona;
        // the browser holds the page until the answer lands (build #78). A
        // country missing from the table gets the neutral persona with the
        // probe's own zone (build #78). Neither is ever the phone's own.
        if let proxy = usableProxy {
            guard let exit = proxy.region else {
                copy.localeIdentifier = RegionMap.neutralPersona.locale
                copy.timeZoneIdentifier = RegionMap.neutralPersona.timeZone
                return copy
            }
            let persona = RegionMap.persona(for: exit.countryCode) ?? RegionMap.neutralPersona
            copy.localeIdentifier = persona.locale
            copy.timeZoneIdentifier = Silo.zone(for: persona, region: exit)
            return copy
        }

        // No proxy of this Cellu's own: the phone's connection is the exit. Its
        // detected country names the language and the zone, so the persona and
        // the address a page reads agree. A VPN or proxy on the phone (see
        // `PhoneTunnel`) moves that exit, and this follows it.
        if matchesConnection, let region = directRegion {
            let persona = RegionMap.persona(for: region.countryCode) ?? RegionMap.neutralPersona
            copy.localeIdentifier = persona.locale
            copy.timeZoneIdentifier = Silo.zone(for: persona, region: region)
            return copy
        }

        // No exit country known: the fixed neutral persona, never this phone's
        // own language and zone (build #78). BrowserScreen holds the page
        // while the exit is unknown; this is reached only in previews, or by
        // the explicit "Detect the exit region off" choice.
        copy.localeIdentifier = RegionMap.neutralPersona.locale
        copy.timeZoneIdentifier = RegionMap.neutralPersona.timeZone
        return copy
    }

    /// The zone the persona reports. The probe's own zone wins, unless it is
    /// UTC/GMT: that is the value being removed, not a country's zone.
    ///
    /// When the answer named a city but no usable zone, the city's own zone is
    /// used (build #62): an address in Los Angeles with New York's clock was the
    /// one thing a page could still set against the IP it read.
    private static func zone(for persona: RegionMap.Persona, region: ProxyRegion) -> String {
        let fromCity = region.city.flatMap {
            RegionMap.timeZone(forCity: $0, countryCode: region.countryCode)
        }
        let fromRegion = region.regionName.flatMap {
            RegionMap.timeZone(forCity: $0, countryCode: region.countryCode)
        }
        // The probe's own IANA zone is the clock of the IP location it measured
        // (the worker answers Cloudflare's `cf.timezone` for that exit). It is
        // used only when the system knows it and it is not UTC/GMT, the value
        // being removed. When it is missing, the city and then the state name
        // from the same probe answer are tried before the country's main zone.
        if let zone = region.timeZoneIdentifier, isUsableZone(zone) {
            return zone
        }
        return fromCity ?? fromRegion ?? persona.timeZone
    }

    /// True when the string is an IANA zone this system knows and is not
    /// UTC/GMT, which no iPhone reports unless it is set to it.
    static func isUsableZone(_ zone: String?) -> Bool {
        guard let zone, !zone.isEmpty else { return false }
        let lowered = zone.lowercased()
        if lowered == "utc" || lowered == "gmt" || lowered == "etc/utc" || lowered == "etc/gmt" {
            return false
        }
        return TimeZone(identifier: zone) != nil
    }

    /// True when an exit region carries an accurate, usable clock.
    static func hasUsableZone(_ region: ProxyRegion?) -> Bool {
        isUsableZone(region?.timeZoneIdentifier)
    }

    /// Position in `UserAgentPool` this silo reports. Assigned by the store so
    /// two silos never share one at creation, and moved on when the silo is
    /// closed or its data is cleared. `nil` in files written by earlier builds,
    /// where it falls back to the silo's seed.
    private(set) var userAgentIndexFlag: Int? = nil

    var userAgentIndex: Int {
        get { userAgentIndexFlag ?? UserAgentPool.index(for: fingerprintSeed) }
        set { userAgentIndexFlag = newValue }
    }

    /// Set when the phone was picked by hand in the editor. A phone chosen
    /// that way is the book's, so launch-time de-duplication leaves it alone
    /// even when another book already reports the same one. `nil` in files
    /// written by earlier builds means the store assigned it.
    private(set) var userAgentChosenFlag: Bool? = nil

    var userAgentChosen: Bool {
        get { userAgentChosenFlag ?? false }
        set { userAgentChosenFlag = newValue }
    }

    /// This silo's phone. Browsers that report the real OS version hand out
    /// extra entropy for no benefit, so every silo reports a complete iPhone
    /// Safari agent instead of this device's own.
    var userAgent: String {
        UserAgentPool.agent(at: userAgentIndex)
    }

    /// Which of that phone's 20 variants this Cellu is. The store hands out a
    /// slot no other Cellu on this install has worn, so the canvas and audio
    /// pair never repeats; deleting the app is the only thing that clears the
    /// record. `nil` in files written before variants existed, where it falls
    /// back to the Cellu's own seed.
    private(set) var variantFlag: Int? = nil

    var variant: Int {
        get { variantFlag ?? (fingerprintSeed % UserAgentPool.variantsPerEntry) }
        set {
            let count = UserAgentPool.variantsPerEntry
            variantFlag = ((newValue % count) + count) % count
        }
    }

    /// This Cellu's number in the whole pool, which is what the store marks as
    /// used.
    var variantID: Int { UserAgentPool.variantID(at: userAgentIndex, variant: variant) }

    /// Whether this silo reports one of the pool's iPhones at all. Off leaves
    /// WebKit's own user agent, the one this phone really sends. Stored behind
    /// an optional so silos saved by earlier builds, which always spoofed,
    /// still decode with the switch on.
    private(set) var spoofUserAgentFlag: Bool? = nil

    var spoofUserAgent: Bool {
        get { spoofUserAgentFlag ?? true }
        set {
            spoofUserAgentFlag = newValue
            // A Cellu that claims a phone is no longer the pass-through one.
            if newValue { deviceModeFlag = false }
            // The agent, the screen, the canvas, the GPU, the audio and the
            // core count describe one phone, so they travel together: off
            // means the real browser and nothing else may stay edited, on
            // means the page gets that phone's whole fingerprint.
            antiFingerprinting = newValue
            randomizeCanvas = newValue
            obfuscateWebGL = newValue
            obfuscateAudio = newValue
            randomizeScreen = newValue
            spoofHardware = newValue
        }
    }

    /// Whether pages actually get a spoofed agent: the switch can be on while
    /// compatibility mode is suppressing every edit.
    var reportsSpoofedUserAgent: Bool {
        spoofUserAgent && !compatibilityMode && !deviceMode
    }
}

enum SiloPalette {
    static let colors: [String] = [
        "#0091FF", "#5E5CE6", "#FF375F", "#FF9F0A",
        "#30D158", "#40C8E0", "#BF5AF2", "#8E8E93"
    ]
}
