import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import MoShot

/// A frame of 0x00RRGGBB pixels that can be handed to the encoder as BGRA bytes.
struct TestFrame {
    let width: Int
    let height: Int
    var pixels: [UInt32]

    init(width: Int, height: Int, fill: UInt32) {
        self.width = width
        self.height = height
        pixels = Array(repeating: fill, count: width * height)
    }

    mutating func fillRect(x: Int, y: Int, width rectWidth: Int, height rectHeight: Int, color: UInt32) {
        for row in y..<(y + rectHeight) {
            for column in x..<(x + rectWidth) {
                pixels[row * width + column] = color
            }
        }
    }

    func add(to encoder: GIFEncoder, time: Double) throws {
        // Little-endian 0xFFRRGGBB words are B, G, R, A bytes in memory.
        let words = pixels.map { ($0 | 0xFF00_0000).littleEndian }
        try words.withUnsafeBytes { buffer in
            try encoder.addFrame(pixels: buffer.baseAddress!, bytesPerRow: width * 4, time: time)
        }
    }
}

struct DecodedGIF {
    var frames: [[UInt32]]
    var delays: [Double]
    var loopCount: Int?

    init(url: URL, width: Int, height: Int) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let gifProperties = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        loopCount = gifProperties?[kCGImagePropertyGIFLoopCount] as? Int
        frames = []
        delays = []

        // Composite the frames ourselves so the test checks what a viewer would show.
        var canvas = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        for index in 0..<CGImageSourceGetCount(source) {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let frameProperties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let frameGIF = frameProperties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            delays.append(frameGIF?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? -1)

            canvas.withUnsafeMutableBytes { buffer in
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )!
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            var frame = [UInt32](repeating: 0, count: width * height)
            for pixel in 0..<(width * height) {
                let red = UInt32(canvas[pixel * 4]), green = UInt32(canvas[pixel * 4 + 1]), blue = UInt32(canvas[pixel * 4 + 2])
                frame[pixel] = red << 16 | green << 8 | blue
            }
            frames.append(frame)
        }
    }
}

