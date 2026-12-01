import SwiftUI

struct ProxyListView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: SiloStore
    @State private var editing: ProxySettings?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if store.proxies.isEmpty {
                        Text("No proxies yet.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.proxies) { proxy in
                        Button {
                            editing = proxy
                        } label: {
                            ProxyRow(proxy: proxy)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                store.removeProxy(proxy)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                } footer: {
                    Text("Each Cellu can use a different proxy, so every Cellu gets its own exit address. A proxy that asks for a sign-in takes a username and password; one that authorises by IP address leaves them empty.")
                }
            }
            .navigationTitle("Proxies")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editing = ProxySettings(name: "Proxy \(store.proxies.count + 1)")
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(item: $editing) { draft in
                NavigationStack {
                    ProxyEditorView(proxy: draft) { saved in
                        if store.proxies.contains(where: { $0.id == saved.id }) {
                            store.updateProxy(saved)
                        } else {
                            store.addProxy(saved)
                        }
                    }
                }
            }
        }
    }
}

private struct ProxyRow: View {
    let proxy: ProxySettings

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: proxy.needsAuthentication ? "lock.shield.fill" : "network")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.blue))

            VStack(alignment: .leading, spacing: 3) {
                Text(proxy.name)
                    .font(.body.weight(.medium))
                Text(proxy.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Text(proxy.region?.countryCode ?? "—")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
    }
}

struct ProxyEditorView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var proxy: ProxySettings
    @State private var detecting = false
    @State private var message: String?
    private let onSave: (ProxySettings) -> Void

    private let protocols = ProxyProtocolKind.allCases

    init(proxy: ProxySettings, onSave: @escaping (ProxySettings) -> Void) {
        _proxy = State(initialValue: proxy)
        self.onSave = onSave
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $proxy.name)
            }

            Section {
                Picker("Protocol", selection: $proxy.kind) {
                    ForEach(protocols) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .onChange(of: proxy.kind) { _, newValue in
                    proxy.port = newValue.defaultPort
                }
                TextField("Host", text: $proxy.host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                TextField("Port", value: $proxy.port, format: .number)
                    .keyboardType(.numberPad)
            } header: {
                Text("Server")
            } footer: {
                Text("SOCKS5 or an HTTP CONNECT proxy.")
            }

            Section {
                TextField("Username", text: Binding(
                    get: { proxy.username ?? "" },
                    set: { proxy.username = $0.isEmpty ? nil : $0 }))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: Binding(
                    get: { proxy.password ?? "" },
                    set: { proxy.password = $0.isEmpty ? nil : $0 }))
            } header: {
                Text("Authentication")
            } footer: {
                Text("Only for proxies that ask for a sign-in. Leave both empty when the proxy authorises by IP address.")
            }

            Section {
                LabeledContent("Exit region", value: proxy.regionLabel)
                if let zone = proxy.region?.timeZoneIdentifier {
                    LabeledContent("Time zone", value: zone)
                }
                Button {
                    detect()
                } label: {
                    if detecting {
                        HStack {
                            ProgressView()
                            Text("Checking the proxy…")
                        }
                    } else {
                        Text("Detect exit region")
                    }
                }
                .disabled(detecting || !proxy.isUsable)
            } header: {
                Text("Location")
            } footer: {
                Text("Connects through the proxy once and reads the country it exits from. Cellu set to match their connection take this country's time zone, language and locale from it.")
            }

            if let message {
                Section {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(proxy.name.isEmpty ? "Proxy" : proxy.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    onSave(proxy)
                    dismiss()
                }
                .disabled(!proxy.isUsable)
            }
        }
    }

    private func detect() {
        detecting = true
        message = nil
        ProxyProbe.detect(proxy) { result in
            detecting = false
            switch result {
            case .success(let region):
                proxy.region = region
                proxy.lastChecked = Date()
                message = "Exits from \(region.countryName ?? region.countryCode)"
                    + (region.timeZoneIdentifier.map { " (\($0))" } ?? "")
                onSave(proxy)
            case .failure(let error):
                message = error.message
            }
        }
    }
}
