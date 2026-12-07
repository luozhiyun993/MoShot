import AppKit
import SwiftUI

/// The card in the corner at launch after a crash: says what happened and offers to report it.
/// It leaves by itself after a while and is shown once per crash.
@MainActor
final class CrashNoticeController {
    private final class CardPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    static let secondsOnScreen = 20

    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?
    private var hovering = false

    /// - Parameter avoiding: another card already in the corner; this one goes above it.
    func present(avoiding: CGRect?, onReport: @escaping () -> Void) {
        dismiss(animated: false)

        let view = CrashNoticeView(
            onReport: onReport,
            onClose: { [weak self] in self?.dismiss(animated: true) },
            onHover: { [weak self] inside in self?.setHovering(inside) }
        )
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        var target = CGRect(x: visible.maxX - size.width - 16, y: visible.minY + 16, width: size.width, height: size.height)
        if let avoiding, avoiding.intersects(target) {
            target.origin.y = avoiding.maxY + 12
        }

        let panel = CardPanel(contentRect: target, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        self.panel = panel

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
        scheduleDismiss()
    }

    func dismiss(animated: Bool) {
        dismissTask?.cancel()
        guard let panel else { return }
        self.panel = nil
        hovering = false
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

    private func setHovering(_ inside: Bool) {
        hovering = inside
        if inside {
            dismissTask?.cancel()
        } else {
            scheduleDismiss()
        }
    }

    /// The card leaves by itself unless the pointer is resting on it.
    private func scheduleDismiss() {
        dismissTask?.cancel()
        guard !hovering else { return }
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.secondsOnScreen))
            guard !Task.isCancelled else { return }
            self?.dismiss(animated: true)
        }
    }
}

private struct CrashNoticeView: View {
    var onReport: () -> Void
    var onClose: () -> Void
    var onHover: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(L10n.crashNoticeTitle)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(L10n.crashNoticeBody)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(L10n.reportProblem, action: onReport)
                    .buttonStyle(.prominent(Color(nsColor: .controlAccentColor)))
                Button(L10n.close, action: onClose)
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(width: 300, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.1)))
        .onHover(perform: onHover)
    }
}
