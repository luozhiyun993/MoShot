import CoreGraphics
import Foundation

/// Joins the frames of a region that is being scrolled into one tall picture.
///
/// Each frame is reduced to a small signature per pixel row. Comparing the signatures of two
/// frames at every vertical offset tells how far the content moved; rows that stay where they
/// are while the rest moves are a fixed header or footer. Pure logic over pixel rows, so it can
/// be tested without a screen. Not thread-safe: use it from one queue.
final class ScrollStitcher {
    enum Step: Equatable, Sendable {
        /// Nothing moved, or too little changed to say anything.
        case unchanged
        /// The frame was lined up with the picture; `added` new rows joined it.
        case placed(added: Int)
        /// The frame could not be lined up with the last one that was.
        case unmatched
        /// The frame was lined up, but the picture cannot grow any further.
        case full
    }

    /// Frames are BGRA, eight bits a channel.
    static let bytesPerPixel = 4
    private static let buckets = 8
    /// Fewer rows in common than this prove nothing.
    private static let minimumOverlap = 48
    /// Rows with something in them, as opposed to blank ones, that must agree.
    private static let minimumEvidence = 4
    /// The share of such rows that must agree. The rest may be a picture that has just loaded,
    /// a highlight under the pointer or a translucent toolbar.
    private static let agreement = 0.85

    let width: Int
    let height: Int
    let maximumHeight: Int

    private let rowBytes: Int
    private let tolerance: Int32
    private let columnStart: Int
    private let columnStep: Int
    private var canvas: UnsafeMutableRawPointer?

    private var hasFirstFrame = false
    private(set) var hasScrolled = false
    private var reference: [Int32] = []
    private var referenceTexture = Texture(rows: [], prefix: [0])
    /// Rows of the picture that are settled, counted from its top. The footer comes after them.
    private var covered = 0
    /// Where the top of the last placed frame lies in the picture.
    private var position = 0
    /// Rows at the top and bottom of every frame that never moved: a fixed header and footer.
    private var top = 0
    private var bottom = 0
    private var footer: [UInt8] = []

    /// Rows that differ from the row above them, and how many of them precede each row.
    private struct Texture {
        var rows: [Int]
        var prefix: [Int]
    }

    /// - Parameters:
    ///   - width, height: the size of every frame in pixels.
    ///   - maximumHeight: the picture stops growing here.
    init(width: Int, height: Int, maximumHeight: Int = 30_000) {
        self.width = width
        self.height = height
        self.maximumHeight = max(maximumHeight, height)
        rowBytes = width * Self.bytesPerPixel
        // The outer columns are left out: scroll bars live there.
        let first = width / 20, last = width - width / 12
        columnStart = first
        columnStep = max((last - first) / Self.buckets, 1)
        // Every other pixel of a band is added up. The same text is not drawn quite the same
        // while it scrolls as when it stands still, so allow each pixel one level of difference.
        tolerance = Int32(max(16, columnStep / 2))
        // Untouched pages of a large allocation cost nothing until rows are written to them.
        canvas = UnsafeMutableRawPointer.allocate(byteCount: rowBytes * self.maximumHeight, alignment: 16)
    }

    deinit {
        canvas?.deallocate()
    }

    /// The height the picture would have if it were finished now.
    var stitchedHeight: Int {
        hasScrolled ? covered + bottom : (hasFirstFrame ? height : 0)
    }

    // MARK: - Adding frames

