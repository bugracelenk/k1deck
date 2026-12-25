import Foundation
import K1DeckCore

extension MediaCommand {
    var title: String {
        switch self {
        case .playPause: "Play/Pause"
        case .next: "Next"
        case .previous: "Previous"
        case .mute: "Mute"
        case .volumeUp: "Volume up"
        case .volumeDown: "Volume down"
        }
    }
}

extension KeyConfig {
    /// What the key is called on its tile.
    var title: String {
        switch action {
        case .none: "Empty"
        case .openApp(let path): InstalledApps.name(atPath: path)
        case .media(let command): command.title
        case .website(let url): url.host() ?? url.absoluteString
        case .hotkey(let hotkey): hotkey.label
        }
    }
}

/// What a tile reads to VoiceOver.
func tileLabel(index: Int, name: String, isMissing: Bool, isSelected: Bool) -> String {
    var parts = ["Key \(index + 1)", name]
    if isMissing { parts.append("app missing") }
    if isSelected { parts.append("selected") }
    return parts.joined(separator: ", ")
}
