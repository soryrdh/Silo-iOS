import SwiftUI

/// The cookies imported into a new Cellu, one site·path·name per row, so a file
/// can be checked before the Cellu is saved rather than discovered afterwards.
struct CookieListView: View {
    @Environment(\.dismiss) private var dismiss
    let cookies: [CelluCookies.Stored]

    private var grouped: [(host: String, cookies: [CelluCookies.Stored])] {
        var order: [String] = []
        var byHost: [String: [CelluCookies.Stored]] = [:]
        for cookie in CelluCookies.sorted(cookies) {
            let host = CelluCookies.bareHost(cookie.domain)
            if byHost[host] == nil { order.append(host) }
            byHost[host, default: []].append(cookie)
        }
        return order.map { ($0, byHost[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(grouped, id: \.host) { group in
                    Section(group.host) {
                        // One name can sit on two paths, so rows are numbered
                        // rather than named.
                        ForEach(Array(group.cookies.enumerated()), id: \.offset) { _, cookie in
                            LabeledContent(cookie.name) {
                                Text(cookie.path.isEmpty ? "/" : cookie.path)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("\(cookies.count) Cookies")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
