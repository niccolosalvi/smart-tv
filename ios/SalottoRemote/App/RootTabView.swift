import SwiftUI

enum AppTab: Hashable {
    case remote
    case channels
    case guide
    case system
}

/// Struttura di navigazione principale con Tab Bar flottante Liquid Glass (iOS 26),
/// minimizzazione allo scorrimento e barra accessoria inferiore sempre raggiungibile.
struct RootTabView: View {
    @Environment(RemoteStore.self) private var store
    @State private var selectedTab: AppTab = .remote

    var body: some View {
        @Bindable var bindableStore = store

        TabView(selection: $selectedTab) {
            Tab("Telecomando", systemImage: "av.remote.fill", value: AppTab.remote) {
                RemoteView(
                    onOpenChannels: { selectedTab = .channels },
                    onOpenGuide: { selectedTab = .guide }
                )
            }

            Tab("Canali", systemImage: "tv.fill", value: AppTab.channels) {
                ChannelsView(onOpenFullGuide: { selectedTab = .guide })
            }

            Tab("Palinsesto", systemImage: "calendar.day.timeline.left", value: AppTab.guide) {
                PalinsestoView()
            }

            Tab("Sistema", systemImage: "server.rack", value: AppTab.system) {
                SystemView()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory {
            MiniRemoteAccessoryView()
        }
        .sensoryFeedback(
            .impact(flexibility: .soft, intensity: 0.7),
            trigger: store.hapticCounter
        )
        .sheet(isPresented: $bindableStore.showServerSetup) {
            ServerSetupSheet()
        }
    }
}
