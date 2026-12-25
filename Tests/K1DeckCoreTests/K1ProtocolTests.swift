import Foundation
import Testing
import K1DeckCore

/// A full command packet: report ID, "CRT", two zeros, then `body` from byte 6, zero-padded.
private func command(_ body: [UInt8]) -> [UInt8] {
    let used = [0x04] + Array("CRT".utf8) + [0, 0] + body
    return used + [UInt8](repeating: 0, count: 1025 - used.count)
}

private func ascii(_ text: String) -> [UInt8] { Array(text.utf8) }

private func report(_ code: UInt8, _ state: UInt8, id: UInt8 = 4) -> [UInt8] {
    var r = [UInt8](repeating: 0, count: 512)
    r[0] = id; r.replaceSubrange(1...3, with: Array("ACK".utf8)); r[10] = code; r[11] = state
    return r
}

@Test func deviceIdentifiers() {
    #expect(K1Protocol.vendorID == 0x5548)
    #expect(K1Protocol.productID == 0x1025)
    #expect(K1Protocol.usagePage == 0xFFA0)
    #expect(K1Protocol.usage == 1)
    #expect(K1Protocol.reportID == 0x04)
    #expect(K1Protocol.packetSize == 1025)
}

@Test func encodesWake() {
    #expect(K1Protocol.wake() == command(ascii("DIS")))
}

@Test func encodesBrightness() {
    #expect(K1Protocol.brightness(25) == command(ascii("LIG") + [0, 0, 25]))
    #expect(K1Protocol.brightness(300) == command(ascii("LIG") + [0, 0, 100]))
    #expect(K1Protocol.brightness(-5) == command(ascii("LIG") + [0, 0, 0]))
}

@Test func encodesClearAll() {
    #expect(K1Protocol.clearAll() == command(ascii("CLE") + [0, 0, 0, 0xFF]))
}

@Test func encodesApplyAndKeepAlive() {
    #expect(K1Protocol.apply() == command(ascii("STP")))
    #expect(K1Protocol.keepAlive() == command(ascii("CONNECT")))
}

@Test func encodesRelease() {
    #expect(K1Protocol.release() == command(ascii("CLE") + [0, 0] + ascii("DC")))
}

@Test func encodesMacMode() {
    #expect(K1Protocol.macMode() == command(ascii("CPOS") + [0] + ascii("M")))
}

@Test func encodesImageAsHeaderThenData() {
    let jpeg = Data((0..<1500).map { UInt8($0 % 251 + 1) })
    let packets = K1Protocol.image(jpeg, key: 0)

    #expect(packets.count == 3)
    #expect(packets.first == command(ascii("BAT") + [0x00, 0x00, 0x05, 0xDC, 5]))
    #expect(packets.dropFirst().first == [0x04] + jpeg.prefix(1023) + [0])  // the keyboard drops the last byte
    #expect(packets.last == [0x04] + jpeg.suffix(477) + [UInt8](repeating: 0, count: 547))
}

@Test func sendsEachKeyToItsImageSlot() {
    let slots = (0...5).map { K1Protocol.image(Data([1]), key: $0)[0][13] }
    #expect(slots == [5, 3, 1, 6, 4, 2])
}

@Test func encodesImageFromDataSlice() {
    let slice = Data([9, 9, 1, 2, 3]).dropFirst(2)
    let packets = K1Protocol.image(slice, key: 5)

    #expect(packets == [
        command(ascii("BAT") + [0, 0, 0, 3, 2]),
        [0x04, 1, 2, 3] + [UInt8](repeating: 0, count: 1021),
    ])
}

@Test func decodesEvents() {
    #expect([5, 3, 1, 6, 4, 2].map { K1Protocol.decode(report($0, 1)) } == (0...5).map { .key($0) })
    #expect(K1Protocol.decode(report(0x05, 0)) == nil)            // release does nothing
    #expect(K1Protocol.decode(report(0x50, 0)) == .knobTurn(knob: 1, by: -1))
    #expect(K1Protocol.decode(report(0x61, 0)) == .knobTurn(knob: 2, by: 1))
    #expect(K1Protocol.decode(report(0x31, 1)) == .knobPress(3))
    #expect(K1Protocol.decode(report(0x05, 1, id: 3)) == nil)     // typing report
    #expect(K1Protocol.decode([4, 0x41]) == nil)                  // too short
}

@Test func decodesEveryKnobCode() {
    let turns: [UInt8] = [0x50, 0x51, 0x60, 0x61, 0x90, 0x91]
    #expect(turns.map { K1Protocol.decode(report($0, 0)) } == [
        .knobTurn(knob: 1, by: -1), .knobTurn(knob: 1, by: 1),
        .knobTurn(knob: 2, by: -1), .knobTurn(knob: 2, by: 1),
        .knobTurn(knob: 3, by: -1), .knobTurn(knob: 3, by: 1),
    ])
    let presses: [UInt8] = [0x25, 0x30, 0x31]
    #expect(presses.map { K1Protocol.decode(report($0, 1)) } == [.knobPress(1), .knobPress(2), .knobPress(3)])
    #expect(presses.map { K1Protocol.decode(report($0, 0)) } == [nil, nil, nil])
}

@Test func ignoresUnknownReports() {
    #expect(K1Protocol.decode(report(0x77, 1)) == nil)            // unknown code
    var notAck = report(0x05, 1)
    notAck[1] = 0
    #expect(K1Protocol.decode(notAck) == nil)
    #expect(K1Protocol.decode(Array(report(0x05, 1).prefix(11))) == nil)  // state byte missing
    #expect(K1Protocol.decode([]) == nil)
}
