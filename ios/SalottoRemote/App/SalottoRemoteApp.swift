import AppIntents
import SwiftUI

@main
struct SalottoRemoteApp: App {
    @State private var store = RemoteStore()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        SalottoAppShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(store)
                .preferredColorScheme(store.preferredColorScheme)
                .onChange(of: scenePhase, initial: true) { _, newPhase in
                    store.setSceneActive(newPhase == .active)
                }
                .onOpenURL { url in
                    store.handleIncomingURL(url)
                }
        }
    }
}
