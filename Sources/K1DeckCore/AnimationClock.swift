import Foundation

/// Decides which frame of each key's picture is due when. Times are in seconds on the caller's clock.
public struct AnimationClock: Sendable {
    /// For times that are a rounding error short of where a frame begins.
    private static let slack = 1e-6

    private struct Key {
        let frames: [Data]
        /// When each frame ends, counted from the start of a loop.
        let ends: [Double]
        /// The index of the frame last returned by `due(at:)`.
        var shown: Int?

        init(_ set: FrameSet) {
            frames = set.frames
            var end = 0.0
            ends = set.delays.map { delay in
                end += delay
                return end
            }
        }

        /// The frame on screen `elapsed` seconds after the start, and when it ends if the key animates.
        func position(at elapsed: Double) -> (frame: Int, end: Double?) {
            guard frames.count > 1, let length = ends.last, length > 0 else { return (0, nil) }
            let time = elapsed + AnimationClock.slack
            // Taken from the start every time, so that nothing adds up to a drift.
            let intoLoop = time.truncatingRemainder(dividingBy: length)
            let frame = ends.firstIndex { intoLoop < $0 } ?? ends.count - 1
            return (frame, time - intoLoop + ends[frame])
        }
    }

    private var keys: [Key]
    private let start: Double
    private let tick: Double
    /// From `start` to the latest `due(at:)`.
    private var elapsed = 0.0

    /// `sets` are in key order. All animations start at `start`, and deadlines are multiples of `tick`
    /// after it, so that keys change together.
    public init(sets: [FrameSet], start: Double, tick: Double = 1.0 / 30) {
        keys = sets.map(Key.init)
        self.start = start
        self.tick = tick
    }

    /// The keys whose picture differs from the one last returned, each with the index of its new frame.
    public mutating func due(at now: Double) -> [Int: Int] {
        elapsed = max(0, now - start)
        var changed: [Int: Int] = [:]
        for index in keys.indices where !keys[index].frames.isEmpty {
            let key = keys[index]
            let frame = key.position(at: elapsed).frame
            if let shown = key.shown, key.frames[shown] == key.frames[frame] { continue }
            keys[index].shown = frame
            changed[index] = frame
        }
        return changed
    }

    /// When to call `due(at:)` next. Nil when nothing animates.
    public var nextDeadline: Double? {
        guard let end = keys.compactMap({ $0.position(at: elapsed).end }).min() else { return nil }
        return start + ((end - Self.slack) / tick).rounded(.up) * tick
    }
}
