import SwiftUI

@main
struct PhanAnhKhoiApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var player = PlayerStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(player)
                .onChange(of: scenePhase) { _, phase in
                    if phase != .active { player.saveForBackground() }
                }
                .task {
                    #if DEBUG
                    await player.loadUITestFixtureIfRequested()
                    #endif
                }
        }
    }
}
