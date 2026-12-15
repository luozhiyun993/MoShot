import AppKit
import Foundation
import Security
import SystemConfiguration

/// Takes what identifies the user out of text that is about to leave the Mac.
struct Redactor: Sendable {
    var home: String
    var user: String
    /// Names of this Mac, which often carry the owner's name.
    var hosts: [String]

    /// Read from the system's own settings. `Host.current()` and `ProcessInfo.hostName` would
    /// ask the network for the name, which can take many seconds and is nobody else's business.
    static var current: Redactor {
        var names: [String] = []
        if let name = SCDynamicStoreCopyComputerName(nil, nil) as String? {
            names.append(name)
        }
        if let name = SCDynamicStoreCopyLocalHostName(nil) as String? {
            names += [name, name + ".local"]
        }
        var buffer = [UInt8](repeating: 0, count: 256)
        let named = buffer.withUnsafeMutableBytes { gethostname($0.baseAddress, $0.count - 1) == 0 }
        if named {
            let host = String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
            names += [host, host.replacingOccurrences(of: ".local", with: "")]
        }
        return Redactor(home: NSHomeDirectory(), user: NSUserName(), hosts: names)
    }

    func redact(_ text: String) -> String {
        var result = text
        if home.count > 1 {
            result = result.replacingOccurrences(of: home, with: "~")
            // Crash reports are JSON, where every slash of a path is written "\\/".
            result = result.replacingOccurrences(of: home.replacingOccurrences(of: "/", with: "\\/"), with: "~")
        }
        // Whole words only: a Mac called "Mac" must not turn "Mac15,6" into something else.
        func replaceWord(_ word: String, with replacement: String) {
            result = result.replacingOccurrences(
                of: "(?<![A-Za-z0-9])\(NSRegularExpression.escapedPattern(for: word))(?![A-Za-z0-9])",
                with: replacement, options: .regularExpression
            )
        }
        // Longest first, so "bills-mac.local" does not leave ".local" behind.
        for host in Set(hosts).sorted(by: { $0.count > $1.count }) where host.count > 3 {
            replaceWord(host, with: "host")
        }
        // A short name such as "a" says little and would match all over the place.
        if user.count > 2 {
            result = result.replacingOccurrences(of: "/Users/\(user)", with: "~")
            replaceWord(user, with: "user")
        }
        // The crash reporter's per-device key.
        result = result.replacingOccurrences(
            of: "\"crashReporterKey\"\\s*:\\s*\"[^\"]*\"", with: "\"crashReporterKey\":\"removed\"",
            options: .regularExpression
        )
        return result
    }
}

/// Facts about the Mac, in a form that reads the same in every language.
enum SystemInfo {
    /// "macOS 15.2 (24C101)". The system's own description of its version is localised.
    static var osVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let patch = version.patchVersion == 0 ? "" : ".\(version.patchVersion)"
        return "macOS \(version.majorVersion).\(version.minorVersion)\(patch) (\(string("kern.osversion")))"
    }

    /// An Intel build running on Apple silicon.
    static var isTranslated: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("sysctl.proc_translated", &value, &size, nil, 0) == 0 && value == 1
    }

    static func string(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return "" }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
}

/// What a diagnostics package says about MoShot and the Mac it runs on.
struct DiagnosticsSummary: Sendable {
    var appVersion: String
    var signing: String
    var system: String
    var model: String
    var chip: String
    var memoryGB: Int
    var displays: [String]
    var languages: [String]
    var permissions: [(name: String, state: String)]
    var settings: [(name: String, value: String)]
    var crash: CrashSummary?

