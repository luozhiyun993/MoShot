import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Passed to the relaunched app after the user grants Screen Recording permission.
    static let startSelectionArgument = "--start-selection"
    static let startScreenshotArgument = "--start-screenshot"
    static let startTextRecognitionArgument = "--start-text-recognition"
    static let selfTestArgument = "--self-test"

    /// Debug walkthroughs open the settings window on a given tab (`--ui-settings <index>`).
    private static var initialSettingsTab: Int {
        #if DEBUG
        if let index = CommandLine.arguments.firstIndex(of: UIDemo.settingsArgument),
           CommandLine.arguments.count > index + 1, let tab = Int(CommandLine.arguments[index + 1]) {
            return tab
        }
        #endif
        return 0
    }

    /// The tab of the settings window that carries the version and the update row.
    private static let aboutTab = 4

    /// Where updates come from. A debug build can be pointed at a release description in a local
    /// file (`--update-feed <file URL>`), so that the whole update can be tried without a release.
    private static var updateSource: UpdateSource {
        #if DEBUG
        if let index = CommandLine.arguments.firstIndex(of: UIDemo.updateFeedArgument),
           CommandLine.arguments.count > index + 1, let feed = URL(string: CommandLine.arguments[index + 1]) {
            return UpdateSource(feed: feed, downloadPrefix: nil, pagePrefix: nil)
        }
        #endif
        return .github
    }

    private let settings = AppSettings()
    private var coordinator: RecordingCoordinator?
    private var screenshots: ScreenshotCoordinator?
    private var pins: PinManager?
    private var statusItem: StatusItemController?
    private var settingsWindow: SettingsWindowController?
    private var diagnostics: DiagnosticsController?
    private var updates: UpdateController?
    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hosted unit tests launch the app; stay out of their way.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        let arguments = CommandLine.arguments
        if arguments.contains(Self.selfTestArgument) {
            Task {
                let passed: Bool
                if arguments.contains(SelfTest.diagnosticsArgument) {
                    passed = await SelfTest.runDiagnostics(settings: settings)
                } else if arguments.contains(SelfTest.textArgument) {
                    passed = await SelfTest.runTextRecognition()
                } else if arguments.contains(SelfTest.updateArgument) {
                    passed = await SelfTest.runUpdate()
                } else if arguments.contains(SelfTest.scrollArgument) {
                    passed = await SelfTest.runScrollCapture()
                } else {
                    passed = await SelfTest.run(withAudio: arguments.contains("--audio"))
                }
                await SelfTest.waitForEncoder()
                exit(passed ? 0 : 1)
            }
            return
        }

        // From here on a run that stops without `applicationWillTerminate` counts as a crash.
        let previousStart = RunMarker.standard.begin()
        logLaunch()
        housekeeping()

        let diagnostics = DiagnosticsController(settings: settings)
        self.diagnostics = diagnostics

        let coordinator = RecordingCoordinator(settings: settings)
        self.coordinator = coordinator
        let pins = PinManager(settings: settings)
        self.pins = pins
        let screenshots = ScreenshotCoordinator(settings: settings, pins: pins)
        self.screenshots = screenshots

        screenshots.isRecordingBusy = { [weak coordinator] in (coordinator?.state ?? .idle) != .idle }
        screenshots.occupiedCorner = { [weak coordinator] in coordinator?.resultCardFrame }
        coordinator.windowsToKeep = { [weak pins] in pins?.windowIDs ?? [] }
        diagnostics.occupiedCorner = { [weak coordinator] in coordinator?.resultCardFrame }

        let updates = UpdateController(settings: settings, source: Self.updateSource)
        self.updates = updates
        updates.isBusy = { [weak coordinator, weak screenshots] in
            // A result card counts: its export may still be running, and what it shows may not be saved.
            (coordinator?.state ?? .idle) != .idle || coordinator?.resultCardFrame != nil || screenshots?.isActive == true
        }

        let settingsWindow = SettingsWindowController { [settings, weak self] tab in
            SettingsView(
                settings: settings,
                applyGlobalShortcut: { action, combo in self?.applyGlobalShortcut(action, combo) ?? false },
                reloadGlobalShortcuts: { self?.registerGlobalShortcuts() ?? [] },
                setShortcutCaptureActive: { active in self?.setShortcutCaptureActive(active) },
                pinAppearanceChanged: { self?.pins?.refreshAppearance() },
                diagnostics: DiagnosticsActions(
                    reportProblem: { self?.diagnostics?.reportProblem() },
                    exportPackage: { self?.diagnostics?.exportPackage() },
                    openLogFolder: { self?.diagnostics?.openLogFolder() }
                ),
                updates: updates,
                tab: tab ?? Self.initialSettingsTab
            )
        }
        self.settingsWindow = settingsWindow

        let statusItem = StatusItemController(
            settings: settings,
            actions: .init(
                screenshot: { [weak screenshots] in screenshots?.trigger() },
                recognizeText: { [weak screenshots] in screenshots?.recognizeText() },
                recordRegion: { [weak self] in
                    guard self?.screenshots?.isActive != true else { return }
                    self?.coordinator?.startRegionSelection()
                },
                recordFullScreen: { [weak self] in
                    guard self?.screenshots?.isActive != true else { return }
                    self?.coordinator?.startFullScreenSelection()
                },
                stop: { [weak coordinator] in coordinator?.stop() },
                pinClipboard: { [weak screenshots] in screenshots?.pinClipboard() },
                togglePins: { [weak pins] in pins?.toggleHidden() },
                restorePin: { [weak pins] in pins?.restoreLastClosed() },
                closeAllPins: { [weak pins] in pins?.closeAll() },
                openRecordingsFolder: { [settings] in ShareService.openFolder(settings.saveDirectory) },
                openScreenshotsFolder: { [settings] in ShareService.openFolder(settings.screenshotDirectory) },
                reportProblem: { [weak diagnostics] in diagnostics?.reportProblem() },
                openSettings: { settingsWindow.show() },
                availableUpdate: { [weak updates] in updates?.release?.version.description },
                showUpdate: { settingsWindow.show(tab: Self.aboutTab) },
                pinState: { [weak pins] in (pins?.count ?? 0, pins?.isHidden ?? false, pins?.canRestore ?? false) }
            )
        )
        self.statusItem = statusItem
        pins.onChange = { [weak statusItem, weak coordinator, weak pins] in
            Log.info(.pin, "pins: \(pins?.count ?? 0)\(pins?.isHidden == true ? ", hidden" : "")")
            statusItem?.refreshIcon()
            coordinator?.keptWindowsChanged()
        }

        coordinator.onStateChange = { [weak statusItem] state, elapsed in
            switch state {
            case .idle: statusItem?.showIdle()
            case .recording: statusItem?.showRecording(elapsed: elapsed)
            case .selecting, .countdown, .finishing: statusItem?.showBusy()
            }
        }

        for action in registerGlobalShortcuts() {
            let keys = settings.combo(for: action)?.displayString ?? ""
            Log.warning(.system, "could not register the shortcut \(keys) for \(action); another app may be using it")
        }
        // The first look at the window list in a new process is slow; do it before it matters.
        _ = TargetDetector.current(keeping: [], pinName: "")
        let textLanguage = settings.textLanguage
        Task.detached(priority: .utility) {
            await ScreenSnapshot.warmUp()
            // Loading the text model is the slow part of the first recognition.
            await TextRecognizer.warmUp(language: textLanguage)
        }

        diagnostics.checkPreviousRun(startedAt: previousStart)
        UpdateController.finishPendingUpdate()
        updates.startAutomaticChecks()

        if arguments.contains(Self.startSelectionArgument) {
            coordinator.startRegionSelection()
        } else if arguments.contains(Self.startScreenshotArgument) {
            screenshots.trigger()
        } else if arguments.contains(Self.startTextRecognitionArgument) {
            screenshots.recognizeText()
        }
        #if DEBUG
        UIDemo.dumpWindowsIfAsked()
        if arguments.contains(UIDemo.argument) {
            UIDemo.run(with: coordinator)
        }
        if let index = arguments.firstIndex(of: UIDemo.updateStateArgument), arguments.count > index + 1 {
            updates.showSample(arguments[index + 1])
        }
        if arguments.contains(UIDemo.updateNowArgument) {
            updates.checkAndInstallForTesting()
        }
        if arguments.contains(UIDemo.settingsArgument) {
            settingsWindow.show()
            // `--ui-language <code>`: change the language a moment later, the way the picker does.
            if let index = arguments.firstIndex(of: UIDemo.languageArgument), arguments.count > index + 1 {
                let code = arguments[index + 1]
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [settings] in
                    settings.languageOverride = code == "system" ? "" : code
                }
            }
        }
        if let step = UIDemo.screenshotStep {
            if step == UIDemo.crashNoticeStep {
                diagnostics.showNotice()
            } else if step == UIDemo.exportStep {
                diagnostics.exportPackage()
            } else if step == UIDemo.reportStep {
                diagnostics.reportProblem()
            } else {
                UIDemo.runScreenshot(step, with: screenshots, pins: pins) { UIDemo.run(with: coordinator) }
            }
        }
        if arguments.contains(UIDemo.crashArgument) {
            // A moment into the run, like a real crash: the marker is written and the log has begun.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { UIDemo.crash() }
        }
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Only a run that got as far as writing the marker has one to remove.
        guard diagnostics != nil else { return }
        Log.info(.app, "quit")
        RunMarker.standard.end()
    }

    // MARK: - Log

    /// The first lines of a run: what is running, on what, and with which permissions.
    private func logLaunch() {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        Log.info(.app, "launched MoShot \(version) (\(build)) on \(SystemInfo.osVersion), \(SystemInfo.string("hw.model"))")
        Log.info(.app, "screen recording \(PermissionManager.hasScreenRecordingAccess ? "allowed" : "not allowed"), "
            + "microphone \(PermissionManager.microphoneStatusName)")
        logDisplays()

        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.logDisplays() }
        })
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            Log.info(.system, "going to sleep")
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Log.info(.system, "woke up")
        })
    }

    private func logDisplays() {
        let displays = NSScreen.screens.map { screen in
            "\(Int(screen.frame.width))x\(Int(screen.frame.height))@\(screen.backingScaleFactor)x"
        }
        Log.info(.system, "displays: \(displays.joined(separator: ", "))")
    }

    // MARK: - Global shortcuts

    private static let identifiers: [ShortcutAction: HotkeyManager.Identifier] = [
        .record: .record, .screenshot: .screenshot, .recognizeText: .recognizeText,
        .pinClipboard: .pinClipboard, .togglePins: .togglePins,
    ]

    /// Recording and screenshots share the screen: while one is up, the other's shortcut does nothing.
    private func run(_ action: ShortcutAction) {
        let screenshotActive = screenshots?.isActive == true
        switch action {
        case .record:
            if !screenshotActive { coordinator?.trigger() }
        case .screenshot:
            screenshots?.trigger()
        case .recognizeText:
            screenshots?.recognizeText()
        case .pinClipboard:
            screenshots?.pinClipboard()
        case .togglePins:
            if !screenshotActive { pins?.toggleHidden() }
        default:
            break
        }
    }

    /// - Returns: `false` when the system refuses the shortcut, usually because another app holds it.
    @discardableResult
    private func registerGlobalShortcut(_ action: ShortcutAction) -> Bool {
        guard let identifier = Self.identifiers[action] else { return true }
        guard let combo = settings.combo(for: action) else {
            HotkeyManager.shared.unregister(identifier)
            return true
        }
        return HotkeyManager.shared.register(identifier, combo: combo) { [weak self] in
            self?.run(action)
        }
    }

    /// - Returns: the actions whose shortcut the system refused.
    @discardableResult
    private func registerGlobalShortcuts() -> [ShortcutAction] {
        ShortcutAction.actions(in: .global).filter { !registerGlobalShortcut($0) }
    }

    /// Tries a new shortcut and falls back to the previous one if the system refuses it.
    private func applyGlobalShortcut(_ action: ShortcutAction, _ combo: KeyCombo?) -> Bool {
        let previous = settings.combo(for: action)
        settings.setCombo(combo, for: action)
        if registerGlobalShortcut(action) {
            return true
        }
        settings.setCombo(previous, for: action)
        registerGlobalShortcut(action)
        return false
    }

    /// The global shortcuts are switched off while a new one is being typed in Settings.
    private func setShortcutCaptureActive(_ active: Bool) {
        if active {
            for identifier in Self.identifiers.values {
                HotkeyManager.shared.unregister(identifier)
            }
        } else {
            registerGlobalShortcuts()
        }
    }

    // MARK: - Housekeeping

    private func housekeeping() {
        let retention = settings.masterRetentionDays
        Task.detached(priority: .utility) {
            FileLocations.removeFiles(in: FileLocations.mastersDirectory, olderThan: retention)
            FileLocations.removeFiles(in: FileLocations.scratchExportsDirectory, olderThan: 1)
            FileLocations.removeFiles(in: DiagnosticsPackage.directory, olderThan: 7)
        }
    }
}
