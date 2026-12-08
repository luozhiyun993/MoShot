import AppKit
import Foundation

/// A report the system wrote about MoShot: a crash, or a hang.
struct CrashReport: Equatable, Sendable {
    var url: URL
    var date: Date

    var name: String { url.lastPathComponent }
    /// Crashes are `.ips` files; hangs and other diagnostics come as `.hang`, `.spin` or `.diag`.
    var isCrash: Bool { url.pathExtension.lowercased() == "ips" }
}

/// The few lines of a crash report that say what happened, short enough to paste into an issue.
struct CrashSummary: Equatable, Sendable {
    var timestamp = ""
    var appVersion = ""
    var osVersion = ""
    /// "EXC_BREAKPOINT (SIGTRAP)"
    var exception = ""
    var termination = ""
    /// What the runtime said as it stopped, such as "Fatal error: Index out of range".
    var messages: [String] = []
    var crashedThread: Int?
    /// The top of the crashed thread, innermost call first.
    var frames: [String] = []

    /// - Parameter maxFrames: how much of the stack to show.
    func text(maxFrames: Int = 12) -> String {
        var lines: [String] = []
        if !timestamp.isEmpty { lines.append("Time: \(timestamp)") }
        if !appVersion.isEmpty { lines.append("MoShot: \(appVersion)") }
        if !osVersion.isEmpty { lines.append("System: \(osVersion)") }
        if !exception.isEmpty { lines.append("Exception: \(exception)") }
        if !termination.isEmpty { lines.append("Termination: \(termination)") }
        lines.append(contentsOf: messages.map { "Message: \($0)" })
        if !frames.isEmpty {
            lines.append(crashedThread.map { "Crashed thread \($0):" } ?? "Crashed thread:")
            lines.append(contentsOf: frames.prefix(maxFrames))
            if frames.count > maxFrames {
                lines.append("… \(frames.count - maxFrames) more")
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// Finds and reads the reports the system keeps in `~/Library/Logs/DiagnosticReports`.
///
/// MoShot installs no crash handler of its own: the system's report already has every thread,
/// and a handler that goes wrong can stop that report from being written.
enum CrashReports {
    static let processName = "MoShot"

    static var systemDirectory: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/DiagnosticReports", isDirectory: true)
    }

    /// MoShot's reports in `directory` written at or after `since`, newest first.
    static func recent(in directory: URL = systemDirectory, since: Date, limit: Int = .max) -> [CrashReport] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]
        )) ?? []
        let reports = files.compactMap { url -> CrashReport? in
            let name = url.lastPathComponent
            guard name.hasPrefix(processName + "-") || name.hasPrefix(processName + "_"),
                  ["ips", "hang", "spin", "diag"].contains(url.pathExtension.lowercased()),
                  let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  date >= since
            else { return nil }
            return CrashReport(url: url, date: date)
        }
        return Array(reports.sorted { $0.date > $1.date }.prefix(limit))
    }

    /// The crash to tell the user about after a run that did not end properly: the newest one
    /// written since that run started, unless it was already shown.
    static func crashToNotice(among reports: [CrashReport], since runStart: Date, lastNoticed: String?) -> CrashReport? {
        // File times and the clock that stamped the run can differ by a moment.
        let newest = reports.filter { $0.isCrash && $0.date >= runStart.addingTimeInterval(-1) }.max { $0.date < $1.date }
        return newest?.name == lastNoticed ? nil : newest
    }

    /// Reads a crash report: one line of JSON about the report, then the report itself as JSON.
    static func summary(of text: String) -> CrashSummary? {
        guard let split = text.firstIndex(of: "\n"),
              let header = object(String(text[..<split])),
              let body = object(String(text[split...])),
              body["exception"] != nil || body["threads"] != nil
        else { return nil }

        var summary = CrashSummary()
        summary.timestamp = header["timestamp"] as? String ?? body["captureTime"] as? String ?? ""
        let version = header["app_version"] as? String ?? ""
        let build = header["build_version"] as? String ?? ""
        summary.appVersion = build.isEmpty ? version : "\(version) (\(build))"
        summary.osVersion = header["os_version"] as? String ?? ""

        if let exception = body["exception"] as? [String: Any] {
            var parts = [exception["type"] as? String ?? ""]
            if let signal = exception["signal"] as? String { parts.append("(\(signal))") }
            if let subtype = exception["subtype"] as? String { parts.append(subtype) }
            summary.exception = parts.filter { !$0.isEmpty }.joined(separator: " ")
        }
        if let termination = body["termination"] as? [String: Any] {
            let namespace = termination["namespace"] as? String ?? ""
            let indicator = termination["indicator"] as? String ?? ""
            summary.termination = [namespace, indicator].filter { !$0.isEmpty }.joined(separator: ": ")
        }
        if let information = body["asi"] as? [String: Any] {
            summary.messages = information.keys.sorted().flatMap { information[$0] as? [String] ?? [] }
        }

        let images = (body["usedImages"] as? [[String: Any]] ?? []).map { $0["name"] as? String ?? "?" }
        let threads = body["threads"] as? [[String: Any]] ?? []
        let index = body["faultingThread"] as? Int ?? threads.firstIndex { $0["triggered"] as? Bool == true }
        summary.crashedThread = index
        if let index, threads.indices.contains(index) {
            let frames = threads[index]["frames"] as? [[String: Any]] ?? []
            summary.frames = frames.enumerated().map { number, frame in
                let image = (frame["imageIndex"] as? Int).flatMap { images.indices.contains($0) ? images[$0] : nil } ?? "?"
                // The offset into the image is what a dSYM turns back into a line of code.
                let offset = "+0x" + String(frame["imageOffset"] as? Int ?? 0, radix: 16)
                let symbol = frame["symbol"] as? String ?? ""
                return "\(number)  \(image) \(offset)  \(symbol)".trimmingCharacters(in: .whitespaces)
            }
        }
        return summary
    }

    private static func object(_ json: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
    }
}

