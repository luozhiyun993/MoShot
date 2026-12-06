import AppKit
import Carbon.HIToolbox
import SwiftUI

/// What the result panel shows.
@MainActor
final class TextResultModel: ObservableObject {
    @Published var text: String
    @Published var mergesLines: Bool
    /// The text as it was before the lines were merged, for switching back.
    var unmerged: String

    init(text: String, mergesLines: Bool) {
        unmerged = text
        self.mergesLines = mergesLines
        self.text = mergesLines ? TextLayout.mergingLines(text) : text
    }
}

/// The panel next to the selection that shows recognised text: read it, fix it, copy it.
@MainActor
final class TextResultPanelController {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    static let widthRange: ClosedRange<CGFloat> = 360...520
    static let maximumTextHeight: CGFloat = 360
    static let font = NSFont.systemFont(ofSize: 13)

    private let settings: AppSettings
    private var panel: NSPanel?
    private var model: TextResultModel?

    init(settings: AppSettings) {
        self.settings = settings
    }

    var isShowing: Bool { panel != nil }

    /// - Parameter anchor: the selection the text came from, in AppKit's global coordinates.
    func present(text: String, near anchor: CGRect) {
        close()

        let model = TextResultModel(text: text, mergesLines: settings.mergeRecognizedLines)
        self.model = model
        let textSize = Self.textAreaSize(for: model.text)
        let view = TextResultView(
            model: model,
            textSize: textSize,
            onToggleMerge: { [weak self] merges in self?.setMergesLines(merges) },
            onCopy: { [weak self] in self?.copyAndClose() },
            onClose: { [weak self] in self?.close() }
        )
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let frame = Self.frame(size: size, anchor: anchor, visible: visible)

        let panel = Panel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Above ordinary windows and pins, below the screenshot overlay.
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.animationBehavior = .none
        panel.contentView = host
        self.panel = panel

        panel.orderFrontRegardless()
        // Key without activating MoShot, so Return and Esc work and the app behind keeps its look.
        panel.makeKey()
    }

    func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        model = nil
    }

    private func setMergesLines(_ merges: Bool) {
        guard let model, model.mergesLines != merges else { return }
        settings.mergeRecognizedLines = merges
        model.mergesLines = merges
        if merges {
            // Keep what the user changed so far; switching back returns to this.
            model.unmerged = model.text
            model.text = TextLayout.mergingLines(model.text)
        } else {
            model.text = model.unmerged
        }
    }

    private func copyAndClose() {
        guard let model else { return }
        let text = model.text
        close()
        Self.copy(text)
    }

    /// Puts plain text on the clipboard and says how much.
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        ToastController.shared.show(L10n.copiedCharacters(TextLayout.characterCount(text)))
    }

    // MARK: - Geometry

    /// As wide as the longest line needs, within limits, and as tall as the text until it must scroll.
    static func textAreaSize(for text: String) -> CGSize {
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let padding = ResultTextView.inset * 2 + 4
        let longest = text.components(separatedBy: .newlines)
            .map { ($0 as NSString).size(withAttributes: attributes).width }
            .max() ?? 0
        let chrome = TextResultView.padding * 2
        let width = min(max(ceil(longest) + padding + chrome, widthRange.lowerBound), widthRange.upperBound) - chrome
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: width - padding, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes
        )
        let height = min(max(ceil(bounds.height) + ResultTextView.inset * 2, 44), maximumTextHeight)
        return CGSize(width: width, height: height)
    }

    /// Below the selection with the left edges in line, above it when there is no room below,
    /// and in any case wholly on the screen.
    static func frame(size: CGSize, anchor: CGRect, visible: CGRect, gap: CGFloat = 10) -> CGRect {
        var origin = CGPoint(x: anchor.minX, y: anchor.minY - gap - size.height)
        if origin.y < visible.minY + gap, anchor.maxY + gap + size.height <= visible.maxY - gap {
            origin.y = anchor.maxY + gap
        }
        origin.x = min(max(origin.x, visible.minX + gap), max(visible.maxX - size.width - gap, visible.minX + gap))
        origin.y = min(max(origin.y, visible.minY + gap), max(visible.maxY - size.height - gap, visible.minY + gap))
        return CGRect(origin: origin, size: size)
    }

    #if DEBUG
    var debugText: String? { model?.text }
    #endif
}

/// The text area of the result panel. Return copies and Esc closes, even while editing;
/// ⇧Return and ⌥Return start a new line.
final class ResultTextView: NSTextView {
    static let inset: CGFloat = 8

    var onCopy: (() -> Void)?
    var onClose: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        // An input method in the middle of a word gets every key.
        guard !hasMarkedText() else {
            super.keyDown(with: event)
            return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch Int(event.keyCode) {
        case kVK_Escape:
            onClose?()
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if flags.intersection([.shift, .option]).isEmpty {
                onCopy?()
            } else {
                insertNewlineIgnoringFieldEditor(nil)
            }
        default:
            super.keyDown(with: event)
        }
    }

    /// MoShot has no Edit menu, so the usual editing shortcuts are handled here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased()
        if flags == .command {
            switch key {
            case "c": copy(nil)
            case "x": cut(nil)
            case "v": pasteAsPlainText(nil)
            case "a": selectAll(nil)
            case "z": undoManager?.undo()
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        if flags == [.command, .shift], key == "z" {
            undoManager?.redo()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Hosts `ResultTextView` in a scroll view and keeps it in step with the model.
private struct ResultTextArea: NSViewRepresentable {
    @ObservedObject var model: TextResultModel
    var onCopy: () -> Void
    var onClose: () -> Void

    final class Coordinator: NSObject, NSTextViewDelegate {
        let model: TextResultModel

        init(model: TextResultModel) {
            self.model = model
        }

        @MainActor
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            model.text = view.string
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let view = ResultTextView(frame: .zero)
        view.isRichText = false
        view.isEditable = true
        view.isSelectable = true
        view.allowsUndo = true
        view.font = TextResultPanelController.font
        view.textColor = .labelColor
        view.drawsBackground = false
        view.textContainerInset = CGSize(width: ResultTextView.inset - 5, height: ResultTextView.inset)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.string = model.text
        view.delegate = context.coordinator
        view.onCopy = onCopy
        view.onClose = onClose
        scroll.documentView = view
        DispatchQueue.main.async {
            view.window?.makeFirstResponder(view)
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? ResultTextView, view.string != model.text else { return }
        view.string = model.text
    }
}

private struct TextResultView: View {
    static let padding: CGFloat = 12

    @ObservedObject var model: TextResultModel
    var textSize: CGSize
    var onToggleMerge: (Bool) -> Void
    var onCopy: () -> Void
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "text.viewfinder")
                    .foregroundStyle(.secondary)
                Text(L10n.textResultTitle(TextLayout.characterCount(model.text)))
                    .font(.headline)
                    .monospacedDigit()
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.close)
            }

            ResultTextArea(model: model, onCopy: onCopy, onClose: onClose)
                .frame(width: textSize.width, height: textSize.height)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.12)))

            HStack(spacing: 8) {
                Toggle(L10n.mergeLines, isOn: Binding(get: { model.mergesLines }, set: { onToggleMerge($0) }))
                    .toggleStyle(.checkbox)
                Spacer(minLength: 0)
                Button(action: onCopy) {
                    Label(L10n.copy, systemImage: "doc.on.doc")
                }
                .buttonStyle(.prominent(Color(nsColor: .controlAccentColor)))
                .controlSize(.large)
            }
        }
        .padding(Self.padding)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.1)))
        .fixedSize()
    }
}
