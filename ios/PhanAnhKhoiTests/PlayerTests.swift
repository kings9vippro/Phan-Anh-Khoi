import AVFoundation
import XCTest
@testable import PhanAnhKhoi

final class PlayerTests: XCTestCase {
    private var temporary: URL!
    override func setUpWithError() throws {
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: temporary) }

    @MainActor
    func testImportPopulatesLibraryAndQueueWithoutAutoplay() async throws {
        let source = try makeWAV(at: temporary.appendingPathComponent("Track.wav"))
        let player = PlayerStore(storage: LibraryStorage(root: temporary.appendingPathComponent("Library")), configureAudioSession: false)
        await player.waitUntilReady()
        await player.importFiles([source])
        XCTAssertEqual(player.tracks.count, 1)
        XCTAssertEqual(player.queue, player.tracks)
        XCTAssertFalse(player.isPlaying)
        XCTAssertNil(player.currentTrack)
        await player.flushPersistence()
    }

    @MainActor
    func testAppVolumeZeroHalfAndOnePersistWithoutWritingSystemVolume() async throws {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let player = PlayerStore(storage: storage, configureAudioSession: false)
        await player.waitUntilReady()
        let source = try makeWAV(at: temporary.appendingPathComponent("Gain.wav"), seconds: 20)
        await player.importFiles([source])
        player.play(try XCTUnwrap(player.tracks.first))
        await player.waitForPlaybackPreparation()
        XCTAssertNil(player.errorMessage)
        let before = AVAudioSession.sharedInstance().outputVolume
        for value in [Float(0), 0.5, 1] {
            player.setVolume(value)
            XCTAssertEqual(player.appVolume, value)
            XCTAssertEqual(try XCTUnwrap(player.appliedPlaybackVolume), value)
        }
        player.setVolume(2); XCTAssertEqual(player.appVolume, 1)
        player.setVolume(-1); XCTAssertEqual(player.appVolume, 0)
        player.setVolume(.nan); XCTAssertEqual(player.appVolume, 1)
        XCTAssertEqual(AVAudioSession.sharedInstance().outputVolume, before)
        player.pause()
        await player.flushPersistence()
        let saved = try await storage.load()
        XCTAssertEqual(saved.appVolume, 1)
        // Simulator outputVolume is not a substitute for an iPhone acoustic test.
    }

    @MainActor
    func testRestoreKeepsQueueAndGainButDoesNotAutoplay() async throws {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let source = try makeWAV(at: temporary.appendingPathComponent("Track.wav"))
        let track = try await storage.importFile(source)
        try await storage.save(StoredLibrary(tracks: [track], queueIDs: [track.id], currentID: track.id, position: 0.75, appVolume: 0.5))
        let player = PlayerStore(storage: storage, configureAudioSession: false)
        await player.waitUntilReady()
        XCTAssertEqual(player.currentTrack, track)
        XCTAssertEqual(player.queue, [track])
        XCTAssertEqual(player.currentTime, 0.75, accuracy: 0.01)
        XCTAssertEqual(player.appVolume, 0.5)
        XCTAssertFalse(player.isPlaying)
        await player.waitForPlaybackPreparation()
        player.pause()
        await player.flushPersistence()
    }

    @MainActor
    func testRestorePreservesAnIntentionallyEmptyQueue() async throws {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let source = try makeWAV(at: temporary.appendingPathComponent("Track.wav"))
        let track = try await storage.importFile(source)
        try await storage.save(StoredLibrary(tracks: [track], queueIDs: [], currentID: nil, position: 0, appVolume: 1))
        let player = PlayerStore(storage: storage, configureAudioSession: false)
        await player.waitUntilReady()
        XCTAssertEqual(player.tracks, [track])
        XCTAssertTrue(player.queue.isEmpty)
        XCTAssertNil(player.currentTrack)
        XCTAssertFalse(player.isPlaying)
        await player.flushPersistence()
    }

    @MainActor
    func testQueueRemovalDoesNotDeleteImportedFile() async throws {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let source = try makeWAV(at: temporary.appendingPathComponent("Track.wav"))
        let player = PlayerStore(storage: storage, configureAudioSession: false)
        await player.waitUntilReady()
        await player.importFiles([source])
        let track = try XCTUnwrap(player.tracks.first)
        player.removeFromQueue(track)
        XCTAssertTrue(player.queue.isEmpty)
        XCTAssertEqual(player.tracks, [track])
        XCTAssertTrue(FileManager.default.fileExists(atPath: try storage.audioURL(for: track).path))
        await player.flushPersistence()
    }

    @MainActor
    func testSeekNextPreviousAndQueueRemovalUseOnePlaybackState() async throws {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let player = PlayerStore(storage: storage, configureAudioSession: false)
        await player.waitUntilReady()
        let one = try makeWAV(at: temporary.appendingPathComponent("One.wav"), seconds: 8)
        let two = try makeWAV(at: temporary.appendingPathComponent("Two.wav"), seconds: 8)
        await player.importFiles([one, two])
        player.play(player.tracks[0]); await player.waitForPlaybackPreparation()
        XCTAssertNil(player.errorMessage)
        player.pause()
        player.seek(to: 3)
        XCTAssertEqual(player.currentTime, 3, accuracy: 0.01)
        player.seek(to: .infinity)
        XCTAssertEqual(player.currentTime, 3, accuracy: 0.01)
        player.next(); await player.waitForPlaybackPreparation()
        XCTAssertEqual(player.currentTrack?.id, player.tracks[1].id)
        player.previous(); await player.waitForPlaybackPreparation()
        XCTAssertEqual(player.currentTrack?.id, player.tracks[0].id)
        player.pause()
        player.removeFromQueue(player.tracks[0]); await player.waitForPlaybackPreparation()
        XCTAssertEqual(player.currentTrack?.id, player.tracks[1].id)
        XCTAssertFalse(player.isPlaying)
        player.removeFromQueue(player.tracks[1])
        XCTAssertNil(player.currentTrack)
        XCTAssertTrue(player.queue.isEmpty)
        await player.flushPersistence()
    }

    @MainActor
    func testBatchRemovalDeletesAllAppCopiesAndRetainsUserSources() async throws {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let player = PlayerStore(storage: storage, configureAudioSession: false)
        await player.waitUntilReady()
        let sources = try ["One.wav", "Two.wav"].map { try makeWAV(at: temporary.appendingPathComponent($0)) }
        await player.importFiles(sources)
        let imported = player.tracks
        XCTAssertEqual(imported.count, 2)
        player.removeTracks(imported)
        for _ in 0..<1000 {
            if !player.isImporting { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(player.isImporting)
        XCTAssertTrue(player.tracks.isEmpty)
        XCTAssertTrue(player.queue.isEmpty)
        XCTAssertEqual(player.storedBytes, 0)
        for track in imported { XCTAssertFalse(FileManager.default.fileExists(atPath: try storage.audioURL(for: track).path)) }
        for source in sources { XCTAssertTrue(FileManager.default.fileExists(atPath: source.path)) }
        await player.flushPersistence()
        let saved = try await storage.load()
        XCTAssertTrue(saved.tracks.isEmpty)
    }

    @MainActor
    func testTrackBeingRemovedCannotBeSelectedBeforeDiskDeletionCompletes() async throws {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let player = PlayerStore(storage: storage, configureAudioSession: false)
        await player.waitUntilReady()
        let one = try makeWAV(at: temporary.appendingPathComponent("One.wav"), seconds: 8)
        let two = try makeWAV(at: temporary.appendingPathComponent("Two.wav"), seconds: 8)
        await player.importFiles([one, two])
        let retained = player.tracks[0]
        let removing = player.tracks[1]
        player.play(retained)
        await player.waitForPlaybackPreparation()
        player.removeTracks([removing])
        // No await: removal has marked/excluded its target but its actor task has not run yet.
        XCTAssertTrue(player.isImporting)
        XCTAssertFalse(player.queue.contains { $0.id == removing.id })
        player.play(removing)
        player.playQueueItem(removing)
        player.next()
        XCTAssertEqual(player.currentTrack?.id, retained.id)
        XCTAssertFalse(player.queue.contains { $0.id == removing.id })
        // Pausing unaffected audio remains allowed while storage is busy.
        player.pause()
        XCTAssertFalse(player.isPlaying)
        for _ in 0..<1000 where player.isImporting {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(player.isImporting)
        XCTAssertFalse(player.tracks.contains { $0.id == removing.id })
        XCTAssertEqual(player.currentTrack?.id, retained.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try storage.audioURL(for: removing).path))
        await player.flushPersistence()
    }

    /// Synthesized events exercise decision logic; hardware calls/routes remain device test gates.
    @MainActor
    func testInterruptionResumesOnlyWhenPlayingAndSystemAllowsIt() async throws {
        let player = try await preparedPlayer()
        XCTAssertTrue(player.isPlaying)
        player.handleInterruption(.began)
        XCTAssertFalse(player.isPlaying)
        player.handleInterruption(.ended, options: .shouldResume)
        XCTAssertTrue(player.isPlaying)
        player.pause()
        player.handleInterruption(.began)
        player.handleInterruption(.ended, options: .shouldResume)
        XCTAssertFalse(player.isPlaying)
        player.togglePlayback()
        player.handleInterruption(.began)
        player.handleInterruption(.ended)
        XCTAssertFalse(player.isPlaying)
        await player.flushPersistence()
    }

    @MainActor
    func testUserPauseDuringInterruptionAndRouteUnplugSuppressPlayback() async throws {
        let player = try await preparedPlayer()
        player.handleInterruption(.began)
        player.pause() // A user pause supersedes the previously recorded resume intent.
        player.handleInterruption(.ended, options: .shouldResume)
        XCTAssertFalse(player.isPlaying)
        player.togglePlayback()
        XCTAssertTrue(player.isPlaying)
        player.handleRouteChange(.oldDeviceUnavailable)
        XCTAssertFalse(player.isPlaying)
        player.handleRouteChange(.newDeviceAvailable)
        XCTAssertFalse(player.isPlaying)
        await player.flushPersistence()
    }

    @MainActor
    func testEndOfQueueRetainsCompletedPositionAndReplayRestartsCleanly() async throws {
        let player = try await preparedPlayer()
        player.handlePlaybackCompletion(successfully: true)
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.currentTime, player.duration, accuracy: 0.01)
        XCTAssertEqual(player.currentTrack?.id, player.queue.first?.id)
        player.togglePlayback()
        XCTAssertTrue(player.isPlaying)
        XCTAssertLessThan(player.currentTime, 0.5)
        player.pause()
        await player.flushPersistence()
        // Completion is synthesized here; a physical natural-completion test remains required.
    }

    @MainActor
    private func preparedPlayer() async throws -> PlayerStore {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let source = try makeWAV(at: temporary.appendingPathComponent("Track.wav"), seconds: 20)
        let player = PlayerStore(storage: storage, configureAudioSession: false)
        await player.waitUntilReady()
        await player.importFiles([source])
        player.play(try XCTUnwrap(player.tracks.first))
        await player.waitForPlaybackPreparation()
        XCTAssertNil(player.errorMessage)
        return player
    }

    @MainActor
    func testCorruptImportIsVisibleAndDoesNotAddQueueItem() async throws {
        let source = temporary.appendingPathComponent("Corrupt.wav")
        try Data("not audio".utf8).write(to: source)
        let player = PlayerStore(storage: LibraryStorage(root: temporary.appendingPathComponent("Library")), configureAudioSession: false)
        await player.waitUntilReady()
        await player.importFiles([source])
        XCTAssertTrue(player.tracks.isEmpty)
        XCTAssertTrue(player.queue.isEmpty)
        XCTAssertNotNil(player.errorMessage)
        XCTAssertFalse(player.isImporting)
        player.clearError()
        XCTAssertNil(player.errorMessage)
        await player.flushPersistence()
    }
}
