import CoreGraphics
import Foundation

/// How a recorded key combination is shown, and which combinations are taken.
enum HotkeyLabel {
    /// In the order of their symbols.
    private static let symbols: [(flag: CGEventFlags, symbol: String)] = [
        (.maskSecondaryFn, "fn"), (.maskControl, "⌃"), (.maskAlternate, "⌥"), (.maskShift, "⇧"),
        (.maskCommand, "⌘"),
    ]

    private static let functionKeys: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9",
        109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17",
        79: "F18", 80: "F19", 90: "F20",
    ]

    /// Keys without a printable character.
    private static let namedKeys: [UInt16: String] = [
        36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 53: "Escape", 71: "Clear", 76: "Enter",
        114: "Help", 115: "Home", 116: "Page Up", 117: "Forward Delete", 119: "End", 121: "Page Down",
        123: "←", 124: "→", 125: "↓", 126: "↑",
    ]

    /// Keys whose events carry the fn flag although fn was not pressed.
    private static let implicitFnKeys: Set<UInt16> =
        Set(functionKeys.keys).union([114, 115, 116, 117, 119, 121, 123, 124, 125, 126])

    /// `characters` is what the key types without any modifier, on the current keyboard layout.
    static func label(keyCode: UInt16, modifiers: CGEventFlags, characters: String) -> String {
        let pressed = pressedByUser(modifiers, keyCode: keyCode)
        let prefix = symbols.filter { pressed.contains($0.flag) }.map(\.symbol).joined()
        let name = functionKeys[keyCode] ?? namedKeys[keyCode]
            ?? (characters.isEmpty ? "Key \(keyCode)" : characters.uppercased(with: .current))
        return prefix + name
    }

    /// A plain key would be typed rather than used as a hotkey; a function key types nothing.
    static func isAccepted(keyCode: UInt16, modifiers: CGEventFlags) -> Bool {
        functionKeys[keyCode] != nil
            || symbols.contains { pressedByUser(modifiers, keyCode: keyCode).contains($0.flag) }
    }

    private static func pressedByUser(_ modifiers: CGEventFlags, keyCode: UInt16) -> CGEventFlags {
        implicitFnKeys.contains(keyCode) ? modifiers.subtracting(.maskSecondaryFn) : modifiers
    }
}
