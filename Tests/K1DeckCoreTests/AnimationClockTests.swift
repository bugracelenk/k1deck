import Foundation
import Testing
import K1DeckCore

/// A set whose frames are all different, one per delay.
private func animation(_ delays: [Double]) -> FrameSet {
    FrameSet(frames: delays.indices.map { Data([UInt8($0)]) }, delays: delays)
}

private let still = FrameSet(frames: [Data([0])], delays: [0])

// MARK: - Thinning

@Test func thinPicksFramesOnAnEvenTimeGrid() {
    let (keep, delays) = FrameRenderer.thin(delays: Array(repeating: 1.0 / 30, count: 30), maxFPS: 12)

    #expect(keep.count == 12)
    #expect(delays.count == 12)
    #expect(abs(delays.reduce(0, +) - 1) < 0.001)
    // Twelfths of a second fall on every second or third thirtieth.
    #expect(keep == [0, 2, 5, 7, 10, 12, 15, 17, 20, 22, 25, 27])
}

@Test func thinGoesByTimeNotByFrameNumber() {
    let (keep, delays) = FrameRenderer.thin(delays: [0.5, 0.01, 0.01, 0.48], maxFPS: 10)

    #expect(keep == [0, 1, 3])
    #expect(zip(delays, [0.5, 0.1, 0.4]).allSatisfy { abs($0 - $1) < 0.001 }, "\(delays)")
}

@Test(arguments: [[0.1, 0.25, 0.05], Array(repeating: 1.0 / 30, count: 100), [0.04], []])
func thinLeavesAnimationsThatAreSlowEnough(original: [Double]) {
    let (keep, delays) = FrameRenderer.thin(delays: original, maxFPS: 30)

    #expect(keep == Array(original.indices))
    #expect(delays == original)
}

// MARK: - Clock

@Test func firstCallReturnsFrameZeroForEveryKey() {
    var clock = AnimationClock(sets: [still, animation([0.1, 0.1]), still], start: 100)

    #expect(clock.due(at: 100) == [0: 0, 1: 0, 2: 0])
    #expect(clock.due(at: 100) == [:])
}

@Test func missedFramesAreSkipped() {
    var clock = AnimationClock(sets: [animation([0.1, 0.1, 0.1, 0.1]), still], start: 100)
    _ = clock.due(at: 100)

    // 5.15 seconds are 12 loops and 0.35 seconds.
    #expect(clock.due(at: 105.15) == [0: 3])
    let next = clock.nextDeadline ?? 0
    #expect(abs(next - 105.2) < 0.000_001, "\(next)")
}

@Test func frameEqualToTheShownOneIsNotReturned() {
    let set = FrameSet(frames: [Data([1]), Data([1]), Data([2])], delays: [0.1, 0.1, 0.1])
    var clock = AnimationClock(sets: [set], start: 0)

    #expect(clock.due(at: 0) == [0: 0])
    #expect(clock.due(at: 0.1) == [:])
    #expect(clock.due(at: 0.2) == [0: 2])
    #expect(clock.due(at: 0.3) == [0: 0])
}

@Test func nothingAnimatesWithStillImages() {
    var clock = AnimationClock(sets: [still, still], start: 0)
    #expect(clock.nextDeadline == nil)
    _ = clock.due(at: 0)
    #expect(clock.nextDeadline == nil)
}

@Test func deadlinesFallOnTheSharedGrid() throws {
    let start = 4321.0567
    var clock = AnimationClock(sets: [animation([0.07, 0.11]), animation([0.13, 0.05])], start: start)
    _ = clock.due(at: start)

    var last = start
    var together = 0
    for _ in 0..<200 {
        let deadline = try #require(clock.nextDeadline)
        let ticks = (deadline - start) * 30
        #expect(abs(ticks - ticks.rounded()) < 0.000_01, "\(ticks) ticks")
        #expect(deadline > last)
        last = deadline
        let changed = clock.due(at: deadline)
        #expect(!changed.isEmpty)
        if changed.count == 2 { together += 1 }
    }
    #expect(together > 0)
}

@Test func tickCanBeChosen() {
    var clock = AnimationClock(sets: [animation([0.07, 0.07])], start: 10, tick: 0.5)
    _ = clock.due(at: 10)
    #expect(clock.nextDeadline == 10.5)
}

@Test func timingDoesNotDriftOverAThousandLoops() throws {
    let start = 98_765.4321
    // Neither frame ends on the grid, so steps added up from rounded delays would run late.
    var clock = AnimationClock(sets: [animation([0.07, 0.04])], start: start)
    _ = clock.due(at: start)

    var loops = 0
    var deadline = start
    while loops < 1000 {
        deadline = try #require(clock.nextDeadline)
        if clock.due(at: deadline)[0] == 0 { loops += 1 }
    }

    // 1000 loops of 0.11 seconds.
    #expect(abs(deadline - (start + 110)) < 0.000_01, "\(deadline - start)")
}
