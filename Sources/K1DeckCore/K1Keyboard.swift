import Foundation
import IOKit.hid
import Synchronization

public enum DeviceState: Equatable, Sendable {
    case notConnected, connected, needsInputMonitoring
    case failed(String)
}

/// The keyboard as the rest of the app uses it.
public protocol DeckDevice: AnyObject, Sendable {
    /// Connects now and after every replug, until `stop()`. Calling it again starts over.
    /// Both handlers run on the device's own queue and must not wait for another thread.
    func start(onState: @escaping @Sendable (DeviceState) -> Void, onEvent: @escaping @Sendable (DeviceEvent) -> Void)
    /// Releases the keyboard and returns when done. Safe to call at any time.
    func stop()
    /// Shows a JPEG on each given key (0...5). A newer frame for a key replaces an unsent one.
    func send(frames: [Int: Data])
    func setBrightness(_ percent: Int)
}

/// JPEG frames not yet written, at most one per key.
struct PendingFrames {
    private var frames: [Int: Data] = [:]

    /// True when this filled an empty set, so a write has to be scheduled.
    mutating func replace(_ newer: [Int: Data]) -> Bool {
        let wasEmpty = frames.isEmpty
        frames.merge(newer) { _, new in new }
        return wasEmpty && !frames.isEmpty
    }

    mutating func takeAll() -> [Int: Data] {
        defer { frames = [:] }
        return frames
    }
}

