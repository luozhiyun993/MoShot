import CoreGraphics
import Foundation
import Testing
@testable import MoShot

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

/// A tall page of made-up text lines and coloured blocks, as BGRA bytes.
private struct TestPage {
    let width: Int
    let height: Int
    var pixels: [UInt8]

    init(width: Int, height: Int, seed: UInt64, repeating: Bool = false) {
        self.width = width
        self.height = height
        pixels = [UInt8](repeating: 255, count: width * height * 4)
        var generator = SeededGenerator(state: seed)
        var y = 12
        var index = 0
        while y < height - 24 {
            if repeating {
                // Table rows that differ only in a "number" at the left.
                fill(x: 0, y: y, width: width, height: 20, blue: index % 2 == 0 ? 244 : 255, green: index % 2 == 0 ? 244 : 255, red: index % 2 == 0 ? 244 : 255)
                glyphs(x: 24, y: y + 5, count: 3, seed: UInt64(index) &* 7919 &+ 1)
                glyphs(x: 120, y: y + 5, count: 20, seed: 99)
                y += 20
                index += 1
            } else if Int.random(in: 0..<8, using: &generator) == 0 {
                let blockHeight = min(Int.random(in: 30...110, using: &generator), height - y - 4)
                fill(
                    x: 30, y: y, width: width * 3 / 5, height: blockHeight,
                    blue: .random(in: 60...220, using: &generator), green: .random(in: 60...220, using: &generator),
                    red: .random(in: 60...220, using: &generator)
                )
                y += blockHeight + Int.random(in: 8...40, using: &generator)
            } else {
                glyphs(x: 30, y: y, count: Int.random(in: 6...((width - 90) / 9), using: &generator), seed: generator.next())
                y += 16 + (Int.random(in: 0..<5, using: &generator) == 0 ? Int.random(in: 10...60, using: &generator) : 0)
            }
        }
    }

    mutating func fill(x: Int, y: Int, width fillWidth: Int, height fillHeight: Int, blue: UInt8, green: UInt8, red: UInt8) {
        for row in y..<(y + fillHeight) {
            for column in x..<(x + fillWidth) {
                let offset = (row * width + column) * 4
                pixels[offset] = blue
                pixels[offset + 1] = green
                pixels[offset + 2] = red
            }
        }
    }

    /// A run of 6 × 10 pixel blobs, dark on whatever is there.
    mutating func glyphs(x: Int, y: Int, count: Int, seed: UInt64) {
        var generator = SeededGenerator(state: seed)
        for glyph in 0..<count {
            for row in 0..<10 {
                let mask = generator.next()
                for column in 0..<6 where mask >> UInt64(column) & 1 == 1 {
                    let offset = ((y + row) * width + x + glyph * 9 + column) * 4
                    pixels[offset] = 40
                    pixels[offset + 1] = 40
                    pixels[offset + 2] = 40
                }
            }
        }
    }

    /// What a window `frameHeight` rows tall shows with the page scrolled to `offset`: optionally
    /// under a fixed header and above a fixed footer, with a scroll bar knob at the right edge.
    /// Past the end of the page there is bare background, as when the content overshoots.
    func frame(at offset: Int, height frameHeight: Int, header: Int = 0, footer: Int = 0) -> [UInt8] {
        var out = [UInt8](repeating: 255, count: width * frameHeight * 4)
        let available = min(frameHeight, height - offset)
        out.replaceSubrange(0..<(available * width * 4), with: pixels[(offset * width * 4)..<((offset + available) * width * 4)])
        func bar(rows: Range<Int>, step: Int) {
            for y in rows {
                for x in 0..<width {
                    let value: UInt8 = (x / step + y / 3) % 2 == 0 ? 200 : 226
                    let index = (y * width + x) * 4
                    out[index] = value
                    out[index + 1] = value
                    out[index + 2] = value
                }
            }
        }
        bar(rows: 0..<header, step: 7)
        bar(rows: (frameHeight - footer)..<frameHeight, step: 11)
        let track = frameHeight - header - footer - 30
        let knob = header + min(offset, height - frameHeight) * track / max(height - frameHeight, 1)
        for y in knob..<(knob + 30) {
            for x in (width - 8)..<(width - 3) {
                let index = (y * width + x) * 4
                out[index] = 120
                out[index + 1] = 120
                out[index + 2] = 120
            }
        }
        return out
    }
}

