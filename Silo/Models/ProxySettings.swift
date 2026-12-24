import Foundation
import Darwin

enum ProxyProtocolKind: String, Codable, CaseIterable, Identifiable {
    case socks5
    case http

    var id: String { rawValue }

    var title: String {
        switch self {
        case .socks5: return "SOCKS5"
        case .http: return "HTTP CONNECT"
        }
    }

    var defaultPort: Int {
        switch self {
        case .socks5: return 1080
        case .http: return 8080
        }
    }
}

/// What a proxy looks like from the outside: exit country and the time zone
/// that country is in. Filled in by `ProxyProbe` when the proxy answers.
struct ProxyRegion: Codable, Hashable {
    var countryCode: String
    var countryName: String?
    var timeZoneIdentifier: String?
    /// The town the exit address sits in. Added in build #62: the clock a page
    /// reads has to be the clock of the city the IP names, not of the country's
    /// busiest one. A saved probe answer from an earlier build decodes without
    /// one, and the country's zone is used as before.
    var city: String? = nil
    /// The state or region the probe named for that city (build #123): the
    /// worker answers Cloudflare's `region`, a second honest name for the same
    /// IP location when the city lookup misses.
    var regionName: String? = nil
    /// The address the probe answered from: the proxy's own exit, or this
    /// phone's own when a book browses direct. Added in build #43 for the
    /// self-check, which has to say which address a Cellu leaves from.
    var ip: String? = nil
    /// The autonomous system the exit address belongs to, as the probe's own
    /// server names it (`asn`). Two addresses of one provider share it, so a
    /// site can join two Cellus by it even when the addresses differ (build
    /// #79).
    var asn: Int? = nil

    /// "Los Angeles, United States", or the country alone when the answer named
    /// no city.
    var placeLabel: String {
        let country = (countryName?.isEmpty == false ? countryName : nil) ?? countryCode
        guard let city, !city.isEmpty else { return country }
        return "\(city), \(country)"
    }
}

/// What two exit addresses can share even when the addresses differ (build
/// #79): an IPv4 /24, an IPv6 /64 or one ASN. Two proxies of one provider, a
/// rotating pool or a mobile carrier can hand two Cellus two addresses that a
/// site still joins by the network behind them.
enum ExitNetwork {
    /// The address as plain text: trimmed and lower-cased, with an IPv4-mapped
    /// IPv6 address (`::ffff:203.0.113.5`) written as the IPv4 it carries, so
    /// one machine in two forms still compares equal.
    static func normalized(_ address: String?) -> String? {
        guard let raw = address?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else { return nil }
        if octets(raw) != nil { return raw }
        if let canonical = canonicalIPv6(raw) { return canonical }
        return raw
    }

    /// One IPv6 address in one written form (build 80): `inet_pton` reads the
    /// address and `inet_ntop` writes it back in its shortest form, and an
    /// IPv4-mapped address (`::ffff:203.0.113.5` or `::ffff:cb00:7105`) comes
    /// back as the IPv4 it carries, so two spellings of one machine compare
    /// equal.
    private static func canonicalIPv6(_ text: String) -> String? {
        var address = in6_addr()
        guard inet_pton(AF_INET6, text, &address) == 1 else { return nil }
        let bytes = withUnsafeBytes(of: &address) { Array($0) }
        if bytes.count == 16, bytes[0..<10].allSatisfy({ $0 == 0 }),
           bytes[10] == 0xff, bytes[11] == 0xff {
            return "\(bytes[12]).\(bytes[13]).\(bytes[14]).\(bytes[15])"
        }
        var written = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        let ok = written.withUnsafeMutableBufferPointer { pointer in
            inet_ntop(AF_INET6, &address, pointer.baseAddress, socklen_t(INET6_ADDRSTRLEN))
        }
        guard ok != nil else { return nil }
        return String(cString: written)
    }

    /// The block an address sits in: the first three numbers of IPv4
    /// (`203.0.113.0/24`), or the first four groups of IPv6
    /// (`2001:db8:1:2::/64`). Nil when the address is neither.
    static func block(_ address: String?) -> String? {
        guard let address = normalized(address) else { return nil }
        if let parts = octets(address) {
            return "\(parts[0]).\(parts[1]).\(parts[2]).0/24"
        }
        guard let groups = hextets(address) else { return nil }
        return "\(String(groups[0], radix: 16)):\(String(groups[1], radix: 16)):\(String(groups[2], radix: 16)):\(String(groups[3], radix: 16))::/64"
    }

