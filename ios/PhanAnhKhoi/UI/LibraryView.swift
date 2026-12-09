import SwiftUI

private enum LibrarySort: String, CaseIterable {
    case imported, title, artist, duration
    var label: LocalizedStringKey { LocalizedStringKey("sort." + rawValue) }
    func ordered(_ tracks: [Track]) -> [Track] {
        switch self {
        case .imported: return Array(tracks.reversed())
        case .title: return tracks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist: return tracks.sorted {
            let a = ($0.artist ?? "").localizedStandardCompare($1.artist ?? "")
            return a == .orderedSame ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : a == .orderedAscending
        }
        case .duration: return tracks.sorted { ($0.duration ?? 0) < ($1.duration ?? 0) }
        }
    }
}

struct LibraryView: View {
    @EnvironmentObject private var player: PlayerStore
    @Binding var importing: Bool
    @AppStorage("library.sort") private var sort = LibrarySort.imported.rawValue
    @State private var favoritesOnly = false
    private var visibleTracks: [Track] {
        (LibrarySort(rawValue: sort) ?? .imported).ordered(player.tracks.filter { !favoritesOnly || player.favoriteIDs.contains($0.id) })
    }
    var body: some View {
        List {
            Section {
                HStack(alignment: .center, spacing: 16) {
                    SoundMark(size: 58)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("library.welcome").font(.title2.weight(.semibold))
                        Text("library.subtitle").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 10)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            }
            Section {
                Button { importing = true } label: {
                    Label("library.import", systemImage: "plus.circle.fill").frame(minHeight: 44)
                }
                .accessibilityIdentifier("library.import")
                .disabled(player.isImporting)
                ImportStatusView()
            }
            if player.tracks.isEmpty && !player.isImporting {
                Section {
                    ContentUnavailableView("library.empty", systemImage: "music.note", description: Text("library.emptyHint"))
                        .listRowBackground(Color.clear)
                }
            } else if !player.tracks.isEmpty {
                Section {
                    Toggle(isOn: $favoritesOnly) {
                        Label("library.favorites", systemImage: favoritesOnly ? "heart.fill" : "heart")
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("library.favorites")
                    Picker("library.sort", selection: $sort) {
                        ForEach(LibrarySort.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                    }
                    .pickerStyle(.menu).frame(minHeight: 44)
                    .accessibilityIdentifier("library.sort")
                }
                Section("library.songs") {
                    if visibleTracks.isEmpty {
                        Text("library.noFavorites").foregroundStyle(.secondary).padding(.vertical, 8)
                    }
                    ForEach(visibleTracks) { track in
                        TrackRow(track: track) { player.play(track) }
                            .deleteDisabled(player.isImporting)
                            .contextMenu { TrackActions(track: track) }
                    }
                    .onDelete { indices in
                        let snapshot = visibleTracks
                        player.removeTracks(indices.compactMap { snapshot.indices.contains($0) ? snapshot[$0] : nil })
                    }
                }
            }
        }
        .navigationTitle("library.title")
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }
}

struct ImportStatusView: View {
    @EnvironmentObject private var player: PlayerStore
    var body: some View {
        if let progress = player.importProgress {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    if player.isImporting { Text(String(format: NSLocalizedString("library.importProgress", comment: "Completed files and total"), progress.completed, progress.total)).font(.subheadline.weight(.medium)) }
                    Spacer()
                    if player.isImporting {
                        Button("action.cancel") { player.cancelImport() }.frame(minWidth: 44, minHeight: 44)
                            .accessibilityIdentifier("import.cancel")
                    }
                }
                if player.isImporting { ProgressView(value: progress.fraction).accessibilityLabel(Text("library.importing")) }
                if player.isImporting { Text(progress.filename).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                Text(String(format: NSLocalizedString("library.importSummary", comment: "Import result counts"), progress.imported, progress.duplicates, progress.failed))
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("import.summary")
                if player.importWasCancelled { Text("library.importCancelled").font(.caption).foregroundStyle(.secondary) }
            }
            .padding(.vertical, 8)
        } else if player.isImporting {
            HStack(spacing: 12) { ProgressView(); Text("library.importing") }.frame(minHeight: 44)
        }
    }
}

struct TrackActions: View {
    @EnvironmentObject private var player: PlayerStore
    let track: Track
    var body: some View {
        Button(LocalizedStringKey(player.favoriteIDs.contains(track.id) ? "library.unfavorite" : "library.favorite"),
               systemImage: player.favoriteIDs.contains(track.id) ? "heart.slash" : "heart") { player.toggleFavorite(track) }
        Button(LocalizedStringKey(player.queue.contains(where: { $0.id == track.id }) ? "queue.alreadyAdded" : "queue.add"), systemImage: "text.badge.plus") { player.enqueue(track) }
            .disabled(player.queue.contains(where: { $0.id == track.id }))
        if !player.playlists.isEmpty {
            Menu("playlist.addTo", systemImage: "music.note.list") {
                ForEach(player.playlists) { playlist in
                    Button(playlist.name) { player.addToPlaylist(track, playlist: playlist) }
                        .disabled(playlist.trackIDs.contains(track.id))
                }
            }
        }
        Button("library.remove", systemImage: "trash", role: .destructive) { player.removeTrack(track) }
            .disabled(player.isImporting)
    }
}

struct SearchView: View {
    @EnvironmentObject private var player: PlayerStore
    @Binding var importing: Bool
    @State private var query = ""
    private var results: [Track] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if needle.isEmpty { return player.tracks }
        return player.tracks.filter { track in
            [track.title, track.artist ?? "", track.album ?? ""].contains { $0.localizedStandardContains(needle) }
        }
    }
    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("search.placeholder", text: $query)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                        .frame(minHeight: 44).accessibilityIdentifier("search.field")
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").frame(minWidth: 44, minHeight: 44) }
                            .buttonStyle(.plain).accessibilityLabel(Text("search.clear"))
                    }
                }
            }
            Section { Text("search.localOnly").font(.footnote).foregroundStyle(.secondary) }
            if results.isEmpty {
                Section {
                    ContentUnavailableView("search.empty", systemImage: "magnifyingglass", description: Text("search.emptyHint"))
                        .listRowBackground(Color.clear)
                    if player.tracks.isEmpty {
                        Button("library.import") { importing = true }.frame(minHeight: 44).disabled(player.isImporting)
                    }
                }
            } else {
                Section("library.songs") {
                    ForEach(results) { track in
                        TrackRow(track: track) { player.play(track) }.contextMenu { TrackActions(track: track) }
                    }
                }
            }
        }
        .navigationTitle("tab.search").listStyle(.insetGrouped).scrollContentBackground(.hidden)
    }
}
