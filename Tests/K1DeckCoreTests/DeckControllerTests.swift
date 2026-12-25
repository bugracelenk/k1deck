import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import K1DeckCore

// Nothing here may use K1Keyboard or ActionRunner: they would act on the keyboard and the apps of the
// machine running the tests.

// MARK: - Fakes

private final class FakeDevice: DeckDevice, Sendable {
    enum Call: Equatable { case start, stop, brightness(Int), frames([Int: Data]) }

    struct Handlers {
        var onState: @Sendable (DeviceState) -> Void
        var onEvent: @Sendable (DeviceEvent) -> Void
    }

    private struct State {
        var calls: [Call] = []
        var handlers: Handlers?
    }

    private let state = Mutex(State())
    private let queue = DispatchQueue(label: "com.k1deck.tests.device")

    var calls: [Call] { state.withLock { $0.calls } }
    var sent: [[Int: Data]] { calls.compactMap { if case .frames(let frames) = $0 { frames } else { nil } } }
    var startCount: Int { calls.count { $0 == .start } }
    var stopCount: Int { calls.count { $0 == .stop } }
    /// Of the latest start. Kept after `stop()`, to deliver things late.
    var handlers: Handlers? { state.withLock { $0.handlers } }

    func start(onState: @escaping @Sendable (DeviceState) -> Void, onEvent: @escaping @Sendable (DeviceEvent) -> Void) {
        state.withLock {
            $0.calls.append(.start)
            $0.handlers = Handlers(onState: onState, onEvent: onEvent)
        }
    }

    func stop() {
        state.withLock { $0.calls.append(.stop) }
    }

    func send(frames: [Int: Data]) {
        state.withLock { $0.calls.append(.frames(frames)) }
    }

    func setBrightness(_ percent: Int) {
        state.withLock { $0.calls.append(.brightness(percent)) }
    }

    func clearCalls() {
        state.withLock { $0.calls = [] }
    }

    /// Runs `call` on the device's queue, and returns once the main queue has had what it sent there.
    func deliver(_ call: @escaping @Sendable () -> Void) async {
        await withCheckedContinuation { continuation in
            queue.async {
                call()
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }

    func report(_ newState: DeviceState) async {
        let handlers = handlers
        await deliver { handlers?.onState(newState) }
    }

    func input(_ event: DeviceEvent) async {
        let handlers = handlers
        await deliver { handlers?.onEvent(event) }
    }
}

@MainActor private final class FakeRunner: ActionRunning {
    var actions: [KeyAction] = []
    var result = ActionResult.done

    func run(_ action: KeyAction) -> ActionResult {
        actions.append(action)
        return result
    }
}

// MARK: - Configs

/// Six keys that each show their own text, so that every page looks different.
private func page(_ name: String) -> Page {
    Page(keys: (0..<Page.keyCount).map {
        KeyConfig(action: .hotkey(Hotkey(keyCode: UInt16($0), modifiers: 0, label: "\(name)\($0)")))
    })
}

private func deckConfig(_ scenes: DeckScene...) -> DeckConfig {
    DeckConfig(scenes: scenes, currentScene: 0)
}

private func oneScene(_ pages: Page...) -> DeckConfig {
    deckConfig(DeckScene(name: "One", pages: pages))
}

private func threeScenes() -> DeckConfig {
    deckConfig(
        DeckScene(name: "A", pages: [page("a")]), DeckScene(name: "B", pages: [page("b")]),
        DeckScene(name: "C", pages: [page("c")]))
}

// MARK: - Images

private func square(red: CGFloat, green: CGFloat, blue: CGFloat) -> CGImage {
    let context = CGContext(
        data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
    return context.makeImage()!
}

private func writePNG(_ file: URL) throws {
    let destination = try #require(
        CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, square(red: 1, green: 0, blue: 0), nil)
    #expect(CGImageDestinationFinalize(destination))
}

/// Frames that alternate between red and blue.
private func writeGIF(_ file: URL, frames: Int = 2, delay: Double = 0.05) throws {
    let destination = try #require(
        CGImageDestinationCreateWithURL(file as CFURL, UTType.gif.identifier as CFString, frames, nil))
    let images = [square(red: 1, green: 0, blue: 0), square(red: 0, green: 0, blue: 1)]
    let properties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary
    for index in 0..<frames {
        CGImageDestinationAddImage(destination, images[index % 2], properties)
    }
    #expect(CGImageDestinationFinalize(destination))
}

// MARK: - Harness

/// A controller with fakes around it, and temporary folders.
@MainActor private struct Deck {
    let root: URL
    let store: ConfigStore
    let renderer: FrameRenderer
    let device = FakeDevice()
    let runner = FakeRunner()
    let controller: DeckController

