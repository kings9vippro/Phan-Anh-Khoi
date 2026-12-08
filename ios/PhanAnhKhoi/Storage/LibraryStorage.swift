import AVFoundation
import Foundation

/// Serial file operations run on this actor, away from the UI actor.
/// Imported originals are capped, never silently evicted as if they were disposable cache.
actor LibraryStorage {
    nonisolated let root: URL
    nonisolated let maximumBytes: Int64
    private let manager = FileManager.default

    init(root: URL? = nil, maximumBytes: Int64 = 512 * 1024 * 1024) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.root = root ?? support.appendingPathComponent("PhanAnhKhoi", isDirectory: true)
        self.maximumBytes = max(0, maximumBytes)
    }

    private var stateURL: URL { root.appendingPathComponent("library.json") }
    private var audioDirectory: URL { root.appendingPathComponent("Audio", isDirectory: true) }

    nonisolated func audioURL(for track: Track) throws -> URL {
        guard !track.filename.isEmpty,
              track.filename == (track.filename as NSString).lastPathComponent,
              ![".", ".."].contains(track.filename),
              !track.filename.contains("\\") else { throw StorageError.invalidFilename }
        return root.appendingPathComponent("Audio", isDirectory: true).appendingPathComponent(track.filename)
    }

    private func prepareDirectories() throws {
        try manager.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
        var directory = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
    }

    func load() throws -> StoredLibrary {
        try prepareDirectories()
        guard manager.fileExists(atPath: stateURL.path) else {
            let recovered = try recoverOwnedAudio()
            if !recovered.tracks.isEmpty { try save(recovered) }
            return recovered
        }
        let state: StoredLibrary
        do {
            let count = try stateURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard count <= 4 * 1024 * 1024 else { throw StorageError.unreadableAudio }
            state = try JSONDecoder().decode(StoredLibrary.self, from: Data(contentsOf: stateURL))
            for track in state.tracks { _ = try audioURL(for: track) }
        } catch {
            // Preserve a corrupt manifest for diagnosis, and make app-owned files visible again.
            let quarantined = root.appendingPathComponent("library-corrupt-" + UUID().uuidString + ".json")
            try manager.moveItem(at: stateURL, to: quarantined)
            let recovered = try recoverOwnedAudio()
            try save(recovered)
            return recovered
        }
        // A copy can finish immediately before the process is terminated and its manifest save.
        // Reconcile that window even when the previous manifest itself is completely valid.
        let orphans = try recoverOwnedAudio(excluding: Set(state.tracks.map(\.filename))).tracks
        guard !orphans.isEmpty else { return state }
        var repaired = state
        repaired.tracks.append(contentsOf: orphans)
        // Do not append recovered files to an intentionally empty or curated saved queue.
        try save(repaired)
        return repaired
    }

    private func recoverOwnedAudio(excluding filenames: Set<String> = []) throws -> StoredLibrary {
        let files = try manager.contentsOfDirectory(at: audioDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
        let recovered = try files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url -> Track? in
            guard !filenames.contains(url.lastPathComponent) else { return nil }
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            let file = try? AVAudioFile(forReading: url)
            let duration = file.flatMap { file -> Double? in
                guard file.processingFormat.sampleRate > 0, file.length > 0 else { return nil }
                return Double(file.length) / file.processingFormat.sampleRate
            }
            // Even damaged files remain removable from Library; recovery never silently deletes audio.
            return Track(title: audioText("audio.recovered", "Recovered audio") + " · " + url.deletingPathExtension().lastPathComponent,
                         filename: url.lastPathComponent, duration: duration)
        }
        return StoredLibrary(tracks: recovered, queueIDs: recovered.map(\.id))
    }

    func save(_ state: StoredLibrary) throws {
        try prepareDirectories()
        let data = try JSONEncoder().encode(state)
        try data.write(to: stateURL, options: .atomic)
    }

    func usedBytes() throws -> Int64 {
        try prepareDirectories()
        return try manager.contentsOfDirectory(at: audioDirectory, includingPropertiesForKeys: [.fileSizeKey])
            .reduce(Int64(0)) { total, url in
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                return total + Int64(size)
            }
    }

    func importFile(_ source: URL) throws -> Track {
        try prepareDirectories()
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let count = values.fileSize, count > 0 else {
            throw StorageError.unreadableAudio
        }
        let size = Int64(count)
        let used = try usedBytes()
        guard size <= maximumBytes, used <= maximumBytes - size else { throw StorageError.capacityExceeded }
        let ext = source.pathExtension.lowercased()
        guard ["mp3", "m4a", "aac", "wav", "aiff", "aif", "caf", "alac", "flac"].contains(ext) else {
            throw StorageError.unsupportedFormat
        }
        let id = UUID()
        let filename = id.uuidString + "." + ext
        let destination = audioDirectory.appendingPathComponent(filename)
        // Copy first: document-provider URLs can disappear immediately after their scope closes.
        do {
            try manager.copyItem(at: source, to: destination)
            let copiedSize = try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard Int64(copiedSize) == size, try usedBytes() <= maximumBytes else {
                throw StorageError.capacityExceeded
            }
            let file = try AVAudioFile(forReading: destination)
            guard file.processingFormat.sampleRate > 0, file.length > 0 else { throw StorageError.unreadableAudio }
            let duration = Double(file.length) / file.processingFormat.sampleRate
            guard duration.isFinite, duration > 0 else { throw StorageError.unreadableAudio }
            return Track(id: id, title: source.deletingPathExtension().lastPathComponent,
                         filename: filename, duration: duration)
        } catch {
            try? manager.removeItem(at: destination)
            throw error
        }
    }

    func remove(_ track: Track) throws {
        let url = try audioURL(for: track)
        if manager.fileExists(atPath: url.path) { try manager.removeItem(at: url) }
    }
}

enum StorageError: LocalizedError {
    case invalidFilename, capacityExceeded, unsupportedFormat, unreadableAudio
    var errorDescription: String? {
        switch self {
        case .invalidFilename: return audioText("audio.error.invalidFilename", "The saved file location is invalid. Import the file again.")
        case .capacityExceeded: return audioText("audio.error.capacity", "Import storage is full. Remove a file before importing more.")
        case .unsupportedFormat: return audioText("audio.error.unsupported", "This audio format is unavailable. Choose an MP3, AAC, WAV, AIFF, CAF, ALAC or FLAC file.")
        case .unreadableAudio: return audioText("audio.error.unreadable", "This file cannot be read as audio. Try another file.")
        }
    }
}