private struct Stitched {
    var steps: [ScrollStitcher.Step]
    var width: Int
    var rows: Int
    var pixels: [UInt8]

    /// Rows of the result that differ from `expected`, leaving out the columns where the scroll bar is.
    func differingRows(from expected: [UInt8]) -> Int {
        guard expected.count == pixels.count else { return -1 }
        var count = 0
        for y in 0..<rows {
            let start = y * width * 4
            if pixels[start..<(start + (width - width / 12) * 4)] != expected[start..<(start + (width - width / 12) * 4)] {
                count += 1
            }
        }
        return count
    }
}

private func stitch(
    _ frames: [[UInt8]], width: Int, height: Int, maximumHeight: Int = 30_000
) -> Stitched {
    let stitcher = ScrollStitcher(width: width, height: height, maximumHeight: maximumHeight)
    var steps: [ScrollStitcher.Step] = []
    for frame in frames {
        frame.withUnsafeBytes { steps.append(stitcher.add($0.baseAddress!, bytesPerRow: width * 4)) }
    }
    guard let image = stitcher.finish(), let data = image.dataProvider?.data as Data? else {
        return Stitched(steps: steps, width: width, rows: 0, pixels: [])
    }
    return Stitched(steps: steps, width: image.width, rows: image.height, pixels: [UInt8](data))
}

/// Scroll positions from the top to the bottom of a page, now and then a little way back up.
private func scrollOffsets(pageHeight: Int, frameHeight: Int, maximumStep: Int, seed: UInt64) -> [Int] {
    var generator = SeededGenerator(state: seed)
    var offsets = [0]
    let last = pageHeight - frameHeight
    while offsets[offsets.count - 1] < last {
        let next = min(offsets[offsets.count - 1] + Int.random(in: 3...maximumStep, using: &generator), last)
        offsets.append(next)
        if offsets.count % 7 == 0, next < last {
            offsets.append(next - Int.random(in: 5...min(next, 60), using: &generator))
        }
    }
    return offsets
}

@Suite struct ScrollStitcherTests {
    private let width = 400
    private let frameHeight = 360

    @Test func aScrolledPageComesOutRowForRow() {
        let page = TestPage(width: width, height: 4000, seed: 7)
        let offsets = scrollOffsets(pageHeight: page.height, frameHeight: frameHeight, maximumStep: 180, seed: 1)
        let result = stitch(offsets.map { page.frame(at: $0, height: frameHeight) }, width: width, height: frameHeight)
        #expect(!result.steps.contains(.unmatched))
        #expect(result.rows == page.height)
        #expect(result.differingRows(from: page.pixels) == 0)
    }

    @Test func aFixedHeaderAndFooterAppearOnce() {
        let page = TestPage(width: width, height: 4000, seed: 11)
        let header = 40, footer = 24
        let offsets = scrollOffsets(pageHeight: page.height, frameHeight: frameHeight, maximumStep: 150, seed: 2)
        let frames = offsets.map { page.frame(at: $0, height: frameHeight, header: header, footer: footer) }
        let result = stitch(frames, width: width, height: frameHeight)

        // The header as the first frame showed it, the page between, the footer as the last one did.
        var expected = page.pixels
        expected.replaceSubrange(0..<(header * width * 4), with: frames[0][0..<(header * width * 4)])
        let last = frames[frames.count - 1]
        expected.replaceSubrange(((page.height - footer) * width * 4)..., with: last[((frameHeight - footer) * width * 4)...])
        #expect(!result.steps.contains(.unmatched))
        #expect(result.rows == page.height)
        #expect(result.differingRows(from: expected) == 0)
    }

    @Test func rowsThatRepeatDoNotConfuseIt() {
        let page = TestPage(width: width, height: 3000, seed: 3, repeating: true)
        let offsets = scrollOffsets(pageHeight: page.height, frameHeight: frameHeight, maximumStep: 150, seed: 3)
        let result = stitch(offsets.map { page.frame(at: $0, height: frameHeight) }, width: width, height: frameHeight)
        #expect(!result.steps.contains(.unmatched))
        #expect(result.rows == page.height)
        #expect(result.differingRows(from: page.pixels) == 0)
    }