    /// - Parameters:
    ///   - base: the frame's pixels, top row first, BGRA.
    ///   - bytesPerRow: the distance between rows, at least `width * 4`.
    @discardableResult
    func add(_ base: UnsafeRawPointer, bytesPerRow: Int) -> Step {
        guard let canvas else { return .unchanged }
        let signature = makeSignature(base, bytesPerRow: bytesPerRow)
        let texture = makeTexture(signature)

        guard hasFirstFrame else {
            copyRows(from: base, bytesPerRow: bytesPerRow, rows: 0..<height, to: canvas, at: 0)
            hasFirstFrame = true
            covered = height
            reference = signature
            referenceTexture = texture
            return .unchanged
        }

        guard let match = match(reference, referenceTexture, signature, texture) else {
            return .unchanged
        }
        guard let shift = match.shift else {
            return match.changedRows > height / 5 ? .unmatched : .unchanged
        }

        if shift != 0 {
            if hasScrolled {
                top = min(top, match.top)
                bottom = min(bottom, match.bottom)
            } else {
                // The first frame stays as it is down to where the footer starts.
                hasScrolled = true
                top = match.top
                bottom = match.bottom
                covered = height - bottom
            }
        }
        position += shift
        reference = signature
        referenceTexture = texture

        // The limit leaves room for the footer.
        let limit = maximumHeight - bottom
        let end = height - bottom
        // Rows that are already in the picture are taken again while they are in the lower half
        // of the frame. So each row ends up the way it looked half-way up: after pictures have
        // loaded, and clear of whatever floats at the top and bottom edges.
        let refreshStart = max(height / 2, top, -position)
        let appendStart = max(covered - position, 0)
        let refreshEnd = min(appendStart, end, limit - position)
        if refreshStart < refreshEnd {
            copyRows(from: base, bytesPerRow: bytesPerRow, rows: refreshStart..<refreshEnd, to: canvas, at: position + refreshStart)
        }
        var added = 0
        let appendEnd = min(end, limit - position)
        if appendStart < appendEnd, position + appendStart == covered {
            copyRows(from: base, bytesPerRow: bytesPerRow, rows: appendStart..<appendEnd, to: canvas, at: covered)
            added = appendEnd - appendStart
            covered += added
        } else if shift < 0 {
            retractBlankTail(below: position + end, in: canvas)
        }
        // The footer is added once, at the very end, as the last placed frame showed it.
        footer = [UInt8](repeating: 0, count: bottom * rowBytes)
        footer.withUnsafeMutableBytes { target in
            guard let start = target.baseAddress else { return }
            copyRows(from: base, bytesPerRow: bytesPerRow, rows: (height - bottom)..<height, to: start, at: 0)
        }
        if added == 0, position + end > covered, covered >= limit {
            return .full
        }
        return .placed(added: added)
    }

    private func copyRows(
        from base: UnsafeRawPointer, bytesPerRow: Int, rows: Range<Int>, to canvas: UnsafeMutableRawPointer, at row: Int
    ) {
        if bytesPerRow == rowBytes {
            (canvas + row * rowBytes).copyMemory(from: base + rows.lowerBound * rowBytes, byteCount: rows.count * rowBytes)
        } else {
            for (index, y) in rows.enumerated() {
                (canvas + (row + index) * rowBytes).copyMemory(from: base + y * bytesPerRow, byteCount: rowBytes)
            }
        }
    }

    /// At the end of a page the content overshoots and springs back, showing bare background
    /// for a moment. When the frame moves back up and all that lies below it is one flat colour,
    /// those rows were the overshoot and are dropped.
    private func retractBlankTail(below row: Int, in canvas: UnsafeMutableRawPointer) {
        guard row > height, row < covered else { return }
        let pixels = canvas.assumingMemoryBound(to: UInt32.self)
        let colour = pixels[row * width + columnStart]
        for y in row..<covered {
            var x = columnStart
            let line = y * width
            while x < width - width / 12 {
                if pixels[line + x] != colour { return }
                x += 2
            }
        }
        covered = row
    }

    // MARK: - Matching

    private struct Match {
        /// How far the content moved: positive when the page was scrolled down. `nil` when the
        /// frames could not be lined up.
        var shift: Int?
        /// Rows at the top and bottom that are the same in both frames.
        var top: Int
        var bottom: Int
        var changedRows: Int
    }

