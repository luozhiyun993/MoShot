import AppKit

/// Runs one screenshot from the shortcut to the clipboard, a file or a pin, and the two things
/// that start the same way: recognising the text in a region and taking a scrolling screenshot.
@MainActor
final class ScreenshotCoordinator {
    let settings: AppSettings
    let pins: PinManager

    /// Recording and screenshots share the screen, so only one of them runs at a time.
    var isRecordingBusy: () -> Bool = { false }
    /// Another card in the corner of the screen, which the screenshot card should not cover.
    var occupiedCorner: () -> CGRect? = { nil }

    private let card: ScreenshotCardController
    private let permissionGuide = PermissionGuideController(relaunchArgument: AppDelegate.startScreenshotArgument)
    private let textPermissionGuide = PermissionGuideController(relaunchArgument: AppDelegate.startTextRecognitionArgument)
    private let textPanel: TextResultPanelController
    private var overlay: ScreenshotOverlayController?
    private var isCapturing = false
    private var recognition: Task<Void, Never>?
    private var scroll: ScrollSession?
    #if DEBUG
    /// Lets the scripted walkthrough point the scrolling screenshot at its own test window.
    var debugAdjustScrollRequest: ((inout ScrollCaptureEngine.Request) -> Void)?
    #endif

    init(settings: AppSettings, pins: PinManager) {
        self.settings = settings
        self.pins = pins
        card = ScreenshotCardController(settings: settings)
        textPanel = TextResultPanelController(settings: settings)
        card.onPin = { [weak self] shot in self?.pinAtCentre(shot) }
    }

    /// True from the shortcut until the overlay is gone and no scrolling screenshot is under way.
    var isActive: Bool {
        overlay != nil || isCapturing || scroll != nil
    }

    // MARK: - Commands

    func trigger() {
        // During a scrolling screenshot the shortcut ends it, the way Return does.
        if scroll != nil {
            finishScrollCapture(.enter)
            return
        }
        start(.screenshot)
    }

    /// Freezes the screen for choosing a region whose text is recognised; no picture is kept.
    func recognizeText() {
        start(.text)
    }

    private func start(_ mode: ScreenshotOverlayController.Mode) {
        guard !isActive, !isRecordingBusy() else { return }
        // The overlay would cover an open alert and get neither clicks nor keys until it is closed.
        guard NSApp.modalWindow == nil else { return }
        guard PermissionManager.hasScreenRecordingAccess else {
            Log.info(.shot, "no screen recording permission; showing the guide")
            (mode == .text ? textPermissionGuide : permissionGuide).show()
            return
        }
        isCapturing = true
        let started = CFAbsoluteTimeGetCurrent()
        // The window list and the picture are taken together, so they always agree.
        let keep = pins.windowIDs
        let detector = TargetDetector.current(keeping: keep, pinName: L10n.pinnedImage)
        let targets = ScreenSnapshot.currentTargets()

        Task { [weak self] in
            do {
                let snapshots = try await ScreenSnapshot.capture(targets, keepingWindows: keep)
                self?.present(snapshots, detector: detector, mode: mode, started: started)
            } catch {
                Log.error(.shot, "could not take the still picture: \(Log.describe(error))")
                self?.isCapturing = false
                self?.alert(title: L10n.screenshotFailed, message: error.localizedDescription)
            }
        }
    }

    private func present(
        _ snapshots: [DisplaySnapshot], detector: TargetDetector, mode: ScreenshotOverlayController.Mode, started: CFAbsoluteTime
    ) {
        let overlay = ScreenshotOverlayController(settings: settings, detector: detector, mode: mode)
        overlay.onCancel = { [weak self] in self?.dismiss() }
        overlay.onOutput = { [weak self] output, capture in self?.handle(output, capture) }
        self.overlay = overlay
        isCapturing = false
        overlay.present(snapshots)
        Trace.log("screenshot overlay up after \(Int((CFAbsoluteTimeGetCurrent() - started) * 1000)) ms")
        let sizes = snapshots.map { "\($0.image.width)x\($0.image.height)" }.joined(separator: ", ")
        Log.info(.shot, "overlay up for \(mode) after \(Int((CFAbsoluteTimeGetCurrent() - started) * 1000)) ms; displays \(sizes) px")
    }

    /// Pins the picture on the clipboard at the pointer.
    func pinClipboard() {
        guard overlay == nil, scroll == nil else { return }
        if !pins.pinClipboard() {
            ToastController.shared.show(L10n.noImageOnClipboard, systemImage: "photo", warning: true)
        }
    }

