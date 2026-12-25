import AppKit
import K1DeckCore
import Testing
@testable import K1Deck

private let labels: [(UInt16, CGEventFlags, String, String)] = [
    (40, .maskCommand, "k", "⌘K"),
    (40, [.maskCommand, .maskShift, .maskAlternate, .maskControl, .maskSecondaryFn], "k", "fn⌃⌥⇧⌘K"),
    (96, .maskSecondaryFn, "", "F5"),
    (123, [.maskSecondaryFn, .maskControl], "", "⌃←"),
    (49, .maskAlternate, " ", "⌥Space"),
    (36, .maskCommand, "\r", "⌘Return"),
]

@Test(arguments: labels)
func hotkeyLabelHasModifiersInOrderAndThenTheKey(
    keyCode: UInt16, modifiers: CGEventFlags, characters: String, expected: String
) {
    #expect(HotkeyLabel.label(keyCode: keyCode, modifiers: modifiers, characters: characters) == expected)
}

@Test func aModifierIsRequiredExceptForFunctionKeys() {
    #expect(!HotkeyLabel.isAccepted(keyCode: 40, modifiers: []))
    // The arrows always carry the fn flag, which the user did not press.
    #expect(!HotkeyLabel.isAccepted(keyCode: 123, modifiers: .maskSecondaryFn))
    #expect(HotkeyLabel.isAccepted(keyCode: 123, modifiers: [.maskSecondaryFn, .maskCommand]))
    #expect(HotkeyLabel.isAccepted(keyCode: 40, modifiers: .maskShift))
    #expect(HotkeyLabel.isAccepted(keyCode: 40, modifiers: .maskSecondaryFn))
    #expect(HotkeyLabel.isAccepted(keyCode: 96, modifiers: []))
}

@MainActor @Test func recorderCapturesOneCombination() {
    let recorder = HotkeyRecorder()
    var recorded: [Hotkey] = []
    recorder.start { recorded.append($0) }
    #expect(recorder.isRecording)

    recorder.handle(keyCode: 40, flags: [], characters: "k")
    #expect(recorder.isRecording)
    #expect(recorder.needsModifier)
    #expect(recorded.isEmpty)

    recorder.handle(keyCode: 40, flags: [.command, .shift, .capsLock], characters: "k")
    #expect(!recorder.isRecording)
    let flags: CGEventFlags = [.maskCommand, .maskShift]
    #expect(recorded == [Hotkey(keyCode: 40, modifiers: flags.rawValue, label: "⇧⌘K")])

    recorder.handle(keyCode: 40, flags: .command, characters: "k")
    #expect(recorded.count == 1)
}

@MainActor @Test func escapeCancelsRecording() {
    let recorder = HotkeyRecorder()
    var recorded: [Hotkey] = []
    recorder.start { recorded.append($0) }

    recorder.handle(keyCode: 53, flags: [], characters: "\u{1B}")

    #expect(!recorder.isRecording)
    #expect(recorded.isEmpty)
}
