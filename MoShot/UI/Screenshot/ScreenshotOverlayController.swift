import AppKit
import SwiftUI

/// The box that follows the pointer before a selection exists, in one screen's coordinates.
struct HoverTarget: Equatable {
    var rect: CGRect
    var name: String
}

/// What the user ended up with.
struct ScreenshotCapture {
    /// At the scale chosen in Settings; this is what gets copied and saved.
    var output: RenderedScreenshot
    /// At the screen's own pixel density; this is what gets pinned.
    var native: RenderedScreenshot
    /// Where the selection was, in AppKit's global coordinates (origin bottom-left).
    var screenRect: CGRect
    /// The display the selection is on, and that screen's frame in AppKit's global coordinates.
    var displayID: CGDirectDisplayID
    var screenFrame: CGRect
    /// The selection in the display's own points (origin top-left).
    var localRect: CGRect
}

/// A spinner on a dark tile, shown in the selection while its text is being recognised.
private final class BusyView: NSView {
    private let spinner = NSProgressIndicator()

    override init(frame: CGRect) {
        super.init(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
        layer?.cornerRadius = 10
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.appearance = NSAppearance(named: .darkAqua)
        spinner.sizeToFit()
        spinner.setFrameOrigin(CGPoint(x: (44 - spinner.frame.width) / 2, y: (44 - spinner.frame.height) / 2))
        addSubview(spinner)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setAnimating(_ animating: Bool) {
        if animating {
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
        }
    }
}

/// A small dark label, used for the toolbar's tooltips.
private final class TipView: NSView {
    private let label = NSTextField(labelWithString: "")

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
        layer?.cornerRadius = 5
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .white
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setText(_ text: String) {
        label.stringValue = text
        label.sizeToFit()
        setFrameSize(CGSize(width: label.frame.width + 14, height: label.frame.height + 8))
        label.setFrameOrigin(CGPoint(x: 7, y: 4))
    }
}

/// Shows the frozen screens and lets the user pick a region, mark it up and send it somewhere.
@MainActor
final class ScreenshotOverlayController {
    enum Output {
        /// Return or a double-click: what Settings says, copy by default.
        case enter
        case copy, save, saveAs, pin
        /// Read the text in the selection; no picture is kept.
        case recognizeText
        /// Go on to a scrolling screenshot of the selection.
        case scrollCapture
    }

    enum Mode {
        /// Select, annotate, then copy, save or pin.
        case screenshot
        /// Select, and the text in the selection is recognised straight away.
        case text
    }

    /// Anything smaller is a slip of the mouse.
    static let minimumSelection: CGFloat = 8

    private struct ScreenContext {
        let snapshot: DisplaySnapshot
        /// Pixels per point of the snapshot's image.
        let imageScale: CGFloat
        let panel: OverlayPanel
        let canvas: ScreenshotCanvasView
        let dim: DimView
        let sampler: PixelSampler?
        let mosaic: MosaicProvider
    }

    let settings: AppSettings
    let mode: Mode
    var onOutput: ((Output, ScreenshotCapture) -> Void)?
    var onCancel: (() -> Void)?

    private let detector: TargetDetector
    private var contexts: [ScreenContext] = []
    private let model = AnnotationToolbarModel()
    private var toolbarHost: NSHostingView<AnnotationToolbar>?
    private var toolbarVisible = true
    private let tip = TipView(frame: .zero)
    private var tipTask: Task<Void, Never>?
    private let busyView = BusyView(frame: .zero)
    private var busyTask: Task<Void, Never>?
    /// The text in the selection is being recognised; only Esc does anything.
    private(set) var isBusy = false

    private(set) var activeScreen: Int?
    private(set) var selection: CGRect?

    var document = AnnotationDocument() {
        didSet {
            if selectedID != nil, document.item(selectedID) == nil {
                selectedID = nil
            }
            model.canUndo = document.canUndo
            model.canRedo = document.canRedo
            redraw()
        }
    }

    var selectedID: UUID? {
        didSet {
            guard selectedID != oldValue else { return }
            if let selected = document.item(selectedID) {
                var options = settings.toolOptions
                options.adopt(from: selected)
                settings.toolOptions = options
                model.options = options
            }
            refreshOptionsTool()
            redraw()
        }
    }

    private(set) var tool: AnnotationTool? {
        didSet {
            model.tool = tool
            refreshOptionsTool()
        }
    }

    var options: ToolOptions { settings.toolOptions }

    /// Whether the magnifier shows the colour as #RRGGBB or as "R, G, B".
    var showsHexColor = true
    private(set) var flashMessage: String?
    private var flashTask: Task<Void, Never>?

    private var hoverChain: [DetectedTarget] = []
    private var hoverLevel = 0
    private var hoverScreen: Int?
    private var hoverAnchor: CGRect?

    init(settings: AppSettings, detector: TargetDetector, mode: Mode = .screenshot) {
        self.settings = settings
        self.detector = detector
        self.mode = mode
    }

    /// What the badge at the top says before anything is selected.
    var hint: String {
        mode == .text ? L10n.textRecognitionHint : L10n.screenshotHint
    }

    // MARK: - Presenting

    func present(_ snapshots: [DisplaySnapshot]) {
        let mouse = NSEvent.mouseLocation
        var keyIndex = 0

        for snapshot in snapshots {
            let size = snapshot.screenFrame.size
            let bounds = CGRect(origin: .zero, size: size)
            let imageScale = CGFloat(snapshot.image.width) / max(size.width, 1)
            let panel = OverlayPanel(frame: snapshot.screenFrame, acceptsMouse: true)

            let container = NSView(frame: bounds)
            let frozen = FrozenImageView(frame: bounds, image: snapshot.image)
            let dim = DimView(frame: bounds)
            let canvas = ScreenshotCanvasView(frame: bounds)
            canvas.controller = self
            canvas.screenIndex = contexts.count
            for view in [frozen, dim, canvas] {
                view.autoresizingMask = [.width, .height]
                container.addSubview(view)
            }
            panel.contentView = container
            panel.acceptsMouseMovedEvents = true

            contexts.append(ScreenContext(
                snapshot: snapshot,
                imageScale: imageScale,
                panel: panel,
                canvas: canvas,
                dim: dim,
                sampler: PixelSampler(image: snapshot.image, scale: imageScale),
                mosaic: MosaicProvider(image: snapshot.image, scale: imageScale)
            ))
            if snapshot.screenFrame.contains(mouse) {
                keyIndex = contexts.count - 1
            }
        }

        model.options = settings.toolOptions
        model.selectTool = { [weak self] tool in self?.toggleTool(tool) }
        model.changeOptions = { [weak self] options in self?.setOptions(options) }
        model.perform = { [weak self] action in self?.perform(action, at: nil, screen: self?.activeScreen ?? 0) }
        model.cancel = { [weak self] in self?.cancel() }
        model.shortcut = { [settings] action in settings.combo(for: action)?.displayString }
        model.hover = { [weak self] text, frame in self?.showTip(text, buttonFrame: frame) }
        let host = NSHostingView(rootView: AnnotationToolbar(model: model))
        host.isHidden = true
        toolbarHost = host
        tip.isHidden = true

        for context in contexts {
            context.panel.orderFrontRegardless()
        }
        guard contexts.indices.contains(keyIndex) else { return }
        let key = contexts[keyIndex]
        key.panel.makeKey()
        key.panel.makeFirstResponder(key.canvas)
        // The pointer may not move for a while; show what is under it straight away.
        let local = CGPoint(x: mouse.x - key.snapshot.screenFrame.minX, y: key.snapshot.screenFrame.maxY - mouse.y)
        key.canvas.mousePoint = local
        updateHover(at: local, screen: keyIndex)
        key.canvas.needsDisplay = true
    }

    func close() {
        tipTask?.cancel()
        flashTask?.cancel()
        busyTask?.cancel()
        busyView.removeFromSuperview()
        tip.removeFromSuperview()
        toolbarHost?.removeFromSuperview()
        toolbarHost = nil
        for context in contexts {
            context.panel.orderOut(nil)
            context.panel.contentView = nil
        }
        contexts.removeAll()
        NSCursor.arrow.set()
    }

    /// Takes the overlay off screen without losing its state, while a save panel is up.
    func setHidden(_ hidden: Bool) {
        for context in contexts {
            if hidden {
                context.panel.orderOut(nil)
            } else {
                context.panel.orderFrontRegardless()
            }
        }
        if !hidden, let index = activeScreen ?? contexts.indices.first, contexts.indices.contains(index) {
            contexts[index].panel.makeKey()
            contexts[index].panel.makeFirstResponder(contexts[index].canvas)
        }
    }

    /// Shows a short message at the top of the screen for a moment.
    func flash(_ message: String) {
        flashMessage = message
        redrawAll()
        flashTask?.cancel()
        flashTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.flashMessage = nil
            self?.redrawAll()
        }
    }

    /// Recognition takes a moment: block input, and show a spinner if it takes more than that.
    func setBusy(_ busy: Bool) {
        isBusy = busy
        busyTask?.cancel()
        busyView.setAnimating(false)
        busyView.removeFromSuperview()
        layoutToolbar()
        guard busy else { return }
        busyTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, self.isBusy, let canvas = self.activeCanvas, let rect = self.selection else { return }
            let size = self.busyView.frame.size
            self.busyView.setFrameOrigin(CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
            canvas.addSubview(self.busyView)
            self.busyView.setAnimating(true)
        }
    }

    /// Nothing came of the recognition: say why and let the user choose again.
    func recognitionFailed(_ message: String) {
        setBusy(false)
        if mode == .text, let index = activeScreen {
            setSelection(nil, screen: index)
            if contexts.indices.contains(index), let point = contexts[index].canvas.mousePoint {
                updateHover(at: point, screen: index)
            }
        }
        flash(message)
    }

    private var activeCanvas: ScreenshotCanvasView? {
        activeScreen.flatMap { contexts.indices.contains($0) ? contexts[$0].canvas : nil }
    }

    private func redraw() {
        activeCanvas?.needsDisplay = true
    }

    private func redrawAll() {
        for context in contexts {
            context.canvas.needsDisplay = true
        }
    }

    // MARK: - What the canvases ask

    var hasSelection: Bool {
        selection != nil
    }

    func selection(forScreen index: Int) -> CGRect? {
        activeScreen == index ? selection : nil
    }

    func mosaic(forScreen index: Int) -> MosaicProvider? {
        contexts.indices.contains(index) ? contexts[index].mosaic : nil
    }

    func sample(at point: CGPoint, screen index: Int) -> PixelSample? {
        contexts.indices.contains(index) ? contexts[index].sampler?.sample(at: point) : nil
    }

    func screenIndex(containingMouse mouse: CGPoint) -> Int? {
        contexts.firstIndex { $0.snapshot.screenFrame.contains(mouse) }
    }

    // MARK: - Selection

    func setSelection(_ rect: CGRect?, screen index: Int) {
        let previous = activeScreen
        selection = rect
        activeScreen = rect == nil ? nil : index
        if let previous, previous != index, contexts.indices.contains(previous) {
            contexts[previous].canvas.needsDisplay = true
        }
        if contexts.indices.contains(index) {
            contexts[index].canvas.needsDisplay = true
        }
        applyDim(animated: false)
        layoutToolbar()
    }

    func setToolbarVisible(_ visible: Bool) {
        toolbarVisible = visible
        layoutToolbar()
    }

    func selectFullScreen(screen index: Int) {
        guard contexts.indices.contains(index) else { return }
        setSelection(contexts[index].canvas.bounds, screen: index)
    }

    /// The arrow keys move the selected annotation, or the selection when none is selected.
    func nudge(dx: CGFloat, dy: CGFloat) {
        if var selected = document.item(selectedID) {
            selected.translate(dx: dx, dy: dy)
            document.perform { $0.update(selected) }
        } else if let index = activeScreen, let rect = selection, contexts.indices.contains(index) {
            setSelection(OverlayLayout.clamp(rect.offsetBy(dx: dx, dy: dy), to: contexts[index].canvas.bounds), screen: index)
        }
    }

    func deleteSelectedAnnotation() {
        guard let id = selectedID else { return }
        document.perform { $0.remove(id) }
    }

    /// Right-click: back to choosing a region, or out when there is none.
    func stepBack() {
        guard let index = activeScreen, selection != nil else {
            cancel()
            return
        }
        activeCanvas?.finishEditing()
        document = AnnotationDocument()
        tool = nil
        setSelection(nil, screen: index)
        if contexts.indices.contains(index), let point = contexts[index].canvas.mousePoint {
            updateHover(at: point, screen: index)
        }
    }

    func cancel() {
        onCancel?()
    }

    // MARK: - Smart selection

    func hoverTarget(forScreen index: Int) -> HoverTarget? {
        guard selection == nil, hoverScreen == index, contexts.indices.contains(index),
              hoverChain.indices.contains(hoverLevel)
        else { return nil }
        let target = hoverChain[hoverLevel]
        let origin = contexts[index].snapshot.displayBounds.origin
        let local = target.rect.offsetBy(dx: -origin.x, dy: -origin.y).intersection(contexts[index].canvas.bounds)
        return local.isNull ? nil : HoverTarget(rect: local, name: target.name)
    }

    func updateHover(at point: CGPoint, screen index: Int) {
        guard settings.smartDetect, selection == nil, contexts.indices.contains(index) else { return }
        let origin = contexts[index].snapshot.displayBounds.origin
        let chain = detector.chain(at: CGPoint(x: point.x + origin.x, y: point.y + origin.y))
        let anchor = chain.last { $0.kind == .window }?.rect
        // The level the user chose holds while the pointer stays over the same window.
        if anchor != hoverAnchor || hoverScreen != index || hoverChain.isEmpty {
            hoverLevel = TargetDetector.defaultLevel(in: chain)
        }
        let previous = hoverScreen
        hoverAnchor = anchor
        hoverChain = chain
        hoverScreen = index
        hoverLevel = max(min(hoverLevel, chain.count - 1), 0)
        if let previous, previous != index, contexts.indices.contains(previous) {
            contexts[previous].canvas.needsDisplay = true
        }
        applyDim(animated: true)
    }

    func clearHover(screen index: Int) {
        guard hoverScreen == index else { return }
        hoverScreen = nil
        hoverChain = []
        hoverAnchor = nil
        applyDim(animated: false)
    }

    /// The wheel and Tab walk between the whole screen and smaller targets.
    func changeHoverLevel(by delta: Int, screen index: Int) {
        guard hoverScreen == index, !hoverChain.isEmpty else { return }
        let level = max(min(hoverLevel + delta, hoverChain.count - 1), 0)
        guard level != hoverLevel else { return }
        hoverLevel = level
        applyDim(animated: true)
        if contexts.indices.contains(index) {
            contexts[index].canvas.needsDisplay = true
        }
    }

    /// A click turns the highlighted target into the selection.
    func adoptHover(screen index: Int) {
        guard let target = hoverTarget(forScreen: index) else { return }
        setSelection(target.rect, screen: index)
    }

    private func applyDim(animated: Bool) {
        for (index, context) in contexts.enumerated() {
            if activeScreen == index, let selection {
                context.dim.setHole(selection, animated: false)
            } else if let target = hoverTarget(forScreen: index) {
                context.dim.setHole(target.rect, animated: animated)
            } else {
                context.dim.setHole(nil, animated: false)
            }
        }
    }

    // MARK: - Tools

    private func refreshOptionsTool() {
        let shown = document.item(selectedID)?.kind.tool ?? tool
        if model.optionsTool != shown {
            model.optionsTool = shown
            layoutToolbar()
        }
    }

    /// Picking the current tool again goes back to moving and resizing.
    private func toggleTool(_ picked: AnnotationTool) {
        setTool(tool == picked ? nil : picked)
    }

    private func setTool(_ newTool: AnnotationTool?) {
        guard hasSelection else { return }
        activeCanvas?.finishEditing()
        selectedID = nil
        tool = newTool
        activeCanvas?.window?.invalidateCursorRects(for: activeCanvas ?? NSView())
    }

    private func setOptions(_ options: ToolOptions) {
        settings.toolOptions = options
        model.options = options
        guard var selected = document.item(selectedID) else { return }
        options.apply(to: &selected, tool: selected.kind.tool)
        if selected.kind == .text {
            selected.textSize = AnnotationRenderer.textSize(selected.text, style: selected.style)
        }
        document.perform { $0.update(selected) }
    }

    private func setVariant(_ tool: AnnotationTool, _ edit: (inout ToolOptions) -> Void) {
        guard hasSelection else { return }
        var options = settings.toolOptions
        edit(&options)
        settings.toolOptions = options
        model.options = options
        setTool(tool)
    }

    /// Carries out a shortcut or a toolbar button.
    func perform(_ action: ShortcutAction, at point: CGPoint?, screen index: Int) {
        switch action {
        case .toolPointer: setTool(nil)
        case .toolRectangle: setVariant(.shape) { $0.shapeIsEllipse = false }
        case .toolEllipse: setVariant(.shape) { $0.shapeIsEllipse = true }
        case .toolArrow: setVariant(.arrow) { $0.arrowIsLine = false }
        case .toolLine: setVariant(.arrow) { $0.arrowIsLine = true }
        case .toolPen: setTool(.pen)
        case .toolHighlighter: setTool(.highlighter)
        case .toolMosaic: setTool(.mosaic)
        case .toolText: setTool(.text)
        case .toolNumber: setTool(.number)
        case .toolEraser: setTool(.eraser)
        case .undo:
            activeCanvas?.finishEditing()
            document.undo()
        case .redo:
            activeCanvas?.finishEditing()
            document.redo()
        case .copy: finish(.copy)
        case .save: finish(.save)
        case .saveAs: finish(.saveAs)
        case .pin: finish(.pin)
        case .scrollCapture:
            if hasSelection { finish(.scrollCapture) }
        case .recognizeSelection:
            if hasSelection { finish(.recognizeText) }
        case .copyColor:
            guard let point, let sample = sample(at: point, screen: index) else { return }
            let text = sample.colorText(hex: showsHexColor)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            flash(L10n.copiedColor(text))
        default:
            break
        }
    }

    // MARK: - Output

    func finish(_ requested: Output) {
        guard !isBusy else { return }
        let output = mode == .text ? .recognizeText : requested
        activeCanvas?.finishEditing()
        if selection == nil, let index = hoverScreen {
            // No region yet: take the highlighted target as it is.
            adoptHover(screen: index)
        }
        // Text is read from the screen as it was, and a scrolling screenshot starts afresh.
        let annotated = output != .recognizeText && output != .scrollCapture
        guard let capture = renderCapture(annotated: annotated) else {
            NSSound.beep()
            return
        }
        onOutput?(output, capture)
    }

    private func renderCapture(annotated: Bool) -> ScreenshotCapture? {
        guard let index = activeScreen, let selection, contexts.indices.contains(index) else { return nil }
        let context = contexts[index]
        let scale = context.imageScale
        // Whole pixels only, so nothing is resampled.
        let rect = CGRect(
            x: (selection.minX * scale).rounded() / scale,
            y: (selection.minY * scale).rounded() / scale,
            width: max((selection.width * scale).rounded(), 1) / scale,
            height: max((selection.height * scale).rounded(), 1) / scale
        ).intersection(context.canvas.bounds)
        guard !rect.isNull, rect.width > 0, rect.height > 0 else { return nil }

        func render(_ outputScale: CGFloat) -> RenderedScreenshot? {
            ScreenshotRenderer.render(
                base: context.snapshot.image, canvasSize: context.canvas.bounds.size, selection: rect,
                items: annotated ? document.items : [], mosaic: context.mosaic, outputScale: outputScale
            )
        }
        guard let native = render(scale) else { return nil }
        let output = settings.screenshotSaveAt1x && scale > 1 ? render(1) ?? native : native
        let frame = context.snapshot.screenFrame
        return ScreenshotCapture(
            output: output,
            native: native,
            screenRect: CGRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height),
            displayID: context.snapshot.displayID,
            screenFrame: frame,
            localRect: rect
        )
    }

