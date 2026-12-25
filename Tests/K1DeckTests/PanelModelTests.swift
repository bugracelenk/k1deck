import AppKit
@testable import K1DeckCore
import Testing
@testable import K1Deck

private func twoPagesTwoScenes() -> DeckConfig {
    DeckConfig(scenes: [DeckScene(name: "A", pages: [Page(), Page()]), DeckScene(name: "B")], currentScene: 0)
}

// MARK: - Editing a key

@MainActor @Test func halfFinishedActionIsNeverStored() async throws {
    try await withPanel { panel in
        panel.model.select(1)
        for kind in [ActionKind.openApp, .website, .hotkey] {
            panel.model.chooseKind(kind)

            #expect(panel.model.shownKind == kind)
            #expect(panel.key == KeyConfig())
        }

        panel.model.chooseKind(.media)
        #expect(panel.key.action == .media(.playPause))
        panel.model.chooseMedia(.next)
        #expect(panel.key.action == .media(.next))
    }
}

@MainActor @Test func anotherAppKeepsTheCustomIconAndAnotherKindDropsIt() async throws {
    var config = DeckConfig.blank()
    config.setKey(0, KeyConfig(action: .openApp(path: "/a.app"), iconFile: "x.png"))
    try await withPanel(config) { panel in
        panel.model.select(0)
        #expect(panel.model.canResetIcon)

        panel.model.chooseApp("/b.app")
        #expect(panel.key == KeyConfig(action: .openApp(path: "/b.app"), iconFile: "x.png"))

        panel.model.chooseKind(.media)
        #expect(panel.key == KeyConfig(action: .media(.playPause)))
        #expect(!panel.model.canResetIcon)
    }
}

@MainActor @Test func resettingTheIconRemovesIt() async throws {
    var config = DeckConfig.blank()
    config.setKey(2, KeyConfig(action: .media(.mute), iconFile: "x.png"))
    try await withPanel(config) { panel in
        panel.model.select(2)

        panel.model.resetIcon()

        #expect(panel.key == KeyConfig(action: .media(.mute)))
    }
}

enum Departure: CaseIterable { case otherTile, otherPage, otherScene }

@MainActor @Test(arguments: Departure.allCases)
func unfinishedChoiceIsDroppedOnLeaving(departure: Departure) async throws {
    try await withPanel(twoPagesTwoScenes()) { panel in
        panel.model.select(0)
        panel.model.chooseKind(.hotkey)
        panel.model.startRecording()

        switch departure {
        case .otherTile:
            panel.model.select(1)
            panel.model.select(0)
        case .otherPage:
            panel.controller.edit { $0.turnPage(by: 1) }
            panel.model.visiblePageChanged()
            panel.controller.edit { $0.turnPage(by: 1) }
            panel.model.visiblePageChanged()
        case .otherScene:
            panel.controller.edit { $0.turnScene(by: 1) }
            panel.model.visiblePageChanged()
            panel.controller.edit { $0.turnScene(by: 1) }
            panel.model.visiblePageChanged()
        }

        #expect(panel.model.shownKind == ActionKind.none)
        #expect(!panel.model.recorder.isRecording)
    }
}

@MainActor @Test func recordedHotkeyIsStored() async throws {
    try await withPanel { panel in
        panel.model.select(0)
        panel.model.chooseKind(.hotkey)
        panel.model.startRecording()

        panel.model.recorder.handle(keyCode: 96, flags: .function, characters: "")

        let flags = CGEventFlags.maskSecondaryFn.rawValue
        #expect(panel.key.action == .hotkey(Hotkey(keyCode: 96, modifiers: flags, label: "F5")))
    }
}

@MainActor @Test func websiteIsStoredOnlyWhenItIsAnAddress() async throws {
    try await withPanel { panel in
        panel.model.select(0)
        panel.model.chooseKind(.website)

        panel.model.editWebsite("ftp://example.com")
        panel.model.commitWebsite()
        #expect(panel.model.websiteRefused)
        #expect(panel.key == KeyConfig())

        panel.model.editWebsite("example.com")
        #expect(!panel.model.websiteRefused)
        panel.model.commitWebsite()

        let url = try #require(URL(string: "https://example.com"))
        #expect(panel.key.action == .website(url))
        #expect(panel.model.websiteText == "https://example.com")
    }
}