    init(_ config: DeckConfig, root: URL, data: URL) {
        self.root = root
        store = ConfigStore(directory: data)
        renderer = FrameRenderer(cache: root.appending(path: "cache"))
        controller = DeckController(config: config, store: store, device: device, runner: runner, renderer: renderer)
    }

    /// The config on disk, nil if none was written.
    var saved: DeckConfig? {
        guard case .loaded(let config) = try? store.load() else { return nil }
        return config
    }

    /// The first frame of each key of `page`, as the renderer makes it.
    func frames(of page: Page) throws -> [Int: Data] {
        try Dictionary(uniqueKeysWithValues: page.keys.enumerated().map { index, key in
            (index, try renderer.frames(for: key.iconSource(store: store)).frames[0])
        })
    }

    func warningFrame() throws -> Data {
        try renderer.frames(for: .warning).frames[0]
    }

    /// Makes an icon in the data folder for `KeyConfig.iconFile`.
    func addAnimation() throws -> String {
        let file = root.appending(path: "animation.gif")
        try writeGIF(file)
        return try store.addIcon(from: file)
    }

    /// Starts, reports the keyboard as connected, and waits for the page to be drawn.
    func connect() async throws {
        controller.start()
        try await draws { await device.report(.connected) }
    }

    /// Runs `change` and waits for the frames it leads to, which are returned.
    @discardableResult
    func draws(_ change: () async throws -> Void) async throws -> [Int: Data] {
        let count = device.sent.count
        try await change()
        try await wait("frames") { device.sent.count > count }
        return device.sent[count]
    }
}

@MainActor private func withDeck(
    _ config: DeckConfig = oneScene(page("a")), unwritable: Bool = false,
    _ body: @MainActor (Deck) async throws -> Void
) async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "K1DeckTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let data = root.appending(path: "data")
    if unwritable {
        // A file where the folder should be.
        try Data().write(to: data)
    }
    let deck = Deck(config, root: root, data: data)
    defer { deck.controller.stop() }
    try await body(deck)
}

@MainActor private func wait(_ what: String, until condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !condition() {
        try #require(ContinuousClock.now < deadline, "timed out waiting for \(what)")
        try await Task.sleep(for: .milliseconds(5))
    }
}

/// Time for something that must not happen to happen anyway.
private func settle() async throws {
    try await Task.sleep(for: .milliseconds(150))
}

// MARK: - Connecting and drawing

@MainActor @Test func connectingSendsBrightnessAndThenThePage() async throws {
    try await withDeck { deck in
        #expect(deck.controller.status == .notConnected)
        try await deck.connect()

        #expect(deck.controller.status == .connected)
        #expect(deck.device.calls == [
            .start, .brightness(25), .frames(try deck.frames(of: deck.controller.config.page)),
        ])
    }
}

@MainActor @Test(arguments: [
    (DeviceState.notConnected, DeckController.Status.notConnected),
    (.needsInputMonitoring, .needsInputMonitoring),
    (.failed("No"), .failed("No")),
])
func otherStatesShowInTheStatusAndSendNothing(state: DeviceState, status: DeckController.Status) async throws {
    try await withDeck { deck in
        deck.controller.start()
        await deck.device.report(state)
        try await settle()

        #expect(deck.controller.status == status)
        // Also no restart on its own, which would loop without Input Monitoring.
        #expect(deck.device.calls == [.start])
    }
}

@MainActor @Test(arguments: [DeviceState.connected, .notConnected, .failed("Broken")])
func everyConnectionRedrawsAndSendsBrightness(before: DeviceState) async throws {
    try await withDeck { deck in
        try await deck.connect()
        await deck.device.report(before)
        try await settle()
        deck.device.clearCalls()

        try await deck.draws { await deck.device.report(.connected) }

        #expect(deck.device.calls == [.brightness(25), .frames(try deck.frames(of: deck.controller.config.page))])
    }
}

