import AppKit
import AVFoundation
import CoreGraphics
import ServiceManagement

@MainActor
enum PermissionManager {
    private static let hadScreenRecordingAccessKey = "hadScreenRecordingAccess"
    private static var didResetScreenRecordingEntry = false

    static var hasScreenRecordingAccess: Bool {
        let granted = CGPreflightScreenCaptureAccess()
        // Remembered so that losing the permission later can be told apart from never having had it.
        if granted, !UserDefaults.standard.bool(forKey: hadScreenRecordingAccessKey) {
            UserDefaults.standard.set(true, forKey: hadScreenRecordingAccessKey)
        }
        return granted
    }

    /// MoShot had the permission once and no longer has it. With an ad-hoc signature this is what an
    /// update does: macOS ties the permission to one build, while System Settings keeps showing the
    /// old switch turned on, so turning it on again changes nothing.
    static var screenRecordingAccessWasLost: Bool {
        !hasScreenRecordingAccess && UserDefaults.standard.bool(forKey: hadScreenRecordingAccessKey)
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
