import AVFoundation
import Combine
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
            // Let the native 30ms app-gain ramp settle before reading real player gain.
            try await Task.sleep(nanoseconds: 100_000_000)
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

    @MainActor
    func testIdempotentResumeDoesNotCancelAnInFlightPlaybackRequest() async throws {
        let player = PlayerStore(storage: LibraryStorage(root: temporary.appendingPathComponent("Library")), configureAudioSession: false)
        await player.waitUntilReady()
        let source = try makeWAV(at: temporary.appendingPathComponent("RemotePlay.wav"), seconds: 20)
        await player.importFiles([source])
        player.play(try XCTUnwrap(player.tracks.first))
        // The decoder task has not run yet; repeated remote Play must retain play intent.
        player.resumePlayback()
        player.resumePlayback()
        await player.waitForPlaybackPreparation()
        XCTAssertTrue(player.isPlaying)
        player.resumePlayback()
        XCTAssertTrue(player.isPlaying)
        player.pause()
        player.resumePlayback()
        XCTAssertTrue(player.isPlaying)
        player.pause()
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
    func testImportReportsDuplicatesFailuresAndFinishedProgressWithoutDiscardingGoodFiles() async throws {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let player = PlayerStore(storage: storage, configureAudioSession: false)
        await player.waitUntilReady()
        let first = try makeWAV(at: temporary.appendingPathComponent("One.wav"))
        let second = try makeWAV(at: temporary.appendingPathComponent("Two.wav"))
        let sameBytes = temporary.appendingPathComponent("Renamed.wav")
        try FileManager.default.copyItem(at: first, to: sameBytes)
        let damaged = temporary.appendingPathComponent("Bad.wav")
        try Data("not an audio file".utf8).write(to: damaged)
        await player.importFiles([first, damaged, sameBytes, second])
        XCTAssertEqual(player.tracks.count, 2)
        XCTAssertEqual(player.queue.count, 2)
        XCTAssertEqual(player.importProgress?.total, 4)
        XCTAssertEqual(player.importProgress?.completed, 4)
        XCTAssertEqual(player.importProgress?.imported, 2)
        XCTAssertEqual(player.importProgress?.duplicates, 1)
        XCTAssertEqual(player.importProgress?.failed, 1)
        XCTAssertEqual(player.importProgress?.fraction, 1)
        XCTAssertFalse(player.isImporting)
        XCTAssertNotNil(player.errorMessage)
        let saved = try await storage.load()
        XCTAssertEqual(saved.tracks.map(\.id), player.tracks.map(\.id))
        XCTAssertFalse(player.isPlaying)
        await player.flushPersistence()
    }

    @MainActor
    func testFailedManifestSaveStopsImportAndLeavesCopyRecoverable() async throws {
        let root = temporary.appendingPathComponent("Library")
        let storage = LibraryStorage(root: root)
        let player = PlayerStore(storage: storage, configureAudioSession: false)
        await player.waitUntilReady()
        // A directory at the manifest path deterministically prevents atomic file replacement.
        let blocked = root.appendingPathComponent("library.json", isDirectory: true)
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        let sources = try ["SaveOne.wav", "SaveTwo.wav"].map { try makeWAV(at: temporary.appendingPathComponent($0)) }
        await player.importFiles(sources)
        XCTAssertFalse(player.isImporting)
        XCTAssertEqual(player.importProgress?.completed, 1)
        XCTAssertEqual(player.importProgress?.imported, 0)
        XCTAssertEqual(player.importProgress?.failed, 1)
        XCTAssertEqual(player.tracks.count, 1)
        XCTAssertNotNil(player.errorMessage)
        let copiedTrack = try XCTUnwrap(player.tracks.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try storage.audioURL(for: copiedTrack).path))
        try FileManager.default.removeItem(at: blocked)
        let recovered = try await storage.load()
        XCTAssertEqual(recovered.tracks.map(\.filename), [copiedTrack.filename])
        for source in sources { XCTAssertTrue(FileManager.default.fileExists(atPath: source.path)) }
        await player.flushPersistence()
    }

    @MainActor
    func testThirtyTrackBatchRetainsLibraryFavoritesPlaylistAndQueueAfterSourceRemoval() async throws {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let player = PlayerStore(storage: storage, configureAudioSession: false)
        await player.waitUntilReady()
        let sources = try (0..<30).map { try makeWAV(at: temporary.appendingPathComponent("Larger-\($0).wav"), seconds: 0.2) }
        await player.importFiles(sources)
        XCTAssertNil(player.errorMessage)
        XCTAssertEqual(player.tracks.count, 30)
        XCTAssertEqual(player.importProgress?.imported, 30)
        let expected = player.tracks.map(\.id)
        player.toggleFavorite(player.tracks[17])
        player.createPlaylist("Offline")
        let playlist = try XCTUnwrap(player.playlists.first)
        for track in player.tracks.reversed() { player.addToPlaylist(track, playlist: playlist) }
        player.moveQueue(from: IndexSet(integer: 29), to: 0)
        let queue = player.queue.map(\.id)
        await player.flushPersistence()
        for source in sources { try FileManager.default.removeItem(at: source) }
        let restored = PlayerStore(storage: storage, configureAudioSession: false)
        await restored.waitUntilReady()
        XCTAssertEqual(restored.tracks.map(\.id), expected)
        XCTAssertEqual(restored.queue.map(\.id), queue)
        XCTAssertEqual(restored.favoriteIDs, [expected[17]])
        XCTAssertEqual(restored.playlists[0].trackIDs, Array(expected.reversed()))
        restored.play(restored.tracks[29]); await restored.waitForPlaybackPreparation()
        XCTAssertNil(restored.errorMessage)
        XCTAssertTrue(restored.isPlaying)
        restored.pause()
        await restored.flushPersistence()
        // No network or provider URL remains in this playback path. Physical Airplane Mode is separate.
    }

    @MainActor
    func testCancelImportStopsBetweenFilesAndRetainsPersistedTrack() async throws {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let player = PlayerStore(storage: storage, configureAudioSession: false)
        await player.waitUntilReady()
        let sources = try (0..<5).map { try makeWAV(at: temporary.appendingPathComponent("Batch-\($0).wav")) }
        let observation = player.$importProgress.sink { progress in
            if progress?.completed == 1 { player.cancelImport() }
        }
        await player.importFiles(sources)
        withExtendedLifetime(observation) {}
        XCTAssertTrue(player.importWasCancelled)
        XCTAssertEqual(player.importProgress?.completed, 1)
        XCTAssertEqual(player.tracks.count, 1)
        XCTAssertFalse(player.isImporting)
        let saved = try await storage.load()
        XCTAssertEqual(saved.tracks.map(\.id), player.tracks.map(\.id))
        for source in sources { XCTAssertTrue(FileManager.default.fileExists(atPath: source.path)) }
        await player.flushPersistence()
    }

    @MainActor
    func testFavoritesAndPlaylistEditsPersistAcrossRelaunchAndPruneDeletedTracks() async throws {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let player = PlayerStore(storage: storage, configureAudioSession: false)
        await player.waitUntilReady()
        let sources = try ["First.wav", "Second.wav", "Third.wav"].map { try makeWAV(at: temporary.appendingPathComponent($0)) }
        await player.importFiles(sources)
        XCTAssertEqual(player.tracks.count, 3)
        let first = player.tracks[0], second = player.tracks[1], third = player.tracks[2]
        player.createPlaylist("  Weekend  ")
        let playlist = try XCTUnwrap(player.playlists.first)
        XCTAssertEqual(playlist.name, "Weekend")
        for track in [first, second, third, first] { player.addToPlaylist(track, playlist: playlist) }
        XCTAssertEqual(player.playlists[0].trackIDs, [first.id, second.id, third.id])
        player.movePlaylistItems(id: playlist.id, from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(player.playlists[0].trackIDs, [third.id, first.id, second.id])
        player.renamePlaylist(playlist, to: "Evening")
        player.toggleFavorite(first)
        player.toggleFavorite(second)
        player.toggleFavorite(second)
        XCTAssertEqual(player.favoriteIDs, [first.id])
        player.playPlaylist(playlist)
        await player.waitForPlaybackPreparation()
        XCTAssertEqual(player.queue.map(\.id), [third.id, first.id, second.id])
        XCTAssertEqual(player.currentTrack?.id, third.id)
        player.pause()
        player.seek(to: 0.75)
        await player.flushPersistence()
        let restored = PlayerStore(storage: storage, configureAudioSession: false)
        await restored.waitUntilReady()
        await restored.waitForPlaybackPreparation()
        XCTAssertEqual(restored.favoriteIDs, [first.id])
        XCTAssertEqual(restored.playlists[0].name, "Evening")
        XCTAssertEqual(restored.playlists[0].trackIDs, [third.id, first.id, second.id])
        XCTAssertEqual(restored.currentTrack?.id, third.id)
        XCTAssertEqual(restored.currentTime, 0.75, accuracy: 0.01)
        XCTAssertFalse(restored.isPlaying)
        restored.removeTracks([first])
        for _ in 0..<1000 where restored.isImporting { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(restored.isImporting)
        XCTAssertTrue(restored.favoriteIDs.isEmpty)
        XCTAssertEqual(restored.playlists[0].trackIDs, [third.id, second.id])
        restored.pause()
        await restored.flushPersistence()
    }

    @MainActor
    func testDeletingPlaylistDoesNotDeleteMediaOrActiveQueueAndInvalidNamesAreRejected() async throws {
        let player = try await preparedPlayer()
        let track = try XCTUnwrap(player.tracks.first)
        player.createPlaylist("   ")
        XCTAssertTrue(player.playlists.isEmpty)
        XCTAssertNotNil(player.errorMessage)
        player.clearError()
        player.createPlaylist("My music")
        let playlist = try XCTUnwrap(player.playlists.first)
        player.addToPlaylist(track, playlist: playlist)
        player.playPlaylist(playlist)
        await player.waitForPlaybackPreparation()
        player.removeFromPlaylist(track, playlist: playlist)
        XCTAssertTrue(player.playlists[0].trackIDs.isEmpty)
        XCTAssertEqual(player.queue.map(\.id), [track.id])
        player.deletePlaylist(playlist)
        XCTAssertTrue(player.playlists.isEmpty)
        XCTAssertEqual(player.tracks.map(\.id), [track.id])
        XCTAssertEqual(player.currentTrack?.id, track.id)
        player.pause()
        await player.flushPersistence()
    }

    /// These completion calls exercise decisions on real prepared players, not acoustic gapless behavior.
    @MainActor
    func testRepeatOneRestartsNaturalCompletionButExplicitNextAdvances() async throws {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let player = PlayerStore(storage: storage, configureAudioSession: false)
        await player.waitUntilReady()
        let sources = try ["RepeatOne.wav", "RepeatTwo.wav"].map { try makeWAV(at: temporary.appendingPathComponent($0), seconds: 20) }
        await player.importFiles(sources)
        player.cycleRepeatMode(); player.cycleRepeatMode()
        XCTAssertEqual(player.repeatMode, .one)
        player.play(player.tracks[0]); await player.waitForPlaybackPreparation()
        player.handlePlaybackCompletion(successfully: true)
        await player.waitForPlaybackPreparation()
        XCTAssertEqual(player.currentTrack?.id, player.tracks[0].id)
        XCTAssertTrue(player.isPlaying)
        XCTAssertLessThan(player.currentTime, 0.5)
        player.next(); await player.waitForPlaybackPreparation()
        XCTAssertEqual(player.currentTrack?.id, player.tracks[1].id)
        player.pause()
        await player.flushPersistence()
    }

    /// Restored queue intent must not leave phantom playback running at completion.
    /// The completion notification is synthesized; physical uninterrupted audio is separate.
    @MainActor
    func testRepeatAllWithRestoredEmptyQueueStopsAndPersistsCompletedPosition() async throws {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let source = try makeWAV(at: temporary.appendingPathComponent("Empty Queue Repeat.wav"), seconds: 20)
        let track = try await storage.importFile(source)
        try await storage.save(StoredLibrary(tracks: [track], queueIDs: [], currentID: track.id, repeatMode: .all))
        let restored = PlayerStore(storage: storage, configureAudioSession: false)
        await restored.waitUntilReady()
        await restored.waitForPlaybackPreparation()
        restored.resumePlayback()
        XCTAssertTrue(restored.isPlaying)
        restored.handlePlaybackCompletion(successfully: true)
        XCTAssertFalse(restored.isPlaying)
        XCTAssertEqual(restored.currentTime, restored.duration, accuracy: 0.01)
        XCTAssertTrue(restored.queue.isEmpty)
        XCTAssertEqual(restored.currentTrack?.id, track.id)
        await restored.flushPersistence()
        let saved = try await storage.load()
        XCTAssertEqual(saved.currentID, track.id)
        XCTAssertTrue(saved.queueIDs.isEmpty)
        XCTAssertEqual(saved.position, restored.duration, accuracy: 0.01)
    }

    @MainActor
    func testRepeatAllWrapsAndModeSurvivesRelaunch() async throws {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let player = PlayerStore(storage: storage, configureAudioSession: false)
        await player.waitUntilReady()
        let sources = try ["LoopOne.wav", "LoopTwo.wav"].map { try makeWAV(at: temporary.appendingPathComponent($0), seconds: 20) }
        await player.importFiles(sources)
        player.cycleRepeatMode()
        XCTAssertEqual(player.repeatMode, .all)
        player.play(player.tracks[1]); await player.waitForPlaybackPreparation()
        player.handlePlaybackCompletion(successfully: true)
        await player.waitForPlaybackPreparation()
        XCTAssertEqual(player.currentTrack?.id, player.tracks[0].id)
        player.pause(); player.seek(to: 0)
        player.previous(); await player.waitForPlaybackPreparation()
        XCTAssertEqual(player.currentTrack?.id, player.tracks[1].id)
        player.pause()
        await player.flushPersistence()
        let restored = PlayerStore(storage: storage, configureAudioSession: false)
        await restored.waitUntilReady()
        await restored.waitForPlaybackPreparation()
        XCTAssertEqual(restored.repeatMode, .all)
        XCTAssertFalse(restored.isPlaying)
        restored.pause(); await restored.flushPersistence()
    }

    @MainActor
    func testShuffleKeepsCurrentAndHistoryAndPersistsActualUpcomingQueue() async throws {
        let storage = LibraryStorage(root: temporary.appendingPathComponent("Library"))
        let player = PlayerStore(storage: storage, configureAudioSession: false)
        await player.waitUntilReady()
        let sources = try (0..<8).map { try makeWAV(at: temporary.appendingPathComponent("Shuffle-\($0).wav"), seconds: 8) }
        await player.importFiles(sources)
        let original = player.queue.map(\.id)
        player.play(player.tracks[2]); await player.waitForPlaybackPreparation()
        player.pause()
        player.setShuffleEnabled(true)
        XCTAssertTrue(player.shuffleEnabled)
        XCTAssertEqual(Array(player.queue.prefix(3)).map(\.id), Array(original.prefix(3)))
        XCTAssertEqual(Set(player.queue.map(\.id)), Set(original))
        XCTAssertEqual(player.currentTrack?.id, original[2])
        // The random permutation may legitimately equal the original: test invariants,
        // never require a flaky inequality against one particular random draw.
        let actualOrder = player.queue.map(\.id)
        await player.flushPersistence()
        let restored = PlayerStore(storage: storage, configureAudioSession: false)
        await restored.waitUntilReady()
        await restored.waitForPlaybackPreparation()
        XCTAssertTrue(restored.shuffleEnabled)
        XCTAssertEqual(restored.queue.map(\.id), actualOrder)
        XCTAssertEqual(restored.currentTrack?.id, original[2])
        restored.setShuffleEnabled(false)
        XCTAssertEqual(restored.queue.map(\.id), actualOrder)
        restored.pause(); await restored.flushPersistence()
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
