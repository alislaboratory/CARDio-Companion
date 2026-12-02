import SwiftUI

@main
struct CARDioCompanionApp: App {
    @State private var link = CardLink(sessions: SessionStore())
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(link)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active { link.start() }
                    if phase == .background { link.suspend() }
                }
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            Tab("Live", systemImage: "waveform.path.ecg") { LiveView() }
            Tab("History", systemImage: "clock.arrow.circlepath") { HistoryView() }
            Tab("Card", systemImage: "creditcard") { DeviceView() }
        }
    }
}
