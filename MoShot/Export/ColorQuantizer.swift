import Foundation

/// Reduces the colours of one frame to a palette with median cut over a 15-bit histogram.
/// Screen recordings are mostly flat colours, so a bin usually holds a single exact colour and
/// the palette entry (the bin's average) reproduces it without loss.
final class ColorQuantizer {
    private static let binCount = 1 << 15

    private let counts: UnsafeMutablePointer<UInt32>
    private let sumR: UnsafeMutablePointer<UInt32>
    private let sumG: UnsafeMutablePointer<UInt32>
    private let sumB: UnsafeMutablePointer<UInt32>
    private let lookup: UnsafeMutablePointer<UInt8>
    private var usedBins: [UInt16] = []

    init() {
        counts = .allocate(capacity: Self.binCount)
        sumR = .allocate(capacity: Self.binCount)
        sumG = .allocate(capacity: Self.binCount)
        sumB = .allocate(capacity: Self.binCount)
        lookup = .allocate(capacity: Self.binCount)
        counts.initialize(repeating: 0, count: Self.binCount)
        sumR.initialize(repeating: 0, count: Self.binCount)
        sumG.initialize(repeating: 0, count: Self.binCount)
        sumB.initialize(repeating: 0, count: Self.binCount)
        lookup.initialize(repeating: 0, count: Self.binCount)
        usedBins.reserveCapacity(4096)
    }

    deinit {
        counts.deallocate()
        sumR.deallocate()
        sumG.deallocate()
        sumB.deallocate()
        lookup.deallocate()
    }

    @inline(__always)
    static func bin(_ rgb: UInt32) -> Int {
        Int(((rgb >> 9) & 0x7C00) | ((rgb >> 6) & 0x03E0) | ((rgb >> 3) & 0x001F))
    }

    func reset() {
        for bin in usedBins {
            let index = Int(bin)
            counts[index] = 0
            sumR[index] = 0
            sumG[index] = 0
            sumB[index] = 0
        }
        usedBins.removeAll(keepingCapacity: true)
    }

    /// Adds one pixel, `0x00RRGGBB`.
    @inline(__always)
    func add(_ rgb: UInt32) {
        let index = Self.bin(rgb)
        if counts[index] == 0 {
            usedBins.append(UInt16(index))
        }
        counts[index] &+= 1
        sumR[index] &+= (rgb >> 16) & 0xFF
        sumG[index] &+= (rgb >> 8) & 0xFF
        sumB[index] &+= rgb & 0xFF
    }

    /// Palette index for a pixel; valid after `makePalette`.
    @inline(__always)
    func index(for rgb: UInt32) -> UInt8 {
        lookup[Self.bin(rgb)]
    }

    /// Builds a palette of at most `maxColors` entries from the pixels added since `reset()`.
    /// Returns RGB triples.
    func makePalette(maxColors: Int) -> [UInt8] {
        guard !usedBins.isEmpty else { return [0, 0, 0] }

        var boxes: [Box] = [makeBox(lower: 0, upper: usedBins.count)]
        if usedBins.count > maxColors {
            while boxes.count < maxColors {
                var best = -1
                var bestScore = 0.0
                for (index, box) in boxes.enumerated() where box.upper - box.lower > 1 {
                    if box.score > bestScore {
                        bestScore = box.score
                        best = index
                    }
                }
                guard best >= 0 else { break }
                let (first, second) = split(boxes[best])
                boxes[best] = first
                boxes.append(second)
            }
        } else {
            boxes = (0..<usedBins.count).map { makeBox(lower: $0, upper: $0 + 1) }
        }

        var palette = [UInt8]()
        palette.reserveCapacity(boxes.count * 3)
        for (paletteIndex, box) in boxes.enumerated() {
            var red: UInt64 = 0, green: UInt64 = 0, blue: UInt64 = 0, total: UInt64 = 0
            for position in box.lower..<box.upper {
                let index = Int(usedBins[position])
                red += UInt64(sumR[index])
                green += UInt64(sumG[index])
                blue += UInt64(sumB[index])
                total += UInt64(counts[index])
                lookup[index] = UInt8(paletteIndex)
            }
            let divisor = max(total, 1)
            palette.append(UInt8((red + divisor / 2) / divisor))
            palette.append(UInt8((green + divisor / 2) / divisor))
            palette.append(UInt8((blue + divisor / 2) / divisor))
        }
        return palette
    }

    // MARK: - Median cut

    private struct Box {
        var lower: Int
        var upper: Int
        var population: UInt64
        /// 0 = red, 1 = green, 2 = blue: the channel with the widest spread.
        var longestChannel: Int
        var score: Double
    }

    @inline(__always)
    private static func component(_ bin: UInt16, channel: Int) -> Int {
        switch channel {
        case 0: Int(bin >> 10) & 0x1F
        case 1: Int(bin >> 5) & 0x1F
        default: Int(bin) & 0x1F
        }
    }

    private func makeBox(lower: Int, upper: Int) -> Box {
        var minimum = [31, 31, 31]
        var maximum = [0, 0, 0]
        var population: UInt64 = 0
        for position in lower..<upper {
            let bin = usedBins[position]
            population += UInt64(counts[Int(bin)])
            for channel in 0..<3 {
                let value = Self.component(bin, channel: channel)
                minimum[channel] = min(minimum[channel], value)
                maximum[channel] = max(maximum[channel], value)
            }
        }
        var longest = 0
        var range = 0
        for channel in 0..<3 where maximum[channel] - minimum[channel] > range {
            range = maximum[channel] - minimum[channel]
            longest = channel
        }
        // Wide boxes with many pixels are split first; the square root keeps one huge flat
        // area from starving small but distinct colours such as text.
        let score = Double(range) * Double(population).squareRoot()
        return Box(lower: lower, upper: upper, population: population, longestChannel: longest, score: score)
    }

    private func split(_ box: Box) -> (Box, Box) {
        let channel = box.longestChannel
        usedBins[box.lower..<box.upper].sort {
            Self.component($0, channel: channel) < Self.component($1, channel: channel)
        }
        let half = box.population / 2
        var running: UInt64 = 0
        var cut = box.lower + 1
        for position in box.lower..<(box.upper - 1) {
            running += UInt64(counts[Int(usedBins[position])])
            cut = position + 1
            if running >= half { break }
        }
        return (makeBox(lower: box.lower, upper: cut), makeBox(lower: cut, upper: box.upper))
    }
}
