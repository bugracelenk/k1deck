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

// Keyboards stand in as names: what a session holds does not depend on IOKit.

private func holding(_ name: String) -> DeviceSlot<String> {
    var slot = DeviceSlot<String>()
    _ = slot.hold(name)
    slot.opened()
    return slot
}

@Test func foundKeyboardIsOpenOnlyOnceOpened() {
    var slot = DeviceSlot<String>()

    let isNew = slot.hold("first")
    #expect(isNew)
    #expect(slot.openDevice == nil)

    slot.opened()
    #expect(slot.openDevice == "first")
}

@Test func sameKeyboardFoundTwiceIsNothingNew() {
    var slot = holding("first")

    let isNew = slot.hold("first")

    #expect(!isNew)
    #expect(slot.openDevice == "first")
}

@Test func anotherKeyboardTakesThePlaceOfTheOneHeld() {
    var slot = holding("first")

    let isNew = slot.hold("second")

    #expect(isNew)
    slot.opened()
    #expect(slot.openDevice == "second")
}

@Test func lateRemovalOfAReplacedKeyboardLeavesTheNewOne() {
    var slot = holding("first")
    _ = slot.hold("second")
    slot.opened()

    let wasHeld = slot.release("first")

    #expect(!wasHeld)
    #expect(slot.openDevice == "second")
}

@Test func removalOfTheKeyboardHeldFreesTheSlot() {
    var slot = holding("first")

    let wasHeld = slot.release("first")
    #expect(wasHeld)
    #expect(slot.openDevice == nil)

    let isNew = slot.hold("first")
    #expect(isNew)
}

private let openFailure = DeviceState.failed("Could not open the keyboard (0xE00002C5)")

@Test func keyboardThatCouldNotBeOpenedIsTriedAgainUntilItOpens() {
    var slot = DeviceSlot<String>()
    _ = slot.hold("first")
    #expect(!slot.retries)

    slot.openFailed(openFailure, hasAccess: true)
    #expect(slot.retries)
    #expect(slot.openDevice == nil)

    slot.opened()
    #expect(!slot.retries)
}

@Test(arguments: [(DeviceState.needsInputMonitoring, true), (.needsInputMonitoring, false), (openFailure, false)])
func nothingIsTriedAgainWithoutInputMonitoring(failure: DeviceState, hasAccess: Bool) {
    var slot = DeviceSlot<String>()
    _ = slot.hold("first")

    slot.openFailed(failure, hasAccess: hasAccess)

    #expect(!slot.retries)
}

@Test func nothingIsTriedAgainOnceTheKeyboardIsGone() {
    var slot = DeviceSlot<String>()
    _ = slot.hold("first")
    slot.openFailed(openFailure, hasAccess: true)

    let wasHeld = slot.release("first")

    #expect(wasHeld)
    #expect(!slot.retries)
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
