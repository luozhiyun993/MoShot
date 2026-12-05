import CoreGraphics

/// Geometry shared by the selection overlay and the recording HUD.
/// Everything here is in flipped coordinates: origin at the top-left, y grows downwards.
enum OverlayLayout {
    enum Handle: CaseIterable, Sendable {
        case topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight
    }

    static let minimumSelection: CGFloat = 32
    static let handleHitRadius: CGFloat = 8

    static func rect(from a: CGPoint, to b: CGPoint, in bounds: CGRect) -> CGRect {
        let raw = CGRect(
            x: min(a.x, b.x), y: min(a.y, b.y),
            width: abs(a.x - b.x), height: abs(a.y - b.y)
        )
        return raw.intersection(bounds)
    }

    /// Moves `rect` so that it lies inside `bounds`, shrinking it only if it is larger than `bounds`.
    static func clamp(_ rect: CGRect, to bounds: CGRect) -> CGRect {
        var result = rect
        result.size.width = min(rect.width, bounds.width)
        result.size.height = min(rect.height, bounds.height)
        result.origin.x = min(max(result.minX, bounds.minX), bounds.maxX - result.width)
        result.origin.y = min(max(result.minY, bounds.minY), bounds.maxY - result.height)
        return result
    }

    static func handlePoints(for rect: CGRect) -> [(handle: Handle, point: CGPoint)] {
        [
            (.topLeft, CGPoint(x: rect.minX, y: rect.minY)),
            (.top, CGPoint(x: rect.midX, y: rect.minY)),
            (.topRight, CGPoint(x: rect.maxX, y: rect.minY)),
            (.left, CGPoint(x: rect.minX, y: rect.midY)),
            (.right, CGPoint(x: rect.maxX, y: rect.midY)),
            (.bottomLeft, CGPoint(x: rect.minX, y: rect.maxY)),
            (.bottom, CGPoint(x: rect.midX, y: rect.maxY)),
            (.bottomRight, CGPoint(x: rect.maxX, y: rect.maxY)),
        ]
    }

    static func handle(at point: CGPoint, for rect: CGRect) -> Handle? {
        handlePoints(for: rect).first { candidate in
            abs(candidate.point.x - point.x) <= handleHitRadius && abs(candidate.point.y - point.y) <= handleHitRadius
        }?.handle
    }

    /// Drags one handle of `rect` to `point`, keeping the opposite edges fixed.
    static func resize(
        _ rect: CGRect, handle: Handle, to point: CGPoint, in bounds: CGRect, minimum: CGFloat = minimumSelection
    ) -> CGRect {
        let p = CGPoint(
            x: min(max(point.x, bounds.minX), bounds.maxX),
            y: min(max(point.y, bounds.minY), bounds.maxY)
        )
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        switch handle {
        case .topLeft, .left, .bottomLeft: minX = min(p.x, maxX - minimum)
        case .topRight, .right, .bottomRight: maxX = max(p.x, minX + minimum)
        case .top, .bottom: break
        }
        switch handle {
        case .topLeft, .top, .topRight: minY = min(p.y, maxY - minimum)
        case .bottomLeft, .bottom, .bottomRight: maxY = max(p.y, minY + minimum)
        case .left, .right: break
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Where a toolbar of `barSize` goes relative to the selection: centred below it, above it when
    /// there is no room below, and inside the bottom edge when there is no room above either.
    static func barOrigin(selection: CGRect, barSize: CGSize, bounds: CGRect, gap: CGFloat = 12) -> CGPoint {
        let x = min(max(selection.midX - barSize.width / 2, bounds.minX + gap), bounds.maxX - barSize.width - gap)
        let below = selection.maxY + gap
        if below + barSize.height <= bounds.maxY - gap {
            return CGPoint(x: x, y: below)
        }
        let above = selection.minY - gap - barSize.height
        if above >= bounds.minY + gap {
            return CGPoint(x: x, y: above)
        }
        return CGPoint(x: x, y: selection.maxY - gap - barSize.height)
    }

    static func isLargeEnough(_ rect: CGRect) -> Bool {
        rect.width >= minimumSelection && rect.height >= minimumSelection
    }
}
