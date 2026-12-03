import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    /// Applies a new shortcut; returns `false` when the system refuses it.
    var applyHotkey: (KeyCombo) -> Bool
    /// Suspends the global shortcut while a new one is being typed.
    var setHotkeyCaptureActive: (Bool) -> Void

    /// Which tab is showing: 0 General, 1 Recording, 2 Output, 3 Shortcuts, 4 About.
    @State var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            GeneralPane(settings: settings)
                .tabItem { Label(L10n.tabGeneral, systemImage: "gearshape") }
                .tag(0)
            RecordingPane(settings: settings)
                .tabItem { Label(L10n.tabRecording, systemImage: "record.circle") }
                .tag(1)
            OutputPane(settings: settings)
                .tabItem { Label(L10n.tabOutput, systemImage: "square.and.arrow.up") }
                .tag(2)
            ShortcutsPane(settings: settings, applyHotkey: applyHotkey, setCaptureActive: setHotkeyCaptureActive)
                .tabItem { Label(L10n.tabShortcuts, systemImage: "keyboard") }
                .tag(3)
            AboutPane()
                .tabItem { Label(L10n.tabAbout, systemImage: "info.circle") }
                .tag(4)
        }
        .frame(width: 520, height: 420)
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

            LabeledContent(L10n.saveLocation) {
                HStack {
                    Text(displayPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Button(L10n.choose, action: chooseFolder)
                }
            }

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
                Text(L10n.restartNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var displayPath: String {
        (settings.saveDirectoryPath as NSString).abbreviatingWithTildeInPath
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = settings.saveDirectory
        if panel.runModal() == .OK, let url = panel.url {
            settings.saveDirectoryPath = url.path
        }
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

private struct ShortcutsPane: View {
    @ObservedObject var settings: AppSettings
    var applyHotkey: (KeyCombo) -> Bool
    var setCaptureActive: (Bool) -> Void

    @State private var isCapturing = false
    @State private var message: String?
    @State private var monitor: Any?

    var body: some View {
        Form {
            Section {
                LabeledContent(L10n.shortcutRecord) {
                    HStack {
                        Button(action: toggleCapture) {
                            Text(isCapturing ? L10n.pressShortcut : settings.hotkey.displayString)
                                .frame(minWidth: 110)
                        }
                        Button(L10n.resetShortcut) {
                            stopCapture()
                            apply(.defaultRecord)
                        }
                        .disabled(settings.hotkey == .defaultRecord)
                    }
                }
            } footer: {
                if let message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .onDisappear(perform: stopCapture)
    }

    private func toggleCapture() {
        if isCapturing {
            stopCapture()
        } else {
            startCapture()
        }
    }

    private func startCapture() {
        message = nil
        isCapturing = true
        setCaptureActive(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {  // Esc leaves the shortcut as it was
                stopCapture()
                return nil
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let combo = KeyCombo(keyCode: event.keyCode, flags: flags)
            guard combo.isValidGlobalShortcut else {
                message = L10n.shortcutNeedsModifier
                return nil
            }
            stopCapture()
            apply(combo)
            return nil
        }
    }

    private func stopCapture() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        if isCapturing {
            isCapturing = false
            setCaptureActive(false)
        }
    }

    private func apply(_ combo: KeyCombo) {
        message = applyHotkey(combo) ? nil : L10n.shortcutTaken
    }
}

private struct AboutPane: View {
    @State private var screenRecording = PermissionManager.hasScreenRecordingAccess
    @State private var microphone = PermissionManager.microphoneStatus == .authorized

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
            }
            Section(L10n.permissions) {
                permissionRow(L10n.screenRecordingPermission, granted: screenRecording) {
                    PermissionManager.openScreenRecordingSettings()
                }
                permissionRow(L10n.microphonePermission, granted: microphone) {
                    PermissionManager.openMicrophoneSettings()
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            screenRecording = PermissionManager.hasScreenRecordingAccess
            microphone = PermissionManager.microphoneStatus == .authorized
        }
    }

    private func permissionRow(_ title: String, granted: Bool, open: @escaping () -> Void) -> some View {
        LabeledContent(title) {
            HStack {
                Label(
                    granted ? L10n.granted : L10n.notGranted,
                    systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.circle"
                )
                .foregroundStyle(granted ? Color.green : Color.orange)
                Button(L10n.openSystemSettings, action: open)
            }
        }
    }
}
