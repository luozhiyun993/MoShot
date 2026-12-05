import AppKit
import CoreImage

/// Pixelated and blurred copies of a screen image, made the first time each one is needed.
/// The mosaic tools only reveal parts of these, so dragging never re-runs a filter.
@MainActor
final class MosaicProvider {
    private let base: CGImage
    /// Pixels per point of `base`.
    private let scale: CGFloat
    private let context = CIContext()
    private var cache: [String: CGImage] = [:]

    init(image: CGImage, scale: CGFloat) {
        base = image
        self.scale = scale
    }

    func image(blur: Bool, strength: Int) -> CGImage? {
        let level = min(max(strength, 0), 2)
        let key = "\(blur)-\(level)"
        if let cached = cache[key] { return cached }

        let input = CIImage(cgImage: base)
        let output: CIImage?
        if blur {
            let filter = CIFilter(name: "CIGaussianBlur")
            filter?.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
            filter?.setValue(AnnotationStyle.mosaicBlurRadii[level] * scale, forKey: kCIInputRadiusKey)
            output = filter?.outputImage
        } else {
            let filter = CIFilter(name: "CIPixellate")
            filter?.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
            filter?.setValue(AnnotationStyle.mosaicBlocks[level] * scale, forKey: kCIInputScaleKey)
            filter?.setValue(CIVector(x: 0, y: 0), forKey: kCIInputCenterKey)
            output = filter?.outputImage
        }
        guard let output, let image = context.createCGImage(output, from: input.extent) else { return nil }
        cache[key] = image
        return image
    }
}

/// Draws annotations with Core Graphics. The on-screen canvas and the exported image both go
/// through here, so what the user sees is what they get.
///
/// The context must use the annotations' coordinates: points, origin top-left, y downwards.
@MainActor
enum AnnotationRenderer {
    static func draw(_ items: [Annotation], in context: CGContext, mosaic: MosaicProvider?, canvasSize: CGSize) {
        for item in items {
            draw(item, in: context, mosaic: mosaic, canvasSize: canvasSize)
        }
    }

    static func draw(_ item: Annotation, in context: CGContext, mosaic: MosaicProvider?, canvasSize: CGSize) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(item.strokeWidth)
        context.setStrokeColor(item.style.color.cgColor)
        context.setFillColor(item.style.color.cgColor)

