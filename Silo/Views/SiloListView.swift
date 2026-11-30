import SwiftUI

struct HomeRoute: Hashable {
    let silo: Silo
    let startURL: String?
}

struct SiloListView: View {
    @EnvironmentObject private var store: SiloStore
    @State private var path: [HomeRoute] = []
    @State private var newSilo: Silo?
    @State private var editingSilo: Silo?
    @State private var showSettings = false
    @State private var showJump = false
    @State private var query = ""

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Color.black.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        header

                        if store.silos.isEmpty {
                            Text("No silos yet. Tap + to make one.")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.5))
                                .padding(.top, 40)
                        } else {
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                                ForEach(store.silos) { silo in
                                    NavigationLink(value: HomeRoute(silo: silo, startURL: nil)) {
                                        SiloCard(silo: silo, proxy: store.proxy(for: silo))
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button {
                                            editingSilo = silo
                                        } label: {
                                            Label("Edit", systemImage: "slider.horizontal.3")
                                        }
                                        Button(role: .destructive) {
                                            // Let the menu close before the
                                            // card it belongs to disappears.
                                            DispatchQueue.main.async {
                                                store.remove(silo)
                                            }
                                        } label: {
                                            Label("Delete", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
                    .padding(.bottom, 16)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .bottom) { bottomBar }
            .navigationDestination(for: HomeRoute.self) { route in
                BrowserScreen(silo: route.silo, store: store, initialURL: route.startURL)
            }
            .sheet(item: $newSilo) { draft in
                SiloEditorView(title: "New Silo", silo: draft, proxies: store.proxies,
                               directRegion: store.directRegion, isNew: true) { saved in
                    store.add(saved)
                }
            }
            .sheet(item: $editingSilo) { draft in
                SiloEditorView(title: "Edit Silo", silo: draft, proxies: store.proxies,
                               directRegion: store.directRegion) { saved in
                    store.update(saved)
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .environmentObject(store)
            }
            .sheet(isPresented: $showJump) {
                jumpSheet
            }
            .onOpenURL { url in
                handleIncoming(url)
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center) {
            Text("Silos")
                .font(.system(size: 40, weight: .bold))
                .foregroundStyle(.white)

            Spacer()

            HStack(spacing: 12) {
                CircleButton(systemName: "plus") {
                    newSilo = Silo(name: "Silo \(store.silos.count + 1)",
                                   colorHex: SiloPalette.colors[store.silos.count % SiloPalette.colors.count],
                                   homeURL: "https://duckduckgo.com")
                }
                CircleButton(systemName: "gearshape") {
                    showSettings = true
                }
            }
        }
        .padding(.top, 6)
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.white.opacity(0.45))

                TextField("Search or enter address", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.webSearch)
                    .submitLabel(.go)
                    .foregroundStyle(.white)
                    .onSubmit { search() }
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            .background(Capsule().fill(Color(white: 0.12)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.07)))

            Button {
                showJump = true
            } label: {
                Text("\(store.silos.count)")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(white: 0.12)))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.07)))
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 4)
    }

    private var jumpSheet: some View {
        NavigationStack {
            List {
                ForEach(store.silos) { silo in
                    Button {
                        showJump = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            path.append(HomeRoute(silo: silo, startURL: nil))
                        }
                    } label: {
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color(hex: silo.colorHex))
                                .frame(width: 28, height: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(silo.name)
                                Text(URL(string: silo.homeURL)?.host ?? silo.homeURL)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Open a silo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showJump = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - Opening links

    /// A link handed over by another app (Silo is set as the default browser,
    /// or a link was opened in Silo) opens straight in the Quick Silo.
    private func handleIncoming(_ url: URL) {
        newSilo = nil
        editingSilo = nil
        showSettings = false
        showJump = false
        open(url.absoluteString)
    }

    private func open(_ destination: String) {
        guard let silo = store.externalSilo else { return }
        path.append(HomeRoute(silo: silo, startURL: destination))
    }

    private func search() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        query = ""
        open(trimmed)
    }
}

// MARK: - Pieces

private struct CircleButton: View {
    let systemName: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(Circle().fill(Color(white: 0.14)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }
}

struct SiloCard: View {
    let silo: Silo
    let proxy: ProxySettings?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                flag
                Spacer(minLength: 2)
                Text(proxy?.name ?? "Local")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            Spacer(minLength: 2)

            Image(systemName: "globe")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Color(hex: silo.colorHex))

            Spacer(minLength: 2)

            Text(silo.name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(URL(string: silo.homeURL)?.host ?? silo.homeURL)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .frame(height: 112)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: silo.colorHex).opacity(0.30), Color(white: 0.08)],
                                     startPoint: .top, endPoint: .bottom))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.06))
        )
    }

    @ViewBuilder
    private var flag: some View {
        if let emoji = flagEmoji {
            Text(emoji)
                .font(.system(size: 14))
        } else {
            Image(systemName: "wifi")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.4))
        }
    }

    private var flagEmoji: String? {
        guard let code = proxy?.region?.countryCode, code.count == 2 else { return nil }
        let base: UInt32 = 127397
        var emoji = ""
        for scalar in code.uppercased().unicodeScalars {
            guard let flag = UnicodeScalar(base + scalar.value) else { return nil }
            emoji.unicodeScalars.append(flag)
        }
        return emoji
    }
}