@MainActor @Test func pickedImageBecomesTheIcon() async throws {
    try await withPanel { panel in
        let file = panel.root.appending(path: "red.png")
        try writePNG(file)
        panel.model.select(3)

        panel.model.chooseIcon()
        panel.system.pick?(file)

        #expect(panel.system.choices == [.image])
        try await wait("the icon") { panel.key.iconFile != nil }
    }
}

@MainActor @Test func pickedFileIsDroppedWhenAnotherPageIsShownByThen() async throws {
    try await withPanel(twoPagesTwoScenes()) { panel in
        let file = panel.root.appending(path: "red.png")
        try writePNG(file)
        panel.model.select(0)

        panel.model.chooseIcon()
        panel.controller.edit { $0.turnPage(by: 1) }
        panel.system.pick?(file)
        try await Task.sleep(for: .milliseconds(100))

        #expect(panel.controller.config.scenes[0].pages.allSatisfy { $0.keys[0].iconFile == nil })

        panel.model.chooseKind(.openApp)
        panel.model.chooseOtherApp()
        panel.model.select(1)
        panel.system.pick?(URL(filePath: "/Some.app"))
        #expect(panel.controller.config.page.keys.allSatisfy { $0.action == .none })
    }
}

@MainActor @Test func pickedAppBecomesTheAction() async throws {
    try await withPanel { panel in
        panel.model.select(0)
        panel.model.chooseKind(.openApp)

        panel.model.chooseOtherApp()
        panel.system.pick?(URL(filePath: "/Some.app", directoryHint: .isDirectory))

        #expect(panel.system.choices == [.app])
        #expect(panel.key.action == .openApp(path: "/Some.app"))
    }
}

// MARK: - Scenes and pages

@MainActor @Test func sceneIsDeletedOnlyAfterConfirming() async throws {
    try await withPanel(twoPagesTwoScenes()) { panel in
        panel.model.askDeleteScene()
        #expect(panel.model.confirmation == .deleteScene(panel.controller.config.scenes[0].id))
        #expect(panel.controller.config.scenes.count == 2)

        panel.model.confirm()

        #expect(panel.controller.config.scenes.map(\.name) == ["B"])
        #expect(panel.model.confirmation == nil)
        panel.model.askDeleteScene()
        #expect(panel.model.confirmation == nil)
    }
}

@MainActor @Test func confirmationNeverAppliesToAnotherSceneOrPage() async throws {
    try await withPanel(twoPagesTwoScenes()) { panel in
        panel.model.askDeleteScene()
        panel.controller.edit { $0.turnScene(by: 1) }
        panel.model.confirm()
        #expect(panel.controller.config.scenes.count == 2)

        panel.controller.edit { $0.turnScene(by: 1) }
        panel.model.askRemovePage()
        panel.controller.edit { $0.turnPage(by: 1) }
        panel.model.visiblePageChanged()
        #expect(panel.model.confirmation == nil)
        #expect(panel.controller.config.scenes[0].pages.count == 2)
    }
}

@MainActor @Test func pageIsAddedAndRemovedAfterConfirming() async throws {
    try await withPanel { panel in
        panel.model.askRemovePage()
        #expect(panel.model.confirmation == nil)

        panel.model.addPage()
        #expect(panel.controller.config.scenes[0].pages.count == 2)
        #expect(panel.controller.config.scenes[0].currentPage == 1)

        panel.model.askRemovePage()
        panel.model.confirm()
        #expect(panel.controller.config.scenes[0].pages.count == 1)
    }
}

@MainActor @Test func sceneIsRenamedOnReturnAndNotOnCancel() async throws {
    try await withPanel { panel in
        panel.model.beginRename()
        #expect(panel.model.renameText == "Scene 1")
        panel.model.renameText = "Work"
        panel.model.cancelRename()
        #expect(panel.controller.config.scenes[0].name == "Scene 1")

        panel.model.beginRename()
        panel.model.renameText = "Work"
        panel.model.commitRename()
        #expect(panel.controller.config.scenes[0].name == "Work")
        #expect(!panel.model.isRenaming)
    }
}

