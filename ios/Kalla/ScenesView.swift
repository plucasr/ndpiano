import SwiftUI
import NordRemoteKit

/// Connected root: header (disconnect, Mac name, prev/next) above three tabs —
/// Scenes (default), Collections, Mixer — with a loading overlay on top.
/// Fullscreen mode drops the header and tab bar for stage use: only the
/// scene tiles and a small floating button to exit.
struct MainView: View {
    @EnvironmentObject private var client: RemoteClient
    @State private var fullscreen = false
    @State private var showFullscreenMixer = false

    var body: some View {
        ZStack {
            NordColor.background.ignoresSafeArea()
            if fullscreen {
                ScenesView()
                    // Reserve a slim strip at the top for the floating buttons,
                    // so they never overlap the first row of tiles.
                    .padding(.top, 48)
                    .overlay(alignment: .topLeading) {
                        HStack(spacing: 8) {
                            fullscreenButton(systemName: "xmark") { fullscreen = false }
                            fullscreenButton(systemName: "slider.vertical.3") { showFullscreenMixer = true }
                        }
                        .padding(.leading, 12)
                        .padding(.top, 8)
                    }
                    .ignoresSafeArea(edges: .bottom)
                    .sheet(isPresented: $showFullscreenMixer) {
                        NavigationStack {
                            MixerView()
                                .toolbar {
                                    ToolbarItem(placement: .topBarLeading) {
                                        Button { showFullscreenMixer = false } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.title3)
                                                .foregroundStyle(NordColor.subtext)
                                        }
                                    }
                                }
                        }
                        .presentationDetents([.medium])
                        .presentationDragIndicator(.visible)
                        .presentationBackground(NordColor.background)
                    }
            } else {
                VStack(spacing: 0) {
                    header
                    TabView {
                        ScenesView()
                            .tabItem { Label("Scenes", systemImage: "music.note.list") }
                        CollectionsView()
                            .tabItem { Label("Collections", systemImage: "square.grid.2x2") }
                        MixerView()
                            .tabItem { Label("Mixer", systemImage: "slider.vertical.3") }
                    }
                    .tint(NordColor.red)
                }
            }
            if client.isLoading {
                NordColor.background.opacity(0.7).ignoresSafeArea()
                ProgressView("Loading…")
                    .tint(NordColor.text)
                    .foregroundStyle(NordColor.text)
            }
        }
        .statusBarHidden(fullscreen)
        .alert("Protocol mismatch", isPresented: .constant(client.versionMismatch)) {
            Button("Disconnect") { client.disconnect() }
        } message: {
            Text("The Mac app speaks a different protocol version. Update one of the apps.")
        }
    }

    private func fullscreenButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.footnote.weight(.bold))
                .frame(width: 32, height: 32)
                .background(NordColor.card.opacity(0.85))
                .clipShape(Circle())
                .foregroundStyle(NordColor.subtext)
        }
        .buttonStyle(.plain)
    }

    private var header: some View {
        HStack(spacing: 16) {
            Button { client.disconnect() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(NordColor.subtext)
            }
            Text(client.connectedPeerName ?? "")
                .font(.headline)
                .foregroundStyle(NordColor.text)
                .lineLimit(1)
            Spacer()
            stepButton(systemName: "chevron.left", delta: -1)
            stepButton(systemName: "chevron.right", delta: 1)
            Button { fullscreen = true } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .background(NordColor.background)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(NordColor.text)
            }
            .help("Fullscreen scenes")
        }
        .padding()
        .background(NordColor.card)
    }

    private func stepButton(systemName: String, delta: Int) -> some View {
        Button { client.stepScene(delta) } label: {
            Image(systemName: systemName)
                .font(.title3.weight(.bold))
                .frame(width: 44, height: 44)
                .background(NordColor.background)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(NordColor.text)
        }
        .disabled(client.scenes.isEmpty)
    }
}

/// A big perform-style scene tile; red when active.
struct SceneTile: View {
    @EnvironmentObject private var client: RemoteClient
    let scene: SceneSummary

    var body: some View {
        let isActive = scene.id == client.activeSceneID
        Button { client.recallScene(scene.id) } label: {
            Text(scene.name)
                .font(.headline)
                .foregroundStyle(isActive ? .white : NordColor.text)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 72)
                .padding(8)
                .background(isActive ? NordColor.red : NordColor.card)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}

/// The default tab: user scenes (no collection) as a tile grid.
struct ScenesView: View {
    @EnvironmentObject private var client: RemoteClient

    private var userScenes: [SceneSummary] {
        client.scenes.filter { $0.collection == nil }
    }

    var body: some View {
        ZStack {
            NordColor.background.ignoresSafeArea()
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    ForEach(userScenes) { scene in
                        SceneTile(scene: scene)
                    }
                }
                .padding()
            }
            if userScenes.isEmpty {
                Text("No scenes yet — save one on the Mac.")
                    .font(.footnote)
                    .foregroundStyle(NordColor.subtext)
            }
        }
    }
}

/// Collections (imported sound banks) grouped into sections.
struct CollectionsView: View {
    @EnvironmentObject private var client: RemoteClient

    /// Collection name → scenes, in server order.
    private var groups: [(name: String, scenes: [SceneSummary])] {
        var order: [String] = []
        var byName: [String: [SceneSummary]] = [:]
        for scene in client.scenes where scene.collection != nil {
            let name = scene.collection!
            if byName[name] == nil { order.append(name) }
            byName[name, default: []].append(scene)
        }
        return order.map { (name: $0, scenes: byName[$0] ?? []) }
    }

    var body: some View {
        ZStack {
            NordColor.background.ignoresSafeArea()
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    ForEach(groups, id: \.name) { group in
                        Section {
                            ForEach(group.scenes) { scene in
                                SceneTile(scene: scene)
                            }
                        } header: {
                            Text(group.name.uppercased())
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(NordColor.subtext)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding()
            }
            if groups.isEmpty {
                Text("No collections — import a sound bank on the Mac.")
                    .font(.footnote)
                    .foregroundStyle(NordColor.subtext)
            }
        }
    }
}
