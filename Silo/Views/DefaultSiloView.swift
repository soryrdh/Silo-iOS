import SwiftUI

/// Settings → Default Silo. The silo chosen here is the browser for every link
/// that arrives from another app, and for the search bar on the Silos screen.
/// It is a normal silo, so its editor offers the same options as any other.
struct DefaultSiloView: View {
    @EnvironmentObject private var store: SiloStore

    var body: some View {
        Form {
            Section {
                Picker("Book", selection: selection) {
                    ForEach(store.silos) { silo in
                        Text(silo.name).tag(silo.id)
                    }
                }
            } header: {
                Text("Default Book")
            } footer: {
                Text("Links you tap in other apps open here, with this book's own cookies, storage, proxy, locale, language, time zone and user agent. Pick a different book to hand the job over.")
            }

            if let silo = store.defaultSilo {
                Section {
                    NavigationLink {
                        SiloEditorView(title: "Default Book", silo: silo, proxies: store.proxies,
                                       directRegion: store.directRegion) { saved in
                            store.update(saved)
                        }
                    } label: {
                        HStack {
                            Text("Options")
                            Spacer()
                            Text(silo.reportsSpoofedUserAgent
                                 ? UserAgentPool.device(at: silo.userAgentIndex)
                                 : "This iPhone")
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Browser")
                } footer: {
                    Text("Name, home page, search engine, proxy, persona, anti-fingerprinting, device hardening and language — the same options a book card has.")
                }
            }
        }
        .navigationTitle("Default Book")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var selection: Binding<UUID> {
        Binding(get: { store.defaultSiloID ?? store.silos.first?.id ?? UUID() },
                set: { store.setDefaultSilo($0) })
    }
}
