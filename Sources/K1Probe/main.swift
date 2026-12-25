// Throwaway hardware test for the K1 Pro. Removed once the app works.
import CoreText
import Foundation
import IOKit.hid
import ImageIO
import K1DeckCore
import Synchronization
import UniformTypeIdentifiers

enum Mode {
    case images(rotation: Int)
    case events
    case animate(fps: Int)
    case macMode
}

func parseMode(_ arguments: [String]) -> Mode? {
    switch (arguments.first, arguments.count) {
    case ("images", 1):
        return .images(rotation: 90)
    case ("images", 2):
        guard let rotation = Int(arguments[1]), [0, 90, 180, 270].contains(rotation) else { return nil }
        return .images(rotation: rotation)
    case ("events", 1):
        return .events
    case ("animate", 2):
        guard let fps = Int(arguments[1]), (1...120).contains(fps) else { return nil }
        return .animate(fps: fps)
    case ("macmode", 1):
        return .macMode
    default:
        return nil
    }
}

/// A 64x64 JPEG, white on black, turned `rotation` degrees clockwise after drawing.
func keyImage(rotation: Int, draw: (CGContext) -> Void) -> Data {
    let context = CGContext(
        data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(gray: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))

    context.translateBy(x: 32, y: 32)
    context.rotate(by: -CGFloat(rotation) * .pi / 180)
    context.translateBy(x: -32, y: -32)
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    draw(context)

    let jpeg = NSMutableData()
    let destination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(destination), "JPEG encoding failed")
    return jpeg as Data
}

/// `number` centred horizontally, its baseline at `baseline` (y grows upwards).
func drawNumber(_ number: Int, baseline: CGFloat, in context: CGContext) {
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, 28, nil),
        NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: "\(number)", attributes: attributes))
    let width = CTLineGetTypographicBounds(line, nil, nil, nil)
    context.textPosition = CGPoint(x: 32 - width / 2, y: baseline)
    CTLineDraw(line, context)
}

/// Keys 0...5 as the numbers 1...6, each under an arrow pointing up.
func numberedFrames(rotation: Int) -> [Int: Data] {
    Dictionary(uniqueKeysWithValues: (0..<6).map { key in
        (key, keyImage(rotation: rotation) { context in
            context.addLines(between: [CGPoint(x: 32, y: 60), CGPoint(x: 18, y: 42), CGPoint(x: 46, y: 42)])
            context.fillPath()
            context.fill(CGRect(x: 28, y: 32, width: 8, height: 10))
            drawNumber(key + 1, baseline: 7, in: context)
        })
    })
}

/// One loop of a dot circling each key's number, to be played one entry per tick.
func movingFrames() -> [[Int: Data]] {
    let steps = 30
    return (0..<steps).map { step in
        Dictionary(uniqueKeysWithValues: (0..<6).map { key in
            (key, keyImage(rotation: 90) { context in
                let angle = -2 * CGFloat.pi * CGFloat(step + key * 5) / CGFloat(steps)
                context.fillEllipse(in: CGRect(x: 32 + 22 * cos(angle) - 7, y: 32 + 22 * sin(angle) - 7, width: 14, height: 14))
                drawNumber(key + 1, baseline: 22, in: context)
            })
        })
    }
}

/// User and system CPU time of this process so far, in seconds.
func cpuSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
    return seconds(usage.ru_utime) + seconds(usage.ru_stime)
}

/// Sends the moving frames at `fps` for 30 seconds, prints what that cost, then quits.
@MainActor func animate(_ frames: [[Int: Data]], fps: Int, on keyboard: K1Keyboard) {
    let duration = 30.0
    let startTime = DispatchTime.now()
    let startCPU = cpuSeconds()
    var tick = 0

    let timer = DispatchSource.makeTimerSource(queue: .main)
    timer.schedule(deadline: startTime, repeating: 1 / Double(fps), leeway: .milliseconds(1))
    timer.setEventHandler {
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - startTime.uptimeNanoseconds) / 1e9
        guard elapsed < duration else {
            let cpu = cpuSeconds() - startCPU
            print("\(tick) frame sets in \(String(format: "%.1f", elapsed)) s at \(fps) fps requested")
            print(String(format: "CPU time %.3f s, average %.2f%%", cpu, cpu / elapsed * 100))
            keyboard.stop()
            exit(0)
        }
        keyboard.send(frames: frames[tick % frames.count])
        tick += 1
    }
    timer.activate()
    runningTimer = timer
}

var runningTimer: DispatchSourceTimer?

guard let mode = parseMode(Array(CommandLine.arguments.dropFirst())) else {
    print("usage: K1Probe images [0|90|180|270] | events | animate <fps 1-120> | macmode")
    exit(2)
}

setlinebuf(stdout)

let keyboard = K1Keyboard()
let onConnect: @Sendable () -> Void

switch mode {
case .images(let rotation):
    let frames = numberedFrames(rotation: rotation)
    print("Images turned \(rotation) degrees clockwise.")
    onConnect = {
        keyboard.setBrightness(25)
        keyboard.send(frames: frames)
    }
case .events:
    keyboard.onRawReport = { report in
        guard report.count > 11, report[1...3].elementsEqual("ACK".utf8) else {
            print("raw: \(report.count) byte report without ACK")
            return
        }
        print(String(format: "raw: code 0x%02X state %d", report[10], report[11]))
    }
    onConnect = {}
case .animate(let fps):
    let frames = movingFrames()
    let hasStarted = Mutex(false)
    onConnect = {
        keyboard.setBrightness(25)
        // Only the first connection starts the 30 seconds.
        let isFirst = hasStarted.withLock { started in
            defer { started = true }
            return !started
        }
        guard isFirst else { return }
        DispatchQueue.main.async { animate(frames, fps: fps, on: keyboard) }
    }
case .macMode:
    onConnect = {
        DispatchQueue.main.async {
            keyboard.sendMacMode()
            keyboard.stop()
            print("Mac-mode command sent.")
            exit(0)
        }
    }
}

signal(SIGINT, SIG_IGN)
let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
interrupt.setEventHandler {
    keyboard.stop()
    exit(0)
}
interrupt.activate()

let access = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
let accessName = access == kIOHIDAccessTypeGranted ? "granted" : access == kIOHIDAccessTypeDenied ? "denied" : "not decided"
print("Input Monitoring before start: \(accessName). Ctrl-C quits.")

keyboard.start(
    onState: { state in
        print("state: \(state)")
        if state == .connected { onConnect() }
    },
    onEvent: { event in
        if case .events = mode { print("event: \(event)") }
    })

dispatchMain()
