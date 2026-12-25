import AppKit
import os

public enum ActionResult: Equatable, Sendable { case done, appMissing, needsAccessibility }

@MainActor public protocol ActionRunning {
    func run(_ action: KeyAction) -> ActionResult
}

private let log = Logger(subsystem: "com.k1deck.app", category: "actions")

/// Does what a key is set to do.
@MainActor public struct ActionRunner: ActionRunning {
    public init() {}

    /// Media keys and hotkeys need the Accessibility permission. Asking for it is left to the caller.
    public func run(_ action: KeyAction) -> ActionResult {
        switch action {
        case .none:
            return .done
        case .openApp(let path):
            return openApp(at: path)
        case .website(let url):
            if Self.isWebURL(url) {
                NSWorkspace.shared.open(url)
            }
            return .done
        case .media(let command):
            guard AXIsProcessTrusted() else { return .needsAccessibility }
            post(command)
            return .done
        case .hotkey(let hotkey):
            guard AXIsProcessTrusted() else { return .needsAccessibility }
            post(hotkey)
            return .done
        }
    }

    /// The system's code for a media key (`NX_KEYTYPE_*`).
    public static func mediaKeyCode(_ c: MediaCommand) -> Int {
        switch c {
        case .playPause: 16
        case .next: 17
        case .previous: 18
        case .mute: 7
        case .volumeUp: 0
        case .volumeDown: 1
        }
    }

    /// The web address the user typed, with `https://` added if it names no scheme. Nil if it is not one.
    public static func website(from text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A colon followed by a port number belongs to a host, as in `localhost:3000`, not to a scheme.
        let scheme = /^[A-Za-z][A-Za-z0-9+.\-]*:(?![0-9]{1,5}([\/?#]|$))/
        let address = text.prefixMatch(of: scheme) == nil ? "https://" + text : text
        guard let url = URL(string: address), isWebURL(url), url.host()?.isEmpty == false else { return nil }
        return url
    }

    /// The `data1` of the system event for one half of a media key press.
    static func mediaData1(_ command: MediaCommand, isDown: Bool) -> Int {
        (mediaKeyCode(command) << 16) | ((isDown ? 0xA : 0xB) << 8)
    }

    /// The stored modifiers of a hotkey, without any other event flags.
    static func hotkeyFlags(_ modifiers: UInt64) -> CGEventFlags {
        CGEventFlags(rawValue: modifiers)
            .intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn])
    }

    private static func isWebURL(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased())
    }

    private func openApp(at path: String) -> ActionResult {
        let url = URL(filePath: path)
        // Some system apps, such as Safari, are symbolic links, which do not count as applications themselves.
        let values = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isApplicationKey])
        guard values?.isApplication == true else { return .appMissing }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        // The completion handler runs off the main actor.
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { @Sendable _, error in
            if let error {
                log.error("Could not open \(path): \(error.localizedDescription)")
            }
        }
        return .done
    }

    private func post(_ command: MediaCommand) {
        for isDown in [true, false] {
            let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: isDown ? 0xA00 : 0xB00),
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                // The subtype of media key events (`NX_SUBTYPE_AUX_CONTROL_BUTTONS`).
                subtype: 8,
                data1: Self.mediaData1(command, isDown: isDown),
                data2: -1
            )
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    private func post(_ hotkey: Hotkey) {
        let flags = Self.hotkeyFlags(hotkey.modifiers)
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: hotkey.keyCode, keyDown: isDown)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }
}
