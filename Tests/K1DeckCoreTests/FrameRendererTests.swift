import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import K1DeckCore

/// Runs `body` with an empty folder for source files and a cache folder that does not exist yet.
private func withFolders(_ body: (_ files: URL, _ cache: URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "K1DeckTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let files = root.appending(path: "files")
    try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
    try body(files, root.appending(path: "cache"))
}

private func cacheFiles(in cache: URL) throws -> [URL] {
    try FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil)
}

// MARK: - Making source images

private let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
private let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
private let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
private let green = CGColor(red: 0, green: 1, blue: 0, alpha: 1)
private let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)

/// A transparent image with the given rectangles filled, their origins at the top left.
private func picture(width: Int, height: Int, _ fills: [(CGColor, CGRect)]) -> CGImage {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for (color, rect) in fills {
        context.setFillColor(color)
        context.fill(CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height))
    }
    return context.makeImage()!
}

private func write(_ image: CGImage, to file: URL, type: UTType = .png, properties: [CFString: Any] = [:]) throws {
    let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
}

/// A white top left quarter on black.
private func markedCorner() -> CGImage {
    picture(width: 128, height: 128, [
        (black, CGRect(x: 0, y: 0, width: 128, height: 128)), (white, CGRect(x: 0, y: 0, width: 64, height: 64)),
    ])
}

private func noise(width: Int, height: Int) -> CGImage {
    var state: UInt64 = 1
    let bytes = (0..<width * height * 4).map { _ in
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return UInt8(truncatingIfNeeded: state >> 33)
    }
    return CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
        provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false,
        intent: .defaultIntent)!
}

/// One frame of a GIF made by `gif(_:)`: a rectangle of one color on the canvas.
private struct GIFFrame {
    /// Index into the color table: black, red, green, blue.
    var color: UInt8
    /// In hundredths of a second.
    var delay: Int
    var x = 0, y = 0, width = 8, height = 8
    /// 1 leaves the frame in place, 2 clears its rectangle, 3 restores what was there before.
    var disposal = 1
    /// Leaves the left half of the rectangle transparent.
    var leftHalfIsTransparent = false
}

/// A GIF on an 8x8 canvas, written by hand so that tests control delays, disposal and transparency.
private func gif(_ frames: [GIFFrame]) -> Data {
    func word(_ value: Int) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF)] }

    var bytes = Array("GIF89a".utf8) + word(8) + word(8) + [0x91, 0, 0]
    bytes += [0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255]
    for frame in frames {
        let transparent: UInt8 = 0
        let flags = UInt8(frame.disposal << 2) | (frame.leftHalfIsTransparent ? 1 : 0)
        bytes += [0x21, 0xF9, 4, flags] + word(frame.delay) + [transparent, 0]
        bytes += [0x2C] + word(frame.x) + word(frame.y) + word(frame.width) + word(frame.height) + [0]

        // LZW without compression: 3 bit codes, with a clear code (4) often enough that they never grow.
        var codes: [UInt32] = []
        for pixel in 0..<frame.width * frame.height {
            if pixel % 2 == 0 { codes.append(4) }
            let isTransparent = frame.leftHalfIsTransparent && pixel % frame.width < frame.width / 2
            codes.append(UInt32(isTransparent ? transparent : frame.color))
        }
        codes.append(5)
        var packed: [UInt8] = []
        var buffer: UInt32 = 0
        var bits = 0
        for code in codes {
            buffer |= code << bits
            bits += 3
            while bits >= 8 {
                packed.append(UInt8(buffer & 0xFF))
                buffer >>= 8
                bits -= 8
            }
        }
        if bits > 0 { packed.append(UInt8(buffer)) }

        bytes.append(2)
        for offset in stride(from: 0, to: packed.count, by: 255) {
            let block = packed[offset..<min(offset + 255, packed.count)]
            bytes.append(UInt8(block.count))
            bytes += block
        }
        bytes.append(0)
    }
    bytes.append(0x3B)
    return Data(bytes)
}

