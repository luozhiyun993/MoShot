import AppKit
import Foundation
import os

/// Carries out the effects of `SessionStateMachine`: owns the overlay, the capture engine,
/// the HUD and the result card, and is the only object the rest of the UI sends commands to.
@MainActor
final class RecordingCoordinator {
    let settings: AppSettings

    /// Called whenever the state or the elapsed time changes; drives the menu bar item.
    var onStateChange: ((SessionState, TimeInterval) -> Void)?

    private var machine = SessionStateMachine()
    private let resultCard: ResultCardController
    private let permissionGuide = PermissionGuideController()

    private var overlay: SelectionOverlayController?
    private var hud: RecordingHUDController?
    private var engine: CaptureEngine?
    private var selection: SelectionResult?
    private var wantsFullScreen = false

    /// Format and options are fixed when the selection is confirmed.
    private var recordingFormat = OutputFormat.gif
    private var recordingID = UUID()
    private var prepareTask: Task<Void, Error>?
    private var beginTask: Task<Void, Error>?
    private var finishedMaster: MasterRecording?
    private var failureMessage: String?

    private var countdownRemaining = 0
    private var countdownTimer: Timer?
    private var tickTimer: Timer?
    private var recordingStart: Date?
    private var spaceTask: Task<Void, Never>?
    /// Set when the recording ended by itself; the result card says so.
    private var automaticStop: AutomaticStop?
    private var freeSpace: @Sendable () -> Int64? = { FileLocations.freeSpaceBytes(at: FileLocations.mastersDirectory) }
    private var sleepObserver: NSObjectProtocol?

    init(settings: AppSettings) {
        self.settings = settings
        resultCard = ResultCardController(settings: settings)
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    var state: SessionState {
        machine.state
    }

    /// Where the result card is on screen, when one is showing.
    var resultCardFrame: CGRect? {
        resultCard.frame
    }

    /// MoShot's own windows that recordings should show: the pinned pictures.
    var windowsToKeep: () -> Set<CGWindowID> = { [] }

    /// Call when pictures are pinned or closed, so a recording in progress follows along.
    func keptWindowsChanged() {
        guard settings.pinsInRecordings, let engine, machine.state == .countdown || machine.state == .recording else { return }
        let ids = windowsToKeep()
        Task { await engine.updateKeptWindows(ids) }
    }

    // MARK: - Commands

    /// The global shortcut: start selecting when idle, stop when recording.
    func trigger() {
        if machine.state == .idle, !readyToRecord() { return }
        wantsFullScreen = false
        send(.trigger)
    }

    func startRegionSelection() {
        guard machine.state == .idle, readyToRecord() else { return }
        wantsFullScreen = false
        send(.trigger)
    }

    func startFullScreenSelection() {
        guard machine.state == .idle, readyToRecord() else { return }
        wantsFullScreen = true
        send(.trigger)
    }

    func stop() {
        send(.stop)
    }

    private func readyToRecord() -> Bool {
        // The selection would cover an open alert and get neither clicks nor keys until it is closed.
        guard NSApp.modalWindow == nil else { return false }
        guard PermissionManager.hasScreenRecordingAccess else {
            Log.info(.record, "no screen recording permission; showing the guide")
            permissionGuide.show()
            return false
        }
        if let free = freeSpace(), free < DiskSpace.minimum {
            Log.warning(.record, "not recording: \(free / 1_000_000) MB free")
            alert(title: L10n.lowDiskTitle, message: L10n.lowDiskBody)
            return false
        }
        return true
    }

    // MARK: - State machine

    private func send(_ event: SessionEvent) {
        let before = machine.state
        let effects = machine.handle(event)
        Trace.log("event \(event) -> \(machine.state)")
        if !effects.isEmpty {
            Log.info(.record, "\(before) + \(event) -> \(machine.state)")
        }
        for effect in effects {
            perform(effect)
        }
        if !effects.isEmpty {
            notify()
        }
    }

    private func notify() {
        let elapsed = recordingStart.map { Date().timeIntervalSince($0) } ?? 0
        onStateChange?(machine.state, elapsed)
    }

    private func perform(_ effect: SessionEffect) {
        switch effect {
        case .presentSelection:
            let overlay = SelectionOverlayController(settings: settings)
            overlay.onConfirm = { [weak self] result in
                self?.selection = result
                self?.send(.selectionConfirmed)
            }
            overlay.onCancel = { [weak self] in
                self?.send(.cancel)
            }
            self.overlay = overlay
            overlay.pinWindowIDs = windowsToKeep()
            overlay.present(preselectFullScreen: wantsFullScreen)

        case .dismissSelection:
            overlay?.close()
            overlay = nil

        case .prepareCapture:
            prepareCapture()

        case .startCountdown:
            startCountdown()

        case .cancelCountdown:
            countdownTimer?.invalidate()
            countdownTimer = nil
            HotkeyManager.shared.unregister(.cancelCountdown)
            hud?.close()
            hud = nil

        case .abortCapture:
            stopTicking()
            hud?.close()
            hud = nil
            let engine = self.engine
            self.engine = nil
            prepareTask?.cancel()
            beginTask?.cancel()
            Task { await engine?.cancel() }

        case .beginRecording:
            beginRecording()

        case .finishRecording:
            finishRecording()

        case .presentResult:
            if let master = finishedMaster {
                finishedMaster = nil
                resultCard.present(master: master, format: recordingFormat, automaticStop: automaticStop)
            }

        case .reportFailure:
            let message = failureMessage ?? ""
            failureMessage = nil
            // Failures come out of tasks. An alert opened inside one holds up every other task on the
            // main actor until it is closed, among them the one that stops the capture and deletes
            // the file. Opened from the run loop it does not.
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated { self?.alert(title: L10n.recordingFailed, message: message) }
            }
        }
    }

