import AppKit
import Carbon.HIToolbox

/// Shows the frozen screen picture. Not flipped, so the layer's contents are the right way up.
final class FrozenImageView: NSView {
    init(frame: CGRect, image: CGImage) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.contents = image
        layer?.contentsGravity = .resize
        layer?.magnificationFilter = .nearest
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Darkens everything except one rectangle. A shape layer does this on the GPU, so following
/// the pointer costs nothing.
final class DimView: NSView {
    private let shape = CAShapeLayer()
    private var hole: CGRect?

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        shape.fillRule = .evenOdd
        shape.fillColor = NSColor.black.withAlphaComponent(0.4).cgColor
        layer?.addSublayer(shape)
        setHole(nil, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        shape.frame = bounds
        shape.path = path(for: hole)
    }

    /// - Parameter rect: the clear area in flipped coordinates (origin top-left).
    func setHole(_ rect: CGRect?, animated: Bool) {
        guard rect != hole else { return }
        hole = rect
        let target = path(for: rect)
        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let animation = CABasicAnimation(keyPath: "path")
            animation.fromValue = shape.presentation()?.path ?? shape.path
            animation.toValue = target
            animation.duration = 0.08
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            shape.add(animation, forKey: "path")
        } else {
            shape.removeAnimation(forKey: "path")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.path = target
        CATransaction.commit()
    }

    private func path(for rect: CGRect?) -> CGPath {
        let path = CGMutablePath()
        path.addRect(bounds)
        if let rect {
            // Always add a second subpath, even an empty one, so the two shapes can be interpolated.
            path.addRect(CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height))
        } else {
            path.addRect(CGRect(x: bounds.midX, y: bounds.midY, width: 0, height: 0))
        }
        return path
    }
}

/// The text field that appears while typing a text annotation. It grows with its contents.
final class InlineTextView: NSTextView {
    var onFinish: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let code = Int(event.keyCode)
        let isReturn = code == kVK_Return || code == kVK_ANSI_KeypadEnter
        if code == kVK_Escape || (isReturn && event.modifierFlags.contains(.command)) {
            onFinish?()
            return
        }
        super.keyDown(with: event)
    }

    override func didChangeText() {
        super.didChangeText()
        sizeToContents()
    }

    func sizeToContents() {
        guard let layoutManager, let textContainer else { return }
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        let lineHeight = font.map { layoutManager.defaultLineHeight(for: $0) } ?? 20
        setFrameSize(CGSize(width: max(ceil(used.width) + 6, 16), height: max(ceil(used.height), lineHeight)))
    }
}

/// Draws the selection, the annotations and the magnifier over the frozen screen, and turns
/// mouse and key events into changes. Flipped, so its coordinates match the screen picture's.
final class ScreenshotCanvasView: NSView {
    weak var controller: ScreenshotOverlayController?
    var screenIndex = 0

    private enum Drag {
        case none
        /// Mouse is down with no selection yet; a click takes the highlighted target.
        case pending(start: CGPoint)
        case creating(start: CGPoint)
        case movingSelection(grabOffset: CGSize)
        case resizingSelection(OverlayLayout.Handle)
        case drawing(id: UUID, origin: CGPoint)
        case movingAnnotation(id: UUID, last: CGPoint)
        case reshaping(id: UUID, handle: Int)
        case erasing
    }

    private var drag = Drag.none
    /// Where the pointer is; set by the controller when the overlay appears under a still mouse.
    var mousePoint: CGPoint?
    private var trackingArea: NSTrackingArea?
    private var scrollAccumulator: CGFloat = 0

    private var editor: InlineTextView?
    private var editingStyle = AnnotationStyle()
    private var editingID = UUID()

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var isEditingText: Bool { editor != nil }

    private var isDragging: Bool {
        if case .none = drag { return false }
        return true
    }

