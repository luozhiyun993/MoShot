import AppKit
import Carbon.HIToolbox
import Foundation
import ImageIO
import Testing
@testable import MoShot

private func rectangle(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> Annotation {
    Annotation(kind: .rectangle, style: AnnotationStyle(), start: CGPoint(x: x, y: y), end: CGPoint(x: x + width, y: y + height))
}

@Suite struct AnnotationDocumentTests {
    @Test func addingCanBeUndoneAndRedone() {
        var document = AnnotationDocument()
        let first = rectangle(0, 0, 10, 10)
        let second = rectangle(20, 20, 10, 10)
        document.perform { $0.add(first) }
        document.perform { $0.add(second) }
        #expect(document.items == [first, second])

        document.undo()
        #expect(document.items == [first])
        #expect(document.canRedo)
        document.redo()
        #expect(document.items == [first, second])
        #expect(!document.canRedo)
    }

    @Test func aDragIsOneUndoStep() {
        var document = AnnotationDocument()
        var item = rectangle(0, 0, 10, 10)
        document.perform { $0.add(item) }

        document.begin()
        for step in 1...20 {
            item.translate(dx: 1, dy: 0)
            document.update(item)
            #expect(document.items[0].start.x == CGFloat(step))
        }
        document.commit()

        document.undo()
        #expect(document.items[0].start.x == 0)
        document.undo()
        #expect(document.isEmpty)
        #expect(!document.canUndo)
    }

    @Test func aNewChangeDropsTheRedoHistory() {
        var document = AnnotationDocument()
        document.perform { $0.add(rectangle(0, 0, 10, 10)) }
        document.undo()
        document.perform { $0.add(rectangle(5, 5, 10, 10)) }
        #expect(!document.canRedo)
        #expect(document.items.count == 1)
    }

    @Test func rollbackAndEmptyTransactionsLeaveNoUndoStep() {
        var document = AnnotationDocument()
        document.begin()
        document.add(rectangle(0, 0, 1, 1))
        document.rollback()
        #expect(document.isEmpty)
        #expect(!document.canUndo)

        document.begin()
        document.commit()
        #expect(!document.canUndo)
    }

    @Test func deletingAndEditingAreUndoable() {
        var document = AnnotationDocument()
        var item = rectangle(0, 0, 10, 10)
        document.perform { $0.add(item) }
        item.style.filled = true
        document.perform { $0.update(item) }
        document.perform { $0.remove(item.id) }
        #expect(document.isEmpty)
        document.undo()
        #expect(document.items.first?.style.filled == true)
        document.undo()
        #expect(document.items.first?.style.filled == false)
    }

    @Test func numbersContinueFromTheHighestOnePresent() {
        var document = AnnotationDocument()
        #expect(document.nextNumber == 1)
        var marker = Annotation(kind: .number, style: AnnotationStyle())
        marker.number = 1
        document.perform { $0.add(marker) }
        var second = Annotation(kind: .number, style: AnnotationStyle())
        second.number = 2
        document.perform { $0.add(second) }
        #expect(document.nextNumber == 3)
        document.perform { $0.remove(second.id) }
        #expect(document.nextNumber == 2)
    }

    @Test func theLastDrawnAnnotationIsOnTop() {
        var document = AnnotationDocument()
        var below = rectangle(0, 0, 40, 40)
        below.style.filled = true
        var above = rectangle(10, 10, 40, 40)
        above.style.filled = true
        document.perform { $0.add(below); $0.add(above) }
        #expect(document.topmost(at: CGPoint(x: 20, y: 20))?.id == above.id)
        #expect(document.topmost(at: CGPoint(x: 1, y: 1))?.id == below.id)
        #expect(document.topmost(at: CGPoint(x: 200, y: 200)) == nil)
    }
}

@Suite struct AnnotationGeometryTests {
    @Test func aHollowShapeIsHitOnlyOnItsOutline() {
        let hollow = rectangle(0, 0, 100, 100)
        #expect(hollow.hitTest(CGPoint(x: 1, y: 50)))
        #expect(!hollow.hitTest(CGPoint(x: 50, y: 50)))
        var filled = hollow
        filled.style.filled = true
        #expect(filled.hitTest(CGPoint(x: 50, y: 50)))

        let ring = Annotation(kind: .ellipse, style: AnnotationStyle(), start: .zero, end: CGPoint(x: 100, y: 60))
        #expect(ring.hitTest(CGPoint(x: 50, y: 0)))
        #expect(!ring.hitTest(CGPoint(x: 50, y: 30)))
    }

    @Test func linesAreHitNearTheStroke() {
        let line = Annotation(kind: .line, style: AnnotationStyle(), start: .zero, end: CGPoint(x: 100, y: 0))
        #expect(line.hitTest(CGPoint(x: 50, y: 4)))
        #expect(!line.hitTest(CGPoint(x: 50, y: 30)))
        #expect(!line.hitTest(CGPoint(x: 130, y: 0)))
    }

    @Test func shiftSnapsToSquaresAndToMultiplesOf45Degrees() {
        let square = Annotation.snappedToSquare(CGPoint(x: 30, y: -10), from: .zero)
        #expect(square == CGPoint(x: 30, y: -30))

        let flat = Annotation.snappedToAngle(CGPoint(x: 100, y: 8), from: .zero)
        #expect(abs(flat.y) < 0.001)
        let diagonal = Annotation.snappedToAngle(CGPoint(x: 50, y: 60), from: .zero)
        #expect(abs(diagonal.x - diagonal.y) < 0.001)
        let upright = Annotation.snappedToAngle(CGPoint(x: 50, y: 60), from: .zero, axesOnly: true)
        #expect(abs(upright.x) < 0.001)
    }

    @Test func slipsOfTheMouseAreRecognised() {
        #expect(rectangle(0, 0, 2, 40).isDegenerate)
        #expect(!rectangle(0, 0, 20, 40).isDegenerate)
        var text = Annotation(kind: .text, style: AnnotationStyle())
        text.text = "  \n"
        #expect(text.isDegenerate)
    }

    @Test func movingAHandleReshapesTheAnnotation() {
        var box = rectangle(10, 10, 50, 50)
        box.moveHandle(2, to: CGPoint(x: 100, y: 80))
        #expect(box.rect == CGRect(x: 10, y: 10, width: 90, height: 70))
        box.moveHandle(0, to: CGPoint(x: 0, y: 0))
        #expect(box.rect == CGRect(x: 0, y: 0, width: 100, height: 80))
    }
}

@Suite struct ToolOptionsTests {
    @Test func eachToolRemembersItsOwnColourAndWidth() {
        var options = ToolOptions()
        #expect(options.colorIndex(for: .highlighter) == 2)
        options.setColorIndex(4, for: .pen)
        options.setWidthIndex(2, for: .pen)
        #expect(options.colorIndex(for: .pen) == 4)
        #expect(options.colorIndex(for: .arrow) == 0)
        #expect(options.style(for: .pen).lineWidth == AnnotationStyle.lineWidths[2])
        #expect(options.style(for: .arrow).lineWidth == AnnotationStyle.lineWidths[1])
    }

    @Test func variantsDecideWhatAToolDraws() {
        var options = ToolOptions()
        #expect(options.kind(for: .shape) == .rectangle)
        options.shapeIsEllipse = true
        options.arrowIsLine = true
        options.mosaicRect = true
        #expect(options.kind(for: .shape) == .ellipse)
        #expect(options.kind(for: .arrow) == .line)
        #expect(options.kind(for: .mosaic) == .mosaicRect)
        #expect(options.kind(for: .eraser) == nil)
    }

    @Test func aSelectedAnnotationShowsItsOwnStyle() {
        var style = AnnotationStyle()
        style.color = RGBAColor.presets[4]
        style.lineWidth = AnnotationStyle.lineWidths[0]
        style.filled = true
        let ellipse = Annotation(kind: .ellipse, style: style)

        var options = ToolOptions()
        options.adopt(from: ellipse)
        #expect(options.colorIndex(for: .shape) == 4)
        #expect(options.widthIndex(for: .shape) == 0)
        #expect(options.shapeIsEllipse)
        #expect(options.shapeFilled)
    }

    @Test func optionsSurviveEncoding() throws {
        var options = ToolOptions()
        options.setColorIndex(5, for: .text)
        options.mosaicBlur = true
        let decoded = try JSONDecoder().decode(ToolOptions.self, from: JSONEncoder().encode(options))
        #expect(decoded == options)
    }
}

@Suite struct ShortcutMapTests {
    private let command = UInt32(cmdKey)

    @Test func defaultsCoverTheDesign() {
        let map = ShortcutMap()
        #expect(map.combo(for: .screenshot)?.displayString == "⌃⌘S")
        #expect(map.combo(for: .pinClipboard)?.displayString == "⌃⌘V")
        #expect(map.combo(for: .togglePins) == nil)
        #expect(map.combo(for: .toolRectangle)?.displayString == "R")
        #expect(map.combo(for: .redo)?.displayString == "⇧⌘Z")
        #expect(map.combo(for: .pinClose)?.displayString == "⌘W")
    }

    @Test func defaultsDoNotClashWithinAGroup() {
        let map = ShortcutMap()
        for group in ShortcutGroup.allCases {
            let combos = ShortcutAction.actions(in: group).compactMap { map.combo(for: $0) }
            let distinct = Set(combos.map { $0.displayString }).count
            #expect(distinct == combos.count)
            let reserved = combos.filter { $0.isReservedLocalKey }
            #expect(reserved.isEmpty)
        }
        let global = ShortcutAction.actions(in: .global).compactMap { map.combo(for: $0) }
        let invalid = global.filter { !$0.isValidGlobalShortcut }
        #expect(invalid.isEmpty)
    }

    @Test func aShortcutCanBeChangedRemovedAndReset() {
        var map = ShortcutMap()
        let key = KeyCombo(keyCode: UInt32(kVK_ANSI_B), modifiers: 0)
        map.set(key, for: .toolPen)
        #expect(map.combo(for: .toolPen) == key)
        #expect(map.action(matching: key, in: .screenshot) == .toolPen)
        #expect(!map.isDefault(.toolPen))

        map.set(nil, for: .toolEraser)
        #expect(map.combo(for: .toolEraser) == nil)
        #expect(map.isCleared(.toolEraser))

        map.reset(.screenshot)
        #expect(map.isDefault(.toolPen))
        #expect(map.combo(for: .toolEraser) != nil)
    }

    @Test func conflictsAreFoundOnlyInsideTheSameGroup() {
        let map = ShortcutMap()
        let commandC = KeyCombo(keyCode: UInt32(kVK_ANSI_C), modifiers: command)
        #expect(map.conflict(for: commandC, assigningTo: .save) == .copy)
        #expect(map.conflict(for: commandC, assigningTo: .copy) == nil)
        #expect(map.conflict(for: commandC, assigningTo: .pinSave) == .pinCopy)
    }

    @Test func fixedKeysCannotBeTaken() {
        #expect(KeyCombo(keyCode: UInt32(kVK_Escape), modifiers: 0).isReservedLocalKey)
        #expect(KeyCombo(keyCode: UInt32(kVK_LeftArrow), modifiers: UInt32(shiftKey)).isReservedLocalKey)
        #expect(!KeyCombo(keyCode: UInt32(kVK_Return), modifiers: command).isReservedLocalKey)
    }
}

@Suite @MainActor struct ScreenshotSettingsTests {
    private func freshDefaults() -> UserDefaults {
        let name = "MoShotTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func defaultsMatchTheDesign() {
        let settings = AppSettings(defaults: freshDefaults())
        #expect(settings.screenshotFormat == .png)
        #expect(!settings.screenshotSaveAt1x)
        #expect(settings.showMagnifier)
        #expect(settings.smartDetect)
        #expect(!settings.enterCopiesAndSaves)
        #expect(settings.showCardAfterSave)
        #expect(settings.pinShadow)
        #expect(settings.pinsInRecordings)
        #expect(settings.screenshotDirectory.path.hasSuffix("Pictures/MoShot"))
    }

    @Test func shortcutsAndToolOptionsPersist() {
        let defaults = freshDefaults()
        let first = AppSettings(defaults: defaults)
        let key = KeyCombo(keyCode: UInt32(kVK_ANSI_X), modifiers: UInt32(cmdKey | controlKey))
        first.setCombo(key, for: .screenshot)
        first.setCombo(nil, for: .pinClipboard)
        var options = first.toolOptions
        options.setColorIndex(3, for: .arrow)
        first.toolOptions = options

        let second = AppSettings(defaults: defaults)
        #expect(second.combo(for: .screenshot) == key)
        #expect(second.combo(for: .pinClipboard) == nil)
        #expect(second.toolOptions.colorIndex(for: .arrow) == 3)
    }

    @Test func theRecordingShortcutFollowsTheSameRules() {
        let defaults = freshDefaults()
        let settings = AppSettings(defaults: defaults)
        #expect(settings.combo(for: .record) == .defaultRecord)

        settings.setCombo(nil, for: .record)
        #expect(settings.combo(for: .record) == nil)
        #expect(AppSettings(defaults: defaults).combo(for: .record) == nil)

        let key = KeyCombo(keyCode: UInt32(kVK_ANSI_6), modifiers: UInt32(cmdKey | shiftKey))
        settings.setCombo(key, for: .record)
        #expect(settings.hotkey == key)
        #expect(AppSettings(defaults: defaults).combo(for: .record) == key)

        settings.resetShortcuts(in: .global)
        #expect(settings.isDefaultShortcut(.record))
    }

    @Test func conflictsSeeTheRecordingShortcutToo() {
        let settings = AppSettings(defaults: freshDefaults())
        #expect(settings.conflict(for: .defaultRecord, assigningTo: .screenshot) == .record)
        #expect(settings.action(matching: .defaultRecord, in: .global) == .record)
    }
}

@Suite struct TargetDetectorTests {
    private let display = CGRect(x: 0, y: 0, width: 1000, height: 800)

    private func window(_ id: CGWindowID, _ frame: CGRect, layer: Int = 0, owner: String = "App") -> WindowSnapshot {
        WindowSnapshot(windowID: id, processID: 1, layer: layer, frame: frame, owner: owner)
    }

    @Test func theFrontWindowUnderThePointerIsTheDefault() {
        let detector = TargetDetector(windows: [
            window(1, CGRect(x: 100, y: 100, width: 300, height: 200), owner: "Front"),
            window(2, CGRect(x: 50, y: 50, width: 600, height: 500), owner: "Back"),
        ], displays: [display])

        let chain = detector.chain(at: CGPoint(x: 150, y: 150))
        #expect(chain.map(\.kind) == [.screen, .window])
        #expect(chain.last?.name == "Front")
        #expect(TargetDetector.defaultLevel(in: chain) == 1)

        let behind = detector.chain(at: CGPoint(x: 500, y: 400))
        #expect(behind.last?.name == "Back")
    }

    @Test func theDesktopSelectsTheWholeScreen() {
        let detector = TargetDetector(windows: [window(1, CGRect(x: 100, y: 100, width: 300, height: 200))], displays: [display])
        let chain = detector.chain(at: CGPoint(x: 900, y: 700))
        #expect(chain.map(\.kind) == [.screen])
        #expect(chain.first?.rect == display)
        #expect(TargetDetector.defaultLevel(in: chain) == 0)
    }

    @Test func windowsAreClippedToTheScreen() {
        let detector = TargetDetector(windows: [window(1, CGRect(x: 800, y: 600, width: 400, height: 400))], displays: [display])
        #expect(detector.chain(at: CGPoint(x: 900, y: 700)).last?.rect == CGRect(x: 800, y: 600, width: 200, height: 200))
    }

    @Test func menusAndTheDockCountButScreenWideLayersDoNot() {
        let detector = TargetDetector(windows: [
            window(1, CGRect(x: 0, y: 0, width: 1000, height: 800), layer: 25, owner: "Overlay"),
            window(2, CGRect(x: 300, y: 720, width: 400, height: 80), layer: 20, owner: "Dock"),
            window(3, CGRect(x: 10, y: 30, width: 200, height: 300), layer: 101, owner: "Menu"),
            window(4, CGRect(x: 0, y: 0, width: 8, height: 8), owner: "Dot"),
            window(5, CGRect(x: 0, y: 0, width: 500, height: 500), layer: 2000, owner: "Cursor"),
        ], displays: [display])

        #expect(detector.windows.map(\.owner) == ["Dock", "Menu"])
        #expect(detector.chain(at: CGPoint(x: 400, y: 750)).last?.name == "Dock")
        #expect(detector.chain(at: CGPoint(x: 50, y: 100)).last?.name == "Menu")
    }

    @Test func aPointOffEveryDisplayHasNoTargets() {
        let detector = TargetDetector(windows: [], displays: [display])
        #expect(detector.chain(at: CGPoint(x: -50, y: 10)).isEmpty)
    }
}

@Suite @MainActor struct ScreenshotRenderingTests {
    /// A 200 × 100 point screen at 2x: left half red, right half blue.
    private func screen() -> CGImage {
        let context = CGContext(
            data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 200, y: 0, width: 200, height: 200))
        return context.makeImage()!
    }

    /// The colour of one pixel, counted from the top-left.
    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(x: -CGFloat(x), y: -CGFloat(image.height - 1 - y), width: CGFloat(image.width), height: CGFloat(image.height)))
        return bytes
    }

    @Test func theSelectionIsCutOutAtNativePixels() throws {
        let shot = try #require(ScreenshotRenderer.render(
            base: screen(), canvasSize: CGSize(width: 200, height: 100),
            selection: CGRect(x: 90, y: 10, width: 20, height: 30), items: [], mosaic: nil, outputScale: 2
        ))
        #expect(shot.image.width == 40)
        #expect(shot.image.height == 60)
        #expect(shot.pointSize == CGSize(width: 20, height: 30))
        #expect(pixel(shot.image, 5, 5) == [255, 0, 0, 255])
        #expect(pixel(shot.image, 30, 5) == [0, 0, 255, 255])
    }

    @Test func oneTimesOutputHalvesThePixels() throws {
        let shot = try #require(ScreenshotRenderer.render(
            base: screen(), canvasSize: CGSize(width: 200, height: 100),
            selection: CGRect(x: 0, y: 0, width: 200, height: 100), items: [], mosaic: nil, outputScale: 1
        ))
        #expect(shot.image.width == 200)
        #expect(shot.image.height == 100)
    }

    @Test func annotationsLandWhereTheyWereDrawn() throws {
        var style = AnnotationStyle()
        style.color = RGBAColor(red: 0, green: 1, blue: 0)
        style.filled = true
        // In screen points: a green block in the top-left quarter of the selection.
        let block = Annotation(kind: .rectangle, style: style, start: CGPoint(x: 100, y: 20), end: CGPoint(x: 110, y: 30))
        let shot = try #require(ScreenshotRenderer.render(
            base: screen(), canvasSize: CGSize(width: 200, height: 100),
            selection: CGRect(x: 100, y: 20, width: 40, height: 40), items: [block], mosaic: nil, outputScale: 2
        ))
        #expect(pixel(shot.image, 10, 10) == [0, 255, 0, 255])
        #expect(pixel(shot.image, 60, 10) == [0, 0, 255, 255])
        #expect(pixel(shot.image, 10, 60) == [0, 0, 255, 255])
    }

    @Test func annotationsOutsideTheSelectionAreCutOff() throws {
        var style = AnnotationStyle()
        style.color = RGBAColor(red: 0, green: 1, blue: 0)
        style.filled = true
        let outside = Annotation(kind: .rectangle, style: style, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 50, y: 50))
        let shot = try #require(ScreenshotRenderer.render(
            base: screen(), canvasSize: CGSize(width: 200, height: 100),
            selection: CGRect(x: 120, y: 20, width: 40, height: 40), items: [outside], mosaic: nil, outputScale: 2
        ))
        #expect(pixel(shot.image, 2, 2) == [0, 0, 255, 255])
    }

    @Test func mosaicHidesWhatIsUnderIt() throws {
        let base = screen()
        let provider = MosaicProvider(image: base, scale: 2)
        // Across the red/blue boundary at pixel 200, which is not on the 24-pixel block grid:
        // the block that straddles it takes one colour, so the boundary moves.
        let patch = Annotation(kind: .mosaicRect, style: AnnotationStyle(), start: CGPoint(x: 80, y: 10), end: CGPoint(x: 120, y: 90))
        let shot = try #require(ScreenshotRenderer.render(
            base: base, canvasSize: CGSize(width: 200, height: 100),
            selection: CGRect(x: 0, y: 0, width: 200, height: 100), items: [patch], mosaic: provider, outputScale: 2
        ))
        let changed = (192..<216).filter { pixel(shot.image, $0, 100) != pixel(base, $0, 100) }
        #expect(!changed.isEmpty)
        let row = (192..<216).map { pixel(shot.image, $0, 100) }
        #expect(Set(row).count == 1)
        #expect(pixel(shot.image, 10, 100) == [255, 0, 0, 255])
        #expect(pixel(shot.image, 390, 100) == [0, 0, 255, 255])
    }

    @Test func filesCarryTheScaleAsResolution() throws {
        let shot = try #require(ScreenshotRenderer.render(
            base: screen(), canvasSize: CGSize(width: 200, height: 100),
            selection: CGRect(x: 0, y: 0, width: 50, height: 50), items: [], mosaic: nil, outputScale: 2
        ))
        for format in ScreenshotFormat.allCases {
            let data = try #require(ImageWriter.data(for: shot, format: format))
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            #expect(properties[kCGImagePropertyPixelWidth] as? Int == 100)
            #expect(properties[kCGImagePropertyDPIWidth] as? Double == 144)
        }
    }

    @Test func savingNeverReplacesAnExistingFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MoShotTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let shot = RenderedScreenshot(image: screen(), scale: 2)
        let first = try ImageWriter.save(shot, format: .png, directory: directory, baseName: "shot")
        let second = try ImageWriter.save(shot, format: .png, directory: directory, baseName: "shot")
        #expect(first.lastPathComponent == "shot.png")
        #expect(second.lastPathComponent == "shot 2.png")
    }

    @Test func copyingPutsThePictureItselfOnTheClipboard() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("io.github.luozhiyun993.moshot.tests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let shot = RenderedScreenshot(image: screen(), scale: 2)
        #expect(ImageWriter.copy(shot, to: pasteboard))
        #expect(pasteboard.data(forType: .png) != nil)
        #expect(pasteboard.data(forType: .tiff) != nil)

        let back = try #require(ImageWriter.imageFromPasteboard(pasteboard))
        #expect(back.image.width == 400)
        #expect(back.pointSize == CGSize(width: 200, height: 100))
    }

    @Test func aClipboardWithoutAPictureGivesNothing() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("io.github.luozhiyun993.moshot.tests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("just text", forType: .string)
        #expect(ImageWriter.imageFromPasteboard(pasteboard) == nil)
    }

    @Test func theMagnifierReadsThePixelUnderThePointer() throws {
        let sampler = try #require(PixelSampler(image: screen(), scale: 2))
        let left = try #require(sampler.sample(at: CGPoint(x: 10, y: 10)))
        #expect(left.colorText(hex: true) == "#FF0000")
        #expect(left.colorText(hex: false) == "255, 0, 0")
        let right = try #require(sampler.sample(at: CGPoint(x: 150, y: 50)))
        #expect(right.colorText(hex: true) == "#0000FF")
        // At the very corner part of the square lies off the screen; that must not crash.
        let corner = try #require(sampler.sample(at: CGPoint(x: 0, y: 0)))
        #expect(corner.colorText(hex: true) == "#FF0000")
        #expect(corner.image.width == PixelSampler.count)
    }
}

@Suite @MainActor struct PinSnappingTests {
    @Test func edgesWithinReachPullTogether() {
        #expect(PinManager.snapOffset(low: 5, high: 105, edges: [0, 1000]) == -5)
        #expect(PinManager.snapOffset(low: 890, high: 994, edges: [0, 1000]) == 6)
        #expect(PinManager.snapOffset(low: 50, high: 150, edges: [0, 1000]) == 0)
    }

    @Test func theNearestEdgeWins() {
        #expect(PinManager.snapOffset(low: 6, high: 103, edges: [0, 100]) == -3)
    }
}
