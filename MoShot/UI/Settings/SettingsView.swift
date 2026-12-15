import AppKit
import AVFoundation
import Carbon.HIToolbox
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    /// Applies a new global shortcut; returns `false` when the system refuses it.
    var applyGlobalShortcut: (ShortcutAction, KeyCombo?) -> Bool
    /// Registers every global shortcut again; returns the ones the system refused.
    var reloadGlobalShortcuts: () -> [ShortcutAction]
    /// Suspends the global shortcuts while a new one is being typed.
    var setShortcutCaptureActive: (Bool) -> Void
    var pinAppearanceChanged: () -> Void
    var diagnostics: DiagnosticsActions
    var updates: UpdateController

    /// Which tab is showing: 0 General, 1 Recording, 2 Output, 3 Shortcuts, 4 About, 5 Screenshot.
    @State var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            GeneralPane(settings: settings)
                .tabItem { Label(L10n.tabGeneral, systemImage: "gearshape") }
                .tag(0)
            RecordingPane(settings: settings)
                .tabItem { Label(L10n.tabRecording, systemImage: "record.circle") }
                .tag(1)
            ScreenshotPane(settings: settings, pinAppearanceChanged: pinAppearanceChanged)
                .tabItem { Label(L10n.tabScreenshot, systemImage: "camera.viewfinder") }
                .tag(5)
            OutputPane(settings: settings)
                .tabItem { Label(L10n.tabOutput, systemImage: "square.and.arrow.up") }
                .tag(2)
            ShortcutsPane(
                settings: settings, applyGlobal: applyGlobalShortcut, reloadGlobal: reloadGlobalShortcuts,
                setCaptureActive: setShortcutCaptureActive
            )
            .tabItem { Label(L10n.tabShortcuts, systemImage: "keyboard") }
            .tag(3)
            AboutPane(diagnostics: diagnostics, updates: updates)
                .tabItem { Label(L10n.tabAbout, systemImage: "info.circle") }
                .tag(4)
        }
        // A new language redraws every pane, also those that depend on no setting.
        .id(settings.languageOverride)
        .frame(width: 560, height: 528)
    }
}

/// A row that shows a folder and lets the user pick another.
private struct FolderRow: View {
    var title: String
    @Binding var path: String

    var body: some View {
        LabeledContent(title) {
            HStack {
                Text((path as NSString).abbreviatingWithTildeInPath)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                Button(L10n.choose, action: choose)
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true)
        if panel.runModal() == .OK, let url = panel.url {
            path = url.path
        }
    }
}

private struct GeneralPane: View {
    @ObservedObject var settings: AppSettings
    @State private var launchAtLogin = LaunchAtLogin.isEnabled

