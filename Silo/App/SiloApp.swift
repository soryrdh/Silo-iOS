import SwiftUI

@main
struct SiloApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store = SiloStore()

    var body: some Scene {
        WindowGroup {
            SiloListView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase) { _, phase in
                    // A note is written shortly after typing stops; leaving the
                    // app writes whatever is still waiting.
                    if phase != .active { store.flushNotes() }
                }
        }
    }
}
