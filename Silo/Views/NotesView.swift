import SwiftUI
import UIKit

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
                        Text("No notes yet.")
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
                }
            }
            .navigationTitle("Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        section = .books
                    } label: {
                        // Drawn fully transparent, as the owner asked: the button
                        // still sits in the same place, still opens the shelf,
                        // and still names itself to VoiceOver, but nothing shows
                        // on the Notes screen. The whole button is transparent,
                        // not only the icon (build 89): on iOS 26 the toolbar
                        // glass drew around the transparent icon. The clear
                        // label of build 90 showed the button on the Notes
                        // screen again, so the owner said on 2026-12-19 to put
                        // this form back and not touch this button again until
                        // the owner says so.
                        Image(systemName: "books.vertical")
                    }
                    .buttonStyle(.plain)
                    .opacity(0)
                    .accessibilityLabel("Cellu")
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
                    TextNoteView(noteID: id)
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

/// The note's editor. `TextEditor` has no setting for its scroll bar, so this
/// is the same editor over `UITextView`, where the bar can be switched off. The
/// editor grows with its text instead of scrolling inside a fixed box, so a note
/// opens in full and the page around it does the scrolling.
private struct NoteTextEditor: UIViewRepresentable {
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    /// An editor that opens for typing asks for the keyboard itself, so the
    /// cursor is ready instead of waiting for a tap on the note.
    var takesFocus = false
    /// An empty note is still this tall. The editor fills that space, so the
    /// cursor starts at its top instead of sitting in the middle of a shorter
    /// text view centred in the row.
    var minimumHeight: CGFloat = 220

    func makeUIView(context: Context) -> UITextView {
        let view = Editor()
        view.wantsFocus = takesFocus
        context.coordinator.editor = view
        view.onAttach = { [weak coordinator = context.coordinator] scrollView in
            coordinator?.install(on: scrollView)
        }
        view.delegate = context.coordinator
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        view.textContainer.lineFragmentPadding = 0
        // No inner scrolling: the text view grows, and the note page scrolls.
        view.isScrollEnabled = false
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.keyboardType = keyboard
        view.showsVerticalScrollIndicator = false
        view.showsHorizontalScrollIndicator = false
        view.text = text
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
        view.keyboardType = keyboard
        // Form recycles its rows, so both are set again here.
        view.showsVerticalScrollIndicator = false
        view.showsHorizontalScrollIndicator = false
    }

