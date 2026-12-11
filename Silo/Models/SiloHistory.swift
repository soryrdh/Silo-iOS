import Foundation

/// One page a Cellu visited, kept so the reader can go back to it.
///
/// The address is kept whole, query and fragment included: a history that
/// dropped them would not open the page it names. That is the one place in the
/// app where a full address is written down, and it is the point of a history.
struct HistoryEntry: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var url: String
    /// What the page called itself. Empty when it never said.
    var title: String
    var visitedAt: Date

    /// The site, for the second line of a row.
    var host: String {
        URL(string: url)?.host ?? url
    }

    /// What the row says first: the title, or the site when there is none.
    var label: String {
        title.isEmpty ? host : title
    }
}
