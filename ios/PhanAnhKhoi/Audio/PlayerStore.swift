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
    private var persistenceTask: Task<Void, Never>?
    private var loadingTask: Task<Void, Never>?
    private var notificationTokens: [NSObjectProtocol] = []
    private var remoteTargets: [(MPRemoteCommand, Any)] = []
    private var resumeAfterInterruption = false
    private var lastSavedSecond = -1
    private var removingIDs: Set<UUID> = []

    init(storage: LibraryStorage = LibraryStorage(), configureAudioSession: Bool = true) {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--uitest-fixture") || ProcessInfo.processInfo.arguments.contains("--uitest-reset") {
            self.storage = LibraryStorage(root: FileManager.default.temporaryDirectory
                .appendingPathComponent("PhanAnhKhoi-UITests-" + UUID().uuidString, isDirectory: true))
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
    }

    func waitUntilReady() async { await restoreTask?.value }
    func flushPersistence() async { await persistenceTask?.value }
    func clearError() { errorMessage = nil }
    func reportError(_ message: String) { errorMessage = message }
    func waitForPlaybackPreparation() async { await loadingTask?.value }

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
        guard !isImporting else { return }
        isImporting = true
        defer { isImporting = false }
        var failures: [String] = []
        for url in urls {
            do {
                let track = try await storage.importFile(url)
                tracks.append(track)
                queue.append(track)
                persist()
            } catch { failures.append("\(url.lastPathComponent): \(error.localizedDescription)") }
        }
        storedBytes = (try? await storage.usedBytes()) ?? storedBytes
        if !failures.isEmpty { errorMessage = failures.joined(separator: "\n") }
    }

    func play(_ track: Track) {
        guard !removingIDs.contains(track.id), tracks.contains(where: { $0.id == track.id }) else { return }
        if !queue.contains(where: { $0.id == track.id }) { queue.append(track) }
        load(track, autoplay: true)
    }

    func playQueueItem(_ track: Track) { play(track) }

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
            pause()
            if let player, !player.isPlaying, currentTime >= duration - 0.1 { currentTime = duration }
            persist(); updateNowPlaying(); return
        }
        load(queue[index+1], autoplay: true)
    }

    func previous() {
        if currentTime > 3 { seek(to: 0); return }
        guard let current = currentTrack, let index = queue.firstIndex(where: { $0.id == current.id }), index > 0 else {
            seek(to: 0); return
        }
        load(queue[index-1], autoplay: true)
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
        player?.volume = appVolume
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
        // SwiftUI owns no parallel queue state.
        let moving = source.sorted().compactMap { queue.indices.contains($0) ? queue[$0] : nil }
        let target = max(0, min(queue.count, destination)) - source.filter { $0 < destination }.count
        for index in source.sorted(by: >) where queue.indices.contains(index) { queue.remove(at: index) }
        queue.insert(contentsOf: moving, at: max(0, min(queue.count, target)))
        persist()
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

    private func persist() {
        let state = StoredLibrary(tracks: tracks, queueIDs: queue.map(\.id), currentID: currentTrack?.id,
                                  position: currentTime, appVolume: appVolume)
        let previous = persistenceTask
        persistenceTask = Task { [weak self, storage] in
            await previous?.value
            do { try await storage.save(state) }
            catch { self?.errorMessage = String(format: audioText("audio.error.save", "Library changes could not be saved. %@"), error.localizedDescription) }
        }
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
        add(center.playCommand) { store in if !store.isPlaying { store.togglePlayback() } }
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
        center.nextTrackCommand.isEnabled = index.map { $0+1 < queue.count } ?? !queue.isEmpty
        center.previousTrackCommand.isEnabled = currentTrack != nil
        guard let track = currentTrack else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist ?? audioText("audio.imported", "Imported audio"),
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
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
        if let index, index + 1 < queue.count { next() }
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