@MainActor @Test func stillPageIsSentOnceAndNeedsNoTimer() async throws {
    try await withDeck { deck in
        try await deck.connect()
        try await settle()

        #expect(deck.device.sent.count == 1)
        #expect(!deck.controller.hasTimer)
    }
}

@MainActor @Test func animatedKeyGetsItsFramesInTurn() async throws {
    try await withDeck { deck in
        let icon = try deck.addAnimation()
        deck.controller.edit { $0.setKey(2, KeyConfig(iconFile: icon)) }
        let animation = try deck.renderer.frames(for: .image(deck.store.iconURL(icon))).frames
        try #require(animation.count == 2)

        try await deck.connect()
        #expect(deck.controller.hasTimer)
        try await wait("five sends") { deck.device.sent.count >= 5 }

        let later = deck.device.sent.dropFirst().prefix(4)
        #expect(Array(later) == [[2: animation[1]], [2: animation[0]], [2: animation[1]], [2: animation[0]]])
    }
}

@MainActor @Test func pausingStopsTheFramesAndResumingRedraws() async throws {
    try await withDeck { deck in
        let icon = try deck.addAnimation()
        deck.controller.edit { $0.setKey(0, KeyConfig(iconFile: icon)) }
        try await deck.connect()

        deck.controller.setPaused(true)
        #expect(!deck.controller.hasTimer)
        let count = deck.device.sent.count
        try await settle()
        // Neither a new connection nor an edit draws while paused.
        await deck.device.report(.connected)
        deck.controller.edit { $0.setKey(1, KeyConfig()) }
        try await settle()
        #expect(deck.device.sent.count == count)
        #expect(!deck.controller.hasTimer)

        let redrawn = try await deck.draws { deck.controller.setPaused(false) }
        #expect(redrawn.count == 6)
        #expect(deck.controller.hasTimer)
    }
}

@MainActor @Test func losingTheKeyboardStopsTheAnimation() async throws {
    try await withDeck { deck in
        let icon = try deck.addAnimation()
        deck.controller.edit { $0.setKey(0, KeyConfig(iconFile: icon)) }
        try await deck.connect()

        await deck.device.report(.notConnected)

        #expect(!deck.controller.hasTimer)
        let count = deck.device.sent.count
        try await settle()
        #expect(deck.device.sent.count == count)
    }
}

@MainActor @Test func oneUnreadableKeyShowsAWarningAndTheOthersAreDrawn() async throws {
    var shown = page("a")
    shown.keys[1] = KeyConfig(iconFile: "missing.png")
    shown.keys[4] = KeyConfig(action: .openApp(path: "/nonexistent/Nope.app"))
    try await withDeck(oneScene(shown)) { deck in
        let sent = try await deck.draws {
            deck.controller.start()
            await deck.device.report(.connected)
        }

        var expected = try deck.frames(of: page("a"))
        expected[1] = try deck.warningFrame()
        expected[4] = try deck.warningFrame()
        #expect(sent == expected)
    }
}

// MARK: - Knobs and keys

@MainActor @Test func firstKnobTurnsTheSceneBothWaysAndAround() async throws {
    try await withDeck(threeScenes()) { deck in
        try await deck.connect()

        for (step, scene) in [(1, 1), (1, 2), (1, 0), (-1, 2)] {
            let sent = try await deck.draws { await deck.device.input(.knobTurn(knob: 1, by: step)) }
            #expect(deck.controller.config.currentScene == scene)
            #expect(sent == (try deck.frames(of: deck.controller.config.page)))
        }
    }
}

@MainActor @Test func secondKnobTurnsThePageBothWaysAndAround() async throws {
    try await withDeck(oneScene(page("a"), page("b"), page("c"))) { deck in
        try await deck.connect()

        for (step, index) in [(-1, 2), (1, 0), (1, 1)] {
            let sent = try await deck.draws { await deck.device.input(.knobTurn(knob: 2, by: step)) }
            #expect(deck.controller.config.scenes[0].currentPage == index)
            #expect(sent == (try deck.frames(of: deck.controller.config.page)))
        }
    }
}

