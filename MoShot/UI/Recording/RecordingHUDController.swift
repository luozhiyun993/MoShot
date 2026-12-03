import AppKit
import SwiftUI

/// What the control bar shows.
@MainActor
final class RecordingHUDModel: ObservableObject {
    enum Phase: Equatable {
        case countdown(Int)
        case recording
    }

    @Published var phase: Phase = .recording
    @Published var elapsed: TimeInterval = 0
    /// Maximum length in seconds; `nil` when the recording is not capped.
    @Published var limit: TimeInterval?

    static func clock(_ time: TimeInterval) -> String {
        let total = max(0, Int(time))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    var timerText: String {
        if let limit {
            return "\(Self.clock(elapsed)) / \(Self.clock(limit))"
        }
        return Self.clock(elapsed)
    }

    /// The last ten seconds before a capped recording stops on its own.
    var isNearLimit: Bool {
        guard let limit else { return false }
        return limit - elapsed <= 10
    }
}

/// Everything on screen while counting down and recording: the red border around the region,
/// the countdown number, and the control bar. MoShot's windows are excluded from the capture,
/// so none of it ends up in the recording.
@MainActor
final class RecordingHUDController {
    let model = RecordingHUDModel()

    private let selection: SelectionResult
    private let framePanel: OverlayPanel
    private let frameView: RecordingFrameView
    private var barPanel: OverlayPanel?
    private var barHost: NSHostingView<ControlBarView>?

    init(selection: SelectionResult, onStop: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.selection = selection

        framePanel = OverlayPanel(frame: selection.screenFrame, acceptsMouse: false)
        frameView = RecordingFrameView(frame: CGRect(origin: .zero, size: selection.screenFrame.size))
        frameView.selection = selection.rect
        frameView.drawsBorder = !selection.isFullScreen
        framePanel.contentView = frameView

        let host = NSHostingView(rootView: ControlBarView(model: model, onStop: onStop, onCancel: onCancel))
        let panel = OverlayPanel(frame: CGRect(origin: selection.screenFrame.origin, size: host.fittingSize), acceptsMouse: true)
        panel.contentView = host
        panel.hasShadow = true
        barHost = host
        barPanel = panel
    }

    /// Sizes the bar to its current content and puts it below, above or inside the region.
    private func layoutBar() {
        guard let barPanel, let barHost else { return }
        let size = barHost.fittingSize
        let bounds = CGRect(origin: .zero, size: selection.screenFrame.size)
        let origin = OverlayLayout.barOrigin(selection: selection.rect, barSize: size, bounds: bounds)
        // Flipped screen-local point -> AppKit global frame.
        barPanel.setFrame(
            CGRect(
                x: selection.screenFrame.minX + origin.x,
                y: selection.screenFrame.maxY - origin.y - size.height,
                width: size.width,
                height: size.height
            ),
            display: true
        )
    }

    /// SwiftUI applies a model change on the next turn of the run loop, so measure again then.
    private func layoutBarNowAndAfterUpdate() {
        layoutBar()
        DispatchQueue.main.async { [weak self] in
            self?.layoutBar()
        }
    }

    func showCountdown(_ seconds: Int) {
        model.phase = .countdown(seconds)
        frameView.countdown = seconds
        layoutBarNowAndAfterUpdate()
        framePanel.orderFrontRegardless()
        barPanel?.orderFrontRegardless()
    }

    func showRecording(limit: TimeInterval?) {
        model.phase = .recording
        model.elapsed = 0
        model.limit = limit
        frameView.countdown = nil
        layoutBarNowAndAfterUpdate()
        framePanel.orderFrontRegardless()
        // A full-screen recording has nowhere to put the bar; the menu bar item and the shortcut stop it.
        if selection.isFullScreen {
            barPanel?.orderOut(nil)
        } else {
            barPanel?.orderFrontRegardless()
        }
    }

    func update(elapsed: TimeInterval) {
        model.elapsed = elapsed
    }

    func close() {
        framePanel.orderOut(nil)
        barPanel?.orderOut(nil)
        barPanel = nil
        barHost = nil
    }
}

/// Click-through layer that outlines the recorded region and shows the countdown.
final class RecordingFrameView: NSView {
    var selection: CGRect = .zero
    var drawsBorder = true
    var countdown: Int? {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        if drawsBorder {
            // Drawn just outside the region, so it could never be recorded even if it were not excluded.
            context.setStrokeColor(NSColor.systemRed.cgColor)
            context.setLineWidth(2)
            context.stroke(selection.insetBy(dx: -2, dy: -2))
        }

        guard let countdown else { return }
        let side = min(140, max(64, min(selection.width, selection.height) * 0.5))
        let circle = CGRect(
            x: selection.midX - side / 2, y: selection.midY - side / 2,
            width: side, height: side
        )
        context.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        context.fillEllipse(in: circle)

        let text = "\(countdown)" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: side * 0.55, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attributes)
        text.draw(
            at: CGPoint(x: circle.midX - size.width / 2, y: circle.midY - size.height / 2),
            withAttributes: attributes
        )
    }
}

struct ControlBarView: View {
    @ObservedObject var model: RecordingHUDModel
    var onStop: () -> Void
    var onCancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            switch model.phase {
            case .countdown:
                Image(systemName: "timer")
                    .foregroundStyle(.secondary)
                Text(L10n.escToCancel)
                    .foregroundStyle(.secondary)
                Button(L10n.cancel, action: onCancel)
            case .recording:
                Circle()
                    .fill(.red)
                    .frame(width: 10, height: 10)
                Text(model.timerText)
                    .font(.body.monospacedDigit().weight(.medium))
                    .foregroundStyle(model.isNearLimit ? Color.orange : Color.primary)
                    // Reserve the widest text so the bar does not jitter as digits change.
                    .frame(minWidth: model.limit == nil ? 48 : 104, alignment: .leading)
                Button(action: onStop) {
                    Label(L10n.stop, systemImage: "stop.fill")
                }
                .buttonStyle(.prominent(.red))
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minWidth: 230)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.15)))
        .focusable(false)
        .fixedSize()
    }
}
