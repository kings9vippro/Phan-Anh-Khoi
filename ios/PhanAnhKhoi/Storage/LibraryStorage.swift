import AVFoundation
import Foundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

/// Serial file operations run on this actor, away from the UI actor.
/// Imported originals are capped, never silently evicted as if they were disposable cache.
actor LibraryStorage {
    nonisolated let root: URL
    nonisolated let maximumBytes: Int64
    private let manager = FileManager.default
    private var hashes: [String: String] = [:]
    private var importingHashes: Set<String> = []

    init(root: URL? = nil, maximumBytes: Int64 = 512 * 1024 * 1024) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.root = root ?? support.appendingPathComponent("PhanAnhKhoi", isDirectory: true)
        self.maximumBytes = max(0, maximumBytes)
    }

    private var stateURL: URL { root.appendingPathComponent("library.json") }
    private var audioDirectory: URL { root.appendingPathComponent("Audio", isDirectory: true) }

    nonisolated func artworkURL(for track: Track) -> URL? {
        guard let name = track.artworkFilename, !name.isEmpty, name == (name as NSString).lastPathComponent,
              ![".", ".."].contains(name), !name.contains("\\") else { return nil }
        return root.appendingPathComponent("Artwork", isDirectory: true).appendingPathComponent(name)
    }

    nonisolated func audioURL(for track: Track) throws -> URL {
        guard !track.filename.isEmpty,
              track.filename == (track.filename as NSString).lastPathComponent,
              ![".", ".."].contains(track.filename),
              !track.filename.contains("\\") else { throw StorageError.invalidFilename }
        return root.appendingPathComponent("Audio", isDirectory: true).appendingPathComponent(track.filename)
    }

    private func prepareDirectories() throws {
        try manager.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
        try manager.createDirectory(at: root.appendingPathComponent("Artwork"), withIntermediateDirectories: true)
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
        var state: StoredLibrary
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
        // Fill new optional fingerprints without replacing any pre-update identity or queue.
        var migrated = false
        for index in state.tracks.indices {
            let track = state.tracks[index]
            if let hash = track.contentHash { hashes[track.filename] = hash }
            else if let hash = try? fingerprint(audioURL(for: track)) {
                state.tracks[index].contentHash = hash; hashes[track.filename] = hash; migrated = true
            }
        }
        if migrated { try save(state) }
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
                         filename: url.lastPathComponent, duration: duration, contentHash: try? fingerprint(url))
        }
        return StoredLibrary(tracks: recovered, queueIDs: recovered.map(\.id))
    }

    func save(_ state: StoredLibrary) throws {
        try prepareDirectories()
        let data = try JSONEncoder().encode(state)
        guard data.count <= 4 * 1024 * 1024 else { throw StorageError.libraryLimit }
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

    /// Hash streaming chunks rather than loading a whole song into memory.
    private func fingerprint(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func importFile(_ source: URL) async throws -> Track {
        try prepareDirectories()
        guard source.isFileURL else { throw StorageError.unreadableAudio }
        try Task.checkCancellation()
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let count = values.fileSize, count > 0 else { throw StorageError.unreadableAudio }
        let size = Int64(count)
        guard size <= maximumBytes else { throw StorageError.capacityExceeded }
        let ext = source.pathExtension.lowercased()
        guard ["mp3", "m4a", "aac", "wav", "aiff", "aif", "caf", "alac", "flac"].contains(ext) else {
            throw StorageError.unsupportedFormat
        }
        // Index previously imported files once, including a recovered interrupted import.
        let files = try manager.contentsOfDirectory(at: audioDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard files.count < 5000 else { throw StorageError.libraryLimit }
        for file in files where hashes[file.lastPathComponent] == nil {
            let flags = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if flags.isRegularFile == true, flags.isSymbolicLink != true {
                hashes[file.lastPathComponent] = try fingerprint(file)
            }
        }
        let hash = try fingerprint(source)
        guard !hashes.values.contains(hash), !importingHashes.contains(hash) else { throw StorageError.duplicate }
        importingHashes.insert(hash)
        defer { importingHashes.remove(hash) }
        let used = try usedBytes()
        guard used <= maximumBytes - size else { throw StorageError.capacityExceeded }
        let id = UUID()
        let filename = id.uuidString + "." + ext
        let destination = audioDirectory.appendingPathComponent(filename)
        var artwork: String?
        do {
            try manager.copyItem(at: source, to: destination)
            let copiedSize = try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard Int64(copiedSize) == size, try usedBytes() <= maximumBytes else { throw StorageError.capacityExceeded }
            guard try fingerprint(destination) == hash else { throw StorageError.unreadableAudio }
            let file = try AVAudioFile(forReading: destination)
            guard file.processingFormat.sampleRate > 0, file.length > 0 else { throw StorageError.unreadableAudio }
            let duration = Double(file.length) / file.processingFormat.sampleRate
            guard duration.isFinite, duration > 0 else { throw StorageError.unreadableAudio }
            // Reserve this committed copy before asynchronous metadata loading permits reentrancy.
            hashes[filename] = hash
            let details = await metadata(at: destination, id: id)
            artwork = details.artwork
            try Task.checkCancellation()
            return Track(id: id, title: details.title ?? source.deletingPathExtension().lastPathComponent,
                         artist: details.artist, filename: filename, duration: duration,
                         album: details.album, contentHash: hash, artworkFilename: artwork)
        } catch {
            hashes.removeValue(forKey: filename)
            try? manager.removeItem(at: destination)
            if let artwork { try? manager.removeItem(at: root.appendingPathComponent("Artwork").appendingPathComponent(artwork)) }
            throw error
        }
    }

    private func metadata(at url: URL, id: UUID) async -> (title: String?, artist: String?, album: String?, artwork: String?) {
        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.commonMetadata) else { return (nil, nil, nil, nil) }
        var title: String?, artist: String?, album: String?, artwork: String?
        for item in items.prefix(64) {
            if Task.isCancelled { break }
            switch item.commonKey {
            case .commonKeyTitle: title = await boundedText(item)
            case .commonKeyArtist: artist = await boundedText(item)
            case .commonKeyAlbumName: album = await boundedText(item)
            case .commonKeyArtwork:
                if artwork == nil, let data = try? await item.load(.dataValue), data.count <= 2 * 1024 * 1024 {
                    artwork = try? saveArtwork(data, id: id)
                }
            default: break
            }
        }
        return (title, artist, album, artwork)
    }

    private func boundedText(_ item: AVMetadataItem) async -> String? {
        guard let text = try? await item.load(.stringValue) else { return nil }
        // A single grapheme can contain thousands of combining scalars. Bound bytes
        // before counting displayed characters, without splitting a Unicode scalar.
        var bounded = ""
        var byteCount = 0
        for scalar in text.unicodeScalars {
            let count = String(scalar).utf8.count
            guard byteCount + count <= 2048 else { break }
            bounded.unicodeScalars.append(scalar)
            byteCount += count
        }
        let value = String(bounded.prefix(512)).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private func saveArtwork(_ data: Data, id: UUID) throws -> String? {
        let directory = root.appendingPathComponent("Artwork", isDirectory: true)
        let used = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
            .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        guard used < 24 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 512,
                kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(writer), output.length <= 2 * 1024 * 1024,
              used + output.length <= 24 * 1024 * 1024 else { return nil }
        let name = id.uuidString + ".jpg"
        try (output as Data).write(to: directory.appendingPathComponent(name), options: .atomic)
        return name
    }

    func remove(_ track: Track) throws {
        let url = try audioURL(for: track)
        if manager.fileExists(atPath: url.path) { try manager.removeItem(at: url) }
        hashes.removeValue(forKey: track.filename)
        if let artwork = artworkURL(for: track) { try? manager.removeItem(at: artwork) }
    }
}

enum StorageError: LocalizedError {
    case invalidFilename, capacityExceeded, unsupportedFormat, unreadableAudio, duplicate, libraryLimit
    var errorDescription: String? {
        switch self {
        case .duplicate: return audioText("audio.error.duplicate", "This audio is already in your library.")
        case .libraryLimit: return audioText("audio.error.libraryLimit", "The library limit has been reached. Remove a track before importing more.")
        case .invalidFilename: return audioText("audio.error.invalidFilename", "The saved file location is invalid. Import the file again.")
        case .capacityExceeded: return audioText("audio.error.capacity", "Import storage is full. Remove a file before importing more.")
        case .unsupportedFormat: return audioText("audio.error.unsupported", "This audio format is unavailable. Choose another audio file.")
        case .unreadableAudio: return audioText("audio.error.unreadable", "This file cannot be read as audio. Try another file.")
        }
    }
}
