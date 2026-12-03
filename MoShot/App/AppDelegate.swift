import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Passed to the relaunched app after the user grants Screen Recording permission.
    static let startSelectionArgument = "--start-selection"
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

    private let settings = AppSettings()
    private var coordinator: RecordingCoordinator?
    private var statusItem: StatusItemController?
    private var settingsWindow: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hosted unit tests launch the app; stay out of their way.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        let arguments = CommandLine.arguments
        if arguments.contains(Self.selfTestArgument) {
            Task {
                let passed = await SelfTest.run(withAudio: arguments.contains("--audio"))
                exit(passed ? 0 : 1)
            }
            return
        }

        housekeeping()

        let coordinator = RecordingCoordinator(settings: settings)
        self.coordinator = coordinator

        let settingsWindow = SettingsWindowController { [settings, weak self] in
            SettingsView(
                settings: settings,
                applyHotkey: { combo in self?.applyHotkey(combo) ?? false },
                setHotkeyCaptureActive: { active in self?.setHotkeyCaptureActive(active) },
                tab: Self.initialSettingsTab
            )
        }
        self.settingsWindow = settingsWindow

        let statusItem = StatusItemController(
            settings: settings,
            actions: .init(
                recordRegion: { [weak coordinator] in coordinator?.startRegionSelection() },
                recordFullScreen: { [weak coordinator] in coordinator?.startFullScreenSelection() },
                stop: { [weak coordinator] in coordinator?.stop() },
                openFolder: { [settings] in ShareService.openFolder(settings.saveDirectory) },
                openSettings: { settingsWindow.show() }
            )
        )
        self.statusItem = statusItem

        coordinator.onStateChange = { [weak statusItem] state, elapsed in
            switch state {
            case .idle: statusItem?.showIdle()
            case .recording: statusItem?.showRecording(elapsed: elapsed)
            case .selecting, .countdown, .finishing: statusItem?.showBusy()
            }
        }

        if !registerHotkey(settings.hotkey) {
            NSLog("MoShot: could not register the shortcut \(settings.hotkey.displayString); another app may be using it")
        }

        if arguments.contains(Self.startSelectionArgument) {
            coordinator.startRegionSelection()
        }
        #if DEBUG
        if arguments.contains(UIDemo.argument) {
            UIDemo.run(with: coordinator)
        }
        if arguments.contains(UIDemo.settingsArgument) {
            settingsWindow.show()
        }
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: - Shortcut

    @discardableResult
    private func registerHotkey(_ combo: KeyCombo) -> Bool {
        HotkeyManager.shared.register(.record, combo: combo) { [weak self] in
            self?.coordinator?.trigger()
        }
    }

    /// Tries a new shortcut and falls back to the previous one if the system refuses it.
    private func applyHotkey(_ combo: KeyCombo) -> Bool {
        if registerHotkey(combo) {
            settings.hotkey = combo
            statusItem?.refreshShortcut()
            return true
        }
        registerHotkey(settings.hotkey)
        return false
    }

    private func setHotkeyCaptureActive(_ active: Bool) {
        if active {
            HotkeyManager.shared.unregister(.record)
        } else {
            registerHotkey(settings.hotkey)
        }
    }

    // MARK: - Housekeeping

    private func housekeeping() {
        let retention = settings.masterRetentionDays
        Task.detached(priority: .utility) {
            FileLocations.removeFiles(in: FileLocations.mastersDirectory, olderThan: retention)
            FileLocations.removeFiles(in: FileLocations.scratchExportsDirectory, olderThan: 1)
        }
    }
}
