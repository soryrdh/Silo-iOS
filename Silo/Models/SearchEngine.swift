import Foundation

enum SearchEngine: String, Codable, CaseIterable, Identifiable {
    case duckduckgo
    case google
    case bing
    case brave
    case startpage
    case ecosia

    var id: String { rawValue }

    var title: String {
        switch self {
        case .duckduckgo: return "DuckDuckGo"
        case .google: return "Google"
        case .bing: return "Bing"
        case .brave: return "Brave Search"
        case .startpage: return "Startpage"
        case .ecosia: return "Ecosia"
        }
    }

    var template: String {
        switch self {
        case .duckduckgo: return "https://duckduckgo.com/?q=%@"
        case .google: return "https://www.google.com/search?q=%@"
        case .bing: return "https://www.bing.com/search?q=%@"
        case .brave: return "https://search.brave.com/search?q=%@"
        case .startpage: return "https://www.startpage.com/sp/search?query=%@"
        case .ecosia: return "https://www.ecosia.org/search?q=%@"
        }
    }

    func searchURL(for query: String) -> URL? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? query
        return URL(string: template.replacingOccurrences(of: "%@", with: encoded))
    }
}
