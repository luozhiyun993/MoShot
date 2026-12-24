import Foundation
import os

/// Every user-facing string in one place. The English text is the key; translations live in
/// `Resources/Localizable.xcstrings`. Adding a string here means adding it there too.
///
/// Strings are looked up each time they are asked for, so a change of language in Settings
/// shows in whatever is drawn next.
enum L10n {
    /// Posted on the main thread after the language was changed in Settings.
    static let languageChanged = Notification.Name("io.github.luozhiyun993.moshot.language-changed")

    /// Where strings come from: the app's own choice at launch, a single language after a change.
    private static let source = OSAllocatedUnfairLock<Bundle>(uncheckedState: .main)

    /// Switches every string to another language without a restart.
    /// - Parameters:
    ///   - code: "en", "zh-Hans", or "" to follow the system.
    ///   - systemLanguages: the user's languages in order of preference, for following the system.
    @MainActor
    static func setLanguage(_ code: String, systemLanguages: [String]) {
        let available = Bundle.main.localizations.filter { $0 != "Base" }
        let name = code.isEmpty
            ? Bundle.preferredLocalizations(from: available, forPreferences: systemLanguages).first
            : code
        let bundle = name
            .flatMap { Bundle.main.path(forResource: $0, ofType: "lproj") }
            .flatMap { Bundle(path: $0) } ?? .main
        source.withLockUnchecked { $0 = bundle }
        NotificationCenter.default.post(name: languageChanged, object: nil)
    }

    // Menu
    static var recordRegion: String { tr("Record Region") }
    static var recordFullScreen: String { tr("Record Full Screen") }
    static var stopRecording: String { tr("Stop Recording") }
    static var settingsMenu: String { tr("Settings…") }
    static var quit: String { tr("Quit MoShot") }

    // Selection
    static var selectionHint: String { tr("Drag to select · Click a window · Space for full screen") }
    static var selectionKeys: String { tr("Return to start · Esc to cancel · Space for full screen · G / V to switch format") }
    static var video: String { tr("Video") }
    static var cursor: String { tr("Cursor") }
    static var countdown: String { tr("Countdown") }
    static var off: String { tr("Off") }
    static var systemAudio: String { tr("System Audio") }
    static var microphone: String { tr("Microphone") }
    static var startRecording: String { tr("Start Recording") }
    static var cancel: String { tr("Cancel") }
    static var selectionTooSmall: String { tr("Selection is too small") }
    static var microphoneDenied: String { tr("Microphone access is off. Turn it on in System Settings.") }

    // Recording HUD
    static var stop: String { tr("Stop") }
    static var escToCancel: String { tr("Esc to cancel") }

    // Result card
    static var generatingGIF: String { tr("Generating GIF…") }
    static var generatingVideo: String { tr("Generating video…") }
    static var readyToShare: String { tr("Ready — copy it or drag it away") }
    static var copied: String { tr("Copied — press ⌘V to paste") }
    static var stoppedForSpace: String { tr("Stopped because less than 500 MB of disk space is left. What was recorded is kept.") }
    static var stoppedAtGIFLimit: String { tr("Stopped at the length limit for GIFs. Switch to MP4 to record for longer.") }
    static var originalKept: String { tr("The original recording is still there. Click the folder to find it.") }
    static var showOriginalInFinder: String { tr("Show Original Recording in Finder") }
    static var overBudget: String { tr("Large file — consider MP4") }
    static var exportFailed: String { tr("Export failed") }
    static var encoderStalled: String { tr("The system’s video encoder stopped responding. Choose GIF, or switch back to MP4 to try again.") }
    static var copy: String { tr("Copy") }
    static var saveAs: String { tr("Save As…") }
    static var showInFinder: String { tr("Show in Finder") }
    static var close: String { tr("Close") }
    static var dragHint: String { tr("Drag the preview into a chat") }

