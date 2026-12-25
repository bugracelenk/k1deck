import Foundation
import K1DeckCore
import Observation

/// What the panel shows and does, beyond what the controller holds. Made when the panel opens and released
/// when it closes.
@MainActor @Observable final class PanelModel {
    /// A delete that waits for the user's yes.
    enum Confirmation: Equatable {
        case deleteScene(UUID)
        case removePage(UUID)
    }

    /// Text in the address field, and the key it was typed for.
    private struct TypedWebsite {
        let target: KeyTarget
        var text: String
    }

    private struct Rename {
        let sceneID: UUID
        var text: String
    }

    let controller: DeckController
    let icons: IconCache
    let recorder = HotkeyRecorder()

    private(set) var selectedKey: Int?
    private var draft = KeyDraft()
    /// Nil while the address field shows the stored address.
    private var typedWebsite: TypedWebsite?
    private(set) var websiteRefused = false
    private var rename: Rename?
    private(set) var confirmation: Confirmation?
    private(set) var apps: [InstalledApp] = []
    private(set) var inputMonitoringGranted = true
    private(set) var streamDockDidNotQuit = false
    private(set) var loginStatus = LoginStatus.off
    private(set) var loginError: String?

    @ObservationIgnored private let store: ConfigStore
    @ObservationIgnored private let system: PanelSystem
    @ObservationIgnored private let appFolders: [URL]
    @ObservationIgnored private let quitTimeout: Duration
    /// Nil until the first check.
    @ObservationIgnored private var lastInputMonitoring: Bool?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var appsTask: Task<Void, Never>?
    @ObservationIgnored private var quitTask: Task<Void, Never>?

    init(
        controller: DeckController, store: ConfigStore, renderer: FrameRenderer, system: PanelSystem,
        appFolders: [URL] = InstalledApps.standardFolders, quitTimeout: Duration = .seconds(5)
    ) {
        self.controller = controller
        self.store = store
        self.system = system
        self.appFolders = appFolders
        self.quitTimeout = quitTimeout
        icons = IconCache(renderer: renderer)
    }

    // MARK: - Opening and closing

