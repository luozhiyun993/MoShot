import AppKit
import SwiftUI

/// The floating card in the corner of the screen that holds the finished recording.
@MainActor
final class ResultCardController {
    private final class CardPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private let settings: AppSettings
    private var panel: NSPanel?
    private var model: ResultCardModel?

    init(settings: AppSettings) {
        self.settings = settings
    }

    /// Where the card is on screen, when one is showing.
    var frame: CGRect? {
        panel?.frame
    }

    /// Shows a card for `master`, replacing any card already on screen.
    func present(master: MasterRecording, format: OutputFormat, stoppedForSpace: Bool) {
        dismiss(animated: false)

        let model = ResultCardModel(master: master, format: format, stoppedForSpace: stoppedForSpace, settings: settings)
        model.onClose = { [weak self] in self?.dismiss(animated: true) }
        self.model = model

        let host = NSHostingView(rootView: ResultCardView(model: model))
        let size = host.fittingSize
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let target = CGRect(
            x: visible.maxX - size.width - 16,
            y: visible.minY + 16,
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

        // Slide in from the right edge, or just fade when motion is reduced.
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = 0
        panel.setFrame(reduceMotion ? target : target.offsetBy(dx: 40, dy: 0), display: false)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(target, display: true)
        }

        model.start()
    }

    func dismiss(animated: Bool) {
        guard let panel else { return }
        self.panel = nil
        model = nil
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
