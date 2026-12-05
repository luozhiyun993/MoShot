import AppKit
import SwiftUI

/// A short confirmation at the top right of the screen, gone after a moment.
@MainActor
final class ToastController {
    static let shared = ToastController()

    private var panel: NSPanel?
    private var task: Task<Void, Never>?

    private init() {}

    func show(_ text: String, systemImage: String = "checkmark.circle.fill", warning: Bool = false) {
        task?.cancel()
        panel?.orderOut(nil)

        let host = NSHostingView(rootView: ToastView(text: text, systemImage: systemImage, warning: warning))
        let size = host.fittingSize
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let frame = CGRect(
            x: visible.maxX - size.width - 16, y: visible.maxY - size.height - 16,
            width: size.width, height: size.height
        )

        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.contentView = host
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1
        }
        self.panel = panel

        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(warning ? 1800 : 1100))
            guard !Task.isCancelled, let self, self.panel === panel else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.2
                panel.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated {
                    panel.orderOut(nil)
                }
            })
            self.panel = nil
        }
    }
}

private struct ToastView: View {
    var text: String
    var systemImage: String
    var warning: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(warning ? Color.orange : Color.green)
            Text(text)
                .font(.callout.weight(.medium))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.primary.opacity(0.1)))
        .fixedSize()
    }
}