    // Settings
    static var settingsTitle: String { tr("MoShot Settings") }
    static var tabGeneral: String { tr("General") }
    static var tabRecording: String { tr("Recording") }
    static var tabOutput: String { tr("Output") }
    static var tabShortcuts: String { tr("Shortcuts") }
    static var tabAbout: String { tr("About") }
    static var launchAtLogin: String { tr("Launch at login") }
    static var choose: String { tr("Choose…") }
    static var keepMasters: String { tr("Keep original recordings for") }
    static var cardDismiss: String { tr("Hide the result card") }
    static var never: String { tr("Never") }
    static var language: String { tr("Language") }
    static var followSystem: String { tr("System") }
    static var languageNote: String { tr("System dialogs such as the save panel switch after MoShot restarts.") }
    static var showCursor: String { tr("Show cursor") }
    static var gifLengthLimit: String { tr("GIF length limit") }
    static var recordSystemAudio: String { tr("Record system audio (video only)") }
    static var recordMicrophone: String { tr("Record microphone (video only)") }
    static var defaultFormat: String { tr("Default format") }
    static var gifQuality: String { tr("GIF quality") }
    static var videoQuality: String { tr("Video quality") }
    static var presetSmall: String { tr("Small") }
    static var presetStandard: String { tr("Standard") }
    static var presetHigh: String { tr("High") }
    static var gifBudget: String { tr("GIF size budget") }
    static var noLimit: String { tr("No limit") }
    static var budgetNote: String { tr("A GIF over the budget is re-encoded one step smaller.") }
    static var autoCopy: String { tr("Copy to clipboard when finished") }
    static var autoCopyNote: String { tr("Only a reference to the file is copied, never its contents.") }
    static var autoSave: String { tr("Save to the folder when finished") }
    static var shortcutRecord: String { tr("Start / stop recording") }
    static var pressShortcut: String { tr("Press shortcut…") }
    static var shortcutNeedsModifier: String { tr("The shortcut must include ⌘ or ⌃.") }
    static var shortcutTaken: String { tr("That shortcut is in use by another app.") }
    static var screenRecordingPermission: String { tr("Screen Recording") }
    static var microphonePermission: String { tr("Microphone") }
    static var granted: String { tr("Allowed") }
    static var notGranted: String { tr("Not allowed") }
    static var openSystemSettings: String { tr("Open System Settings") }
    static var requestAccess: String { tr("Request Access") }
    static var permissions: String { tr("Permissions") }
    static var aboutTagline: String { tr("Select a region, record it, drop it into a chat.") }

    // Permission guide
    static var permissionTitle: String { tr("MoShot needs Screen Recording permission") }
    static var permissionBody: String { tr("MoShot records only the region you select, and everything stays on this Mac.") }
    static var permissionSteps: String { tr("1. Open System Settings → Privacy & Security → Screen & System Audio Recording\n2. Turn on MoShot\n3. Restart MoShot") }
    static var permissionLostTitle: String { tr("MoShot needs Screen Recording permission again") }
    static var permissionLostBodyLastTime: String { tr("The permission belongs to an earlier version of MoShot with a different signature. It no longer works, even though the switch in System Settings stays on, and turning the switch off and on again does not help. Renew it once; from this version on, updates keep it.") }
    static var permissionLostBody: String { tr("macOS ties the permission to one build of MoShot. After an update it stops working, even though the switch in System Settings stays on, and turning the switch off and on again does not help.") }
    static var permissionLostSteps: String { tr("1. Click Renew Permission: MoShot clears its old entry and asks again\n2. Allow MoShot in the prompt or in System Settings\n3. Restart MoShot") }
    static var permissionStuckHint: String { tr("Already turned on but still asked?") }
    static var renewPermission: String { tr("Renew Permission") }
    static var restartMoShot: String { tr("Restart MoShot") }
    static var later: String { tr("Later") }