@MainActor @Test func thirdKnobSetsTheVolumeAndMutes() async throws {
    try await withDeck(threeScenes()) { deck in
        let before = deck.controller.config
        deck.controller.handle(.knobTurn(knob: 3, by: 1))
        deck.controller.handle(.knobTurn(knob: 3, by: -1))
        deck.controller.handle(.knobPress(3))
        deck.controller.handle(.knobPress(1))
        deck.controller.handle(.knobPress(2))

        #expect(deck.runner.actions == [.media(.volumeUp), .media(.volumeDown), .media(.mute)])
        #expect(deck.controller.config == before)
    }
}

@MainActor @Test func keyRunsTheActionOfTheCurrentPage() async throws {
    try await withDeck(oneScene(page("a"), page("b"))) { deck in
        deck.controller.start()
        deck.controller.handle(.knobTurn(knob: 2, by: 1))

        // Events count also while the keyboard is not reported as connected.
        await deck.device.input(.key(4))

        #expect(deck.runner.actions == [page("b").keys[4].action])
    }
}

@MainActor @Test func keyOutsideThePageDoesNothing() async throws {
    try await withDeck { deck in
        deck.controller.handle(.key(6))
        deck.controller.handle(.key(-1))

        #expect(deck.runner.actions.isEmpty)
    }
}

@MainActor @Test func turningWithOneSceneAndOnePageChangesNothing() async throws {
    try await withDeck { deck in
        try await deck.connect()

        deck.controller.handle(.knobTurn(knob: 1, by: 1))
        deck.controller.handle(.knobTurn(knob: 2, by: -1))
        deck.controller.stop()
        try await settle()

        #expect(deck.saved == nil)
        #expect(deck.device.sent.count == 1)
    }
}

@MainActor @Test func tenFastTurnsDrawOnlyTheLastPage() async throws {
    try await withDeck(threeScenes()) { deck in
        try await deck.connect()
        let count = deck.device.sent.count

        for _ in 0..<10 {
            deck.controller.handle(.knobTurn(knob: 1, by: 1))
        }
        try await wait("frames") { deck.device.sent.count > count }
        try await settle()

        #expect(deck.controller.config.currentScene == 1)
        #expect(Array(deck.device.sent.dropFirst(count)) == [try deck.frames(of: page("b"))])
    }
}

@MainActor @Test func renderThatIsUnderWayIsDroppedByANewerOne() async throws {
    try await withDeck(threeScenes()) { deck in
        try await deck.connect()
        // Slow enough to still be rendering when the next turn comes.
        let file = deck.root.appending(path: "long.gif")
        try writeGIF(file, frames: 600)
        let icon = try deck.store.addIcon(from: file)
        deck.controller.edit { $0.scenes[1].pages[0].keys[0] = KeyConfig(iconFile: icon) }
        let count = deck.device.sent.count
        let cache = deck.root.appending(path: "cache").path
        let cached = try FileManager.default.contentsOfDirectory(atPath: cache).count

        deck.controller.handle(.knobTurn(knob: 1, by: 1))
        try await Task.sleep(for: .milliseconds(10))
        deck.controller.handle(.knobTurn(knob: 1, by: 1))
        try await wait("frames") { deck.device.sent.count > count }
        // Takes at least as long as what is left of the dropped render.
        _ = try deck.renderer.frames(for: .image(deck.store.iconURL(icon)))
        try await settle()

        // The GIF and the six keys of the last page: the dropped render stopped between keys.
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache).count == cached + 7)
        #expect(Array(deck.device.sent.dropFirst(count)) == [try deck.frames(of: page("c"))])
        #expect(!deck.controller.hasTimer)
    }
}

// MARK: - Editing

@MainActor @Test func everyEditIsSavedAtOnce() async throws {
    try await withDeck { deck in
        let changes: [(inout DeckConfig) -> Void] = [
            { $0.addScene() }, { $0.addPage() }, { $0.setKey(0, KeyConfig(action: .media(.next))) },
            { $0.brightness = 60 }, { $0.renameScene($0.scenes[0].id, to: "New") },
        ]
        for change in changes {
            deck.controller.edit(change)
            #expect(deck.saved == deck.controller.config)
        }
    }
}

@MainActor @Test func editThatChangesNothingIsNotSaved() async throws {
    try await withDeck { deck in
        try await deck.connect()

        deck.controller.edit { $0.brightness = 25 }
        try await settle()

        #expect(deck.saved == nil)
        #expect(deck.device.sent.count == 1)
    }
}