    @Test func aJumpTooFarIsLeftOutUntilTheFramesMeetAgain() {
        let page = TestPage(width: width, height: 2400, seed: 5)
        // 100 → 640 has no rows in common; 150 is back within reach of 100.
        let offsets = [0, 50, 100, 640, 150, 300, 450, 600, 760, 900, 1050, 1200, 1350, 1500, 1650, 1800, 1950, 2040]
        let result = stitch(offsets.map { page.frame(at: $0, height: frameHeight) }, width: width, height: frameHeight)
        #expect(result.steps[3] == .unmatched)
        #expect(result.steps.filter { $0 == .unmatched }.count == 1)
        #expect(result.rows == page.height)
        #expect(result.differingRows(from: page.pixels) == 0)
    }

    @Test func aPictureThatLoadsLateIsTakenAsItLooksInTheEnd() {
        // The same page twice: with an empty grey box, and with a picture in it.
        var empty = TestPage(width: width, height: 1960, seed: 9)
        empty.fill(x: 30, y: 500, width: 300, height: 200, blue: 235, green: 235, red: 235)
        var loaded = empty
        var generator = SeededGenerator(state: 77)
        for row in 500..<700 {
            for column in stride(from: 30, to: 330, by: 10) {
                loaded.fill(
                    x: column, y: row, width: 10, height: 1,
                    blue: .random(in: 0...255, using: &generator), green: .random(in: 0...255, using: &generator),
                    red: .random(in: 0...255, using: &generator)
                )
            }
        }
        // It loads while the page stands still at 300, with the box half in view…
        var frames = stride(from: 0, through: 300, by: 50).map { empty.frame(at: $0, height: frameHeight) }
        frames.append(loaded.frame(at: 300, height: frameHeight))
        frames += stride(from: 350, through: 1600, by: 50).map { loaded.frame(at: $0, height: frameHeight) }
        let still = stitch(frames, width: width, height: frameHeight)
        #expect(!still.steps.contains(.unmatched))
        #expect(still.rows == loaded.height)
        #expect(still.differingRows(from: loaded.pixels) == 0)

        // …or between two frames while the page is moving. (Rows keep the look they had half-way
        // up the frame, so the box must still be below that line when the picture arrives.)
        frames = stride(from: 0, through: 250, by: 50).map { empty.frame(at: $0, height: frameHeight) }
        frames += stride(from: 300, through: 1600, by: 50).map { loaded.frame(at: $0, height: frameHeight) }
        let moving = stitch(frames, width: width, height: frameHeight)
        #expect(!moving.steps.contains(.unmatched))
        #expect(moving.differingRows(from: loaded.pixels) == 0)
    }

    @Test func theOvershootAtTheEndOfAPageIsDropped() {
        let page = TestPage(width: width, height: 1800, seed: 13)
        let last = page.height - frameHeight
        var offsets = Array(stride(from: 0, to: last, by: 60)) + [last]
        // Past the end and back, as a trackpad scroll does.
        offsets += [last + 25, last + 50, last + 64, last + 40, last + 12, last]
        let result = stitch(offsets.map { page.frame(at: $0, height: frameHeight) }, width: width, height: frameHeight)
        #expect(result.rows == page.height)
        #expect(result.differingRows(from: page.pixels) == 0)
    }

    @Test func thePictureStopsGrowingAtTheLimit() {
        let page = TestPage(width: width, height: 3000, seed: 17)
        let offsets = Array(stride(from: 0, through: page.height - frameHeight, by: 70))
        let result = stitch(
            offsets.map { page.frame(at: $0, height: frameHeight) }, width: width, height: frameHeight, maximumHeight: 1000
        )
        #expect(result.steps.last == .full)
        #expect(result.rows == 1000)
        #expect(result.differingRows(from: Array(page.pixels[0..<(1000 * width * 4)])) == 0)
    }

    @Test func withoutScrollingTheResultIsTheFirstFrame() {
        let page = TestPage(width: width, height: 1000, seed: 19)
        let frame = page.frame(at: 120, height: frameHeight)
        let result = stitch([frame, frame, frame], width: width, height: frameHeight)
        #expect(result.steps == [.unchanged, .unchanged, .unchanged])
        #expect(result.rows == frameHeight)
        #expect(result.pixels == frame)
    }

