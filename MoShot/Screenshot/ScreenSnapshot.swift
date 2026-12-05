import AppKit
import ScreenCaptureKit

/// One display, frozen at the moment the shortcut was pressed.
struct DisplaySnapshot: @unchecked Sendable {
    var displayID: CGDirectDisplayID
    /// The screen's frame in AppKit's global coordinates (origin bottom-left).
    var screenFrame: CGRect
    /// The display's bounds in Core Graphics global coordinates (origin top-left of the main display).
    var displayBounds: CGRect
    /// Pixels per point.
    var scale: CGFloat
    var image: CGImage
}

enum ScreenSnapshotError: Error {
    case noDisplays
}

/// Grabs a still of every display with ScreenCaptureKit.
enum ScreenSnapshot {
    struct Target: Sendable {
        var displayID: CGDirectDisplayID
        var screenFrame: CGRect
        var displayBounds: CGRect
        var scale: CGFloat
    }

    @MainActor
    static func currentTargets() -> [Target] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            let displayID = CGDirectDisplayID(number.uint32Value)
            return Target(
                displayID: displayID,
                screenFrame: screen.frame,
                displayBounds: CGDisplayBounds(displayID),
                scale: screen.backingScaleFactor
            )
        }
    }

    /// The first capture in a new process takes about three times as long as later ones.
    /// Taking a tiny throwaway picture at launch moves that cost away from the first shortcut press.
    static func warmUp() async {
        guard CGPreflightScreenCaptureAccess(),
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first
        else { return }
        let configuration = SCStreamConfiguration()
        configuration.width = 32
        configuration.height = 32
        configuration.showsCursor = false
        _ = try? await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: configuration
        )
    }

    /// - Parameter keepingWindows: MoShot's own windows that belong in the picture (pinned images).
    ///   Its other windows, such as the result card, are left out.
    static func capture(_ targets: [Target], keepingWindows: Set<CGWindowID>) async throws -> [DisplaySnapshot] {
        let started = CFAbsoluteTimeGetCurrent()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let listed = CFAbsoluteTimeGetCurrent()
        let ownProcess = ProcessInfo.processInfo.processIdentifier
        let hidden = content.windows.filter {
            $0.owningApplication?.processID == ownProcess && !keepingWindows.contains($0.windowID)
        }

        var snapshots: [DisplaySnapshot] = []
        for target in targets {
            guard let display = content.displays.first(where: { $0.displayID == target.displayID }) else { continue }
            let configuration = SCStreamConfiguration()
            configuration.width = Int((target.displayBounds.width * target.scale).rounded())
            configuration.height = Int((target.displayBounds.height * target.scale).rounded())
            configuration.showsCursor = false
            configuration.captureResolution = .best
            configuration.colorSpaceName = CGColorSpace.sRGB
            let filter = SCContentFilter(display: display, excludingWindows: hidden)
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            snapshots.append(DisplaySnapshot(
                displayID: target.displayID,
                screenFrame: target.screenFrame,
                displayBounds: target.displayBounds,
                scale: target.scale,
                image: image
            ))
        }
        guard !snapshots.isEmpty else { throw ScreenSnapshotError.noDisplays }
        let finished = CFAbsoluteTimeGetCurrent()
        Trace.log("snapshot: content \(Int((listed - started) * 1000)) ms, capture \(Int((finished - listed) * 1000)) ms")
        return snapshots
    }
}
