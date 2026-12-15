import Combine
import Foundation

/// User preferences, persisted to `UserDefaults` as they change.
@MainActor
final class AppSettings: ObservableObject {
    private enum Key {
        static let format = "format"
        static let gifPreset = "gifPreset"
        static let videoPreset = "videoPreset"
        static let sizeBudgetMB = "sizeBudgetMB"
        static let autoCopy = "autoCopy"
        static let autoSave = "autoSave"
        static let saveDirectory = "saveDirectory"
        static let countdown = "countdownSeconds"
        static let showCursor = "showCursor"
        static let gifMaxDuration = "gifMaxDuration"
        static let systemAudio = "captureSystemAudio"
        static let microphone = "captureMicrophone"
        static let hotkeyCode = "hotkeyKeyCode"
        static let hotkeyModifiers = "hotkeyModifiers"
        static let retentionDays = "masterRetentionDays"
        static let cardDismiss = "cardAutoDismissSeconds"
        static let language = "languageOverride"
        static let shortcuts = "shortcuts"
        static let toolOptions = "toolOptions"
        static let screenshotDirectory = "screenshotDirectory"
        static let screenshotFormat = "screenshotFormat"
        static let screenshotAt1x = "screenshotSaveAt1x"
        static let magnifier = "showMagnifier"
        static let smartDetect = "smartDetect"
        static let enterSaves = "enterCopiesAndSaves"
        static let cardAfterSave = "showCardAfterSave"
        static let pinShadow = "pinShadow"
        static let pinsInRecordings = "pinsInRecordings"
        static let textLanguage = "textLanguage"
        static let copyRecognizedText = "copyRecognizedText"
        static let mergeRecognizedLines = "mergeRecognizedLines"
        static let autoCheckUpdates = "autoCheckUpdates"
    }

    static let countdownChoices = [0, 3, 5]
    static let gifDurationChoices = [15, 30, 60, 120]
    static let budgetChoices: [Double] = [0, 2, 5, 10, 20]
    static let retentionChoices = [1, 7, 30]
    static let cardDismissChoices = [0, 6, 15, 30]

    private let defaults: UserDefaults

    /// The format of the next recording; remembers the last choice.
    @Published var format: OutputFormat { didSet { defaults.set(format.rawValue, forKey: Key.format) } }
    @Published var gifPreset: GIFPreset { didSet { defaults.set(gifPreset.rawValue, forKey: Key.gifPreset) } }
    @Published var videoPreset: VideoPreset { didSet { defaults.set(videoPreset.rawValue, forKey: Key.videoPreset) } }
    /// GIF size budget in megabytes; 0 means no limit.
    @Published var sizeBudgetMB: Double { didSet { defaults.set(sizeBudgetMB, forKey: Key.sizeBudgetMB) } }
    @Published var autoCopy: Bool { didSet { defaults.set(autoCopy, forKey: Key.autoCopy) } }
    @Published var autoSave: Bool { didSet { defaults.set(autoSave, forKey: Key.autoSave) } }
    @Published var saveDirectoryPath: String { didSet { defaults.set(saveDirectoryPath, forKey: Key.saveDirectory) } }
    @Published var countdownSeconds: Int { didSet { defaults.set(countdownSeconds, forKey: Key.countdown) } }
    @Published var showCursor: Bool { didSet { defaults.set(showCursor, forKey: Key.showCursor) } }
    @Published var gifMaxDuration: Int { didSet { defaults.set(gifMaxDuration, forKey: Key.gifMaxDuration) } }
    @Published var captureSystemAudio: Bool { didSet { defaults.set(captureSystemAudio, forKey: Key.systemAudio) } }
    @Published var captureMicrophone: Bool { didSet { defaults.set(captureMicrophone, forKey: Key.microphone) } }
    @Published var hotkey: KeyCombo {
        didSet {
            defaults.set(Int(hotkey.keyCode), forKey: Key.hotkeyCode)
            defaults.set(Int(hotkey.modifiers), forKey: Key.hotkeyModifiers)
        }
    }
    @Published var masterRetentionDays: Int { didSet { defaults.set(masterRetentionDays, forKey: Key.retentionDays) } }
    /// Seconds before the result card slides away on its own; 0 keeps it until closed.
    @Published var cardAutoDismissSeconds: Int { didSet { defaults.set(cardAutoDismissSeconds, forKey: Key.cardDismiss) } }
    /// "" follows the system, otherwise a language code such as "en" or "zh-Hans". MoShot's own
    /// strings change at once; `AppleLanguages` makes the system's parts follow at the next launch.
    @Published var languageOverride: String {
        didSet {
            defaults.set(languageOverride, forKey: Key.language)
            if languageOverride.isEmpty {
                defaults.removeObject(forKey: "AppleLanguages")
            } else {
                defaults.set([languageOverride], forKey: "AppleLanguages")
            }
            // With the override gone, this reads the system-wide list.
            L10n.setLanguage(
                languageOverride, systemLanguages: defaults.stringArray(forKey: "AppleLanguages") ?? Locale.preferredLanguages
            )
        }
    }

