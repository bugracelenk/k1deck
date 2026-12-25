import Foundation
import Testing
import K1DeckCore

/// A set whose frames are all different, one per delay.
private func animation(_ delays: [Double]) -> FrameSet {
    FrameSet(frames: delays.indices.map { Data([UInt8($0)]) }, delays: delays)
}

private let still = FrameSet(frames: [Data([0])], delays: [0])

/// The delays of a 30 fps GIF, which can only be given in hundredths of a second.
private func thirtyFPSDelays(count: Int) -> [Double] {
    (0..<count).map { [0.03, 0.04, 0.03][$0 % 3] }
}

// MARK: - Thinning

@Test func thinPicksFramesOnAnEvenTimeGrid() {
    let (keep, delays) = FrameRenderer.thin(delays: Array(repeating: 1.0 / 30, count: 30), maxFPS: 12)

    #expect(keep.count == 12)
    #expect(delays.count == 12)
    #expect(abs(delays.reduce(0, +) - 1) < 0.001)
    // The last thirtieth to start nearest to each twelfth of a second.
    #expect(keep == [1, 3, 6, 8, 11, 13, 16, 18, 21, 23, 26, 28])
}

@Test func thinGoesByTimeNotByFrameNumber() {
    let (keep, delays) = FrameRenderer.thin(delays: [0.5, 0.01, 0.01, 0.48], maxFPS: 10)

    // The last three all start nearest to 0.5 seconds.
    #expect(keep == [0, 3])
    #expect(zip(delays, [0.5, 0.5]).allSatisfy { abs($0 - $1) < 0.001 }, "\(delays)")
}

@Test(arguments: [30, 31])
func thinKeepsEveryFrameOfA30FPSGIF(count: Int) {
    let (keep, delays) = FrameRenderer.thin(delays: thirtyFPSDelays(count: count), maxFPS: 30)

    #expect(keep == Array(0..<count))
    #expect(delays.count == count)
    #expect(delays.allSatisfy { abs($0 - 1.0 / 30) < 1e-9 }, "\(delays)")
}

@Test func thinKeepsALongFrameThatFollowsShortOnes() {
    let (keep, delays) = FrameRenderer.thin(delays: [0.02, 0.02, 1.0], maxFPS: 30)

    #expect(keep == [0, 2])
    #expect(zip(delays, [1.0 / 30, 1.0]).allSatisfy { abs($0 - $1) < 1e-9 }, "\(delays)")
}

@Test func thinBringsA50FPSGIFDownTo30() {
    let (keep, delays) = FrameRenderer.thin(delays: Array(repeating: 0.02, count: 50), maxFPS: 30)

    #expect(keep.count == 30)
    #expect(delays.count == 30)
    #expect(abs(delays.reduce(0, +) - 1) < 1e-9)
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

@Test func everyThinnedFrameOfA30FPSGIFReachesTheKey() throws {
    let start = 1234.5678
    let delays = FrameRenderer.thin(delays: thirtyFPSDelays(count: 30), maxFPS: 30).delays
    var clock = AnimationClock(sets: [animation(delays)], start: start)
    #expect(clock.due(at: start) == [0: 0])

    var shown: [Int?] = []
    for tick in 1...30 {
        let deadline = try #require(clock.nextDeadline)
        #expect(abs(deadline - (start + Double(tick) / 30)) < 0.000_001, "tick \(tick)")
        shown.append(clock.due(at: deadline)[0])
    }

    #expect(shown == Array(1..<30) + [0])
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
