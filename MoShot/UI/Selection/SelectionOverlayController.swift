import AppKit
import Combine
import SwiftUI

/// What the user picked in the selection overlay.
struct SelectionResult: Equatable {
    var displayID: CGDirectDisplayID
    /// The screen's frame in AppKit's global coordinates (origin bottom-left).
    var screenFrame: CGRect
    /// The selection in points, relative to the screen's top-left corner.
    var rect: CGRect
    var scale: CGFloat
    var isFullScreen: Bool
}

/// A borderless panel that can take key events without activating MoShot, so the app being
/// recorded keeps its focus and appearance.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Above the Dock, the menu bar and full-screen apps, but below pop-up menus.
    static let overlayLevel = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)

    convenience init(frame: CGRect, acceptsMouse: Bool) {
        self.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = Self.overlayLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = !acceptsMouse
        isMovable = false
        animationBehavior = .none
        setFrame(frame, display: false)
    }
}

/// Dims every screen and lets the user drag out a region, click a window or take a whole screen.
@MainActor
final class SelectionOverlayController {
    private struct ScreenContext {
        let displayID: CGDirectDisplayID
        let screen: NSScreen
        /// The display's bounds in Core Graphics global coordinates (origin top-left of the main display).
        let displayBounds: CGRect
        let panel: OverlayPanel
        let view: SelectionView
    }

    let settings: AppSettings
    var onConfirm: ((SelectionResult) -> Void)?
    var onCancel: (() -> Void)?

    private var contexts: [ScreenContext] = []
    private var toolbarHost: NSHostingView<SelectionToolbar>?
    /// On-screen windows of other apps, front to back, in Core Graphics global coordinates.
    private var windowFrames: [CGRect] = []

    private(set) var activeScreen: Int?
    private(set) var selection: CGRect?
    private var toolbarVisible = true
    private var settingsObserver: AnyCancellable?

    init(settings: AppSettings) {
        self.settings = settings
    }

    // MARK: - Presenting

