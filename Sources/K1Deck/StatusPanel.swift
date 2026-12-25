import AppKit

/// The window below the status item. It takes the keyboard without making K1Deck the active app.
final class StatusPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "K1Deck"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        // Below the level of file pickers, so that they appear in front.
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        animationBehavior = .utilityWindow
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
    }

    override var canBecomeKey: Bool { true }
}
