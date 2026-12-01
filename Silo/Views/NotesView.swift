import SwiftUI

/// The notes section: notes that are typed in place, and notes that are a set
/// of links read and opened as books. A link never leaves the app.
struct NotesView: View {
    /// Which section the app is showing, so the books button can hand over.
    @Binding var section: HomeSection

    @EnvironmentObject private var store: SiloStore
    @State private var path: [UUID] = []
    @State private var opened: OpenedLink?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    if store.notes.isEmpty {
                        Text("No notes yet. Tap the pencil to start a note or to save a set of links.")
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
                    Text("A note is typed in place. A links note is read as links and saved from its editor; tapping one opens a new book inside Silo, so nothing leaves the app.")
                }
            }
            .navigationTitle("Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        section = .books
                    } label: {
                        Image(systemName: "books.vertical")
                    }
                    .accessibilityLabel("Books")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { create(.note) } label: {
                            Label("Note", systemImage: "note.text")
                        }
                        Button { create(.links) } label: {
                            Label("Links", systemImage: "link")
                        }
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("New note")
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if store.notes.first(where: { $0.id == id })?.isLinks == true {
                    LinksNoteView(noteID: id, openLink: open)
                } else {
                    TextNoteView(noteID: id, openLink: open)
                }
            }
        }
        // The book covers the notes while it is open and comes back to the
        // note it was opened from, which stays where it was.
        .fullScreenCover(item: $opened) { link in
            BrowserScreen(silo: link.silo, store: store, initialURL: link.url.absoluteString)
        }
    }

    private func create(_ kind: NoteKind) {
        // A new note is opened straight away, so pasting is one tap away.
        let note = store.addNote(kind: kind)
        path.append(note.id)
    }

    /// Every tap makes a book of its own, so a link is never reused.
    private func open(_ url: URL) {
        opened = OpenedLink(silo: store.book(for: url), url: url)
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
            if note.isLinks {
                Label(linkCount, systemImage: "link")
                    .font(.caption2)
                    .foregroundStyle(.tint)
            } else if !note.links.isEmpty {
                Label(linkCount, systemImage: "link")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .padding(.vertical, 2)
    }

    private var linkCount: String {
        note.links.count == 1 ? "1 link" : String(note.links.count) + " links"
    }
}

/// One link drawn as the link it is: highlighted, and tapped to open.
private struct LinkChip: View {
    let link: NoteLink

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "link")
                .font(.system(size: 15, weight: .semibold))
            VStack(alignment: .leading, spacing: 2) {
                Text(link.host)
                    .font(.body.weight(.semibold))
                Text(link.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Image(systemName: "arrow.up.forward.app")
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(.tint)
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.accentColor.opacity(0.16))
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// A text note: both fields write straight into the store, so the text is
/// saved as it is typed and always reads back what was typed last.
private struct TextNoteView: View {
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
                            LinkChip(link: link)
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

/// A links note: opened as the links it holds. The pencil opens an editor, and
/// Save turns what was pasted back into tappable links.
private struct LinksNoteView: View {
    let noteID: UUID
    let openLink: (URL) -> Void

    @EnvironmentObject private var store: SiloStore
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var draft = ""

    private var note: Note? { store.notes.first { $0.id == noteID } }
    private var links: [NoteLink] { note?.links ?? [] }

    var body: some View {
        Form {
            Section {
                if editing {
                    TextEditor(text: $draft)
                        .frame(minHeight: 220)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } else if links.isEmpty {
                    Text("No links saved yet. Tap the pencil to paste some.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(links) { link in
                        Button {
                            openLink(link.url)
                        } label: {
                            LinkChip(link: link)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } header: {
                Text(editing ? "Edit links" : "Links")
            } footer: {
                Text(editing ? "One link per line. Saving turns each one into a link you can tap."
                     : "Tap a link to open it in a new book every time. Nothing leaves Silo.")
            }
        }
        .navigationTitle(editing ? "Edit links" : (note?.heading ?? "Links"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if editing {
                    Button("Cancel") { editing = false }
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                } else {
                    Button {
                        draft = note?.text ?? ""
                        editing = true
                    } label: {
                        Image(systemName: "pencil")
                    }
                    .accessibilityLabel("Edit links")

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

    /// Saving keeps only the links, one address per line, so the note reopens
    /// as the same list and can be edited again.
    private func save() {
        let found = NoteLink.all(in: draft)
        store.updateNote(noteID, text: found.map { $0.url.absoluteString }.joined(separator: "\n"))
        editing = false
    }
}