    // Screenshots and pins
    /// The user's changes to the default shortcuts. Read them through `combo(for:)`.
    @Published var shortcuts: ShortcutMap { didSet { store(shortcuts, forKey: Key.shortcuts) } }
    /// Colour, width and variant of each annotation tool, as the user last left them.
    @Published var toolOptions: ToolOptions { didSet { store(toolOptions, forKey: Key.toolOptions) } }
    @Published var screenshotDirectoryPath: String {
        didSet { defaults.set(screenshotDirectoryPath, forKey: Key.screenshotDirectory) }
    }
    @Published var screenshotFormat: ScreenshotFormat {
        didSet { defaults.set(screenshotFormat.rawValue, forKey: Key.screenshotFormat) }
    }
    /// Save at one pixel per point even on a Retina screen.
    @Published var screenshotSaveAt1x: Bool { didSet { defaults.set(screenshotSaveAt1x, forKey: Key.screenshotAt1x) } }
    @Published var showMagnifier: Bool { didSet { defaults.set(showMagnifier, forKey: Key.magnifier) } }
    /// Snap the selection box to the window under the pointer before the user drags.
    @Published var smartDetect: Bool { didSet { defaults.set(smartDetect, forKey: Key.smartDetect) } }
    /// Return and double-click save a file as well as copying.
    @Published var enterCopiesAndSaves: Bool { didSet { defaults.set(enterCopiesAndSaves, forKey: Key.enterSaves) } }
    @Published var showCardAfterSave: Bool { didSet { defaults.set(showCardAfterSave, forKey: Key.cardAfterSave) } }
    @Published var pinShadow: Bool { didSet { defaults.set(pinShadow, forKey: Key.pinShadow) } }
    @Published var pinsInRecordings: Bool { didSet { defaults.set(pinsInRecordings, forKey: Key.pinsInRecordings) } }

    // Text recognition
    @Published var textLanguage: TextLanguage { didSet { defaults.set(textLanguage.rawValue, forKey: Key.textLanguage) } }
    /// Put the text on the clipboard as soon as it is recognised, without showing the result panel.
    @Published var copyRecognizedText: Bool { didSet { defaults.set(copyRecognizedText, forKey: Key.copyRecognizedText) } }
    /// The result panel's "merge lines" switch, as the user last left it.
    @Published var mergeRecognizedLines: Bool {
        didSet { defaults.set(mergeRecognizedLines, forKey: Key.mergeRecognizedLines) }
    }

