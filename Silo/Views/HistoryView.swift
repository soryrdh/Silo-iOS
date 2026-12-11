import SwiftUI

/// The pages one Cellu has visited, newest first.
///
/// The list belongs to the Cellu, not to the app: two Cellus never share a
/// history, and a Cellu that is deleted takes its list with it.
struct HistoryView: View {
    let silo: Silo
    /// Opens a page in the Cellu behind the sheet.
    let open: (String) -> Void

    @EnvironmentObject private var store: SiloStore
    @Environment(\.dismiss) private var dismiss
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            Group {
                let entries = store.history(for: silo)
                if entries.isEmpty {
                    ContentUnavailableView("No history yet",
                                           systemImage: "clock",
                                           description: Text("Pages you visit in this Cellu appear here."))
                } else {
                    List(entries) { entry in
                        Button {
                            open(entry.url)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.label)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Text(entry.host)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Clear", role: .destructive) { showClearConfirm = true }
                        .disabled(store.history(for: silo).isEmpty)
                }
            }
            .confirmationDialog("Clear this Cellu's history?",
                                isPresented: $showClearConfirm,
                                titleVisibility: .visible) {
                Button("Clear history", role: .destructive) {
                    store.clearHistory(for: silo)
                }
            }
        }
    }
}
