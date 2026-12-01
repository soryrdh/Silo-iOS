import Foundation

/// What a note holds: text that is edited in place, or links that are read and
/// opened.
enum NoteKind: String, Codable, Hashable {
    case note
    case links
}

/// One note: a place to paste text and links and keep them beside the books.
struct Note: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String = ""
    var text: String = ""
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    /// Optional so a notes file written before notes had kinds still opens;
    /// anything without one is a text note.
    var kindValue: NoteKind? = nil

    var kind: NoteKind {
        get { kindValue ?? .note }
        set { kindValue = newValue }
    }

    var isLinks: Bool { kind == .links }

    /// What the list shows: for a links note the site, else the typed title,
    /// else the note's own first line.
    var heading: String {
        if isLinks {
            let found = links
            guard let first = found.first else { return "Links" }
            return found.count == 1 ? first.host : first.host + " +" + String(found.count - 1)
        }
        let typed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        let all = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = all.split(whereSeparator: { $0.isNewline }).first else {
            return "Empty note"
        }
        let line = first.trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? "Empty note" : String(line.prefix(80))
    }

    /// The second line of the row: the sites a links note holds, or the rest of
    /// the text flattened onto one line.
    var preview: String {
        if isLinks {
            let found = links
            guard !found.isEmpty else { return "No links saved yet." }
            return found.map { $0.host }.joined(separator: " · ")
        }
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return "Nothing pasted yet." }
        // Without a title the heading already is the first line, so the
        // preview starts after it instead of repeating it.
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let firstBreak = body.firstIndex(where: { $0.isNewline }) {
            let next = body.index(after: firstBreak)
            body = String(body[next...])
        }
        body = body.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return body.isEmpty ? "Nothing pasted yet." : String(body.prefix(140))
    }

    /// Every web link in the text, each once, in the order it was pasted.
    var links: [NoteLink] { NoteLink.all(in: text) }
}

/// A link found in a note. It is opened as a book inside Silo, so it never
/// leaves the app.
struct NoteLink: Identifiable, Hashable {
    let url: URL

    var id: String { url.absoluteString }

    /// The address without its scheme and trailing slash, which fits a row.
    var label: String {
        var text = url.absoluteString
        if text.hasPrefix("https://") {
            text.removeFirst(8)
        } else if text.hasPrefix("http://") {
            text.removeFirst(7)
        }
        if text.hasSuffix("/") { text.removeLast() }
        return String(text.prefix(160))
    }

    /// The site, which names the book the link opens as.
    var host: String {
        let host = url.host ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Every http(s) link in `text`, each once, in the order it was pasted. A
    /// line that is only a site, like trustpilot.com, counts as a link too.
    static func all(in text: String) -> [NoteLink] {
        guard !text.isEmpty else { return [] }
        let key = text as NSString
        if let boxed = cache.object(forKey: key) { return boxed.links }
        let links = detect(in: text)
        cache.setObject(LinkBox(links), forKey: key)
        return links
    }

    /// Finding links walks the whole text, and every row of the notes list asks
    /// for its links on every redraw. The last results are kept, so typing in
    /// one note no longer re-scans all the others.
    private static let cache: NSCache<NSString, LinkBox> = {
        let cache = NSCache<NSString, LinkBox>()
        cache.countLimit = 48
        return cache
    }()

    private final class LinkBox {
        let links: [NoteLink]
        init(_ links: [NoteLink]) { self.links = links }
    }

    private static func detect(in text: String) -> [NoteLink] {
        var seen = Set<String>()
        var links: [NoteLink] = []
        func add(_ url: URL) {
            let scheme = url.scheme?.lowercased() ?? ""
            guard scheme == "http" || scheme == "https" else { return }
            guard seen.insert(url.absoluteString).inserted else { return }
            links.append(NoteLink(url: url))
        }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for line in text.split(whereSeparator: { $0.isNewline }) {
            let raw = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { continue }
            let before = links.count
            detector?.enumerateMatches(in: raw, options: [],
                                       range: NSRange(raw.startIndex..., in: raw)) { match, _, _ in
                if let url = match?.url { add(url) }
            }
            if links.count == before, let url = address(from: raw) { add(url) }
        }
        return links
    }

    /// A line that is a whole address with no words around it, read as https
    /// when it comes without a scheme.
    private static func address(from line: String) -> URL? {
        guard !line.contains(where: { $0.isWhitespace }) else { return nil }
        let host = line.split(separator: "/").first.map(String.init) ?? line
        guard let dot = host.lastIndex(of: ".") else { return nil }
        let tail = host[host.index(after: dot)...]
        guard !tail.isEmpty, tail.allSatisfy({ $0.isLetter }) else { return nil }
        let text = line.contains("://") ? line : "https://" + line
        return URL(string: text)
    }
}