    func dismiss() {
        if overlay != nil {
            Log.info(.shot, "overlay closed")
        }
        recognition?.cancel()
        recognition = nil
        overlay?.close()
        overlay = nil
    }

    // MARK: - Output

    private func handle(_ output: ScreenshotOverlayController.Output, _ capture: ScreenshotCapture) {
        Log.info(.shot, "output \(output) of \(capture.native.image.width)x\(capture.native.image.height) px at \(capture.native.scale)x")
        switch output {
        case .copy:
            copy(capture)
        case .enter:
            if settings.enterCopiesAndSaves {
                guard let url = save(capture) else { return }
                ImageWriter.copy(capture.output)
                dismiss()
                present(savedAt: url, shot: capture.output, alsoCopied: true)
            } else {
                copy(capture)
            }
        case .save:
            guard let url = save(capture) else { return }
            dismiss()
            present(savedAt: url, shot: capture.output, alsoCopied: false)
        case .saveAs:
            saveAs(capture)
        case .pin:
            dismiss()
            pins.pin(capture.native, imageFrame: capture.screenRect)
        case .recognizeText:
            recognize(capture)
        case .scrollCapture:
            beginScrollCapture(capture)
        }
    }

    // MARK: - Text recognition

    private func recognize(_ capture: ScreenshotCapture) {
        guard let overlay, recognition == nil else { return }
        overlay.setBusy(true)
        // Every pixel of the selection, whatever scale screenshots are saved at.
        let image = capture.native.image
        let language = settings.textLanguage
        let started = CFAbsoluteTimeGetCurrent()
        recognition = Task { [weak self] in
            var text: String?
            do {
                text = try await TextRecognizer.recognize(image, language: language)
            } catch {
                Log.error(.text, "recognition failed: \(Log.describe(error))")
            }
            guard !Task.isCancelled, let self else { return }
            Trace.log("text recognised in \(Int((CFAbsoluteTimeGetCurrent() - started) * 1000)) ms")
            // How much was found, never what it says.
            Log.info(.text, "\(language.rawValue): \(text.map(TextLayout.characterCount) ?? 0) characters "
                + "from \(image.width)x\(image.height) px in \(Int((CFAbsoluteTimeGetCurrent() - started) * 1000)) ms")
            self.recognition = nil
            self.finishRecognition(text, selection: capture.screenRect)
        }
    }

    private func finishRecognition(_ text: String?, selection: CGRect) {
        guard let text else {
            overlay?.recognitionFailed(L10n.textRecognitionFailed)
            return
        }
        guard TextLayout.characterCount(text) > 0 else {
            overlay?.recognitionFailed(L10n.noTextFound)
            return
        }
        dismiss()
        if settings.copyRecognizedText {
            textPanel.close()
            TextResultPanelController.copy(settings.mergeRecognizedLines ? TextLayout.mergingLines(text) : text)
        } else {
            textPanel.present(text: text, near: selection)
        }
    }

    private func copy(_ capture: ScreenshotCapture) {
        guard ImageWriter.copy(capture.output) else {
            overlay?.flash(L10n.copyFailed)
            return
        }
        dismiss()
        ToastController.shared.show(L10n.copiedToast)
    }

    /// Saves into the screenshot folder. On failure the overlay stays up and says why.
    private func save(_ capture: ScreenshotCapture) -> URL? {
        do {
            return try ImageWriter.save(
                capture.output, format: settings.screenshotFormat,
                directory: settings.screenshotDirectory, baseName: FileLocations.baseName(for: Date())
            )
        } catch {
            Log.error(.shot, "could not save: \(Log.describe(error))")
            overlay?.flash(L10n.saveFailed(error.localizedDescription))
            return nil
        }
    }

    private func saveAs(_ capture: ScreenshotCapture) {
        // The save panel cannot appear above the overlay, so the overlay steps aside for it.
        overlay?.setHidden(true)
        guard let url = ImageSavePanel.run(suggestedName: FileLocations.baseName(for: Date()), format: settings.screenshotFormat) else {
            overlay?.setHidden(false)
            return
        }
        do {
            try ImageWriter.write(capture.output, format: url.pathExtension.lowercased() == "png" ? .png : .jpeg, to: url)
            dismiss()
            present(savedAt: url, shot: capture.output, alsoCopied: false)
        } catch {
            Log.error(.shot, "could not save as: \(Log.describe(error))")
            overlay?.setHidden(false)
            overlay?.flash(L10n.saveFailed(error.localizedDescription))
        }
    }

