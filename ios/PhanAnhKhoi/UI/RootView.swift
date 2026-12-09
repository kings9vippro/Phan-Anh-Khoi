import SwiftUI
import UniformTypeIdentifiers

private enum AppTab: String, CaseIterable {
    case library, search, playlists, profile
    var title: LocalizedStringKey {
        switch self {
        case .library: "tab.library"
        case .search: "tab.search"
        case .playlists: "tab.playlists"
        case .profile: "tab.profile"
        }
    }
    var symbol: String {
        switch self {
        case .library: "square.stack.fill"
        case .search: "magnifyingglass"
        case .playlists: "music.note.list"
        case .profile: "gearshape"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("appearance") private var appearance = "system"
    @State private var tab: AppTab = .library
    @State private var importing = false
    @State private var showingPlayer = false

    var body: some View {
        NavigationStack {
            Group {
                switch tab {
                case .library: LibraryView(importing: $importing)
                case .search: SearchView(importing: $importing)
                case .playlists: PlaylistsView()
                case .profile: ProfileView()
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
        }
        .id(tab) // Each tab starts at its own root; a pushed playlist must not cover another tab.
        // Keep transport and real tab navigation available on pushed playlist/legal screens.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) {
                if let track = player.currentTrack {
                    miniPlayer(track: track)
                }
                tabBar
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 8)
        }
        .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
        .tint(Color(red: 0.19, green: 0.46, blue: 0.43))
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): Task { await player.importFiles(urls) }
            case .failure(let error): player.reportError(error.localizedDescription)
            }
        }
        .sheet(isPresented: $showingPlayer) { NowPlayingView() }
        .alert("error.title", isPresented: Binding(get: { player.errorMessage != nil && !showingPlayer }, set: { if !$0 { player.clearError() } })) {
            Button("action.ok", role: .cancel) { player.clearError() }
        } message: {
            Text(player.errorMessage ?? "")
        }
    }

    private func miniPlayer(track: Track) -> some View {
        HStack(spacing: 4) {
            Button { showingPlayer = true } label: {
                HStack(spacing: 12) {
                    TrackArtwork(track: track, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text("player.open").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
                .frame(minHeight: 52)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("player.open"))
            .accessibilityValue(track.title)
            .accessibilityIdentifier("miniPlayer.open")
            ControlButton(key: player.isPlaying ? "player.pause" : "player.play",
                          symbol: player.isPlaying ? "pause.fill" : "play.fill",
                          identifier: "miniPlayer.playPause") { player.togglePlayback() }
        }
        .padding(8)
        .glassSurface(radius: 22)
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(AppTab.allCases, id: \.self) { item in
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { tab = item }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.symbol).font(.system(size: 18, weight: .semibold))
                        Text(item.title).font(.caption2.weight(.medium)).lineLimit(2).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(tab == item ? Color.accentColor : Color.secondary)
                    .background(tab == item ? Color.accentColor.opacity(0.11) : Color.clear, in: RoundedRectangle(cornerRadius: 18))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tab.\(item.rawValue)")
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
        }
        .padding(6)
        .glassSurface(radius: 25)
    }
}
