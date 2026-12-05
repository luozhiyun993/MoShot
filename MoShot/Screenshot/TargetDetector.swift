import AppKit

/// Something the selection box can snap to before the user drags.
struct DetectedTarget: Equatable, Sendable {
    enum Kind: Sendable {
        case screen, window, element
    }

    var kind: Kind
    /// Core Graphics global coordinates (origin top-left of the main display).
    var rect: CGRect
    /// What the size label calls it, for example the owning app's name.
    var name: String
}

/// A window as it was when the screen was frozen.
struct WindowSnapshot: Equatable, Sendable {
    var windowID: CGWindowID
    var processID: pid_t
    var layer: Int
    var frame: CGRect
    var owner: String
}

/// Answers "what is under the pointer?" from a list of windows taken at the same moment as the
/// frozen picture, so the answer always matches what the user sees.
struct TargetDetector: Sendable {
    /// Front to back.
    let windows: [WindowSnapshot]
    let displays: [CGRect]

    static let minimumSide: CGFloat = 16
    /// Screen savers, the login window and the cursor live at or above this level.
    static let highestLayer = 1000

    init(windows: [WindowSnapshot], displays: [CGRect]) {
        self.displays = displays
        self.windows = windows.filter { window in
            guard window.layer >= 0, window.layer < Self.highestLayer,
                  window.frame.width >= Self.minimumSide, window.frame.height >= Self.minimumSide
            else { return false }
            // Some system layers (the Dock, the wallpaper's overlays) span a whole display and
            // would swallow every window behind them.
            if window.layer > 0, displays.contains(where: { window.frame.contains($0.insetBy(dx: 1, dy: 1)) }) {
                return false
            }
            return true
        }
    }

    /// Everything under `point`, from the whole screen down to the smallest target.
    func chain(at point: CGPoint) -> [DetectedTarget] {
        guard let display = displays.first(where: { $0.contains(point) }) else { return [] }
        var chain = [DetectedTarget(kind: .screen, rect: display, name: L10n.targetScreen)]
        if let window = windows.first(where: { $0.frame.contains(point) }) {
            let visible = window.frame.intersection(display)
            if !visible.isNull, visible.width >= Self.minimumSide, visible.height >= Self.minimumSide, visible != display {
                chain.append(DetectedTarget(kind: .window, rect: visible, name: window.owner))
            }
        }
        return chain
    }

    /// The level the box starts at: the window when there is one, otherwise the screen.
    static func defaultLevel(in chain: [DetectedTarget]) -> Int {
        chain.lastIndex { $0.kind == .window } ?? 0
    }

    /// Reads the on-screen windows of other apps, plus the pinned images given in `keeping`.
    @MainActor
    static func current(keeping: Set<CGWindowID>, pinName: String) -> TargetDetector {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        let ownProcess = ProcessInfo.processInfo.processIdentifier
        var windows: [WindowSnapshot] = []
        for entry in list {
            guard let number = entry[kCGWindowNumber as String] as? Int,
                  let process = entry[kCGWindowOwnerPID as String] as? Int,
                  (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let boundsDictionary = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: boundsDictionary as CFDictionary)
            else { continue }
            let windowID = CGWindowID(number)
            let isPin = keeping.contains(windowID)
            if pid_t(process) == ownProcess, !isPin { continue }
            windows.append(WindowSnapshot(
                windowID: windowID,
                processID: pid_t(process),
                // Pins float above normal windows; treat them as ordinary targets.
                layer: isPin ? 0 : entry[kCGWindowLayer as String] as? Int ?? 0,
                // A pin's window is larger than its picture by the glow margin.
                frame: isPin ? frame.insetBy(dx: PinMetrics.margin, dy: PinMetrics.margin) : frame,
                owner: isPin ? pinName : entry[kCGWindowOwnerName as String] as? String ?? ""
            ))
        }
        return TargetDetector(windows: windows, displays: NSScreen.screens.compactMap { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
                .map { CGDisplayBounds(CGDirectDisplayID($0.uint32Value)) }
        })
    }
}
