import AppKit
import Carbon.HIToolbox
import UniformTypeIdentifiers

enum PinMetrics {
    /// Room around the picture inside its window, for the shadow and the glow.
    static let margin: CGFloat = 16
    static let zoomRange: ClosedRange<CGFloat> = 0.1...5
    static let opacityRange: ClosedRange<CGFloat> = 0.2...1
    /// Edges closer than this pull together while dragging.
    static let snapDistance: CGFloat = 8
    static let closeButtonSize: CGFloat = 20
}

/// Takes key events when clicked, without ever activating MoShot.
final class PinPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// One picture floating above everything else.
@MainActor
final class PinWindowController {
    let shot: RenderedScreenshot
    let panel: PinPanel
    private let view: PinView
    private let settings: AppSettings
    weak var manager: PinManager?

    private(set) var zoom: CGFloat
    private(set) var opacity: CGFloat

    /// - Parameter imageFrame: where the picture goes, in AppKit's global coordinates.
    init(shot: RenderedScreenshot, imageFrame: CGRect, zoom: CGFloat, opacity: CGFloat, settings: AppSettings) {
        self.shot = shot
        self.zoom = zoom
        self.opacity = opacity
        self.settings = settings

        let frame = imageFrame.insetBy(dx: -PinMetrics.margin, dy: -PinMetrics.margin)
        panel = PinPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        panel.alphaValue = opacity
        panel.setFrame(frame, display: false)

        view = PinView(frame: CGRect(origin: .zero, size: frame.size), image: shot.image)
        view.autoresizingMask = [.width, .height]
        view.showsShadow = settings.pinShadow
        panel.contentView = view
        view.pin = self
    }

    var windowID: CGWindowID {
        CGWindowID(panel.windowNumber)
    }

    /// Where the picture is on screen, without the margin.
    var imageFrame: CGRect {
        panel.frame.insetBy(dx: PinMetrics.margin, dy: PinMetrics.margin)
    }

    func show(highlighted: Bool) {
        panel.orderFrontRegardless()
        if highlighted {
            view.flashGlow()
        }
    }

    func refreshAppearance() {
        view.showsShadow = settings.pinShadow
        view.needsDisplay = true
    }

    // MARK: - Moving, zooming, fading

    func bringToFront() {
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(view)
    }

    /// Moves the picture, pulling its edges to nearby screen edges and other pins.
    func move(imageOriginTo origin: CGPoint, snapping: Bool) {
        var frame = CGRect(origin: origin, size: imageFrame.size)
        if snapping, let manager {
            frame.origin = manager.snappedOrigin(for: frame, moving: self)
        }
        panel.setFrameOrigin(CGPoint(x: frame.minX - PinMetrics.margin, y: frame.minY - PinMetrics.margin))
    }

    /// - Parameter anchor: the point that stays put, in AppKit's global coordinates.
    func setZoom(_ value: CGFloat, anchor: CGPoint? = nil) {
        let newZoom = min(max(value, PinMetrics.zoomRange.lowerBound), PinMetrics.zoomRange.upperBound)
        guard newZoom != zoom else { return }
        let old = imageFrame
        let pivot = anchor ?? CGPoint(x: old.midX, y: old.midY)
        let size = CGSize(
            width: max((shot.pointSize.width * newZoom).rounded(), 8),
            height: max((shot.pointSize.height * newZoom).rounded(), 8)
        )
        let fractionX = old.width > 0 ? (pivot.x - old.minX) / old.width : 0.5
        let fractionY = old.height > 0 ? (pivot.y - old.minY) / old.height : 0.5
        let frame = CGRect(
            x: pivot.x - fractionX * size.width, y: pivot.y - fractionY * size.height,
            width: size.width, height: size.height
        )
        zoom = newZoom
        panel.setFrame(frame.insetBy(dx: -PinMetrics.margin, dy: -PinMetrics.margin), display: true)
        view.showBadge("\(Int((newZoom * 100).rounded()))%")
    }

    func setOpacity(_ value: CGFloat) {
        opacity = min(max(value, PinMetrics.opacityRange.lowerBound), PinMetrics.opacityRange.upperBound)
        panel.alphaValue = opacity
    }

    // MARK: - Actions

    func copy() {
        if ImageWriter.copy(shot) {
            ToastController.shared.show(L10n.copiedToast)
        }
    }

