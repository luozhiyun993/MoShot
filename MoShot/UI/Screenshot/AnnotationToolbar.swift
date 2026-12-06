import SwiftUI

/// What the annotation toolbar shows and what it reports back. Owned by the overlay controller.
@MainActor
final class AnnotationToolbarModel: ObservableObject {
    /// The tool that drags draw with; `nil` moves and resizes instead.
    @Published var tool: AnnotationTool?
    /// The tool whose options are showing: the selected annotation's, otherwise the current tool.
    @Published var optionsTool: AnnotationTool?
    @Published var options = ToolOptions()
    @Published var canUndo = false
    @Published var canRedo = false
    /// The options bar goes above the toolbar when the toolbar sits above the selection.
    @Published var optionsAbove = false

    var selectTool: (AnnotationTool) -> Void = { _ in }
    var changeOptions: (ToolOptions) -> Void = { _ in }
    var perform: (ShortcutAction) -> Void = { _ in }
    var cancel: () -> Void = {}
    /// The keys for an action as the user set them, for tooltips.
    var shortcut: (ShortcutAction) -> String? = { _ in nil }
    /// A button gained or lost the pointer; the frame is in the toolbar's own coordinates.
    var hover: (String?, CGRect) -> Void = { _, _ in }

    func title(_ name: String, _ actions: ShortcutAction...) -> String {
        let keys = actions.compactMap(shortcut)
        return keys.isEmpty ? name : "\(name)  \(keys.joined(separator: " / "))"
    }
}

/// The bar under the selection: tools, undo and redo, and what to do with the screenshot.
struct AnnotationToolbar: View {
    @ObservedObject var model: AnnotationToolbarModel

    nonisolated static let coordinateSpace = "annotation-toolbar"
    static let barHeight: CGFloat = 44
    static let optionsHeight: CGFloat = 36
    static let spacing: CGFloat = 8
    /// Room to keep free next to the selection, so the bars do not jump when options appear.
    static let reservedHeight = barHeight + spacing + optionsHeight

    private var accent: Color { Color(nsColor: .controlAccentColor) }

