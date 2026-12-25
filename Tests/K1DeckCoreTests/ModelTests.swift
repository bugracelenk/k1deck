import Foundation
import Testing
import K1DeckCore

private let mute = KeyConfig(action: .media(.mute))
private let blankKeys = [KeyConfig](repeating: KeyConfig(), count: 6)

/// A blank config grown to `count` scenes, with the first one selected.
private func config(scenes count: Int) -> DeckConfig {
    var config = DeckConfig.blank()
    for _ in 1..<count { config.addScene() }
    config.currentScene = 0
    return config
}

/// A blank config whose scene has `count` pages, with the first one selected.
private func config(pages count: Int) -> DeckConfig {
    var config = DeckConfig.blank()
    for _ in 1..<count { config.addPage() }
    config.scenes[0].currentPage = 0
    return config
}

@Test func blankConfigHasOneSceneWithOneBlankPage() {
    let config = DeckConfig.blank()

    #expect(config.version == 1)
    #expect(config.brightness == 25)
    #expect(config.currentScene == 0)
    #expect(config.scenes.map(\.name) == ["Scene 1"])
    #expect(config.scenes[0].pages.count == 1)
    #expect(config.scenes[0].currentPage == 0)
    #expect(config.page.keys == blankKeys)
    #expect(config.isValid())
}

@Test(arguments: [(1, 1), (-1, 2), (3, 0), (4, 1), (-4, 2), (Int.max, 1), (Int.min, 1)])
func turningScenesWraps(step: Int, expected: Int) {
    var config = config(scenes: 3)
    config.turnScene(by: step)
    #expect(config.currentScene == expected)
}

@Test(arguments: [(1, 1), (-1, 2), (3, 0), (4, 1), (-4, 2), (Int.max, 1), (Int.min, 1)])
func turningPagesWraps(step: Int, expected: Int) {
    var config = config(pages: 3)
    config.turnPage(by: step)
    #expect(config.scenes[0].currentPage == expected)
    #expect(config.page.id == config.scenes[0].pages[expected].id)
}

@Test(arguments: [1, -1, 5])
func turningASingleSceneOrPageStaysInPlace(step: Int) {
    var config = DeckConfig.blank()
    let before = config
    config.turnScene(by: step)
    config.turnPage(by: step)
    #expect(config == before)
}

@Test func eachSceneKeepsItsOwnCurrentPage() {
    var config = config(scenes: 2)
    config.addPage()
    config.addPage()
    config.turnScene(by: 1)
    config.addPage()
    #expect(config.scenes.map(\.currentPage) == [2, 1])

    config.turnScene(by: -1)
    #expect(config.page.id == config.scenes[0].pages[2].id)
    config.turnScene(by: 1)
    #expect(config.page.id == config.scenes[1].pages[1].id)
}

@Test func addPageInsertsABlankPageAfterTheCurrentOneAndSelectsIt() {
    var config = config(pages: 2)
    config.setKey(0, mute)
    let old = config.scenes[0].pages.map(\.id)

    config.addPage()

    let new = config.scenes[0].pages.map(\.id)
    #expect(new.count == 3)
    #expect([new[0], new[2]] == old)
    #expect(!old.contains(new[1]))
    #expect(config.scenes[0].currentPage == 1)
    #expect(config.page.keys == blankKeys)
}

@Test func removePageKeepsTheLastPage() {
    var config = DeckConfig.blank()
    config.setKey(0, mute)
    let before = config

    let removed = config.removePage()

    #expect(!removed)
    #expect(config == before)
}

@Test func removePageSelectsTheFollowingPage() {
    var config = config(pages: 3)
    config.turnPage(by: 1)
    let ids = config.scenes[0].pages.map(\.id)

    let removed = config.removePage()

    #expect(removed)
    #expect(config.scenes[0].pages.map(\.id) == [ids[0], ids[2]])
    #expect(config.page.id == ids[2])
}

@Test func removingTheFinalPageSelectsTheOneBeforeIt() {
    var config = config(pages: 3)
    config.turnPage(by: -1)
    let ids = config.scenes[0].pages.map(\.id)

    let removed = config.removePage()

    #expect(removed)
    #expect(config.scenes[0].currentPage == 1)
    #expect(config.page.id == ids[1])
}

@Test func deleteSceneKeepsTheLastScene() {
    var config = DeckConfig.blank()
    let before = config

    let deleted = config.deleteScene(config.scenes[0].id)

    #expect(!deleted)
    #expect(config == before)
}

@Test func deleteSceneIgnoresAnUnknownID() {
    var config = config(scenes: 2)
    let before = config

    let deleted = config.deleteScene(UUID())

    #expect(!deleted)
    #expect(config == before)
}

