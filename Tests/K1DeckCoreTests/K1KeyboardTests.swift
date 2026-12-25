import Foundation
import Testing
@testable import K1DeckCore

private func jpeg(_ marker: UInt8) -> Data { Data([marker]) }

@Test func newerFrameReplacesUnsentFrameOfSameKey() {
    var pending = PendingFrames()
    _ = pending.replace([0: jpeg(1), 1: jpeg(2)])
    _ = pending.replace([0: jpeg(3)])
    _ = pending.replace([0: jpeg(4), 5: jpeg(5)])

    #expect(pending.takeAll() == [0: jpeg(4), 1: jpeg(2), 5: jpeg(5)])
}

@Test func takingPendingFramesEmptiesThem() {
    var pending = PendingFrames()
    _ = pending.replace([2: jpeg(1)])

    #expect(pending.takeAll() == [2: jpeg(1)])
    #expect(pending.takeAll() == [:])
}

@Test func asksForOneWritePerBatchOfPendingFrames() {
    var pending = PendingFrames()

    let onNothing = pending.replace([:])
    let onFirst = pending.replace([0: jpeg(1)])
    let onSecond = pending.replace([0: jpeg(2)])
    _ = pending.takeAll()
    let afterTake = pending.replace([0: jpeg(3)])

    #expect([onNothing, onFirst, onSecond, afterTake] == [false, true, false, true])
}

// Never calls start(), so no HID device is opened.
@Test func stopIsSafeWithoutStart() {
    let keyboard = K1Keyboard()
    keyboard.stop()
    keyboard.send(frames: [0: jpeg(1)])
    keyboard.setBrightness(50)
    keyboard.stop()
    keyboard.stop()
}
