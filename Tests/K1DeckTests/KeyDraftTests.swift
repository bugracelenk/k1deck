import Foundation
import K1DeckCore
import Testing
@testable import K1Deck

private let here = KeyTarget(pageID: UUID(), index: 0)
private let elsewhere = KeyTarget(pageID: UUID(), index: 0)

@Test(arguments: [ActionKind.openApp, .website, .hotkey])
func actionThatNeedsMoreIsNotStoredYet(kind: ActionKind) {
    var draft = KeyDraft()

    #expect(draft.choose(kind, at: here, current: .none) == nil)

    #expect(draft.shownKind(at: here, current: .none) == kind)
    #expect(draft.shownKind(at: elsewhere, current: .none) == .none)
}

@Test func completeActionsAreStoredAtOnce() {
    var draft = KeyDraft()
    #expect(draft.choose(.media, at: here, current: .none) == .media(.playPause))
    #expect(draft.choose(.none, at: here, current: .media(.mute)) == KeyAction.none)
    #expect(draft.kind == nil)
}

@Test func choosingTheCurrentKindAgainDropsTheDraft() {
    var draft = KeyDraft()
    _ = draft.choose(.website, at: here, current: .media(.mute))

    #expect(draft.choose(.media, at: here, current: .media(.mute)) == nil)

    #expect(draft.kind == nil)
}

@Test func draftIsDroppedWhenTheTargetChanges() {
    var draft = KeyDraft()
    _ = draft.choose(.hotkey, at: here, current: .none)
    draft.keep(onlyAt: here)
    #expect(draft.kind == .hotkey)

    draft.keep(onlyAt: elsewhere)

    #expect(draft.kind == nil)
}

@Test func customIconStaysOnlyWhileTheKindDoes() {
    let key = KeyConfig(action: .openApp(path: "/a.app"), iconFile: "x.png")

    #expect(key.setting(.openApp(path: "/b.app")) == KeyConfig(action: .openApp(path: "/b.app"), iconFile: "x.png"))
    #expect(key.setting(.media(.next)) == KeyConfig(action: .media(.next)))
    #expect(key.setting(.none) == KeyConfig())
}

@Test func keysAreNamedAfterWhatTheyDo() throws {
    #expect(KeyConfig().title == "Empty")
    #expect(KeyConfig(action: .openApp(path: "/nowhere/WhatsApp.app")).title == "WhatsApp")
    #expect(KeyConfig(action: .media(.playPause)).title == "Play/Pause")
    #expect(KeyConfig(action: .website(try #require(URL(string: "https://example.com/a")))).title == "example.com")
    #expect(KeyConfig(action: .hotkey(Hotkey(keyCode: 40, modifiers: 0, label: "⌘K"))).title == "⌘K")
}

@Test func tilesReadWithNumberNameAndState() {
    #expect(tileLabel(index: 0, name: "WhatsApp", isMissing: false, isSelected: true) == "Key 1, WhatsApp, selected")
    #expect(tileLabel(index: 5, name: "Nope", isMissing: true, isSelected: false) == "Key 6, Nope, app missing")
}
