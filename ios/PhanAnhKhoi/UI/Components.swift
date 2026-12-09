import SwiftUI

/// Static, original vector artwork. No decoded artwork or rendering loop is needed.
struct SoundMark: View {
    var size: CGFloat = 72
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.29)
                .fill(Color.accentColor.opacity(0.12))
            HStack(spacing: size * 0.055) {
                ForEach(Array([0.22, 0.43, 0.66, 0.38, 0.24].enumerated()), id: \.offset) { _, height in
                    Capsule().fill(Color.accentColor).frame(width: size * 0.07, height: size * CGFloat(height))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct GlassSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var radius: CGFloat = 24
    func body(content: Content) -> some View {
        content
            .background {
                if reduceTransparency {
                    RoundedRectangle(cornerRadius: radius).fill(Color(uiColor: .secondarySystemBackground))
                } else {
                    RoundedRectangle(cornerRadius: radius).fill(.regularMaterial)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

extension View {
    func glassSurface(radius: CGFloat = 24) -> some View { modifier(GlassSurface(radius: radius)) }
}

struct ControlButton: View {
    let key: LocalizedStringKey
    let symbol: String
    var identifier: String = ""
    var prominent: Bool = false
    var disabled: Bool = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: prominent ? 27 : 21, weight: .semibold))
                .frame(minWidth: prominent ? 64 : 48, minHeight: prominent ? 64 : 48)
                .background(prominent ? Color.accentColor.opacity(0.13) : Color.clear, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(key))
        .accessibilityIdentifier(identifier)
        .disabled(disabled)
    }
}

func playbackTime(_ time: Double) -> String {
    let value = time.isFinite ? max(0, Int(time)) : 0
    return String(format: "%d:%02d", value / 60, value % 60)
}

struct TrackRow: View {
    @EnvironmentObject private var player: PlayerStore
    let track: Track
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                TrackArtwork(track: track, size: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title).font(.body.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                    Text(player.isImporting ? NSLocalizedString("library.importing", comment: "Library operation in progress") : (track.artist ?? NSLocalizedString("track.local", comment: "Imported local audio")))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if player.favoriteIDs.contains(track.id) {
                    Image(systemName: "heart.fill").font(.caption).foregroundStyle(Color.accentColor).accessibilityHidden(true)
                }
                if player.currentTrack?.id == track.id {
                    Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "pause.fill")
                        .foregroundStyle(Color.accentColor).accessibilityHidden(true)
                } else {
                    Image(systemName: "play.fill").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .frame(minHeight: 56)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(track.title))
        .accessibilityHint(Text(LocalizedStringKey(player.isImporting ? "library.importing" : "track.playHint")))
        .disabled(player.isImporting)
    }
}
