import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var player: PlayerStore
    @Binding var importing: Bool
    var body: some View {
        List {
            Section {
                HStack(alignment: .center, spacing: 16) {
                    SoundMark(size: 66)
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
                if player.isImporting {
                    HStack(spacing: 12) { ProgressView(); Text("library.importing") }.frame(minHeight: 44)
                }
            }
            if player.tracks.isEmpty && !player.isImporting {
                Section {
                    ContentUnavailableView("library.empty", systemImage: "music.note", description: Text("library.emptyHint"))
                        .listRowBackground(Color.clear)
                }
            } else if !player.tracks.isEmpty {
                Section("library.songs") {
                    ForEach(player.tracks) { track in
                        TrackRow(track: track) { player.play(track) }
                            .deleteDisabled(player.isImporting)
                            .contextMenu {
                                Button("library.remove", systemImage: "trash", role: .destructive) { player.removeTrack(track) }
                                    .disabled(player.isImporting)
                            }
                    }
                    .onDelete { indices in
                        let removed = indices.compactMap { index in player.tracks.indices.contains(index) ? player.tracks[index] : nil }
                        player.removeTracks(removed)
                    }
                }
            }
        }
        .navigationTitle("library.title")
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }
}

struct SearchView: View {
    @EnvironmentObject private var player: PlayerStore
    @Binding var importing: Bool
    @State private var query = ""
    private var results: [Track] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if needle.isEmpty { return player.tracks }
        return player.tracks.filter { $0.title.localizedCaseInsensitiveContains(needle) || ($0.artist?.localizedCaseInsensitiveContains(needle) ?? false) }
    }
    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("search.placeholder", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("search.field")
                }
            }
            Section {
                Text("search.localOnly").font(.footnote).foregroundStyle(.secondary)
            }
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
                    ForEach(results) { track in TrackRow(track: track) { player.play(track) } }
                }
            }
        }
        .navigationTitle("tab.search")
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }
}
