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
    /// "" follows the system, otherwise a language code such as "en" or "zh-Hans". Applies after a restart.
    @Published var languageOverride: String {
        didSet {
            defaults.set(languageOverride, forKey: Key.language)
            if languageOverride.isEmpty {
                defaults.removeObject(forKey: "AppleLanguages")
            } else {
                defaults.set([languageOverride], forKey: "AppleLanguages")
            }
        }
    }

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
