import Foundation

/// The buttons in the annotation toolbar. Some stand for two shapes, chosen in the options bar.
enum AnnotationTool: String, CaseIterable, Codable, Sendable, Identifiable {
    case shape, arrow, pen, highlighter, mosaic, text, number, eraser

    var id: String { rawValue }

    var hasColor: Bool {
        self != .mosaic && self != .eraser
    }

    var hasLineWidth: Bool {
        switch self {
        case .shape, .arrow, .pen, .highlighter: true
        default: false
        }
    }
}

/// How each tool was last set up. Remembered between screenshots.
struct ToolOptions: Equatable, Codable, Sendable {
    private var colors: [String: Int] = [:]
    private var widths: [String: Int] = [:]
    var shapeIsEllipse = false
    var shapeFilled = false
    var arrowIsLine = false
    var fontSizeIndex = 1
    var textBackground = false
    var numberSizeIndex = 1
    var mosaicBlur = false
    var mosaicRect = false
    var mosaicStrength = 1

    init() {}

    func colorIndex(for tool: AnnotationTool) -> Int {
        // Yellow is what a highlighter is expected to be; everything else starts red.
        let index = colors[tool.rawValue] ?? (tool == .highlighter ? 2 : 0)
        return min(max(index, 0), RGBAColor.presets.count - 1)
    }

    mutating func setColorIndex(_ index: Int, for tool: AnnotationTool) {
        colors[tool.rawValue] = index
    }

    func widthIndex(for tool: AnnotationTool) -> Int {
        min(max(widths[tool.rawValue] ?? 1, 0), AnnotationStyle.lineWidths.count - 1)
    }

    mutating func setWidthIndex(_ index: Int, for tool: AnnotationTool) {
        widths[tool.rawValue] = index
    }

    /// What dragging with `tool` draws; the eraser draws nothing.
    func kind(for tool: AnnotationTool) -> AnnotationKind? {
        switch tool {
        case .shape: shapeIsEllipse ? .ellipse : .rectangle
        case .arrow: arrowIsLine ? .line : .arrow
        case .pen: .pen
        case .highlighter: .highlighter
        case .mosaic: mosaicRect ? .mosaicRect : .mosaicBrush
        case .text: .text
        case .number: .number
        case .eraser: nil
        }
    }

    func style(for tool: AnnotationTool) -> AnnotationStyle {
        var style = AnnotationStyle()
        style.color = RGBAColor.presets[colorIndex(for: tool)]
        style.lineWidth = AnnotationStyle.lineWidths[widthIndex(for: tool)]
        style.filled = tool == .shape && shapeFilled
        let sizeIndex = tool == .number ? numberSizeIndex : fontSizeIndex
        style.fontSize = AnnotationStyle.fontSizes[min(max(sizeIndex, 0), AnnotationStyle.fontSizes.count - 1)]
        style.textBackground = textBackground
        style.mosaicBlur = mosaicBlur
        style.mosaicStrength = min(max(mosaicStrength, 0), 2)
        return style
    }

    /// Shows `annotation`'s own style in the options bar when it is selected.
    mutating func adopt(from annotation: Annotation) {
        let tool = annotation.kind.tool
        if tool.hasColor, let index = RGBAColor.presets.firstIndex(of: annotation.style.color) {
            setColorIndex(index, for: tool)
        }
        if tool.hasLineWidth, let index = AnnotationStyle.lineWidths.firstIndex(of: annotation.style.lineWidth) {
            setWidthIndex(index, for: tool)
        }
        let sizeIndex = AnnotationStyle.fontSizes.firstIndex(of: annotation.style.fontSize)
        switch annotation.kind {
        case .rectangle, .ellipse:
            shapeIsEllipse = annotation.kind == .ellipse
            shapeFilled = annotation.style.filled
        case .arrow, .line:
            arrowIsLine = annotation.kind == .line
        case .mosaicBrush, .mosaicRect:
            mosaicRect = annotation.kind == .mosaicRect
            mosaicBlur = annotation.style.mosaicBlur
            mosaicStrength = annotation.style.mosaicStrength
        case .text:
            fontSizeIndex = sizeIndex ?? fontSizeIndex
            textBackground = annotation.style.textBackground
        case .number:
            numberSizeIndex = sizeIndex ?? numberSizeIndex
        case .pen, .highlighter:
            break
        }
    }

    /// Carries the options that apply to `annotation` over from the options bar, so changing a
    /// swatch restyles the selected annotation.
    func apply(to annotation: inout Annotation, tool: AnnotationTool) {
        let fresh = style(for: tool)
        if tool.hasColor { annotation.style.color = fresh.color }
        if tool.hasLineWidth { annotation.style.lineWidth = fresh.lineWidth }
        switch tool {
        case .shape: annotation.style.filled = fresh.filled
        case .text:
            annotation.style.fontSize = fresh.fontSize
            annotation.style.textBackground = fresh.textBackground
        case .number: annotation.style.fontSize = fresh.fontSize
        case .mosaic:
            annotation.style.mosaicBlur = fresh.mosaicBlur
            annotation.style.mosaicStrength = fresh.mosaicStrength
        default: break
        }
    }
}

extension AnnotationKind {
    /// The toolbar button that makes this kind of annotation.
    var tool: AnnotationTool {
        switch self {
        case .rectangle, .ellipse: .shape
        case .arrow, .line: .arrow
        case .pen: .pen
        case .highlighter: .highlighter
        case .mosaicBrush, .mosaicRect: .mosaic
        case .text: .text
        case .number: .number
        }
    }
}
