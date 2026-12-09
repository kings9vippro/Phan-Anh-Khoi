import SwiftUI
import UIKit

/// Decoding and downsampling belong to ArtworkLoader's actor. Rows keep only the thumbnail
/// while visible; an invalid/missing cover falls back to our own waveform.
struct TrackArtwork: View {
    @EnvironmentObject private var player: PlayerStore
    let track: Track
    var size: CGFloat = 48
    @State private var artwork: UIImage?
    var body: some View {
        Group {
            if let artwork {
                Image(uiImage: artwork).resizable().scaledToFill()
            } else {
                SoundMark(size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
        .accessibilityHidden(true)
        .task(id: player.artworkURL(for: track)) {
            artwork = nil
            guard let url = player.artworkURL(for: track) else { return }
            let decoded = await ArtworkLoader.shared.image(for: url)
            guard !Task.isCancelled else { return }
            artwork = decoded
        }
        .onDisappear { artwork = nil }
    }
}