private func writeGIF(_ frames: [GIFFrame], in directory: URL, name: String = "a.gif") throws -> URL {
    let file = directory.appending(path: name)
    try gif(frames).write(to: file)
    return file
}

// MARK: - Reading results

private struct Pixel: CustomStringConvertible {
    let red, green, blue: Int

    var description: String { "(\(red), \(green), \(blue))" }
    // JPEG is lossy, so colors are only close.
    var isBlack: Bool { red < 60 && green < 60 && blue < 60 }
    var isWhite: Bool { red > 195 && green > 195 && blue > 195 }
    var isRed: Bool { red > 180 && green < 80 && blue < 80 }
    var isGreen: Bool { red < 80 && green > 180 && blue < 80 }
    var isBlue: Bool { red < 80 && green < 80 && blue > 180 }
}

/// An image as pixels, (0, 0) at the top left.
private struct Bitmap {
    let width, height: Int
    private let bytes: [UInt8]

    init(_ image: CGImage) {
        width = image.width
        height = image.height
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        bytes = Array(UnsafeRawBufferPointer(start: context.data!, count: width * height * 4))
    }

    subscript(x: Int, y: Int) -> Pixel {
        let offset = (y * width + x) * 4
        return Pixel(red: Int(bytes[offset]), green: Int(bytes[offset + 1]), blue: Int(bytes[offset + 2]))
    }

    /// Top left, top right, bottom left, bottom right.
    var corners: [Pixel] {
        let (left, top, right, bottom) = (width / 4, height / 4, width * 3 / 4, height * 3 / 4)
        return [self[left, top], self[right, top], self[left, bottom], self[right, bottom]]
    }

    func contains(where matches: (Pixel) -> Bool, columns: Range<Int>? = nil) -> Bool {
        (columns ?? 0..<width).contains { x in (0..<height).contains { y in matches(self[x, y]) } }
    }
}

/// A frame as the keyboard gets it, which must be a 64x64 JPEG.
private func decode(_ jpeg: Data) throws -> Bitmap {
    let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
    #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    #expect(image.width == 64 && image.height == 64)
    return Bitmap(image)
}