@MainActor @Test func invalidEditIsRejected() async throws {
    try await withDeck { deck in
        let before = deck.controller.config

        deck.controller.edit {
            $0.setKey(0, KeyConfig(action: .website(URL(string: "file:///etc/hosts")!)))
        }

        #expect(deck.controller.config == before)
        #expect(deck.controller.notice == "K1Deck could not save your settings.")
        #expect(deck.saved == nil)
    }
}

@MainActor @Test func failedSaveKeepsTheChangeAndSaysSo() async throws {
    try await withDeck(unwritable: true) { deck in
        deck.controller.edit { $0.brightness = 60 }

        #expect(deck.controller.config.brightness == 60)
        #expect(deck.controller.notice == "K1Deck could not save your settings.")
    }
}

/// Whether files can be made in `folder`, which is created if needed.
private func setWritable(_ writable: Bool, _ folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: writable ? 0o755 : 0o555], ofItemAtPath: folder.path)
}

@MainActor @Test func stopSavesAgainAfterAFailedSave() async throws {
    try await withDeck { deck in
        let data = deck.root.appending(path: "data")
        try setWritable(false, data)
        deck.controller.edit { $0.brightness = 60 }
        #expect(deck.controller.notice == "K1Deck could not save your settings.")
        #expect(deck.saved == nil)
        try setWritable(true, data)

        deck.controller.stop()

        #expect(deck.saved == deck.controller.config)
    }
}

@MainActor @Test func laterSaveLeavesNothingForStopToWrite() async throws {
    try await withDeck { deck in
        let data = deck.root.appending(path: "data")
        try setWritable(false, data)
        deck.controller.edit { $0.brightness = 60 }
        try setWritable(true, data)
        deck.controller.edit { $0.brightness = 70 }
        #expect(deck.saved == deck.controller.config)
        // A save at stop would now fail and say so.
        try setWritable(false, data)
        defer { try? setWritable(true, data) }
        deck.controller.notice = nil

        deck.controller.stop()

        #expect(deck.controller.notice == nil)
    }
}

@MainActor @Test func editedKeyOfTheVisiblePageIsDrawn() async throws {
    try await withDeck { deck in
        try await deck.connect()

        let sent = try await deck.draws {
            deck.controller.edit { $0.setKey(3, KeyConfig(action: .media(.mute))) }
        }

        #expect(sent == (try deck.frames(of: deck.controller.config.page)))
    }
}

@MainActor @Test func changesThatDoNotShowSendNoFrames() async throws {
    try await withDeck(oneScene(page("a"), page("b"))) { deck in
        try await deck.connect()
        deck.device.clearCalls()

        deck.controller.edit { $0.renameScene($0.scenes[0].id, to: "New") }
        deck.controller.edit { $0.scenes[0].pages[1].keys[0] = KeyConfig() }
        deck.controller.edit { $0.brightness = 70 }
        try await settle()

        #expect(deck.device.calls == [.brightness(70)])
    }
}

@MainActor @Test func turnedPageIsSavedLater() async throws {
    try await withDeck(oneScene(page("a"), page("b"))) { deck in
        deck.controller.handle(.knobTurn(knob: 2, by: 1))
        #expect(deck.saved == nil)
        let start = ContinuousClock.now

        try await wait("the save") { deck.saved != nil }

        #expect(ContinuousClock.now - start > .milliseconds(900))
        #expect(deck.saved == deck.controller.config)
    }
}

@MainActor @Test func stopWritesAPendingSave() async throws {
    try await withDeck(threeScenes()) { deck in
        deck.controller.start()
        deck.controller.handle(.knobTurn(knob: 1, by: 1))
        #expect(deck.saved == nil)

        deck.controller.stop()

        #expect(deck.saved == deck.controller.config)
    }
}

@MainActor @Test(arguments: [(-20, 0), (0, 0), (60, 60), (100, 100), (250, 100)])
func brightnessIsClampedSentAndSavedLater(percent: Int, expected: Int) async throws {
    try await withDeck { deck in
        try await deck.connect()
        deck.device.clearCalls()

        deck.controller.setBrightness(percent)

        #expect(deck.controller.config.brightness == expected)
        #expect(deck.device.calls == [.brightness(expected)])
        #expect(deck.saved == nil)
        try await wait("the save") { deck.saved?.brightness == expected }
    }
}

