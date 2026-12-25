import CoreGraphics
import Testing
@testable import K1Deck

private let screen = CGRect(x: 0, y: 0, width: 1440, height: 870)
private let size = CGSize(width: 400, height: 600)

@Test func panelHangsCenteredBelowTheStatusItem() {
    let anchor = CGRect(x: 700, y: 870, width: 30, height: 30)

    let frame = PanelPlacement.frame(size: size, below: anchor, in: screen)

    #expect(frame == CGRect(x: 515, y: 264, width: 400, height: 600))
}

@Test(arguments: [(CGFloat(1420), CGFloat(1032)), (0, 8)])
func panelStaysOnScreenAtTheEdges(anchorX: CGFloat, expectedX: CGFloat) {
    let anchor = CGRect(x: anchorX, y: 870, width: 20, height: 30)

    #expect(PanelPlacement.frame(size: size, below: anchor, in: screen).minX == expectedX)
}

@Test func tallPanelIsCutToTheScreen() {
    let anchor = CGRect(x: 700, y: 870, width: 30, height: 30)

    let frame = PanelPlacement.frame(size: CGSize(width: 400, height: 2000), below: anchor, in: screen)

    #expect(frame.minY == 8)
    #expect(frame.maxY == 864)
}