    /// The whole note is laid out, so the row is as tall as the text in it and
    /// the page scrolls instead of the note.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? uiView.bounds.width
        guard width > 0 else { return nil }
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(fitted.height, minimumHeight))
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    /// The editor itself. Once it is in the note page it reports that page's
    /// scroll view, so a tap anywhere the note does not respond can be caught.
    final class Editor: UITextView {
        var onAttach: ((UIScrollView) -> Void)?

        /// Set for an editor that opens ready to type. It is cleared once the
        /// keyboard is up, so a keyboard the user dismissed stays down.
        var wantsFocus = false
        private var focusAttempts = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            if wantsFocus { takeFocus() }
            var view: UIView? = superview
            while let current = view {
                if let scrollView = current as? UIScrollView {
                    onAttach?(scrollView)
                    return
                }
                view = current.superview
            }
        }

        /// The cursor is put at the end of the text as soon as the note page
        /// has finished laying the editor out, so opening an editor is enough
        /// to start typing. The first attempt can land while the page is still
        /// sliding in, so it is tried again a moment later.
        private func takeFocus() {
            guard !isFirstResponder else {
                wantsFocus = false
                return
            }
            let delay = focusAttempts == 0 ? 0 : 0.1
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.wantsFocus, self.window != nil else { return }
                if self.becomeFirstResponder() {
                    self.wantsFocus = false
                    let end = self.endOfDocument
                    self.selectedTextRange = self.textRange(from: end, to: end)
                    return
                }
                self.focusAttempts += 1
                guard self.focusAttempts < 4 else {
                    self.wantsFocus = false
                    return
                }
                self.takeFocus()
            }
        }
    }

    /// Named so a recycled row's recogniser replaces the one before it instead
    /// of stacking up on the same note page.
    final class PageTap: UITapGestureRecognizer {}

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        weak var editor: UIView?

        private let text: Binding<String>
        private weak var installed: UIScrollView?

        init(text: Binding<String>) { self.text = text }

        /// One tap recogniser on the note page. It never eats a touch, so the
        /// links, the title field and the buttons still work; it only drops the
        /// keyboard when the tap lands somewhere the note does not respond.
        func install(on scrollView: UIScrollView) {
            guard installed !== scrollView else { return }
            installed = scrollView
            for old in scrollView.gestureRecognizers ?? [] where old is PageTap {
                scrollView.removeGestureRecognizer(old)
            }
            let tap = PageTap(target: self, action: #selector(pageTapped(_:)))
            tap.delegate = self
            tap.cancelsTouchesInView = false
            // A tap on the note reaches the editor straight away instead of
            // after the page has decided the touch was not a scroll, which is
            // what made the first tap look like it did nothing.
            scrollView.delaysContentTouches = false
            scrollView.addGestureRecognizer(tap)
        }

        /// Taps that land on the note's own editor are left entirely to it, so
        /// the first tap places the cursor where it was tapped instead of
        /// being taken as a tap on the page.
        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldReceive touch: UITouch) -> Bool {
            guard let editor, editor.window != nil else { return false }
            return !editor.bounds.contains(touch.location(in: editor))
        }

        @objc private func pageTapped(_ gesture: UITapGestureRecognizer) {
            guard let editor else { return }
            guard !editor.bounds.contains(gesture.location(in: editor)) else { return }
            UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }

        func textViewDidChange(_ textView: UITextView) {
            text.wrappedValue = textView.text
            // A longer or shorter note changes the row's height.
            textView.invalidateIntrinsicContentSize()
        }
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

    @EnvironmentObject private var store: SiloStore
    @Environment(\.dismiss) private var dismiss

    private var note: Note? { store.notes.first { $0.id == noteID } }

    var body: some View {
        Form {
            Section("Title") {
                TextField("Optional", text: Binding(
                    get: { note?.title ?? "" },
                    set: { store.updateNote(noteID, title: $0) }))
            }

            Section {
                NoteTextEditor(text: Binding(
                    get: { note?.text ?? "" },
                    set: { store.updateNote(noteID, text: $0) }))
            } header: {
                Text("Note")
            }
        }
        // The page scrolls without a bar over it, so the note reads as one piece
        // of text from the top of the screen to the bottom.
        .scrollIndicators(.hidden)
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
    @State private var openedEditor = false

    private var note: Note? { store.notes.first { $0.id == noteID } }
    private var links: [NoteLink] { note?.links ?? [] }

    var body: some View {
        Form {
            Section {
                if editing {
                    NoteTextEditor(text: $draft, keyboard: .URL, takesFocus: true)
                } else if links.isEmpty {
                    Text("No links saved yet.")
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
            }
        }
        .scrollIndicators(.hidden)
        // A links note with nothing in it opens ready to paste, so making a
        // link does not begin with a tap on the pencil.
        .onAppear { startEditingIfEmpty() }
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

    /// Only the first appearance counts: coming back from a link the note
    /// opened must not drop the user into the editor again.
    private func startEditingIfEmpty() {
        guard !openedEditor else { return }
        openedEditor = true
        guard links.isEmpty else { return }
        draft = note?.text ?? ""
        editing = true
    }

    /// Saving keeps only the links, one address per line, so the note reopens
    /// as the same list and can be edited again.
    private func save() {
        let found = NoteLink.all(in: draft)
        store.updateNote(noteID, text: found.map { $0.url.absoluteString }.joined(separator: "\n"))
        editing = false
    }
}