    var body: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            if model.optionsAbove { optionsBar }
            mainBar
            if !model.optionsAbove { optionsBar }
        }
        .coordinateSpace(.named(Self.coordinateSpace))
        .focusable(false)
        .fixedSize()
    }

    // MARK: - Main bar

    private var mainBar: some View {
        HStack(spacing: 2) {
            toolButton(.shape, model.options.shapeIsEllipse ? "circle" : "rectangle",
                       model.title(L10n.toolShape, .toolRectangle, .toolEllipse))
            toolButton(.arrow, model.options.arrowIsLine ? "line.diagonal" : "arrow.up.right",
                       model.title(L10n.toolArrow, .toolArrow, .toolLine))
            toolButton(.pen, "pencil.tip", model.title(L10n.toolPen, .toolPen))
            toolButton(.highlighter, "highlighter", model.title(L10n.toolHighlighter, .toolHighlighter))
            toolButton(.mosaic, "square.grid.3x3.fill", model.title(L10n.toolMosaic, .toolMosaic))
            toolButton(.text, "textformat", model.title(L10n.toolText, .toolText))
            toolButton(.number, "1.circle", model.title(L10n.toolNumber, .toolNumber))
            toolButton(.eraser, "eraser", model.title(L10n.toolEraser, .toolEraser))

            separator

            BarButton(model: model, systemImage: "arrow.uturn.backward", title: model.title(L10n.undo, .undo),
                      isEnabled: model.canUndo) { model.perform(.undo) }
            BarButton(model: model, systemImage: "arrow.uturn.forward", title: model.title(L10n.redo, .redo),
                      isEnabled: model.canRedo) { model.perform(.redo) }

            separator

            BarButton(model: model, systemImage: "scroll", title: model.title(L10n.scrollCapture, .scrollCapture)) {
                model.perform(.scrollCapture)
            }
            BarButton(model: model, systemImage: "text.viewfinder", title: model.title(L10n.recognizeText, .recognizeSelection)) {
                model.perform(.recognizeSelection)
            }

            separator

            BarButton(model: model, systemImage: "xmark", title: "\(L10n.cancel)  ⎋") { model.cancel() }
            BarButton(model: model, systemImage: "pin", title: model.title(L10n.pinToScreen, .pin)) { model.perform(.pin) }
            BarButton(model: model, systemImage: "square.and.arrow.down", title: model.title(L10n.save, .save)) {
                // Holding Option asks where to save instead of using the screenshot folder.
                model.perform(NSEvent.modifierFlags.contains(.option) ? .saveAs : .save)
            }

            Button { model.perform(.copy) } label: {
                Label(L10n.copy, systemImage: "doc.on.doc")
            }
            .buttonStyle(.prominent(accent))
            .controlSize(.large)
            .padding(.leading, 6)
            .accessibilityLabel(L10n.copy)
        }
        .padding(.horizontal, 6)
        .frame(height: Self.barHeight)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.15)))
    }

    private var separator: some View {
        Rectangle()
            .fill(.primary.opacity(0.15))
            .frame(width: 1, height: 20)
            .padding(.horizontal, 5)
    }

    private func toolButton(_ tool: AnnotationTool, _ systemImage: String, _ title: String) -> some View {
        let selected = model.tool == tool
        return BarButton(
            model: model, systemImage: systemImage, title: title, isSelected: selected,
            dot: selected && tool.hasColor ? Color(cgColor: RGBAColor.presets[model.options.colorIndex(for: tool)].cgColor) : nil
        ) {
            model.selectTool(tool)
        }
    }

    // MARK: - Options bar

    @ViewBuilder
    private var optionsBar: some View {
        if let tool = model.optionsTool, tool != .eraser {
            HStack(spacing: 10) {
                if tool.hasColor {
                    colors(for: tool)
                }
                if tool.hasLineWidth {
                    divider
                    widths(for: tool)
                }
                extras(for: tool)
            }
            .padding(.horizontal, 10)
            .frame(height: Self.optionsHeight)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.15)))
        }
    }

    private var divider: some View {
        Rectangle().fill(.primary.opacity(0.15)).frame(width: 1, height: 16)
    }

    private func change(_ edit: (inout ToolOptions) -> Void) {
        var options = model.options
        edit(&options)
        model.changeOptions(options)
    }

    private func colors(for tool: AnnotationTool) -> some View {
        HStack(spacing: 6) {
            ForEach(RGBAColor.presets.indices, id: \.self) { index in
                let selected = model.options.colorIndex(for: tool) == index
                Button {
                    change { $0.setColorIndex(index, for: tool) }
                } label: {
                    Circle()
                        .fill(Color(cgColor: RGBAColor.presets[index].cgColor))
                        .frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 0.5))
                        .padding(3)
                        .overlay(Circle().strokeBorder(selected ? accent : .clear, lineWidth: 2))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.color)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    /// Three dots of growing size, used for line widths, text sizes and mosaic strengths.
    private func sizeDots(_ label: String, selected: Int, choose: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                Button {
                    choose(index)
                } label: {
                    Circle()
                        .fill(.primary)
                        .frame(width: CGFloat(4 + index * 3), height: CGFloat(4 + index * 3))
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6).fill(selected == index ? accent.opacity(0.22) : .clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label)
                .accessibilityAddTraits(selected == index ? .isSelected : [])
            }
        }
    }

    private func widths(for tool: AnnotationTool) -> some View {
        sizeDots(L10n.lineWidth, selected: model.options.widthIndex(for: tool)) { index in
            change { $0.setWidthIndex(index, for: tool) }
        }
    }

    private func choice(_ systemImage: String, _ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        BarButton(model: model, systemImage: systemImage, title: title, isSelected: selected, side: 24, action: action)
    }

    @ViewBuilder
    private func extras(for tool: AnnotationTool) -> some View {
        switch tool {
        case .shape:
            divider
            HStack(spacing: 2) {
                choice("rectangle", model.title(L10n.rectangle, .toolRectangle), selected: !model.options.shapeIsEllipse) {
                    change { $0.shapeIsEllipse = false }
                }
                choice("circle", model.title(L10n.ellipse, .toolEllipse), selected: model.options.shapeIsEllipse) {
                    change { $0.shapeIsEllipse = true }
                }
            }
            divider
            HStack(spacing: 2) {
                choice("square", L10n.outline, selected: !model.options.shapeFilled) {
                    change { $0.shapeFilled = false }
                }
                choice("square.fill", L10n.filled, selected: model.options.shapeFilled) {
                    change { $0.shapeFilled = true }
                }
            }
        case .arrow:
            divider
            HStack(spacing: 2) {
                choice("arrow.up.right", model.title(L10n.toolArrow, .toolArrow), selected: !model.options.arrowIsLine) {
                    change { $0.arrowIsLine = false }
                }
                choice("line.diagonal", model.title(L10n.line, .toolLine), selected: model.options.arrowIsLine) {
                    change { $0.arrowIsLine = true }
                }
            }
        case .mosaic:
            HStack(spacing: 2) {
                choice("paintbrush.pointed", L10n.mosaicBrush, selected: !model.options.mosaicRect) {
                    change { $0.mosaicRect = false }
                }
                choice("rectangle.dashed", L10n.mosaicArea, selected: model.options.mosaicRect) {
                    change { $0.mosaicRect = true }
                }
            }
            divider
            HStack(spacing: 2) {
                choice("square.grid.3x3.fill", L10n.pixelate, selected: !model.options.mosaicBlur) {
                    change { $0.mosaicBlur = false }
                }
                choice("drop.fill", L10n.blur, selected: model.options.mosaicBlur) {
                    change { $0.mosaicBlur = true }
                }
            }
            divider
            sizeDots(L10n.strength, selected: model.options.mosaicStrength) { index in
                change { $0.mosaicStrength = index }
            }
        case .text:
            divider
            sizeDots(L10n.textSize, selected: model.options.fontSizeIndex) { index in
                change { $0.fontSizeIndex = index }
            }
            divider
            choice("character.textbox", L10n.textBackground, selected: model.options.textBackground) {
                change { $0.textBackground.toggle() }
            }
        case .number:
            divider
            sizeDots(L10n.textSize, selected: model.options.numberSizeIndex) { index in
                change { $0.numberSizeIndex = index }
            }
        case .pen, .highlighter, .eraser:
            EmptyView()
        }
    }
}

