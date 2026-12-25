import CoreGraphics
import Foundation
import Observation

/// Owns the app's state: reacts to the keyboard's keys and knobs, saves the config and tells the keyboard
/// what to show.
@MainActor @Observable public final class DeckController {
    public enum Status: Equatable, Sendable {
        case notConnected, connected, streamDockRunning, needsInputMonitoring
        case failed(String)

        fileprivate init(_ state: DeviceState) {
            self = switch state {
            case .notConnected: .notConnected
            case .connected: .connected
            case .needsInputMonitoring: .needsInputMonitoring
            case .failed(let message): .failed(message)
            }
        }
    }

    /// The frames of the visible page's keys, in key order, and when each is due.
    private struct Animation {
        let sets: [FrameSet]
        var clock: AnimationClock
    }

    private static let saveFailedNotice = "K1Deck could not save your settings."
    private static let unreadableNotice = "That image could not be read."
    private static let tooManyFramesNotice = "That GIF has too many frames."
    /// Shown on a key whose own picture cannot be rendered.
    private nonisolated static let warningIcon = IconSource.symbol("exclamationmark.triangle.fill")
    /// From the last turn of a knob to the save.
    private static let saveDelay = Duration.seconds(1)

    public private(set) var config: DeckConfig
    public private(set) var status = Status.notConnected
    /// Set when an action was refused. The panel also sets it, as it checks the permission itself.
    public var needsAccessibility = false
    /// Recovered config, icon or save errors.
    public var notice: String?

    @ObservationIgnored private let store: ConfigStore
    @ObservationIgnored private let device: DeckDevice
    @ObservationIgnored private let runner: ActionRunning
    @ObservationIgnored private let renderer: FrameRenderer

    /// Between `start()` and `stop()`, also while StreamDock has the keyboard.
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var isStreamDockRunning = false
    @ObservationIgnored private var isPaused = false
    /// Counts the starts and stops of the device, to tell what an earlier start still delivers.
    @ObservationIgnored private var generation = 0

    @ObservationIgnored private var renderTask: Task<Void, Never>?
    /// Nil unless something animates.
    @ObservationIgnored private var animation: Animation?
    @ObservationIgnored private var timer: (any DispatchSourceTimer)?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    public init(
        config: DeckConfig, store: ConfigStore, device: DeckDevice, runner: ActionRunning, renderer: FrameRenderer
    ) {
        self.config = config
        self.store = store
        self.device = device
        self.runner = runner
        self.renderer = renderer
    }

    // MARK: - The keyboard

    public func start() {
        isStarted = true
        if !isStreamDockRunning {
            connect()
        }
    }

    /// Releases the keyboard and writes what is not saved yet.
    public func stop() {
        isStarted = false
        if pendingSave != nil {
            save()
        }
        disconnect()
    }

    /// Starts the keyboard over, as is needed after Input Monitoring was granted. Calling this in reaction
    /// to `.needsInputMonitoring` itself would loop.
    public func reconnect() {
        guard isStarted, !isStreamDockRunning else { return }
        disconnect()
        connect()
    }

    /// StreamDock and K1Deck cannot share the keyboard, so it is left alone while StreamDock runs.
    public func setStreamDockRunning(_ running: Bool) {
        guard running != isStreamDockRunning else { return }
        isStreamDockRunning = running
        if running {
            disconnect()
        } else {
            status = .notConnected
            if isStarted {
                connect()
            }
        }
    }

