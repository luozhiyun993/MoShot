import Carbon.HIToolbox
import Foundation

/// Where a shortcut is active.
enum ShortcutGroup: String, CaseIterable, Sendable {
    /// Works in every app; must include ⌘ or ⌃.
    case global
    /// Works only while the screenshot overlay is up; may be a single key.
    case screenshot
    /// Works only while a pinned image has the keyboard.
    case pin
}

/// Every action whose key the user can change in Settings → Shortcuts.
enum ShortcutAction: String, CaseIterable, Sendable, Identifiable {
    case record, screenshot, recognizeText, pinClipboard, togglePins

    case toolPointer, toolRectangle, toolEllipse, toolArrow, toolLine, toolPen, toolHighlighter
    case toolMosaic, toolText, toolNumber, toolEraser
    case undo, redo, copy, save, saveAs, pin, scrollCapture, recognizeSelection, copyColor

    case pinCopy, pinSave, pinClose, pinResetZoom

    var id: String { rawValue }

    var group: ShortcutGroup {
        switch self {
        case .record, .screenshot, .recognizeText, .pinClipboard, .togglePins: .global
        case .pinCopy, .pinSave, .pinClose, .pinResetZoom: .pin
        default: .screenshot
        }
    }

    var defaultCombo: KeyCombo? {
        let command = cmdKey, shift = shiftKey, control = controlKey
        return switch self {
        case .record: .defaultRecord
        case .screenshot: Self.key(kVK_ANSI_S, command | control)
        case .recognizeText: Self.key(kVK_ANSI_O, command | control)
        case .pinClipboard: Self.key(kVK_ANSI_V, command | control)
        case .togglePins: nil
        case .toolPointer: Self.key(kVK_ANSI_V)
        case .toolRectangle: Self.key(kVK_ANSI_R)
        case .toolEllipse: Self.key(kVK_ANSI_O)
        case .toolArrow: Self.key(kVK_ANSI_A)
        case .toolLine: Self.key(kVK_ANSI_L)
        case .toolPen: Self.key(kVK_ANSI_P)
        case .toolHighlighter: Self.key(kVK_ANSI_H)
        case .toolMosaic: Self.key(kVK_ANSI_M)
        case .toolText: Self.key(kVK_ANSI_T)
        case .toolNumber: Self.key(kVK_ANSI_N)
        case .toolEraser: Self.key(kVK_ANSI_E)
        case .undo: Self.key(kVK_ANSI_Z, command)
        case .redo: Self.key(kVK_ANSI_Z, command | shift)
        case .copy: Self.key(kVK_ANSI_C, command)
        case .save: Self.key(kVK_ANSI_S, command)
        case .saveAs: Self.key(kVK_ANSI_S, command | shift)
        case .pin: Self.key(kVK_ANSI_P, command)
        case .scrollCapture: Self.key(kVK_ANSI_S)
        case .recognizeSelection: Self.key(kVK_ANSI_X)
        case .copyColor: Self.key(kVK_ANSI_C)
        case .pinCopy: Self.key(kVK_ANSI_C, command)
        case .pinSave: Self.key(kVK_ANSI_S, command)
        case .pinClose: Self.key(kVK_ANSI_W, command)
        case .pinResetZoom: Self.key(kVK_ANSI_0)
        }
    }

    static func actions(in group: ShortcutGroup) -> [ShortcutAction] {
        allCases.filter { $0.group == group }
    }

    private static func key(_ code: Int, _ modifiers: Int = 0) -> KeyCombo {
        KeyCombo(keyCode: UInt32(code), modifiers: UInt32(modifiers))
    }
}

extension KeyCombo {
    /// Keys that always keep their meaning in the overlay and on pins, so the user can
    /// always leave, confirm and nudge.
    var isReservedLocalKey: Bool {
        guard modifiers & UInt32(cmdKey | controlKey | optionKey) == 0 else { return false }
        let reserved = [
            kVK_Escape, kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space, kVK_Tab, kVK_Delete, kVK_ForwardDelete,
            kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
        ]
        return reserved.contains(Int(keyCode))
    }
}

/// The user's changes to the default shortcuts. Actions that are not listed use their default.
struct ShortcutMap: Equatable, Codable, Sendable {
    /// A missing `keyCode` means the user removed the shortcut.
    private struct Entry: Equatable, Codable, Sendable {
        var keyCode: UInt32?
        var modifiers: UInt32
    }

    private var overrides: [String: Entry] = [:]

    init() {}

    func combo(for action: ShortcutAction) -> KeyCombo? {
        guard let entry = overrides[action.rawValue] else { return action.defaultCombo }
        return entry.keyCode.map { KeyCombo(keyCode: $0, modifiers: entry.modifiers) }
    }

    /// The user removed the shortcut and has not set another.
    func isCleared(_ action: ShortcutAction) -> Bool {
        overrides[action.rawValue].map { $0.keyCode == nil } ?? false
    }

    func isDefault(_ action: ShortcutAction) -> Bool {
        combo(for: action) == action.defaultCombo
    }

    /// `nil` removes the shortcut.
    mutating func set(_ combo: KeyCombo?, for action: ShortcutAction) {
        if combo == action.defaultCombo {
            overrides[action.rawValue] = nil
        } else {
            overrides[action.rawValue] = Entry(keyCode: combo?.keyCode, modifiers: combo?.modifiers ?? 0)
        }
    }

    mutating func reset(_ group: ShortcutGroup) {
        for action in ShortcutAction.actions(in: group) {
            overrides[action.rawValue] = nil
        }
    }

    func action(matching combo: KeyCombo, in group: ShortcutGroup) -> ShortcutAction? {
        ShortcutAction.actions(in: group).first { self.combo(for: $0) == combo }
    }

    /// Another action in the same group that already uses `combo`.
    func conflict(for combo: KeyCombo, assigningTo action: ShortcutAction) -> ShortcutAction? {
        ShortcutAction.actions(in: action.group).first { $0 != action && self.combo(for: $0) == combo }
    }
}
