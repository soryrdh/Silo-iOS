import SwiftUI

/// "Test this Cellu": reads one Cellu the way a page reads it, and says whether
/// the identity it gets has been handed out before.
struct SelfCheckView: View {
    let silo: Silo
    let proxy: ProxySettings?
    /// Where this phone's own connection exits, so a book without a proxy is
    /// read with the persona its pages get.
    let directRegion: ProxyRegion?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: SiloStore
    @StateObject private var check: CelluCheck

    init(silo: Silo, proxy: ProxySettings?, directRegion: ProxyRegion? = nil) {
        self.silo = silo
        self.proxy = proxy
        self.directRegion = directRegion
        _check = StateObject(wrappedValue: CelluCheck(silo: silo, proxy: proxy, directRegion: directRegion))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    verdict
                } header: {
                    Text("Verdict")
                } footer: {
                    Text("A visitor ID is a fingerprint of the browser: the same ID on two Cellus means a site counts them as one visitor.")
                }

                Section("Exit") {
                    row("Proxy", proxy?.isUsable == true ? proxy?.summary ?? "none" : "this device")
                    // A proxy ticked on two Cellus is one network to a site such
                    // as AWS WAF, whether or not the other Cellu was checked yet
                    // (build 93).
                    if let warning = store.sharedActiveProxyWarning(for: silo) {
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    // Two Cellus on one exit address or one ASN are one network
                    // to a site, even when the visitor IDs differ (build 93).
                    if let sameExit = check.sameExit, let address = check.exit?.ip {
                        Label("Shared exit: \(sameExit.name) also leaves from \(address). A site can join them by the address.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let network = check.sameNetwork {
                        Label("Shared network: \(network.entry.name) also leaves from \(network.shared). A site can join them by the ASN or address block.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let exit = check.exit {
                        row("Address", exit.ip ?? "not reported")
                        row("Country", exit.countryName.map { "\($0) (\(exit.countryCode))" } ?? exit.countryCode)
                        if let comparison = check.clockVsExit {
                            clockVsExitRow(comparison)
                        } else if check.report != nil {
                            row("Clock vs exit", "Not compared: the page did not report a time zone.")
                        }
                        if let comparison = check.languageVsExit {
                            languageVsExitRow(comparison)
                        } else if check.report != nil {
                            row("Language vs exit", "Not compared: the exit country has no language set.")
                        }
                    } else if let message = check.exitMessage {
                        row("Address", message)
                    } else {
                        row("Address", "reading…")
                    }
                }

                if let report = check.report {
                    Section {
                        ForEach(report.signals, id: \.self) { signal in
                            row(signal.k, signal.v)
                        }
                    } header: {
                        Text("What a page reads")
                    } footer: {
                        Text("Read by FingerprintJS 5.3.0, the free open-source agent: it runs inside the app and sends nothing away.")
                    }
                } else {
                    Section("What a page reads") {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(check.phase == .reading ? "Reading this Cellu…" : "Not read yet.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Test this Cellu")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear {
            let silo = self.silo
            check.onDisagreement = { [weak store = self.store] exit in
                store?.adoptMeasuredExit(exit, for: silo)
            }
            check.start()
        }
    }

    @ViewBuilder
    private var verdict: some View {
        switch check.phase {
        case .reading:
            HStack(spacing: 10) {
                ProgressView()
                Text("Reading…")
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        case .done:
            if !check.isSettled {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Finishing…")
                }
            } else if let repeatVisitor = check.repeatVisitor {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Repeat visitor", systemImage: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red)
                        .font(.headline)
                    Text("This Cellu has the same visitor ID as \(repeatVisitor.name), checked \(repeatVisitor.at.formatted(date: .abbreviated, time: .shortened)).")
                        .font(.subheadline)
                    Text(check.report?.visitorId ?? "")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Button {
                        store.giveNewIdentity(to: silo)
                        dismiss()
                    } label: {
                        Label("Give this Cellu a new identity", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.borderless)
                }
            } else if let retired = check.retiredVisitor {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Retired visitor ID", systemImage: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red)
                        .font(.headline)
                    Text("\(retired.name) wore this visitor ID before it took a new identity. The ID is retired, so a site counts it as the same visitor.")
                        .font(.subheadline)
                    Text(check.report?.visitorId ?? "")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Button {
                        store.giveNewIdentity(to: silo)
                        dismiss()
                    } label: {
                        Label("Give this Cellu a new identity", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.borderless)
                }
            } else if let shared = check.matches.firstSharedDetail {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Shared \(shared.detail)", systemImage: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red)
                        .font(.headline)
                    Text("\(shared.entry.name) answers with the same \(shared.detail). A page joins two Cellus on any detail they share, even from another address.")
                        .font(.subheadline)
                    Button {
                        store.giveNewIdentity(to: silo)
                        dismiss()
                    } label: {
                        Label("Give this Cellu a new identity", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.borderless)
                }
            } else if let sameExit = check.sameExit, let address = check.exit?.ip {
                VStack(alignment: .leading, spacing: 6) {
                    Label("New visitor, same address", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.headline)
                    Text("The visitor ID is new, but \(sameExit.name) also leaves from \(address). A site can still join them by the address.")
                        .font(.subheadline)
                }
            } else if let network = check.sameNetwork {
                VStack(alignment: .leading, spacing: 6) {
                    Label("New visitor, same network", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.headline)
                    Text("The visitor ID is new, but \(network.entry.name) also leaves from \(network.shared). A site can still join them by the network. Give one of them another proxy.")
                        .font(.subheadline)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Label("New visitor", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                        .font(.headline)
                    Text("No other Cellu on this app has this visitor ID.")
                        .font(.subheadline)
                    if let id = check.report?.visitorId {
                        Text(id)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// The clock against the exit, in one line: a green Matches, or a red
    /// MISMATCH with both sides named. A mismatch is the one thing a page can
    /// set against the IP it read, so it is a flag and not a footnote (build
    /// #75).
    @ViewBuilder
    private func clockVsExitRow(_ comparison: ClockExitComparison) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Clock vs exit")
                .font(.caption)
                .foregroundStyle(.secondary)
            if comparison.agrees {
                Label("Matches", systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.green)
            } else {
                Label("MISMATCH", systemImage: "exclamationmark.octagon.fill")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.red)
            }
            Text(comparison.summary)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The language against the exit, in one line: a green Matches, or a red
    /// MISMATCH with both sides named (build #76).
    @ViewBuilder
    private func languageVsExitRow(_ comparison: LanguageExitComparison) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Language vs exit")
                .font(.caption)
                .foregroundStyle(.secondary)
            if comparison.agrees {
                Label("Matches", systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.green)
            } else {
                Label("MISMATCH", systemImage: "exclamationmark.octagon.fill")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.red)
            }
            Text(comparison.summary)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }
}