        switch item.kind {
        case .rectangle:
            context.setLineJoin(.miter)
            if item.style.filled { context.fill(item.rect) } else { context.stroke(item.rect) }
        case .ellipse:
            if item.style.filled { context.fillEllipse(in: item.rect) } else { context.strokeEllipse(in: item.rect) }
        case .line:
            context.move(to: item.start)
            context.addLine(to: item.end)
            context.strokePath()
        case .arrow:
            drawArrow(item, in: context)
        case .pen:
            context.addPath(smoothPath(item.points))
            context.strokePath()
        case .highlighter:
            context.setLineCap(.butt)
            context.setStrokeColor(item.style.color.withAlpha(0.4).cgColor)
            context.addPath(smoothPath(item.points))
            context.strokePath()
        case .mosaicBrush:
            context.addPath(smoothPath(item.points))
            context.replacePathWithStrokedPath()
            context.clip()
            drawMosaic(item, in: context, mosaic: mosaic, canvasSize: canvasSize)
        case .mosaicRect:
            context.clip(to: item.rect)
            drawMosaic(item, in: context, mosaic: mosaic, canvasSize: canvasSize)
        case .text:
            drawText(item, in: context)
        case .number:
            drawNumber(item, in: context)
        }
    }

    // MARK: - Shapes

    private static func drawArrow(_ item: Annotation, in context: CGContext) {
        let width = item.style.lineWidth
        let dx = item.end.x - item.start.x, dy = item.end.y - item.start.y
        let length = hypot(dx, dy)
        guard length > 0 else { return }
        let ux = dx / length, uy = dy / length
        let headLength = min(max(width * 4.5, 12), length)
        let headHalfWidth = max(width * 2, 6)
        let neck = CGPoint(x: item.end.x - ux * headLength, y: item.end.y - uy * headLength)

        context.move(to: item.start)
        context.addLine(to: CGPoint(x: neck.x + ux * width / 2, y: neck.y + uy * width / 2))
        context.strokePath()

        context.move(to: item.end)
        context.addLine(to: CGPoint(x: neck.x - uy * headHalfWidth, y: neck.y + ux * headHalfWidth))
        context.addLine(to: CGPoint(x: neck.x + uy * headHalfWidth, y: neck.y - ux * headHalfWidth))
        context.closePath()
        context.fillPath()
    }

    /// A curve through the midpoints of the samples, which hides the jitter of a mouse.
    static func smoothPath(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else {
            path.addLine(to: points.last ?? first)
            return path
        }
        for index in 1..<points.count - 1 {
            let current = points[index], next = points[index + 1]
            path.addQuadCurve(to: CGPoint(x: (current.x + next.x) / 2, y: (current.y + next.y) / 2), control: current)
        }
        path.addLine(to: points[points.count - 1])
        return path
    }

    private static func drawMosaic(_ item: Annotation, in context: CGContext, mosaic: MosaicProvider?, canvasSize: CGSize) {
        guard let image = mosaic?.image(blur: item.style.mosaicBlur, strength: item.style.mosaicStrength) else {
            // Without the screen image there is nothing to scramble; cover the area instead.
            context.setFillColor(CGColor(gray: 0.5, alpha: 1))
            context.fill(CGRect(origin: .zero, size: canvasSize))
            return
        }
        drawUpright(image, in: CGRect(origin: .zero, size: canvasSize), context: context)
    }

    /// Draws an image the right way up in a context whose y axis points down.
    static func drawUpright(_ image: CGImage, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    // MARK: - Text

    static func font(for style: AnnotationStyle) -> NSFont {
        .systemFont(ofSize: style.fontSize, weight: .semibold)
    }

    static func textColor(for style: AnnotationStyle) -> NSColor {
        if style.textBackground {
            return style.color.prefersDarkText ? NSColor(white: 0.1, alpha: 1) : .white
        }
        return NSColor(cgColor: style.color.cgColor) ?? .systemRed
    }

    static func textAttributes(for style: AnnotationStyle) -> [NSAttributedString.Key: Any] {
        [.font: font(for: style), .foregroundColor: textColor(for: style)]
    }

    static func textSize(_ text: String, style: AnnotationStyle) -> CGSize {
        let size = (text as NSString).size(withAttributes: textAttributes(for: style))
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    private static func withAppKitContext(_ context: CGContext, _ body: () -> Void) {
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        body()
        NSGraphicsContext.current = previous
    }

    private static func drawText(_ item: Annotation, in context: CGContext) {
        if item.style.textBackground {
            let frame = item.textFrame
            context.addPath(CGPath(roundedRect: frame, cornerWidth: 5, cornerHeight: 5, transform: nil))
            context.fillPath()
        } else {
            // A soft dark edge keeps coloured text readable on any background.
            context.setShadow(offset: .zero, blur: 2, color: CGColor(gray: 0, alpha: 0.45))
        }
        withAppKitContext(context) {
            (item.text as NSString).draw(at: item.start, withAttributes: textAttributes(for: item.style))
        }
    }

    private static func drawNumber(_ item: Annotation, in context: CGContext) {
        let radius = item.numberRadius
        if item.hasPointer {
            let dx = item.end.x - item.start.x, dy = item.end.y - item.start.y
            let length = hypot(dx, dy)
            let ux = dx / length, uy = dy / length
            let half = radius * 0.55
            context.move(to: item.end)
            context.addLine(to: CGPoint(x: item.start.x - uy * half, y: item.start.y + ux * half))
            context.addLine(to: CGPoint(x: item.start.x + uy * half, y: item.start.y - ux * half))
            context.closePath()
            context.fillPath()
        }
        let circle = CGRect(x: item.start.x - radius, y: item.start.y - radius, width: radius * 2, height: radius * 2)
        context.fillEllipse(in: circle)
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.9))
        context.setLineWidth(1.5)
        context.strokeEllipse(in: circle.insetBy(dx: 0.75, dy: 0.75))

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: radius * 1.1, weight: .bold),
            .foregroundColor: item.style.color.prefersDarkText ? NSColor(white: 0.1, alpha: 1) : NSColor.white,
        ]
        let label = "\(item.number)" as NSString
        let size = label.size(withAttributes: attributes)
        withAppKitContext(context) {
            label.draw(at: CGPoint(x: item.start.x - size.width / 2, y: item.start.y - size.height / 2), withAttributes: attributes)
        }
    }
}
