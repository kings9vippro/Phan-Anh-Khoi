import SwiftUI

struct PlaylistsView: View {
    @EnvironmentObject private var player: PlayerStore
    @State private var creating = false
    @State private var name = ""
    @State private var renaming: Playlist?
    var body: some View {
        List {
            Section {
                Button {
                    name = ""; creating = true
                } label: {
                    Label("playlist.create", systemImage: "plus.circle.fill").frame(minHeight: 44)
                }
                .accessibilityIdentifier("playlist.create")
            }
            if player.playlists.isEmpty {
                ContentUnavailableView("playlist.empty", systemImage: "music.note.list", description: Text("playlist.emptyHint"))
                    .listRowBackground(Color.clear)
            } else {
                Section("tab.playlists") {
                    ForEach(player.playlists) { playlist in
                        NavigationLink {
                            PlaylistDetailView(playlistID: playlist.id)
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "music.note.list").font(.title2).foregroundStyle(Color.accentColor)
                                    .frame(width: 44, height: 44)
                                    .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(playlist.name).font(.body.weight(.medium))
                                    Text(String(format: NSLocalizedString("playlist.songCount", comment: "Song count"), playlist.trackIDs.count)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .frame(minHeight: 56)
                        }
                        .contextMenu {
                            Button("playlist.rename", systemImage: "pencil") { name = playlist.name; renaming = playlist }
                            Button("playlist.delete", systemImage: "trash", role: .destructive) { player.deletePlaylist(playlist) }
                        }
                    }
                    .onDelete { offsets in
                        let snapshot = player.playlists
                        for index in offsets where snapshot.indices.contains(index) { player.deletePlaylist(snapshot[index]) }
                    }
                }
            }
        }
        .navigationTitle("tab.playlists").listStyle(.insetGrouped).scrollContentBackground(.hidden)
        .alert("playlist.create", isPresented: $creating) {
            TextField("playlist.name", text: $name).accessibilityIdentifier("playlist.name")
            Button("action.cancel", role: .cancel) { }
            Button("action.save") { player.createPlaylist(name) }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert("playlist.rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("playlist.name", text: $name)
            Button("action.cancel", role: .cancel) { renaming = nil }
            Button("action.save") {
                if let renaming { player.renamePlaylist(renaming, to: name) }
                renaming = nil
            }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

private struct PlaylistDetailView: View {
    @EnvironmentObject private var player: PlayerStore
    let playlistID: UUID
    @State private var adding = false
    private var playlist: Playlist? { player.playlists.first { $0.id == playlistID } }
    private var tracks: [Track] {
        guard let playlist else { return [] }
        let lookup = Dictionary(player.tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return playlist.trackIDs.compactMap { lookup[$0] }
    }
    var body: some View {
        List {
            if let playlist {
                Section {
                    Button { player.playPlaylist(playlist) } label: {
                        Label("playlist.play", systemImage: "play.fill").frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("playlist.play").disabled(tracks.isEmpty || player.isImporting)
                    Button { adding = true } label: {
                        Label("playlist.addSongs", systemImage: "plus").frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("playlist.addSongs").disabled(player.tracks.isEmpty || player.isImporting)
                }
                if tracks.isEmpty {
                    ContentUnavailableView("playlist.noSongs", systemImage: "music.note", description: Text("playlist.addHint"))
                        .listRowBackground(Color.clear)
                } else {
                    Section("library.songs") {
                        ForEach(tracks) { track in
                            TrackRow(track: track) {
                                player.playPlaylist(playlist)
                                player.playQueueItem(track)
                            }
                            .contextMenu {
                                Button("playlist.removeSong", systemImage: "minus.circle") { player.removeFromPlaylist(track, playlist: playlist) }
                                Button(LocalizedStringKey(player.favoriteIDs.contains(track.id) ? "library.unfavorite" : "library.favorite"),
                                       systemImage: "heart") { player.toggleFavorite(track) }
                            }
                        }
                        .onDelete { indices in
                            let snapshot = tracks
                            for index in indices where snapshot.indices.contains(index) { player.removeFromPlaylist(snapshot[index], playlist: playlist) }
                        }
                        .onMove { player.movePlaylistItems(id: playlistID, from: $0, to: $1) }
                    }
                }
                Section { Text("playlist.storageHint").font(.caption).foregroundStyle(.secondary) }
            } else {
                ContentUnavailableView("playlist.unavailable", systemImage: "music.note.list")
            }
        }
        .navigationTitle(playlist?.name ?? NSLocalizedString("tab.playlists", comment: "Playlists"))
        .navigationBarTitleDisplayMode(.inline).listStyle(.insetGrouped).scrollContentBackground(.hidden)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton().frame(minWidth: 44, minHeight: 44).disabled(tracks.isEmpty) }
        }
        .sheet(isPresented: $adding) { AddPlaylistTracksView(playlistID: playlistID) }
    }
}

private struct AddPlaylistTracksView: View {
    @EnvironmentObject private var player: PlayerStore
    @Environment(\.dismiss) private var dismiss
    let playlistID: UUID
    @State private var query = ""
    private var playlist: Playlist? { player.playlists.first { $0.id == playlistID } }
    private var results: [Track] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return player.tracks.filter { needle.isEmpty || [$0.title, $0.artist ?? "", $0.album ?? ""].contains { $0.localizedStandardContains(needle) } }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("search.placeholder", text: $query).frame(minHeight: 44)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                }
                Section {
                    ForEach(results) { track in
                        let added = playlist?.trackIDs.contains(track.id) == true
                        Button {
                            if let playlist { player.addToPlaylist(track, playlist: playlist) }
                        } label: {
                            HStack(spacing: 12) {
                                TrackArtwork(track: track, size: 44)
                                Text(track.title).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: added ? "checkmark.circle.fill" : "plus.circle")
                                    .foregroundStyle(added ? Color.secondary : Color.accentColor)
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: 52)
                        }
                        .buttonStyle(.plain).disabled(added || player.isImporting)
                        .accessibilityIdentifier("playlist.addTrack.\(track.id.uuidString)")
                        .accessibilityLabel(track.title)
                        .accessibilityValue(Text(LocalizedStringKey(added ? "playlist.added" : "playlist.notAdded")))
                    }
                }
            }
            .navigationTitle("playlist.addSongs").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("action.done") { dismiss() }.frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("playlist.addDone")
                }
            }
        }
    }
}