    /// Another Cellu's exit that shares this exit's block or ASN without being
    /// the same address, with a line that names what they share. The exact
    /// address is `sameExit`'s job.
    static func match(_ exit: ProxyRegion?,
                      among rows: [VisitorLedger.Entry]) -> VisitorLedger.NetworkMatch? {
        guard let exit else { return nil }
        let address = normalized(exit.ip)
        let lane = block(exit.ip)
        let asn = exit.asn
        guard lane != nil || asn != nil else { return nil }
        for row in rows {
            if let address, normalized(row.ip) == address { continue }
            var shared: [String] = []
            if let lane, block(row.ip) == lane { shared.append(lane) }
            if let asn, row.asn == asn { shared.append("AS \(asn)") }
            if !shared.isEmpty {
                return VisitorLedger.NetworkMatch(entry: row,
                                                  shared: shared.joined(separator: " and "))
            }
        }
        return nil
    }

    /// The four numbers of an IPv4 address, or nil.
    private static func octets(_ text: String) -> [Int]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var values: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 3, part.allSatisfy({ $0.isNumber }),
                  let value = Int(part), (0...255).contains(value) else { return nil }
            values.append(value)
        }
        return values
    }

    /// The eight groups of an IPv6 address, or nil. `::` is filled with zero
    /// groups, and an IPv4 tail is turned into its two groups.
    private static func hextets(_ text: String) -> [Int]? {
        guard text.contains(":") else { return nil }
        var address = text
        if let last = address.lastIndex(of: ":"),
           address[address.index(after: last)...].contains(".") {
            let tail = String(address[address.index(after: last)...])
            guard let v4 = octets(tail) else { return nil }
            let high = (v4[0] << 8) | v4[1]
            let low = (v4[2] << 8) | v4[3]
            address = String(address[..<last]) + ":" + String(high, radix: 16) + ":" + String(low, radix: 16)
        }
        let halves = address.components(separatedBy: "::")
        guard halves.count <= 2 else { return nil }
        let left = halves[0].isEmpty ? [] : halves[0].split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        let right = halves.count == 2
            ? (halves[1].isEmpty ? [] : halves[1].split(separator: ":", omittingEmptySubsequences: false).map(String.init))
            : []
        guard halves.count == 2 || left.count == 8, left.count + right.count <= 8 else { return nil }
        var values: [Int] = []
        for part in left + right {
            guard !part.isEmpty, part.count <= 4, part.allSatisfy({ $0.isHexDigit }),
                  let value = Int(part, radix: 16) else { return nil }
            values.append(value)
        }
        if halves.count == 2 {
            let missing = 8 - values.count
            values.insert(contentsOf: Array(repeating: 0, count: missing), at: left.count)
        }
        return values.count == 8 ? values : nil
    }
}

