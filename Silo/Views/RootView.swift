import SwiftUI

/// The app in two sections — the shelf of books and the notes. Settings decides
/// which one opens first; from either one, a button in the corner opens the
/// other. Work that has to happen at launch lives here rather than in the shelf,
/// because the shelf is not always the screen the app starts on.
struct RootView: View {
    @EnvironmentObject private var store: SiloStore
    @State private var section: HomeSection
    /// A link handed to Silo by another app, waiting for the shelf to read it.
    @State private var incoming: String?
    @State private var showLogin = false

    init(initial: HomeSection) {
        _section = State(initialValue: initial)
    }

    var body: some View {
        Group {
            switch section {
            case .books:
                SiloListView(section: $section, incoming: $incoming)
            case .notes:
                NotesView(section: $section)
            }
        }
        .onOpenURL { url in
            // A link is browsed where the books are, so the shelf is the
            // section a handed-over link lands in.
            incoming = url.absoluteString
            section = .books
        }
        .fullScreenCover(isPresented: $showLogin) {
            LoginView(sync: store.sync)
        }
        // The first frame is where the work that needs WebKit starts: a launch
        // must not be waiting on any of it, whichever section comes first.
        .onAppear {
            store.startPostLaunchWork()
            store.sync.start()
            // A new install meets the account page once. It can be skipped,
            // and Settings has the same page under Sync.
            if !UserDefaults.standard.bool(forKey: "silo.accountPrompted") {
                UserDefaults.standard.set(true, forKey: "silo.accountPrompted")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    showLogin = true
                }
            }
        }
    }
}
