import SwiftUI

@main
struct SiloApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store = SiloStore()

    var body: some Scene {
        WindowGroup {
            RootView(initial: store.homeSection, sync: store.sync)
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase) { _, phase in
                    // A note is written shortly after typing stops; leaving the
                    // app writes whatever is still waiting. The Cellu shelf is
                    // written the same way: its own save is queued, and the
                    // system may stop the app before that queue runs.
                    if phase != .active {
                        store.flushNotes()
                        store.flushBooks()
                    }
                    // Coming back to the app is the moment to catch up with the
                    // account: another device may have changed the shelf. It is
                    // also when the phone's VPN may have been moved to another
                    // country, so where this connection exits is looked at again.
                    if phase == .active {
                        store.sync.start()
                        store.detectDirectRegion()
                    }
                }
        }
    }
}
