import SwiftUI

struct NowPlayingView: View {
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.dismiss) private var dismiss
    @State private var showingQueue = false
    private var canGoNext: Bool {
        guard let current = player.currentTrack, let index = player.queue.firstIndex(where: { $0.id == current.id }) else { return false }
        return index + 1 < player.queue.count || (player.repeatMode == .all && !player.queue.isEmpty)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let track = player.currentTrack {
                    VStack(spacing: 24) {
                        TrackArtwork(track: track, size: 190).padding(.top, 24)
                        VStack(spacing: 8) {
                            Text(track.title).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                            Text(track.artist ?? NSLocalizedString("track.local", comment: "Imported local audio"))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        VStack(spacing: 8) {
                            Slider(value: Binding(get: { min(player.currentTime, max(player.duration, 1)) }, set: { player.seek(to: $0) }),
                                   in: 0...max(player.duration, 1))
                                .frame(minHeight: 44)
                                .disabled(player.duration <= 0)
                                .accessibilityLabel(Text("player.seek"))
                                .accessibilityValue("\(playbackTime(player.currentTime)) / \(playbackTime(player.duration))")
                                .accessibilityIdentifier("player.seek")
                            HStack {
                                Text(playbackTime(player.currentTime))
                                Spacer()
                                Text(playbackTime(player.duration))
                            }
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        }
                        HStack(spacing: 28) {
                            ControlButton(key: "player.previous", symbol: "backward.end.fill", identifier: "player.previous") { player.previous() }
                            ControlButton(key: player.isPlaying ? "player.pause" : "player.play",
                                          symbol: player.isPlaying ? "pause.fill" : "play.fill",
                                          identifier: "player.playPause", prominent: true) { player.togglePlayback() }
                            ControlButton(key: "player.next", symbol: "forward.end.fill", identifier: "player.next", disabled: !canGoNext) { player.next() }
                                .accessibilityHint(Text(LocalizedStringKey(canGoNext ? "player.nextHint" : "player.endQueue")))
                        }
                        HStack(spacing: 24) {
                            ControlButton(key: "player.shuffle", symbol: "shuffle", identifier: "player.shuffle") {
                                player.setShuffleEnabled(!player.shuffleEnabled)
                            }
                            .foregroundStyle(player.shuffleEnabled ? Color.accentColor : Color.secondary)
                            .accessibilityValue(Text(LocalizedStringKey(player.shuffleEnabled ? "state.on" : "state.off")))
                            ControlButton(key: player.favoriteIDs.contains(track.id) ? "library.unfavorite" : "library.favorite",
                                          symbol: player.favoriteIDs.contains(track.id) ? "heart.fill" : "heart", identifier: "player.favorite") {
                                player.toggleFavorite(track)
                            }
                            .foregroundStyle(player.favoriteIDs.contains(track.id) ? Color.accentColor : Color.secondary)
                            ControlButton(key: "player.repeat", symbol: player.repeatMode == .one ? "repeat.1" : "repeat", identifier: "player.repeat") {
                                player.cycleRepeatMode()
                            }
                            .foregroundStyle(player.repeatMode == .off ? Color.secondary : Color.accentColor)
                            .accessibilityValue(Text(LocalizedStringKey("repeat." + player.repeatMode.rawValue)))
                        }
                        if !canGoNext {
                            Text("player.endQueue").font(.caption).foregroundStyle(.secondary)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label("player.volume", systemImage: "speaker.wave.2")
                                Spacer()
                                Text("\(Int(player.appVolume * 100))% ").monospacedDigit()
                            }
                            .font(.subheadline)
                            Slider(value: Binding(get: { Double(player.appVolume) }, set: { player.setVolume(Float($0)) }), in: 0...1)
                                .frame(minHeight: 44)
                                .accessibilityLabel(Text("player.volume"))
                                .accessibilityValue("\(Int(player.appVolume * 100))%")
                                .accessibilityIdentifier("player.volume")
                            Text("player.volumeHint").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(18)
                        .glassSurface()
                        Button { showingQueue = true } label: {
                            Label("player.queue", systemImage: "list.bullet").frame(maxWidth: .infinity, minHeight: 48)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("player.queue")
                    }
                    .padding(.horizontal, 26)
                    .padding(.bottom, 24)
                } else {
                    ContentUnavailableView("player.empty", systemImage: "music.note", description: Text("player.emptyHint"))
                        .padding(.top, 80)
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("player.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.down").frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel(Text("player.dismiss"))
                    .accessibilityIdentifier("player.dismiss")
                }
            }
            .sheet(isPresented: $showingQueue) { QueueView() }
        }
        .alert("error.title", isPresented: Binding(get: { player.errorMessage != nil && !showingQueue }, set: { if !$0 { player.clearError() } })) {
            Button("action.ok", role: .cancel) { player.clearError() }
        } message: {
            Text(player.errorMessage ?? "")
        }
        .presentationDetents([.large])
    }
}

private struct QueueView: View {
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                if player.queue.isEmpty {
                    ContentUnavailableView("queue.empty", systemImage: "list.bullet", description: Text("player.emptyHint"))
                } else {
                    ForEach(player.queue) { track in
                        TrackRow(track: track) { player.playQueueItem(track) }
                    }
                    .onDelete { indices in
                        let removed = indices.compactMap { index in player.queue.indices.contains(index) ? player.queue[index] : nil }
                        for track in removed { player.removeFromQueue(track) }
                    }
                    .onMove { player.moveQueue(from: $0, to: $1) }
                }
            }
            .alert("error.title", isPresented: Binding(get: { player.errorMessage != nil }, set: { if !$0 { player.clearError() } })) {
                Button("action.ok", role: .cancel) { player.clearError() }
            } message: {
                Text(player.errorMessage ?? "")
            }
            .navigationTitle("player.queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    EditButton().frame(minWidth: 44, minHeight: 44).disabled(player.queue.isEmpty)
                        .accessibilityIdentifier("queue.edit")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("action.done") { dismiss() }.frame(minWidth: 44, minHeight: 44).accessibilityIdentifier("queue.dismiss")
                }
            }
        }
    }
}