private func firstFrame(_ set: FrameSet) throws -> Bitmap {
    try decode(try #require(set.frames.first))
}

// MARK: - Images

@Test func imageBecomesOneSmallJPEG() throws {
    try withFolders { files, cache in
        let file = files.appending(path: "a.png")
        try write(picture(width: 200, height: 200, [(red, CGRect(x: 0, y: 0, width: 200, height: 200))]), to: file)

        let set = try FrameRenderer(cache: cache).frames(for: .image(file))

        #expect(set.frames.count == 1)
        #expect(set.delays.count == 1)
        #expect(set.frames[0].count <= 2046)
        #expect(try firstFrame(set).corners.allSatisfy { $0.isRed })
    }
}

@Test func blankIsPlainBlack() throws {
    try withFolders { _, cache in
        let set = try FrameRenderer(cache: cache).frames(for: .blank)
        #expect(set.frames.count == 1)
        let bitmap = try firstFrame(set)
        #expect(!bitmap.contains(where: { !$0.isBlack }))
    }
}

@Test func wideImageIsCenterCropped() throws {
    try withFolders { files, cache in
        let file = files.appending(path: "wide.png")
        try write(picture(width: 300, height: 100, [
            (red, CGRect(x: 0, y: 0, width: 100, height: 100)),
            (green, CGRect(x: 100, y: 0, width: 100, height: 100)),
            (blue, CGRect(x: 200, y: 0, width: 100, height: 100)),
        ]), to: file)

        let bitmap = try firstFrame(FrameRenderer(cache: cache).frames(for: .image(file)))

        for x in [3, 32, 60] {
            #expect(bitmap[x, 32].isGreen, "x \(x): \(bitmap[x, 32])")
            #expect(bitmap[x, 3].isGreen, "x \(x): \(bitmap[x, 3])")
        }
    }
}

/// The corner is an index into `Bitmap.corners`. Degrees are clockwise, so the top left moves to the top right.
@Test(arguments: [(0, 0), (90, 1), (180, 3), (270, 2)])
func markedCornerLandsWhereTheRotationPutsIt(rotation: Int, corner: Int) throws {
    try withFolders { files, cache in
        let file = files.appending(path: "corner.png")
        try write(markedCorner(), to: file)

        let renderer = FrameRenderer(cache: cache, rotation: rotation)
        let corners = try firstFrame(renderer.frames(for: .image(file))).corners

        #expect(corners.map(\.isWhite) == (0..<4).map { $0 == corner }, "\(corners)")
    }
}

@Test func stillIsUprightAndLarge() throws {
    try withFolders { files, cache in
        let file = files.appending(path: "corner.png")
        try write(markedCorner(), to: file)

        let image = try FrameRenderer(cache: cache, rotation: 90).still(for: .image(file))

        #expect(image.width == 128 && image.height == 128)
        #expect(Bitmap(image).corners.map(\.isWhite) == [true, false, false, false])
    }
}

@Test func exifOrientationIsApplied() throws {
    try withFolders { files, cache in
        // Orientation 6: the stored picture is shown turned 90 degrees clockwise.
        let file = files.appending(path: "photo.jpg")
        try write(markedCorner(), to: file, type: .jpeg, properties: [kCGImagePropertyOrientation: 6])

        let image = try FrameRenderer(cache: cache).still(for: .image(file))

        #expect(Bitmap(image).corners.map(\.isWhite) == [false, true, false, false])
    }
}

@Test func transparencyIsDrawnOnBlack() throws {
    try withFolders { files, cache in
        let file = files.appending(path: "dot.png")
        try write(picture(width: 100, height: 100, [(white, CGRect(x: 40, y: 40, width: 20, height: 20))]), to: file)

        let bitmap = try firstFrame(FrameRenderer(cache: cache).frames(for: .image(file)))

        #expect(bitmap.corners.allSatisfy { $0.isBlack })
        #expect(bitmap[32, 32].isWhite)
    }
}

@Test func noisyPhotoFitsInTwoPackets() throws {
    try withFolders { files, cache in
        let file = files.appending(path: "noise.png")
        try write(noise(width: 640, height: 480), to: file)

        let set = try FrameRenderer(cache: cache).frames(for: .image(file))

        #expect(set.frames[0].count <= 2046, "\(set.frames[0].count) bytes")
        _ = try firstFrame(set)
    }
}

@Test func unreadableSourcesThrow() throws {
    try withFolders { files, cache in
        let text = files.appending(path: "text.gif")
        try Data("not an image".utf8).write(to: text)
        let renderer = FrameRenderer(cache: cache)

        let sources: [IconSource] = [
            .image(text), .image(files.appending(path: "missing.png")),
            .app(path: files.appending(path: "Missing.app").path), .symbol("no.such.symbol"),
        ]
        for source in sources {
            #expect(throws: IconError.unreadable, "\(source)") { try renderer.frames(for: source) }
            #expect(throws: IconError.unreadable, "\(source)") { try renderer.still(for: source) }
        }
    }
}

// MARK: - GIFs

@Test func gifKeepsItsFramesAndDelays() throws {
    try withFolders { files, cache in
        let file = try writeGIF(
            [GIFFrame(color: 1, delay: 10), GIFFrame(color: 2, delay: 20), GIFFrame(color: 3, delay: 30)], in: files)

        let set = try FrameRenderer(cache: cache).frames(for: .image(file))

        #expect(set.delays == [0.1, 0.2, 0.3])
        try #require(set.frames.count == 3)
        #expect(try decode(set.frames[0])[32, 32].isRed)
        #expect(try decode(set.frames[1])[32, 32].isGreen)
        #expect(try decode(set.frames[2])[32, 32].isBlue)
    }
}

@Test func delayOfAHundredthOrLessBecomesATenth() throws {
    try withFolders { files, cache in
        let file = try writeGIF(
            [GIFFrame(color: 1, delay: 0), GIFFrame(color: 2, delay: 1), GIFFrame(color: 3, delay: 2)], in: files)

        let set = try FrameRenderer(cache: cache, maxFPS: 100).frames(for: .image(file))

        #expect(set.delays == [0.1, 0.1, 0.02])
    }
}

@Test func fastGIFIsThinnedAndKeepsItsDuration() throws {
    try withFolders { files, cache in
        let frames = (0..<30).map { GIFFrame(color: UInt8(1 + $0 % 3), delay: 3) }
        let file = try writeGIF(frames, in: files)

        let set = try FrameRenderer(cache: cache).frames(for: .image(file))

        // 0.9 seconds at 30 fps.
        #expect(set.frames.count == 27)
        #expect(set.delays.count == 27)
        #expect(abs(set.delays.reduce(0, +) - 0.9) < 0.001)
    }
}

/// The middle frame is dropped at 10 fps, and must still be cleaned up after.
@Test(arguments: [(disposal: 1, showsGreen: true), (disposal: 2, showsGreen: false), (disposal: 3, showsGreen: false)])
func disposalAndTransparencyApplyAcrossDroppedFrames(disposal: Int, showsGreen: Bool) throws {
    try withFolders { files, cache in
        let file = try writeGIF([
            GIFFrame(color: 1, delay: 2),
            GIFFrame(color: 2, delay: 4, width: 4, height: 4, disposal: disposal),
            GIFFrame(color: 3, delay: 20, x: 4, y: 4, width: 4, height: 4, leftHalfIsTransparent: true),
        ], in: files)

        let set = try FrameRenderer(cache: cache, rotation: 0, maxFPS: 10).frames(for: .image(file))

        try #require(set.frames.count == 2)
        let bitmap = try decode(set.frames[1])
        let topLeft = bitmap[16, 16]
        switch disposal {
        case 1: #expect(topLeft.isGreen, "\(topLeft)")
        case 2: #expect(topLeft.isBlack, "\(topLeft)")
        default: #expect(topLeft.isRed, "\(topLeft)")
        }
        #expect(topLeft.isGreen == showsGreen)
        // Red shows through the transparent half of the last frame.
        #expect(bitmap[40, 48].isRed, "\(bitmap[40, 48])")
        #expect(bitmap[56, 48].isBlue, "\(bitmap[56, 48])")
    }
}

/// How much of the file is left: half of it; all but the end marker and the byte that ends the last
/// frame; two bytes less than that. All three cuts are inside a block.
@Test(arguments: [0.5, -2, -4] as [Double])
func truncatedGIFIsUnreadable(cut: Double) throws {
    try withFolders { files, cache in
        let whole = gif((0..<6).map { GIFFrame(color: UInt8(1 + $0 % 3), delay: 10) })
        let length = cut > 0 ? Int(Double(whole.count) * cut) : whole.count + Int(cut)
        let file = files.appending(path: "cut.gif")
        try whole.prefix(length).write(to: file)

        #expect(throws: IconError.unreadable) { try FrameRenderer(cache: cache).frames(for: .image(file)) }
    }
}

@Test func gifThatLacksOnlyItsEndMarkerIsRead() throws {
    try withFolders { files, cache in
        let whole = gif((0..<6).map { GIFFrame(color: UInt8(1 + $0 % 3), delay: 10) })
        let file = files.appending(path: "unmarked.gif")
        try whole.dropLast().write(to: file)

        #expect(try FrameRenderer(cache: cache).frames(for: .image(file)).frames.count == 6)
    }
}

@Test func moreThan2000FramesAreTooMany() throws {
    try withFolders { files, cache in
        let frame = GIFFrame(color: 1, delay: 2)
        let most = try writeGIF(Array(repeating: frame, count: 2000), in: files, name: "most.gif")
        let more = try writeGIF(Array(repeating: frame, count: 2001), in: files, name: "more.gif")
        // At 1 fps only a few dozen of the frames are decoded.
        let renderer = FrameRenderer(cache: cache, maxFPS: 1)

        #expect(try renderer.frames(for: .image(most)).frames.count == 40)
        #expect(throws: IconError.tooManyFrames) { try renderer.frames(for: .image(more)) }
    }
}

// MARK: - App icons, symbols and text

/// A bundle without an icon of its own, so it gets the system's generic one.
private func makeApp(in directory: URL) throws -> URL {
    let app = directory.appending(path: "Fake.app")
    try FileManager.default.createDirectory(
        at: app.appending(path: "Contents"), withIntermediateDirectories: true)
    return app
}

@Test func appIconFillsTheKey() throws {
    try withFolders { files, cache in
        let app = try makeApp(in: files)
        let bitmap = try firstFrame(FrameRenderer(cache: cache).frames(for: .app(path: app.path)))
        #expect(bitmap.contains(where: { !$0.isBlack }, columns: 0..<20))
        #expect(bitmap.contains(where: { !$0.isBlack }, columns: 44..<64))
    }
}

/// As `/Applications/Safari.app` is one, and the Finder draws an alias arrow on those.
@Test func linkToAnAppShowsTheAppsOwnIcon() throws {
    try withFolders { files, cache in
        let app = try makeApp(in: files)
        let link = files.appending(path: "Link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
        let renderer = FrameRenderer(cache: cache)

        #expect(try renderer.frames(for: .app(path: link.path)) == renderer.frames(for: .app(path: app.path)))
    }
}

@Test(arguments: [
    IconSource.symbol("globe"), .symbol("playpause.fill"), .text("⌘⇧K"), .text("Control Option Command Escape"),
])
func symbolsAndTextAreWhiteOnBlackWithAMargin(source: IconSource) throws {
    try withFolders { _, cache in
        let bitmap = try firstFrame(FrameRenderer(cache: cache, rotation: 0).frames(for: source))

        #expect(bitmap.contains(where: { $0.red > 90 }))
        #expect(!bitmap.contains(where: { !$0.isBlack }, columns: 0..<2))
        #expect(!bitmap.contains(where: { !$0.isBlack }, columns: 62..<64))
    }
}

// MARK: - Cache

private func solid(_ color: CGColor) -> CGImage {
    picture(width: 64, height: 64, [(color, CGRect(x: 0, y: 0, width: 64, height: 64))])
}

@Test func secondCallReadsTheCache() throws {
    try withFolders { files, cache in
        let file = files.appending(path: "a.png")
        try write(solid(red), to: file)
        let renderer = FrameRenderer(cache: cache)
        _ = try renderer.frames(for: .image(file))
        // A marker in the cache file shows where the next result comes from.
        let marker = FrameSet(frames: [Data("marker".utf8)], delays: [0])
        let cached = try #require(try cacheFiles(in: cache).first)
        try PropertyListEncoder().encode(marker).write(to: cached)

        #expect(try renderer.frames(for: .image(file)) == marker)
    }
}

@Test func cacheFileIsABinaryPropertyList() throws {
    try withFolders { _, cache in
        let set = try FrameRenderer(cache: cache).frames(for: .blank)

        let files = try cacheFiles(in: cache)
        try #require(files.count == 1)
        let data = try Data(contentsOf: files[0])
        #expect(data.starts(with: Data("bplist00".utf8)))
        #expect(try PropertyListDecoder().decode(FrameSet.self, from: data) == set)
    }
}

@Test func changingTheFileInvalidatesTheCache() throws {
    try withFolders { files, cache in
        let file = files.appending(path: "a.png")
        try write(solid(red), to: file)
        let renderer = FrameRenderer(cache: cache)
        _ = try renderer.frames(for: .image(file))

        try write(solid(blue), to: file)
        // A new date even if the file system's clock has not moved on.
        try FileManager.default.setAttributes([.modificationDate: Date.now + 10], ofItemAtPath: file.path)
        let set = try renderer.frames(for: .image(file))

        #expect(try firstFrame(set)[32, 32].isBlue)
        #expect(try cacheFiles(in: cache).count == 2)
    }
}

@Test func changingTheAppBundleInvalidatesTheCache() throws {
    try withFolders { files, cache in
        let app = try makeApp(in: files)
        let renderer = FrameRenderer(cache: cache)
        _ = try renderer.frames(for: .app(path: app.path))

        try FileManager.default.setAttributes([.modificationDate: Date.now + 10], ofItemAtPath: app.path)
        _ = try renderer.frames(for: .app(path: app.path))

        #expect(try cacheFiles(in: cache).count == 2)
    }
}

@Test func everySettingAndSourceHasItsOwnCacheEntry() throws {
    try withFolders { _, cache in
        _ = try FrameRenderer(cache: cache).frames(for: .text("globe"))
        _ = try FrameRenderer(cache: cache).frames(for: .symbol("globe"))
        _ = try FrameRenderer(cache: cache).frames(for: .text("other"))
        _ = try FrameRenderer(cache: cache, rotation: 0).frames(for: .text("globe"))
        _ = try FrameRenderer(cache: cache, maxFPS: 12).frames(for: .text("globe"))

        #expect(try cacheFiles(in: cache).count == 5)
    }
}

@Test(arguments: [Data("damaged".utf8), Data()])
func damagedCacheFileIsReplaced(damage: Data) throws {
    try withFolders { _, cache in
        let renderer = FrameRenderer(cache: cache)
        let set = try renderer.frames(for: .text("a"))
        let cached = try #require(try cacheFiles(in: cache).first)
        try damage.write(to: cached)

        #expect(try renderer.frames(for: .text("a")) == set)
        #expect(try PropertyListDecoder().decode(FrameSet.self, from: Data(contentsOf: cached)) == set)
    }
}

@Test func cacheThatCannotBeWrittenIsNotAnError() throws {
    try withFolders { files, _ in
        // A file where the folder should be.
        let cache = files.appending(path: "cache")
        try Data().write(to: cache)

        let set = try FrameRenderer(cache: cache).frames(for: .text("a"))

        #expect(set.frames.count == 1)
    }
}

// MARK: - Key icons

@Test func keyShowsTheIconOfItsAction() throws {
    let store = ConfigStore(directory: URL(filePath: "/nowhere"))
    let url = try #require(URL(string: "https://example.com"))
    let hotkey = Hotkey(keyCode: 8, modifiers: 0, label: "⌘C")
    let expected: [(KeyAction, IconSource)] = [
        (.none, .blank),
        (.openApp(path: "/Applications/Safari.app"), .app(path: "/Applications/Safari.app")),
        (.media(.playPause), .symbol("playpause.fill")),
        (.media(.next), .symbol("forward.fill")),
        (.media(.previous), .symbol("backward.fill")),
        (.media(.mute), .symbol("speaker.slash.fill")),
        (.media(.volumeUp), .symbol("speaker.wave.3.fill")),
        (.media(.volumeDown), .symbol("speaker.wave.1.fill")),
        (.website(url), .symbol("globe")),
        (.hotkey(hotkey), .text("⌘C")),
    ]
    for (action, source) in expected {
        #expect(KeyConfig(action: action).iconSource(store: store) == source)
        #expect(KeyConfig(action: action, iconFile: "a.gif").iconSource(store: store) == .image(store.iconURL("a.gif")))
    }
}
