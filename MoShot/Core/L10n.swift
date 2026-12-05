import Foundation

/// Every user-facing string in one place. The English text is the key; translations live in
/// `Resources/Localizable.xcstrings`. Adding a string here means adding it there too.
enum L10n {
    // Menu
    static let recordRegion = tr("Record Region")
    static let recordFullScreen = tr("Record Full Screen")
    static let stopRecording = tr("Stop Recording")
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

    // Menu (screenshots and pins)
    static let takeScreenshot = tr("Take Screenshot")
    static let pinsMenu = tr("Pins")
    static let pinClipboard = tr("Pin Clipboard Image")
    static let hideAllPins = tr("Hide All Pins")
    static let showAllPins = tr("Show All Pins")
    static let restoreClosedPin = tr("Restore Last Closed Pin")
    static let closeAllPins = tr("Close All Pins")
    static let openRecordingsFolder = tr("Open Recordings Folder")
    static let openScreenshotsFolder = tr("Open Screenshots Folder")

    // Screenshot overlay
    static let screenshotHint = tr("Click to take the highlighted area · Drag to select · Scroll to change level · Return to copy")
    static let targetScreen = tr("Screen")
    static let pinnedImage = tr("Pinned image")
    static let toolShape = tr("Shape")
    static let toolArrow = tr("Arrow")
    static let toolPen = tr("Pen")
    static let toolHighlighter = tr("Highlighter")
    static let toolMosaic = tr("Mosaic")
    static let toolText = tr("Text")
    static let toolNumber = tr("Number")
    static let toolEraser = tr("Eraser")
    static let toolPointer = tr("Move and resize")
    static let undo = tr("Undo")
    static let redo = tr("Redo")
    static let pinToScreen = tr("Pin to Screen")
    static let save = tr("Save")
    static let color = tr("Color")
    static let lineWidth = tr("Line width")
    static let rectangle = tr("Rectangle")
    static let ellipse = tr("Ellipse")
    static let line = tr("Line")
    static let outline = tr("Outline")
    static let filled = tr("Filled")
    static let mosaicBrush = tr("Brush over")
    static let mosaicArea = tr("Cover an area")
    static let pixelate = tr("Pixelate")
    static let blur = tr("Blur")
    static let strength = tr("Strength")
    static let textSize = tr("Size")
    static let textBackground = tr("Text background")
    static let copyColor = tr("Copy the color under the pointer")

    // Screenshot results
    static let copiedToast = tr("Copied")
    static let copiedAndSaved = tr("Copied and saved")
    static let screenshotSaved = tr("Screenshot saved")
    static let screenshotFailed = tr("Screenshot failed")
    static let copyFailed = tr("Could not copy the image")
    static let noImageOnClipboard = tr("No image on the clipboard")

    // Pins
    static let copyImage = tr("Copy Image")
    static let zoom = tr("Zoom")
    static let opacity = tr("Opacity")
    static let showShadow = tr("Show Shadow")
    static let resetZoom = tr("Reset zoom to 100%")

    // Settings (screenshots)
    static let tabScreenshot = tr("Screenshot")
    static let recordingsLocation = tr("Recordings folder")
    static let screenshotsLocation = tr("Screenshots folder")
    static let imageFormat = tr("Image format")
    static let retinaScale = tr("On Retina displays, save at")
    static let scaleNative = tr("2x (every pixel)")
    static let scaleHalf = tr("1x (smaller file)")
    static let showMagnifier = tr("Show the magnifier while selecting")
    static let smartDetect = tr("Highlight the window under the pointer")
    static let enterAction = tr("Return and double-click")
    static let enterCopies = tr("Copy")
    static let enterCopiesAndSaves = tr("Copy and save")
    static let showCardAfterSave = tr("Show the result card after saving")
    static let pinShadow = tr("Pins have a shadow")
    static let pinsInRecordings = tr("Pins appear in recordings")

    // Settings (shortcuts)
    static let shortcutsGlobal = tr("Everywhere")
    static let shortcutsScreenshot = tr("While taking a screenshot")
    static let shortcutsPin = tr("On a selected pin")
    static let togglePins = tr("Show or hide all pins")
    static let shortcutNone = tr("None")
    static let restoreDefaults = tr("Restore Defaults")
    static let replace = tr("Replace")
    static let shortcutReserved = tr("That key always keeps its own meaning here.")
    static let shortcutHelp = tr("Click a shortcut and press the new keys. ⌫ removes it, Esc leaves it as it was.")
    static let shortcutFixedKeys = tr("Esc, Return, Space, Tab, Delete and the arrow keys cannot be changed.")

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

    static func shortcutConflict(_ value: String) -> String {
        String(format: tr("Already used by “%@”."), value)
    }

    static func name(for action: ShortcutAction) -> String {
        switch action {
        case .record: shortcutRecord
        case .screenshot: takeScreenshot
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
        Bundle.main.localizedString(forKey: key, value: key, table: nil)
    }
}
