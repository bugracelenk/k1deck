import AppKit
import K1DeckCore
import SwiftUI
import UniformTypeIdentifiers

/// Opens and closes the panel. While it is closed, neither its views nor its model exist.
@MainActor final class PanelController {
    private static let escapeKeyCode: UInt16 = 53

    private let statusButton: NSStatusBarButton
    private let controller: DeckController
    private let store: ConfigStore
    private let renderer: FrameRenderer

    private var panel: StatusPanel?
    private var model: PanelModel?
    private var monitors: [Any] = []
    /// While it is open, the panel stays.
    private var picker: NSOpenPanel?
    /// Whether a picker made K1Deck the active app.
    private var didActivate = false

    init(statusButton: NSStatusBarButton, controller: DeckController, store: ConfigStore, renderer: FrameRenderer) {
        self.statusButton = statusButton
        self.controller = controller
        self.store = store
        self.renderer = renderer
    }

    func toggle() {
        if panel == nil {
            open()
        } else {
            close()
        }
    }

    /// Stores what is typed in an open panel, which quitting does not close.
    func commitPending() {
        model?.commitPending()
    }

    private func open() {
        let model = PanelModel(
            controller: controller, store: store, renderer: renderer,
            system: .live(chooseFile: { [weak self] choice, completion in self?.choose(choice, completion) }))
        let panel = StatusPanel()
        self.model = model
        self.panel = panel

        let root = PanelRoot(model: model) { [weak self] height in
            // Not from within the layout that reports it.
            Task { @MainActor in self?.place(height: height) }
        }
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        let glass = NSGlassEffectView()
        glass.cornerRadius = PanelStyle.cornerRadius
        glass.contentView = hosting
        panel.contentView = glass

        model.open()
        place(height: NSHostingView(rootView: PanelContent(model: model).frame(width: PanelStyle.width))
            .fittingSize.height)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)
        watchEvents()
    }

    private func close() {
        guard picker == nil else { return }
        for monitor in monitors {
            NSEvent.removeMonitor(monitor)
        }
        monitors = []
        model?.close()
        model = nil
        panel?.orderOut(nil)
        // Releases the SwiftUI views and, with the model, the icons.
        panel?.contentView = nil
        panel = nil
        if didActivate {
            didActivate = false
            NSApp.deactivate()
        }
    }

    private func place(height: CGFloat) {
        guard let panel, let anchor = statusButton.window?.frame,
              let screen = statusButton.window?.screen ?? NSScreen.main else { return }
        let size = CGSize(width: PanelStyle.width, height: height)
        let frame = PanelPlacement.frame(size: size, below: anchor, in: screen.visibleFrame)
        guard frame != panel.frame else { return }
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    private func watchEvents() {
        // Clicks in other apps. Those in the panel and its menus are K1Deck's own.
        let clicks = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedOutside() }
        }
        let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = self.panel, let model = self.model, event.window === panel,
                  event.keyCode == Self.escapeKeyCode else { return event }
            // The recorder takes it, and so does a text field that is composing a character.
            if model.recorder.isRecording || (panel.firstResponder as? NSTextView)?.hasMarkedText() == true {
                return event
            }
            if !model.escape() {
                self.close()
            }
            return nil
        }
        monitors = [clicks, keys].compactMap { $0 }
    }

    private func clickedOutside() {
        // The status item can be drawn by another process. Its click must reach `toggle()` with the panel open.
        if let frame = statusButton.window?.frame, frame.contains(NSEvent.mouseLocation) { return }
        close()
    }

    private func choose(_ choice: FileChoice, _ completion: @escaping @MainActor (URL?) -> Void) {
        guard picker == nil else { return }
        let open = NSOpenPanel()
        open.canChooseDirectories = false
        open.allowsMultipleSelection = false
        switch choice {
        case .image:
            open.allowedContentTypes = [.png, .jpeg, .heic, .gif]
        case .app:
            open.allowedContentTypes = [.application]
            open.directoryURL = URL(filePath: "/Applications", directoryHint: .isDirectory)
        }
        picker = open

        didActivate = true
        NSApp.activate()
        open.begin { [weak self] response in
            MainActor.assumeIsolated {
                self?.picker = nil
                self?.panel?.makeKeyAndOrderFront(nil)
                completion(response == .OK ? open.url : nil)
            }
        }
        open.level = .modalPanel
        open.orderFrontRegardless()
    }
}