/// The MiraBox K1 Pro over HID. All device I/O happens on one serial queue.
///
/// Unchecked: the `var`s are only touched on `queue`, everything else is immutable or behind a `Mutex`.
public final class K1Keyboard: DeckDevice, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.k1deck.keyboard")
    private let queueMarker = DispatchSpecificKey<Bool>()
    private let pendingFrames = Mutex(PendingFrames())
    private let stopCount = Mutex(0)
    private let rawReportHandler = Mutex<(@Sendable ([UInt8]) -> Void)?>(nil)
    private var session: Session?
    /// Of the last closed session, finished once its HID manager has cancelled. Only touched on `queue`.
    private var lastCancellation: DispatchGroup?

    /// Every input report with ID 4, undecoded. Temporary: goes away with K1Probe.
    public var onRawReport: (@Sendable ([UInt8]) -> Void)? {
        get { rawReportHandler.withLock { $0 } }
        set { rawReportHandler.withLock { $0 = newValue } }
    }

    public init() {
        queue.setSpecific(key: queueMarker, value: true)
    }

    public func start(
        onState: @escaping @Sendable (DeviceState) -> Void,
        onEvent: @escaping @Sendable (DeviceEvent) -> Void
    ) {
        let stopsBefore = stopCount.withLock { $0 }
        queue.async {
            // A stop() made from a handler runs ahead of this block and must still win.
            guard self.stopCount.withLock({ $0 }) == stopsBefore else { return }
            self.closeSession()
            let session = Session(keyboard: self, onState: onState, onEvent: onEvent)
            self.session = session
            session.open()
        }
    }

    public func stop() {
        stopCount.withLock { $0 += 1 }
        if DispatchQueue.getSpecific(key: queueMarker) == true {
            // Called from a handler. Waiting here would deadlock: cancellation finishes on this queue.
            closeSession()
        } else {
            let cancellation = queue.sync {
                closeSession()
                return lastCancellation
            }
            cancellation?.wait()
        }
    }

    public func send(frames: [Int: Data]) {
        guard pendingFrames.withLock({ $0.replace(frames) }) else { return }
        queue.async { self.writePendingFrames() }
    }

    public func setBrightness(_ percent: Int) {
        queue.async { self.session?.write([K1Protocol.brightness(percent)]) }
    }

    /// Puts the keyboard in its Mac key layout. Temporary: goes away with K1Probe.
    public func sendMacMode() {
        queue.async { self.session?.write([K1Protocol.macMode()]) }
    }

    private func writePendingFrames() {
        let frames = pendingFrames.withLock { $0.takeAll() }
        guard !frames.isEmpty else { return }
        session?.write(frames: frames)
    }

    private func closeSession() {
        _ = pendingFrames.withLock { $0.takeAll() }
        guard let session else { return }
        session.close()
        lastCancellation = session.cancellation
        self.session = nil
    }

    /// One `start()`: a HID manager and the keyboard it has found. Confined to `queue`.
    ///
    /// The keyboard and its session retain each other until `close()`.
    private final class Session {
        /// Asks for Input Monitoring once per process, on first use.
        private static let accessRequest: Bool = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)

        private let keyboard: K1Keyboard
        private let onState: @Sendable (DeviceState) -> Void
        private let onEvent: @Sendable (DeviceEvent) -> Void
        private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        private let keepAliveTimer: DispatchSourceTimer
        let cancellation = DispatchGroup()
        private var device: IOHIDDevice?
        private var state: DeviceState?
        private var isClosed = false

        init(
            keyboard: K1Keyboard,
            onState: @escaping @Sendable (DeviceState) -> Void,
            onEvent: @escaping @Sendable (DeviceEvent) -> Void
        ) {
            self.keyboard = keyboard
            self.onState = onState
            self.onEvent = onEvent
            keepAliveTimer = DispatchSource.makeTimerSource(queue: keyboard.queue)
        }

        func open() {
            var hasAccess = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
            if !hasAccess {
                hasAccess = Self.accessRequest
            }

            // The usage keys match any collection on an interface, not only its primary one.
            let matching: [String: Int] = [
                kIOHIDVendorIDKey: K1Protocol.vendorID,
                kIOHIDProductIDKey: K1Protocol.productID,
                kIOHIDDeviceUsagePageKey: K1Protocol.usagePage,
                kIOHIDDeviceUsageKey: K1Protocol.usage,
            ]
            IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)

            // Keeps this session alive for the C callbacks until the manager has cancelled.
            let retained = Unmanaged.passRetained(self)
            let context = retained.toOpaque()
            IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
                Session.from(context)?.found(device)
            }, context)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
                Session.from(context)?.removed(device)
            }, context)
            IOHIDManagerRegisterInputReportCallback(manager, { context, result, _, _, reportID, report, length in
                // The interface also carries typing. Nothing but the vendor report may be looked at.
                guard reportID == UInt32(K1Protocol.reportID), result == kIOReturnSuccess else { return }
                Session.from(context)?.received(UnsafeBufferPointer(start: report, count: length))
            }, context)

            IOHIDManagerSetDispatchQueue(manager, keyboard.queue)
            let cancellation = cancellation
            cancellation.enter()
            nonisolated(unsafe) let releaseOnCancel = retained
            IOHIDManagerSetCancelHandler(manager) {
                releaseOnCancel.release()
                cancellation.leave()
            }
            // Before opening, which may already find the keyboard and report `.connected`.
            report(hasAccess ? .notConnected : .needsInputMonitoring)

            // Before activating: opening adds report callbacks, which IOKit forbids on an active device.
            // Without seizing, so typing goes on as usual.
            let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            IOHIDManagerActivate(manager)

            keepAliveTimer.schedule(deadline: .now() + 10, repeating: 10)
            keepAliveTimer.setEventHandler { [keyboard] in keyboard.session?.sendKeepAlive() }
            keepAliveTimer.activate()

            if result != kIOReturnSuccess {
                report(Self.openFailure(result))
            }
        }

        func close() {
            isClosed = true
            if device != nil {
                write([K1Protocol.release()])
                device = nil
            }
            keepAliveTimer.cancel()
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            IOHIDManagerCancel(manager)
        }

        func write(frames: [Int: Data]) {
            for (key, jpeg) in frames.sorted(by: { $0.key < $1.key }) {
                guard write(K1Protocol.image(jpeg, key: key)) else { return }
            }
            write([K1Protocol.apply()])
        }

        /// False if there is no keyboard or a packet could not be sent.
        @discardableResult
        func write(_ packets: [[UInt8]]) -> Bool {
            guard let device else { return false }
            for packet in packets {
                let result = IOHIDDeviceSetReport(
                    device, kIOHIDReportTypeOutput, CFIndex(K1Protocol.reportID), packet, packet.count)
                guard result == kIOReturnSuccess else {
                    let isGone = [kIOReturnNoDevice, kIOReturnNotAttached, kIOReturnOffline].contains(result)
                    report(isGone ? .notConnected : .failed("Could not write to the keyboard (\(Self.hex(result)))"))
                    return false
                }
            }
            return true
        }

        /// Also the way back to `.connected` after a failed write.
        private func sendKeepAlive() {
            if write([K1Protocol.keepAlive()]) {
                report(.connected)
            }
        }

        private func found(_ found: IOHIDDevice) {
            guard !isClosed, device == nil else { return }

            let outputSize = IOHIDDeviceGetProperty(found, kIOHIDMaxOutputReportSizeKey as CFString) as? Int
            guard outputSize == K1Protocol.packetSize else {
                report(.failed("Unexpected keyboard interface (output report size \(outputSize ?? 0))"))
                return
            }
            // Already open through the manager when that worked. This tells why when it did not.
            let result = IOHIDDeviceOpen(found, IOOptionBits(kIOHIDOptionsTypeNone))
            guard result == kIOReturnSuccess else {
                report(Self.openFailure(result))
                return
            }

            device = found
            if write([K1Protocol.wake(), K1Protocol.clearAll(), K1Protocol.apply()]) {
                report(.connected)
            }
        }

        private func removed(_ removed: IOHIDDevice) {
            guard !isClosed, let device, CFEqual(device, removed) else { return }
            self.device = nil
            report(.notConnected)
        }

        private func received(_ buffer: UnsafeBufferPointer<UInt8>) {
            guard !isClosed, device != nil else { return }
            let bytes = Array(buffer)
            keyboard.onRawReport?(bytes)
            // The raw handler may have called stop().
            guard !isClosed, let event = K1Protocol.decode(bytes) else { return }
            onEvent(event)
        }

        private func report(_ newState: DeviceState) {
            guard !isClosed, newState != state else { return }
            state = newState
            onState(newState)
        }

        private static func from(_ context: UnsafeMutableRawPointer?) -> Session? {
            context.map { Unmanaged<Session>.fromOpaque($0).takeUnretainedValue() }
        }

        private static func openFailure(_ result: IOReturn) -> DeviceState {
            result == kIOReturnNotPermitted
                ? .needsInputMonitoring
                : .failed("Could not open the keyboard (\(hex(result)))")
        }

        private static func hex(_ result: IOReturn) -> String {
            String(format: "0x%08X", UInt32(bitPattern: result))
        }
    }
}
