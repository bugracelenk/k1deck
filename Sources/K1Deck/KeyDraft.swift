import Foundation
import K1DeckCore

/// The five things a key can do, without their settings.
enum ActionKind: CaseIterable {
    case none, openApp, media, website, hotkey

    var title: String {
        switch self {
        case .none: "Nothing"
        case .openApp: "Open app"
        case .media: "Media"
        case .website: "Open website"
        case .hotkey: "Hotkey"
        }
    }
}

extension KeyAction {
    var kind: ActionKind {
        switch self {
        case .none: .none
        case .openApp: .openApp
        case .media: .media
        case .website: .website
        case .hotkey: .hotkey
        }
    }
}

extension KeyConfig {
    /// The key with another action. A chosen icon stays only while the kind of action does.
    func setting(_ action: KeyAction) -> KeyConfig {
        KeyConfig(action: action, iconFile: action.kind == self.action.kind ? iconFile : nil)
    }
}

/// One key of one page.
struct KeyTarget: Equatable {
    let pageID: UUID
    let index: Int
}

/// A kind of action that was chosen but still lacks its setting. It is never stored.
struct KeyDraft {
    private(set) var target: KeyTarget?
    private(set) var kind: ActionKind?

    /// Returns the action to store at once, if `kind` is complete without further input.
    mutating func choose(_ kind: ActionKind, at target: KeyTarget, current: KeyAction) -> KeyAction? {
        clear()
        guard kind != current.kind else { return nil }
        switch kind {
        case .none:
            return KeyAction.none
        case .media:
            return .media(.playPause)
        case .openApp, .website, .hotkey:
            self.target = target
            self.kind = kind
            return nil
        }
    }

    /// The kind that the editor of `target` shows.
    func shownKind(at target: KeyTarget, current: KeyAction) -> ActionKind {
        if let kind, self.target == target { return kind }
        return current.kind
    }

    /// Drops the choice unless it was made for `target`.
    mutating func keep(onlyAt target: KeyTarget?) {
        if self.target != target {
            clear()
        }
    }

    mutating func clear() {
        target = nil
        kind = nil
    }
}