struct ProxySettings: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String = "New proxy"
    var kind: ProxyProtocolKind = .socks5
    var host: String = ""
    var port: Int = 1080

    /// Which built-in list a proxy came from, if any. The built-in Mullvad list
    /// was removed in build 83; the tag stays so an old saved copy can be
    /// recognised and dropped. Nil for a proxy the user added.
    var provider: String? = nil

    /// Optional sign-in. A proxy that authorises by IP address leaves both
    /// empty, which is also how existing saved proxies decode.
    var username: String? = nil
    var password: String? = nil

    /// Detected once, cached, refreshed on demand.
    var region: ProxyRegion?
    var lastChecked: Date?
    /// When the proxy was last asked where it exits, whether or not the answer
    /// came. `lastChecked` is the last answer that arrived; this keeps a failing
    /// probe from being sent again on every page open (build #76).
    var lastProbed: Date? = nil

    var trimmedHost: String {
        host.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isUsable: Bool {
        !trimmedHost.isEmpty && (1...65535).contains(port)
    }

    var trimmedUsername: String {
        (username ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when the proxy was given a username, which is when WebKit is asked
    /// to authenticate instead of connecting anonymously.
    var needsAuthentication: Bool { !trimmedUsername.isEmpty }

    var summary: String {
        guard isUsable else { return "\(kind.title) · not configured" }
        let base = "\(kind.title) · \(trimmedHost):\(port)"
        return needsAuthentication ? base + " · \(trimmedUsername)" : base
    }

    var regionLabel: String {
        guard let region else { return "Exit region not detected" }
        return region.placeLabel
    }
}

/// Maps an exit country to the persona a site should see: locale, language,
/// time zone and the keyboard language that goes with them.
enum RegionMap {
    struct Persona {
        let locale: String
        let language: String
        let timeZone: String
        let keyboardLanguage: String
    }

    static func persona(for countryCode: String) -> Persona? {
        let key = countryCode.uppercased()
        guard let entry = table[key] else { return nil }
        let language = entry.locale.split(separator: "_").first.map(String.init) ?? "en"
        return Persona(locale: entry.locale,
                       language: language,
                       timeZone: entry.zone,
                       keyboardLanguage: entry.keyboard)
    }

    static func keyboardLanguage(for countryCode: String) -> String? {
        persona(for: countryCode)?.keyboardLanguage
    }

    /// The zone this country keeps, for a built-in proxy whose exit country is
    /// known from its address before anything has been dialled.
    static func timeZone(for countryCode: String) -> String? {
        table[countryCode.uppercased()]?.zone
    }

    /// The zone a city keeps, read from the system's own zone list: "Los
    /// Angeles" matches `America/Los_Angeles`. Used when a probe named the city
    /// but no zone, so the clock still follows the address the page reads
    /// (build #62). A city two countries share (Springfield, say) is far less
    /// common than the tell this replaces: a country's biggest city's clock.
    static func timeZone(forCity city: String, countryCode: String? = nil) -> String? {
        let wanted = normalizedPlace(city)
        guard wanted.count > 2 else { return nil }
        var match: String?
        for identifier in TimeZone.knownTimeZoneIdentifiers {
            guard let last = identifier.split(separator: "/").last.map(String.init),
                  normalizedPlace(last) == wanted else { continue }
            if match == nil { match = identifier }
            // A zone names its country in the first part, so a city the answer's
            // own country also has wins over one that merely shares its name.
            if let code = countryCode, let found = match,
               timeZone(found, isIn: code) { return found }
        }
        return match
    }

    /// True when the zone sits in this country, judged from the phone's own
    /// table of city codes: the zone's first part is not a country, so the
    /// capital city of the country is the one honest probe of it.
    private static func timeZone(_ identifier: String, isIn countryCode: String) -> Bool {
        guard let capital = table[countryCode.uppercased()]?.zone else { return false }
        let left = identifier.split(separator: "/").first.map(String.init) ?? ""
        let right = capital.split(separator: "/").first.map(String.init) ?? ""
        return !left.isEmpty && left == right
    }

    private static func normalizedPlace(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter }
    }

    /// The country this device is set to, as far as its own settings tell us.
    /// This is a configuration, not a location, so it is never used for the
    /// persona a page sees: a phone set to one country while sitting in another
    /// would report that country's zone and disagree with its own direct IP.
    /// Only the keyboard language reads it.
    static var deviceCountryCode: String? {
        guard let region = Locale.current.region?.identifier.uppercased(),
              table[region] != nil else { return nil }
        return region
    }

    /// The fixed persona a page gets when no exit country is known or a
    /// country has no table entry (build #78): English, United States. It is
    /// never this phone's own language or zone. Browsing holds the page until
    /// an exit country is known; this keeps previews and the one explicit
    /// "Detect the exit region off" choice away from the real phone too.
    static let neutralPersona = Persona(locale: "en_US", language: "en",
                                        timeZone: "America/New_York",
                                        keyboardLanguage: "English (US)")

    /// The phone's own persona. Used by device mode, which reports this iPhone
    /// as it is by design, and to tell when a persona is already the phone's
    /// own so the locale and zone patches can be skipped. Never a fallback for
    /// a Cellu that claims another phone or another country (build #78).
    static var devicePersona: Persona {
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        let region = Locale.current.region?.identifier.uppercased()
        let locale = region.map { "\(language)_\($0)" } ?? language
        return Persona(locale: locale,
                       language: language,
                       timeZone: TimeZone.current.identifier,
                       keyboardLanguage: Locale.current.localizedString(forIdentifier: language) ?? language)
    }

    /// Keyboard language for a silo with no proxy: the device's region when it
    /// is a country we know, otherwise the device's own language.
    static func directConnectionKeyboardLanguage() -> String {
        if let code = deviceCountryCode, let name = keyboardLanguage(for: code) {
            return name
        }
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        return Locale.current.localizedString(forIdentifier: language) ?? language
    }

    /// Other languages a country uses besides the persona's. A check that
    /// compares the language a page read with the exit country accepts these
    /// too, so a country with two national languages is not flagged for its
    /// second one (build #76).
    static func secondaryLanguages(for countryCode: String) -> [String] {
        secondaryLanguageTable[countryCode.uppercased()] ?? []
    }

    private static let secondaryLanguageTable: [String: [String]] = [
        "CA": ["fr"], "BE": ["nl"], "CH": ["fr", "it"], "FI": ["sv"],
        "IE": ["ga"], "LU": ["de"], "MT": ["en"], "SG": ["zh", "ms"],
        "MY": ["en", "zh"], "HK": ["en"], "AE": ["en"], "IL": ["en"],
        "ZA": ["af"], "IN": ["hi"], "PH": ["tl"], "AF": ["ps"],
        "PK": ["ur"], "BD": ["en"], "LK": ["ta", "en"], "MU": ["fr"],
        "NZ": ["mi"], "NO": ["nn"], "BA": ["hr", "sr"]
    ]

    private static let table: [String: (locale: String, zone: String, keyboard: String)] = [
        "US": ("en_US", "America/New_York", "English (US)"),
        "CA": ("en_CA", "America/Toronto", "English (Canada)"),
        "MX": ("es_MX", "America/Mexico_City", "Spanish (Mexico)"),
        "BR": ("pt_BR", "America/Sao_Paulo", "Portuguese (Brazil)"),
        "AR": ("es_AR", "America/Argentina/Buenos_Aires", "Spanish (Latin America)"),
        "CL": ("es_CL", "America/Santiago", "Spanish (Latin America)"),
        "CO": ("es_CO", "America/Bogota", "Spanish (Latin America)"),
        "PE": ("es_PE", "America/Lima", "Spanish (Latin America)"),
        "GB": ("en_GB", "Europe/London", "English (UK)"),
        "IE": ("en_IE", "Europe/Dublin", "English (UK)"),
        "FR": ("fr_FR", "Europe/Paris", "French"),
        "BE": ("fr_BE", "Europe/Brussels", "French"),
        "CH": ("de_CH", "Europe/Zurich", "German (Switzerland)"),
        "DE": ("de_DE", "Europe/Berlin", "German"),
        "AT": ("de_AT", "Europe/Vienna", "German (Austria)"),
        "NL": ("nl_NL", "Europe/Amsterdam", "Dutch"),
        "LU": ("fr_LU", "Europe/Luxembourg", "French"),
        "ES": ("es_ES", "Europe/Madrid", "Spanish"),
        "PT": ("pt_PT", "Europe/Lisbon", "Portuguese"),
        "IT": ("it_IT", "Europe/Rome", "Italian"),
        "GR": ("el_GR", "Europe/Athens", "Greek"),
        "SE": ("sv_SE", "Europe/Stockholm", "Swedish"),
        "NO": ("nb_NO", "Europe/Oslo", "Norwegian Bokmål"),
        "DK": ("da_DK", "Europe/Copenhagen", "Danish"),
        "FI": ("fi_FI", "Europe/Helsinki", "Finnish"),
        "IS": ("is_IS", "Atlantic/Reykjavik", "Icelandic"),
        "PL": ("pl_PL", "Europe/Warsaw", "Polish"),
        "CZ": ("cs_CZ", "Europe/Prague", "Czech"),
        "SK": ("sk_SK", "Europe/Bratislava", "Slovak"),
        "HU": ("hu_HU", "Europe/Budapest", "Hungarian"),
        "RO": ("ro_RO", "Europe/Bucharest", "Romanian"),
        "BG": ("bg_BG", "Europe/Sofia", "Bulgarian"),
        "HR": ("hr_HR", "Europe/Zagreb", "Croatian"),
        "RS": ("sr_RS", "Europe/Belgrade", "Serbian"),
        "SI": ("sl_SI", "Europe/Ljubljana", "Slovenian"),
        "UA": ("uk_UA", "Europe/Kyiv", "Ukrainian"),
        "RU": ("ru_RU", "Europe/Moscow", "Russian"),
        "TR": ("tr_TR", "Europe/Istanbul", "Turkish"),
        "IL": ("he_IL", "Asia/Jerusalem", "Hebrew"),
        "AE": ("ar_AE", "Asia/Dubai", "Arabic"),
        "SA": ("ar_SA", "Asia/Riyadh", "Arabic"),
        "EG": ("ar_EG", "Africa/Cairo", "Arabic"),
        "MA": ("fr_MA", "Africa/Casablanca", "French"),
        "ZA": ("en_ZA", "Africa/Johannesburg", "English (South Africa)"),
        "NG": ("en_NG", "Africa/Lagos", "English (UK)"),
        "KE": ("en_KE", "Africa/Nairobi", "English (UK)"),
        "IN": ("en_IN", "Asia/Kolkata", "English (India)"),
        "PK": ("en_PK", "Asia/Karachi", "English (UK)"),
        "BD": ("bn_BD", "Asia/Dhaka", "Bengali"),
        "LK": ("si_LK", "Asia/Colombo", "Sinhala"),
        "SG": ("en_SG", "Asia/Singapore", "English (Singapore)"),
        "MY": ("ms_MY", "Asia/Kuala_Lumpur", "Malay"),
        "ID": ("id_ID", "Asia/Jakarta", "Indonesian"),
        "TH": ("th_TH", "Asia/Bangkok", "Thai"),
        "VN": ("vi_VN", "Asia/Ho_Chi_Minh", "Vietnamese"),
        "PH": ("en_PH", "Asia/Manila", "English (Philippines)"),
        "HK": ("zh_HK", "Asia/Hong_Kong", "Chinese, Traditional (Hong Kong)"),
        "TW": ("zh_TW", "Asia/Taipei", "Chinese, Traditional"),
        "KR": ("ko_KR", "Asia/Seoul", "Korean"),
        "JP": ("ja_JP", "Asia/Tokyo", "Japanese"),
        "CN": ("zh_CN", "Asia/Shanghai", "Chinese, Simplified"),
        "AU": ("en_AU", "Australia/Sydney", "English (Australia)"),
        "NZ": ("en_NZ", "Pacific/Auckland", "English (New Zealand)"),
        // The rest of the world (build #53). A proxy in any of these countries
        // now has a persona instead of falling back to the phone's own, which
        // was the tell: an address in one country with a language from another.
        "AF": ("fa_AF", "Asia/Kabul", "Persian"),
        "AL": ("sq_AL", "Europe/Tirane", "Albanian"),
        "AM": ("hy_AM", "Asia/Yerevan", "Armenian"),
        "AO": ("pt_AO", "Africa/Luanda", "Portuguese"),
        "AZ": ("az_AZ", "Asia/Baku", "Azerbaijani"),
        "BA": ("bs_BA", "Europe/Sarajevo", "Bosnian"),
        "BH": ("ar_BH", "Asia/Bahrain", "Arabic"),
        "BO": ("es_BO", "America/La_Paz", "Spanish (Latin America)"),
        "BY": ("be_BY", "Europe/Minsk", "Belarusian"),
        "BZ": ("en_BZ", "America/Belize", "English (US)"),
        "CI": ("fr_CI", "Africa/Abidjan", "French"),
        "CM": ("fr_CM", "Africa/Douala", "French"),
        "CR": ("es_CR", "America/Costa_Rica", "Spanish (Latin America)"),
        "CU": ("es_CU", "America/Havana", "Spanish (Latin America)"),
        "CY": ("el_CY", "Asia/Nicosia", "Greek"),
        "DZ": ("ar_DZ", "Africa/Algiers", "Arabic"),
        "EC": ("es_EC", "America/Guayaquil", "Spanish (Latin America)"),
        "EE": ("et_EE", "Europe/Tallinn", "Estonian"),
        "ET": ("am_ET", "Africa/Addis_Ababa", "Amharic"),
        "GE": ("ka_GE", "Asia/Tbilisi", "Georgian"),
        "GH": ("en_GH", "Africa/Accra", "English (UK)"),
        "GT": ("es_GT", "America/Guatemala", "Spanish (Latin America)"),
        "HN": ("es_HN", "America/Tegucigalpa", "Spanish (Latin America)"),
        "IQ": ("ar_IQ", "Asia/Baghdad", "Arabic"),
        "IR": ("fa_IR", "Asia/Tehran", "Persian"),
        "JO": ("ar_JO", "Asia/Amman", "Arabic"),
        "KZ": ("kk_KZ", "Asia/Almaty", "Kazakh"),
        "KH": ("km_KH", "Asia/Phnom_Penh", "Khmer"),
        "KW": ("ar_KW", "Asia/Kuwait", "Arabic"),
        "LA": ("lo_LA", "Asia/Vientiane", "Lao"),
        "LB": ("ar_LB", "Asia/Beirut", "Arabic"),
        "LT": ("lt_LT", "Europe/Vilnius", "Lithuanian"),
        "LV": ("lv_LV", "Europe/Riga", "Latvian"),
        "LY": ("ar_LY", "Africa/Tripoli", "Arabic"),
        "MD": ("ro_MD", "Europe/Chisinau", "Romanian"),
        "MK": ("mk_MK", "Europe/Skopje", "Macedonian"),
        "MM": ("my_MM", "Asia/Yangon", "Burmese"),
        "MN": ("mn_MN", "Asia/Ulaanbaatar", "Mongolian"),
        "MT": ("mt_MT", "Europe/Malta", "Maltese"),
        "MZ": ("pt_MZ", "Africa/Maputo", "Portuguese"),
        "NP": ("ne_NP", "Asia/Kathmandu", "Nepali"),
        "OM": ("ar_OM", "Asia/Muscat", "Arabic"),
        "PA": ("es_PA", "America/Panama", "Spanish (Latin America)"),
        "PR": ("es_PR", "America/Puerto_Rico", "Spanish (Latin America)"),
        "PS": ("ar_PS", "Asia/Gaza", "Arabic"),
        "PY": ("es_PY", "America/Asuncion", "Spanish (Latin America)"),
        "QA": ("ar_QA", "Asia/Qatar", "Arabic"),
        "SN": ("fr_SN", "Africa/Dakar", "French"),
        "SV": ("es_SV", "America/El_Salvador", "Spanish (Latin America)"),
        "SY": ("ar_SY", "Asia/Damascus", "Arabic"),
        "TN": ("ar_TN", "Africa/Tunis", "Arabic"),
        "UY": ("es_UY", "America/Montevideo", "Spanish (Latin America)"),
        "UZ": ("uz_UZ", "Asia/Tashkent", "Uzbek"),
        "VE": ("es_VE", "America/Caracas", "Spanish (Latin America)"),
        "YE": ("ar_YE", "Asia/Aden", "Arabic"),
        "ZW": ("en_ZW", "Africa/Harare", "English (UK)"),
        "UG": ("en_UG", "Africa/Kampala", "English (UK)"),
        "TZ": ("sw_TZ", "Africa/Dar_es_Salaam", "Swahili"),
        "RW": ("rw_RW", "Africa/Kigali", "Kinyarwanda"),
        "MU": ("en_MU", "Indian/Mauritius", "English (UK)"),
        "MG": ("fr_MG", "Indian/Antananarivo", "French"),
        "SD": ("ar_SD", "Africa/Khartoum", "Arabic"),
        "AD": ("ca_AD", "Europe/Andorra", "Catalan"),
        "LI": ("de_LI", "Europe/Vaduz", "German (Switzerland)"),
        "MC": ("fr_MC", "Europe/Monaco", "French"),
        "SM": ("it_SM", "Europe/San_Marino", "Italian"),
        "BN": ("ms_BN", "Asia/Brunei", "Malay"),
        "FJ": ("en_FJ", "Pacific/Fiji", "English (UK)"),
        "PG": ("en_PG", "Pacific/Port_Moresby", "English (UK)"),
        "GU": ("en_GU", "Pacific/Guam", "English (US)"),
        "MV": ("dv_MV", "Indian/Maldives", "Divehi"),
        "BT": ("dz_BT", "Asia/Thimphu", "Dzongkha"),
        "JM": ("en_JM", "America/Jamaica", "English (UK)"),
        "TT": ("en_TT", "America/Port_of_Spain", "English (UK)"),
        "BS": ("en_BS", "America/Nassau", "English (US)"),
        "BB": ("en_BB", "America/Barbados", "English (UK)"),
        "HT": ("fr_HT", "America/Port-au-Prince", "French"),
        "DO": ("es_DO", "America/Santo_Domingo", "Spanish (Latin America)"),
        "NI": ("es_NI", "America/Managua", "Spanish (Latin America)"),
        "BF": ("fr_BF", "Africa/Ouagadougou", "French"),
        "ML": ("fr_ML", "Africa/Bamako", "French"),
        "NE": ("fr_NE", "Africa/Niamey", "French"),
        "TD": ("fr_TD", "Africa/Ndjamena", "French"),
        "GA": ("fr_GA", "Africa/Libreville", "French"),
        "CG": ("fr_CG", "Africa/Brazzaville", "French"),
        "CD": ("fr_CD", "Africa/Kinshasa", "French"),
        "BJ": ("fr_BJ", "Africa/Porto-Novo", "French"),
        "TG": ("fr_TG", "Africa/Lome", "French"),
        "GN": ("fr_GN", "Africa/Conakry", "French"),
        "SL": ("en_SL", "Africa/Freetown", "English (UK)"),
        "LR": ("en_LR", "Africa/Monrovia", "English (UK)"),
        "GM": ("en_GM", "Africa/Banjul", "English (UK)"),
        "BW": ("en_BW", "Africa/Gaborone", "English (UK)"),
        "NA": ("en_NA", "Africa/Windhoek", "English (UK)"),
        "MW": ("en_MW", "Africa/Blantyre", "English (UK)"),
        "ZM": ("en_ZM", "Africa/Lusaka", "English (UK)"),
        // The small territories and islands (build #78). Every ISO country and
        // Kosovo has a persona, so no exit country falls back to the phone.
        "AG": ("en_AG", "America/Antigua", "English (UK)"),
        "AI": ("en_AI", "America/Anguilla", "English (UK)"),
        "AQ": ("en_US", "Antarctica/McMurdo", "English (US)"),
        "AS": ("en_AS", "Pacific/Pago_Pago", "English (US)"),
        "AW": ("nl_AW", "America/Aruba", "Dutch"),
        "AX": ("sv_AX", "Europe/Mariehamn", "Swedish"),
        "BI": ("fr_BI", "Africa/Bujumbura", "French"),
        "BL": ("fr_BL", "America/St_Barthelemy", "French"),
        "BM": ("en_BM", "Atlantic/Bermuda", "English (UK)"),
        "BQ": ("nl_BQ", "America/Kralendijk", "Dutch"),
        "BV": ("nb_NO", "Europe/Oslo", "Norwegian Bokmål"),
        "CC": ("en_CC", "Indian/Cocos", "English (Australia)"),
        "CF": ("fr_CF", "Africa/Bangui", "French"),
        "CK": ("en_CK", "Pacific/Rarotonga", "English (UK)"),
        "CV": ("pt_CV", "Atlantic/Cape_Verde", "Portuguese"),
        "CW": ("nl_CW", "America/Curacao", "Dutch"),
        "CX": ("en_CX", "Indian/Christmas", "English (Australia)"),
        "DJ": ("fr_DJ", "Africa/Djibouti", "French"),
        "DM": ("en_DM", "America/Dominica", "English (UK)"),
        "EH": ("ar_EH", "Africa/El_Aaiun", "Arabic"),
        "ER": ("ti_ER", "Africa/Asmara", "Tigrinya"),
        "FK": ("en_FK", "Atlantic/Stanley", "English (UK)"),
        "FM": ("en_FM", "Pacific/Chuuk", "English (US)"),
        "FO": ("fo_FO", "Atlantic/Faroe", "Faroese"),
        "GD": ("en_GD", "America/Grenada", "English (UK)"),
        "GF": ("fr_GF", "America/Cayenne", "French"),
        "GG": ("en_GG", "Europe/Guernsey", "English (UK)"),
        "GI": ("en_GI", "Europe/Gibraltar", "English (UK)"),
        "GL": ("kl_GL", "America/Nuuk", "Greenlandic"),
        "GP": ("fr_GP", "America/Guadeloupe", "French"),
        "GQ": ("es_GQ", "Africa/Malabo", "Spanish"),
        "GS": ("en_GS", "Atlantic/South_Georgia", "English (UK)"),
        "GW": ("pt_GW", "Africa/Bissau", "Portuguese"),
        "GY": ("en_GY", "America/Guyana", "English (UK)"),
        "HM": ("en_AU", "Antarctica/Macquarie", "English (Australia)"),
        "IM": ("en_IM", "Europe/Isle_of_Man", "English (UK)"),
        "IO": ("en_IO", "Indian/Chagos", "English (UK)"),
        "JE": ("en_JE", "Europe/Jersey", "English (UK)"),
        "KG": ("ky_KG", "Asia/Bishkek", "Kyrgyz"),
        "KI": ("en_KI", "Pacific/Tarawa", "English (UK)"),
        "KM": ("fr_KM", "Indian/Comoro", "French"),
        "KN": ("en_KN", "America/St_Kitts", "English (UK)"),
        "KP": ("ko_KP", "Asia/Pyongyang", "Korean"),
        "KY": ("en_KY", "America/Cayman", "English (UK)"),
        "LC": ("en_LC", "America/St_Lucia", "English (UK)"),
        "LS": ("en_LS", "Africa/Maseru", "English (UK)"),
        "ME": ("sr_ME", "Europe/Podgorica", "Serbian"),
        "MF": ("fr_MF", "America/Marigot", "French"),
        "MH": ("en_MH", "Pacific/Majuro", "English (US)"),
        "MO": ("zh_MO", "Asia/Macau", "Chinese, Traditional"),
        "MP": ("en_MP", "Pacific/Saipan", "English (US)"),
        "MQ": ("fr_MQ", "America/Martinique", "French"),
        "MR": ("ar_MR", "Africa/Nouakchott", "Arabic"),
        "MS": ("en_MS", "America/Montserrat", "English (UK)"),
        "NC": ("fr_NC", "Pacific/Noumea", "French"),
        "NF": ("en_NF", "Pacific/Norfolk", "English (Australia)"),
        "NR": ("na_NR", "Pacific/Nauru", "Nauruan"),
        "NU": ("en_NU", "Pacific/Niue", "English (UK)"),
        "PF": ("fr_PF", "Pacific/Tahiti", "French"),
        "PM": ("fr_PM", "America/Miquelon", "French"),
        "PN": ("en_PN", "Pacific/Pitcairn", "English (UK)"),
        "PW": ("en_PW", "Pacific/Palau", "English (US)"),
        "RE": ("fr_RE", "Indian/Reunion", "French"),
        "SB": ("en_SB", "Pacific/Guadalcanal", "English (UK)"),
        "SC": ("fr_SC", "Indian/Mahe", "French"),
        "SH": ("en_SH", "Atlantic/St_Helena", "English (UK)"),
        "SJ": ("nb_SJ", "Arctic/Longyearbyen", "Norwegian Bokmål"),
        "SO": ("so_SO", "Africa/Mogadishu", "Somali"),
        "SR": ("nl_SR", "America/Paramaribo", "Dutch"),
        "SS": ("en_SS", "Africa/Juba", "English (UK)"),
        "ST": ("pt_ST", "Africa/Sao_Tome", "Portuguese"),
        "SX": ("nl_SX", "America/Lower_Princes", "Dutch"),
        "SZ": ("en_SZ", "Africa/Mbabane", "English (UK)"),
        "TC": ("en_TC", "America/Grand_Turk", "English (UK)"),
        "TF": ("fr_TF", "Indian/Kerguelen", "French"),
        "TJ": ("tg_TJ", "Asia/Dushanbe", "Tajik"),
        "TK": ("en_TK", "Pacific/Fakaofo", "English (UK)"),
        "TL": ("pt_TL", "Asia/Dili", "Portuguese"),
        "TM": ("tk_TM", "Asia/Ashgabat", "Turkmen"),
        "TO": ("to_TO", "Pacific/Tongatapu", "Tongan"),
        "TV": ("en_TV", "Pacific/Funafuti", "English (UK)"),
        "UM": ("en_UM", "Pacific/Honolulu", "English (US)"),
        "VA": ("it_VA", "Europe/Vatican", "Italian"),
        "VC": ("en_VC", "America/St_Vincent", "English (UK)"),
        "VG": ("en_VG", "America/Tortola", "English (UK)"),
        "VI": ("en_VI", "America/St_Thomas", "English (US)"),
        "VU": ("bi_VU", "Pacific/Efate", "Bislama"),
        "WF": ("fr_WF", "Pacific/Wallis", "French"),
        "WS": ("sm_WS", "Pacific/Apia", "Samoan"),
        "YT": ("fr_YT", "Indian/Mayotte", "French"),
        "XK": ("sq_XK", "Europe/Belgrade", "Albanian")
    ]
}
