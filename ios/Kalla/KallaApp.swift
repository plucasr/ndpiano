import SwiftUI

@main
struct KallaApp: App {
    @StateObject private var client = RemoteClient()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(client)
                .preferredColorScheme(.dark)
        }
    }
}

/// Connection switchboard. Lives in a View — not in the App's `body` —
/// because the iOS 26+ scene-builder path may evaluate App-body closures off
/// the main thread, where reading the MainActor client traps (TestFlight
/// crash 48373EF6). View bodies are evaluated on main.
struct RootView: View {
    @EnvironmentObject private var client: RemoteClient
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if client.connectedPeerName != nil {
                MainView()
            } else {
                ConnectionView()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            Diagnostics.shared.log("scenePhase → \(phase.logName)")
            if phase == .active { client.resume() }
        }
    }
}

/// Nord brand palette (mirrors the macOS app).
enum NordColor {
    static let red = Color(red: 0.855, green: 0.0, blue: 0.07)   // #DA0012
    static let background = Color(red: 0.07, green: 0.07, blue: 0.08)
    static let card = Color(red: 0.11, green: 0.11, blue: 0.12)
    static let text = Color.white.opacity(0.92)
    static let subtext = Color.white.opacity(0.45)
}
