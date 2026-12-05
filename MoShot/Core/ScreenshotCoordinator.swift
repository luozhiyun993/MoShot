import AppKit

/// Runs one screenshot from the shortcut to the clipboard, a file or a pin.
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
    private var overlay: ScreenshotOverlayController?
    private var isCapturing = false

    init(settings: AppSettings, pins: PinManager) {
        self.settings = settings
        self.pins = pins
        card = ScreenshotCardController(settings: settings)
        card.onPin = { [weak self] shot in self?.pinAtCentre(shot) }
    }

    /// True from the shortcut until the overlay is gone.
    var isActive: Bool {
        overlay != nil || isCapturing
    }

    // MARK: - Commands

    func trigger() {
        guard !isActive, !isRecordingBusy() else { return }
        guard PermissionManager.hasScreenRecordingAccess else {
            permissionGuide.show()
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
                self?.present(snapshots, detector: detector, started: started)
            } catch {
                NSLog("MoShot: screenshot failed: \(error.localizedDescription)")
                self?.isCapturing = false
                self?.alert(title: L10n.screenshotFailed, message: error.localizedDescription)
            }
        }
    }

    private func present(_ snapshots: [DisplaySnapshot], detector: TargetDetector, started: CFAbsoluteTime) {
        let overlay = ScreenshotOverlayController(settings: settings, detector: detector)
        overlay.onCancel = { [weak self] in self?.dismiss() }
        overlay.onOutput = { [weak self] output, capture in self?.handle(output, capture) }
        self.overlay = overlay
        isCapturing = false
        overlay.present(snapshots)
        Trace.log("screenshot overlay up after \(Int((CFAbsoluteTimeGetCurrent() - started) * 1000)) ms")
    }

    /// Pins the picture on the clipboard at the pointer.
    func pinClipboard() {
        guard overlay == nil else { return }
        if !pins.pinClipboard() {
            ToastController.shared.show(L10n.noImageOnClipboard, systemImage: "photo", warning: true)
        }
    }

    func dismiss() {
        overlay?.close()
        overlay = nil
    }

    // MARK: - Output

    private func handle(_ output: ScreenshotOverlayController.Output, _ capture: ScreenshotCapture) {
        switch output {
        case .copy:
            copy(capture)
        case .enter:
            if settings.enterCopiesAndSaves {
                guard let url = save(capture) else { return }
                ImageWriter.copy(capture.output)
                dismiss()
                present(savedAt: url, capture: capture, alsoCopied: true)
            } else {
                copy(capture)
            }
        case .save:
            guard let url = save(capture) else { return }
            dismiss()
            present(savedAt: url, capture: capture, alsoCopied: false)
        case .saveAs:
            saveAs(capture)
        case .pin:
            dismiss()
            pins.pin(capture.native, imageFrame: capture.screenRect)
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
            present(savedAt: url, capture: capture, alsoCopied: false)
        } catch {
            overlay?.setHidden(false)
            overlay?.flash(L10n.saveFailed(error.localizedDescription))
        }
    }

    private func present(savedAt url: URL, capture: ScreenshotCapture, alsoCopied: Bool) {
        if settings.showCardAfterSave {
            card.present(url: url, shot: capture.output, avoiding: occupiedCorner())
        }
        if alsoCopied || !settings.showCardAfterSave {
            ToastController.shared.show(alsoCopied ? L10n.copiedAndSaved : L10n.screenshotSaved)
        }
    }

    private func pinAtCentre(_ shot: RenderedScreenshot) {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let size = shot.pointSize
        pins.pin(shot, imageFrame: CGRect(
            x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height
        ))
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
}
#endif