    // MARK: - Tracking and cursor

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    private func updateCursor(at point: CGPoint) {
        guard let controller, controller.mode == .screenshot,
              let selection = controller.selection(forScreen: screenIndex)
        else {
            NSCursor.crosshair.set()
            return
        }
        if selectedHandle(at: point) != nil || OverlayLayout.handle(at: point, for: selection) != nil {
            NSCursor.crosshair.set()
        } else if controller.tool != .eraser, controller.document.topmost(at: point) != nil {
            NSCursor.openHand.set()
        } else if controller.tool == nil, selection.contains(point) {
            NSCursor.openHand.set()
        } else if controller.tool == .text, selection.contains(point) {
            NSCursor.iBeam.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let controller else { return }

        if let selection = controller.selection(forScreen: screenIndex) {
            context.saveGState()
            context.clip(to: selection)
            AnnotationRenderer.draw(
                controller.document.items, in: context,
                mosaic: controller.mosaic(forScreen: screenIndex), canvasSize: bounds.size
            )
            context.restoreGState()

            drawBorder(selection, in: context, width: 1.5)
            if let selected = controller.document.item(controller.selectedID) {
                drawSelectionChrome(for: selected, in: context)
            }
            if controller.mode == .screenshot {
                drawHandles(OverlayLayout.handlePoints(for: selection).map(\.point), in: context, square: true)
            }
            drawSizeLabel("\(Int(selection.width.rounded())) × \(Int(selection.height.rounded()))", for: selection)
        } else if !controller.hasSelection, let target = controller.hoverTarget(forScreen: screenIndex) {
            drawBorder(target.rect, in: context, width: 2)
            let size = "\(Int(target.rect.width.rounded())) × \(Int(target.rect.height.rounded()))"
            drawSizeLabel(target.name.isEmpty ? size : "\(target.name) · \(size)", for: target.rect)
        }

        guard let mousePoint else { return }
        if !controller.hasSelection {
            drawTopBadge(controller.flashMessage ?? controller.hint)
        } else if let message = controller.flashMessage {
            drawTopBadge(message)
        }
        if showsMagnifier {
            drawMagnifier(at: mousePoint, in: context)
        }
    }

    /// The magnifier helps while the edges of the selection are still moving.
    private var showsMagnifier: Bool {
        guard let controller, controller.mode == .screenshot, controller.settings.showMagnifier else { return false }
        if !controller.hasSelection { return true }
        switch drag {
        case .creating, .resizingSelection: return true
        default: return false
        }
    }

    private func drawBorder(_ rect: CGRect, in context: CGContext, width: CGFloat) {
        // A dark hairline under the coloured line stays visible on any background.
        // The line runs just outside the rectangle, but never off the screen.
        let line = rect.insetBy(dx: -width / 2, dy: -width / 2).intersection(bounds.insetBy(dx: width / 2, dy: width / 2))
        context.setStrokeColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        context.setLineWidth(width + 1.5)
        context.stroke(line)
        context.setStrokeColor(NSColor.controlAccentColor.cgColor)
        context.setLineWidth(width)
        context.stroke(line)
    }

    private func drawHandles(_ points: [CGPoint], in context: CGContext, square: Bool) {
        for point in points {
            let handle = CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
            context.setFillColor(NSColor.white.cgColor)
            context.setStrokeColor(NSColor.controlAccentColor.cgColor)
            context.setLineWidth(1.5)
            if square {
                context.fill(handle)
                context.stroke(handle)
            } else {
                context.fillEllipse(in: handle)
                context.strokeEllipse(in: handle)
            }
        }
    }

    private func drawSelectionChrome(for annotation: Annotation, in context: CGContext) {
        context.saveGState()
        context.setStrokeColor(NSColor.controlAccentColor.cgColor)
        context.setLineWidth(1)
        context.setLineDash(phase: 0, lengths: [4, 3])
        context.stroke(annotation.bounds.insetBy(dx: -3, dy: -3))
        context.restoreGState()
        drawHandles(annotation.handles, in: context, square: false)
    }

    private func badgeAttributes() -> [NSAttributedString.Key: Any] {
        [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white]
    }

    private func drawBadge(_ text: String, at origin: CGPoint) {
        let size = (text as NSString).size(withAttributes: badgeAttributes())
        let frame = CGRect(x: origin.x, y: origin.y, width: ceil(size.width) + 16, height: ceil(size.height) + 8)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: frame, xRadius: 6, yRadius: 6).fill()
        (text as NSString).draw(at: CGPoint(x: frame.minX + 8, y: frame.minY + 4), withAttributes: badgeAttributes())
    }

