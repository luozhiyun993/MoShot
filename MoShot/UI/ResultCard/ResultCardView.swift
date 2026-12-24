import AppKit
import AVFoundation
import SwiftUI

struct ResultCardView: View {
    @ObservedObject var model: ResultCardModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                MediaPreview(url: model.result?.url, format: model.format, placeholder: model.thumbnail)
                    .frame(height: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .help(L10n.dragHint)

                Button(action: model.close) {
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

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    statusIcon
                    Text(model.statusText)
                        .font(.headline)
                        .lineLimit(1)
                }
                if case .exporting(let fraction) = model.phase {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                } else {
                    Text(model.detailText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(2)
                        // Otherwise a long error is cut to one line to keep the height of the card.
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let note = model.note {
                    noteLabel(note)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 8) {
                Picker("", selection: Binding(get: { model.format }, set: model.select)) {
                    Text(OutputFormat.gif.label).tag(OutputFormat.gif)
                    Text(OutputFormat.mp4.label).tag(OutputFormat.mp4)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()

                Spacer(minLength: 0)

                if case .exporting = model.phase {
                    Button(L10n.cancel, action: model.cancelExport)
                } else {
                    Button(L10n.copy, action: model.copy)
                        .buttonStyle(.prominent(.accentColor))
                        .keyboardShortcut("c", modifiers: .command)
                        .disabled(model.result == nil)
                    Button(L10n.saveAs, action: model.saveAs)
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(model.result == nil)
                    Button(action: model.reveal) {
                        Image(systemName: "folder")
                    }
                    .help(model.original == nil ? L10n.showInFinder : L10n.showOriginalInFinder)
                    .accessibilityLabel(model.original == nil ? L10n.showInFinder : L10n.showOriginalInFinder)
                    .disabled(model.result == nil && model.original == nil)
                }
            }
        }
        .padding(12)
        .frame(width: 320)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.1)))
        .onHover(perform: model.setHovering)
    }

    @ViewBuilder
    private func noteLabel(_ note: ResultCardModel.Note) -> some View {
        switch note {
        case .stopped(.diskSpaceLow):
            Label(L10n.stoppedForSpace, systemImage: "externaldrive.badge.exclamationmark").foregroundStyle(.orange)
        case .stopped(.gifLengthLimit):
            Label(L10n.stoppedAtGIFLimit, systemImage: "timer").foregroundStyle(.secondary)
        case .originalKept:
            Label(L10n.originalKept, systemImage: "film").foregroundStyle(.primary)
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch model.phase {
        case .exporting:
            EmptyView()
        case .ready(let result):
            if result.overBudget, !model.didCopy {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        case .failed:
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }
}

/// Looping preview of the export that can be dragged out as a file.
struct MediaPreview: NSViewRepresentable {
    var url: URL?
    var format: OutputFormat
    var placeholder: NSImage?

    func makeNSView(context: Context) -> MediaPreviewView {
        MediaPreviewView()
    }

    func updateNSView(_ view: MediaPreviewView, context: Context) {
        view.show(url: url, format: format, placeholder: placeholder)
    }
}

final class MediaPreviewView: NSView, NSDraggingSource {
    private let imageView = NSImageView()
    private let playerLayer = AVPlayerLayer()
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var currentURL: URL?
    private var mouseDownPoint: CGPoint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.12).cgColor

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.animates = true
        imageView.autoresizingMask = [.width, .height]
        imageView.frame = bounds
        // Let this view, not the image view, see the mouse so it can start drags.
        imageView.unregisterDraggedTypes()
        addSubview(imageView)

        playerLayer.videoGravity = .resizeAspect
        playerLayer.isHidden = true
        layer?.addSublayer(playerLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layout() {
        super.layout()
        playerLayer.frame = bounds
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func show(url: URL?, format: OutputFormat, placeholder: NSImage?) {
        guard let url else {
            currentURL = nil
            stopPlayer()
            imageView.isHidden = false
            imageView.image = placeholder
            return
        }
        guard url != currentURL else { return }
        currentURL = url

        switch format {
        case .gif:
            stopPlayer()
            imageView.isHidden = false
            imageView.image = NSImage(contentsOf: url) ?? placeholder
        case .mp4:
            imageView.isHidden = true
            let queue = AVQueuePlayer()
            queue.isMuted = true
            looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: url))
            player = queue
            playerLayer.player = queue
            playerLayer.isHidden = false
            queue.play()
        }
    }

    private func stopPlayer() {
        player?.pause()
        looper = nil
        player = nil
        playerLayer.player = nil
        playerLayer.isHidden = true
    }

    // MARK: - Dragging the file out

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint, let url = currentURL else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - start.x, point.y - start.y) > 4 else { return }
        mouseDownPoint = nil

        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let snapshot = NSImage(size: bounds.size)
        if let representation = bitmapImageRepForCachingDisplay(in: bounds) {
            cacheDisplay(in: bounds, to: representation)
            snapshot.addRepresentation(representation)
        }
        item.setDraggingFrame(bounds, contents: snapshot)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }
}
