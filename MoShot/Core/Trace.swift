import Foundation

/// Prints UI events to standard output when the app is started with `--ui-trace`.
/// Debug builds only; in release builds every call compiles to nothing.
enum Trace {
    #if DEBUG
    private static let isEnabled = CommandLine.arguments.contains("--ui-trace")
    #endif

    static func log(_ message: @autoclosure () -> String) {
        #if DEBUG
        guard isEnabled else { return }
        FileHandle.standardOutput.write(Data("[ui] \(message())\n".utf8))
        #endif
    }
}