// MARK: - StreamDock, stop and reconnect

@MainActor @Test func streamDockTakesTheKeyboardAndGivesItBack() async throws {
    try await withDeck { deck in
        let icon = try deck.addAnimation()
        deck.controller.edit { $0.setKey(0, KeyConfig(iconFile: icon)) }
        try await deck.connect()

        deck.controller.setStreamDockRunning(true)
        deck.controller.setStreamDockRunning(true)

        #expect(deck.controller.status == .streamDockRunning)
        #expect(deck.device.stopCount == 1)
        #expect(!deck.controller.hasTimer)

        deck.controller.setStreamDockRunning(false)
        deck.controller.setStreamDockRunning(false)

        #expect(deck.controller.status == .notConnected)
        #expect(deck.device.startCount == 2)
        let redrawn = try await deck.draws { await deck.device.report(.connected) }
        #expect(redrawn.count == 6)
    }
}

@MainActor @Test func keyboardIsNotStartedWhileStreamDockRunsOrTheControllerIsStopped() async throws {
    try await withDeck { deck in
        deck.controller.setStreamDockRunning(true)
        deck.controller.setStreamDockRunning(false)
        #expect(deck.device.startCount == 0)

        deck.controller.setStreamDockRunning(true)
        deck.controller.start()
        #expect(deck.device.startCount == 0)
        #expect(deck.controller.status == .streamDockRunning)

        deck.controller.setStreamDockRunning(false)
        #expect(deck.device.startCount == 1)

        deck.controller.stop()
        deck.controller.setStreamDockRunning(true)
        deck.controller.setStreamDockRunning(false)
        #expect(deck.device.startCount == 1)
        #expect(deck.controller.status == .notConnected)
    }
}

@MainActor @Test func reconnectStartsTheKeyboardAgain() async throws {
    try await withDeck { deck in
        deck.controller.reconnect()
        #expect(deck.device.calls.isEmpty)

        deck.controller.start()
        await deck.device.report(.needsInputMonitoring)
        deck.controller.reconnect()
        #expect(deck.device.calls == [.start, .stop, .start])
        #expect(deck.controller.status == .notConnected)

        deck.controller.setStreamDockRunning(true)
        deck.device.clearCalls()
        deck.controller.reconnect()
        #expect(deck.device.calls.isEmpty)
    }
}

/// Ways to end a start, after which whatever it still delivers must not count.
enum Ending: CaseIterable {
    case stop, streamDock, reconnect
}

@MainActor @Test(arguments: Ending.allCases)
func lateStatesAndEventsAreIgnored(ending: Ending) async throws {
    try await withDeck(threeScenes()) { deck in
        deck.controller.start()
        let old = try #require(deck.device.handlers)
        switch ending {
        case .stop: deck.controller.stop()
        case .streamDock: deck.controller.setStreamDockRunning(true)
        case .reconnect: deck.controller.reconnect()
        }
        let status = deck.controller.status
        deck.device.clearCalls()

        await deck.device.deliver {
            old.onState(.connected)
            old.onEvent(.key(0))
            old.onEvent(.knobTurn(knob: 1, by: 1))
        }
        try await settle()

        #expect(deck.controller.status == status)
        #expect(deck.controller.config.currentScene == 0)
        #expect(deck.runner.actions.isEmpty)
        #expect(deck.device.calls.isEmpty)
    }
}

// MARK: - Permissions, apps and tiles

@MainActor @Test func accessibilityIsNeededUntilAMediaKeyOrHotkeyWorks() async throws {
    var shown = page("a")
    shown.keys[0] = KeyConfig(action: .website(URL(string: "https://example.com")!))
    try await withDeck(oneScene(shown)) { deck in
        #expect(!deck.controller.needsAccessibility)

        deck.runner.result = .needsAccessibility
        deck.controller.handle(.knobPress(3))
        #expect(deck.controller.needsAccessibility)

        // Opening a website works without the permission, so it says nothing about it.
        deck.runner.result = .done
        deck.controller.handle(.key(0))
        #expect(deck.controller.needsAccessibility)

        deck.controller.handle(.key(1))
        #expect(!deck.controller.needsAccessibility)

        deck.controller.needsAccessibility = true
        deck.controller.handle(.knobTurn(knob: 3, by: 1))
        #expect(!deck.controller.needsAccessibility)
    }
}