    /// One line for the "System" field of an issue.
    var systemLine: String {
        [system, model, chip].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    func text(now: Date = Date()) -> String {
        var lines = ["MoShot diagnostics", "Created: \(ISO8601DateFormatter().string(from: now))", ""]
        lines += ["MoShot: \(appVersion)", "Signing: \(signing)", "System: \(system)", "Model: \(model)", "Chip: \(chip)"]
        lines += ["Memory: \(memoryGB) GB", "Languages: \(languages.joined(separator: ", "))", ""]
        lines += ["Displays (\(displays.count)):"] + displays.map { "  " + $0 } + [""]
        lines += ["Permissions:"] + permissions.map { "  \($0.name): \($0.state)" } + [""]
        lines += ["Settings:"] + settings.map { "  \($0.name): \($0.value)" } + [""]
        if let crash {
            lines += ["Latest crash:"] + crash.text(maxFrames: 30).split(separator: "\n").map { "  " + $0 }
        } else {
            lines += ["Latest crash: none in the last 30 days"]
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension DiagnosticsSummary {
    @MainActor
    static func current(settings: AppSettings, crash: CrashSummary?) -> DiagnosticsSummary {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        #if DEBUG
        let configuration = "debug"
        #else
        let configuration = "release"
        #endif
        let main = NSScreen.main
        let displays = NSScreen.screens.map { screen in
            let frame = screen.frame
            return "\(Int(frame.width))x\(Int(frame.height)) pt at \(Int(frame.minX)),\(Int(frame.minY))"
                + " · \(screen.backingScaleFactor)x · \(screen.maximumFramesPerSecond) Hz" + (screen == main ? " · main" : "")
        }
        return DiagnosticsSummary(
            appVersion: "\(version) (\(build), \(configuration), \(architecture))",
            signing: signing,
            system: SystemInfo.osVersion,
            model: SystemInfo.string("hw.model"),
            chip: SystemInfo.string("machdep.cpu.brand_string"),
            memoryGB: Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded()),
            displays: displays,
            languages: Array(Locale.preferredLanguages.prefix(3)),
            permissions: [
                ("Screen Recording", PermissionManager.hasScreenRecordingAccess ? "allowed" : "not allowed"),
                ("Microphone", PermissionManager.microphoneStatusName),
                ("Launch at login", LaunchAtLogin.isEnabled ? "on" : "off"),
            ],
            settings: settings.diagnosticEntries,
            crash: crash
        )
    }

    private static var architecture: String {
        #if arch(arm64)
        "arm64"
        #else
        // An Intel build on Apple silicon runs translated, which matters for a crash.
        SystemInfo.isTranslated ? "x86_64 under Rosetta" : "x86_64"
        #endif
    }

    /// Whether this copy is ad-hoc signed. That decides if macOS keeps its permissions across updates.
    private static var signing: String {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var information: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let values = information as? [String: Any]
        else { return "unknown" }
        if let flags = values[kSecCodeInfoFlags as String] as? UInt32, flags & SecCodeSignatureFlags.adhoc.rawValue != 0 {
            return "ad-hoc"
        }
        return values[kSecCodeInfoTeamIdentifier as String] == nil ? "signed, no team" : "signed with a developer identity"
    }
}

extension AppSettings {
    /// The settings as text for a diagnostics package. Folders are only "default" or "custom":
    /// a path can name the user or their projects.
    var diagnosticEntries: [(name: String, value: String)] {
        func folder(_ path: String, _ standard: URL) -> String {
            path == standard.path ? "default" : "custom"
        }
        let shortcuts = ShortcutAction.actions(in: .global).map { action in
            "\(action): \(combo(for: action)?.displayString ?? "none")"
        }
        return [
            ("format", format.rawValue),
            ("gifPreset", gifPreset.rawValue),
            ("videoPreset", videoPreset.rawValue),
            ("sizeBudgetMB", "\(sizeBudgetMB)"),
            ("autoCopy", "\(autoCopy)"),
            ("autoSave", "\(autoSave)"),
            ("recordingsFolder", folder(saveDirectoryPath, FileLocations.defaultSaveDirectory)),
            ("countdownSeconds", "\(countdownSeconds)"),
            ("showCursor", "\(showCursor)"),
            ("gifMaxDuration", "\(gifMaxDuration)"),
            ("captureSystemAudio", "\(captureSystemAudio)"),
            ("captureMicrophone", "\(captureMicrophone)"),
            ("masterRetentionDays", "\(masterRetentionDays)"),
            ("cardAutoDismissSeconds", "\(cardAutoDismissSeconds)"),
            ("language", languageOverride.isEmpty ? "system" : languageOverride),
            ("screenshotsFolder", folder(screenshotDirectoryPath, FileLocations.defaultScreenshotDirectory)),
            ("screenshotFormat", screenshotFormat.rawValue),
            ("screenshotSaveAt1x", "\(screenshotSaveAt1x)"),
            ("showMagnifier", "\(showMagnifier)"),
            ("smartDetect", "\(smartDetect)"),
            ("enterCopiesAndSaves", "\(enterCopiesAndSaves)"),
            ("showCardAfterSave", "\(showCardAfterSave)"),
            ("pinShadow", "\(pinShadow)"),
            ("pinsInRecordings", "\(pinsInRecordings)"),
            ("textLanguage", textLanguage.rawValue),
            ("copyRecognizedText", "\(copyRecognizedText)"),
            ("mergeRecognizedLines", "\(mergeRecognizedLines)"),
            ("autoCheckUpdates", "\(autoCheckUpdates)"),
            ("globalShortcuts", shortcuts.joined(separator: ", ")),
        ]
    }
}

/// Builds the zip a user sends with a bug report: a summary, the log and the recent crash reports.
///
/// The package may be attached to a public issue, so everything in it goes through `Redactor`,
/// and nothing MoShot captured (recordings, screenshots, pins, recognised text) is ever added.
enum DiagnosticsPackage {
    static let reportAge: TimeInterval = 30 * 86_400
    static let reportLimit = 5
    /// A hang report can run to many megabytes; one that large is left out.
    static let maxReportBytes = 4_000_000

    static var directory: URL {
        FileLocations.applicationSupport.appendingPathComponent("Diagnostics", isDirectory: true)
    }

    /// The newest crash of the last 30 days, in short.
    static func latestCrash(in crashDirectory: URL = CrashReports.systemDirectory, now: Date = Date()) -> CrashSummary? {
        CrashReports.recent(in: crashDirectory, since: now.addingTimeInterval(-reportAge))
            .lazy.filter(\.isCrash)
            .compactMap { (try? String(contentsOf: $0.url, encoding: .utf8)).flatMap(CrashReports.summary(of:)) }
            .first
    }

    /// Writes the package folder into `directory` and returns it.
    @discardableResult
    static func stage(
        summary: String, logFiles: [URL], reports: [CrashReport], in directory: URL,
        redactor: Redactor = .current, now: Date = Date()
    ) throws -> URL {
        let manager = FileManager.default
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"

        let folder = directory.appendingPathComponent("MoShot-Diagnostics-" + formatter.string(from: now), isDirectory: true)
        try? manager.removeItem(at: folder)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        try redactor.redact(summary).write(to: folder.appendingPathComponent("summary.txt"), atomically: true, encoding: .utf8)

        func copy(_ source: URL, to destination: URL) {
            // Lossy on purpose: a damaged byte in a log must not cost the whole file.
            guard let data = try? Data(contentsOf: source), data.count <= maxReportBytes else { return }
            try? redactor.redact(String(decoding: data, as: UTF8.self))
                .write(to: destination, atomically: true, encoding: .utf8)
        }

        let logs = folder.appendingPathComponent("logs", isDirectory: true)
        try manager.createDirectory(at: logs, withIntermediateDirectories: true)
        for file in logFiles {
            copy(file, to: logs.appendingPathComponent(file.lastPathComponent))
        }

        let crashes = folder.appendingPathComponent("crashes", isDirectory: true)
        try manager.createDirectory(at: crashes, withIntermediateDirectories: true)
        for report in reports.prefix(reportLimit) {
            // The system puts the Mac's name into some of these file names.
            let name = "MoShot-\(formatter.string(from: report.date)).\(report.url.pathExtension)"
            copy(report.url, to: crashes.appendingPathComponent(name))
        }
        return folder
    }

    /// Zips a staged folder next to itself and removes the folder.
    static func zip(_ folder: URL) throws -> URL {
        let destination = folder.appendingPathExtension("zip")
        try? FileManager.default.removeItem(at: destination)
        var coordinationError: NSError?
        var copyError: Error?
        // Reading a folder "for uploading" hands back a zip of it.
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinationError) { archive in
            do {
                try FileManager.default.copyItem(at: archive, to: destination)
            } catch {
                copyError = error
            }
        }
        if let error = coordinationError ?? copyError {
            throw error
        }
        try? FileManager.default.removeItem(at: folder)
        return destination
    }

    /// Stages and zips in one go, with the real log and the system's crash reports.
    static func build(summary: String, in directory: URL = directory, now: Date = Date()) throws -> URL {
        let reports = CrashReports.recent(since: now.addingTimeInterval(-reportAge), limit: reportLimit)
        let folder = try stage(summary: summary, logFiles: Log.file.files, reports: reports, in: directory, now: now)
        return try zip(folder)
    }
}