    func saveAs() {
        guard let url = ImageSavePanel.run(suggestedName: FileLocations.baseName(for: Date()), format: settings.screenshotFormat) else {
            return
        }
        do {
            try ImageWriter.write(shot, format: url.pathExtension.lowercased() == "png" ? .png : .jpeg, to: url)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func close() {
        manager?.close(self)
    }

    func perform(_ action: ShortcutAction) {
        switch action {
        case .pinCopy: copy()
        case .pinSave: saveAs()
        case .pinClose: close()
        case .pinResetZoom: setZoom(1)
        default: break
        }
    }

    fileprivate func combo(for action: ShortcutAction) -> KeyCombo? {
        settings.combo(for: action)
    }

    fileprivate func action(matching combo: KeyCombo) -> ShortcutAction? {
        settings.action(matching: combo, in: .pin)
    }

    fileprivate func toggleShadow() {
        settings.pinShadow.toggle()
        manager?.refreshAppearance()
    }
}

/// Asks where to save a picture. MoShot has no Dock icon, so it is activated to show the panel.
@MainActor
enum ImageSavePanel {
    static func run(suggestedName: String, format: ScreenshotFormat) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName + "." + format.fileExtension
        panel.allowedContentTypes = [format.contentType, format == .png ? .jpeg : .png]
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// Draws a pinned picture and handles everything the mouse and keyboard do to it.
final class PinView: NSView {
    weak var pin: PinWindowController?
    var showsShadow = true

    private let image: CGImage
    private var hovering = false
    private var glowing = false
    private var glowTask: Task<Void, Never>?
    private var badge: String?
    private var badgeTask: Task<Void, Never>?
    private var trackingArea: NSTrackingArea?

    /// Mouse position and picture origin when a drag began, in global coordinates.
    private var dragStart: (mouse: CGPoint, origin: CGPoint)?
    private var pressedClose = false

    init(frame: CGRect, image: CGImage) {
        self.image = image
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var imageRect: CGRect {
        bounds.insetBy(dx: PinMetrics.margin, dy: PinMetrics.margin)
    }

    private var closeRect: CGRect {
        let size = PinMetrics.closeButtonSize
        return CGRect(x: imageRect.maxX - size - 6, y: imageRect.minY + 6, width: size, height: size)
    }

    /// Only the picture takes clicks; the margin around it lets them through.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return imageRect.insetBy(dx: -2, dy: -2).contains(local) ? self : nil
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let rect = imageRect
        let accent = NSColor.controlAccentColor

        context.saveGState()
        if hovering || glowing {
            context.setShadow(offset: .zero, blur: 12, color: accent.withAlphaComponent(0.9).cgColor)
        } else if showsShadow {
            context.setShadow(offset: CGSize(width: 0, height: -3), blur: 10, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        }
        context.setFillColor(NSColor.windowBackgroundColor.cgColor)
        context.fill(rect)
        context.restoreGState()

        let zoom = pin?.zoom ?? 1
        context.interpolationQuality = zoom >= 3 ? .none : .high
        AnnotationRenderer.drawUpright(image, in: rect, context: context)

        context.setLineWidth(1)
        context.setStrokeColor((hovering || glowing ? accent : NSColor.black.withAlphaComponent(0.25)).cgColor)
        context.stroke(rect.insetBy(dx: 0.5, dy: 0.5))

        if hovering, rect.width >= 60, rect.height >= 40 {
            let button = closeRect
            context.setFillColor(NSColor.black.withAlphaComponent(pressedClose ? 0.85 : 0.6).cgColor)
            context.fillEllipse(in: button)
            context.setStrokeColor(NSColor.white.cgColor)
            context.setLineWidth(1.5)
            context.setLineCap(.round)
            let cross = button.insetBy(dx: 6.5, dy: 6.5)
            context.move(to: CGPoint(x: cross.minX, y: cross.minY))
            context.addLine(to: CGPoint(x: cross.maxX, y: cross.maxY))
            context.move(to: CGPoint(x: cross.maxX, y: cross.minY))
            context.addLine(to: CGPoint(x: cross.minX, y: cross.maxY))
            context.strokePath()
        }

        if let badge {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: NSColor.white,
            ]
            let size = (badge as NSString).size(withAttributes: attributes)
            let frame = CGRect(
                x: rect.midX - size.width / 2 - 8, y: rect.midY - size.height / 2 - 4,
                width: size.width + 16, height: size.height + 8
            )
            NSColor.black.withAlphaComponent(0.7).setFill()
            NSBezierPath(roundedRect: frame, xRadius: 6, yRadius: 6).fill()
            (badge as NSString).draw(at: CGPoint(x: frame.minX + 8, y: frame.minY + 4), withAttributes: attributes)
        }
    }

    func flashGlow() {
        glowing = true
        needsDisplay = true
        glowTask?.cancel()
        glowTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            self?.glowing = false
            self?.needsDisplay = true
        }
    }

    func showBadge(_ text: String) {
        badge = text
        needsDisplay = true
        badgeTask?.cancel()
        badgeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.badge = nil
            self?.needsDisplay = true
        }
    }

    // MARK: - Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard let pin else { return }
        pin.bringToFront()
        let point = convert(event.locationInWindow, from: nil)
        if hovering, closeRect.contains(point) {
            pressedClose = true
            needsDisplay = true
            return
        }
        if event.clickCount == 2 {
            pin.close()
            return
        }
        dragStart = (NSEvent.mouseLocation, pin.imageFrame.origin)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pin, let dragStart else { return }
        let mouse = NSEvent.mouseLocation
        pin.move(
            imageOriginTo: CGPoint(
                x: dragStart.origin.x + mouse.x - dragStart.mouse.x,
                y: dragStart.origin.y + mouse.y - dragStart.mouse.y
            ),
            snapping: !event.modifierFlags.contains(.command)
        )
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
        guard pressedClose else { return }
        pressedClose = false
        needsDisplay = true
        if closeRect.contains(convert(event.locationInWindow, from: nil)) {
            pin?.close()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard let pin, event.scrollingDeltaY != 0 else { return }
        // A wheel click is a bigger step than one event from a trackpad.
        let amount = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.005 : event.scrollingDeltaY * 0.05
        if event.modifierFlags.contains(.option) {
            pin.setOpacity(pin.opacity + amount)
            showBadge("\(Int((pin.opacity * 100).rounded()))%")
        } else {
            pin.setZoom(pin.zoom * exp(amount), anchor: NSEvent.mouseLocation)
        }
    }

    override func magnify(with event: NSEvent) {
        guard let pin else { return }
        pin.setZoom(pin.zoom * (1 + event.magnification), anchor: NSEvent.mouseLocation)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let pin else { return }
        pin.bringToFront()
        NSMenu.popUpContextMenu(makeMenu(for: pin), with: event, for: self)
    }

    // MARK: - Menu

    private func makeMenu(for pin: PinWindowController) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        func add(_ title: String, to target: NSMenu = menu, shortcut: ShortcutAction? = nil, checked: Bool = false, _ handler: @escaping () -> Void) {
            let item = ClosureMenuItem(title: title, handler: handler)
            item.state = checked ? .on : .off
            if let shortcut, let equivalent = pin.combo(for: shortcut)?.menuKeyEquivalent {
                item.keyEquivalent = equivalent.key
                item.keyEquivalentModifierMask = equivalent.mask
            }
            target.addItem(item)
        }

        add(L10n.copyImage, shortcut: .pinCopy) { [weak pin] in pin?.copy() }
        add(L10n.saveAs, shortcut: .pinSave) { [weak pin] in pin?.saveAs() }
        menu.addItem(.separator())

        let zoomMenu = NSMenu()
        for percent in [50, 100, 200] {
            add("\(percent)%", to: zoomMenu, checked: Int((pin.zoom * 100).rounded()) == percent) { [weak pin] in
                pin?.setZoom(CGFloat(percent) / 100)
            }
        }
        let zoomItem = NSMenuItem(title: L10n.zoom, action: nil, keyEquivalent: "")
        zoomItem.submenu = zoomMenu
        menu.addItem(zoomItem)

        let opacityMenu = NSMenu()
        for percent in [100, 75, 50, 25] {
            add("\(percent)%", to: opacityMenu, checked: Int((pin.opacity * 100).rounded()) == percent) { [weak pin] in
                pin?.setOpacity(CGFloat(percent) / 100)
            }
        }
        let opacityItem = NSMenuItem(title: L10n.opacity, action: nil, keyEquivalent: "")
        opacityItem.submenu = opacityMenu
        menu.addItem(opacityItem)

        add(L10n.showShadow, checked: showsShadow) { [weak pin] in pin?.toggleShadow() }
        menu.addItem(.separator())
        add(L10n.close, shortcut: .pinClose) { [weak pin] in pin?.close() }
        add(L10n.closeAllPins) { [weak pin] in pin?.manager?.closeAll() }
        return menu
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        guard let pin else { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.intersection([.command, .control, .option]).isEmpty {
            let step: CGFloat = flags.contains(.shift) ? 10 : 1
            let origin = pin.imageFrame.origin
            switch Int(event.keyCode) {
            case kVK_Escape:
                pin.close()
                return
            case kVK_LeftArrow:
                pin.move(imageOriginTo: CGPoint(x: origin.x - step, y: origin.y), snapping: false)
                return
            case kVK_RightArrow:
                pin.move(imageOriginTo: CGPoint(x: origin.x + step, y: origin.y), snapping: false)
                return
            case kVK_UpArrow:
                pin.move(imageOriginTo: CGPoint(x: origin.x, y: origin.y + step), snapping: false)
                return
            case kVK_DownArrow:
                pin.move(imageOriginTo: CGPoint(x: origin.x, y: origin.y - step), snapping: false)
                return
            default:
                break
            }
        }
        if let action = pin.action(matching: KeyCombo(keyCode: event.keyCode, flags: flags)) {
            pin.perform(action)
        } else {
            super.keyDown(with: event)
        }
    }
}

/// A menu item that runs a closure, so menus can be built without one selector per entry.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func run() {
        handler()
    }
}
