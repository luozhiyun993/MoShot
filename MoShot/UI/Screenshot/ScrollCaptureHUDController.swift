import AppKit
import SwiftUI

/// What the bar and the preview of a scrolling screenshot show.
@MainActor
final class ScrollCaptureHUDModel: ObservableObject {
    @Published var state = ScrollCaptureUpdate.State.waiting
    /// The picture's size so far, in points.
    @Published var size = CGSize.zero
    @Published var preview: CGImage?
    /// The picture is being encoded; the buttons are done with.
    @Published var isFinishing = false

    var sizeText: String {
        "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
    }

    var message: String? {
        switch state {
        case .waiting: L10n.scrollHint
        case .following: nil
        case .lost: L10n.scrollTooFast
        case .full: L10n.scrollFull
        }
    }

    var isWarning: Bool {
        state == .lost || state == .full
    }
}

/// Everything on screen while a scrolling screenshot is taken: the border around the region, the
/// bar with the size and the buttons, and a strip that shows the lower end of the picture so far.
/// MoShot's windows are left out of the capture, so none of it ends up in the picture; the
/// border and the strip also let clicks and scrolling through.
@MainActor
final class ScrollCaptureHUDController {
    static let previewWidth: CGFloat = 120
    private static let gap: CGFloat = 12

    let model = ScrollCaptureHUDModel()

    private let screenFrame: CGRect
    private let selection: CGRect
    private let framePanel: OverlayPanel
    private let frameView: ScrollFrameView
    private let barPanel: OverlayPanel
    private let barHost: NSHostingView<ScrollBarView>
    private var previewPanel: OverlayPanel?

    /// - Parameters:
    ///   - screenFrame: the screen in AppKit's global coordinates.
    ///   - selection: the region in that screen's points, origin top-left.
    init(
        screenFrame: CGRect, selection: CGRect,
        onCopy: @escaping () -> Void, onSave: @escaping () -> Void, onCancel: @escaping () -> Void
    ) {
        self.screenFrame = screenFrame
        self.selection = selection
        model.size = selection.size

        framePanel = OverlayPanel(frame: screenFrame, acceptsMouse: false)
        frameView = ScrollFrameView(frame: CGRect(origin: .zero, size: screenFrame.size))
        frameView.selection = selection
        framePanel.contentView = frameView

        barHost = NSHostingView(rootView: ScrollBarView(model: model, onCopy: onCopy, onSave: onSave, onCancel: onCancel))
        barPanel = OverlayPanel(frame: CGRect(origin: screenFrame.origin, size: barHost.fittingSize), acceptsMouse: true)
        barPanel.contentView = barHost
        barPanel.hasShadow = true

        if let frame = Self.previewFrame(selection: selection, bounds: CGRect(origin: .zero, size: screenFrame.size)) {
            let panel = OverlayPanel(frame: global(frame), acceptsMouse: false)
            panel.contentView = NSHostingView(rootView: ScrollPreviewView(model: model))
            panel.hasShadow = true
            previewPanel = panel
        }
    }

    /// The size the engine should make its previews, in pixels.
    func previewPixelSize(scale: CGFloat) -> (width: Int, height: Int) {
        (Int(Self.previewWidth * scale), max(Int((selection.height - 2 * ScrollPreviewView.inset) * scale), 1))
    }

    /// To the right of the region, to the left when there is no room, nowhere when there is none
    /// on either side. Flipped coordinates.
    static func previewFrame(selection: CGRect, bounds: CGRect) -> CGRect? {
        let size = CGSize(width: previewWidth + 2 * ScrollPreviewView.inset, height: selection.height)
        guard size.height >= 80 else { return nil }
        if selection.maxX + gap + size.width <= bounds.maxX - 4 {
            return CGRect(origin: CGPoint(x: selection.maxX + gap, y: selection.minY), size: size)
        }
        if selection.minX - gap - size.width >= bounds.minX + 4 {
            return CGRect(origin: CGPoint(x: selection.minX - gap - size.width, y: selection.minY), size: size)
        }
        return nil
    }

