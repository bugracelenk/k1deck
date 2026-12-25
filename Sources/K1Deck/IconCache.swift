import CoreGraphics
import K1DeckCore
import Observation

/// The still pictures of the tiles, drawn off the main actor. Lives as long as the panel.
@MainActor @Observable final class IconCache {
    private var images: [IconSource: CGImage] = [:]
    @ObservationIgnored private let renderer: FrameRenderer

    init(renderer: FrameRenderer) {
        self.renderer = renderer
    }

    /// Nil until loaded, and for a blank key.
    func image(for source: IconSource) -> CGImage? {
        images[source]
    }

    func load(_ source: IconSource) async {
        guard source != .blank, images[source] == nil else { return }
        images[source] = await Self.render(source, with: renderer)
    }

    @concurrent private nonisolated static func render(
        _ source: IconSource, with renderer: FrameRenderer
    ) async -> CGImage? {
        // The same stand-in that the keyboard shows.
        (try? renderer.still(for: source)) ?? (try? renderer.still(for: .symbol("exclamationmark.triangle.fill")))
    }
}
