import CoreGraphics
import Foundation
import Testing
@testable import K1DeckCore

// Nothing here may open an app or a website, or post an event: that would act on the machine running the tests.

@MainActor @Test(arguments: [
    (MediaCommand.playPause, 16), (.next, 17), (.previous, 18), (.mute, 7), (.volumeUp, 0), (.volumeDown, 1),
])
func mediaCommandsHaveTheSystemKeyCodes(command: MediaCommand, code: Int) {
    #expect(ActionRunner.mediaKeyCode(command) == code)
}

@MainActor @Test func mediaEventDataHoldsTheKeyCodeAndDirection() {
    #expect(ActionRunner.mediaData1(.next, isDown: true) == 0x11_0A00)
    #expect(ActionRunner.mediaData1(.next, isDown: false) == 0x11_0B00)
}

@MainActor @Test func hotkeysKeepOnlyModifierFlags() {
    let kept: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn]
    let dropped: CGEventFlags = [.maskAlphaShift, .maskNumericPad, .maskHelp, .maskNonCoalesced]

    #expect(ActionRunner.hotkeyFlags(kept.union(dropped).rawValue) == kept)
    #expect(ActionRunner.hotkeyFlags(UInt64.max) == kept)
    #expect(ActionRunner.hotkeyFlags(0) == [])
}

@MainActor @Test(arguments: [
    ("example.com", "https://example.com"),
    ("example.com/path", "https://example.com/path"),
    ("  example.com \n", "https://example.com"),
    ("localhost:3000", "https://localhost:3000"),
    ("localhost:3000/path", "https://localhost:3000/path"),
    ("http://localhost:3000", "http://localhost:3000"),
    ("HTTPS://Example.com", "HTTPS://Example.com"),
])
func websiteCompletesAndKeepsWebAddresses(text: String, expected: String) {
    #expect(ActionRunner.website(from: text)?.absoluteString == expected)
}

@MainActor @Test(arguments: [
    "file:///etc/hosts", "javascript:alert(1)", "mailto:someone@example.com", "ftp://example.com",
    "", "   ", "two words", "https://", "https:example.com",
])
func websiteRejectsEverythingElse(text: String) {
    #expect(ActionRunner.website(from: text) == nil)
}

@MainActor @Test func noActionIsDone() {
    #expect(ActionRunner().run(.none) == .done)
}

@MainActor @Test func openingAMissingAppSaysSo() {
    let path = "/nonexistent-\(UUID().uuidString)/Nope.app"

    #expect(ActionRunner().run(.openApp(path: path)) == .appMissing)
}
