import Foundation

enum SessionState: Equatable, Sendable {
    case idle
    case selecting
    case countdown
    case recording
    case finishing
}

enum SessionEvent: Equatable, Sendable {
    /// The global hotkey or the menu item: starts a selection when idle, stops when recording.
    case trigger
    case selectionConfirmed
    case cancel
    case countdownFinished
    case stop
    case durationLimitReached
    case diskSpaceLow
    case captureFailed
    case masterFinalized
}

enum SessionEffect: Equatable, Sendable {
    case presentSelection
    case dismissSelection
    case prepareCapture
    case startCountdown
    case cancelCountdown
    case abortCapture
    case beginRecording
    case finishRecording
    case presentResult
    case reportFailure
}

/// Pure transition table for a recording session. It owns no windows and no capture objects,
/// so every path can be unit-tested; `RecordingCoordinator` carries out the effects.
struct SessionStateMachine: Equatable, Sendable {
    private(set) var state: SessionState = .idle

    mutating func handle(_ event: SessionEvent) -> [SessionEffect] {
        switch (state, event) {
        case (.idle, .trigger):
            state = .selecting
            return [.presentSelection]

        case (.selecting, .trigger), (.selecting, .cancel):
            state = .idle
            return [.dismissSelection]

        case (.selecting, .selectionConfirmed):
            state = .countdown
            return [.dismissSelection, .prepareCapture, .startCountdown]

        case (.countdown, .trigger), (.countdown, .cancel):
            state = .idle
            return [.cancelCountdown, .abortCapture]

        case (.countdown, .countdownFinished):
            state = .recording
            return [.beginRecording]

        case (.countdown, .captureFailed):
            state = .idle
            return [.cancelCountdown, .abortCapture, .reportFailure]

        case (.recording, .trigger), (.recording, .stop), (.recording, .durationLimitReached), (.recording, .diskSpaceLow):
            state = .finishing
            return [.finishRecording]

        case (.recording, .captureFailed):
            state = .idle
            return [.abortCapture, .reportFailure]

        case (.finishing, .masterFinalized):
            state = .idle
            return [.presentResult]

        case (.finishing, .captureFailed):
            state = .idle
            return [.abortCapture, .reportFailure]

        default:
            return []
        }
    }
}
