import AVFoundation
import XCTest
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

    func testTraversalFilenameRejected() throws {
        let storage = LibraryStorage(root: temporary)
        let track = Track(title: "Invalid", filename: "../outside.wav")
        XCTAssertThrowsError(try storage.audioURL(for: track))
    }
}

/// Tests generate their own original PCM; no media is copied from the retained application.
@discardableResult
func makeWAV(at url: URL, seconds: Double = 2) throws -> URL {
    let format = AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1)!
    let frames = AVAudioFrameCount(8_000 * seconds)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buffer.frameLength = frames
    for index in 0..<Int(frames) {
        buffer.floatChannelData![0][index] = Float(sin(2 * Double.pi * 440 * Double(index) / 8_000)) * 0.05
    }
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    try file.write(from: buffer)
    return url
}