@MainActor @Test func escapeCancelsWhatIsOpenBeforeItClosesThePanel() async throws {
    try await withPanel(twoPagesTwoScenes()) { panel in
        panel.model.select(0)
        panel.model.chooseKind(.hotkey)
        panel.model.beginRename()
        panel.model.askRemovePage()
        panel.model.startRecording()

        #expect(panel.model.escape())
        #expect(!panel.model.recorder.isRecording)
        #expect(panel.model.isRenaming)
        #expect(panel.model.escape())
        #expect(!panel.model.isRenaming)
        #expect(panel.model.escape())
        #expect(panel.model.confirmation == nil)
        #expect(panel.model.escape())
        #expect(panel.model.shownKind == ActionKind.none)
        #expect(!panel.model.escape())
    }
}

// MARK: - What was typed and not confirmed with Return

/// What makes the panel move on from a text field.
enum Leaving: CaseIterable {
    case close, otherTile, nextPage, pageKnob, addedPage, otherScene, sceneKnob, addedScene, iconPicker
}

@MainActor private func leave(_ leaving: Leaving, _ panel: Panel) {
    switch leaving {
    case .close: panel.model.close()
    case .otherTile: panel.model.select(1)
    case .nextPage: panel.model.turnPage(by: 1)
    case .pageKnob:
        panel.controller.handle(.knobTurn(knob: 2, by: 1))
        // As the panel's view does when the page changes.
        panel.model.visiblePageChanged()
    case .otherScene: panel.model.selectScene(panel.controller.config.scenes[1].id)
    case .sceneKnob:
        panel.controller.handle(.knobTurn(knob: 1, by: 1))
        panel.model.visiblePageChanged()
    case .addedPage: panel.model.addPage()
    case .addedScene: panel.model.addScene()
    case .iconPicker: panel.model.chooseIcon()
    }
}

/// The first key of the first page of the first scene, whatever is shown by now.
@MainActor private func firstKey(_ panel: Panel) -> KeyConfig {
    panel.controller.config.scenes[0].pages[0].keys[0]
}

@MainActor private func otherKeys(_ panel: Panel) -> [KeyConfig] {
    Array(panel.controller.config.scenes.flatMap(\.pages).flatMap(\.keys).dropFirst())
}

private func website(_ address: String) -> KeyAction {
    .website(URL(string: address)!)
}

@MainActor @Test(arguments: Leaving.allCases)
func typedAddressIsStoredOnItsKeyOnLeaving(leaving: Leaving) async throws {
    try await withPanel(twoPagesTwoScenes()) { panel in
        panel.model.select(0)
        panel.model.chooseKind(.website)
        panel.model.editWebsite("example.com")

        leave(leaving, panel)

        #expect(firstKey(panel).action == website("https://example.com"))
        let allBlank = otherKeys(panel).allSatisfy { $0 == KeyConfig() }
        #expect(allBlank)
        #expect(!panel.model.websiteRefused)
        let saved = try panel.store.load()
        #expect(saved == .loaded(panel.controller.config))
    }
}

@MainActor @Test(arguments: Leaving.allCases)
func pendingNameIsStoredOnItsSceneOnLeaving(leaving: Leaving) async throws {
    try await withPanel(twoPagesTwoScenes()) { panel in
        // The icon picker is opened from a key's editor.
        panel.model.select(0)
        panel.model.beginRename()
        panel.model.renameText = "Work"

        leave(leaving, panel)

        #expect(panel.controller.config.scenes[0].name == "Work")
        #expect(panel.controller.config.scenes[1].name == "B")
        #expect(!panel.model.isRenaming)
    }
}

@MainActor @Test func pendingNameIsStoredBeforeTheAppPickerOpens() async throws {
    try await withPanel { panel in
        panel.model.select(0)
        panel.model.chooseKind(.openApp)
        panel.model.beginRename()
        panel.model.renameText = "Work"

        panel.model.chooseOtherApp()

        #expect(panel.controller.config.scenes[0].name == "Work")
        panel.system.pick?(URL(filePath: "/Some.app"))
        #expect(panel.key.action == .openApp(path: "/Some.app"))
    }
}