    // MARK: - Toolbar

    private func layoutToolbar() {
        guard let host = toolbarHost else { return }
        guard toolbarVisible, mode == .screenshot, !isBusy,
              let index = activeScreen, let rect = selection, contexts.indices.contains(index)
        else {
            host.isHidden = true
            hideTip()
            return
        }
        let canvas = contexts[index].canvas
        if host.superview !== canvas {
            host.removeFromSuperview()
            canvas.addSubview(host)
            tip.removeFromSuperview()
            canvas.addSubview(tip)
        }
        let bounds = canvas.bounds
        let gap: CGFloat = 12
        let reserved = AnnotationToolbar.reservedHeight

        // Below the selection, else above it, else inside its bottom edge.
        let below = rect.maxY + gap + reserved <= bounds.maxY - 4
        let above = rect.minY - gap - reserved >= bounds.minY + 4
        model.optionsAbove = !below
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let x = min(max(rect.maxX - size.width, bounds.minX + 8), max(bounds.maxX - size.width - 8, bounds.minX + 8))
        let y: CGFloat
        if below {
            y = rect.maxY + gap
        } else if above {
            y = rect.minY - gap - size.height
        } else {
            y = min(rect.maxY, bounds.maxY) - gap - size.height
        }
        host.frame = CGRect(x: x, y: y, width: size.width, height: size.height)
        host.isHidden = false
    }