    // Updates
    static var checkForUpdates: String { tr("Check for Updates") }
    static var checkingForUpdates: String { tr("Checking…") }
    static var upToDate: String { tr("MoShot is up to date") }
    static var update: String { tr("Update") }
    static var whatsNew: String { tr("What’s New") }
    static var installingUpdate: String { tr("Installing…") }
    static var openDownloadPage: String { tr("Open Download Page") }
    static var autoCheckUpdates: String { tr("Check for updates automatically") }
    static var autoCheckUpdatesNote: String { tr("When this is on, MoShot asks GitHub once a day whether there is a new version. The request carries MoShot’s version number and nothing about you or this Mac. When it is off, MoShot goes online only when you click Check for Updates.") }
    static var updateConfirmBody: String { tr("MoShot downloads the new version, replaces itself and restarts; pinned pictures are closed by the restart.") }
    static var updateConfirmBodyRenewing: String { tr("MoShot downloads the new version, replaces itself and restarts; pinned pictures are closed by the restart. After an update macOS asks for the Screen Recording permission again: the next time you record or take a screenshot, click Renew Permission in the window that appears.") }
    static var updateAndRestart: String { tr("Update and Restart") }
    static var updateBusy: String { tr("Finish the recording or screenshot and close the result card first, then update.") }
    static var updateBlockedOwnSignature: String { tr("This copy is signed with your own certificate, and replacing it would change the signature. Download or build the new version yourself.") }
    static var updateBlockedTranslocated: String { tr("Move MoShot into the Applications folder and open it from there, or download the new version.") }
    static var updateBlockedFolder: String { tr("MoShot cannot change the folder it is in. Download the new version and replace it yourself.") }
    static var updateBlockedNoArchive: String { tr("This release has no package MoShot can check. Download it from the release page.") }
    static var updateRateLimited: String { tr("GitHub is limiting requests from this network. Try again later.") }
    static var updateUnexpectedAnswer: String { tr("GitHub answered with something MoShot does not understand.") }
    static var updateChecksumMismatch: String { tr("The download does not match the checksum GitHub published, so it was deleted.") }

    static func recordingNotWritten(_ reason: String) -> String {
        String(format: tr("Could not write the recording: %@"), reason)
    }

    static func updateAvailable(_ version: String) -> String {
        String(format: tr("Version %@ is available"), version)
    }

    static func downloadingUpdate(_ percent: Int) -> String {
        String(format: tr("Downloading… %lld%%"), percent)
    }

    static func updateMenuItem(_ version: String) -> String {
        String(format: tr("Update to %@…"), version)
    }

    static func updateConfirmTitle(_ version: String) -> String {
        String(format: tr("Update MoShot to %@?"), version)
    }

    static func updateOffline(_ reason: String) -> String {
        String(format: tr("Could not reach GitHub: %@"), reason)
    }

    static func updateWrongSigner(_ version: String) -> String {
        String(format: tr("The MoShot %@ package is not signed with MoShot’s certificate, so it was not installed. Do not download and open it yourself either; see first whether the release page explains it."), version)
    }

    static func updateInvalidPackage(_ version: String) -> String {
        String(format: tr("The downloaded package is not a valid MoShot %@."), version)
    }

    static func updateCannotReplace(_ reason: String) -> String {
        String(format: tr("Could not replace MoShot: %@"), reason)
    }

    static func updateStranded(_ path: String) -> String {
        String(format: tr("The update failed, and MoShot could not be put back where it was. The previous copy is kept in %@"), path)
    }

    static func updateCannotLaunch(_ reason: String) -> String {
        String(format: tr("The new version did not start (%@). The previous version was put back."), reason)
    }

    // Alerts
    static var recordingFailed: String { tr("Recording failed") }
    static var recordingStalled: String { tr("The system’s video encoder stopped responding, so the recording could not be saved.") }
    static var lowDiskTitle: String { tr("Not enough disk space") }
    static var lowDiskBody: String { tr("MoShot needs at least 500 MB of free space to record.") }
    static var ok: String { tr("OK") }

    // Menu (screenshots and pins)
    static var takeScreenshot: String { tr("Take Screenshot") }
    static var pinsMenu: String { tr("Pins") }
    static var pinClipboard: String { tr("Pin Clipboard Image") }
    static var hideAllPins: String { tr("Hide All Pins") }
    static var showAllPins: String { tr("Show All Pins") }
    static var restoreClosedPin: String { tr("Restore Last Closed Pin") }
    static var closeAllPins: String { tr("Close All Pins") }
    static var openRecordingsFolder: String { tr("Open Recordings Folder") }
    static var openScreenshotsFolder: String { tr("Open Screenshots Folder") }