    private func makeSignature(_ base: UnsafeRawPointer, bytesPerRow: Int) -> [Int32] {
        let buckets = Self.buckets
        var signature = [Int32](repeating: 0, count: height * buckets)
        let samples = max(columnStep / 2, 1)
        // Plain `while` loops: this runs for every frame, and must be quick in a debug build too.
        signature.withUnsafeMutableBufferPointer { out in
            var y = 0
            while y < height {
                let row = (base + y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
                var bucket = 0
                while bucket < buckets {
                    var sum: Int32 = 0
                    // Green, which carries most of the brightness.
                    var offset = (columnStart + bucket * columnStep) * Self.bytesPerPixel + 1
                    let end = offset + samples * 2 * Self.bytesPerPixel
                    while offset < end {
                        sum &+= Int32(row[offset])
                        offset += 2 * Self.bytesPerPixel
                    }
                    out[y * buckets + bucket] = sum
                    bucket += 1
                }
                y += 1
            }
        }
        return signature
    }

    private func makeTexture(_ signature: [Int32]) -> Texture {
        var rows: [Int] = []
        var prefix = [Int](repeating: 0, count: height + 1)
        signature.withUnsafeBufferPointer { s in
            for y in 0..<height {
                if y > 0, !rowsAgree(s, y, s, y - 1) {
                    rows.append(y)
                }
                prefix[y + 1] = rows.count
            }
        }
        return Texture(rows: rows, prefix: prefix)
    }

    @inline(__always)
    private func rowsAgree(_ a: UnsafeBufferPointer<Int32>, _ ya: Int, _ b: UnsafeBufferPointer<Int32>, _ yb: Int) -> Bool {
        let ia = ya * Self.buckets, ib = yb * Self.buckets
        var k = 0
        while k < Self.buckets {
            let difference = a[ia + k] &- b[ib + k]
            if difference > tolerance || difference < -tolerance { return false }
            k += 1
        }
        return true
    }

    /// - Returns: `nil` when the two frames are the same.
    private func match(_ a: [Int32], _ textureA: Texture, _ b: [Int32], _ textureB: Texture) -> Match? {
        a.withUnsafeBufferPointer { a in
            b.withUnsafeBufferPointer { b in
                var top = 0
                while top < height, rowsAgree(a, top, b, top) { top += 1 }
                guard top < height else { return nil }
                var bottom = 0
                while bottom < height - top, rowsAgree(a, height - 1 - bottom, b, height - 1 - bottom) { bottom += 1 }
                var changed = 0
                for y in top..<(height - bottom) where !rowsAgree(a, y, b, y) { changed += 1 }

                var best: (evidence: Int, shift: Int)?
                /// Row `y` of `b` is compared with row `y + shift` of `a`, for `y` in `rows`.
                func consider(_ shift: Int, _ rows: Range<Int>) {
                    // Rows with something in them, counted in each frame on its own: a picture
                    // that appears in one of them must not outvote the text around it.
                    let fromB = textureB.prefix[rows.lowerBound], toB = textureB.prefix[rows.upperBound]
                    let fromA = textureA.prefix[rows.lowerBound + shift], toA = textureA.prefix[rows.upperBound + shift]
                    var evidence = 0
                    if toB - fromB >= Self.minimumEvidence {
                        let allowed = Int(Double(toB - fromB) * (1 - Self.agreement))
                        var misses = 0
                        for index in fromB..<toB {
                            let y = textureB.rows[index]
                            if !rowsAgree(a, y + shift, b, y) {
                                misses += 1
                                if misses > allowed { break }
                            }
                        }
                        if misses <= allowed { evidence = toB - fromB - misses }
                    }
                    if toA - fromA >= Self.minimumEvidence, toA - fromA > evidence {
                        let allowed = Int(Double(toA - fromA) * (1 - Self.agreement))
                        var misses = 0
                        for index in fromA..<toA {
                            let y = textureA.rows[index]
                            if !rowsAgree(a, y, b, y - shift) {
                                misses += 1
                                if misses > allowed { break }
                            }
                        }
                        if misses <= allowed { evidence = max(evidence, toA - fromA - misses) }
                    }
                    guard evidence >= Self.minimumEvidence else { return }
                    // Content that repeats lines up at several distances; the one with the most
                    // rows in common is also the shortest.
                    if let current = best, evidence < current.evidence
                        || (evidence == current.evidence && abs(shift) >= abs(current.shift)) {
                        return
                    }
                    best = (evidence, shift)
                }

                // Either row of a pair may lie outside the other frame's moving band, as long as
                // it lies inside its own.
                let low = top, high = height - bottom
                // A single line of text on an empty page makes a narrow band; ask less of it.
                let required = min(Self.minimumOverlap, max((high - low) / 2, 8))
                let reach = high - low - required
                if reach >= 1 {
                    for shift in -reach...reach where shift != 0 {
                        consider(shift, max(low, low - shift)..<min(high, high - shift))
                    }
                }
                if hasScrolled, height - self.bottom > self.top {
                    // Nothing moved, but something inside the moving part changed where it was.
                    consider(0, self.top..<(height - self.bottom))
                }
                return Match(shift: best?.shift, top: top, bottom: bottom, changedRows: changed)
            }
        }
    }

    // MARK: - Results

    /// A small picture of the lower end of what has been stitched so far.
    /// - Parameters:
    ///   - previewWidth: the width of the result in pixels.
    ///   - previewHeight: its greatest height; the result is shorter while the picture is short.
    func preview(width previewWidth: Int, height previewHeight: Int) -> CGImage? {
        guard let canvas, hasFirstFrame, previewWidth > 0, previewHeight > 0 else { return nil }
        let rows = hasScrolled ? covered : height
        let scale = Double(width) / Double(previewWidth)
        let outputRows = min(previewHeight, Int(Double(rows) / scale))
        guard outputRows > 0 else { return nil }
        let firstRow = Double(rows) - Double(outputRows) * scale
        var output = [UInt8](repeating: 0, count: previewWidth * outputRows * 4)
        let source = canvas.assumingMemoryBound(to: UInt8.self)
        output.withUnsafeMutableBufferPointer { out in
            for y in 0..<outputRows {
                // Four samples a pixel are enough to keep thin lines from vanishing.
                let rowA = min(Int(firstRow + (Double(y) + 0.25) * scale), rows - 1)
                let rowB = min(Int(firstRow + (Double(y) + 0.75) * scale), rows - 1)
                for x in 0..<previewWidth {
                    let columnA = min(Int((Double(x) + 0.25) * scale), width - 1)
                    let columnB = min(Int((Double(x) + 0.75) * scale), width - 1)
                    let target = (y * previewWidth + x) * 4
                    for channel in 0..<3 {
                        let sum = Int(source[rowA * rowBytes + columnA * 4 + channel])
                            + Int(source[rowA * rowBytes + columnB * 4 + channel])
                            + Int(source[rowB * rowBytes + columnA * 4 + channel])
                            + Int(source[rowB * rowBytes + columnB * 4 + channel])
                        out[target + channel] = UInt8(sum / 4)
                    }
                    out[target + 3] = 255
                }
            }
        }
        return Self.makeImage(CGDataProvider(data: Data(output) as CFData), width: previewWidth, height: outputRows)
    }

    /// Ends the stitching and hands the picture over. The stitcher cannot be used afterwards.
    func finish() -> CGImage? {
        guard let canvas, hasFirstFrame else { return nil }
        var rows = height
        if hasScrolled {
            rows = covered
            if bottom > 0, footer.count == bottom * rowBytes {
                footer.withUnsafeBytes { (canvas + covered * rowBytes).copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
                rows += bottom
            }
        }
        // The image takes the buffer over and frees it when it goes away.
        let provider = CGDataProvider(dataInfo: nil, data: canvas, size: rows * rowBytes) { _, data, _ in
            UnsafeMutableRawPointer(mutating: data).deallocate()
        }
        self.canvas = nil
        return Self.makeImage(provider, width: width, height: rows)
    }

    private static func makeImage(_ provider: CGDataProvider?, width: Int, height: Int) -> CGImage? {
        guard let provider else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * bytesPerPixel,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}