@Test(arguments: [
    // current scene, deleted scene, current scene afterwards (all as indices into the original three)
    (1, 1, 2),
    (2, 2, 1),
    (2, 0, 2),
    (0, 2, 0),
    (1, 0, 1),
])
func deleteSceneKeepsOrMovesTheSelection(current: Int, deleted: Int, selected: Int) {
    var config = config(scenes: 3)
    config.currentScene = current
    let ids = config.scenes.map(\.id)

    let wasDeleted = config.deleteScene(ids[deleted])

    #expect(wasDeleted)
    #expect(config.scenes.map(\.id) == ids.filter { $0 != ids[deleted] })
    #expect(config.scenes[config.currentScene].id == ids[selected])
}

@Test func addSceneSelectsTheNewSceneWithOneBlankPage() {
    var config = DeckConfig.blank()
    config.setKey(0, mute)

    config.addScene()

    #expect(config.scenes.map(\.name) == ["Scene 1", "Scene 2"])
    #expect(config.currentScene == 1)
    #expect(config.scenes[1].pages.count == 1)
    #expect(config.page.keys == blankKeys)
    #expect(config.isValid())
}

@Test func addSceneUsesTheFirstUnusedNumber() {
    var config = config(scenes: 3)
    config.renameScene(config.scenes[1].id, to: "Work")

    config.addScene()
    config.addScene()

    #expect(config.scenes.map(\.name) == ["Scene 1", "Work", "Scene 3", "Scene 2", "Scene 4"])
}

@Test func renameSceneTrimsTheName() {
    var config = DeckConfig.blank()
    config.renameScene(config.scenes[0].id, to: "  Video calls \n")
    #expect(config.scenes[0].name == "Video calls")
}

@Test(arguments: ["", "   ", " \n\t "])
func renamingToOnlySpacesKeepsTheOldName(name: String) {
    var config = DeckConfig.blank()
    config.renameScene(config.scenes[0].id, to: name)
    #expect(config.scenes[0].name == "Scene 1")
}

@Test func setKeyChangesOnlyTheCurrentPage() {
    var config = config(pages: 2)
    config.turnPage(by: 1)

    config.setKey(5, mute)

    #expect(config.scenes[0].pages[1].keys[5] == mute)
    #expect(config.scenes[0].pages[0].keys == blankKeys)
}

@Test(arguments: [-1, 6])
func setKeyIgnoresAnIndexOutsideTheKeys(index: Int) {
    var config = DeckConfig.blank()
    let before = config
    config.setKey(index, mute)
    #expect(config == before)
}

@Test(arguments: [
    "", ".", "..", "/", "a/b.png", "../a.png", "/etc/hosts",
])
func iconFileMustBeAPlainName(name: String) {
    var config = DeckConfig.blank()
    config.setKey(0, KeyConfig(iconFile: name))
    #expect(!config.isValid())
}

@Test func plainIconNameIsValid() {
    var config = DeckConfig.blank()
    config.setKey(0, KeyConfig(iconFile: "0A1B..2C.png"))
    #expect(config.isValid())
}

@Test(arguments: [
    ("http://example.com", true),
    ("https://example.com/a?b=c", true),
    ("HTTPS://example.com", true),
    ("file:///etc/hosts", false),
    ("ftp://example.com", false),
    ("example.com", false),
])
func websiteMustUseHTTPOrHTTPS(address: String, isValid: Bool) throws {
    var config = DeckConfig.blank()
    config.setKey(0, KeyConfig(action: .website(try #require(URL(string: address)))))
    #expect(config.isValid() == isValid)
}

@Test(arguments: [0, 100])
func brightnessLimitsAreValid(brightness: Int) {
    var config = DeckConfig.blank()
    config.brightness = brightness
    #expect(config.isValid())
}

private let invalidEdits: [String: @Sendable (inout DeckConfig) -> Void] = [
    "version": { $0.version = 2 },
    "no scenes": { $0.scenes = [] },
    "no pages": { $0.scenes[1].pages = [] },
    "5 keys": { $0.scenes[1].pages[0].keys.removeLast() },
    "7 keys": { $0.scenes[1].pages[0].keys.append(KeyConfig()) },
    "current scene too high": { $0.currentScene = 2 },
    "current scene negative": { $0.currentScene = -1 },
    "current page too high": { $0.scenes[1].currentPage = 1 },
    "current page negative": { $0.scenes[1].currentPage = -1 },
    "brightness too high": { $0.brightness = 101 },
    "brightness negative": { $0.brightness = -1 },
    "repeated scene ID": { $0.scenes[1] = DeckScene(id: $0.scenes[0].id, name: "Copy", pages: [Page()]) },
    "repeated page ID": { $0.scenes[1].pages = [$0.scenes[0].pages[0]] },
]

@Test(arguments: invalidEdits.keys.sorted())
func rejectsAnInvalidConfig(problem: String) throws {
    var config = config(scenes: 2)
    #expect(config.isValid())

    let edit = try #require(invalidEdits[problem])
    edit(&config)

    #expect(!config.isValid())
}
