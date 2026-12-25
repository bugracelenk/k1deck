import AppKit
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

/// What a key's picture is made from.
public enum IconSource: Hashable, Sendable {
    case blank
    case app(path: String)
    case symbol(String)
    case text(String)
    case image(URL)

    /// Stands in for a picture that cannot be rendered. Not the filled symbol, which loses its mark in one color.
    public static let warning = IconSource.symbol("exclamationmark.triangle")
}

/// A key's picture as the keyboard takes it. One frame is a still image.
public struct FrameSet: Codable, Equatable, Sendable {
    /// JPEGs.
    public var frames: [Data]
    /// Seconds that each frame stays on the key.
    public var delays: [Double]

    public init(frames: [Data], delays: [Double]) {
        self.frames = frames
        self.delays = delays
    }
}

public enum IconError: Error {
    case unreadable
    case tooManyFrames
}

/// Turns icon sources into the keyboard's frames and keeps them on disk. Works off the main actor.
public struct FrameRenderer: Sendable {
    /// Draws an upright picture into a square of the given side.
    private typealias Drawing = (CGContext, CGFloat) -> Void

    /// Part of every cache key. Raise it when the same source would now give other frames.
    private static let formatVersion = 2
    private static let keySide = 64
    private static let stillSide = 128
    /// A frame must fit in two data packets of 1023 bytes.
    private static let maxFrameBytes = 2 * 1023
    private static let maxGIFFrames = 2000

    private let cache: URL
    private let rotation: Int
    private let maxFPS: Double

    /// `rotation` is how far the keyboard's frames are turned, in degrees clockwise.
    public init(cache: URL, rotation: Int = 90, maxFPS: Double = 30) {
        self.cache = cache
        self.rotation = rotation
        self.maxFPS = maxFPS
    }

    /// The frames for the keyboard, from the cache if the source has not changed.
    public func frames(for source: IconSource) throws -> FrameSet {
        let file = try cacheFile(for: source)
        if let set = Self.read(cacheFile: file) { return set }
        let set = try render(source)
        write(set, to: file)
        return set
    }

    /// The first frame, upright and 128x128, for the panel.
    public func still(for source: IconSource) throws -> CGImage {
        Self.image(side: Self.stillSide, rotation: 0, try drawing(for: source))
    }

    /// Picks the frames to show at no more than `maxFPS`; `keep` indexes `delays`. Delays that are all
    /// long enough come back as they are. Otherwise each frame's start, and the loop's end, move to the
    /// nearest point of a grid of 1/`maxFPS` steps. Of frames on the same point the last is kept, as it stays on screen.
    /// The returned delays are then whole steps, and their total can be half a step off the original.
    public static func thin(delays: [Double], maxFPS: Double) -> (keep: [Int], delays: [Double]) {
        // The slack is for a delay that is a rounding error short.
        guard delays.contains(where: { $0 < 1 / maxFPS - 1e-9 }) else { return (Array(delays.indices), delays) }

        var keep: [Int] = []
        /// The grid step at which each kept frame starts.
        var starts: [Double] = []
        var time = 0.0
        for (index, delay) in delays.enumerated() {
            // To the nearest step: GIF delays come in hundredths, so those of 30 fps vary around 1/30.
            let start = (time * maxFPS).rounded()
            time += delay
            if start == starts.last {
                keep[keep.count - 1] = index
            } else {
                keep.append(index)
                starts.append(start)
            }
        }
        let end = max(1, (time * maxFPS).rounded())
        while let last = starts.last, last >= end {
            keep.removeLast()
            starts.removeLast()
        }
        let ends = starts.dropFirst() + [end]
        return (keep, zip(starts, ends).map { ($1 - $0) / maxFPS })
    }

    // MARK: - Cache

    private func cacheFile(for source: IconSource) throws -> URL {
        let content = switch source {
        case .blank: "blank"
        case .app(let path): "app\0\(path)\0\(try Self.fileStamp(path))"
        case .symbol(let name): "symbol\0\(name)"
        case .text(let text): "text\0\(text)"
        case .image(let file): "image\0\(file.path)\0\(try Self.fileStamp(file.path))"
        }
        let key = "\(Self.formatVersion)\0\(rotation)\0\(maxFPS)\0\(content)"
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return cache.appending(path: hash + ".plist")
    }