    /// Ask GitHub once a day whether there is a new version. Off unless the user turns it on:
    /// without it MoShot goes online only when "Check for Updates" is clicked.
    @Published var autoCheckUpdates: Bool { didSet { defaults.set(autoCheckUpdates, forKey: Key.autoCheckUpdates) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        format = defaults.string(forKey: Key.format).flatMap(OutputFormat.init) ?? .gif
        gifPreset = defaults.string(forKey: Key.gifPreset).flatMap(GIFPreset.init) ?? .standard
        videoPreset = defaults.string(forKey: Key.videoPreset).flatMap(VideoPreset.init) ?? .standard
        sizeBudgetMB = defaults.object(forKey: Key.sizeBudgetMB) as? Double ?? 5
        autoCopy = defaults.object(forKey: Key.autoCopy) as? Bool ?? false
        autoSave = defaults.object(forKey: Key.autoSave) as? Bool ?? true
        saveDirectoryPath = defaults.string(forKey: Key.saveDirectory) ?? FileLocations.defaultSaveDirectory.path
        countdownSeconds = defaults.object(forKey: Key.countdown) as? Int ?? 3
        showCursor = defaults.object(forKey: Key.showCursor) as? Bool ?? true
        gifMaxDuration = defaults.object(forKey: Key.gifMaxDuration) as? Int ?? 60
        captureSystemAudio = defaults.object(forKey: Key.systemAudio) as? Bool ?? false
        captureMicrophone = defaults.object(forKey: Key.microphone) as? Bool ?? false
        if let code = defaults.object(forKey: Key.hotkeyCode) as? Int,
           let modifiers = defaults.object(forKey: Key.hotkeyModifiers) as? Int {
            hotkey = KeyCombo(keyCode: UInt32(code), modifiers: UInt32(modifiers))
        } else {
            hotkey = .defaultRecord
        }
        masterRetentionDays = defaults.object(forKey: Key.retentionDays) as? Int ?? 7
        cardAutoDismissSeconds = defaults.object(forKey: Key.cardDismiss) as? Int ?? 0
        languageOverride = defaults.string(forKey: Key.language) ?? ""
        shortcuts = Self.load(ShortcutMap.self, from: defaults, forKey: Key.shortcuts) ?? ShortcutMap()
        toolOptions = Self.load(ToolOptions.self, from: defaults, forKey: Key.toolOptions) ?? ToolOptions()
        screenshotDirectoryPath = defaults.string(forKey: Key.screenshotDirectory)
            ?? FileLocations.defaultScreenshotDirectory.path
        screenshotFormat = defaults.string(forKey: Key.screenshotFormat).flatMap(ScreenshotFormat.init) ?? .png
        screenshotSaveAt1x = defaults.object(forKey: Key.screenshotAt1x) as? Bool ?? false
        showMagnifier = defaults.object(forKey: Key.magnifier) as? Bool ?? true
        smartDetect = defaults.object(forKey: Key.smartDetect) as? Bool ?? true
        enterCopiesAndSaves = defaults.object(forKey: Key.enterSaves) as? Bool ?? false
        showCardAfterSave = defaults.object(forKey: Key.cardAfterSave) as? Bool ?? true
        pinShadow = defaults.object(forKey: Key.pinShadow) as? Bool ?? true
        pinsInRecordings = defaults.object(forKey: Key.pinsInRecordings) as? Bool ?? true
        textLanguage = defaults.string(forKey: Key.textLanguage).flatMap(TextLanguage.init) ?? .simplifiedChinese
        copyRecognizedText = defaults.object(forKey: Key.copyRecognizedText) as? Bool ?? false
        mergeRecognizedLines = defaults.object(forKey: Key.mergeRecognizedLines) as? Bool ?? false
        autoCheckUpdates = defaults.object(forKey: Key.autoCheckUpdates) as? Bool ?? false
    }

    private func store<Value: Encodable>(_ value: Value, forKey key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func load<Value: Decodable>(_ type: Value.Type, from defaults: UserDefaults, forKey key: String) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    var screenshotDirectory: URL {
        URL(fileURLWithPath: screenshotDirectoryPath, isDirectory: true)
    }

    // MARK: - Shortcuts

    /// The key for `action`, or `nil` when the user removed it.
    func combo(for action: ShortcutAction) -> KeyCombo? {
        // The recording shortcut predates the others and keeps its own storage in `hotkey`.
        if action == .record {
            return shortcuts.isCleared(.record) ? nil : hotkey
        }
        return shortcuts.combo(for: action)
    }

    func setCombo(_ combo: KeyCombo?, for action: ShortcutAction) {
        guard action == .record else {
            shortcuts.set(combo, for: action)
            return
        }
        if let combo {
            hotkey = combo
            shortcuts.set(action.defaultCombo, for: .record)
        } else {
            shortcuts.set(nil, for: .record)
        }
    }

    func isDefaultShortcut(_ action: ShortcutAction) -> Bool {
        combo(for: action) == action.defaultCombo
    }

    /// Another action in the same group that already uses `combo`.
    func conflict(for combo: KeyCombo, assigningTo action: ShortcutAction) -> ShortcutAction? {
        ShortcutAction.actions(in: action.group).first { $0 != action && self.combo(for: $0) == combo }
    }

    func action(matching combo: KeyCombo, in group: ShortcutGroup) -> ShortcutAction? {
        ShortcutAction.actions(in: group).first { self.combo(for: $0) == combo }
    }

    func resetShortcuts(in group: ShortcutGroup) {
        shortcuts.reset(group)
        if group == .global {
            hotkey = .defaultRecord
        }
    }

    var saveDirectory: URL {
        URL(fileURLWithPath: saveDirectoryPath, isDirectory: true)
    }

    var sizeBudgetBytes: Int64 {
        Int64(sizeBudgetMB * 1_000_000)
    }

    /// Cycles the countdown through its choices; used by the selection toolbar.
    func cycleCountdown() {
        let choices = Self.countdownChoices
        let index = choices.firstIndex(of: countdownSeconds) ?? 0
        countdownSeconds = choices[(index + 1) % choices.count]
    }
}