    // Screenshot overlay
    static var screenshotHint: String { tr("Click to take the highlighted area · Drag to select · Scroll to change level · Return to copy") }
    static var targetScreen: String { tr("Screen") }
    static var pinnedImage: String { tr("Pinned image") }
    static var toolShape: String { tr("Shape") }
    static var toolArrow: String { tr("Arrow") }
    static var toolPen: String { tr("Pen") }
    static var toolHighlighter: String { tr("Highlighter") }
    static var toolMosaic: String { tr("Mosaic") }
    static var toolText: String { tr("Text") }
    static var toolNumber: String { tr("Number") }
    static var toolEraser: String { tr("Eraser") }
    static var toolPointer: String { tr("Move and resize") }
    static var undo: String { tr("Undo") }
    static var redo: String { tr("Redo") }
    static var pinToScreen: String { tr("Pin to Screen") }
    static var save: String { tr("Save") }
    static var color: String { tr("Color") }
    static var lineWidth: String { tr("Line width") }
    static var rectangle: String { tr("Rectangle") }
    static var ellipse: String { tr("Ellipse") }
    static var line: String { tr("Line") }
    static var outline: String { tr("Outline") }
    static var filled: String { tr("Filled") }
    static var mosaicBrush: String { tr("Brush over") }
    static var mosaicArea: String { tr("Cover an area") }
    static var pixelate: String { tr("Pixelate") }
    static var blur: String { tr("Blur") }
    static var strength: String { tr("Strength") }
    static var textSize: String { tr("Size") }
    static var textBackground: String { tr("Text background") }
    static var copyColor: String { tr("Copy the color under the pointer") }

    // Screenshot results
    static var copiedToast: String { tr("Copied") }
    static var copiedAndSaved: String { tr("Copied and saved") }
    static var screenshotSaved: String { tr("Screenshot saved") }
    static var screenshotFailed: String { tr("Screenshot failed") }
    static var copyFailed: String { tr("Could not copy the image") }
    static var noImageOnClipboard: String { tr("No image on the clipboard") }

    // Pins
    static var copyImage: String { tr("Copy Image") }
    static var zoom: String { tr("Zoom") }
    static var opacity: String { tr("Opacity") }
    static var showShadow: String { tr("Show Shadow") }
    static var resetZoom: String { tr("Reset zoom to 100%") }

    // Settings (screenshots)
    static var tabScreenshot: String { tr("Screenshot") }
    static var recordingsLocation: String { tr("Recordings folder") }
    static var screenshotsLocation: String { tr("Screenshots folder") }
    static var imageFormat: String { tr("Image format") }
    static var retinaScale: String { tr("On Retina displays, save at") }
    static var scaleNative: String { tr("2x (every pixel)") }
    static var scaleHalf: String { tr("1x (smaller file)") }
    static var showMagnifier: String { tr("Show the magnifier while selecting") }
    static var smartDetect: String { tr("Highlight the window under the pointer") }
    static var enterAction: String { tr("Return and double-click") }
    static var enterCopies: String { tr("Copy") }
    static var enterCopiesAndSaves: String { tr("Copy and save") }
    static var showCardAfterSave: String { tr("Show the result card after saving") }
    static var pinShadow: String { tr("Pins have a shadow") }
    static var pinsInRecordings: String { tr("Pins appear in recordings") }

    // Settings (shortcuts)
    static var shortcutsGlobal: String { tr("Everywhere") }
    static var shortcutsScreenshot: String { tr("While taking a screenshot") }
    static var shortcutsPin: String { tr("On a selected pin") }
    static var togglePins: String { tr("Show or hide all pins") }
    static var shortcutNone: String { tr("None") }
    static var restoreDefaults: String { tr("Restore Defaults") }
    static var replace: String { tr("Replace") }
    static var shortcutReserved: String { tr("That key always keeps its own meaning here.") }
    static var shortcutHelp: String { tr("Click a shortcut and press the new keys. ⌫ removes it, Esc leaves it as it was.") }
    static var shortcutFixedKeys: String { tr("Esc, Return, Space, Tab, Delete and the arrow keys cannot be changed.") }