    @Test func thePreviewShowsTheLowerEnd() throws {
        let page = TestPage(width: width, height: 2000, seed: 23)
        let stitcher = ScrollStitcher(width: width, height: frameHeight)
        for offset in stride(from: 0, through: 1200, by: 80) {
            page.frame(at: offset, height: frameHeight).withUnsafeBytes { _ = stitcher.add($0.baseAddress!, bytesPerRow: width * 4) }
        }
        #expect(stitcher.stitchedHeight == 1200 + frameHeight)
        let preview = try #require(stitcher.preview(width: 100, height: 200))
        #expect(preview.width == 100)
        #expect(preview.height == 200)
        // A short picture gives a short preview.
        let short = ScrollStitcher(width: width, height: frameHeight)
        page.frame(at: 0, height: frameHeight).withUnsafeBytes { _ = short.add($0.baseAddress!, bytesPerRow: width * 4) }
        #expect(short.preview(width: 100, height: 200)?.height == 90)
    }
}

@Suite struct TextLayoutTests {
    private func fragment(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat = 100, _ height: CGFloat = 20) -> TextFragment {
        TextFragment(text: text, box: CGRect(x: x, y: y, width: width, height: height))
    }

    @Test func fragmentsAreReadTopToBottomAndLeftToRight() {
        let text = TextLayout.compose([
            fragment("world", 140, 31), fragment("second line", 10, 62), fragment("Hello", 10, 30),
        ])
        #expect(text == "Hello world\nsecond line")
    }

    @Test func aGapOfALineStartsANewParagraph() {
        let text = TextLayout.compose([
            fragment("one", 10, 0), fragment("two", 10, 30), fragment("three", 10, 90), fragment("  ", 10, 150),
        ])
        #expect(text == "one\ntwo\n\nthree")
        #expect(TextLayout.compose([]) == "")
    }

    @Test func mergingJoinsChineseDirectlyAndLatinWithASpace() {
        #expect(TextLayout.mergingLines("长截图需要处理\n滚动拼接。") == "长截图需要处理滚动拼接。")
        #expect(TextLayout.mergingLines("The quick brown\nfox jumps") == "The quick brown fox jumps")
        #expect(TextLayout.mergingLines("使用 MoShot\n截图") == "使用 MoShot截图")
        #expect(TextLayout.mergingLines("first\nparagraph\n\n第二\n段") == "first paragraph\n\n第二段")
    }

    @Test func charactersAreCountedWithoutWhiteSpace() {
        #expect(TextLayout.characterCount("Sun Dec 6\n17:15") == 12)
        #expect(TextLayout.characterCount("  \n") == 0)
    }

    @MainActor @Test func theResultPanelGoesBelowTheSelectionOrAboveOrStaysOnScreen() {
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 400, height: 200)
        // Room below (AppKit coordinates: below means a smaller y).
        #expect(TextResultPanelController.frame(size: size, anchor: CGRect(x: 100, y: 400, width: 300, height: 100), visible: visible)
            == CGRect(x: 100, y: 190, width: 400, height: 200))
        // No room below: above.
        #expect(TextResultPanelController.frame(size: size, anchor: CGRect(x: 100, y: 100, width: 300, height: 100), visible: visible)
            == CGRect(x: 100, y: 210, width: 400, height: 200))
        // Neither, and too far right: wherever it is wholly visible.
        let cornered = TextResultPanelController.frame(size: size, anchor: CGRect(x: 800, y: 0, width: 200, height: 800), visible: visible)
        #expect(visible.contains(cornered))
    }
}

@Suite struct ScrollCaptureLayoutTests {
    @MainActor @Test func thePreviewGoesRightOfTheRegionOrLeftOrNowhere() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let width = ScrollCaptureHUDController.previewWidth
        // Room on the right.
        let right = ScrollCaptureHUDController.previewFrame(selection: CGRect(x: 200, y: 100, width: 600, height: 500), bounds: bounds)
        #expect(right?.minX ?? 0 > 800)
        #expect(right?.minY == 100 && right?.height == 500)
        #expect((right?.width ?? 0) >= width)
        // The region reaches the right edge: on the left.
        let left = ScrollCaptureHUDController.previewFrame(selection: CGRect(x: 700, y: 100, width: 740, height: 500), bounds: bounds)
        #expect(left?.maxX ?? 1440 < 700)
        // The region is as wide as the screen: no preview.
        #expect(ScrollCaptureHUDController.previewFrame(selection: CGRect(x: 0, y: 100, width: 1440, height: 500), bounds: bounds) == nil)
        // Too short to show anything.
        #expect(ScrollCaptureHUDController.previewFrame(selection: CGRect(x: 200, y: 100, width: 600, height: 60), bounds: bounds) == nil)
    }
}