/// A file that exists while MoShot runs. Finding it at launch means the run before never ended
/// properly: it crashed, was force-quit, or the Mac lost power.
struct RunMarker {
    var url: URL

    private struct Record: Codable {
        var pid: Int32
        var started: Date
    }

    static var standard: RunMarker {
        RunMarker(url: FileLocations.applicationSupport.appendingPathComponent("running.json"))
    }

    /// Marks this process as running.
    /// - Parameter isRunning: whether a process with that identifier is another MoShot, still alive.
    /// - Returns: when the previous run started, if it did not end properly.
    func begin(
        pid: Int32 = ProcessInfo.processInfo.processIdentifier, now: Date = Date(),
        isRunning: (Int32) -> Bool = RunMarker.isMoShot
    ) -> Date? {
        var unfinished: Date?
        if let data = try? Data(contentsOf: url), let record = try? JSONDecoder().decode(Record.self, from: data),
           record.pid != pid, !isRunning(record.pid) {
            // A copy that is still running is handing over to this one, as after granting a permission.
            unfinished = record.started
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(Record(pid: pid, started: now)).write(to: url, options: .atomic)
        return unfinished
    }

    /// Call when MoShot quits normally. Leaves the marker alone if a newer copy has taken it over.
    func end(pid: Int32 = ProcessInfo.processInfo.processIdentifier) {
        guard let data = try? Data(contentsOf: url), let record = try? JSONDecoder().decode(Record.self, from: data),
              record.pid == pid
        else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func isMoShot(_ pid: Int32) -> Bool {
        guard let application = NSRunningApplication(processIdentifier: pid), !application.isTerminated else { return false }
        return isMoShot(bundleIdentifier: application.bundleIdentifier)
    }

    /// Release and development builds have different identifiers but share this marker.
    static func isMoShot(bundleIdentifier: String?) -> Bool {
        let release = "io.github.luozhiyun993.moshot"
        return bundleIdentifier == release || bundleIdentifier == release + ".debug"
    }
}
