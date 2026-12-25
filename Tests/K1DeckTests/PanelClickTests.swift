import AppKit
@testable import K1DeckCore
import SwiftUI
import Testing
@testable import K1Deck

/// The real panel, far off every screen and tall enough never to scroll, for clicks to be sent to.
@MainActor private struct HostedPanel {
    static let height: CGFloat = 900

    let model: PanelModel
    let window = StatusPanel()

    init(_ model: PanelModel) {
        self.model = model
        let view = NSHostingView(rootView: PanelRoot(model: model) { _ in })
        view.sizingOptions = []
        window.contentView = view
        window.setFrame(CGRect(x: -5000, y: -5000, width: PanelStyle.width, height: Self.height), display: true)
        // Not made key: that would take the keys that are being typed elsewhere while the tests run.
        window.orderFrontRegardless()
    }

    func close() {
        window.orderOut(nil)
        window.contentView = nil
    }

    /// Whether a click at `x`, `y` points from the window's top left, asks to remove the page. Takes the
    /// question back.
    func asksToRemovePage(x: CGFloat, y: CGFloat) async throws -> Bool {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: CGPoint(x: x, y: Self.height - y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            window.sendEvent(event)
            try await Task.sleep(for: .milliseconds(5))
        }
        guard case .removePage = model.confirmation else { return false }
        model.cancelConfirmation()
        try await Task.sleep(for: .milliseconds(5))
        return true
    }
}

/// The minus is a symbol only a few points high, which by itself is hardly a target.
@MainActor @Test func minusButtonCanBeHitAboveAndBelowItsSymbol() async throws {
    let config = DeckConfig(scenes: [DeckScene(name: "A", pages: [Page(), Page()])], currentScene: 0)
    try await withPanel(config) { panel in
        let hosted = HostedPanel(panel.model)
        defer { hosted.close() }
        try await Task.sleep(for: .milliseconds(300))

        // The minus is last in its row, inside the padding of the panel (14) and of the card (12). Its
        // height is not assumed: it is found by clicking down that column, in steps smaller than the symbol.
        let x = PanelStyle.width - 14 - 12 - 8
        var found: CGFloat?
        for y in stride(from: CGFloat(0.5), to: HostedPanel.height, by: 3) {
            if try await hosted.asksToRemovePage(x: x, y: y) {
                found = y
                break
            }
        }
        let inside = try #require(found, "no click in the column reached the minus button")
        var rows: [CGFloat] = []
        for y in stride(from: inside - 30, through: inside + 30, by: 1) {
            if try await hosted.asksToRemovePage(x: x, y: y) { rows.append(y) }
        }
        let middle = (try #require(rows.first) + (try #require(rows.last))) / 2

        #expect(try await hosted.asksToRemovePage(x: x, y: middle - 8))
        #expect(try await hosted.asksToRemovePage(x: x, y: middle + 8))
        #expect(rows.count >= 24, "height of the clickable area")

        var columns = 0
        for column in stride(from: PanelStyle.width - 59.5, to: PanelStyle.width, by: 1) {
            if try await hosted.asksToRemovePage(x: column, y: middle) { columns += 1 }
        }
        #expect(columns >= 24, "width of the clickable area")
    }
}