    func present(preselectFullScreen: Bool) {
        windowFrames = Self.currentWindowFrames()
        let mouse = NSEvent.mouseLocation
        var keyIndex = 0

        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                continue
            }
            let displayID = CGDirectDisplayID(number.uint32Value)
            let panel = OverlayPanel(frame: screen.frame, acceptsMouse: true)
            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.controller = self
            view.screenIndex = contexts.count
            view.autoresizingMask = [.width, .height]
            panel.contentView = view
            panel.acceptsMouseMovedEvents = true
            contexts.append(ScreenContext(
                displayID: displayID,
                screen: screen,
                displayBounds: CGDisplayBounds(displayID),
                panel: panel,
                view: view
            ))
            if screen.frame.contains(mouse) {
                keyIndex = contexts.count - 1
            }
        }

        let host = NSHostingView(rootView: SelectionToolbar(
            settings: settings,
            onStart: { [weak self] in self?.confirm() },
            onCancel: { [weak self] in self?.cancel() }
        ))
        host.isHidden = true
        toolbarHost = host
        // The toolbar changes width when the format changes (audio switches appear for video).
        settingsObserver = settings.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.layoutToolbar() }
            }

        for context in contexts {
            context.panel.orderFrontRegardless()
        }
        if contexts.indices.contains(keyIndex) {
            contexts[keyIndex].panel.makeKey()
            contexts[keyIndex].panel.makeFirstResponder(contexts[keyIndex].view)
            if preselectFullScreen {
                selectFullScreen(screen: keyIndex)
            }
        }
    }

    func close() {
        settingsObserver = nil
        toolbarHost?.removeFromSuperview()
        toolbarHost = nil
        for context in contexts {
            context.panel.orderOut(nil)
            context.panel.contentView = nil
        }
        contexts.removeAll()
        NSCursor.arrow.set()
    }

    // MARK: - Selection state (driven by the views)

    func selection(forScreen index: Int) -> CGRect? {
        activeScreen == index ? selection : nil
    }

    var hasSelection: Bool {
        selection != nil
    }

    func setSelection(_ rect: CGRect?, screen index: Int) {
        let previous = activeScreen
        selection = rect
        activeScreen = rect == nil ? nil : index
        if let previous, previous != index, contexts.indices.contains(previous) {
            contexts[previous].view.needsDisplay = true
        }
        if contexts.indices.contains(index) {
            contexts[index].view.needsDisplay = true
        }
        layoutToolbar()
    }

    func setToolbarVisible(_ visible: Bool) {
        toolbarVisible = visible
        layoutToolbar()
    }

    func selectFullScreen(screen index: Int) {
        guard contexts.indices.contains(index) else { return }
        setSelection(contexts[index].view.bounds, screen: index)
    }

    func nudgeSelection(dx: CGFloat, dy: CGFloat) {
        guard let index = activeScreen, let rect = selection, contexts.indices.contains(index) else { return }
        let moved = OverlayLayout.clamp(rect.offsetBy(dx: dx, dy: dy), to: contexts[index].view.bounds)
        setSelection(moved, screen: index)
        Trace.log("nudged, selection \(moved)")
    }

    /// The frontmost window under `point` (in the given screen's flipped coordinates), clipped to that screen.
    func windowFrame(at point: CGPoint, screen index: Int) -> CGRect? {
        guard contexts.indices.contains(index) else { return nil }
        let context = contexts[index]
        let global = CGPoint(x: point.x + context.displayBounds.minX, y: point.y + context.displayBounds.minY)
        guard let frame = windowFrames.first(where: { $0.contains(global) }) else { return nil }
        let local = frame.offsetBy(dx: -context.displayBounds.minX, dy: -context.displayBounds.minY)
        let clipped = local.intersection(context.view.bounds)
        return clipped.isNull || !OverlayLayout.isLargeEnough(clipped) ? nil : clipped
    }

    func screenIndex(containingMouse mouse: CGPoint) -> Int? {
        contexts.firstIndex { $0.screen.frame.contains(mouse) }
    }

    func confirm() {
        guard let index = activeScreen, let rect = selection, contexts.indices.contains(index) else {
            NSSound.beep()
            return
        }
        guard OverlayLayout.isLargeEnough(rect) else {
            NSSound.beep()
            return
        }
        let context = contexts[index]
        let integral = rect.integral.intersection(context.view.bounds)
        let result = SelectionResult(
            displayID: context.displayID,
            screenFrame: context.screen.frame,
            rect: integral,
            scale: context.screen.backingScaleFactor,
            isFullScreen: integral == context.view.bounds
        )
        Trace.log("confirmed \(result.rect) fullScreen=\(result.isFullScreen)")
        onConfirm?(result)
    }

    func cancel() {
        onCancel?()
    }

    // MARK: - Toolbar

    private func layoutToolbar() {
        guard let host = toolbarHost else { return }
        guard toolbarVisible, let index = activeScreen, let rect = selection, contexts.indices.contains(index) else {
            host.isHidden = true
            return
        }
        let view = contexts[index].view
        if host.superview !== view {
            host.removeFromSuperview()
            view.addSubview(host)
        }
        let size = host.fittingSize
        let origin = OverlayLayout.barOrigin(selection: rect, barSize: size, bounds: view.bounds)
        host.frame = CGRect(origin: origin, size: size)
        host.isHidden = false
    }

    // MARK: - Window list

    private static func currentWindowFrames() -> [CGRect] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let ownProcess = Int(ProcessInfo.processInfo.processIdentifier)
        var frames: [CGRect] = []
        for entry in list {
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  (entry[kCGWindowOwnerPID as String] as? Int) != ownProcess,
                  (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let boundsDictionary = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: boundsDictionary as CFDictionary),
                  frame.width >= 60, frame.height >= 60
            else { continue }
            frames.append(frame)
        }
        return frames
    }
}
