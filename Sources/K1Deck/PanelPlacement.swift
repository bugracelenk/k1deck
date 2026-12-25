import CoreGraphics

enum PanelPlacement {
    /// Between the status item and the panel.
    private static let gap: CGFloat = 6
    /// To the edges of the screen.
    private static let margin: CGFloat = 8

    /// Centered below `anchor`, moved and cut as needed to stay in `visible`. Screen coordinates, y upwards.
    static func frame(size: CGSize, below anchor: CGRect, in visible: CGRect) -> CGRect {
        let top = min(anchor.minY, visible.maxY) - gap
        let height = min(size.height, top - visible.minY - margin)
        let x = min(max(anchor.midX - size.width / 2, visible.minX + margin), visible.maxX - margin - size.width)
        return CGRect(x: x, y: top - height, width: size.width, height: height)
    }
}
