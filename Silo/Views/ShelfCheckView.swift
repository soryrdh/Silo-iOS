import SwiftUI

/// "Check every Cellu": reads the whole shelf and says which Cellus a site
/// would count as one visitor. A repeat can be fixed from here.
struct ShelfCheckView: View {
    @EnvironmentObject private var store: SiloStore
    @Environment(\.dismiss) private var dismiss

    @StateObject private var check = ShelfCheck()
    @State private var fixing: UUID?

    /// Cellus whose assigned proxy is also assigned to another Cellu, named so
    /// the row can carry the warning before the check even finishes (build 93).
    private func sharedProxyLine(for id: UUID) -> String? {
        guard let silo = store.silos.first(where: { $0.id == id }) else { return nil }
        let warnings = store.sharedProxyWarnings(for: silo)
        return warnings.isEmpty ? nil : warnings.joined(separator: " ")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if check.rows.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Reading…")
                        }
                    } else {
                        ForEach(check.rows) { row in
                            rowView(row)
                        }
                    }
                } header: {
                    Text(check.finished ? summary : check.progress)
                } footer: {
                    Text("Each Cellu is read in its own web view with its own proxy, by the free FingerprintJS agent that is built into the app. Nothing leaves the phone. An identity a Cellu gives up is kept as retired, so it can never pass as new again.")
                }

                Section {
                    Button {
                        runCheck()
                    } label: {
                        Label(check.finished ? "Check again" : "Restart", systemImage: "arrow.clockwise")
                    }
                    .disabled(isRunning)
                } header: {
                    Text("Again")
                }
            }
            .navigationTitle("Every Cellu")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear {
            guard check.rows.isEmpty else { return }
            runCheck()
        }
    }

    private var isRunning: Bool { check.rows.contains { $0.verdict == .checking } }

    /// Both a live repeat and a retired identity need the same fix: another
    /// identity for this Cellu.
    private func needsFix(_ verdict: ShelfCheck.Row.Verdict) -> Bool {
        if case .repeatVisitor = verdict { return true }
        if case .retiredVisitor = verdict { return true }
        if case .sharedDetail = verdict { return true }
        return false
    }

    private var summary: String {
        if check.repeats == 0 {
            return "\(check.rows.count) Cellus, no repeat"
        }
        return "\(check.repeats) repeat\(check.repeats == 1 ? "" : "s") of \(check.rows.count)"
    }

    private func runCheck() {
        check.run(store.silos.filter { !$0.isTemporary },
                  proxyFor: { store.proxy(for: $0) },
                  directRegion: store.directRegion,
                  adopt: { silo, region in store.adoptMeasuredExit(region, for: silo) })
    }

    @ViewBuilder
    private func rowView(_ row: ShelfCheck.Row) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                icon(for: row)
                Text(row.name)
                    .font(.headline)
                Spacer()
                if let id = row.visitorID, row.verdict != .checking {
                    Text(String(id.prefix(8)))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            Text(text(for: row.verdict))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // The clock a page read against the country it leaves from. A
            // mismatch is a red MISMATCH flag with both sides named, so it is
            // seen here without opening the Cellu (build #75).
            if let clock = row.clock {
                if clock.agrees {
                    Text("Clock vs exit: \(clock.summary)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label(clock.summary, systemImage: "exclamationmark.octagon.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // The language a page read against the country it leaves from
            // (build #76).
            if let language = row.language {
                if language.agrees {
                    Text("Language vs exit: \(language.summary)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label(language.summary, systemImage: "exclamationmark.octagon.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let sharedProxy = sharedProxyLine(for: row.id) {
                Label(sharedProxy, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if needsFix(row.verdict) {
                Button {
                    fix(row)
                } label: {
                    if fixing == row.id {
                        HStack(spacing: 6) {
                            ProgressView()
                            Text("Handing out a new identity…")
                        }
                    } else {
                        Label("Give this Cellu a new identity", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .buttonStyle(.borderless)
                .disabled(fixing != nil)
            }
        }
        .padding(.vertical, 3)
    }

    /// One fix, then the shelf is read again: a new identity can only be called
    /// new once the same reading has said so.
    private func fix(_ row: ShelfCheck.Row) {
        guard let silo = store.silos.first(where: { $0.id == row.id }) else { return }
        fixing = row.id
        store.giveNewIdentity(to: silo)
        fixing = nil
        runCheck()
    }

    /// The row's icon. A green "new visitor" that also carries a clock
    /// mismatch is shown as a red flag instead: the verdict is about the
    /// visitor ID, the mismatch is about the exit, and both are read here.
    @ViewBuilder
    private func icon(for row: ShelfCheck.Row) -> some View {
        if row.clock?.agrees == false || row.language?.agrees == false, row.verdict == .new {
            Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red)
        } else {
            icon(for: row.verdict)
        }
    }

    @ViewBuilder
    private func icon(for verdict: ShelfCheck.Row.Verdict) -> some View {
        switch verdict {
        case .waiting:
            Image(systemName: "circle.dotted").foregroundStyle(.secondary)
        case .checking:
            ProgressView()
        case .new:
            Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
        case .repeatVisitor:
            Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red)
        case .retiredVisitor:
            Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red)
        case .sharedDetail:
            Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red)
        case .sameAddress:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .sameNetwork:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .failed:
            Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange)
        }
    }

    private func text(for verdict: ShelfCheck.Row.Verdict) -> String {
        switch verdict {
        case .waiting:
            return "Waiting."
        case .checking:
            return "Reading…"
        case .new:
            return "New visitor. No other Cellu on this app has this ID."
        case .repeatVisitor(let name):
            return "Same visitor as \(name). A site counts them as one."
        case .retiredVisitor(let name):
            return "This ID was \(name)'s before it took a new identity. It is retired, so a site still counts them as one."
        case .sharedDetail(let detail, let name):
            return "Same \(detail) as \(name). A site can join them on that, even from another address."
        case .sameAddress(let name):
            return "New visitor, but \(name) leaves from the same address. A site can join them by the address."
        case .sameNetwork(let name, let shared):
            return "New visitor, same network as \(name). Both leave from \(shared), so a site can join them by the network. Give one of them another proxy."
        case .failed(let message):
            return message
        }
    }
}