/// An icon button that reports hovering, so the controller can show a tooltip. System tooltips
/// do not appear over the overlay, which sits above them.
private struct BarButton: View {
    let model: AnnotationToolbarModel
    var systemImage: String
    var title: String
    var isSelected = false
    var dot: Color?
    var isEnabled = true
    var side: CGFloat = 36
    var action: () -> Void

    @State private var hovering = false
    @State private var frame = CGRect.zero

    var body: some View {
        let accent = Color(nsColor: .controlAccentColor)
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: side > 30 ? 16 : 12, weight: .medium))
                .foregroundStyle(isSelected ? accent : Color.primary)
                .frame(width: side, height: side)
                .background(
                    RoundedRectangle(cornerRadius: side > 30 ? 8 : 6)
                        .fill(isSelected ? accent.opacity(0.22) : hovering && isEnabled ? Color.primary.opacity(0.1) : .clear)
                )
                .overlay(alignment: .bottomTrailing) {
                    if let dot {
                        Circle()
                            .fill(dot)
                            .frame(width: 7, height: 7)
                            .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1))
                            .padding(4)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.35)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(AnnotationToolbar.coordinateSpace))
        } action: { newValue in
            frame = newValue
        }
        .onHover { inside in
            hovering = inside
            model.hover(inside ? title : nil, frame)
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
