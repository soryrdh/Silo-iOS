import Foundation

/// A Cellu's cookies written to, or read from, a file the user keeps.
///
/// The file is plain JSON, one object per cookie, so it can be read, edited and
/// moved between Cellus by hand as well as by the app. Cookies go into the
/// Cellu's own WebKit store through `WKHTTPCookieStore.setCookie`, which is the
/// same place a page's own `Set-Cookie` lands, so an imported cookie is a real
/// cookie to every page from then on.
enum CelluCookies {
    /// Every field a cookie needs to be restored the way it was, as a cookie
    /// dictionary rather than a JSON blob, so a file a person edits by hand is
    /// still understood.
    struct Stored: Codable, Equatable, Hashable {
        var name: String
        var value: String
        var domain: String
        var path: String = "/"
        /// RFC 1123, the format `HTTPCookie` writes and reads. Absent means a
        /// session cookie, which goes when the app's web process ends.
        var expires: String?
        var secure: Bool = false
        var httpOnly: Bool = false
        var sameSite: String?
    }

    struct File: Codable {
        var format: String
        var exportedAt: Date
        var cookies: [Stored]
        /// The Cellu's cached files, in the shape `CelluCacheArchive` writes
        /// them. Absent in files written before a cache travelled with the
        /// cookies, which still import.
        var cache: CelluCacheArchive?
        /// The page-side sign-in state — localStorage, session storage and
        /// IndexedDB — for sites that keep their sign-in there instead of in a
        /// cookie. Absent in files written before it travelled, and in a Cellu
        /// whose sites keep everything in cookies.
        var siteStorage: CelluSiteStorage.Archive?
        /// The pages the Cellu had visited, newest first, so the list a person
        /// was using travels with the sign-in it belongs to. Absent in files
        /// written before a history travelled, which still import.
        var history: [HistoryEntry]? = nil
    }

    static let format = "cellu-cookies-1"
    /// The format that carries a cache. `format` still says `cellu-cookies-1`
    /// in files that do, so an older Cellu reading one ignores the cache and
    /// still takes the cookies.
    static let cacheFormat = "cellu-cookies-2"
    static let contentType = "application/json"
    static let extensionName = "cellu-cookies"

    /// Host the file is named after: the sites it actually signs into are what
    /// makes a file a `.google.com.cellu-cookies.json` and not one of many.
    static func fileName(for cookies: [Stored], celluName: String) -> String {
        var counts: [String: Int] = [:]
        for cookie in cookies {
            counts[bareHost(cookie.domain), default: 0] += 1
        }
        let host = counts.max { lhs, rhs in
            lhs.value == rhs.value ? lhs.key > rhs.key : lhs.value < rhs.value
        }?.key
        let name = celluName.sanitizedForFileName
        guard let host, !host.isEmpty else { return "\(name) cookies.cellu-cookies.json" }
        return "\(host) — \(name).cellu-cookies.json"
    }

    /// Exact sites first, then by domain, then by path, so the file reads like
    /// a page's cookie list.
    static func sorted(_ cookies: [Stored]) -> [Stored] {
        cookies.sorted {
            let lhsHost = bareHost($0.domain)
            let rhsHost = bareHost($1.domain)
            if lhsHost != rhsHost { return lhsHost < rhsHost }
            if $0.path != $1.path { return $0.path < $1.path }
            return $0.name < $1.name
        }
    }

    static func describe(_ cookie: Stored) -> String {
        let host = bareHost(cookie.domain)
        let path = cookie.path.isEmpty ? "/" : cookie.path
        return "\(host)\(path) · \(cookie.name)"
    }

    static func bareHost(_ domain: String) -> String {
        var host = domain
        if host.hasPrefix(".") { host.removeFirst() }
        return host
    }

    /// A cookie `HTTPCookie` will accept, or nil for a line that cannot be one
    /// (no name or host). Everything the page could see is put back: domain,
    /// path, expiry, Secure, HttpOnly and SameSite, which `HTTPCookie` itself
    /// does not model and so travels as a property.
    static func makeCookie(from stored: Stored) -> HTTPCookie? {
        let domain = bareHost(stored.domain.trimmingCharacters(in: .whitespaces))
        let name = stored.name
        guard !name.isEmpty, !domain.isEmpty else { return nil }
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: stored.value,
            .domain: domain,
            .path: stored.path.isEmpty ? "/" : stored.path
        ]
        // Without an expiry the cookie is a session cookie, which is right for
        // session cookies — but an export of one is otherwise useless, so the
        // store keeps them until the web process ends, exactly as the site had
        // them.
        if let expires = stored.expires, let date = parseDate(expires) {
            properties[.expires] = date
        }
        if stored.secure { properties[.secure] = "TRUE" }
        if stored.httpOnly { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        if let sameSite = stored.sameSite, !sameSite.isEmpty {
            properties[HTTPCookiePropertyKey("SameSite")] = sameSite
        }
        return HTTPCookie(properties: properties)
    }

    static func stored(from cookie: HTTPCookie, domain: String? = nil) -> Stored {
        Stored(name: cookie.name,
               value: cookie.value,
               domain: domain ?? cookie.domain,
               path: cookie.path,
               expires: cookie.expiresDate.map(formatDate),
               secure: cookie.isSecure,
               httpOnly: cookie.isHTTPOnly,
               sameSite: cookie.properties?[HTTPCookiePropertyKey("SameSite")] as? String)
    }

    static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter
    }()

    static func formatDate(_ date: Date) -> String {
        dateFormatter.string(from: date)
    }

    static func parseDate(_ text: String) -> Date? {
        if let date = dateFormatter.date(from: text) { return date }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if let seconds = TimeInterval(trimmed) {
            return Date(timeIntervalSince1970: seconds)
        }
        // Hand-edited files often carry a plain date from any locale's phone.
        let fallbacks = [ISO8601DateFormatter()]
        for formatter in fallbacks {
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }
}

private extension String {
    /// Safe inside a Files app name on every iPhone.
    var sanitizedForFileName: String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_"))
        var cleaned = String.UnicodeScalarView()
        for scalar in unicodeScalars {
            cleaned.append(allowed.contains(scalar) ? scalar : "-")
        }
                let name = String(cleaned).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Cellu" : name
    }
}
