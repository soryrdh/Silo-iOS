import Foundation
import SwiftUI

/// Storage: how much room the silos take, with cache and cookie flushing.
struct StorageView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: SiloStore

    @State private var sizes: [UUID: Int64] = [:]
    @State private var isLoading = true
    @State private var isClearing = false
    @State private var status: String?
    @State private var confirmClearCache = false
    @State private var confirmClearAll = false
    @State private var confirmDeleteAll = false

    private let cardColor = Color(white: 0.17)

    private var total: Int64 {
        store.silos.reduce(Int64(0)) { $0 + (sizes[$1.id] ?? 0) }
    }

    var body: some View {
        ZStack {
            Color(white: 0.10).ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    backButton
                        .padding(.bottom, 2)

                    Text("Storage")
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(.white)

                    totalSection
                    actionsSection
                    actionsFooter
                    silosSection
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { reload() }
        .confirmationDialog("Clear cached files from all books?",
                            isPresented: $confirmClearCache,
                            titleVisibility: .visible) {
            Button("Clear cache") {
                // Let the dialog finish dismissing before touching WebKit.
                DispatchQueue.main.async { clearCache() }
            }
        } message: {
            Text("Cookies and saved site data stay, so you stay signed in.")
        }
        .confirmationDialog("Clear all data from all books?",
                            isPresented: $confirmClearAll,
                            titleVisibility: .visible) {
            Button("Clear all data", role: .destructive) {
                DispatchQueue.main.async { clearAll() }
            }
        } message: {
            Text("Cookies, storage and caches are removed. Every book is signed out.")
        }
        .confirmationDialog("Delete all books?",
                            isPresented: $confirmDeleteAll,
                            titleVisibility: .visible) {
            Button("Delete all books", role: .destructive) {
                // Let the dialog finish dismissing before the shelf changes.
                DispatchQueue.main.async { deleteAllBooks() }
            }
        } message: {
            Text("Every book is taken off the shelf along with its cookies and storage. This cannot be undone.")
        }
    }

    // MARK: - Pieces

    private var backButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color(white: 0.22)))
        }
        .buttonStyle(.plain)
    }

    private var totalSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            label("Total")

            HStack {
                Text("Local Data Size")
                    .font(.system(size: 17))
                    .foregroundStyle(.white)
                Spacer()
                Text(isLoading ? "…" : sizeText(total))
                    .font(.system(size: 17))
                    .foregroundStyle(.white.opacity(0.55))
                    .monospacedDigit()
            }
            .padding(.horizontal, 16)
            .frame(height: 54)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardColor))
        }
    }

    private var actionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            label("Actions")

            VStack(spacing: 0) {
                Button {
                    confirmClearCache = true
                } label: {
                    Text("Clear All Cache")
                        .font(.system(size: 17))
                        .foregroundStyle(Color(red: 0.75, green: 0.55, blue: 1.0))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 54)
                        .padding(.horizontal, 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isClearing)

                Rectangle()
                    .fill(Color.white.opacity(0.12))
                    .frame(height: 1)
                    .padding(.leading, 16)

                Button {
                    confirmClearAll = true
                } label: {
                    Text("Clear All Data")
                        .font(.system(size: 17))
                        .foregroundStyle(Color(red: 1.0, green: 0.35, blue: 0.32))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 54)
                        .padding(.horizontal, 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isClearing)

                Rectangle()
                    .fill(Color.white.opacity(0.12))
                    .frame(height: 1)
                    .padding(.leading, 16)

                Button {
                    confirmDeleteAll = true
                } label: {
                    Text("Delete All Books")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color(red: 1.0, green: 0.30, blue: 0.27))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 54)
                        .padding(.horizontal, 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isClearing || store.silos.isEmpty)
            }
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardColor))
        }
    }

    private var actionsFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Clear cache keeps cookies but removes cached files and site data. Clear all data removes everything including cookies. Delete all books also takes the books off the shelf.")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)

            if isClearing {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                    Text("Clearing…")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.6))
                }
            } else if let status {
                Text(status)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(red: 0.30, green: 0.85, blue: 0.45))
            }
        }
        .padding(.horizontal, 2)
    }

    private var silosSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            label("Books")

            VStack(spacing: 0) {
                if store.silos.isEmpty {
                    Text("No books")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .frame(height: 54)
                }

                ForEach(store.silos) { silo in
                    if silo.id != store.silos.first?.id {
                        Rectangle()
                            .fill(Color.white.opacity(0.10))
                            .frame(height: 1)
                            .padding(.leading, 62)
                    }

                    HStack(spacing: 14) {
                        Image(systemName: "globe")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(Color(hex: silo.colorHex))
                            .frame(width: 32)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(silo.name)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(URL(string: silo.homeURL)?.host ?? silo.homeURL)
                                .font(.system(size: 13))
                                .foregroundStyle(.white.opacity(0.5))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        Text(sizes[silo.id].map(sizeText) ?? "…")
                            .font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.55))
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 70)
                }
            }
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardColor))
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white.opacity(0.55))
            .padding(.leading, 2)
    }

    private func sizeText(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 MB" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: bytes)
    }

    // MARK: - Work

    private func reload() {
        guard !store.silos.isEmpty else {
            isLoading = false
            return
        }
        isLoading = true
        var pending = store.silos.count
        for silo in store.silos {
            store.storageSize(for: silo) { bytes in
                sizes[silo.id] = bytes
                pending -= 1
                if pending == 0 { isLoading = false }
            }
        }
    }

    private func clearCache() {
        runClear(message: "Cache cleared") { silo, done in
            store.clearCache(for: silo, completion: done)
        }
    }

    private func clearAll() {
        runClear(message: "All data cleared") { silo, done in
            store.clearAllData(for: silo, completion: done)
        }
    }

    /// Deletes every book at once. The stores are emptied here and their files
    /// are deleted at the next launch, so nothing is pulled out from under a
    /// web view that is still closing — which is what made this crash.
    private func deleteAllBooks() {
        let count = store.silos.count
        guard count > 0 else { return }
        isClearing = true
        status = nil
        store.removeAll()
        sizes = [:]
        isClearing = false
        reload()
        let message = count == 1 ? "Book deleted" : "All books deleted"
        status = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            if status == message { status = nil }
        }
    }

    /// One silo at a time: WebKit finishes a per-store removal more reliably
    /// when it is not competing with several others.
    private func runClear(message: String,
                          _ work: @escaping (Silo, @escaping () -> Void) -> Void) {
        let silos = store.silos
        guard !silos.isEmpty else { return }
        isClearing = true
        status = nil
        var index = 0
        var next: (() -> Void)!
        next = {
            guard index < silos.count else {
                self.isClearing = false
                self.status = message
                self.sizes = [:]
                self.reload()
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    if self.status == message { self.status = nil }
                }
                return
            }
            let silo = silos[index]
            index += 1
            work(silo) { next() }
        }
        next()
    }
}
