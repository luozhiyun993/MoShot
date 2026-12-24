import AppKit
import SwiftUI

/// The floating card in the corner of the screen that holds the finished recording.
@MainActor
final class ResultCardController {
    private final class CardPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    /// Between the card and the edges of the screen.
    private static let margin: CGFloat = 16

    private let settings: AppSettings
    private var panel: NSPanel?
    private var model: ResultCardModel?
    private var resizeObserver: NSObjectProtocol?

    init(settings: AppSettings) {
        self.settings = settings
    }

    /// Where the card is on screen, when one is showing.
    var frame: CGRect? {
        panel?.frame
    }

    /// Shows a card for `master`, replacing any card already on screen.
    func present(master: MasterRecording, format: OutputFormat, automaticStop: AutomaticStop?) {
        dismiss(animated: false)

        let model = ResultCardModel(master: master, format: format, automaticStop: automaticStop, settings: settings)
        model.onClose = { [weak self] in self?.dismiss(animated: true) }
        self.model = model

        let host = NSHostingView(rootView: ResultCardView(model: model))
        let size = host.fittingSize
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let target = CGRect(
            x: visible.maxX - size.width - Self.margin,
            y: visible.minY + Self.margin,
            width: size.width,
            height: size.height
        )

        let panel = CardPanel(
            contentRect: target,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        self.panel = panel

        // The panel follows the height of its content and keeps its top edge while doing so. The card
        // stands in the bottom corner, so without this a longer message would leave the screen.
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: panel, queue: nil
        ) { [weak panel] _ in
            MainActor.assumeIsolated {
                // The card may have been open for long and be on another screen by now.
                guard let panel, let visible = panel.screen?.visibleFrame else { return }
                let bottom = visible.minY + Self.margin
                guard panel.frame.minY != bottom else { return }
                panel.setFrameOrigin(CGPoint(x: panel.frame.minX, y: bottom))
            }
        }

        // Slide in from the right edge, or just fade when motion is reduced.
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = 0
        panel.setFrame(reduceMotion ? target : target.offsetBy(dx: 40, dy: 0), display: false)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(target, display: true)
        }, completionHandler: { [weak panel, weak host] in
            MainActor.assumeIsolated {
                // The content may have changed its height on the way, for example when the export
                // failed at once, and the animation has set the old one.
                guard let panel, let host else { return }
                panel.setFrame(CGRect(origin: target.origin, size: host.fittingSize), display: true)
            }
        })

        model.start()
    }

    func dismiss(animated: Bool) {
        guard let panel else { return }
        self.panel = nil
        model = nil
        resizeObserver.map(NotificationCenter.default.removeObserver)
        resizeObserver = nil
        guard animated else {
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                panel.orderOut(nil)
            }
        })
    }
}
