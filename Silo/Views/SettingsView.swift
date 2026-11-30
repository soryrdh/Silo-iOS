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
                    Toggle("Anti-fingerprinting", isOn: fingerprintToggle(\.isEnabled))
                    Group {
                        Toggle("Randomise canvas", isOn: fingerprintToggle(\.randomizeCanvas))
                        Toggle("Obfuscate WebGL", isOn: fingerprintToggle(\.obfuscateWebGL))
                        Toggle("Obfuscate audio", isOn: fingerprintToggle(\.obfuscateAudio))
                        Toggle("Randomise screen size", isOn: fingerprintToggle(\.randomizeScreen))
                        Toggle("Spoof hardware", isOn: fingerprintToggle(\.spoofHardware))
                        Toggle("Obfuscate time zone", isOn: fingerprintToggle(\.obfuscateTimezone))
                        Toggle("Obfuscate locale", isOn: fingerprintToggle(\.obfuscateLocale))
                        Toggle("Obfuscate user agent", isOn: fingerprintToggle(\.obfuscateUserAgent))
                    }
                    .disabled(!store.fingerprintDefaults.isEnabled)
                } header: {
                    Text("Anti-fingerprinting")
                } footer: {
                    Text("New silos start with these settings. Each silo keeps its own copy, so open a silo's editor afterwards to change that one without affecting the others.")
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
                    Picker("Quick Silo", selection: quickSiloBinding) {
                        Text("Automatic (last used)").tag(UUID?.none)
                        ForEach(store.silos) { silo in
                            Text(silo.name).tag(UUID?.some(silo.id))
                        }
                    }
                } header: {
                    Text("Quick Silo")
                } footer: {
                    Text("Links you tap in other apps open in this silo, with its proxy, cookies and persona. The search bar on the Silos screen uses it too. Automatic picks the silo you browsed last.")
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
                    Text("Add proxies here, then pick one for a silo in the silo editor. A silo left alone uses this device's connection.")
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

    private var quickSiloBinding: Binding<UUID?> {
        Binding(get: { store.quickSiloID },
                set: { store.setQuickSilo($0) })
    }

    private func fingerprintToggle(_ keyPath: WritableKeyPath<FingerprintSettings, Bool>) -> Binding<Bool> {
        Binding(get: { store.fingerprintDefaults[keyPath: keyPath] },
                set: { value in
                    var settings = store.fingerprintDefaults
                    settings[keyPath: keyPath] = value
                    store.setFingerprintDefaults(settings)
                })
    }
}
