import Foundation

/// Every user-facing string in one place. The English text is the key; translations live in
/// `Resources/Localizable.xcstrings`. Adding a string here means adding it there too.
enum L10n {
    // Menu
    static let recordRegion = tr("Record Region")
    static let recordFullScreen = tr("Record Full Screen")
    static let stopRecording = tr("Stop Recording")
    static let openSaveFolder = tr("Open Save Folder")
    static let settingsMenu = tr("Settings…")
    static let quit = tr("Quit MoShot")

    // Selection
    static let selectionHint = tr("Drag to select · Click a window · Space for full screen")
    static let selectionKeys = tr("Return to start · Esc to cancel · Space for full screen · G / V to switch format")
    static let video = tr("Video")
    static let cursor = tr("Cursor")
    static let countdown = tr("Countdown")
    static let off = tr("Off")
    static let systemAudio = tr("System Audio")
    static let microphone = tr("Microphone")
    static let startRecording = tr("Start Recording")
    static let cancel = tr("Cancel")
    static let selectionTooSmall = tr("Selection is too small")
    static let microphoneDenied = tr("Microphone access is off. Turn it on in System Settings.")

    // Recording HUD
    static let stop = tr("Stop")
    static let escToCancel = tr("Esc to cancel")

    // Result card
    static let generatingGIF = tr("Generating GIF…")
    static let generatingVideo = tr("Generating video…")
    static let readyToShare = tr("Ready — copy it or drag it away")
    static let copied = tr("Copied — press ⌘V to paste")
    static let overBudget = tr("Large file — consider MP4")
    static let exportFailed = tr("Export failed")
    static let copy = tr("Copy")
    static let saveAs = tr("Save As…")
    static let showInFinder = tr("Show in Finder")
    static let close = tr("Close")
    static let dragHint = tr("Drag the preview into a chat")

    // Settings
    static let settingsTitle = tr("MoShot Settings")
    static let tabGeneral = tr("General")
    static let tabRecording = tr("Recording")
    static let tabOutput = tr("Output")
    static let tabShortcuts = tr("Shortcuts")
    static let tabAbout = tr("About")
    static let launchAtLogin = tr("Launch at login")
    static let saveLocation = tr("Save location")
    static let choose = tr("Choose…")
    static let keepMasters = tr("Keep original recordings for")
    static let cardDismiss = tr("Hide the result card")
    static let never = tr("Never")
    static let language = tr("Language")
    static let followSystem = tr("System")
    static let restartNote = tr("Takes effect after restarting MoShot.")
    static let showCursor = tr("Show cursor")
    static let gifLengthLimit = tr("GIF length limit")
    static let recordSystemAudio = tr("Record system audio (video only)")
    static let recordMicrophone = tr("Record microphone (video only)")
    static let defaultFormat = tr("Default format")
    static let gifQuality = tr("GIF quality")
    static let videoQuality = tr("Video quality")
    static let presetSmall = tr("Small")
    static let presetStandard = tr("Standard")
    static let presetHigh = tr("High")
    static let gifBudget = tr("GIF size budget")
    static let noLimit = tr("No limit")
    static let budgetNote = tr("A GIF over the budget is re-encoded one step smaller.")
    static let autoCopy = tr("Copy to clipboard when finished")
    static let autoCopyNote = tr("Only a reference to the file is copied, never its contents.")
    static let autoSave = tr("Save to the folder when finished")
    static let shortcutRecord = tr("Start / stop recording")
    static let pressShortcut = tr("Press shortcut…")
    static let shortcutNeedsModifier = tr("The shortcut must include ⌘ or ⌃.")
    static let shortcutTaken = tr("That shortcut is in use by another app.")
    static let resetShortcut = tr("Reset")
    static let screenRecordingPermission = tr("Screen Recording")
    static let microphonePermission = tr("Microphone")
    static let granted = tr("Allowed")
    static let notGranted = tr("Not allowed")
    static let openSystemSettings = tr("Open System Settings")
    static let permissions = tr("Permissions")
    static let aboutTagline = tr("Select a region, record it, drop it into a chat.")

    // Permission guide
    static let permissionTitle = tr("MoShot needs Screen Recording permission")
    static let permissionBody = tr("MoShot records only the region you select, and everything stays on this Mac.")
    static let permissionSteps = tr("1. Open System Settings → Privacy & Security → Screen & System Audio Recording\n2. Turn on MoShot\n3. Restart MoShot")
    static let restartMoShot = tr("Restart MoShot")
    static let later = tr("Later")

    // Alerts
    static let recordingFailed = tr("Recording failed")
    static let lowDiskTitle = tr("Not enough disk space")
    static let lowDiskBody = tr("MoShot needs at least 500 MB of free space to record.")
    static let ok = tr("OK")

    // Formats with arguments
    static func seconds(_ value: Int) -> String {
        String(format: tr("%lld s"), value)
    }

    static func days(_ value: Int) -> String {
        String(format: tr("%lld days"), value)
    }

    static func megabytes(_ value: Int) -> String {
        String(format: tr("%lld MB"), value)
    }

    static func afterSeconds(_ value: Int) -> String {
        String(format: tr("After %lld s"), value)
    }

    static func version(_ value: String) -> String {
        String(format: tr("Version %@"), value)
    }

    private static func tr(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: key, table: nil)
    }
}