    /// Nothing is drawn while paused: the display is asleep or the session is locked.
    public func setPaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        redraw()
    }

    private func connect() {
        generation += 1
        let generation = generation
        // The handlers run on the device's queue. The main queue keeps what they deliver in order.
        device.start(
            onState: { [weak self] state in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.receive(state, from: generation) }
                }
            },
            onEvent: { [weak self] event in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.receive(event, from: generation) }
                }
            })
    }

    private func disconnect() {
        generation += 1
        device.stop()
        status = isStreamDockRunning ? .streamDockRunning : .notConnected
        redraw()
    }

    private func receive(_ state: DeviceState, from generation: Int) {
        guard generation == self.generation else { return }
        status = Status(state)
        if state == .connected {
            device.setBrightness(config.brightness)
        }
        // Also on a repeated `.connected`: the keyboard may have been replugged and be blank.
        redraw()
    }

    private func receive(_ event: DeviceEvent, from generation: Int) {
        guard generation == self.generation else { return }
        handle(event)
    }

    // MARK: - Keys and knobs

    public func handle(_ event: DeviceEvent) {
        switch event {
        case .key(let index):
            guard config.page.keys.indices.contains(index) else { return }
            run(config.page.keys[index].action)
        case .knobTurn(knob: 1, let step):
            apply({ $0.turnScene(by: step) }, savingLater: true)
        case .knobTurn(knob: 2, let step):
            apply({ $0.turnPage(by: step) }, savingLater: true)
        case .knobTurn(knob: 3, let step):
            run(.media(step > 0 ? .volumeUp : .volumeDown))
        case .knobPress(3):
            run(.media(.mute))
        case .knobTurn, .knobPress:
            break
        }
    }

    private func run(_ action: KeyAction) {
        switch runner.run(action) {
        case .needsAccessibility:
            needsAccessibility = true
        case .done:
            // Only these two show that the permission is there.
            switch action {
            case .media, .hotkey: needsAccessibility = false
            case .none, .openApp, .website: break
            }
        case .appMissing:
            break
        }
    }

    // MARK: - Editing and saving

    /// Changes the config, saves it and redraws what changed. A change that makes it invalid is refused.
    public func edit(_ change: (inout DeckConfig) -> Void) {
        apply(change, savingLater: false)
    }

    /// Clamped to 0...100. Saved a moment later, as a slider changes many times a second.
    public func setBrightness(_ percent: Int) {
        apply({ $0.brightness = min(max(percent, 0), 100) }, savingLater: true)
    }

    private func apply(_ change: (inout DeckConfig) -> Void, savingLater: Bool) {
        var new = config
        change(&new)
        guard new != config else { return }
        guard new.isValid() else {
            notice = Self.saveFailedNotice
            return
        }
        let old = config
        config = new

        if new.brightness != old.brightness, status == .connected {
            device.setBrightness(new.brightness)
        }
        // Anything else would only restart the animations.
        if new.page != old.page {
            redraw()
        }
        if savingLater {
            saveLater()
        } else {
            save()
        }
    }

    private func save() {
        pendingSave?.cancel()
        pendingSave = nil
        do {
            try store.save(config)
        } catch {
            notice = Self.saveFailedNotice
        }
    }

    /// Saves once no further call has come for `saveDelay`, as knobs can turn many times a second.
    private func saveLater() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: Self.saveDelay)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    // MARK: - Icons

    /// Makes the image at `file` the icon of a key of the current page.
    public func chooseIcon(_ file: URL, forKey index: Int) async {
        guard config.page.keys.indices.contains(index) else { return }
        let pageID = config.page.id
        do {
            try await Self.check(file, with: renderer)
        } catch IconError.tooManyFrames {
            notice = Self.tooManyFramesNotice
            return
        } catch {
            notice = Self.unreadableNotice
            return
        }

        // Another page may be shown by now, and the chosen one may be gone.
        guard config.scenes.contains(where: { $0.pages.contains { $0.id == pageID } }) else { return }
        let name: String
        do {
            name = try store.addIcon(from: file)
        } catch {
            notice = Self.saveFailedNotice
            return
        }
        edit { config in
            for scene in config.scenes.indices {
                for page in config.scenes[scene].pages.indices where config.scenes[scene].pages[page].id == pageID {
                    config.scenes[scene].pages[page].keys[index].iconFile = name
                }
            }
        }
    }

    public func isAppMissing(_ key: KeyConfig) -> Bool {
        guard case .openApp(let path) = key.action else { return false }
        return !FileManager.default.fileExists(atPath: path)
    }

    /// The upright picture of a key for the panel. Nil for a blank key.
    public func icon(for key: KeyConfig) -> CGImage? {
        let source = key.iconSource(store: store)
        guard source != .blank else { return nil }
        return (try? renderer.still(for: source)) ?? (try? renderer.still(for: Self.warningIcon))
    }

    /// Throws `IconError` if the image cannot be used. `still(for:)` would let broken GIFs pass.
    @concurrent private nonisolated static func check(_ file: URL, with renderer: FrameRenderer) async throws {
        _ = try renderer.frames(for: .image(file))
    }

    // MARK: - Drawing

    /// Drops what is being drawn, and draws the visible page from the start if the keyboard can show it.
    private func redraw() {
        renderTask?.cancel()
        renderTask = nil
        stopAnimation()
        guard status == .connected, !isPaused else { return }

        let sources = config.page.keys.map { $0.iconSource(store: store) }
        renderTask = Task { [weak self, renderer] in
            let sets = await Self.render(sources, with: renderer)
            // Cancelled means that a newer redraw has taken over.
            guard !Task.isCancelled else { return }
            self?.show(sets)
        }
    }

    /// Off the main actor. Stops between keys when cancelled, and then returns only some of the sets.
    @concurrent private nonisolated static func render(
        _ sources: [IconSource], with renderer: FrameRenderer
    ) async -> [FrameSet] {
        var sets: [FrameSet] = []
        for source in sources {
            if Task.isCancelled { break }
            let set = (try? renderer.frames(for: source)) ?? (try? renderer.frames(for: warningIcon))
            // An empty set leaves the key as it is.
            sets.append(set ?? FrameSet(frames: [], delays: []))
        }
        return sets
    }

    private func show(_ sets: [FrameSet]) {
        animation = Animation(sets: sets, clock: AnimationClock(sets: sets, start: Self.now))
        sendDueFrames()
    }

    private func sendDueFrames() {
        guard let due = animation?.clock.due(at: Self.now), let animation else { return }
        if !due.isEmpty {
            device.send(frames: Dictionary(uniqueKeysWithValues: due.map { key, frame in
                (key, animation.sets[key].frames[frame])
            }))
        }
        if let deadline = animation.clock.nextDeadline {
            scheduleTimer(at: deadline)
        } else {
            stopAnimation()
        }
    }

    /// Seconds on the clock that the timer uses, which never jumps.
    private static var now: Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1e9
    }

    private func scheduleTimer(at deadline: Double) {
        let timer = self.timer ?? makeTimer()
        timer.schedule(deadline: DispatchTime(uptimeNanoseconds: UInt64(deadline * 1e9)), leeway: .milliseconds(1))
    }

    private func makeTimer() -> any DispatchSourceTimer {
        // Strict, so that the system does not stretch the leeway to save power.
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.sendDueFrames() }
        }
        timer.activate()
        self.timer = timer
        return timer
    }

    private func stopAnimation() {
        timer?.cancel()
        timer = nil
        animation = nil
    }

    /// For the tests.
    var hasTimer: Bool { timer != nil }
}