    private func present(savedAt url: URL, shot: RenderedScreenshot, alsoCopied: Bool) {
        if settings.showCardAfterSave {
            card.present(url: url, shot: shot, avoiding: occupiedCorner())
        }
        if alsoCopied || !settings.showCardAfterSave {
            ToastController.shared.show(alsoCopied ? L10n.copiedAndSaved : L10n.screenshotSaved)
        }
    }

    private func pinAtCentre(_ shot: RenderedScreenshot) {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let natural = shot.pointSize
        // A picture larger than most of the screen, such as a scrolling screenshot, starts out scaled down.
        let zoom = min(1, visible.width * 0.8 / natural.width, visible.height * 0.8 / natural.height)
        let size = CGSize(width: (natural.width * zoom).rounded(), height: (natural.height * zoom).rounded())
        pins.pin(shot, imageFrame: CGRect(
            x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height
        ), zoom: zoom)
    }

    // MARK: - Scrolling screenshot

    enum ScrollOutput {
        /// Return, or the screenshot shortcut again: what Settings says, copy by default.
        case enter
        case copy, save
    }

    private final class ScrollSession {
        let engine: ScrollCaptureEngine
        let hud: ScrollCaptureHUDController
        /// Pixels per point of the region.
        let scale: CGFloat
        /// The region as it was when the screen was frozen, in case not one frame arrives.
        let fallback: RenderedScreenshot
        var isFinishing = false
        /// The last state that went into the log.
        var loggedState: ScrollCaptureUpdate.State?

        init(engine: ScrollCaptureEngine, hud: ScrollCaptureHUDController, scale: CGFloat, fallback: RenderedScreenshot) {
            self.engine = engine
            self.hud = hud
            self.scale = scale
            self.fallback = fallback
        }
    }

    /// What became of a scrolling screenshot, worked out away from the main thread.
    private struct ScrollResult: Sendable {
        var shot: RenderedScreenshot
        var png: Data?
        var url: URL?
        var saveError: String?
    }

    private func beginScrollCapture(_ capture: ScreenshotCapture) {
        let scale = capture.native.scale
        // The frozen picture goes away and the live screen is back, ready to be scrolled.
        dismiss()
        let hud = ScrollCaptureHUDController(
            screenFrame: capture.screenFrame, selection: capture.localRect,
            onCopy: { [weak self] in self?.finishScrollCapture(.copy) },
            onSave: { [weak self] in self?.finishScrollCapture(.save) },
            onCancel: { [weak self] in self?.cancelScrollCapture() }
        )
        let preview = hud.previewPixelSize(scale: scale)
        var request = ScrollCaptureEngine.Request(
            displayID: capture.displayID, sourceRect: capture.localRect,
            pixelWidth: capture.native.image.width, pixelHeight: capture.native.image.height,
            previewWidth: preview.width, previewHeight: preview.height
        )
        #if DEBUG
        debugAdjustScrollRequest?(&request)
        #endif
        let engine = ScrollCaptureEngine(
            request: request,
            onUpdate: { [weak self] update in
                MainActor.assumeIsolated { self?.scrollUpdated(update) }
            },
            onStopped: { [weak self] error in
                MainActor.assumeIsolated { self?.scrollStopped(error) }
            }
        )
        let session = ScrollSession(engine: engine, hud: hud, scale: scale, fallback: capture.native)
        scroll = session
        hud.show()
        // MoShot does not have the keyboard here, the app being scrolled does.
        let hasReturn = HotkeyManager.shared.register(.scrollFinish, combo: .returnKey) { [weak self] in
            self?.finishScrollCapture(.enter)
        }
        let hasEscape = HotkeyManager.shared.register(.scrollCancel, combo: .escape) { [weak self] in
            self?.cancelScrollCapture()
        }
        if !hasReturn || !hasEscape {
            // The buttons under the frame still work.
            Log.warning(.scroll, "Return (\(hasReturn)) or Esc (\(hasEscape)) could not be taken as a hot key")
        }
        Trace.log("scroll keys: return \(hasReturn), escape \(hasEscape)")
        Trace.log("scrolling screenshot of \(request.pixelWidth)x\(request.pixelHeight) px started")
        Log.info(.scroll, "started: \(request.pixelWidth)x\(request.pixelHeight) px at \(scale)x")

        Task { [weak self] in
            do {
                try await engine.start()
            } catch {
                guard let self, self.scroll === session else { return }
                Log.error(.scroll, "could not start: \(Log.describe(error))")
                self.endScrollCapture(session)
                ToastController.shared.show(L10n.screenshotFailed, systemImage: "exclamationmark.triangle.fill", warning: true)
            }
        }
    }