    /// The size and modification date of the file or bundle at `path`, following links.
    private static func fileStamp(_ path: String) throws -> String {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: resolved(path)),
              let size = attributes[.size],
              let date = attributes[.modificationDate] as? Date else { throw IconError.unreadable }
        return "\(size) \(date.timeIntervalSinceReferenceDate)"
    }

    private static func resolved(_ path: String) -> String {
        URL(filePath: path).resolvingSymlinksInPath().path
    }

    /// Nil if the file is absent or damaged.
    private static func read(cacheFile: URL) -> FrameSet? {
        guard let data = try? Data(contentsOf: cacheFile),
              let set = try? PropertyListDecoder().decode(FrameSet.self, from: data),
              !set.frames.isEmpty, set.frames.count == set.delays.count else { return nil }
        return set
    }

    /// Failures are ignored: the frames are then rendered again next time.
    private func write(_ set: FrameSet, to file: URL) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try? encoder.encode(set).write(to: file, options: .atomic)
    }

    // MARK: - Rendering

    private func render(_ source: IconSource) throws -> FrameSet {
        if case .image(let file) = source {
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                  let image = CGImageSourceCreateWithData(data as CFData, nil) else { throw IconError.unreadable }
            if CGImageSourceGetType(image) as String? == UTType.gif.identifier {
                return try animation(image, data: data)
            }
        }
        return FrameSet(frames: [jpeg(try drawing(for: source))], delays: [0])
    }

    /// Decodes and encodes one kept frame at a time, so memory does not grow with the GIF.
    private func animation(_ gif: CGImageSource, data: Data) throws -> FrameSet {
        let count = CGImageSourceGetCount(gif)
        guard count <= Self.maxGIFFrames else { throw IconError.tooManyFrames }
        guard count > 0, CGImageSourceGetStatus(gif) == .statusComplete, Self.endsCleanly(data) else {
            throw IconError.unreadable
        }
        let (keep, delays) = Self.thin(delays: (0..<count).map { Self.delay(of: gif, at: $0) }, maxFPS: maxFPS)
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        let frames = try keep.map { index in
            try autoreleasepool {
                // Composed with the frames before it, whether or not those are kept.
                guard let image = CGImageSourceCreateImageAtIndex(gif, index, options) else {
                    throw IconError.unreadable
                }
                return jpeg(Self.filling(image))
            }
        }
        return FrameSet(frames: frames, delays: delays)
    }

    private static func delay(of gif: CGImageSource, at index: Int) -> Double {
        let properties = CGImageSourceCopyPropertiesAtIndex(gif, index, nil) as? [CFString: Any]
        let values = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let delay = values?[kCGImagePropertyGIFUnclampedDelayTime] as? Double
            ?? values?[kCGImagePropertyGIFDelayTime] as? Double ?? 0
        // As browsers do with delays too short to be meant.
        return delay <= 0.01 ? 0.1 : delay
    }

    /// Whether the GIF reaches its end marker, or else stops between two blocks with a frame before,
    /// as when only the marker is left out. ImageIO calls a GIF that is cut off inside a block complete
    /// and silently leaves out what is missing.
    private static func endsCleanly(_ gif: Data) -> Bool {
        gif.withUnsafeBytes { bytes in
            func colorTableSize(_ flags: UInt8) -> Int {
                flags & 0x80 == 0 ? 0 : 3 << (Int(flags & 0x07) + 1)
            }
            // The header and screen descriptor take 13 bytes.
            guard bytes.count > 13 else { return false }
            var offset = 13 + colorTableSize(bytes[10])
            // A chain of blocks, each led by its length, ends with an empty one. False if the data ends first.
            func skipBlocks() -> Bool {
                while offset < bytes.count {
                    let length = Int(bytes[offset])
                    offset += 1 + length
                    if length == 0 { return true }
                }
                return false
            }
            var hasFrame = false
            while offset < bytes.count {
                switch bytes[offset] {
                case 0x3B:
                    return true
                case 0x21:  // An extension and its label.
                    offset += 2
                    guard skipBlocks() else { return false }
                case 0x2C:  // A frame: 10 bytes of descriptor, a color table, the LZW code size.
                    guard offset + 9 < bytes.count else { return false }
                    offset += 11 + colorTableSize(bytes[offset + 9])
                    guard skipBlocks() else { return false }
                    hasFrame = true
                case 0x00:  // Padding that some encoders leave between blocks.
                    offset += 1
                default:
                    return false
                }
            }
            return hasFrame
        }
    }

    /// The picture of `source`; of a GIF, its first frame.
    private func drawing(for source: IconSource) throws -> Drawing {
        switch source {
        case .blank:
            return { _, _ in }
        case .app(let path):
            // A missing path would give a generic icon.
            guard FileManager.default.fileExists(atPath: path) else { throw IconError.unreadable }
            // A link, as `/Applications/Safari.app` is, would get an alias arrow.
            let icon = NSWorkspace.shared.icon(forFile: Self.resolved(path))
            return { context, side in
                Self.draw(icon, in: CGRect(x: 0, y: 0, width: side, height: side), of: context)
            }
        case .symbol(let name):
            let style = NSImage.SymbolConfiguration(pointSize: 64, weight: .medium)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
            guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(style) else { throw IconError.unreadable }
            return { context, side in
                let box = side * 0.6
                let scale = box / max(symbol.size.width, symbol.size.height)
                let size = CGSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
                let origin = CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2)
                Self.draw(symbol, in: CGRect(origin: origin, size: size), of: context)
            }
        case .text(let text):
            return { context, side in Self.draw(text, side: side, of: context) }
        case .image(let file):
            return Self.filling(try Self.uprightImage(file))
        }
    }

    /// The image with its EXIF orientation applied, no larger than a 128x128 crop of it needs.
    private static func uprightImage(_ file: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { throw IconError.unreadable }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double,
              width > 0, height > 0 else { throw IconError.unreadable }
        let longSide = (Double(stillSide) * max(width, height) / min(width, height)).rounded(.up)
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(longSide),
        ] as [CFString: Any] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options) else {
            throw IconError.unreadable
        }
        return image
    }

    /// `image` covering the whole square, centered, with what sticks out cut off.
    private static func filling(_ image: CGImage) -> Drawing {
        { context, side in
            let scale = side / CGFloat(min(image.width, image.height))
            let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(
                x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
    }

    private static func draw(_ image: NSImage, in rect: CGRect, of context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: rect)
    }

    /// One centered line in white, made smaller if it is too wide.
    private static func draw(_ text: String, side: CGFloat, of context: CGContext) {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String):
                CTFontCreateWithName("Helvetica-Bold" as CFString, side * 0.34, nil),
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        let scale = min(1, side * 0.875 / width)
        context.translateBy(x: side / 2, y: side / 2)
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.textPosition = CGPoint(x: -width / 2, y: (descent - ascent) / 2)
        CTLineDraw(line, context)
    }

    /// A square on black, turned `rotation` degrees clockwise.
    private static func image(side: Int, rotation: Int, _ drawing: Drawing) -> CGImage {
        let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let side = CGFloat(side)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.translateBy(x: side / 2, y: side / 2)
        context.rotate(by: -CGFloat(rotation) * .pi / 180)
        context.translateBy(x: -side / 2, y: -side / 2)
        drawing(context, side)
        return context.makeImage()!
    }

    /// A JPEG for the keyboard, in the best quality that is small enough, else in the lowest.
    private func jpeg(_ drawing: Drawing) -> Data {
        let image = Self.image(side: Self.keySide, rotation: rotation, drawing)
        var encoded = Data()
        for quality in [0.8, 0.65, 0.5, 0.35, 0.2] {
            let data = NSMutableData()
            let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
            let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
            CGImageDestinationAddImage(destination, image, options)
            precondition(CGImageDestinationFinalize(destination), "JPEG encoding failed")
            encoded = data as Data
            if encoded.count <= Self.maxFrameBytes { break }
        }
        return encoded
    }
}

extension KeyConfig {
    /// The chosen icon, else one that shows the action.
    public func iconSource(store: ConfigStore) -> IconSource {
        if let iconFile { return .image(store.iconURL(iconFile)) }
        return switch action {
        case .none: .blank
        case .openApp(let path): .app(path: path)
        case .media(.playPause): .symbol("playpause.fill")
        case .media(.next): .symbol("forward.fill")
        case .media(.previous): .symbol("backward.fill")
        case .media(.mute): .symbol("speaker.slash.fill")
        case .media(.volumeUp): .symbol("speaker.wave.3.fill")
        case .media(.volumeDown): .symbol("speaker.wave.1.fill")
        case .website: .symbol("globe")
        case .hotkey(let hotkey): .text(hotkey.label)
        }
    }
}