    /// Starts what runs only while the panel is open.
    func open() {
        refresh()
        refreshTask = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                self?.refresh()
            }
        }
        appsTask = Task { [weak self, appFolders] in
            let apps = await InstalledApps.load(from: appFolders)
            self?.apps = apps
        }
    }

    func close() {
        commitPending()
        refreshTask?.cancel()
        refreshTask = nil
        appsTask?.cancel()
        quitTask?.cancel()
        recorder.stop()
    }

    var isRefreshing: Bool { refreshTask != nil }

    /// Looks at what nothing announces: permissions, the login item and StreamDock quitting.
    func refresh() {
        let granted = system.inputMonitoringGranted()
        // Once per grant: the keyboard may still refuse until K1Deck is restarted.
        if granted, lastInputMonitoring != true, controller.status == .needsInputMonitoring {
            controller.reconnect()
        }
        lastInputMonitoring = granted
        inputMonitoringGranted = granted

        let trusted = system.accessibilityTrusted()
        if controller.needsAccessibility == trusted {
            controller.needsAccessibility = !trusted
        }
        loginStatus = system.loginStatus()
        if streamDockDidNotQuit, !system.streamDockIsRunning() {
            streamDockDidNotQuit = false
        }
    }

    // MARK: - The selected key

    private var target: KeyTarget? {
        selectedKey.map { KeyTarget(pageID: controller.config.page.id, index: $0) }
    }

    var key: KeyConfig? {
        selectedKey.map { controller.config.page.keys[$0] }
    }

    var shownKind: ActionKind {
        guard let target, let key else { return .none }
        return draft.shownKind(at: target, current: key.action)
    }

    func select(_ index: Int) {
        guard index != selectedKey else { return }
        commitPending()
        dropUnfinished()
        selectedKey = index
    }

    /// To be called when another page or scene is shown, by the panel or by a knob.
    func visiblePageChanged() {
        commitPending()
        dropUnfinished()
        switch confirmation {
        case .deleteScene(let id) where id != currentSceneID: confirmation = nil
        case .removePage(let id) where id != controller.config.page.id: confirmation = nil
        default: break
        }
    }

    func chooseKind(_ kind: ActionKind) {
        guard let target, let key, kind != shownKind else { return }
        dropUnfinished()
        if let action = draft.choose(kind, at: target, current: key.action) {
            apply(action, at: target)
        }
    }

    func chooseMedia(_ command: MediaCommand) {
        guard let target else { return }
        apply(.media(command), at: target)
    }

    func chooseApp(_ path: String) {
        guard let target else { return }
        apply(.openApp(path: path), at: target)
    }

    func chooseOtherApp() {
        guard let target else { return }
        commitPending()
        system.chooseFile(.app) { [weak self] url in
            // Another tile or page may be shown by now.
            guard let self, let url, self.target == target, self.shownKind == .openApp else { return }
            var path = url.path(percentEncoded: false)
            if path.hasSuffix("/") { path.removeLast() }
            self.apply(.openApp(path: path), at: target)
        }
    }

    var websiteText: String {
        if let typedWebsite, typedWebsite.target == target { return typedWebsite.text }
        if case .website(let url) = key?.action { return url.absoluteString }
        return ""
    }

    func editWebsite(_ text: String) {
        // A field also writes back what it was given.
        guard let target, text != websiteText else { return }
        typedWebsite = TypedWebsite(target: target, text: text)
        websiteRefused = false
    }

    func commitWebsite() {
        guard let target else { return }
        guard let url = ActionRunner.website(from: websiteText) else {
            websiteRefused = true
            return
        }
        apply(.website(url), at: target)
    }

    func startRecording() {
        guard let target else { return }
        recorder.start { [weak self] hotkey in
            guard let self, self.target == target else { return }
            self.apply(.hotkey(hotkey), at: target)
        }
    }

    var canResetIcon: Bool { key?.iconFile != nil }

    func chooseIcon() {
        guard let target else { return }
        recorder.stop()
        commitPending()
        system.chooseFile(.image) { [weak self] url in
            guard let self, let url, self.target == target else { return }
            Task { await self.controller.chooseIcon(url, forKey: target.index) }
        }
    }

    func resetIcon() {
        guard let index = selectedKey else { return }
        controller.edit { config in
            var key = config.page.keys[index]
            key.iconFile = nil
            config.setKey(index, key)
        }
    }

    func iconSource(for key: KeyConfig) -> IconSource {
        key.iconSource(store: store)
    }

    private func apply(_ action: KeyAction, at target: KeyTarget) {
        guard target == self.target else { return }
        controller.edit { config in
            config.setKey(target.index, config.page.keys[target.index].setting(action))
        }
        draft.clear()
        typedWebsite = nil
        websiteRefused = false
    }

    /// Stores a pending name and a typed address where they were typed, as the user moves on without pressing
    /// Return. What cannot be used is dropped.
    func commitPending() {
        commitRename()
        commitTypedWebsite()
    }

    /// Unlike `apply`, also for a key that is no longer shown.
    private func commitTypedWebsite() {
        guard let typed = typedWebsite else { return }
        typedWebsite = nil
        websiteRefused = false
        guard let url = ActionRunner.website(from: typed.text) else { return }
        draft.clear()
        let index = typed.target.index
        controller.edit { config in
            // Nothing matches if the page or its scene is gone.
            for scene in config.scenes.indices {
                for page in config.scenes[scene].pages.indices
                where config.scenes[scene].pages[page].id == typed.target.pageID {
                    let key = config.scenes[scene].pages[page].keys[index]
                    config.scenes[scene].pages[page].keys[index] = key.setting(.website(url))
                }
            }
        }
    }

    private func dropUnfinished() {
        recorder.stop()
        draft.clear()
        typedWebsite = nil
        websiteRefused = false
    }

    // MARK: - Scenes and pages

    private var currentSceneID: UUID {
        controller.config.scenes[controller.config.currentScene].id
    }

    func selectScene(_ id: UUID) {
        edit { config in
            guard let index = config.scenes.firstIndex(where: { $0.id == id }) else { return }
            config.currentScene = index
        }
    }

    func addScene() {
        edit { $0.addScene() }
    }

    var isRenaming: Bool { rename != nil }

    var renameText: String {
        get { rename?.text ?? "" }
        set { rename?.text = newValue }
    }

    func beginRename() {
        confirmation = nil
        let scene = controller.config.scenes[controller.config.currentScene]
        rename = Rename(sceneID: scene.id, text: scene.name)
    }

    func commitRename() {
        guard let rename else { return }
        self.rename = nil
        controller.edit { $0.renameScene(rename.sceneID, to: rename.text) }
    }

    func cancelRename() {
        rename = nil
    }

    func askDeleteScene() {
        guard controller.config.scenes.count > 1 else { return }
        rename = nil
        confirmation = .deleteScene(currentSceneID)
    }

    func askRemovePage() {
        guard controller.config.scenes[controller.config.currentScene].pages.count > 1 else { return }
        confirmation = .removePage(controller.config.page.id)
    }

    /// Does what was asked about, only if it is still what the panel shows.
    func confirm() {
        let asked = confirmation
        confirmation = nil
        switch asked {
        case .deleteScene(let id) where id == currentSceneID:
            edit { _ = $0.deleteScene(id) }
        case .removePage(let id) where id == controller.config.page.id:
            edit { _ = $0.removePage() }
        default:
            break
        }
    }

    func cancelConfirmation() {
        confirmation = nil
    }

    func addPage() {
        edit { $0.addPage() }
    }

    func turnPage(by step: Int) {
        edit { $0.turnPage(by: step) }
    }

    private func edit(_ change: (inout DeckConfig) -> Void) {
        let page = controller.config.page.id
        controller.edit(change)
        if controller.config.page.id != page {
            visiblePageChanged()
        }
    }

    /// Cancels one open thing. False if there was none, and the panel should close.
    func escape() -> Bool {
        if recorder.isRecording {
            recorder.stop()
        } else if rename != nil {
            rename = nil
        } else if confirmation != nil {
            confirmation = nil
        } else if draft.kind != nil || typedWebsite != nil {
            dropUnfinished()
        } else {
            return false
        }
        return true
    }

    // MARK: - System

    func openInputMonitoringSettings() {
        openPrivacySettings("Privacy_ListenEvent")
    }

    func openAccessibilitySettings() {
        system.promptAccessibility()
        openPrivacySettings("Privacy_Accessibility")
    }

    private func openPrivacySettings(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        system.openURL(url)
    }

    func quitStreamDock() {
        streamDockDidNotQuit = false
        system.terminateStreamDock()
        quitTask?.cancel()
        quitTask = Task { [weak self, quitTimeout] in
            try? await Task.sleep(for: quitTimeout)
            guard !Task.isCancelled, let self else { return }
            self.streamDockDidNotQuit = self.system.streamDockIsRunning()
        }
    }

    func setStartsAtLogin(_ starts: Bool) {
        loginError = nil
        do {
            try starts ? system.registerLogin() : system.unregisterLogin()
        } catch {
            let change = starts ? "added to" : "removed from"
            loginError = "K1Deck could not be \(change) Login Items. \(error.localizedDescription)"
        }
        loginStatus = system.loginStatus()
        // That state has its own explanation.
        if loginStatus == .requiresApproval {
            loginError = nil
        }
    }

    func openLoginItems() {
        system.openLoginItems()
    }
}
