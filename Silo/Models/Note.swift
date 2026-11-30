import Foundation

/// One note: a place to paste text and links and keep them beside the books.
struct Note: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String = ""
    var text: String = ""
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    /// What the list shows: the typed title, else the note's own first line.
    var heading: String {
        let typed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        let all = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = all.split(whereSeparator: { $0.isNewline }).first else {
            return "Empty note"
        }
        let line = first.trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? "Empty note" : String(line.prefix(80))
    }

    /// The rest of the note, flattened onto one line for the row.
    var preview: String {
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

    /// Every http(s) link in `text`. Numbers and plain words are ignored, and a
    /// link repeated in the note appears once.
    static func all(in text: String) -> [NoteLink] {
        guard !text.isEmpty,
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        else { return [] }
        var seen = Set<String>()
        var links: [NoteLink] = []
        detector.enumerateMatches(in: text, options: [],
                                  range: NSRange(text.startIndex..., in: text)) { match, _, _ in
            guard let url = match?.url else { return }
            let scheme = url.scheme?.lowercased() ?? ""
            guard scheme == "http" || scheme == "https" else { return }
            guard seen.insert(url.absoluteString).inserted else { return }
            links.append(NoteLink(url: url))
        }
        return links
    }
}