    var body: some View {
        Form {
            Toggle(L10n.launchAtLogin, isOn: Binding(
                get: { launchAtLogin },
                set: { launchAtLogin = LaunchAtLogin.setEnabled($0) }
            ))

            FolderRow(title: L10n.recordingsLocation, path: $settings.saveDirectoryPath)

            Picker(L10n.keepMasters, selection: $settings.masterRetentionDays) {
                ForEach(AppSettings.retentionChoices, id: \.self) { days in
                    Text(L10n.days(days)).tag(days)
                }
            }

            Picker(L10n.cardDismiss, selection: $settings.cardAutoDismissSeconds) {
                ForEach(AppSettings.cardDismissChoices, id: \.self) { seconds in
                    Text(seconds == 0 ? L10n.never : L10n.afterSeconds(seconds)).tag(seconds)
                }
            }

            Section {
                Picker(L10n.language, selection: $settings.languageOverride) {
                    Text(L10n.followSystem).tag("")
                    Text(verbatim: "English").tag("en")
                    Text(verbatim: "简体中文").tag("zh-Hans")
                }
            } footer: {
                Text(L10n.languageNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle(L10n.autoCheckUpdates, isOn: $settings.autoCheckUpdates)
            } footer: {
                Text(L10n.autoCheckUpdatesNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct RecordingPane: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Picker(L10n.countdown, selection: $settings.countdownSeconds) {
                ForEach(AppSettings.countdownChoices, id: \.self) { seconds in
                    Text(seconds == 0 ? L10n.off : L10n.seconds(seconds)).tag(seconds)
                }
            }
            Toggle(L10n.showCursor, isOn: $settings.showCursor)
            Picker(L10n.gifLengthLimit, selection: $settings.gifMaxDuration) {
                ForEach(AppSettings.gifDurationChoices, id: \.self) { seconds in
                    Text(L10n.seconds(seconds)).tag(seconds)
                }
            }
            Section {
                Toggle(L10n.recordSystemAudio, isOn: $settings.captureSystemAudio)
                Toggle(L10n.recordMicrophone, isOn: Binding(
                    get: { settings.captureMicrophone },
                    set: setMicrophone
                ))
            }
        }
        .formStyle(.grouped)
    }

    private func setMicrophone(_ enabled: Bool) {
        guard enabled else {
            settings.captureMicrophone = false
            return
        }
        Task {
            let allowed = await PermissionManager.requestMicrophoneAccess()
            settings.captureMicrophone = allowed
            if !allowed {
                PermissionManager.openMicrophoneSettings()
            }
        }
    }
}

private struct OutputPane: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Picker(L10n.defaultFormat, selection: $settings.format) {
                Text(OutputFormat.gif.label).tag(OutputFormat.gif)
                Text(OutputFormat.mp4.label).tag(OutputFormat.mp4)
            }
            .pickerStyle(.segmented)

            Picker(L10n.gifQuality, selection: $settings.gifPreset) {
                Text(L10n.presetSmall).tag(GIFPreset.small)
                Text(L10n.presetStandard).tag(GIFPreset.standard)
                Text(L10n.presetHigh).tag(GIFPreset.high)
            }
            Picker(L10n.videoQuality, selection: $settings.videoPreset) {
                Text(L10n.presetStandard).tag(VideoPreset.standard)
                Text(L10n.presetHigh).tag(VideoPreset.high)
            }

            Section {
                Picker(L10n.gifBudget, selection: $settings.sizeBudgetMB) {
                    ForEach(AppSettings.budgetChoices, id: \.self) { megabytes in
                        Text(megabytes == 0 ? L10n.noLimit : L10n.megabytes(Int(megabytes))).tag(megabytes)
                    }
                }
            } footer: {
                Text(L10n.budgetNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle(L10n.autoCopy, isOn: $settings.autoCopy)
                Toggle(L10n.autoSave, isOn: $settings.autoSave)
            } footer: {
                Text(L10n.autoCopyNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ScreenshotPane: View {
    @ObservedObject var settings: AppSettings
    var pinAppearanceChanged: () -> Void

    var body: some View {
        Form {
            Section {
                FolderRow(title: L10n.screenshotsLocation, path: $settings.screenshotDirectoryPath)
                Picker(L10n.imageFormat, selection: $settings.screenshotFormat) {
                    ForEach(ScreenshotFormat.allCases) { format in
                        Text(format.label).tag(format)
                    }
                }
                Picker(L10n.retinaScale, selection: $settings.screenshotSaveAt1x) {
                    Text(L10n.scaleNative).tag(false)
                    Text(L10n.scaleHalf).tag(true)
                }
            }
            Section {
                Toggle(L10n.showMagnifier, isOn: $settings.showMagnifier)
                Toggle(L10n.smartDetect, isOn: $settings.smartDetect)
                Picker(L10n.enterAction, selection: $settings.enterCopiesAndSaves) {
                    Text(L10n.enterCopies).tag(false)
                    Text(L10n.enterCopiesAndSaves).tag(true)
                }
                Toggle(L10n.showCardAfterSave, isOn: $settings.showCardAfterSave)
            }
            Section {
                Picker(L10n.textLanguage, selection: $settings.textLanguage) {
                    ForEach(TextLanguage.allCases) { language in
                        Text(L10n.name(for: language)).tag(language)
                    }
                }
                Toggle(L10n.copyRecognizedText, isOn: $settings.copyRecognizedText)
            }
            Section {
                Toggle(L10n.pinShadow, isOn: Binding(
                    get: { settings.pinShadow },
                    set: { value in
                        settings.pinShadow = value
                        pinAppearanceChanged()
                    }
                ))
                Toggle(L10n.pinsInRecordings, isOn: $settings.pinsInRecordings)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ShortcutsPane: View {
    private struct Conflict: Equatable {
        var action: ShortcutAction
        var combo: KeyCombo
        var other: ShortcutAction
    }

    @ObservedObject var settings: AppSettings
    var applyGlobal: (ShortcutAction, KeyCombo?) -> Bool
    var reloadGlobal: () -> [ShortcutAction]
    var setCaptureActive: (Bool) -> Void

    @State private var capturing: ShortcutAction?
    /// A problem with the shortcut of one action, shown under its row.
    @State private var problem: (action: ShortcutAction, text: String)?
    @State private var conflict: Conflict?
    @State private var monitor: Any?

    var body: some View {
        Form {
            ForEach(ShortcutGroup.allCases, id: \.self) { group in
                Section {
                    ForEach(ShortcutAction.actions(in: group)) { action in
                        row(for: action)
                    }
                } header: {
                    HStack {
                        Text(L10n.name(for: group))
                        Spacer()
                        Button(L10n.restoreDefaults) { restoreDefaults(group) }
                            .buttonStyle(.link)
                            .font(.caption)
                            .disabled(ShortcutAction.actions(in: group).allSatisfy(settings.isDefaultShortcut))
                    }
                } footer: {
                    Text(footer(for: group))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onDisappear(perform: stopCapture)
    }

    private func footer(for group: ShortcutGroup) -> String {
        switch group {
        case .global: L10n.shortcutHelp + " " + L10n.shortcutNeedsModifier
        case .screenshot, .pin: L10n.shortcutFixedKeys
        }
    }

    @ViewBuilder
    private func row(for action: ShortcutAction) -> some View {
        LabeledContent(L10n.name(for: action)) {
            VStack(alignment: .trailing, spacing: 4) {
                Button { toggleCapture(action) } label: {
                    Text(capturing == action ? L10n.pressShortcut : settings.combo(for: action)?.displayString ?? L10n.shortcutNone)
                        .monospacedDigit()
                        .foregroundStyle(settings.combo(for: action) == nil && capturing != action ? .secondary : .primary)
                        .frame(minWidth: 110)
                }
                if let conflict, conflict.action == action {
                    HStack(spacing: 6) {
                        Text(L10n.shortcutConflict(L10n.name(for: conflict.other)))
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Button(L10n.replace) { resolve(conflict) }
                        Button(L10n.cancel) { self.conflict = nil }
                    }
                    .controlSize(.small)
                } else if let problem, problem.action == action {
                    Text(problem.text)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    // MARK: - Recording a shortcut

    private func toggleCapture(_ action: ShortcutAction) {
        let wasCapturing = capturing == action
        stopCapture()
        if !wasCapturing {
            startCapture(action)
        }
    }

    private func startCapture(_ action: ShortcutAction) {
        problem = nil
        conflict = nil
        capturing = action
        setCaptureActive(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event, for: action)
            return nil
        }
    }

    private func stopCapture() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        if capturing != nil {
            capturing = nil
            setCaptureActive(false)
        }
    }

    private func handle(_ event: NSEvent, for action: ShortcutAction) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let combo = KeyCombo(keyCode: event.keyCode, flags: flags)
        if combo == .escape {
            stopCapture()
            return
        }
        if combo == KeyCombo(keyCode: UInt32(kVK_Delete), modifiers: 0) {
            stopCapture()
            assign(nil, to: action)
            return
        }
        if action.group == .global {
            guard combo.isValidGlobalShortcut else {
                problem = (action, L10n.shortcutNeedsModifier)
                return
            }
        } else if combo.isReservedLocalKey {
            problem = (action, L10n.shortcutReserved)
            return
        }
        stopCapture()
        if let other = settings.conflict(for: combo, assigningTo: action) {
            conflict = Conflict(action: action, combo: combo, other: other)
        } else {
            assign(combo, to: action)
        }
    }

    private func assign(_ combo: KeyCombo?, to action: ShortcutAction) {
        problem = nil
        if action.group == .global {
            if !applyGlobal(action, combo) {
                problem = (action, L10n.shortcutTaken)
            }
        } else {
            settings.setCombo(combo, for: action)
        }
    }

    /// Takes the shortcut away from the action that had it and gives it to the new one.
    private func resolve(_ conflict: Conflict) {
        self.conflict = nil
        assign(nil, to: conflict.other)
        assign(conflict.combo, to: conflict.action)
    }

    private func restoreDefaults(_ group: ShortcutGroup) {
        stopCapture()
        problem = nil
        conflict = nil
        settings.resetShortcuts(in: group)
        if group == .global, let refused = reloadGlobal().first {
            problem = (refused, L10n.shortcutTaken)
        }
    }
}

/// What the buttons under "Diagnostics" do.
struct DiagnosticsActions {
    var reportProblem: () -> Void
    var exportPackage: () -> Void
    var openLogFolder: () -> Void
}

private struct AboutPane: View {
    var diagnostics: DiagnosticsActions
    var updates: UpdateController
    @State private var screenRecording = PermissionManager.hasScreenRecordingAccess
    @State private var screenRecordingLost = PermissionManager.screenRecordingAccessWasLost
    @State private var microphone = PermissionManager.microphoneStatus

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: "MoShot").font(.title2.weight(.semibold))
                        Text(L10n.version(version)).foregroundStyle(.secondary)
                        Text(L10n.aboutTagline).font(.caption).foregroundStyle(.secondary)
                    }
                }
                UpdateRow(updates: updates)
            }
            Section(L10n.permissions) {
                permissionRow(
                    L10n.screenRecordingPermission, granted: screenRecording,
                    action: screenRecordingLost ? L10n.renewPermission : L10n.openSystemSettings
                ) {
                    if PermissionManager.screenRecordingAccessWasLost {
                        Task { await PermissionManager.renewScreenRecordingAccess() }
                        return
                    }
                    if !PermissionManager.hasScreenRecordingAccess {
                        // An app is only listed in System Settings once it has asked.
                        PermissionManager.requestScreenRecordingAccess()
                    }
                    PermissionManager.openScreenRecordingSettings()
                }
                // System Settings does not list MoShot under Microphone until it has asked, so
                // the first step is the system's own prompt.
                permissionRow(
                    L10n.microphonePermission, granted: microphone == .authorized,
                    action: microphone == .notDetermined ? L10n.requestAccess : L10n.openSystemSettings,
                    open: microphoneAction
                )
            }
            Section {
                HStack {
                    Button(L10n.reportProblem, action: diagnostics.reportProblem)
                    Button(L10n.exportDiagnostics, action: diagnostics.exportPackage)
                    Spacer(minLength: 0)
                    Button(L10n.openLogFolder, action: diagnostics.openLogFolder)
                }
            } header: {
                Text(L10n.diagnostics)
            } footer: {
                Text(L10n.diagnosticsNote)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        // Back from System Settings: show what was decided there.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private func refresh() {
        screenRecording = PermissionManager.hasScreenRecordingAccess
        screenRecordingLost = PermissionManager.screenRecordingAccessWasLost
        microphone = PermissionManager.microphoneStatus
    }

    private func microphoneAction() {
        guard PermissionManager.microphoneStatus == .notDetermined else {
            PermissionManager.openMicrophoneSettings()
            return
        }
        Task {
            _ = await PermissionManager.requestMicrophoneAccess()
            refresh()
        }
    }

    private func permissionRow(_ title: String, granted: Bool, action: String, open: @escaping () -> Void) -> some View {
        LabeledContent(title) {
            HStack {
                Label(
                    granted ? L10n.granted : L10n.notGranted,
                    systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.circle"
                )
                .foregroundStyle(granted ? Color.green : Color.orange)
                Button(action, action: open)
            }
        }
    }
}
