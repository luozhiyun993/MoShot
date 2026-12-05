import CoreGraphics
import Foundation

struct RGBAColor: Equatable, Codable, Sendable {
    var red: CGFloat
    var green: CGFloat
    var blue: CGFloat
    var alpha: CGFloat = 1

    var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    func withAlpha(_ value: CGFloat) -> RGBAColor {
        RGBAColor(red: red, green: green, blue: blue, alpha: value)
    }

    /// Whether white or black text reads better on this colour.
    var prefersDarkText: Bool {
        0.299 * red + 0.587 * green + 0.114 * blue > 0.7
    }

    static let white = RGBAColor(red: 1, green: 1, blue: 1)
    static let black = RGBAColor(red: 0.1, green: 0.1, blue: 0.1)

    /// The swatches in the options bar: red, orange, yellow, green, blue, purple, white, black.
    static let presets: [RGBAColor] = [
        RGBAColor(red: 1.0, green: 0.23, blue: 0.19),
        RGBAColor(red: 1.0, green: 0.58, blue: 0.0),
        RGBAColor(red: 1.0, green: 0.8, blue: 0.0),
        RGBAColor(red: 0.2, green: 0.78, blue: 0.35),
        RGBAColor(red: 0.0, green: 0.48, blue: 1.0),
        RGBAColor(red: 0.69, green: 0.32, blue: 0.87),
        .white,
        .black,
    ]
}

enum AnnotationKind: String, Codable, Sendable {
    case rectangle, ellipse, arrow, line, pen, highlighter, mosaicBrush, mosaicRect, text, number
}

struct AnnotationStyle: Equatable, Sendable {
    var color = RGBAColor.presets[0]
    var lineWidth: CGFloat = 4
    var filled = false
    var fontSize: CGFloat = 20
    var textBackground = false
    var mosaicBlur = false
    /// 0, 1 or 2.
    var mosaicStrength = 1

    static let lineWidths: [CGFloat] = [2, 4, 8]
    static let fontSizes: [CGFloat] = [14, 20, 28]
    /// Side of a mosaic block in points. Smaller blocks could let text be recovered.
    static let mosaicBlocks: [CGFloat] = [12, 16, 24]
    static let mosaicBlurRadii: [CGFloat] = [8, 12, 18]
    static let mosaicBrushWidth: CGFloat = 24
}

/// One mark on the screenshot. Coordinates are points in the screen's flipped space
/// (origin top-left, y grows downwards).
struct Annotation: Equatable, Identifiable, Sendable {
    var id = UUID()
    var kind: AnnotationKind
    var style: AnnotationStyle
    /// Two-point shapes: the drag's start and end. Text: the top-left corner. Number: the
    /// circle's centre in `start` and the tip of its pointer in `end`.
    var start = CGPoint.zero
    var end = CGPoint.zero
    /// Freehand strokes.
    var points: [CGPoint] = []
    var text = ""
    /// Measured when the text is committed, so hit testing needs no text system.
    var textSize = CGSize.zero
    var number = 0

    // MARK: - Geometry

