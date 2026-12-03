import Foundation

/// Streaming GIF89a writer tuned for screen recordings.
///
/// Each frame is compared with what is already on screen. Only the bounding box of the pixels
/// that changed is written, unchanged pixels inside that box become transparent, and a frame
/// with no change at all just extends the previous frame's delay. Frames use local palettes.
final class GIFEncoder {
    enum EncoderError: Error {
        case cannotCreateFile
        case noFrames
    }

    let width: Int
    let height: Int
    private let maxPaletteColors: Int
    private let tolerance: Int32
    private let handle: FileHandle

    /// The colour each pixel currently shows, as `0x00RRGGBB`.
    private let reference: UnsafeMutablePointer<UInt32>
    private let changed: UnsafeMutablePointer<UInt8>
    private let packed: UnsafeMutablePointer<UInt8>
    private let quantizer = ColorQuantizer()
    private var lzw = LZWEncoder()

    private var hasReference = false
    private var pendingFrame: [UInt8]?
    private var pendingTime: Double = 0
    private(set) var frameCount = 0
    private(set) var bytesWritten: Int64 = 0

    /// - Parameters:
    ///   - maxColors: palette size per frame including the transparent slot (2...256).
    ///   - tolerance: per-channel difference still treated as "unchanged". Masks the small
    ///     pixel noise a video codec adds to areas that did not really change.
    init(url: URL, width: Int, height: Int, maxColors: Int = 256, tolerance: Int = 3) throws {
        precondition(width > 0 && height > 0 && width <= 65535 && height <= 65535)
        self.width = width
        self.height = height
        self.maxPaletteColors = min(max(maxColors, 2), 256) - 1
        self.tolerance = Int32(tolerance)

        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw EncoderError.cannotCreateFile
        }
        handle = try FileHandle(forWritingTo: url)

        let pixelCount = width * height
        reference = .allocate(capacity: pixelCount)
        changed = .allocate(capacity: pixelCount)
        packed = .allocate(capacity: pixelCount)
        reference.initialize(repeating: 0, count: pixelCount)
        changed.initialize(repeating: 0, count: pixelCount)
        packed.initialize(repeating: 0, count: pixelCount)

