import AppKit
import K1DeckCore

/// Starts the app, and tells the controller what happens to the system around it.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    static let bundleID = "com.k1deck.app"

    private static let screenLocked = Notification.Name("com.apple.screenIsLocked")
    private static let screenUnlocked = Notification.Name("com.apple.screenIsUnlocked")

    private var controller: DeckController?
    private var statusItem: NSStatusItem?
    private var panel: PanelController?
    private var pauses = PauseReasons()
    /// Keeps App Nap from slowing the animations.
    private var activity: (any NSObjectProtocol)?
    private var appsObservation: NSKeyValueObservation?
    private var terminationSignal: (any DispatchSourceSignal)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        quitOnTerminationSignal()

        let data = URL.applicationSupportDirectory.appending(path: "K1Deck", directoryHint: .isDirectory)
        let profiles = URL.applicationSupportDirectory
            .appending(path: "HotSpot/StreamDock/profiles", directoryHint: .isDirectory)
        let store = ConfigStore(directory: data)
        let startup: Startup
        do {
            startup = try Startup.load(from: store) { try StreamDockImport.run(profiles: profiles, store: store) }
        } catch {
            quit(because: error)
            return
        }

        let renderer = FrameRenderer(
            cache: URL.cachesDirectory.appending(path: "K1Deck/frames", directoryHint: .isDirectory))
        let controller = DeckController(
            config: startup.config, store: store, device: K1Keyboard(), runner: ActionRunner(), renderer: renderer)
        controller.notice = startup.notice
        self.controller = controller

        // Before the first look at StreamDock, so that no change falls between them.
        watchSystem()
        updateStreamDock()
        controller.start()
        updateActivity()

        NSApp.mainMenu = editMenu()
        showStatusItem(controller: controller, store: store, renderer: renderer)
    }

    func applicationWillTerminate(_ notification: Notification) {
        panel?.commitPending()
        controller?.stop()
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    // MARK: - The system

    private func watchSystem() {
        let workspace = NSWorkspace.shared
        for name in [
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
            NSWorkspace.didWakeNotification,
        ] {
            workspace.notificationCenter.addObserver(
                self, selector: #selector(systemChanged), name: name, object: nil)
        }
        for name in [Self.screenLocked, Self.screenUnlocked] {
            // Without this they are held back from an app that is not active, as this one never is.
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(systemChanged), name: name, object: nil,
                suspensionBehavior: .deliverImmediately)
        }
        // The launch and quit notifications are not posted for background apps, which StreamDock is.
        appsObservation = workspace.observe(\.runningApplications) { [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.updateStreamDock() }
            }
        }
    }

    @objc private func systemChanged(_ notification: Notification) {
        switch notification.name {
        case NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification:
            updateStreamDock()
        case NSWorkspace.screensDidSleepNotification: pause(.screensAsleep, true)
        case NSWorkspace.screensDidWakeNotification: pause(.screensAsleep, false)
        case NSWorkspace.sessionDidResignActiveNotification: pause(.sessionInactive, true)
        case NSWorkspace.sessionDidBecomeActiveNotification: pause(.sessionInactive, false)
        case Self.screenLocked: pause(.screenLocked, true)
        case Self.screenUnlocked: pause(.screenLocked, false)
        case NSWorkspace.didWakeNotification: controller?.reconnect()
        default: break
        }
    }

    private func updateStreamDock() {
        controller?.setStreamDockRunning(StreamDock.isRunning)
    }

    private func pause(_ reason: PauseReasons.Reason, _ holds: Bool) {
        pauses.set(reason, holds)
        controller?.setPaused(pauses.isPaused)
        updateActivity()
    }

    /// Holds the activity while not paused. It lets the Mac and its display sleep.
    private func updateActivity() {
        if pauses.isPaused {
            if let activity {
                ProcessInfo.processInfo.endActivity(activity)
                self.activity = nil
            }
        } else if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Animating the keyboard's keys")
        }
    }

    /// Quits as usual on SIGTERM, so that the keyboard is released.
    private func quitOnTerminationSignal() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated { NSApp.terminate(nil) }
        }
        source.activate()
        terminationSignal = source
    }

    // MARK: - Interface

    private func showStatusItem(controller: DeckController, store: ConfigStore, renderer: FrameRenderer) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        guard let button = item.button else { return }
        let image = NSImage(systemSymbolName: "square.grid.3x2.fill", accessibilityDescription: "K1Deck")
        image?.isTemplate = true
        button.image = image
        button.setAccessibilityLabel("K1Deck")
        button.target = self
        button.action = #selector(togglePanel)
        button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        panel = PanelController(statusButton: button, controller: controller, store: store, renderer: renderer)
    }

    @objc private func togglePanel() {
        panel?.toggle()
    }

    /// Never shown, but without it the usual shortcuts do nothing in text fields.
    private func editMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let main = NSMenu()
        main.addItem(withTitle: "K1Deck", action: nil, keyEquivalent: "").submenu = NSMenu()
        main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        return main
    }

    private func quit(because error: any Error) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "K1Deck cannot read your settings."
        alert.informativeText = "\(error.localizedDescription)\n\nThe file was left as it is."
        alert.addButton(withTitle: "Quit")
        alert.runModal()
        NSApp.terminate(nil)
    }
}
