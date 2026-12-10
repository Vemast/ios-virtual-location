import SwiftUI

@main
struct PinLockApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = PinLockStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .task {
                    await store.runPollingLoop()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        store.handleSceneActive()
                    }
                }
        }
    }
}
