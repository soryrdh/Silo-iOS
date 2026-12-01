import Foundation

/// The app has two sections: the shelf of books, and the notes. Settings
/// chooses which one opens first, and each section has a button that opens the
/// other.
enum HomeSection: String, CaseIterable, Identifiable {
    case books
    case notes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .books:
            return "Books"
        case .notes:
            return "Notes"
        }
    }
}
