import AppKit
import AVFoundation
import CoreGraphics
import ServiceManagement

@MainActor
enum PermissionManager {
    private static let hadScreenRecordingAccessKey = "hadScreenRecordingAccess"
    /// Who had signed the copy that last had the permission. Not there before 0.3.5.
    private static let screenRecordingHolderKey = "screenRecordingAccessSigner"
    private static var didResetScreenRecordingEntry = false

    static var hasScreenRecordingAccess: Bool {
        let granted = CGPreflightScreenCaptureAccess()
        // Remembered so that losing the permission later can be told apart from never having had it.
        if granted {
            let defaults = UserDefaults.standard
            if !defaults.bool(forKey: hadScreenRecordingAccessKey) {
                defaults.set(true, forKey: hadScreenRecordingAccessKey)
            }
            if defaults.string(forKey: screenRecordingHolderKey) != CodeSigner.running.rawValue {
                defaults.set(CodeSigner.running.rawValue, forKey: screenRecordingHolderKey)
            }
        }
        return granted
    }

    /// MoShot had the permission once and no longer has it. This is what an update of an ad-hoc signed
    /// copy does, the one to the first release with a certificate included: macOS ties the permission
    /// to one build, while System Settings keeps showing the old switch turned on, so turning it on
    /// again changes nothing.
    static var screenRecordingAccessWasLost: Bool {
        let defaults = UserDefaults.standard
        return !hasScreenRecordingAccess && accessWasLost(
            hadAccess: defaults.bool(forKey: hadScreenRecordingAccessKey),
            holder: defaults.string(forKey: screenRecordingHolderKey).flatMap(CodeSigner.init), running: .running
        )
    }

    /// Whether a permission that is gone was lost to a change of signature. A release that takes
    /// over from a release keeps it, so there it is gone because someone switched it off, and the
    /// ordinary way to turn it on is the right one.
    /// - Parameter holder: who had signed the copy that last had the permission, if that is known.
    nonisolated static func accessWasLost(hadAccess: Bool, holder: CodeSigner?, running: CodeSigner) -> Bool {
        hadAccess && !(running == .release && holder == .release)
    }

    /// Clears MoShot's entry in the Screen Recording list, asks again and opens System Settings, so
    /// that the system records the build that is running now.
    ///
    /// Only the first call in a process clears the entry. A permission granted after that is only
    /// seen by a new process, and a second reset would throw it away.
    static func renewScreenRecordingAccess() async {
        if !didResetScreenRecordingEntry {
            didResetScreenRecordingEntry = true
            let cleared = await resetScreenRecordingEntry()
            Log.info(.system, "screen recording entry \(cleared ? "cleared" : "could not be cleared"); asking again")
        }
        requestScreenRecordingAccess()
        openScreenRecordingSettings()
    }

    private static func resetScreenRecordingEntry() async -> Bool {
        guard let identifier = Bundle.main.bundleIdentifier else { return false }
        return await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", "ScreenCapture", identifier]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                return false
            }
            process.waitUntilExit()
            return process.terminationStatus == 0
        }.value
    }

    /// Shows the system prompt the first time and adds MoShot to the list in System Settings.
    @discardableResult
    static func requestScreenRecordingAccess() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    static var microphoneStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    /// The microphone permission in a word, for the log.
    static var microphoneStatusName: String {
        switch microphoneStatus {
        case .authorized: "allowed"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "not asked"
        @unknown default: "unknown"
        }
    }

    /// What to do when the recording options come up with the microphone switch as it is.
    enum MicrophoneCheck: Equatable {
        case nothing
        /// The switch is on and macOS was never asked, or forgot the answer: ask now.
        case ask
        /// The switch is on and the permission is refused: the switch cannot stay on.
        case turnOff
    }

    nonisolated static func microphoneCheck(wanted: Bool, status: AVAuthorizationStatus) -> MicrophoneCheck {
        guard wanted else { return .nothing }
        switch status {
        case .authorized: return .nothing
        case .notDetermined: return .ask
        default: return .turnOff
        }
    }

    static func requestMicrophoneAccess() async -> Bool {
        switch microphoneStatus {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .audio)
        default: false
        }
    }

    static func openScreenRecordingSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    static func openMicrophoneSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    private static func open(_ string: String) {
        if let url = URL(string: string) {
            NSWorkspace.shared.open(url)
        }
    }

    /// Screen Recording permission only takes effect in a fresh process.
    static func relaunch(arguments: [String] = []) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = arguments
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }
}

@MainActor
enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// - Returns: the state after the change, which may differ from `enabled` if the system refused.
    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            Log.error(.system, "launch at login could not be turned \(enabled ? "on" : "off"): \(error.localizedDescription)")
        }
        return isEnabled
    }
}
