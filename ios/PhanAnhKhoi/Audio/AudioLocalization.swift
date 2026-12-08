import Foundation

func audioText(_ key: String, _ fallback: String) -> String {
    NSLocalizedString(key, value: fallback, comment: "Local audio library and playback status")
}