    // Text recognition
    static var recognizeText: String { tr("Recognize Text") }
    static var recognizeSelection: String { tr("Recognize text in the selection") }
    static var textRecognitionHint: String { tr("Drag over the text to recognize · Click a window · Esc to cancel") }
    static var noTextFound: String { tr("No text found") }
    static var textRecognitionFailed: String { tr("Text recognition failed") }
    static var mergeLines: String { tr("Merge lines") }
    static var textLanguage: String { tr("Text recognition language") }
    static var languageSimplifiedChinese: String { tr("Simplified Chinese + English") }
    static var languageTraditionalChinese: String { tr("Traditional Chinese + English") }
    static var languageJapanese: String { tr("Japanese + English") }
    static var languageKorean: String { tr("Korean + English") }
    static var languageEnglish: String { tr("English only") }
    static var copyRecognizedText: String { tr("Copy recognized text right away, without the result panel") }

    // Scrolling screenshot
    static var scrollCapture: String { tr("Scrolling Screenshot") }
    static var scrollHint: String { tr("Scroll down inside the frame") }
    static var scrollTooFast: String { tr("Scrolling too fast — scroll back a little") }
    static var scrollFull: String { tr("Maximum length reached") }

    // Diagnostics
    static var diagnostics: String { tr("Diagnostics") }
    static var reportProblem: String { tr("Report a Problem…") }
    static var exportDiagnostics: String { tr("Export Diagnostics…") }
    static var openLogFolder: String { tr("Open Log Folder") }
    static var diagnosticsNote: String { tr("The diagnostics package holds MoShot's log, its recent crash reports, and this Mac's model, macOS version, display layout and MoShot settings. It has no screen content, recognized text or window titles, and it only leaves this Mac when you send it yourself.") }
    static var diagnosticsExported: String { tr("Diagnostics package exported") }
    static var diagnosticsFailed: String { tr("Could not create the diagnostics package") }
    static var crashNoticeTitle: String { tr("MoShot quit unexpectedly last time") }
    static var crashNoticeBody: String { tr("Report it with the diagnostics package attached, so it can be fixed.") }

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

    static func copiedColor(_ value: String) -> String {
        String(format: tr("Copied %@"), value)
    }

    static func saveFailed(_ value: String) -> String {
        String(format: tr("Could not save: %@"), value)
    }

    static func textResultTitle(_ count: Int) -> String {
        String(format: tr("Recognized text · %lld characters"), count)
    }

    static func copiedCharacters(_ count: Int) -> String {
        String(format: tr("Copied %lld characters"), count)
    }

    static func name(for language: TextLanguage) -> String {
        switch language {
        case .simplifiedChinese: languageSimplifiedChinese
        case .traditionalChinese: languageTraditionalChinese
        case .japanese: languageJapanese
        case .korean: languageKorean
        case .english: languageEnglish
        }
    }

    static func shortcutConflict(_ value: String) -> String {
        String(format: tr("Already used by “%@”."), value)
    }

    static func name(for action: ShortcutAction) -> String {
        switch action {
        case .record: shortcutRecord
        case .screenshot: takeScreenshot
        case .recognizeText: recognizeText
        case .pinClipboard: pinClipboard
        case .togglePins: togglePins
        case .toolPointer: toolPointer
        case .toolRectangle: rectangle
        case .toolEllipse: ellipse
        case .toolArrow: toolArrow
        case .toolLine: line
        case .toolPen: toolPen
        case .toolHighlighter: toolHighlighter
        case .toolMosaic: toolMosaic
        case .toolText: toolText
        case .toolNumber: toolNumber
        case .toolEraser: toolEraser
        case .undo: undo
        case .redo: redo
        case .copy: copy
        case .save: save
        case .saveAs: saveAs
        case .pin: pinToScreen
        case .scrollCapture: scrollCapture
        case .recognizeSelection: recognizeSelection
        case .copyColor: copyColor
        case .pinCopy: copyImage
        case .pinSave: saveAs
        case .pinClose: close
        case .pinResetZoom: resetZoom
        }
    }

    static func name(for group: ShortcutGroup) -> String {
        switch group {
        case .global: shortcutsGlobal
        case .screenshot: shortcutsScreenshot
        case .pin: shortcutsPin
        }
    }

    private static func tr(_ key: String) -> String {
        source.withLockUnchecked { $0 }.localizedString(forKey: key, value: key, table: nil)
    }
}
