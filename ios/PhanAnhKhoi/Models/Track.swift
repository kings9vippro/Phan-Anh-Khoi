import Foundation

/// An app-owned copy of a user-selected file, never a remote catalog item.
struct Track: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var title: String
    var artist: String?
    let filename: String
    var duration: Double?
    var album: String?
    var contentHash: String?
    var artworkFilename: String?

    init(id: UUID = UUID(), title: String, artist: String? = nil, filename: String, duration: Double? = nil,
         album: String? = nil, contentHash: String? = nil, artworkFilename: String? = nil) {
        self.id = id; self.title = title; self.artist = artist; self.filename = filename
        self.duration = duration; self.album = album; self.contentHash = contentHash; self.artworkFilename = artworkFilename
    }
}

struct Playlist: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var trackIDs: [UUID]
    init(id: UUID = UUID(), name: String, trackIDs: [UUID] = []) {
        self.id = id; self.name = name; self.trackIDs = trackIDs
    }
}

enum PlaybackRepeatMode: String, Codable, CaseIterable, Sendable { case off, all, one }

struct ImportProgress: Sendable {
    var completed: Int
    let total: Int
    var filename: String
    var imported = 0
    var duplicates = 0
    var failed = 0
    var fraction: Double { total == 0 ? 0 : Double(completed) / Double(total) }
}

/// Defaults decode manifests written by 1.0.0 without dropping tracks or queue intent.
struct StoredLibrary: Codable, Sendable {
    var tracks: [Track] = []
    var queueIDs: [UUID] = []
    var currentID: UUID?
    var position: Double = 0
    var appVolume: Float = 1
    var favoriteIDs: Set<UUID> = []
    var playlists: [Playlist] = []
    var shuffleEnabled = false
    var repeatMode: PlaybackRepeatMode = .off

    enum CodingKeys: String, CodingKey {
        case tracks, queueIDs, currentID, position, appVolume, favoriteIDs, playlists, shuffleEnabled, repeatMode
    }
    init(tracks: [Track] = [], queueIDs: [UUID] = [], currentID: UUID? = nil, position: Double = 0,
         appVolume: Float = 1, favoriteIDs: Set<UUID> = [], playlists: [Playlist] = [],
         shuffleEnabled: Bool = false, repeatMode: PlaybackRepeatMode = .off) {
        self.tracks = tracks; self.queueIDs = queueIDs; self.currentID = currentID; self.position = position
        self.appVolume = appVolume; self.favoriteIDs = favoriteIDs; self.playlists = playlists
        self.shuffleEnabled = shuffleEnabled; self.repeatMode = repeatMode
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tracks = try c.decodeIfPresent([Track].self, forKey: .tracks) ?? []
        queueIDs = try c.decodeIfPresent([UUID].self, forKey: .queueIDs) ?? tracks.map(\.id)
        currentID = try c.decodeIfPresent(UUID.self, forKey: .currentID)
        position = try c.decodeIfPresent(Double.self, forKey: .position) ?? 0
        appVolume = try c.decodeIfPresent(Float.self, forKey: .appVolume) ?? 1
        favoriteIDs = try c.decodeIfPresent(Set<UUID>.self, forKey: .favoriteIDs) ?? []
        playlists = try c.decodeIfPresent([Playlist].self, forKey: .playlists) ?? []
        shuffleEnabled = try c.decodeIfPresent(Bool.self, forKey: .shuffleEnabled) ?? false
        repeatMode = try c.decodeIfPresent(PlaybackRepeatMode.self, forKey: .repeatMode) ?? .off
    }
}