@MainActor @Test func missingAppIsMarked() async throws {
    let missing = KeyConfig(action: .openApp(path: "/nonexistent-\(UUID().uuidString)/Nope.app"))
    try await withDeck { deck in
        deck.controller.edit { $0.setKey(0, missing) }
        deck.runner.result = .appMissing

        deck.controller.handle(.key(0))

        #expect(deck.runner.actions == [missing.action])
        #expect(deck.controller.isAppMissing(missing))
        #expect(!deck.controller.isAppMissing(KeyConfig(action: .openApp(path: deck.root.path))))
        #expect(!deck.controller.isAppMissing(KeyConfig()))
        #expect(!deck.controller.isAppMissing(KeyConfig(action: .media(.next), iconFile: "missing.png")))
    }
}

// MARK: - Choosing icons

@MainActor @Test func chosenIconIsCopiedSetAndDrawn() async throws {
    try await withDeck { deck in
        try await deck.connect()
        let file = deck.root.appending(path: "a.png")
        try writePNG(file)

        let sent = try await deck.draws { await deck.controller.chooseIcon(file, forKey: 2) }

        let name = try #require(deck.controller.config.page.keys[2].iconFile)
        #expect(FileManager.default.fileExists(atPath: deck.store.iconURL(name).path))
        #expect(deck.controller.config.page.keys[2].action == page("a").keys[2].action)
        #expect(deck.saved == deck.controller.config)
        #expect(sent == (try deck.frames(of: deck.controller.config.page)))
        #expect(deck.controller.notice == nil)
    }
}

/// How an image can be unusable, and what the user is then told.
enum BadImage: CaseIterable {
    case notAnImage, truncatedGIF, hugeGIF

    var notice: String {
        self == .hugeGIF ? "That GIF has too many frames." : "That image could not be read."
    }

    func write(to file: URL) throws {
        switch self {
        case .notAnImage:
            try Data("not an image".utf8).write(to: file)
        case .truncatedGIF:
            try writeGIF(file, frames: 6)
            let whole = try Data(contentsOf: file)
            try whole.prefix(whole.count / 2).write(to: file)
        case .hugeGIF:
            try writeGIF(file, frames: 2001)
        }
    }
}

@MainActor @Test(arguments: BadImage.allCases)
func badImageLeavesTheOldIconAndSaysSo(image: BadImage) async throws {
    var shown = page("a")
    shown.keys[0].iconFile = "old.png"
    try await withDeck(oneScene(shown)) { deck in
        let file = deck.root.appending(path: "bad.gif")
        try image.write(to: file)

        await deck.controller.chooseIcon(file, forKey: 0)

        #expect(deck.controller.notice == image.notice)
        #expect(deck.controller.config.page.keys[0].iconFile == "old.png")
        #expect(deck.saved == nil)
    }
}

@MainActor @Test func iconGoesToThePageWhereItWasChosen() async throws {
    try await withDeck(oneScene(page("a"), page("b"))) { deck in
        let file = deck.root.appending(path: "a.png")
        try writePNG(file)

        // Runs up to the check of the image, and the page is turned while that goes on.
        let choosing = Task.immediate { await deck.controller.chooseIcon(file, forKey: 1) }
        deck.controller.handle(.knobTurn(knob: 2, by: 1))
        await choosing.value

        let pages = deck.controller.config.scenes[0].pages
        #expect(pages[0].keys[1].iconFile != nil)
        #expect(pages[1] == deck.controller.config.page)
        #expect(pages[1].keys.allSatisfy { $0.iconFile == nil })
    }
}

@MainActor @Test func iconForARemovedPageIsDropped() async throws {
    try await withDeck(oneScene(page("a"), page("b"))) { deck in
        let file = deck.root.appending(path: "a.png")
        try writePNG(file)

        let choosing = Task.immediate { await deck.controller.chooseIcon(file, forKey: 1) }
        deck.controller.edit { _ = $0.removePage() }
        let after = deck.controller.config
        await choosing.value

        #expect(deck.controller.config == after)
        #expect(deck.controller.notice == nil)
        #expect(!FileManager.default.fileExists(atPath: deck.root.appending(path: "data/icons").path))
    }
}
