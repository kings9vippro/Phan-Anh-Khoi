import Foundation

/// An app-owned copy of a user-selected file, never a remote catalog item.
struct Track: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var title: String
    var artist: String?
    let filename: String
    var duration: Double?

    init(id: UUID = UUID(), title: String, artist: String? = nil, filename: String, duration: Double? = nil) {
        self.id = id
        self.title = title
        self.artist = artist
        self.filename = filename
        self.duration = duration
    }
}

struct StoredLibrary: Codable, Sendable {
    var tracks: [Track] = []
    var queueIDs: [UUID] = []
    var currentID: UUID?
    var position: Double = 0
    var appVolume: Float = 1
}