        var header = [UInt8]("GIF89a".utf8)
        header.append(contentsOf: Self.littleEndian(width))
        header.append(contentsOf: Self.littleEndian(height))
        header.append(contentsOf: [0x70, 0, 0])  // no global colour table
        // NETSCAPE2.0 application extension: loop forever.
        header.append(contentsOf: [0x21, 0xFF, 0x0B])
        header.append(contentsOf: [UInt8]("NETSCAPE2.0".utf8))
        header.append(contentsOf: [0x03, 0x01, 0x00, 0x00, 0x00])
        try write(header)
    }

    deinit {
        reference.deallocate()
        changed.deallocate()
        packed.deallocate()
        try? handle.close()
    }

    /// Adds the frame shown from `time` (seconds) onwards.
    /// - Parameter pixels: 32-bit BGRA rows, `bytesPerRow` apart, at least `width` x `height`.
    func addFrame(pixels: UnsafeRawPointer, bytesPerRow: Int, time: Double) throws {
        guard let box = updateReference(pixels: pixels, bytesPerRow: bytesPerRow) else {
            return  // nothing changed: the previous frame simply stays up longer
        }
        if var previous = pendingFrame {
            Self.setDelay(in: &previous, from: pendingTime, to: time)
            try write(previous)
        }
        pendingFrame = encodeFrame(box: box, usesTransparency: frameCount > 0)
        pendingTime = time
        frameCount += 1
    }

    /// Writes the last frame, which stays up until `endTime`, and closes the file.
    /// - Returns: the size of the finished file in bytes.
    @discardableResult
    func finish(endTime: Double) throws -> Int64 {
        guard var last = pendingFrame else {
            try? handle.close()
            throw EncoderError.noFrames
        }
        Self.setDelay(in: &last, from: pendingTime, to: endTime)
        try write(last)
        try write([0x3B])
        pendingFrame = nil
        try handle.close()
        return bytesWritten
    }

    // MARK: - Frame differencing

    private struct ChangedBox {
        var minX: Int
        var minY: Int
        var maxX: Int
        var maxY: Int
        var width: Int { maxX - minX + 1 }
        var height: Int { maxY - minY + 1 }
    }

    /// Folds the new frame into `reference`, marks what changed and returns its bounding box.
    private func updateReference(pixels: UnsafeRawPointer, bytesPerRow: Int) -> ChangedBox? {
        let first = !hasReference
        hasReference = true
        let tolerance = self.tolerance
        var minX = width, minY = height, maxX = -1, maxY = -1

        for y in 0..<height {
            let source = (pixels + y * bytesPerRow).assumingMemoryBound(to: UInt32.self)
            let referenceRow = reference + y * width
            let changedRow = changed + y * width
            var rowMin = width
            var rowMax = -1
            for x in 0..<width {
                // BGRA bytes read as a little-endian word are 0xAARRGGBB.
                let pixel = UInt32(littleEndian: source[x]) & 0x00FF_FFFF
                let current = referenceRow[x]
                var differs = first
                if !differs, pixel != current {
                    if tolerance == 0 {
                        differs = true
                    } else {
                        let red = Int32((pixel >> 16) & 0xFF) - Int32((current >> 16) & 0xFF)
                        let green = Int32((pixel >> 8) & 0xFF) - Int32((current >> 8) & 0xFF)
                        let blue = Int32(pixel & 0xFF) - Int32(current & 0xFF)
                        differs = abs(red) > tolerance || abs(green) > tolerance || abs(blue) > tolerance
                    }
                }
                if differs {
                    referenceRow[x] = pixel
                    changedRow[x] = 1
                    if x < rowMin { rowMin = x }
                    rowMax = x
                } else {
                    changedRow[x] = 0
                }
            }
            if rowMax >= 0 {
                if rowMin < minX { minX = rowMin }
                if rowMax > maxX { maxX = rowMax }
                if y < minY { minY = y }
                maxY = y
            }
        }

        guard maxX >= 0 else { return nil }
        return ChangedBox(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    // MARK: - Frame encoding

    private func encodeFrame(box: ChangedBox, usesTransparency: Bool) -> [UInt8] {
        quantizer.reset()
        for y in box.minY...box.maxY {
            let referenceRow = reference + y * width
            let changedRow = changed + y * width
            for x in box.minX...box.maxX where changedRow[x] != 0 {
                quantizer.add(referenceRow[x])
            }
        }
        let palette = quantizer.makePalette(maxColors: maxPaletteColors)
        let colorCount = palette.count / 3
        let transparentIndex = UInt8(colorCount)  // the slot right after the real colours

        var output = packed
        for y in box.minY...box.maxY {
            let referenceRow = reference + y * width
            let changedRow = changed + y * width
            for x in box.minX...box.maxX {
                output.pointee = changedRow[x] != 0 ? quantizer.index(for: referenceRow[x]) : transparentIndex
                output += 1
            }
        }

        let entries = colorCount + (usesTransparency ? 1 : 0)
        var tableBits = 1
        while (1 << tableBits) < entries { tableBits += 1 }

        var bytes = [UInt8]()
        bytes.reserveCapacity(box.width * box.height / 4 + 1024)
        // Graphic control extension: keep this frame in place for the next one to draw over.
        bytes.append(contentsOf: [0x21, 0xF9, 0x04, usesTransparency ? 0x05 : 0x04, 0, 0])
        bytes.append(usesTransparency ? transparentIndex : 0)
        bytes.append(0)
        // Image descriptor with a local colour table.
        bytes.append(0x2C)
        bytes.append(contentsOf: Self.littleEndian(box.minX))
        bytes.append(contentsOf: Self.littleEndian(box.minY))
        bytes.append(contentsOf: Self.littleEndian(box.width))
        bytes.append(contentsOf: Self.littleEndian(box.height))
        bytes.append(0x80 | UInt8(tableBits - 1))
        bytes.append(contentsOf: palette)
        bytes.append(contentsOf: [UInt8](repeating: 0, count: ((1 << tableBits) - colorCount) * 3))

        let indices = UnsafeBufferPointer(start: UnsafePointer(packed), count: box.width * box.height)
        lzw.encode(indices, minCodeSize: max(2, tableBits), into: &bytes)
        return bytes
    }

    // MARK: - Helpers

    private static let delayOffset = 4

    /// Delays are in hundredths of a second. Derived from absolute times so rounding never
    /// accumulates; anything under 2 is treated as "as fast as possible" by most viewers.
    private static func setDelay(in frame: inout [UInt8], from start: Double, to end: Double) {
        let ticks = Int((end * 100).rounded()) - Int((start * 100).rounded())
        let delay = min(max(ticks, 2), 65535)
        frame[delayOffset] = UInt8(delay & 0xFF)
        frame[delayOffset + 1] = UInt8(delay >> 8)
    }

    private static func littleEndian(_ value: Int) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
    }

    private func write(_ bytes: [UInt8]) throws {
        try handle.write(contentsOf: Data(bytes))
        bytesWritten += Int64(bytes.count)
    }
}
