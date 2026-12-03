import AppKit
import Carbon.HIToolbox

/// Draws the dimmed screen with the selection cut out of it and turns mouse and key events
/// into selection changes. Flipped, so its coordinates match ScreenCaptureKit's.
final class SelectionView: NSView {
    weak var controller: SelectionOverlayController?
    var screenIndex = 0

    private enum Drag {
        case none
        /// Mouse is down but has not moved far enough to count as a drag.
        case pending(start: CGPoint)
        case creating(start: CGPoint)
        case moving(grabOffset: CGSize)
        case resizing(OverlayLayout.Handle)
    }

    private var drag = Drag.none
    private var hoverFrame: CGRect?
    private var mousePoint: CGPoint?
    private var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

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
        NSCursor.crosshair.set()
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let controller else { return }
        let selection = controller.selection(forScreen: screenIndex)
        let hole = selection ?? (controller.hasSelection ? nil : hoverFrame)

        context.setFillColor(NSColor.black.withAlphaComponent(0.4).cgColor)
        if let hole {
            context.addRect(bounds)
            context.addRect(hole)
            context.fillPath(using: .evenOdd)
        } else {
            context.fill(bounds)
        }

        if let selection {
            drawBorder(selection, in: context, color: .white)
            drawHandles(selection, in: context)
            drawSizeLabel(for: selection)
        } else if let hoverFrame, !controller.hasSelection {
            drawBorder(hoverFrame, in: context, color: .controlAccentColor)
        }