    var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(start.x - end.x), height: abs(start.y - end.y))
    }

    /// The width a stroke of this kind is drawn with.
    var strokeWidth: CGFloat {
        switch kind {
        case .highlighter: style.lineWidth * 4 + 4
        case .mosaicBrush: AnnotationStyle.mosaicBrushWidth
        default: style.lineWidth
        }
    }

    var numberRadius: CGFloat {
        style.fontSize * 0.7
    }

    var hasPointer: Bool {
        kind == .number && hypot(end.x - start.x, end.y - start.y) > numberRadius + 4
    }

    static let textPadding = CGSize(width: 6, height: 3)

    var textFrame: CGRect {
        CGRect(origin: start, size: textSize).insetBy(dx: -Self.textPadding.width, dy: -Self.textPadding.height)
    }

    var bounds: CGRect {
        switch kind {
        case .rectangle, .ellipse, .mosaicRect:
            return rect.insetBy(dx: -strokeWidth / 2, dy: -strokeWidth / 2)
        case .arrow, .line:
            let margin = max(strokeWidth * 2.5, 8)
            return rect.insetBy(dx: -margin, dy: -margin)
        case .pen, .highlighter, .mosaicBrush:
            guard let first = points.first else { return .null }
            var box = CGRect(origin: first, size: .zero)
            for point in points.dropFirst() {
                box = box.union(CGRect(origin: point, size: .zero))
            }
            return box.insetBy(dx: -strokeWidth / 2, dy: -strokeWidth / 2)
        case .text:
            return textFrame
        case .number:
            let circle = CGRect(x: start.x - numberRadius, y: start.y - numberRadius, width: numberRadius * 2, height: numberRadius * 2)
            return hasPointer ? circle.union(CGRect(origin: end, size: .zero)) : circle
        }
    }

    /// Too small to be anything but a slip of the mouse.
    var isDegenerate: Bool {
        switch kind {
        case .rectangle, .ellipse, .mosaicRect: rect.width < 3 || rect.height < 3
        case .arrow, .line: hypot(end.x - start.x, end.y - start.y) < 4
        case .pen, .highlighter, .mosaicBrush: points.count < 2
        case .text: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .number: false
        }
    }

    /// Whether `point` is on the drawn part of the annotation. The inside of a hollow shape
    /// does not count, so the user can keep drawing inside a rectangle.
    func hitTest(_ point: CGPoint, tolerance: CGFloat = 6) -> Bool {
        let reach = tolerance + strokeWidth / 2
        switch kind {
        case .rectangle:
            let outer = rect.insetBy(dx: -reach, dy: -reach)
            guard outer.contains(point) else { return false }
            if style.filled { return true }
            let inner = rect.insetBy(dx: reach, dy: reach)
            return inner.isNull || inner.isEmpty || !inner.contains(point)
        case .ellipse:
            let a = rect.width / 2, b = rect.height / 2
            guard a > 0, b > 0 else { return false }
            let dx = (point.x - rect.midX) / a, dy = (point.y - rect.midY) / b
            let radial = sqrt(dx * dx + dy * dy)
            if style.filled { return radial <= 1 + reach / min(a, b) }
            return abs(radial - 1) * min(a, b) <= reach
        case .mosaicRect:
            return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .arrow, .line:
            return Self.distance(from: point, toSegment: start, end) <= reach
        case .pen, .highlighter, .mosaicBrush:
            guard points.count > 1 else {
                return points.first.map { hypot($0.x - point.x, $0.y - point.y) <= reach } ?? false
            }
            for index in 1..<points.count where Self.distance(from: point, toSegment: points[index - 1], points[index]) <= reach {
                return true
            }
            return false
        case .text:
            return textFrame.contains(point)
        case .number:
            if hypot(point.x - start.x, point.y - start.y) <= numberRadius + tolerance { return true }
            return hasPointer && Self.distance(from: point, toSegment: start, end) <= tolerance + 2
        }
    }

    /// Points the user can drag to reshape the annotation.
    var handles: [CGPoint] {
        switch kind {
        case .rectangle, .ellipse, .mosaicRect:
            [start, CGPoint(x: end.x, y: start.y), end, CGPoint(x: start.x, y: end.y)]
        case .arrow, .line:
            [start, end]
        case .number:
            hasPointer ? [end] : []
        case .pen, .highlighter, .mosaicBrush, .text:
            []
        }
    }

    mutating func moveHandle(_ index: Int, to point: CGPoint) {
        switch kind {
        case .rectangle, .ellipse, .mosaicRect:
            switch index {
            case 0: start = point
            case 1: end.x = point.x; start.y = point.y
            case 2: end = point
            default: start.x = point.x; end.y = point.y
            }
        case .arrow, .line:
            if index == 0 { start = point } else { end = point }
        case .number:
            end = point
        default:
            break
        }
    }

    mutating func translate(dx: CGFloat, dy: CGFloat) {
        start.x += dx; start.y += dy
        end.x += dx; end.y += dy
        points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
    }

    static func distance(from point: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(point.x - a.x, point.y - a.y) }
        let t = min(max(((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared, 0), 1)
        return hypot(point.x - (a.x + t * dx), point.y - (a.y + t * dy))
    }

    /// Snaps the direction from `origin` to `point` to a multiple of 45°, or of 90° when
    /// `axesOnly` is set.
    static func snappedToAngle(_ point: CGPoint, from origin: CGPoint, axesOnly: Bool = false) -> CGPoint {
        let dx = point.x - origin.x, dy = point.y - origin.y
        let length = hypot(dx, dy)
        guard length > 0 else { return point }
        let step = CGFloat.pi / (axesOnly ? 2 : 4)
        let angle = (atan2(dy, dx) / step).rounded() * step
        return CGPoint(x: origin.x + cos(angle) * length, y: origin.y + sin(angle) * length)
    }

    /// Makes the box from `origin` to `point` square, keeping the drag's direction.
    static func snappedToSquare(_ point: CGPoint, from origin: CGPoint) -> CGPoint {
        let dx = point.x - origin.x, dy = point.y - origin.y
        let side = max(abs(dx), abs(dy))
        return CGPoint(x: origin.x + (dx < 0 ? -side : side), y: origin.y + (dy < 0 ? -side : side))
    }
}

/// The annotations of one screenshot, with undo. A value type with no ties to any window.
struct AnnotationDocument: Equatable, Sendable {
    private(set) var items: [Annotation] = []
    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []
    /// The items as they were when the open transaction began.
    private var checkpoint: [Annotation]?

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var isEmpty: Bool { items.isEmpty }

    /// The number the next numbered marker gets.
    var nextNumber: Int {
        (items.filter { $0.kind == .number }.map(\.number).max() ?? 0) + 1
    }

    // MARK: - Transactions

    /// Starts a change that may take many steps, such as a drag. It becomes one undo step.
    mutating func begin() {
        if checkpoint == nil {
            checkpoint = items
        }
    }

    mutating func commit() {
        guard let before = checkpoint else { return }
        checkpoint = nil
        guard before != items else { return }
        undoStack.append(before)
        redoStack.removeAll()
    }

    mutating func rollback() {
        guard let before = checkpoint else { return }
        checkpoint = nil
        items = before
    }

    /// A change made in one step.
    mutating func perform(_ change: (inout AnnotationDocument) -> Void) {
        let alreadyOpen = checkpoint != nil
        begin()
        change(&self)
        if !alreadyOpen {
            commit()
        }
    }

    // MARK: - Editing (inside a transaction)

    mutating func add(_ annotation: Annotation) {
        items.append(annotation)
    }

    mutating func update(_ annotation: Annotation) {
        guard let index = items.firstIndex(where: { $0.id == annotation.id }) else { return }
        items[index] = annotation
    }

    mutating func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
    }

    func item(_ id: UUID?) -> Annotation? {
        guard let id else { return nil }
        return items.first { $0.id == id }
    }

    /// The annotation drawn last among those under `point`.
    func topmost(at point: CGPoint, tolerance: CGFloat = 6) -> Annotation? {
        items.last { $0.hitTest(point, tolerance: tolerance) }
    }

    // MARK: - Undo

    mutating func undo() {
        rollback()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(items)
        items = previous
    }

    mutating func redo() {
        rollback()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(items)
        items = next
    }
}
