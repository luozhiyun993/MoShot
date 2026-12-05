import AppKit
import SwiftUI

/// The card in the corner after a screenshot was saved: drag it out, copy it, pin it, find it.
@MainActor
final class ScreenshotCardController {
    private final class CardPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private let settings: AppSettings
    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?
    private var hovering = false

    var onPin: ((RenderedScreenshot) -> Void)?

    init(settings: AppSettings) {
        self.settings = settings
    }

    /// - Parameter avoiding: another card already in the corner; this one goes above it.
    func present(url: URL, shot: RenderedScreenshot, avoiding: CGRect?) {
        dismiss(animated: false)

        let view = ScreenshotCardView(
            url: url,
            detail: "\(shot.image.width) × \(shot.image.height) · \(Self.fileSize(of: url))",
            onCopy: { [weak self] in
                if ImageWriter.copy(shot) {
                    ToastController.shared.show(L10n.copiedToast)
                }
                self?.dismiss(animated: true)
            },
            onPin: { [weak self] in
                self?.onPin?(shot)
                self?.dismiss(animated: true)
            },
            onReveal: { ShareService.revealInFinder(url) },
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
        let seconds = settings.cardAutoDismissSeconds
        guard seconds > 0, !hovering else { return }
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.dismiss(animated: true)
        }
    }

    private static func fileSize(of url: URL) -> String {
        let bytes = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private struct ScreenshotCardView: View {
    var url: URL
    var detail: String
    var onCopy: () -> Void
    var onPin: () -> Void
    var onReveal: () -> Void
    var onClose: () -> Void
    var onHover: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                // The still-image path of the recording card's preview: shows the file and lets it be dragged out.
                MediaPreview(url: url, format: .gif, placeholder: nil)
                    .frame(height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .help(L10n.dragHint)

                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.45))
                }
                .buttonStyle(.plain)
                .padding(6)
                .help(L10n.close)
                .accessibilityLabel(L10n.close)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(L10n.screenshotSaved)
                        .font(.headline)
                        .lineLimit(1)
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }

            HStack(spacing: 8) {
                Button(L10n.copy, action: onCopy)
                    .buttonStyle(.prominent(Color(nsColor: .controlAccentColor)))
                Button(action: onPin) {
                    Label(L10n.pinToScreen, systemImage: "pin")
                }
                Spacer(minLength: 0)
                Button(action: onReveal) {
                    Image(systemName: "folder")
                }
                .help(L10n.showInFinder)
                .accessibilityLabel(L10n.showInFinder)
            }
        }
        .padding(12)
        .frame(width: 300)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.1)))
        .onHover(perform: onHover)
    }
}