@MainActor @Test func pickedIconStaysWithTheAddressTypedBeforeIt() async throws {
    try await withPanel { panel in
        let file = panel.root.appending(path: "red.png")
        try writePNG(file)
        panel.model.select(0)
        panel.model.chooseKind(.website)
        panel.model.editWebsite("example.com")

        panel.model.chooseIcon()
        panel.system.pick?(file)

        try await wait("the icon") { panel.key.iconFile != nil }
        #expect(panel.key.action == website("https://example.com"))
    }
}

@MainActor @Test(arguments: Leaving.allCases, ["", "  ", "ftp://example.com", "not an address"])
func unusableAddressIsDroppedOnLeaving(leaving: Leaving, text: String) async throws {
    var config = twoPagesTwoScenes()
    let stored = KeyConfig(action: website("https://stored.example"), iconFile: "x.png")
    config.setKey(0, stored)
    try await withPanel(config) { panel in
        panel.model.select(0)
        panel.model.editWebsite(text)

        leave(leaving, panel)

        #expect(firstKey(panel) == stored)
        #expect(!panel.model.websiteRefused)
        if leaving != .close {
            // Back on the key, the field shows the stored address again.
            panel.model.selectScene(panel.controller.config.scenes[0].id)
            panel.model.turnPage(by: -panel.controller.config.scenes[0].currentPage)
            panel.model.select(0)
            #expect(panel.model.websiteText == "https://stored.example")
        }
    }
}

@MainActor @Test func refusedAddressIsDroppedWithItsErrorOnLeaving() async throws {
    try await withPanel { panel in
        panel.model.select(0)
        panel.model.chooseKind(.website)
        panel.model.editWebsite("ftp://example.com")
        panel.model.commitWebsite()

        panel.model.select(1)

        #expect(!panel.model.websiteRefused)
        let allBlank = panel.controller.config.page.keys.allSatisfy { $0 == KeyConfig() }
        #expect(allBlank)
    }
}

@MainActor @Test(arguments: ["", "  "])
func emptyNameKeepsTheOldOne(name: String) async throws {
    try await withPanel { panel in
        panel.model.beginRename()
        panel.model.renameText = name

        panel.model.close()

        #expect(panel.controller.config.scenes[0].name == "Scene 1")
    }
}

@MainActor @Test func escapeDiscardsWhatWasTyped() async throws {
    try await withPanel { panel in
        panel.model.select(0)
        panel.model.chooseKind(.website)
        panel.model.editWebsite("example.com")
        panel.model.beginRename()
        panel.model.renameText = "Work"

        #expect(panel.model.escape())
        #expect(panel.model.escape())
        panel.model.close()

        #expect(panel.controller.config.scenes[0].name == "Scene 1")
        #expect(firstKey(panel) == KeyConfig())
    }
}

@MainActor @Test(arguments: [ActionKind.none, .openApp, .media, .hotkey])
func anotherKindDropsTheTypedAddress(kind: ActionKind) async throws {
    var config = DeckConfig.blank()
    config.setKey(0, KeyConfig(action: website("https://stored.example")))
    try await withPanel(config) { panel in
        panel.model.select(0)
        panel.model.editWebsite("example.com")

        panel.model.chooseKind(kind)
        panel.model.close()

        #expect(firstKey(panel).action != website("https://example.com"))
    }
}

@MainActor @Test func whatWasTypedForARemovedPageOrSceneIsDropped() async throws {
    try await withPanel(twoPagesTwoScenes()) { panel in
        panel.model.select(0)
        panel.model.chooseKind(.website)
        panel.model.editWebsite("example.com")
        panel.model.askRemovePage()

        panel.model.confirm()

        #expect(panel.controller.config.scenes[0].pages.count == 1)
        let allBlank = panel.controller.config.scenes[0].pages[0].keys.allSatisfy { $0 == KeyConfig() }
        #expect(allBlank)

        panel.model.select(1)
        panel.model.chooseKind(.website)
        panel.model.editWebsite("example.com")
        panel.model.beginRename()
        panel.model.renameText = "Work"
        // The scene goes without the panel's doing.
        panel.controller.edit { _ = $0.deleteScene($0.scenes[0].id) }
        panel.model.visiblePageChanged()

        #expect(panel.controller.config.scenes.map(\.name) == ["B"])
        let stillBlank = panel.controller.config.page.keys.allSatisfy { $0 == KeyConfig() }
        #expect(stillBlank)
        #expect(panel.controller.notice == nil)
        #expect(!panel.model.isRenaming)
    }
}