    private func scrollUpdated(_ update: ScrollCaptureUpdate) {
        guard let session = scroll, !session.isFinishing else { return }
        if session.loggedState != update.state {
            session.loggedState = update.state
            Log.info(.scroll, "\(update.state) at \(update.height) px")
        }
        session.hud.apply(update, scale: session.scale)
    }

    private func scrollStopped(_ error: Error) {
        guard let session = scroll, !session.isFinishing else { return }
        Log.error(.scroll, "the system stopped the stream: \(Log.describe(error))")
        endScrollCapture(session)
        ToastController.shared.show(L10n.screenshotFailed, systemImage: "exclamationmark.triangle.fill", warning: true)
    }

    private func endScrollCapture(_ session: ScrollSession) {
        HotkeyManager.shared.unregister(.scrollFinish)
        HotkeyManager.shared.unregister(.scrollCancel)
        session.hud.close()
        if scroll === session {
            scroll = nil
        }
    }

    func cancelScrollCapture() {
        guard let session = scroll, !session.isFinishing else { return }
        Log.info(.scroll, "cancelled")
        endScrollCapture(session)
        Task { await session.engine.cancel() }
    }

    func finishScrollCapture(_ output: ScrollOutput) {
        guard let session = scroll, !session.isFinishing else { return }
        session.isFinishing = true
        Log.info(.scroll, "finishing with \(output)")
        HotkeyManager.shared.unregister(.scrollFinish)
        HotkeyManager.shared.unregister(.scrollCancel)
        session.hud.showFinishing()

        let saves = output == .save || (output == .enter && settings.enterCopiesAndSaves)
        let copies = output != .save
        let halves = settings.screenshotSaveAt1x
        let format = settings.screenshotFormat, directory = settings.screenshotDirectory
        let scale = session.scale, fallback = session.fallback
        let engine = session.engine
        Task { [weak self] in
            let image = UncheckedSendable(await engine.finish())
            // A long picture takes a while to encode; keep that off the main thread.
            let result = await Task.detached(priority: .userInitiated) { () -> ScrollResult in
                var shot = image.value.map { RenderedScreenshot(image: $0, scale: scale) } ?? fallback
                if halves, shot.scale > 1, let smaller = ImageWriter.resampled(shot, toScale: 1) {
                    shot = smaller
                }
                var result = ScrollResult(shot: shot)
                if copies {
                    result.png = ImageWriter.data(for: shot, format: .png)
                }
                if saves {
                    do {
                        result.url = try ImageWriter.save(
                            shot, format: format, directory: directory, baseName: FileLocations.baseName(for: Date())
                        )
                    } catch {
                        result.saveError = error.localizedDescription
                    }
                }
                return result
            }.value
            self?.deliver(result, copies: copies, session: session)
        }
    }

    private func deliver(_ result: ScrollResult, copies: Bool, session: ScrollSession) {
        endScrollCapture(session)
        Trace.log("scrolling screenshot finished: \(result.shot.image.width)x\(result.shot.image.height) px")
        Log.info(.scroll, "finished: \(result.shot.image.width)x\(result.shot.image.height) px"
            + (result.saveError.map { ", could not save: \($0)" } ?? ""))
        var copied = false
        if let png = result.png {
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setData(png, forType: .png)
        }
        if let url = result.url {
            present(savedAt: url, shot: result.shot, alsoCopied: copied)
        } else if let error = result.saveError {
            ToastController.shared.show(L10n.saveFailed(error), systemImage: "exclamationmark.triangle.fill", warning: true)
        } else if copied {
            ToastController.shared.show(L10n.copiedToast)
        } else if copies {
            ToastController.shared.show(L10n.copyFailed, systemImage: "exclamationmark.triangle.fill", warning: true)
        }
    }

    private func alert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: L10n.ok)
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

#if DEBUG
/// Hooks for the scripted walkthrough, which drives the real UI without a mouse.
extension ScreenshotCoordinator {
    var debugOverlay: ScreenshotOverlayController? { overlay }
    var debugTextPanel: TextResultPanelController { textPanel }
    var debugIsScrolling: Bool { scroll != nil }
}
#endif
