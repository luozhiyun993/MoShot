import AppKit
import Carbon.HIToolbox

/// Global shortcuts through Carbon hot keys, which need no accessibility permission.
@MainActor
final class HotkeyManager {
    enum Identifier: UInt32 {
        case record = 1
        case cancelCountdown = 2
        case screenshot = 3
        case pinClipboard = 4
        case togglePins = 5
        case recognizeText = 6
        /// Return and Esc while a scrolling screenshot is being taken.
        case scrollFinish = 7
        case scrollCancel = 8
    }

    static let shared = HotkeyManager()

    private static let signature: OSType = 0x4D6F_5368  // "MoSh"

    private var handlers: [UInt32: () -> Void] = [:]
    private var references: [UInt32: EventHotKeyRef] = [:]
    private var handlerInstalled = false

    private init() {}

    /// - Returns: `false` when the system refuses the shortcut, usually because another app holds it.
    @discardableResult
    func register(_ identifier: Identifier, combo: KeyCombo, handler: @escaping () -> Void) -> Bool {
        unregister(identifier)
        installHandlerIfNeeded()

        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            combo.keyCode,
            combo.modifiers,
            EventHotKeyID(signature: Self.signature, id: identifier.rawValue),
            GetApplicationEventTarget(),
            0,
            &reference
        )
        guard status == noErr, let reference else { return false }
        references[identifier.rawValue] = reference
        handlers[identifier.rawValue] = handler
        return true
    }

    func unregister(_ identifier: Identifier) {
        if let reference = references.removeValue(forKey: identifier.rawValue) {
            UnregisterEventHotKey(reference)
        }
        handlers[identifier.rawValue] = nil
    }

    fileprivate func fire(_ id: UInt32) {
        handlers[id]?()
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ in
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }
                let id = hotKeyID.id
                // Carbon delivers hot key events on the main thread.
                MainActor.assumeIsolated {
                    HotkeyManager.shared.fire(id)
                }
                return noErr
            },
            1,
            &eventType,
            nil,
            nil
        )
    }
}