// MARK: - Permissions, StreamDock and login

@MainActor @Test func keyboardIsReconnectedOnceWhenInputMonitoringIsGranted() async throws {
    try await withPanel { panel in
        panel.system.inputMonitoring = false
        panel.controller.start()
        await panel.device.report(.needsInputMonitoring)

        panel.model.refresh()
        #expect(panel.device.startCount == 1)

        panel.system.inputMonitoring = true
        panel.model.refresh()
        #expect(panel.device.startCount == 2)

        await panel.device.report(.needsInputMonitoring)
        panel.model.refresh()
        #expect(panel.device.startCount == 2)
    }
}

@MainActor @Test func accessibilityFollowsThePermission() async throws {
    try await withPanel { panel in
        panel.system.accessibility = false
        panel.model.refresh()
        #expect(panel.controller.needsAccessibility)

        panel.model.openAccessibilitySettings()
        #expect(panel.system.prompts == 1)
        #expect(panel.system.opened.map(\.absoluteString)
            == ["x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"])

        panel.system.accessibility = true
        panel.model.refresh()
        #expect(!panel.controller.needsAccessibility)
    }
}

@MainActor @Test(arguments: [true, false])
func streamDockThatDoesNotQuitIsReported(stays: Bool) async throws {
    try await withPanel { panel in
        panel.system.streamDockRunning = true

        panel.model.quitStreamDock()
        #expect(panel.system.terminations == 1)
        #expect(!panel.model.streamDockDidNotQuit)
        panel.system.streamDockRunning = stays
        if stays {
            // Awaited, as another test can keep the main actor busy past any fixed time.
            try await wait("the report") { panel.model.streamDockDidNotQuit }
        } else {
            try await Task.sleep(for: .milliseconds(150))
        }

        #expect(panel.model.streamDockDidNotQuit == stays)
    }
}

@MainActor @Test func loginItemShowsItsRealStateAndFailures() async throws {
    try await withPanel { panel in
        panel.model.refresh()
        #expect(panel.system.registrations == 0)

        panel.system.registerFails = true
        panel.system.statusAfterRegister = .off
        panel.model.setStartsAtLogin(true)
        #expect(panel.model.loginStatus == .off)
        #expect(panel.model.loginError == "K1Deck could not be added to Login Items. Not allowed.")

        // Waiting for approval is not a failure, even if registering reports one.
        panel.system.statusAfterRegister = .requiresApproval
        panel.model.setStartsAtLogin(true)
        #expect(panel.model.loginStatus == .requiresApproval)
        #expect(panel.model.loginError == nil)

        panel.model.setStartsAtLogin(false)
        #expect(panel.model.loginStatus == .off)
    }
}

@MainActor @Test func nothingKeepsRunningOrAliveAfterClosing() async throws {
    try await withPanel { panel in
        weak var released: PanelModel?
        do {
            let model = PanelModel(
                controller: panel.controller, store: panel.store,
                renderer: FrameRenderer(cache: panel.root.appending(path: "cache")),
                system: panel.system.system, appFolders: [])
            released = model
            model.open()
            #expect(model.isRefreshing)
            model.select(0)
            model.chooseKind(.hotkey)
            model.startRecording()

            model.close()
            #expect(!model.isRefreshing)
            #expect(!model.recorder.isRecording)
        }
        try await wait("the model to go") { released == nil }
    }
}

// MARK: - Icons

@MainActor @Test func iconsAreLoadedOnceAndAWarningStandsInForABrokenOne() async throws {
    try await withPanel { panel in
        let icons = panel.model.icons
        let missing = IconSource.image(panel.root.appending(path: "missing.png"))
        #expect(icons.image(for: missing) == nil)

        await icons.load(missing)
        await icons.load(.blank)

        #expect(icons.image(for: missing) != nil)
        #expect(icons.image(for: .blank) == nil)
    }
}