    // MARK: - Effects

    private func prepareCapture() {
        guard let selection else {
            fail("No selection")
            return
        }
        recordingFormat = settings.format
        recordingID = UUID()
        automaticStop = nil
        let wantsAudio = recordingFormat == .mp4
        let request = CaptureRequest(
            displayID: selection.displayID,
            sourceRect: selection.rect,
            pixelSize: ExportSizing.masterPixelSize(pointSize: selection.rect.size, scale: selection.scale),
            showsCursor: settings.showCursor,
            capturesSystemAudio: wantsAudio && settings.captureSystemAudio,
            capturesMicrophone: wantsAudio && settings.captureMicrophone
                && PermissionManager.microphoneStatus == .authorized,
            outputURL: FileLocations.newMasterURL(id: recordingID),
            keepWindowIDs: settings.pinsInRecordings ? windowsToKeep() : []
        )

        Log.info(.record, "capture \(request.pixelSize.width)x\(request.pixelSize.height) px at \(selection.scale)x for \(recordingFormat.rawValue), "
            + "cursor \(request.showsCursor), system audio \(request.capturesSystemAudio), microphone \(request.capturesMicrophone), "
            + "kept windows \(request.keepWindowIDs.count)")

        let id = recordingID
        let engine = CaptureEngine(request: request, onWriterFailed: { [weak self] error in
            Task { @MainActor in self?.writerFailed(error, recording: id) }
        }) { [weak self] error in
            Task { @MainActor in self?.streamStopped(error) }
        }
        self.engine = engine

        hud = RecordingHUDController(
            selection: selection,
            onStop: { [weak self] in self?.stop() },
            onCancel: { [weak self] in self?.send(.cancel) }
        )

        prepareTask = Task {
            try FileLocations.ensureDirectory(FileLocations.mastersDirectory)
            try await engine.prepare()
        }
    }

