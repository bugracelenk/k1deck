import AppKit
import K1DeckCore
import Observation

/// Captures one key combination. The keyboard is watched only while recording.
@MainActor @Observable final class HotkeyRecorder {
    private static let escapeKeyCode: UInt16 = 53

    private(set) var isRecording = false
    /// Whether the last key was refused for lacking a modifier.
    private(set) var needsModifier = false

    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var onRecord: ((Hotkey) -> Void)?

    func start(onRecord: @escaping (Hotkey) -> Void) {
        stop()
        self.onRecord = onRecord
        isRecording = true
        // Returning nil keeps the event from reaching anything else.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRecording else { return event }
            if !event.isARepeat {
                self.handle(
                    keyCode: event.keyCode, flags: event.modifierFlags,
                    characters: event.characters(byApplyingModifiers: []) ?? "")
            }
            return nil
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        onRecord = nil
        isRecording = false
        needsModifier = false
    }

    /// One key press. Escape cancels.
    func handle(keyCode: UInt16, flags: NSEvent.ModifierFlags, characters: String) {
        guard isRecording else { return }
        if keyCode == Self.escapeKeyCode {
            stop()
            return
        }

        var modifiers: CGEventFlags = []
        if flags.contains(.command) { modifiers.insert(.maskCommand) }
        if flags.contains(.option) { modifiers.insert(.maskAlternate) }
        if flags.contains(.control) { modifiers.insert(.maskControl) }
        if flags.contains(.shift) { modifiers.insert(.maskShift) }
        // Kept for the keys that carry it anyway: macOS expects it when such a combination is sent.
        if flags.contains(.function) { modifiers.insert(.maskSecondaryFn) }

        guard HotkeyLabel.isAccepted(keyCode: keyCode, modifiers: modifiers) else {
            needsModifier = true
            return
        }
        let label = HotkeyLabel.label(keyCode: keyCode, modifiers: modifiers, characters: characters)
        let hotkey = Hotkey(keyCode: keyCode, modifiers: modifiers.rawValue, label: label)
        let onRecord = onRecord
        stop()
        onRecord?(hotkey)
    }
}