    private func drawSizeLabel(_ text: String, for rect: CGRect) {
        var origin = CGPoint(x: rect.minX, y: rect.minY - 30)
        if origin.y < 4 {
            origin = CGPoint(x: rect.minX + 6, y: rect.minY + 6)
        }
        drawBadge(text, at: origin)
    }

    private func drawTopBadge(_ text: String) {
        let width = (text as NSString).size(withAttributes: badgeAttributes()).width + 16
        drawBadge(text, at: CGPoint(x: bounds.midX - width / 2, y: 40))
    }

    private func drawMagnifier(at point: CGPoint, in context: CGContext) {
        guard let controller, let sample = controller.sample(at: point, screen: screenIndex) else { return }
        let cell = PixelSampler.cell
        let side = CGFloat(PixelSampler.count) * cell
        let infoHeight: CGFloat = 40
        var origin = CGPoint(x: point.x + 20, y: point.y + 20)
        if origin.x + side > bounds.maxX - 8 { origin.x = point.x - 20 - side }
        if origin.y + side + infoHeight > bounds.maxY - 8 { origin.y = point.y - 20 - side - infoHeight }
        let frame = CGRect(x: origin.x, y: origin.y, width: side, height: side + infoHeight)
        let grid = CGRect(x: origin.x, y: origin.y, width: side, height: side)

        context.saveGState()
        context.addPath(CGPath(roundedRect: frame, cornerWidth: 8, cornerHeight: 8, transform: nil))
        context.clip()
        context.setFillColor(NSColor.black.withAlphaComponent(0.8).cgColor)
        context.fill(frame)
        context.interpolationQuality = .none
        AnnotationRenderer.drawUpright(sample.image, in: grid, context: context)

        context.setStrokeColor(NSColor.gray.withAlphaComponent(0.3).cgColor)
        context.setLineWidth(0.5)
        for index in 1..<PixelSampler.count {
            let offset = CGFloat(index) * cell
            context.move(to: CGPoint(x: grid.minX + offset, y: grid.minY))
            context.addLine(to: CGPoint(x: grid.minX + offset, y: grid.maxY))
            context.move(to: CGPoint(x: grid.minX, y: grid.minY + offset))
            context.addLine(to: CGPoint(x: grid.maxX, y: grid.minY + offset))
        }
        context.strokePath()

        let centre = CGRect(x: grid.midX - cell / 2, y: grid.midY - cell / 2, width: cell, height: cell)
        context.setStrokeColor(NSColor.black.cgColor)
        context.setLineWidth(2.5)
        context.stroke(centre)
        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(1)
        context.stroke(centre)
        context.restoreGState()

        // A light line inside a dark one, so the frame shows on any background.
        context.setLineWidth(1)
        context.setStrokeColor(NSColor.black.withAlphaComponent(0.45).cgColor)
        context.addPath(CGPath(roundedRect: frame.insetBy(dx: -0.5, dy: -0.5), cornerWidth: 8.5, cornerHeight: 8.5, transform: nil))
        context.strokePath()
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.7).cgColor)
        context.addPath(CGPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 8, cornerHeight: 8, transform: nil))
        context.strokePath()

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let position = "\(Int(point.x)), \(Int(point.y))" as NSString
        let color = sample.colorText(hex: controller.showsHexColor) as NSString
        position.draw(at: CGPoint(x: frame.minX + 8, y: grid.maxY + 4), withAttributes: attributes)
        color.draw(at: CGPoint(x: frame.minX + 22, y: grid.maxY + 20), withAttributes: attributes)
        context.setFillColor(sample.color)
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.7).cgColor)
        let swatch = CGRect(x: frame.minX + 8, y: grid.maxY + 23, width: 9, height: 9)
        context.fill(swatch)
        context.stroke(swatch)
    }

    // MARK: - Mouse

    private func location(of event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    private func selectedHandle(at point: CGPoint) -> Int? {
        guard let controller, let selected = controller.document.item(controller.selectedID) else { return nil }
        return selected.handles.firstIndex { abs($0.x - point.x) <= 7 && abs($0.y - point.y) <= 7 }
    }

    override func mouseMoved(with event: NSEvent) {
        guard let controller else { return }
        let point = location(of: event)
        mousePoint = point
        if !controller.hasSelection {
            controller.updateHover(at: point, screen: screenIndex)
        }
        updateCursor(at: point)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        mousePoint = nil
        controller?.clearHover(screen: screenIndex)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard let controller else { return }
        window?.makeKey()
        let point = location(of: event)
        mousePoint = point

        if isEditingText {
            finishEditing()
            return
        }
        window?.makeFirstResponder(self)

        if controller.mode == .text {
            // Every press starts a new region; there is nothing to move or mark up.
            guard !controller.isBusy else { return }
            if controller.hasSelection, let active = controller.activeScreen {
                controller.setSelection(nil, screen: active)
            }
            drag = .pending(start: point)
            return
        }
        guard !controller.isBusy else { return }

        guard let selection = controller.selection(forScreen: screenIndex) else {
            if controller.hasSelection {
                // The selection lives on another screen; a click here starts over only when
                // there is nothing to lose.
                guard controller.document.isEmpty else { return }
                controller.setSelection(nil, screen: screenIndex)
            }
            drag = .pending(start: point)
            return
        }

        if let handle = selectedHandle(at: point), let id = controller.selectedID {
            controller.document.begin()
            drag = .reshaping(id: id, handle: handle)
            return
        }
        if let handle = OverlayLayout.handle(at: point, for: selection) {
            drag = .resizingSelection(handle)
            controller.setToolbarVisible(false)
            return
        }

        let hit = selection.contains(point) ? controller.document.topmost(at: point) : nil
        if event.clickCount == 2, let hit, hit.kind == .text {
            beginEditing(existing: hit)
            return
        }

        if controller.tool == .eraser {
            guard selection.contains(point) else { return }
            controller.document.begin()
            drag = .erasing
            erase(at: point)
            return
        }
        if let hit {
            controller.selectedID = hit.id
            controller.document.begin()
            drag = .movingAnnotation(id: hit.id, last: point)
            return
        }
        controller.selectedID = nil

        guard let tool = controller.tool else {
            if selection.contains(point) {
                if event.clickCount == 2 {
                    controller.finish(.enter)
                    return
                }
                drag = .movingSelection(grabOffset: CGSize(width: point.x - selection.minX, height: point.y - selection.minY))
            } else if controller.document.isEmpty {
                controller.setSelection(nil, screen: screenIndex)
                drag = .pending(start: point)
            }
            return
        }
        guard selection.contains(point), let kind = controller.options.kind(for: tool) else { return }

        if kind == .text {
            beginEditing(at: point, style: controller.options.style(for: tool))
            return
        }
        var annotation = Annotation(kind: kind, style: controller.options.style(for: tool), start: point, end: point)
        if kind == .number {
            annotation.number = controller.document.nextNumber
        }
        if kind == .pen || kind == .highlighter || kind == .mosaicBrush {
            annotation.points = [point]
        }
        controller.document.begin()
        controller.document.add(annotation)
        drag = .drawing(id: annotation.id, origin: point)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let controller else { return }
        let point = location(of: event)
        mousePoint = point
        let shift = event.modifierFlags.contains(.shift)

        switch drag {
        case .none:
            break
        case .pending(let start):
            guard hypot(point.x - start.x, point.y - start.y) > 3 else { return }
            drag = .creating(start: start)
            controller.clearHover(screen: screenIndex)
            controller.setToolbarVisible(false)
            controller.setSelection(OverlayLayout.rect(from: start, to: point, in: bounds), screen: screenIndex)
        case .creating(let start):
            controller.setSelection(OverlayLayout.rect(from: start, to: point, in: bounds), screen: screenIndex)
        case .movingSelection(let grabOffset):
            guard let selection = controller.selection(forScreen: screenIndex) else { return }
            let moved = CGRect(
                origin: CGPoint(x: point.x - grabOffset.width, y: point.y - grabOffset.height),
                size: selection.size
            )
            controller.setSelection(OverlayLayout.clamp(moved, to: bounds), screen: screenIndex)
        case .resizingSelection(let handle):
            guard let selection = controller.selection(forScreen: screenIndex) else { return }
            controller.setSelection(
                OverlayLayout.resize(selection, handle: handle, to: point, in: bounds, minimum: ScreenshotOverlayController.minimumSelection),
                screen: screenIndex
            )
        case .drawing(let id, let origin):
            guard var annotation = controller.document.item(id) else { return }
            switch annotation.kind {
            case .rectangle, .ellipse, .mosaicRect:
                annotation.end = shift ? Annotation.snappedToSquare(point, from: origin) : point
            case .arrow, .line:
                annotation.end = shift ? Annotation.snappedToAngle(point, from: origin) : point
            case .pen, .highlighter, .mosaicBrush:
                if shift {
                    // A straight stroke; the highlighter keeps level or upright, like marking a line of text.
                    annotation.points = [origin, Annotation.snappedToAngle(point, from: origin, axesOnly: annotation.kind == .highlighter)]
                } else {
                    annotation.points.append(point)
                }
            case .number:
                annotation.end = point
            case .text:
                break
            }
            controller.document.update(annotation)
        case .movingAnnotation(let id, let last):
            guard var annotation = controller.document.item(id) else { return }
            annotation.translate(dx: point.x - last.x, dy: point.y - last.y)
            controller.document.update(annotation)
            drag = .movingAnnotation(id: id, last: point)
        case .reshaping(let id, let handle):
            guard var annotation = controller.document.item(id) else { return }
            annotation.moveHandle(handle, to: point)
            controller.document.update(annotation)
        case .erasing:
            erase(at: point)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let controller else { return }
        defer {
            drag = .none
            controller.setToolbarVisible(true)
            needsDisplay = true
        }
        switch drag {
        case .pending:
            // A plain click takes whatever is highlighted under the pointer.
            controller.adoptHover(screen: screenIndex)
            recognizeIfTextMode()
        case .creating:
            if let selection = controller.selection(forScreen: screenIndex),
               selection.width < ScreenshotOverlayController.minimumSelection || selection.height < ScreenshotOverlayController.minimumSelection {
                controller.setSelection(nil, screen: screenIndex)
            }
            recognizeIfTextMode()
        case .drawing(let id, _):
            if let annotation = controller.document.item(id), annotation.isDegenerate {
                controller.document.rollback()
            } else {
                controller.document.commit()
                controller.selectedID = id
            }
        case .movingAnnotation, .reshaping, .erasing:
            controller.document.commit()
        case .none, .movingSelection, .resizingSelection:
            break
        }
    }

    /// When recognising text, letting go of the mouse is the whole command.
    private func recognizeIfTextMode() {
        guard let controller, controller.mode == .text, controller.hasSelection else { return }
        controller.finish(.recognizeText)
    }

    override func rightMouseDown(with event: NSEvent) {
        if isEditingText {
            finishEditing()
            return
        }
        if controller?.isBusy == true {
            controller?.cancel()
        } else {
            controller?.stepBack()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard let controller, !controller.hasSelection, !isDragging else { return }
        // The wheel's own direction, whatever the "natural scrolling" setting says.
        let delta = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
        guard delta != 0 else { return }
        if event.hasPreciseScrollingDeltas {
            if event.phase == .began { scrollAccumulator = 0 }
            scrollAccumulator += delta
            guard abs(scrollAccumulator) >= 40 else { return }
            controller.changeHoverLevel(by: scrollAccumulator < 0 ? 1 : -1, screen: screenIndex)
            scrollAccumulator = 0
        } else {
            controller.changeHoverLevel(by: delta < 0 ? 1 : -1, screen: screenIndex)
        }
    }

    private func erase(at point: CGPoint) {
        guard let controller, let hit = controller.document.topmost(at: point) else { return }
        controller.document.remove(hit.id)
    }

    // MARK: - Text editing

    private func beginEditing(at point: CGPoint, style: AnnotationStyle) {
        guard let controller else { return }
        controller.selectedID = nil
        controller.document.begin()
        let lineHeight = AnnotationRenderer.textSize("A", style: style).height
        openEditor(text: "", style: style, origin: CGPoint(x: point.x, y: point.y - lineHeight / 2), id: UUID())
    }

    private func beginEditing(existing annotation: Annotation) {
        guard let controller else { return }
        controller.selectedID = nil
        controller.document.begin()
        controller.document.remove(annotation.id)
        openEditor(text: annotation.text, style: annotation.style, origin: annotation.start, id: annotation.id)
    }

    private func openEditor(text: String, style: AnnotationStyle, origin: CGPoint, id: UUID) {
        let view = InlineTextView(frame: CGRect(origin: origin, size: CGSize(width: 16, height: 20)))
        view.isRichText = false
        view.font = AnnotationRenderer.font(for: style)
        view.textColor = AnnotationRenderer.textColor(for: style)
        view.insertionPointColor = AnnotationRenderer.textColor(for: style)
        view.drawsBackground = style.textBackground
        view.backgroundColor = NSColor(cgColor: style.color.cgColor) ?? .systemRed
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = CGSize(width: 10_000, height: 10_000)
        view.isHorizontallyResizable = true
        view.isVerticallyResizable = true
        view.maxSize = CGSize(width: 10_000, height: 10_000)
        view.string = text
        view.onFinish = { [weak self] in self?.finishEditing() }
        addSubview(view)
        view.sizeToContents()
        editor = view
        editingStyle = style
        editingID = id
        window?.makeFirstResponder(view)
        needsDisplay = true
    }

    /// Turns the text field into an annotation, or drops it when it is empty.
    func finishEditing() {
        guard let editor, let controller else { return }
        self.editor = nil
        let text = editor.string
        var annotation = Annotation(id: editingID, kind: .text, style: editingStyle, start: editor.frame.origin)
        annotation.text = text
        annotation.textSize = AnnotationRenderer.textSize(text, style: editingStyle)
        editor.removeFromSuperview()
        if !annotation.isDegenerate {
            controller.document.add(annotation)
        }
        controller.document.commit()
        if !annotation.isDegenerate {
            controller.selectedID = annotation.id
        }
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    // MARK: - Keyboard

    override func flagsChanged(with event: NSEvent) {
        guard let controller, !controller.hasSelection, !isDragging else { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .shift {
            controller.showsHexColor.toggle()
            needsDisplay = true
        }
    }

    override func keyDown(with event: NSEvent) {
        guard let controller else { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let plain = flags.intersection([.command, .control, .option]).isEmpty
        let step: CGFloat = flags.contains(.shift) ? 10 : 1

        if controller.isBusy || controller.mode == .text {
            // Recognising text has four keys: leave, take what is highlighted, the whole screen, the next level.
            guard plain else { return }
            switch Int(event.keyCode) {
            case kVK_Escape:
                controller.cancel()
            case kVK_Return, kVK_ANSI_KeypadEnter:
                controller.finish(.recognizeText)
            case kVK_Space where !controller.isBusy:
                controller.selectFullScreen(screen: controller.screenIndex(containingMouse: NSEvent.mouseLocation) ?? screenIndex)
                controller.finish(.recognizeText)
            case kVK_Tab where !controller.hasSelection:
                controller.changeHoverLevel(by: flags.contains(.shift) ? -1 : 1, screen: screenIndex)
            default:
                break
            }
            return
        }

        if plain {
            switch Int(event.keyCode) {
            case kVK_Escape:
                controller.cancel()
                return
            case kVK_Return, kVK_ANSI_KeypadEnter:
                controller.finish(.enter)
                return
            case kVK_Space:
                if !controller.hasSelection || controller.document.isEmpty {
                    controller.selectFullScreen(screen: controller.screenIndex(containingMouse: NSEvent.mouseLocation) ?? screenIndex)
                }
                return
            case kVK_Tab:
                if !controller.hasSelection {
                    controller.changeHoverLevel(by: flags.contains(.shift) ? -1 : 1, screen: screenIndex)
                }
                return
            case kVK_Delete, kVK_ForwardDelete:
                controller.deleteSelectedAnnotation()
                return
            case kVK_LeftArrow:
                controller.nudge(dx: -step, dy: 0)
                return
            case kVK_RightArrow:
                controller.nudge(dx: step, dy: 0)
                return
            case kVK_UpArrow:
                controller.nudge(dx: 0, dy: -step)
                return
            case kVK_DownArrow:
                controller.nudge(dx: 0, dy: step)
                return
            default:
                break
            }
        }
        let combo = KeyCombo(keyCode: event.keyCode, flags: flags)
        if let action = controller.settings.action(matching: combo, in: .screenshot) {
            controller.perform(action, at: mousePoint, screen: screenIndex)
        } else {
            super.keyDown(with: event)
        }
    }
}
