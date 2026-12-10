import SwiftUI

@main
struct PinLockApp: App {
    @StateObject private var store = PinLockStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
        }
    }
}