    /// A rectangle in the screen's flipped points -> AppKit's global coordinates.
    private func global(_ rect: CGRect) -> CGRect {
        CGRect(x: screenFrame.minX + rect.minX, y: screenFrame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    private func layoutBar() {
        let size = barHost.fittingSize
        let bounds = CGRect(origin: .zero, size: screenFrame.size)
        let origin = OverlayLayout.barOrigin(selection: selection, barSize: size, bounds: bounds)
        barPanel.setFrame(global(CGRect(origin: origin, size: size)), display: true)
    }

    /// SwiftUI applies a model change on the next turn of the run loop, so measure again then.
    private func layoutBarNowAndAfterUpdate() {
        layoutBar()
        DispatchQueue.main.async { [weak self] in
            self?.layoutBar()
        }
    }

    func show() {
        layoutBarNowAndAfterUpdate()
        framePanel.orderFrontRegardless()
        barPanel.orderFrontRegardless()
        previewPanel?.orderFrontRegardless()
    }

    /// - Parameter scale: pixels per point of the picture.
    func apply(_ update: ScrollCaptureUpdate, scale: CGFloat) {
        let stateChanged = model.state != update.state
        model.state = update.state
        model.size = CGSize(width: selection.width, height: CGFloat(update.height) / scale)
        if let preview = update.preview {
            model.preview = preview
        }
        frameView.isWarning = model.isWarning
        if stateChanged {
            layoutBarNowAndAfterUpdate()
        }
    }

    func showFinishing() {
        model.isFinishing = true
        layoutBarNowAndAfterUpdate()
    }

    func close() {
        framePanel.orderOut(nil)
        barPanel.orderOut(nil)
        barPanel.contentView = nil
        previewPanel?.orderOut(nil)
        previewPanel?.contentView = nil
        previewPanel = nil
    }
}

/// Click-through layer that outlines the region being captured.
final class ScrollFrameView: NSView {
    var selection: CGRect = .zero
    var isWarning = false {
        didSet {
            if isWarning != oldValue { needsDisplay = true }
        }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        // Just outside the region, so it could never be captured even if it were not left out.
        let line = selection.insetBy(dx: -1, dy: -1)
        context.setStrokeColor(NSColor.black.withAlphaComponent(0.4).cgColor)
        context.setLineWidth(3.5)
        context.stroke(line)
        context.setStrokeColor((isWarning ? NSColor.systemOrange : NSColor.controlAccentColor).cgColor)
        context.setLineWidth(2)
        context.stroke(line)
    }
}

private struct ScrollBarView: View {
    @ObservedObject var model: ScrollCaptureHUDModel
    var onCopy: () -> Void
    var onSave: () -> Void
    var onCancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if model.isFinishing {
                ProgressView()
                    .controlSize(.small)
                Text(model.sizeText)
                    .font(.body.monospacedDigit().weight(.medium))
            } else {
                Image(systemName: "scroll")
                    .foregroundStyle(.secondary)
                Text(model.sizeText)
                    .font(.body.monospacedDigit().weight(.medium))
                if let message = model.message {
                    Text(message)
                        .foregroundStyle(model.isWarning ? Color.orange : Color.secondary)
                        .lineLimit(1)
                }
                Button(L10n.cancel, action: onCancel)
                Button(L10n.save, action: onSave)
                Button(action: onCopy) {
                    Label(L10n.copy, systemImage: "doc.on.doc")
                }
                .buttonStyle(.prominent(Color(nsColor: .controlAccentColor)))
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

/// The strip beside the region: the lower end of the picture so far, growing from the bottom.
private struct ScrollPreviewView: View {
    static let inset: CGFloat = 4

    @ObservedObject var model: ScrollCaptureHUDModel

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.primary.opacity(0.08)
            if let preview = model.preview {
                Image(decorative: preview, scale: CGFloat(preview.width) / ScrollCaptureHUDController.previewWidth)
                    .interpolation(.medium)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }
        }
        .padding(Self.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(model.isWarning ? Color.orange : Color.white.opacity(0.15), lineWidth: model.isWarning ? 2 : 1)
        )
    }
}
