import AVFoundation
import Combine
import Foundation
import MediaPlayer

/// The sole source of playback truth for views and lock-screen controls.
@MainActor
final class PlayerStore: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var queue: [Track] = []
    @Published private(set) var currentTrack: Track?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var appVolume: Float = 1
    @Published private(set) var errorMessage: String?
    @Published private(set) var isImporting = true
    @Published private(set) var storedBytes: Int64 = 0
    @Published private(set) var favoriteIDs: Set<UUID> = []
    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var shuffleEnabled = false
    @Published private(set) var repeatMode: PlaybackRepeatMode = .off
    @Published private(set) var importProgress: ImportProgress?
    @Published private(set) var importWasCancelled = false
    var storageLimitBytes: Int64 { storage.maximumBytes }
    var appliedPlaybackVolume: Float? { player?.volume }

    private let storage: LibraryStorage
    private let loader = AudioLoader()
    private let configureAudioSession: Bool
    private var player: AVAudioPlayer?
    private var wantsPlayback = false
    private var request = UUID()
    private var timer: Timer?
    private var restoreTask: Task<Void, Never>?
    private var persistenceTask: Task<Bool, Never>?
    private var loadingTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var nowPlayingArtwork: MPMediaItemArtwork?
    private var notificationTokens: [NSObjectProtocol] = []
    private var remoteTargets: [(MPRemoteCommand, Any)] = []
    private var resumeAfterInterruption = false
    private var lastSavedSecond = -1
    private var removingIDs: Set<UUID> = []
    private var importCancellationRequested = false

    init(storage: LibraryStorage = LibraryStorage(), configureAudioSession: Bool = true) {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--uitest-fixture") || ProcessInfo.processInfo.arguments.contains("--uitest-reset") || ProcessInfo.processInfo.arguments.contains("--uitest-restore-fixture") {
            let restoringFixture = ProcessInfo.processInfo.arguments.contains("--uitest-restore-fixture")
            let fixture = ProcessInfo.processInfo.arguments.contains("--uitest-fixture") || restoringFixture
            let testRoot = FileManager.default.temporaryDirectory.appendingPathComponent(
                fixture ? "PhanAnhKhoi-UITests-Fixture" : "PhanAnhKhoi-UITests-Empty", isDirectory: true)
            if ProcessInfo.processInfo.arguments.contains("--uitest-reset"), !restoringFixture {
                try? FileManager.default.removeItem(at: testRoot)
            }
            self.storage = LibraryStorage(root: testRoot)
        } else { self.storage = storage }
        #else
        self.storage = storage
        #endif
        self.configureAudioSession = configureAudioSession
        super.init()
        if configureAudioSession { observeAudioEvents(); installRemoteCommands() }
        restoreTask = Task { [weak self] in
            guard let self else { return }
            await restore()
        }
    }

    deinit {
        timer?.invalidate()
        notificationTokens.forEach(NotificationCenter.default.removeObserver)
        remoteTargets.forEach { $0.0.removeTarget($0.1) }
        loadingTask?.cancel()
        artworkTask?.cancel()
    }

    func waitUntilReady() async { await restoreTask?.value }
    func flushPersistence() async { _ = await persistenceTask?.value }
    func clearError() { errorMessage = nil }
    func reportError(_ message: String) { errorMessage = message }
    func waitForPlaybackPreparation() async { await loadingTask?.value }
    func artworkURL(for track: Track) -> URL? { storage.artworkURL(for: track) }

    /// No demo catalog or audio is bundled in release builds.
    func loadUITestFixtureIfRequested() async {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("--uitest-fixture") else { return }
        await waitUntilReady()
        guard tracks.isEmpty else { return }
        do {
            let sources = try await Task.detached(priority: .utility) {
                try DebugAudioFixtures.makeSources()
            }.value
            await importFiles(sources)
            for source in sources { try? FileManager.default.removeItem(at: source) }
        } catch { errorMessage = String(format: audioText("audio.error.fixture", "The UI test fixture could not be prepared. %@"), error.localizedDescription) }
        #endif
    }

    private func restore() async {
        defer { isImporting = false }
        do {
            let saved = try await storage.load()
            tracks = saved.tracks
            queue = saved.queueIDs.compactMap { id in tracks.first { $0.id == id } }
            appVolume = Self.clampedVolume(saved.appVolume)
            let validIDs = Set(tracks.map(\.id))
            favoriteIDs = saved.favoriteIDs.intersection(validIDs)
            playlists = saved.playlists.map { playlist in
                var cleaned = playlist
                var seen: Set<UUID> = []
                cleaned.trackIDs = playlist.trackIDs.filter { validIDs.contains($0) && seen.insert($0).inserted }
                return cleaned
            }
            shuffleEnabled = saved.shuffleEnabled
            repeatMode = saved.repeatMode
            storedBytes = try await storage.usedBytes()
            if let id = saved.currentID, let track = tracks.first(where: { $0.id == id }) {
                load(track, autoplay: false, position: saved.position)
            }
        } catch {
            errorMessage = String(format: audioText("audio.error.restore", "The saved library could not be restored. Your imported files have not been deleted. %@"), error.localizedDescription)
        }
    }

    func importFiles(_ urls: [URL]) async {
        await waitUntilReady()
        guard !isImporting, !urls.isEmpty else { return }
        isImporting = true
        importCancellationRequested = false
        importWasCancelled = false
        importProgress = ImportProgress(completed: 0, total: urls.count, filename: "")
        defer { isImporting = false }
        var failures: [String] = []
        importBatch: for url in urls {
            // Finish the current atomic copy/save, then stop between files. Never discard
            // successfully imported tracks when a provider, task or user interrupts a batch.
            guard !importCancellationRequested, !Task.isCancelled else {
                importWasCancelled = true
                break
            }
            importProgress?.filename = String(url.lastPathComponent.prefix(160))
            do {
                let track = try await storage.importFile(url)
                tracks.append(track)
                queue.append(track)
                let saved = await persist().value
                guard saved else {
                    // The owned copy remains recoverable. Do not call it a successful
                    // import or continue the batch when its manifest cannot be saved.
                    importProgress?.failed += 1
                    importProgress?.completed += 1
                    break importBatch
                }
                importProgress?.imported += 1
            } catch StorageError.duplicate {
                importProgress?.duplicates += 1
            } catch {
                importProgress?.failed += 1
                // Keep an enormous provider selection from producing an unbounded alert.
                if failures.count < 8 {
                    failures.append("\(url.lastPathComponent.prefix(100)): \(error.localizedDescription.prefix(240))")
                }
            }
            importProgress?.completed += 1
        }
        importProgress?.filename = ""
        storedBytes = (try? await storage.usedBytes()) ?? storedBytes
        if !failures.isEmpty { errorMessage = failures.joined(separator: "\n") }
    }

    func cancelImport() {
        guard isImporting, importProgress != nil else { return }
        importCancellationRequested = true
    }

    func toggleFavorite(_ track: Track) {
        guard tracks.contains(where: { $0.id == track.id }), !removingIDs.contains(track.id) else { return }
        if !favoriteIDs.insert(track.id).inserted { favoriteIDs.remove(track.id) }
        persist()
    }

    func createPlaylist(_ name: String) {
        guard let name = validatedPlaylistName(name) else { return }
        guard playlists.count < 128 else {
            errorMessage = audioText("audio.error.playlistLimit", "The playlist limit is 128. Remove a playlist before creating another.")
            return
        }
        playlists.append(Playlist(name: name))
        persist()
    }

    func renamePlaylist(_ playlist: Playlist, to name: String) {
        guard let name = validatedPlaylistName(name), let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[index].name = name
        persist()
    }

    private func validatedPlaylistName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 80 else {
            errorMessage = audioText("audio.error.playlistName", "Enter a playlist name between 1 and 80 characters.")
            return nil
        }
        return trimmed
    }

    func deletePlaylist(_ playlist: Playlist) {
        playlists.removeAll { $0.id == playlist.id }
        persist()
    }

    func addToPlaylist(_ track: Track, playlist: Playlist) {
        guard tracks.contains(where: { $0.id == track.id }), !removingIDs.contains(track.id),
              let index = playlists.firstIndex(where: { $0.id == playlist.id }),
              !playlists[index].trackIDs.contains(track.id) else { return }
        playlists[index].trackIDs.append(track.id)
        persist()
    }

    func removeFromPlaylist(_ track: Track, playlist: Playlist) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[index].trackIDs.removeAll { $0 == track.id }
        persist()
    }

    func movePlaylistItems(id: UUID, from source: IndexSet, to destination: Int) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].trackIDs = Self.moved(playlists[index].trackIDs, from: source, to: destination)
        persist()
    }

    func playPlaylist(_ playlist: Playlist) {
        guard let stored = playlists.first(where: { $0.id == playlist.id }) else { return }
        let available = Dictionary(tracks.filter { !removingIDs.contains($0.id) }.map { ($0.id, $0) },
                                   uniquingKeysWith: { first, _ in first })
        var selected = stored.trackIDs.compactMap { available[$0] }
        guard !selected.isEmpty else { return }
        if shuffleEnabled { selected.shuffle() }
        queue = selected
        load(selected[0], autoplay: true)
    }

    func enqueue(_ track: Track) {
        guard tracks.contains(where: { $0.id == track.id }), !removingIDs.contains(track.id),
              !queue.contains(where: { $0.id == track.id }) else { return }
        queue.append(track)
        persist(); updateNowPlaying()
    }

    func setShuffleEnabled(_ enabled: Bool) {
        guard shuffleEnabled != enabled else { return }
        shuffleEnabled = enabled
        if enabled {
            // Preserve the current item and already-played history. The queue is the
            // actual upcoming order, so mini/full player and remote Next agree.
            let start = currentTrack.flatMap { current in queue.firstIndex { $0.id == current.id }.map { $0 + 1 } } ?? 0
            if start < queue.count { queue.replaceSubrange(start..., with: queue[start...].shuffled()) }
        }
        // Turning shuffle off keeps explicit queue edits and its displayed order.
        persist(); updateNowPlaying()
    }

    func cycleRepeatMode() {
        switch repeatMode { case .off: repeatMode = .all; case .all: repeatMode = .one; case .one: repeatMode = .off }
        persist(); updateNowPlaying()
    }

    func play(_ track: Track) {
        guard !removingIDs.contains(track.id), tracks.contains(where: { $0.id == track.id }) else { return }
        if !queue.contains(where: { $0.id == track.id }) { queue.append(track) }
        load(track, autoplay: true)
    }

    func playQueueItem(_ track: Track) { play(track) }

    /// Remote Play is idempotent, including while the decoder is preparing a track.
    func resumePlayback() {
        guard !isPlaying, !wantsPlayback else { return }
        togglePlayback()
    }

    func togglePlayback() {
        if isPlaying || wantsPlayback { pause() }
        else if let player {
            wantsPlayback = true
            start(player)
        } else if let track = currentTrack ?? queue.first ?? tracks.first(where: { !removingIDs.contains($0.id) }) {
            load(track, autoplay: true, position: currentTrack == nil ? 0 : currentTime)
        }
    }

    func next() {
        guard let current = currentTrack, let index = queue.firstIndex(where: { $0.id == current.id }) else {
            if let first = queue.first { load(first, autoplay: true) }
            return
        }
        guard index+1 < queue.count else {
            if repeatMode == .all, let first = queue.first {
                if shuffleEnabled, queue.count > 1 {
                    let last = queue[index]
                    var remaining = queue.filter { $0.id != last.id }.shuffled()
                    remaining.append(last)
                    queue = remaining
                }
                load(queue.first ?? first, autoplay: true)
                return
            }
            pause()
            if let player, !player.isPlaying, currentTime >= duration - 0.1 { currentTime = duration }
            persist(); updateNowPlaying(); return
        }
        load(queue[index+1], autoplay: true)
    }

    func previous() {
        if currentTime > 3 { seek(to: 0); return }
        guard let current = currentTrack, let index = queue.firstIndex(where: { $0.id == current.id }) else {
            seek(to: 0); return
        }
        if index > 0 { load(queue[index-1], autoplay: true) }
        else if repeatMode == .all, let last = queue.last { load(last, autoplay: true) }
        else { seek(to: 0) }
    }

    func seek(to position: Double) {
        guard position.isFinite else { return }
        currentTime = min(max(0, position), max(0, duration))
        player?.currentTime = currentTime
        updateNowPlaying()
        persist()
    }

    func setVolume(_ volume: Float) {
        appVolume = Self.clampedVolume(volume)
        // AVAudioPlayer.volume is per-player gain. No MPVolumeView or system-volume writes.
        player?.setVolume(appVolume, fadeDuration: isPlaying ? 0.03 : 0)
        persist()
    }

    static func clampedVolume(_ value: Float) -> Float {
        value.isFinite ? min(1, max(0, value)) : 1
    }

    func removeTrack(_ track: Track) { removeTracks([track]) }

    func removeTracks(_ selection: [Track]) {
        guard !isImporting else { return }
        let selection = selection.filter { track in tracks.contains { $0.id == track.id } }
        guard !selection.isEmpty else { return }
        isImporting = true
        importProgress = nil
        importWasCancelled = false
        let selectedIDs = Set(selection.map(\.id))
        let originalQueue = queue
        removingIDs.formUnion(selectedIDs)
        // Exclude targets before the first actor hop, including remote and queue controls.
        queue.removeAll { selectedIDs.contains($0.id) }
        if let currentTrack, selectedIDs.contains(currentTrack.id) {
            stopCurrent()
            self.currentTrack = nil; currentTime = 0; duration = 0
        }
        updateNowPlaying()
        Task {
            defer { removingIDs.subtract(selectedIDs); isImporting = false }
            var failures: [String] = []
            var failedIDs: Set<UUID> = []
            for track in selection {
                do {
                    try await storage.remove(track)
                    tracks.removeAll { $0.id == track.id }
                    queue.removeAll { $0.id == track.id }
                    favoriteIDs.remove(track.id)
                    for index in playlists.indices { playlists[index].trackIDs.removeAll { $0 == track.id } }
                } catch {
                    failedIDs.insert(track.id)
                    failures.append(error.localizedDescription)
                }
            }
            // A failed removal stays in Library and regains its original queue position.
            for (index, track) in originalQueue.enumerated()
                where failedIDs.contains(track.id) && !queue.contains(where: { $0.id == track.id }) {
                queue.insert(track, at: min(index, queue.count))
            }
            storedBytes = (try? await storage.usedBytes()) ?? storedBytes
            persist(); updateNowPlaying()
            if !failures.isEmpty {
                errorMessage = String(format: audioText("audio.error.remove", "Some files could not be removed. %@"), failures.joined(separator: "\n"))
            }
        }
    }

    func removeFromQueue(_ track: Track) {
        let oldIndex = queue.firstIndex { $0.id == track.id }
        let wasPlaying = isPlaying || wantsPlayback
        queue.removeAll { $0.id == track.id }
        if currentTrack?.id == track.id {
            stopCurrent()
            currentTrack = nil; currentTime = 0; duration = 0
            if !queue.isEmpty {
                let nextIndex = min(oldIndex ?? 0, queue.count - 1)
                load(queue[nextIndex], autoplay: wasPlaying)
            }
        }
        persist(); updateNowPlaying()
    }

    func moveQueue(from source: IndexSet, to destination: Int) {
        queue = Self.moved(queue, from: source, to: destination)
        persist(); updateNowPlaying()
    }

    private static func moved<T>(_ items: [T], from source: IndexSet, to destination: Int) -> [T] {
        let indices = source.filter { items.indices.contains($0) }
        let moving = indices.map { items[$0] }
        let bounded = max(0, min(items.count, destination))
        let target = bounded - indices.filter { $0 < bounded }.count
        var result = items
        for index in indices.sorted(by: >) { result.remove(at: index) }
        result.insert(contentsOf: moving, at: max(0, min(result.count, target)))
        return result
    }

    private func load(_ track: Track, autoplay: Bool, position: Double = 0) {
        guard !removingIDs.contains(track.id), tracks.contains(where: { $0.id == track.id }) else { return }
        resumeAfterInterruption = false
        stopCurrent()
        let thisRequest = UUID()
        request = thisRequest
        currentTrack = track
        duration = track.duration ?? 0
        currentTime = position.isFinite ? min(max(0, position), duration) : 0
        wantsPlayback = autoplay
        updateNowPlaying()
        persist()
        if configureAudioSession, let url = artworkURL(for: track) {
            artworkTask = Task { [weak self] in
                let image = await ArtworkLoader.shared.image(for: url)
                guard let self, !Task.isCancelled, request == thisRequest, let image else { return }
                nowPlayingArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                updateNowPlaying()
            }
        }
        loadingTask = Task { [weak self] in
            guard let self else { return }
            do {
                let url = try storage.audioURL(for: track)
                let prepared = try await loader.prepare(url: url)
                guard !Task.isCancelled, request == thisRequest else { return }
                let decoded = prepared.player
                player = decoded
                decoded.delegate = self
                decoded.volume = appVolume
                duration = decoded.duration
                decoded.currentTime = min(max(0, currentTime), max(0, duration))
                if wantsPlayback { start(decoded) }
                else { updateNowPlaying() }
            } catch {
                guard request == thisRequest, !Task.isCancelled else { return }
                wantsPlayback = false; isPlaying = false
                errorMessage = String(format: audioText("audio.error.prepare", "This audio file is unavailable or damaged. Import it again. %@"), error.localizedDescription)
                updateNowPlaying()
            }
        }
    }

    private func start(_ decoded: AVAudioPlayer) {
        do {
            if configureAudioSession {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .default)
                try session.setActive(true)
            }
            if decoded.currentTime >= decoded.duration { decoded.currentTime = 0 }
            guard decoded.play() else { throw StorageError.unreadableAudio }
            currentTime = decoded.currentTime
            wantsPlayback = true; isPlaying = true
            startTimer()
            updateNowPlaying()
            persist()
        } catch {
            wantsPlayback = false; isPlaying = false
            errorMessage = String(format: audioText("audio.error.play", "Playback could not start. %@"), error.localizedDescription)
            updateNowPlaying()
        }
    }

    func pause() {
        wantsPlayback = false
        resumeAfterInterruption = false
        player?.pause()
        if let player { currentTime = player.currentTime }
        isPlaying = false
        timer?.invalidate(); timer = nil
        persist(); updateNowPlaying()
    }

    private func stopCurrent() {
        loadingTask?.cancel()
        artworkTask?.cancel(); artworkTask = nil
        nowPlayingArtwork = nil
        request = UUID()
        player?.stop(); player = nil
        wantsPlayback = false; isPlaying = false
        timer?.invalidate(); timer = nil
        lastSavedSecond = -1
    }

    private func startTimer() {
        timer?.invalidate()
        let ticker = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, isPlaying, let player else { return }
                currentTime = player.currentTime
                // Persist every five seconds while playing, and always on pause/seek/lifecycle.
                let second = Int(currentTime)
                if second/5 != lastSavedSecond/5 { lastSavedSecond = second; persist() }
            }
        }
        timer = ticker
        RunLoop.main.add(ticker, forMode: .common)
    }

    func saveForBackground() {
        if let player { currentTime = player.currentTime }
        persist()
    }

    @discardableResult
    private func persist() -> Task<Bool, Never> {
        let state = StoredLibrary(tracks: tracks, queueIDs: queue.map(\.id), currentID: currentTrack?.id,
                                  position: currentTime, appVolume: appVolume, favoriteIDs: favoriteIDs,
                                  playlists: playlists, shuffleEnabled: shuffleEnabled, repeatMode: repeatMode)
        let previous = persistenceTask
        persistenceTask = Task { [weak self, storage] in
            _ = await previous?.value
            do {
                try await storage.save(state)
                return true
            } catch {
                self?.errorMessage = String(format: audioText("audio.error.save", "Library changes could not be saved. %@"), error.localizedDescription)
                return false
            }
        }
        return persistenceTask!
    }

    func handleInterruption(_ type: AVAudioSession.InterruptionType, options: AVAudioSession.InterruptionOptions = []) {
        if type == .began {
            let shouldResume = isPlaying || wantsPlayback
            pause()
            resumeAfterInterruption = shouldResume
        } else {
            let resume = resumeAfterInterruption && options.contains(.shouldResume)
            resumeAfterInterruption = false
            if resume { togglePlayback() }
        }
    }

    func handleRouteChange(_ reason: AVAudioSession.RouteChangeReason) {
        if reason == .oldDeviceUnavailable { pause() }
    }

    private func observeAudioEvents() {
        let center = NotificationCenter.default
        notificationTokens.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                                     object: nil, queue: .main) { [weak self] note in
            let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor [weak self] in
                guard let self, let typeRaw, let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
                handleInterruption(type, options: AVAudioSession.InterruptionOptions(rawValue: optionsRaw))
            }
        })
        notificationTokens.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
                                                     object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor [weak self] in
                guard let raw, let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
                self?.handleRouteChange(reason)
            }
        })
        notificationTokens.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                                     object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let track = currentTrack; let position = currentTime
                pause()
                if let track { load(track, autoplay: false, position: position) }
            }
        })
    }

    private func installRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor (PlayerStore) -> Void) {
            let token = command.addTarget { [weak self] _ in
                Task { @MainActor [weak self] in if let self { action(self) } }
                return .success
            }
            remoteTargets.append((command, token))
        }
        add(center.playCommand) { $0.resumePlayback() }
        add(center.pauseCommand) { $0.pause() }
        add(center.togglePlayPauseCommand) { $0.togglePlayback() }
        add(center.nextTrackCommand) { $0.next() }
        add(center.previousTrackCommand) { $0.previous() }
        let token = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor [weak self] in self?.seek(to: position) }
            return .success
        }
        remoteTargets.append((center.changePlaybackPositionCommand, token))
        updateNowPlaying()
    }

    private func updateNowPlaying() {
        guard configureAudioSession else { return }
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = currentTrack != nil || !queue.isEmpty
        center.pauseCommand.isEnabled = currentTrack != nil
        center.togglePlayPauseCommand.isEnabled = currentTrack != nil || !queue.isEmpty
        center.changePlaybackPositionCommand.isEnabled = currentTrack != nil && duration > 0
        let index = currentTrack.flatMap { current in queue.firstIndex { $0.id == current.id } }
        center.nextTrackCommand.isEnabled = repeatMode == .all ? !queue.isEmpty : (index.map { $0+1 < queue.count } ?? !queue.isEmpty)
        center.previousTrackCommand.isEnabled = currentTrack != nil
        guard let track = currentTrack else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist ?? audioText("audio.imported", "Imported audio"),
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let album = track.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if let artwork = nowPlayingArtwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Shared completion logic is also exercised with a prepared real player in tests.
    /// Synthesizing this event does not replace a physical uninterrupted-playback test.
    func handlePlaybackCompletion(successfully flag: Bool) {
        guard currentTrack != nil else { return }
        currentTime = duration
        if !flag {
            errorMessage = audioText("audio.error.decodeStopped", "Playback stopped because the file could not be decoded.")
            pause()
            return
        }
        let index = currentTrack.flatMap { current in queue.firstIndex { $0.id == current.id } }
        if repeatMode == .one, let track = currentTrack { load(track, autoplay: true) }
        else if let index, index + 1 < queue.count { next() }
        else if repeatMode == .all, !queue.isEmpty { next() }
        else {
            pause()
            // AVAudioPlayer may reset its own clock at end; retain the completed UI position.
            currentTime = duration
            persist(); updateNowPlaying()
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player else { return }
            handlePlaybackCompletion(successfully: flag)
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player else { return }
            pause()
            errorMessage = audioText("audio.error.decode", "This file could not be decoded. Try importing it again.")
        }
    }
}
