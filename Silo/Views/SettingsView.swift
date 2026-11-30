import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var store: SiloStore
    @State private var showProxies = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Default search engine",
                           selection: Binding(get: { store.defaultSearchEngine },
                                              set: { store.setDefaultSearchEngine($0) })) {
                        ForEach(SearchEngine.allCases) { engine in
                            Text(engine.title).tag(engine)
                        }
                    }
                } header: {
                    Text("Search bar")
                } footer: {
                    Text("The search bar on the Silos screen searches with this engine. Each silo keeps its own engine for the address bar inside it.")
                }

                Section {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    } label: {
                        HStack {
                            Text("Open Settings")
                            Spacer()
                            Image(systemName: "arrow.up.forward.app")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                } header: {
                    Text("Default browser")
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Silo already declares the http and https schemes, but iOS only offers an app as the default browser after Apple grants it the com.apple.developer.web-browser entitlement and the app is signed with it. A sideloaded build has no such entitlement, so iOS will not list Silo under Default Browser App.")
                        Link("Request the entitlement from Apple",
                             destination: URL(string: "https://developer.apple.com/contact/request/default-browser-entitlement/")!)
                    }
                }

                Section {
                    NavigationLink {
                        FingerprintSettingsView()
                            .environmentObject(store)
                    } label: {
                        HStack {
                            Text("Anti-Fingerprinting")
                            Spacer()
                            Text(store.fingerprintDefaults.isEnabled ? "On" : "Off")
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Protection")
                } footer: {
                    Text("These options apply to the browser of every silo that still uses the defaults. Change one in a silo's editor to give that silo its own copy.")
                }

                Section {
                    NavigationLink {
                        StorageView()
                            .environmentObject(store)
                    } label: {
                        Text("Manage Storage")
                    }
                } header: {
                    Text("Storage")
                } footer: {
                    Text("See how much room each silo takes, then clear caches or all of its data.")
                }

                Section {
                    NavigationLink {
                        DefaultSiloView()
                            .environmentObject(store)
                    } label: {
                        HStack {
                            Text("Default Silo")
                            Spacer()
                            Text(store.defaultSilo?.name ?? "Not set")
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Default Silo")
                } footer: {
                    Text("Every link you tap in another app, and the search bar on the Silos screen, open in this silo. It keeps its own cookies, storage, proxy, locale, language, time zone and user agent, separate from every other silo.")
                }

                Section {
                    Button {
                        showProxies = true
                    } label: {
                        HStack {
                            Text("Proxies")
                            Spacer()
                            Text("\(store.proxies.count)")
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                } header: {
                    Text("Connection")
                } footer: {
                    Text("Add proxies here, then tick the ones a silo uses under Connection in the silo editor. A silo left alone uses this device's connection.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showProxies) {
                ProxyListView()
                    .environmentObject(store)
            }
        }
    }

}
