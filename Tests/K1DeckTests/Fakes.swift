import CoreGraphics
import ImageIO
import Foundation
import K1DeckCore
import Synchronization
import Testing
@testable import K1Deck

// Nothing here may use K1Keyboard, ActionRunner or PanelSystem.live: they would act on the machine
// running the tests.

func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "K1DeckTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try body(root)
}

final class FakeDevice: DeckDevice, Sendable {
    private struct State {
        var startCount = 0
        var onState: (@Sendable (DeviceState) -> Void)?
    }

    private let state = Mutex(State())

    var startCount: Int { state.withLock { $0.startCount } }

    func start(onState: @escaping @Sendable (DeviceState) -> Void, onEvent: @escaping @Sendable (DeviceEvent) -> Void) {
        state.withLock {
            $0.startCount += 1
            $0.onState = onState
        }
    }

    /// Returns once the main queue has had the state.
    func report(_ newState: DeviceState) async {
        state.withLock { $0.onState }?(newState)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    func stop() {}
    func send(frames: [Int: Data]) {}
    func setBrightness(_ percent: Int) {}
}

@MainActor final class FakeRunner: ActionRunning {
    func run(_ action: KeyAction) -> ActionResult { .done }
}

struct RegisterFailed: LocalizedError {
    var errorDescription: String? { "Not allowed." }
}

@MainActor final class FakeSystem {
    var inputMonitoring = true
    var accessibility = true
    var prompts = 0
    var opened: [URL] = []
    var streamDockRunning = false
    var terminations = 0
    var loginStatus = LoginStatus.off
    var statusAfterRegister = LoginStatus.enabled
    var registerFails = false
    var registrations = 0
    var choices: [FileChoice] = []
    var pick: (@MainActor (URL?) -> Void)?

    var system: PanelSystem {
        PanelSystem(
            inputMonitoringGranted: { self.inputMonitoring },
            accessibilityTrusted: { self.accessibility },
            promptAccessibility: { self.prompts += 1 },
            openURL: { self.opened.append($0) },
            streamDockIsRunning: { self.streamDockRunning },
            terminateStreamDock: { self.terminations += 1 },
            loginStatus: { self.loginStatus },
            registerLogin: {
                self.registrations += 1
                self.loginStatus = self.statusAfterRegister
                if self.registerFails { throw RegisterFailed() }
            },
            unregisterLogin: { self.loginStatus = .off },
            openLoginItems: {},
            chooseFile: { choice, completion in
                self.choices.append(choice)
                self.pick = completion
            })
    }
}

@MainActor func wait(_ what: String, until condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !condition() {
        try #require(ContinuousClock.now < deadline, "timed out waiting for \(what)")
        try await Task.sleep(for: .milliseconds(5))
    }
}

/// A panel model with a real controller, fakes around it and temporary folders.
@MainActor struct Panel {
    let root: URL
    let store: ConfigStore
    let device = FakeDevice()
    let controller: DeckController
    let system = FakeSystem()
    let model: PanelModel

    init(_ config: DeckConfig, root: URL) {
        self.root = root
        store = ConfigStore(directory: root.appending(path: "data"))
        let renderer = FrameRenderer(cache: root.appending(path: "cache"))
        controller = DeckController(
            config: config, store: store, device: device, runner: FakeRunner(), renderer: renderer)
        model = PanelModel(
            controller: controller, store: store, renderer: renderer, system: system.system,
            appFolders: [], quitTimeout: .milliseconds(20))
    }

    var key: KeyConfig { controller.config.page.keys[model.selectedKey ?? 0] }
}

@MainActor func withPanel(
    _ config: DeckConfig = .blank(), _ body: @MainActor (Panel) async throws -> Void
) async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "K1DeckTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let panel = Panel(config, root: root)
    defer {
        panel.model.close()
        panel.controller.stop()
    }
    try await body(panel)
}

func writePNG(_ file: URL) throws {
    let context = CGContext(
        data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    #expect(CGImageDestinationFinalize(destination))
}
