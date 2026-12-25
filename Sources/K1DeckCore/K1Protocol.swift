import Foundation

/// Something the user did on the keyboard's LCD keys or knobs.
public enum DeviceEvent: Equatable, Sendable {
    case key(Int)                       // 0...5: 0-2 top row, 3-5 bottom row, left to right
    case knobTurn(knob: Int, by: Int)   // knob 1...3, by -1 or +1
    case knobPress(Int)                 // 1...3
}

/// Packet bytes and input decoding for the MiraBox K1 Pro. No I/O.
public enum K1Protocol {
    public static let vendorID = 0x5548
    public static let productID = 0x1025
    public static let usagePage = 0xFFA0
    public static let usage = 1
    public static let reportID: UInt8 = 0x04
    /// Outgoing packet length, report ID included.
    public static let packetSize = 1025

    /// Image bytes per packet. The keyboard drops the last byte of a full packet, so it must stay unused.
    private static let imageChunkSize = packetSize - 2

    /// The device's number for keys 0...5, used both as image slot and as input event code.
    private static let keyCodes: [UInt8] = [0x05, 0x03, 0x01, 0x06, 0x04, 0x02]

    /// Input event codes for knobs 1...3, one row per knob.
    private static let knobCodes: [(press: UInt8, left: UInt8, right: UInt8)] = [
        (press: 0x25, left: 0x50, right: 0x51),
        (press: 0x30, left: 0x60, right: 0x61),
        (press: 0x31, left: 0x90, right: 0x91),
    ]

    public static func wake() -> [UInt8] {
        command("DIS")
    }

    public static func brightness(_ percent: Int) -> [UInt8] {
        command("LIG", [0, 0, UInt8(min(max(percent, 0), 100))])
    }

    public static func clearAll() -> [UInt8] {
        command("CLE", [0, 0, 0, 0xFF])
    }

    public static func apply() -> [UInt8] {
        command("STP")
    }

    public static func keepAlive() -> [UInt8] {
        command("CONNECT")
    }

    public static func release() -> [UInt8] {
        command("CLE", [0, 0] + Array("DC".utf8))
    }

    public static func macMode() -> [UInt8] {
        command("CPOS", [0] + Array("M".utf8))
    }

    /// A header packet followed by the data packets for one key (0...5).
    public static func image(_ jpeg: Data, key: Int) -> [[UInt8]] {
        let length = withUnsafeBytes(of: UInt32(jpeg.count).bigEndian) { Array($0) }
        let header = command("BAT", length + [keyCodes[key]])

        let chunks = stride(from: 0, to: jpeg.count, by: imageChunkSize).map { offset in
            packet(jpeg.dropFirst(offset).prefix(imageChunkSize))
        }
        return [header] + chunks
    }

    /// The event in an input report, or nil for anything else, including key releases and typing.
    public static func decode(_ report: [UInt8]) -> DeviceEvent? {
        guard report.count > 11, report[0] == reportID, report[1...3].elementsEqual("ACK".utf8) else {
            return nil
        }
        let code = report[10]
        let isPress = report[11] == 1

        if let key = keyCodes.firstIndex(of: code) {
            return isPress ? .key(key) : nil
        }
        for (index, codes) in knobCodes.enumerated() {
            if code == codes.press { return isPress ? .knobPress(index + 1) : nil }
            if code == codes.left { return .knobTurn(knob: index + 1, by: -1) }
            if code == codes.right { return .knobTurn(knob: index + 1, by: 1) }
        }
        return nil
    }

    private static func command(_ name: String, _ parameters: [UInt8] = []) -> [UInt8] {
        packet(Array("CRT".utf8) + [0, 0] + Array(name.utf8) + parameters)
    }

    /// The report ID, then `payload`, zero-padded to `packetSize`.
    private static func packet(_ payload: some Collection<UInt8>) -> [UInt8] {
        var bytes = [reportID]
        bytes.reserveCapacity(packetSize)
        bytes.append(contentsOf: payload)
        bytes.append(contentsOf: repeatElement(0, count: packetSize - bytes.count))
        return bytes
    }
}