@Suite struct GIFEncoderTests {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("MoShotTests-\(UUID().uuidString).gif")
    }

    @Test func flatColourFramesRoundTripExactly() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let width = 64, height = 48

        var first = TestFrame(width: width, height: height, fill: 0xFFFFFF)
        first.fillRect(x: 4, y: 4, width: 10, height: 10, color: 0xE03C31)
        var second = first
        second.fillRect(x: 4, y: 4, width: 10, height: 10, color: 0xFFFFFF)
        second.fillRect(x: 30, y: 20, width: 10, height: 10, color: 0x1E6FD9)
        var third = second
        third.fillRect(x: 50, y: 40, width: 6, height: 6, color: 0x2FA84F)

        let encoder = try GIFEncoder(url: url, width: width, height: height)
        try first.add(to: encoder, time: 0)
        try second.add(to: encoder, time: 0.5)
        try third.add(to: encoder, time: 1.0)
        try encoder.finish(endTime: 2.0)

        let decoded = try DecodedGIF(url: url, width: width, height: height)
        #expect(decoded.frames.count == 3)
        #expect(decoded.frames[0] == first.pixels)
        #expect(decoded.frames[1] == second.pixels)
        #expect(decoded.frames[2] == third.pixels)
        #expect(decoded.delays == [0.5, 0.5, 1.0])
        #expect(decoded.loopCount == 0)
    }

    @Test func unchangedFramesAreMergedIntoLongerDelays() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }

        let still = TestFrame(width: 32, height: 32, fill: 0x336699)
        var moved = still
        moved.fillRect(x: 8, y: 8, width: 4, height: 4, color: 0xFFCC00)

        let encoder = try GIFEncoder(url: url, width: 32, height: 32)
        try still.add(to: encoder, time: 0)
        try still.add(to: encoder, time: 0.1)
        try still.add(to: encoder, time: 0.2)
        try moved.add(to: encoder, time: 0.3)
        try moved.add(to: encoder, time: 0.4)
        try encoder.finish(endTime: 0.9)

        #expect(encoder.frameCount == 2)
        let decoded = try DecodedGIF(url: url, width: 32, height: 32)
        #expect(decoded.frames.count == 2)
        #expect(decoded.delays.map { ($0 * 100).rounded() } == [30, 60])
        #expect(decoded.frames[1] == moved.pixels)
    }

    @Test func smallChangesCostFarLessThanAFullFrame() throws {
        let fullURL = temporaryURL(), deltaURL = temporaryURL()
        defer {
            try? FileManager.default.removeItem(at: fullURL)
            try? FileManager.default.removeItem(at: deltaURL)
        }
        let width = 320, height = 240

        // A busy first frame: a checkerboard of several colours.
        var base = TestFrame(width: width, height: height, fill: 0)
        let palette: [UInt32] = [0xF4F1EA, 0x2B2D42, 0xD90429, 0x8D99AE, 0x1D7874]
        for y in 0..<height {
            for x in 0..<width {
                base.pixels[y * width + x] = palette[((x / 7) + (y / 5) * 3) % palette.count]
            }
        }
        var changed = base
        changed.fillRect(x: 100, y: 100, width: 8, height: 8, color: 0xFFFFFF)

        let single = try GIFEncoder(url: fullURL, width: width, height: height)
        try base.add(to: single, time: 0)
        let oneFrame = try single.finish(endTime: 1)

        let pair = try GIFEncoder(url: deltaURL, width: width, height: height)
        try base.add(to: pair, time: 0)
        try changed.add(to: pair, time: 0.5)
        let twoFrames = try pair.finish(endTime: 1)

        // The second frame is an 8 x 8 patch, not another full picture.
        #expect(twoFrames - oneFrame < 200)
        let decoded = try DecodedGIF(url: deltaURL, width: width, height: height)
        #expect(decoded.frames[1] == changed.pixels)
    }

    @Test func noisyPixelsWithinToleranceAreNotReEncoded() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }

        let base = TestFrame(width: 40, height: 40, fill: 0x808080)
        var noisy = base
        for index in stride(from: 0, to: noisy.pixels.count, by: 3) {
            noisy.pixels[index] = 0x828081  // within the default tolerance of 3 per channel
        }
        var real = base
        real.fillRect(x: 0, y: 0, width: 5, height: 5, color: 0x909090)

        let encoder = try GIFEncoder(url: url, width: 40, height: 40)
        try base.add(to: encoder, time: 0)
        try noisy.add(to: encoder, time: 0.1)
        #expect(encoder.frameCount == 1)
        try real.add(to: encoder, time: 0.2)
        #expect(encoder.frameCount == 2)
        try encoder.finish(endTime: 0.5)

        let decoded = try DecodedGIF(url: url, width: 40, height: 40)
        #expect(decoded.frames[1] == real.pixels)
    }

    @Test func manyColoursAreQuantisedCloseToTheOriginal() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let width = 256, height = 128

        var gradient = TestFrame(width: width, height: height, fill: 0)
        for y in 0..<height {
            for x in 0..<width {
                gradient.pixels[y * width + x] = UInt32(x) << 16 | UInt32(y * 2) << 8 | UInt32((x + y) / 2)
            }
        }
        let encoder = try GIFEncoder(url: url, width: width, height: height)
        try gradient.add(to: encoder, time: 0)
        try encoder.finish(endTime: 1)

        let decoded = try DecodedGIF(url: url, width: width, height: height)
        var worst = 0
        var total = 0
        for (original, result) in zip(gradient.pixels, decoded.frames[0]) {
            for shift in [16, 8, 0] {
                let difference = abs(Int((original >> UInt32(shift)) & 0xFF) - Int((result >> UInt32(shift)) & 0xFF))
                worst = max(worst, difference)
                total += difference
            }
        }
        let mean = Double(total) / Double(gradient.pixels.count * 3)
        #expect(mean < 6)
        #expect(worst < 48)
    }

    @Test func randomDataSurvivesDictionaryResets() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let width = 200, height = 200

        // 200 distinct colours in random order force the LZW table to fill and reset many times.
        var generator = SystemRandomNumberGenerator()
        let colours = (0..<200).map { UInt32($0 % 25) * 10 << 16 | UInt32($0 / 25) * 30 << 8 | 0x40 }
        var noise = TestFrame(width: width, height: height, fill: 0)
        for index in noise.pixels.indices {
            noise.pixels[index] = colours[Int.random(in: 0..<colours.count, using: &generator)]
        }
        let encoder = try GIFEncoder(url: url, width: width, height: height, tolerance: 0)
        try noise.add(to: encoder, time: 0)
        try encoder.finish(endTime: 1)

        let decoded = try DecodedGIF(url: url, width: width, height: height)
        #expect(decoded.frames[0] == noise.pixels)
    }

    @Test func finishingWithoutFramesIsAnError() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let encoder = try GIFEncoder(url: url, width: 8, height: 8)
        #expect(throws: GIFEncoder.EncoderError.self) {
            try encoder.finish(endTime: 1)
        }
    }

    @Test func paletteLimitIsRespected() {
        let quantizer = ColorQuantizer()
        for red in stride(from: 0, to: 256, by: 8) {
            for green in stride(from: 0, to: 256, by: 8) {
                quantizer.add(UInt32(red) << 16 | UInt32(green) << 8 | 0x20)
            }
        }
        let palette = quantizer.makePalette(maxColors: 127)
        #expect(palette.count == 127 * 3)
        #expect(quantizer.index(for: 0x000020) < 127)
        #expect(quantizer.index(for: 0xF8F820) < 127)
    }
}
