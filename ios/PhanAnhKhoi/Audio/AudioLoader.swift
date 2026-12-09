import AVFoundation
import Foundation

/// The decoder is prepared off the main actor, then exclusively owned by PlayerStore.
struct PreparedAudio: @unchecked Sendable {
    let player: AVAudioPlayer
}

actor AudioLoader {
    func prepare(url: URL) throws -> PreparedAudio {
        let player = try AVAudioPlayer(contentsOf: url)
        guard player.duration.isFinite, player.duration > 0, player.prepareToPlay() else {
            throw StorageError.unreadableAudio
        }
        return PreparedAudio(player: player)
    }
}