    private func startCountdown() {
        countdownRemaining = settings.countdownSeconds
        guard countdownRemaining > 0 else {
            send(.countdownFinished)
            return
        }
        hud?.showCountdown(countdownRemaining)
        // Esc cannot reach MoShot while another app has focus, so borrow it as a hot key for these seconds.
        HotkeyManager.shared.register(.cancelCountdown, combo: .escape) { [weak self] in
            self?.send(.cancel)
        }
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.countdownTick() }
        }
    }

    private func countdownTick() {
        countdownRemaining -= 1
        if countdownRemaining > 0 {
            hud?.showCountdown(countdownRemaining)
        } else {
            countdownTimer?.invalidate()
            countdownTimer = nil
            HotkeyManager.shared.unregister(.cancelCountdown)
            send(.countdownFinished)
        }
    }

    private func beginRecording() {
        guard let engine, let prepareTask else {
            fail("Capture was not prepared")
            return
        }
        let limit: TimeInterval? = recordingFormat == .gif ? TimeInterval(settings.gifMaxDuration) : nil
        beginTask = Task { [weak self] in
            do {
                try await prepareTask.value
                try await engine.beginWriting()
            } catch {
                self?.fail(error)
                throw error
            }
            guard let self, self.machine.state == .recording else { return }
            self.recordingStart = Date()
            self.hud?.showRecording(limit: limit)
            self.startTicking(limit: limit)
            self.watchDiskSpace()
            self.notify()
        }
    }

    private func finishRecording() {
        stopTicking()
        hud?.close()
        hud = nil
        guard let engine, let selection else {
            fail("Nothing is being recorded")
            return
        }
        let beginTask = self.beginTask
        let id = recordingID
        self.engine = nil
        Task { [weak self] in
            do {
                // A stop that arrives before the writer has started still has to wait for it.
                try await beginTask?.value
                let master = try await engine.finish(id: id, pointSize: selection.rect.size)
                Trace.log("master \(master.pixelSize.width)x\(master.pixelSize.height) \(String(format: "%.1f", master.duration))s")
                Log.info(.record, "master \(master.pixelSize.width)x\(master.pixelSize.height) px, "
                    + "\(String(format: "%.1f", master.duration)) s, audio \(master.hasAudio)")
                self?.finishedMaster = master
                self?.send(.masterFinalized)
            } catch {
                await engine.cancel()
                self?.fail(error)
            }
        }
    }

    private func startTicking(limit: TimeInterval?) {
        tickTimer?.invalidate()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let start = self.recordingStart else { return }
                let elapsed = Date().timeIntervalSince(start)
                self.hud?.update(elapsed: elapsed)
                self.notify()
                if let limit, elapsed >= limit {
                    self.automaticStop = .gifLengthLimit
                    self.send(.durationLimitReached)
                }
            }
        }
    }

    /// Ends the recording while there is still room to complete its file.
    private func watchDiskSpace() {
        spaceTask?.cancel()
        spaceTask = Task { [weak self, freeSpace] in
            guard let free = await DiskSpace.waitUntilLow(measure: freeSpace), !Task.isCancelled, let self else { return }
            Log.warning(.record, "stopping the recording: \(free / 1_000_000) MB free")
            self.automaticStop = .diskSpaceLow
            self.send(.diskSpaceLow)
        }
    }

    private func stopTicking() {
        spaceTask?.cancel()
        spaceTask = nil
        tickTimer?.invalidate()
        tickTimer = nil
        recordingStart = nil
    }

    /// The system ended the stream: the display went away, or the user stopped it from the menu bar.
    private func streamStopped(_ error: Error) {
        Log.warning(.capture, "the system stopped the stream while \(machine.state): \(Log.describe(error))")
        switch machine.state {
        case .recording:
            // Keep what was recorded so far.
            send(.stop)
        case .countdown:
            fail(error)
        default:
            break
        }
    }

    /// The file cannot be written any more, for example because the disk is full. Nothing of it can
    /// be saved, so going on would only cost the user more time.
    private func writerFailed(_ error: Error, recording id: UUID) {
        // Once the recording is being finished, `finishRecording` reports this.
        guard machine.state == .recording, id == recordingID else { return }
        fail(error)
    }

    private func fail(_ error: Error) {
        fail(Log.describe(error), shown: error.localizedDescription)
    }

    private func fail(_ message: String, shown: String? = nil) {
        Log.error(.record, "failed while \(machine.state): \(message)")
        let message = shown ?? message
        failureMessage = message
        send(.captureFailed)
    }

    private func alert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: L10n.ok)
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

#if DEBUG
/// Hooks for the scripted walkthrough (`--ui-demo`), which drives the real UI without a mouse.
extension RecordingCoordinator {
    func debugSetSelection(_ rect: CGRect) {
        overlay?.setSelection(rect, screen: 0)
    }

    func debugConfirmSelection() {
        overlay?.confirm()
    }

    func debugFailWriter() {
        writerFailed(CaptureError.writerFailed(CocoaError(.fileWriteOutOfSpace).localizedDescription), recording: recordingID)
    }

    /// From the given look at the free space on, the disk seems to be nearly full.
    func debugRunOutOfSpace(atLook number: Int) {
        let looks = OSAllocatedUnfairLock(initialState: 0)
        freeSpace = {
            let look = looks.withLock { count in
                count += 1
                return count
            }
            return look < number ? DiskSpace.minimum : DiskSpace.minimum - 1
        }
    }
}
#endif
