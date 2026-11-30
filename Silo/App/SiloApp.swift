import SwiftUI

@main
struct SiloApp: App {
    @StateObject private var store = SiloStore()

    var body: some Scene {
        WindowGroup {
            SiloListView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }
}
