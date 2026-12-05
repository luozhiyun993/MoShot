import AppKit

/// Keeps track of every pinned picture: showing, hiding, closing and bringing back.
@MainActor
final class PinManager {
    private struct ClosedPin {
        var shot: RenderedScreenshot
        var imageFrame: CGRect
        var zoom: CGFloat
        var opacity: CGFloat
    }

    /// How many closed pins can be brought back. They live in memory until MoShot quits.
    static let restoreLimit = 10

    private let settings: AppSettings
    private(set) var pins: [PinWindowController] = []
    private var closed: [ClosedPin] = []
    private(set) var isHidden = false

    /// Called when pins appear, disappear, hide or show.
    var onChange: (() -> Void)?

    init(settings: AppSettings) {
        self.settings = settings
    }

    var count: Int { pins.count }
    var canRestore: Bool { !closed.isEmpty }

    /// The pins' windows, for telling the screen capture which of MoShot's windows to keep.
    var windowIDs: Set<CGWindowID> {
        isHidden ? [] : Set(pins.map(\.windowID))
    }

    // MARK: - Pinning

    /// - Parameter imageFrame: where the picture goes, in AppKit's global coordinates.
    @discardableResult
    func pin(_ shot: RenderedScreenshot, imageFrame: CGRect, zoom: CGFloat = 1, opacity: CGFloat = 1) -> PinWindowController {
        if isHidden {
            setHidden(false)
        }
        let pin = PinWindowController(shot: shot, imageFrame: imageFrame, zoom: zoom, opacity: opacity, settings: settings)
        pin.manager = self
        pins.append(pin)
        pin.show(highlighted: true)
        onChange?()
        return pin
    }

    /// Pins the picture on the clipboard at the pointer.
    /// - Returns: `false` when the clipboard holds no picture.
    @discardableResult
    func pinClipboard() -> Bool {
        guard let shot = ImageWriter.imageFromPasteboard() else { return false }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let natural = shot.pointSize
        // A picture larger than most of the screen starts out scaled down.
        let zoom = min(1, visible.width * 0.8 / natural.width, visible.height * 0.8 / natural.height)
        let size = CGSize(width: (natural.width * zoom).rounded(), height: (natural.height * zoom).rounded())
        var frame = CGRect(x: mouse.x - size.width / 2, y: mouse.y - size.height / 2, width: size.width, height: size.height)
        frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - size.width)
        frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - size.height)
        pin(shot, imageFrame: frame, zoom: zoom)
        return true
    }

    // MARK: - Closing and restoring

    func close(_ pin: PinWindowController) {
        guard let index = pins.firstIndex(where: { $0 === pin }) else { return }
        pins.remove(at: index)
        remember(pin)
        pin.panel.orderOut(nil)
        onChange?()
    }

    func closeAll() {
        guard !pins.isEmpty else { return }
        for pin in pins {
            remember(pin)
            pin.panel.orderOut(nil)
        }
        pins.removeAll()
        isHidden = false
        onChange?()
    }

    private func remember(_ pin: PinWindowController) {
        closed.append(ClosedPin(shot: pin.shot, imageFrame: pin.imageFrame, zoom: pin.zoom, opacity: pin.opacity))
        if closed.count > Self.restoreLimit {
            closed.removeFirst(closed.count - Self.restoreLimit)
        }
    }

    func restoreLastClosed() {
        guard let last = closed.popLast() else { return }
        pin(last.shot, imageFrame: last.imageFrame, zoom: last.zoom, opacity: last.opacity)
    }

    // MARK: - Hiding

    func toggleHidden() {
        guard !pins.isEmpty else { return }
        setHidden(!isHidden)
    }

    private func setHidden(_ hidden: Bool) {
        isHidden = hidden
        for pin in pins {
            if hidden {
                pin.panel.orderOut(nil)
            } else {
                pin.panel.orderFrontRegardless()
            }
        }
        onChange?()
    }

    func refreshAppearance() {
        for pin in pins {
            pin.refreshAppearance()
        }
    }

    // MARK: - Snapping

    /// Pulls the edges of `frame` to screen edges and to other pins when they are close.
    func snappedOrigin(for frame: CGRect, moving: PinWindowController) -> CGPoint {
        var verticalEdges: [CGFloat] = []
        var horizontalEdges: [CGFloat] = []
        for screen in NSScreen.screens {
            for rect in [screen.frame, screen.visibleFrame] {
                verticalEdges += [rect.minX, rect.maxX]
                horizontalEdges += [rect.minY, rect.maxY]
            }
        }
        for pin in pins where pin !== moving {
            let other = pin.imageFrame
            verticalEdges += [other.minX, other.maxX]
            horizontalEdges += [other.minY, other.maxY]
        }
        return CGPoint(
            x: frame.minX + Self.snapOffset(low: frame.minX, high: frame.maxX, edges: verticalEdges),
            y: frame.minY + Self.snapOffset(low: frame.minY, high: frame.maxY, edges: horizontalEdges)
        )
    }

    /// The smallest move that puts either side of a span onto one of `edges`, or 0 when none is near.
    static func snapOffset(low: CGFloat, high: CGFloat, edges: [CGFloat], distance: CGFloat = PinMetrics.snapDistance) -> CGFloat {
        var best: CGFloat = 0
        var bestDistance = distance + 1
        for edge in edges {
            for side in [low, high] where abs(edge - side) <= distance && abs(edge - side) < bestDistance {
                best = edge - side
                bestDistance = abs(edge - side)
            }
        }
        return best
    }
}