    private func showTip(_ text: String?, buttonFrame: CGRect) {
        tipTask?.cancel()
        guard let text, let host = toolbarHost, !host.isHidden else {
            hideTip()
            return
        }
        tipTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self, let host = self.toolbarHost, !host.isHidden else { return }
            self.tip.setText(text)
            let size = self.tip.frame.size
            let bounds = host.superview?.bounds ?? .zero
            let x = min(max(host.frame.minX + buttonFrame.midX - size.width / 2, 4), bounds.maxX - size.width - 4)
            // On the side away from the options bar, so the tip never covers it.
            let y = self.model.optionsAbove
                ? host.frame.minY + buttonFrame.maxY + 6
                : host.frame.minY + buttonFrame.minY - size.height - 6
            self.tip.setFrameOrigin(CGPoint(x: x, y: y))
            self.tip.isHidden = false
        }
    }

    private func hideTip() {
        tipTask?.cancel()
        tip.isHidden = true
    }

    // MARK: - Debug walkthrough

    #if DEBUG
    func debugSetSelection(_ rect: CGRect) {
        guard let index = contexts.indices.first else { return }
        setSelection(rect, screen: index)
    }

    func debugSelect(_ tool: AnnotationTool?) {
        setTool(tool)
    }

    var debugHover: HoverTarget? {
        hoverScreen.flatMap { hoverTarget(forScreen: $0) }
    }
    #endif
}
