import SwiftUI

/// The notes section: a list of notes, each opened to be read or edited. A link
/// in a note becomes a book of its own inside Silo, so it never leaves the app.
struct NotesView: View {
    @EnvironmentObject private var store: SiloStore
    @Environment(\.dismiss) private var dismiss
    @State private var path: [UUID] = []
    @State private var opened: OpenedLink?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    if store.notes.isEmpty {
                        Text("No notes yet. Tap the pencil to paste a note or a link.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.notes) { note in
                        Button {
                            path.append(note.id)
                        } label: {
                            NoteRow(note: note)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                store.removeNote(note)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                } footer: {
                    Text("Open a note to read or edit it. A link in a note opens as a new book inside Silo, so it never leaves the app.")
                }
            }
            .navigationTitle("Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        // A new note is opened straight away, so pasting is
                        // one tap from the shelf.
                        let note = store.addNote()
                        path.append(note.id)
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("New note")
                }
            }
            .navigationDestination(for: UUID.self) { id in
                NoteDetailView(noteID: id) { url in
                    opened = OpenedLink(silo: store.book(for: url), url: url)
                }
            }
        }
        // The book covers the notes while it is open and comes back to the
        // note it was opened from, which stays where it was.
        .fullScreenCover(item: $opened) { link in
            BrowserScreen(silo: link.silo, store: store, initialURL: link.url.absoluteString)
        }
    }
}

/// The new book a tapped link opens as.
private struct OpenedLink: Identifiable {
    let id = UUID()
    let silo: Silo
    let url: URL
}

private struct NoteRow: View {
    let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(note.heading)
                .font(.body.weight(.medium))
                .lineLimit(1)
            Text(note.preview)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            if !note.links.isEmpty {
                Label(note.links.count == 1 ? "1 link" : String(note.links.count) + " links",
                      systemImage: "link")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .padding(.vertical, 2)
    }
}

/// One note, read and edited in place. Both fields write straight into the
/// store, so the text is saved as it is typed and always reads back what was
/// typed last, never an older copy.
private struct NoteDetailView: View {
    let noteID: UUID
    let openLink: (URL) -> Void

    @EnvironmentObject private var store: SiloStore
    @Environment(\.dismiss) private var dismiss

    private var note: Note? { store.notes.first { $0.id == noteID } }
    private var links: [NoteLink] { note?.links ?? [] }

    var body: some View {
        Form {
            Section("Title") {
                TextField("Optional", text: Binding(
                    get: { note?.title ?? "" },
                    set: { store.updateNote(noteID, title: $0) }))
            }

            Section {
                TextEditor(text: Binding(
                    get: { note?.text ?? "" },
                    set: { store.updateNote(noteID, text: $0) }))
                    .frame(minHeight: 220)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Note")
            } footer: {
                Text("Paste text or links. A link appears below as soon as its address is complete.")
            }

            Section {
                if links.isEmpty {
                    Text("No links in this note.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(links) { link in
                        Button {
                            openLink(link.url)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "book")
                                    .foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(link.host)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(link.label)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            } header: {
                Text("Links")
            } footer: {
                Text("Opens the address as a new book inside Silo. Nothing is handed to another app.")
            }
        }
        .navigationTitle(note?.heading ?? "Note")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) {
                    if let note = note { store.removeNote(note) }
                    dismiss()
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Delete note")
            }
        }
    }
}