        if !controller.hasSelection, let mousePoint {
            drawHint(near: mousePoint)
        }
    }

    private func drawBorder(_ rect: CGRect, in context: CGContext, color: NSColor) {
        // A dark hairline under a light line stays visible on any background.
        context.setStrokeColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        context.setLineWidth(3)
        context.stroke(rect.insetBy(dx: -0.5, dy: -0.5))
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(1.5)
        context.stroke(rect.insetBy(dx: -0.5, dy: -0.5))
    }

    private func drawHandles(_ rect: CGRect, in context: CGContext) {
        for (_, point) in OverlayLayout.handlePoints(for: rect) {
            let handle = CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
            context.setFillColor(NSColor.white.cgColor)
            context.fill(handle)
            context.setStrokeColor(NSColor.black.withAlphaComponent(0.6).cgColor)
            context.setLineWidth(1)
            context.stroke(handle)
        }
    }

    private func drawSizeLabel(for rect: CGRect) {
        let text = "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))"
        var origin = CGPoint(x: rect.minX, y: rect.minY - 28)
        if origin.y < 4 {
            origin.y = rect.minY + 6
            origin.x += 6
        }
        drawBadge(text, at: origin, monospacedDigits: true)
    }

    private func drawHint(near point: CGPoint) {
        var origin = CGPoint(x: point.x + 16, y: point.y + 20)
        let size = badgeSize(L10n.selectionHint, monospacedDigits: false)
        if origin.x + size.width > bounds.maxX - 8 { origin.x = point.x - 16 - size.width }
        if origin.y + size.height > bounds.maxY - 8 { origin.y = point.y - 20 - size.height }
        drawBadge(L10n.selectionHint, at: origin, monospacedDigits: false)
    }

    private func badgeAttributes(monospacedDigits: Bool) -> [NSAttributedString.Key: Any] {
        let font = monospacedDigits
            ? NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            : NSFont.systemFont(ofSize: 12, weight: .medium)
        return [.font: font, .foregroundColor: NSColor.white]
    }

    private func badgeSize(_ text: String, monospacedDigits: Bool) -> CGSize {
        let size = (text as NSString).size(withAttributes: badgeAttributes(monospacedDigits: monospacedDigits))
        return CGSize(width: ceil(size.width) + 16, height: ceil(size.height) + 8)
    }

    private func drawBadge(_ text: String, at origin: CGPoint, monospacedDigits: Bool) {
        let size = badgeSize(text, monospacedDigits: monospacedDigits)
        let frame = CGRect(origin: origin, size: size)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: frame, xRadius: 6, yRadius: 6).fill()
        (text as NSString).draw(
            at: CGPoint(x: frame.minX + 8, y: frame.minY + 4),
            withAttributes: badgeAttributes(monospacedDigits: monospacedDigits)
        )
    }

    // MARK: - Mouse

    private func location(of event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    override func mouseMoved(with event: NSEvent) {
        guard let controller else { return }
        let point = location(of: event)
        mousePoint = point
        if !controller.hasSelection {
            hoverFrame = controller.windowFrame(at: point, screen: screenIndex)
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        mousePoint = nil
        hoverFrame = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard let controller else { return }
        window?.makeKey()
        window?.makeFirstResponder(self)
        let point = location(of: event)

        if let selection = controller.selection(forScreen: screenIndex) {
            if let handle = OverlayLayout.handle(at: point, for: selection) {
                drag = .resizing(handle)
                controller.setToolbarVisible(false)
                return
            }
            if selection.contains(point) {
                if event.clickCount == 2 {
                    controller.confirm()
                    return
                }
                drag = .moving(grabOffset: CGSize(width: point.x - selection.minX, height: point.y - selection.minY))
                return
            }
        }
        drag = .pending(start: point)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let controller else { return }
        let point = location(of: event)
        mousePoint = point

        switch drag {
        case .none:
            break
        case .pending(let start):
            guard hypot(point.x - start.x, point.y - start.y) > 3 else { return }
            drag = .creating(start: start)
            hoverFrame = nil
            controller.setToolbarVisible(false)
            controller.setSelection(OverlayLayout.rect(from: start, to: point, in: bounds), screen: screenIndex)
        case .creating(let start):
            controller.setSelection(OverlayLayout.rect(from: start, to: point, in: bounds), screen: screenIndex)
        case .moving(let grabOffset):
            guard let selection = controller.selection(forScreen: screenIndex) else { return }
            let moved = CGRect(
                origin: CGPoint(x: point.x - grabOffset.width, y: point.y - grabOffset.height),
                size: selection.size
            )
            controller.setSelection(OverlayLayout.clamp(moved, to: bounds), screen: screenIndex)
        case .resizing(let handle):
            guard let selection = controller.selection(forScreen: screenIndex) else { return }
            controller.setSelection(
                OverlayLayout.resize(selection, handle: handle, to: point, in: bounds),
                screen: screenIndex
            )
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let controller else { return }
        defer {
            drag = .none
            controller.setToolbarVisible(true)
            needsDisplay = true
            Trace.log("mouse up, selection \(controller.selection.map { "\($0)" } ?? "none")")
        }
        switch drag {
        case .pending:
            // A plain click picks the window under the pointer, but only while nothing is selected.
            if !controller.hasSelection, let hoverFrame {
                controller.setSelection(hoverFrame, screen: screenIndex)
                self.hoverFrame = nil
            }
        case .creating:
            // A drag too small to record is treated as a slip.
            if let selection = controller.selection(forScreen: screenIndex), !OverlayLayout.isLargeEnough(selection) {
                controller.setSelection(nil, screen: screenIndex)
            }
        default:
            break
        }
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        guard let controller else { return }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1

        switch Int(event.keyCode) {
        case kVK_Escape:
            controller.cancel()
        case kVK_Return, kVK_ANSI_KeypadEnter:
            controller.confirm()
        case kVK_Space:
            let index = controller.screenIndex(containingMouse: NSEvent.mouseLocation) ?? screenIndex
            controller.selectFullScreen(screen: index)
        case kVK_LeftArrow:
            controller.nudgeSelection(dx: -step, dy: 0)
        case kVK_RightArrow:
            controller.nudgeSelection(dx: step, dy: 0)
        case kVK_UpArrow:
            controller.nudgeSelection(dx: 0, dy: -step)
        case kVK_DownArrow:
            controller.nudgeSelection(dx: 0, dy: step)
        case kVK_ANSI_G:
            controller.settings.format = .gif
        case kVK_ANSI_V:
            controller.settings.format = .mp4
        default:
            super.keyDown(with: event)
        }
    }
}
