import Foundation
import os

/// A log file that starts over when it is full, keeping a few older files beside it:
/// `moshot.log` is the current one, `moshot.1.log` the one before, and so on.
///
/// Lines are written straight to the file, one `write` each, so the last line before a crash
/// is on disk.
final class LogFile: @unchecked Sendable {
    let directory: URL
    private let maxBytes: Int
    private let fileCount: Int
    private let lock = NSLock()
    private var handle: FileHandle?
    private var size = 0
    private let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSZ"
        return formatter
    }()

    /// - Parameters:
    ///   - maxBytes: the size at which the current file is set aside.
    ///   - fileCount: how many files are kept, the current one included.
    init(directory: URL, maxBytes: Int = 1_000_000, fileCount: Int = 3) {
        self.directory = directory
        self.maxBytes = maxBytes
        self.fileCount = max(fileCount, 1)
    }

    /// The files that exist, newest first.
    var files: [URL] {
        (0..<fileCount).map(url(at:)).filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func append(level: String, category: String, message: String, date: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        // One event per line: a message with line breaks keeps them as indented continuation lines.
        let body = message.replacingOccurrences(of: "\n", with: "\n    ")
        let line = Data("\(stamp.string(from: date)) \(level) [\(category)] \(body)\n".utf8)
        if handle == nil {
            open()
        }
        if size > 0, size + line.count > maxBytes {
            rotate()
        }
        guard let handle else { return }
        do {
            try handle.write(contentsOf: line)
            size += line.count
        } catch {
            // A log that cannot be written must never take the app down with it.
            self.handle = nil
        }
    }

    private func url(at index: Int) -> URL {
        directory.appendingPathComponent(index == 0 ? "moshot.log" : "moshot.\(index).log")
    }

    private func open() {
        let manager = FileManager.default
        let url = url(at: 0)
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        // Opened for appending, so that every line lands at the end of the file whoever wrote the
        // one before: two copies of MoShot write here for a moment when one starts the other,
        // after an update or a new permission, and a development build can run beside the release.
        let descriptor = Darwin.open(url.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard descriptor >= 0 else { return }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        size = Int((try? handle.seekToEnd()) ?? 0)
        self.handle = handle
    }

    private func rotate() {
        let manager = FileManager.default
        try? handle?.close()
        handle = nil
        try? manager.removeItem(at: url(at: fileCount - 1))
        for index in stride(from: fileCount - 2, through: 0, by: -1) {
            try? manager.moveItem(at: url(at: index), to: url(at: index + 1))
        }
        // With a single file there is nowhere to move it: start it again.
        try? manager.removeItem(at: url(at: 0))
        size = 0
        open()
    }
}

/// MoShot's running log: what it was doing, with what settings, and what went wrong.
///
/// It goes to `~/Library/Logs/MoShot` and to the system log. It is what a user sends along with
/// a crash report, possibly in public, so it never holds what was on screen: no recognised text,
/// no clipboard contents, no window titles or app names. The home folder in a path is written `~`.
enum Log {
    enum Category: String {
        case app, record, capture, export, shot, scroll, text, pin, system, diagnostics, update
    }

    static var directory: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/MoShot", isDirectory: true)
    }

    static let file = LogFile(directory: directory)

    /// Hosted unit tests run inside the app; they leave the user's log alone.
    private static let isEnabled = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
    private static let system = Logger(subsystem: Bundle.main.bundleIdentifier ?? "io.github.luozhiyun993.moshot", category: "app")
    private static let home = NSHomeDirectory()

    static func info(_ category: Category, _ message: @autoclosure () -> String) {
        write("INFO ", .info, category, message)
    }

    static func warning(_ category: Category, _ message: @autoclosure () -> String) {
        write("WARN ", .default, category, message)
    }

    static func error(_ category: Category, _ message: @autoclosure () -> String) {
        write("ERROR", .error, category, message)
    }

    /// The error with its domain and code, which say more than the sentence shown to the user.
    static func describe(_ error: Error) -> String {
        let error = error as NSError
        return "\(error.localizedDescription) (\(error.domain) \(error.code))"
    }

    /// A path with the home folder written as `~`.
    static func tidy(_ text: String) -> String {
        home.count > 1 ? text.replacingOccurrences(of: home, with: "~") : text
    }

    private static func write(_ level: String, _ type: OSLogType, _ category: Category, _ message: () -> String) {
        guard isEnabled else { return }
        let text = tidy(message())
        file.append(level: level, category: category.rawValue, message: text)
        system.log(level: type, "[\(category.rawValue, privacy: .public)] \(text, privacy: .public)")
    }
}
