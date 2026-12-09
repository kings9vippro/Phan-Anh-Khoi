import AVFoundation
import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import PhanAnhKhoi

final class StorageTests: XCTestCase {
    private var temporary: URL!
    override func setUpWithError() throws {
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: temporary) }

    func testImportedFileIsAppOwnedAndValidAfterSourceRemoval() async throws {
        let source = try makeWAV(at: temporary.appendingPathComponent("Original.wav"))
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let track = try await storage.importFile(source)
        try FileManager.default.removeItem(at: source)
        let copied = try storage.audioURL(for: track)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copied.path))
        XCTAssertEqual(track.title, "Original")
        XCTAssertEqual(track.duration ?? 0, 2, accuracy: 0.01)
        let used = try await storage.usedBytes()
        XCTAssertGreaterThan(used, 0)
    }

    func testCapacityFailureDoesNotCopyOrDestroyExistingFiles() async throws {
        let source = try makeWAV(at: temporary.appendingPathComponent("Large.wav"))
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"), maximumBytes: 100)
        do { _ = try await storage.importFile(source); XCTFail("An over-capacity file was accepted") }
        catch StorageError.capacityExceeded { }
        catch { XCTFail("Unexpected error: \(error)") }
        let used = try await storage.usedBytes()
        XCTAssertEqual(used, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testCorruptAudioIsRejectedAndPartialCopyRemoved() async throws {
        let source = temporary.appendingPathComponent("Corrupt.wav")
        try Data("not audio".utf8).write(to: source)
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        do { _ = try await storage.importFile(source); XCTFail("Corrupt file accepted") }
        catch { }
        let used = try await storage.usedBytes()
        XCTAssertEqual(used, 0)
    }

    func testStateRoundTripsQueuePositionAndAppVolume() async throws {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let track = Track(title: "Original", filename: "example.wav", duration: 20)
        let saved = StoredLibrary(tracks: [track], queueIDs: [track.id], currentID: track.id, position: 4.5, appVolume: 0.5)
        try await storage.save(saved)
        let loaded = try await storage.load()
        XCTAssertEqual(loaded.tracks, [track])
        XCTAssertEqual(loaded.queueIDs, [track.id])
        XCTAssertEqual(loaded.currentID, track.id)
        XCTAssertEqual(loaded.position, 4.5)
        XCTAssertEqual(loaded.appVolume, 0.5)
    }

    func testCorruptManifestRecoversValidAndDamagedAudioWithoutDeletingEither() async throws {
        let root = temporary.appendingPathComponent("Library")
        let storage = LibraryStorage(root: root)
        let source = try makeWAV(at: temporary.appendingPathComponent("Original.wav"))
        let imported = try await storage.importFile(source)
        let damaged = root.appendingPathComponent("Audio/damaged.wav")
        try Data("damaged audio".utf8).write(to: damaged)
        try Data("{broken".utf8).write(to: root.appendingPathComponent("library.json"))
        let recovered = try await storage.load()
        XCTAssertEqual(recovered.tracks.count, 2)
        XCTAssertEqual(Set(recovered.tracks.map(\.filename)), [imported.filename, "damaged.wav"])
        XCTAssertNotNil(recovered.tracks.first { $0.filename == imported.filename }?.duration)
        XCTAssertNil(recovered.tracks.first { $0.filename == "damaged.wav" }?.duration)
        XCTAssertTrue(FileManager.default.fileExists(atPath: damaged.path))
        let rootFiles = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertTrue(rootFiles.contains { $0.hasPrefix("library-corrupt-") })
        let reloaded = try await storage.load()
        XCTAssertEqual(reloaded.tracks, recovered.tracks)
    }

    func testValidEmptyManifestRecoversImportCopiedBeforeProcessTermination() async throws {
        let root = temporary.appendingPathComponent("Library")
        let storage = LibraryStorage(root: root)
        try await storage.save(StoredLibrary())
        let source = try makeWAV(at: temporary.appendingPathComponent("InterruptedImport.wav"))
        let copied = try await storage.importFile(source)
        // Deliberately omit the PlayerStore manifest save, reproducing the termination window.
        let recovered = try await storage.load()
        XCTAssertEqual(recovered.tracks.count, 1)
        XCTAssertEqual(recovered.tracks.first?.filename, copied.filename)
        XCTAssertNotNil(recovered.tracks.first?.duration)
        XCTAssertTrue(recovered.queueIDs.isEmpty)
        let used = try await storage.usedBytes()
        XCTAssertGreaterThan(used, 0)
        let reloaded = try await storage.load()
        XCTAssertEqual(reloaded.tracks, recovered.tracks)
        XCTAssertTrue(reloaded.queueIDs.isEmpty)
    }

    func testOrphanReconciliationPreservesExistingIDsAndQueueIntentAndMakesDamagedFileRemovable() async throws {
        let root = temporary.appendingPathComponent("Library")
        let storage = LibraryStorage(root: root)
        let source = try makeWAV(at: temporary.appendingPathComponent("Existing.wav"))
        let existing = try await storage.importFile(source)
        try await storage.save(StoredLibrary(tracks: [existing], queueIDs: [], currentID: existing.id, position: 0.5, appVolume: 0.5))
        let damaged = root.appendingPathComponent("Audio/damaged-orphan.wav")
        try Data("damaged audio".utf8).write(to: damaged)
        let recovered = try await storage.load()
        XCTAssertTrue(recovered.tracks.contains(existing))
        XCTAssertTrue(recovered.queueIDs.isEmpty)
        XCTAssertEqual(recovered.currentID, existing.id)
        XCTAssertEqual(recovered.position, 0.5)
        XCTAssertEqual(recovered.appVolume, 0.5)
        let orphan = try XCTUnwrap(recovered.tracks.first { $0.filename == "damaged-orphan.wav" })
        XCTAssertNil(orphan.duration)
        XCTAssertTrue(FileManager.default.fileExists(atPath: damaged.path))
        try await storage.remove(orphan)
        XCTAssertFalse(FileManager.default.fileExists(atPath: damaged.path))
    }

    func testDuplicateContentWithDifferentNameIsRejectedAcrossStorageRelaunch() async throws {
        let source = try makeWAV(at: temporary.appendingPathComponent("Original.wav"))
        let renamed = temporary.appendingPathComponent("Renamed.wav")
        try FileManager.default.copyItem(at: source, to: renamed)
        let root = temporary.appendingPathComponent("Library")
        let storage = LibraryStorage(root: root)
        let track = try await storage.importFile(source)
        try await storage.save(StoredLibrary(tracks: [track]))
        let reopened = LibraryStorage(root: root)
        _ = try await reopened.load()
        do { _ = try await reopened.importFile(renamed); XCTFail("Identical bytes accepted under a new name") }
        catch StorageError.duplicate { }
        let files = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Audio").path)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(track.contentHash?.count, 64)
    }

    func testPreUpdateManifestPreservesIdentityEmptyQueueAndPosition() async throws {
        let root = temporary.appendingPathComponent("Library")
        let storage = LibraryStorage(root: root)
        let source = try makeWAV(at: temporary.appendingPathComponent("PreUpdate.wav"))
        let track = try await storage.importFile(source)
        let legacy: [String: Any] = ["tracks": [["id": track.id.uuidString, "title": "My title", "filename": track.filename]],
            "queueIDs": [], "currentID": track.id.uuidString, "position": 0.75, "appVolume": 0.5]
        try JSONSerialization.data(withJSONObject: legacy).write(to: root.appendingPathComponent("library.json"))
        let restored = try await storage.load()
        XCTAssertEqual(restored.tracks.first?.id, track.id)
        XCTAssertEqual(restored.tracks.first?.title, "My title")
        XCTAssertEqual(restored.tracks.first?.contentHash?.count, 64)
        XCTAssertTrue(restored.queueIDs.isEmpty)
        XCTAssertEqual(restored.position, 0.75)
        XCTAssertEqual(restored.appVolume, 0.5)
        XCTAssertTrue(restored.favoriteIDs.isEmpty)
        XCTAssertTrue(restored.playlists.isEmpty)
        XCTAssertEqual(restored.repeatMode, .off)
    }

    func testOversizedManifestWritePreservesPreviousValidState() async throws {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        try await storage.save(StoredLibrary(position: 2.5))
        let oversized = Track(title: String(repeating: "x", count: 4 * 1024 * 1024), filename: "example.wav")
        do { try await storage.save(StoredLibrary(tracks: [oversized])); XCTFail("Oversized state written") }
        catch StorageError.libraryLimit { }
        let restored = try await storage.load()
        XCTAssertEqual(restored.position, 2.5)
        XCTAssertTrue(restored.tracks.isEmpty)
    }

    func testArtworkPathCannotResolveDirectoryOrEscapeRoot() {
        let storage = LibraryStorage(root: temporary)
        for filename in ["", ".", "..", "../cover.jpg", "folder/cover.jpg", "folder\\cover.jpg"] {
            let track = Track(title: "Invalid cover", filename: "audio.wav", artworkFilename: filename)
            XCTAssertNil(storage.artworkURL(for: track))
        }
    }

    func testM4AAACMetadataArtworkAndNativePlaybackPreparation() async throws {
        let source = try makeWAV(at: temporary.appendingPathComponent("Encoded source.wav"))
        let output = temporary.appendingPathComponent("Tagged.m4a")
        let asset = AVURLAsset(url: source)
        let exporter = try XCTUnwrap(AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A))
        exporter.outputURL = output; exporter.outputFileType = .m4a
        func text(_ key: AVMetadataKey, _ value: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem(); item.keySpace = .common; item.key = key as NSString
            item.value = value as NSString; return item
        }
        let artwork = AVMutableMetadataItem(); artwork.keySpace = .common
        artwork.key = AVMetadataKey.commonKeyArtwork as NSString
        let pixels = try XCTUnwrap(CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8,
            bytesPerRow: 4096, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        pixels.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.5, alpha: 1)); pixels.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
        let image = try XCTUnwrap(pixels.makeImage()); let bytes = NSMutableData()
        let writer = try XCTUnwrap(CGImageDestinationCreateWithData(bytes as CFMutableData, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(writer, image, nil); XCTAssertTrue(CGImageDestinationFinalize(writer))
        artwork.value = bytes; artwork.dataType = "com.apple.metadata.datatype.PNG"
        exporter.metadata = [text(.commonKeyTitle, "Original title"), text(.commonKeyArtist, "Test artist"),
                             text(.commonKeyAlbumName, "Test album " + String(repeating: "\u{0301}", count: 3000)), artwork]
        await exporter.export()
        XCTAssertEqual(exporter.status, .completed, exporter.error?.localizedDescription ?? "M4A export failed")
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let track = try await storage.importFile(output)
        XCTAssertEqual(track.title, "Original title"); XCTAssertEqual(track.artist, "Test artist")
        XCTAssertTrue(track.album?.hasPrefix("Test album") == true)
        XCTAssertLessThanOrEqual(try XCTUnwrap(track.album).utf8.count, 2048)
        let cover = try XCTUnwrap(storage.artworkURL(for: track))
        let thumbnail = await ArtworkLoader.shared.image(for: cover)
        XCTAssertNotNil(thumbnail)
        XCTAssertLessThanOrEqual(try XCTUnwrap(thumbnail).size.width, 512)
        XCTAssertLessThanOrEqual(try XCTUnwrap(thumbnail).size.height, 512)
        let decoded = try AVAudioPlayer(contentsOf: storage.audioURL(for: track))
        XCTAssertTrue(decoded.prepareToPlay()); XCTAssertGreaterThan(decoded.duration, 1)
        try FileManager.default.removeItem(at: output)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try storage.audioURL(for: track).path))
    }

    func testTraversalFilenameRejected() throws {
        let storage = LibraryStorage(root: temporary)
        let track = Track(title: "Invalid", filename: "../outside.wav")
        XCTAssertThrowsError(try storage.audioURL(for: track))
    }
}

/// Tests generate their own original PCM; no media is copied from the retained application.
@discardableResult
func makeWAV(at url: URL, seconds: Double = 2) throws -> URL {
    let seed = url.lastPathComponent.utf8.reduce(UInt32(2166136261)) { ($0 &* 16777619) ^ UInt32($1) }
    let frequency = Double(220 + seed % 1000)
    let phase = Double(seed) / Double(UInt32.max) * 2 * Double.pi
    let format = AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1)!
    let frames = AVAudioFrameCount(8_000 * seconds)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buffer.frameLength = frames
    for index in 0..<Int(frames) {
        buffer.floatChannelData![0][index] = Float(sin(2 * Double.pi * frequency * Double(index) / 8_000 + phase)) * 0.05
    }
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    try file.write(from: buffer)
    return url
}
