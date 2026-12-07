import AppKit

/// AppKit catches an Objective-C exception raised while it handles an event and carries on,
/// often in a broken state. This puts the exception in the log before that happens.
final class Application: NSApplication {
    override func reportException(_ exception: NSException) {
        Log.error(.app, Self.describe(exception, as: "exception caught by AppKit"))
        super.reportException(exception)
    }

    nonisolated static func describe(_ exception: NSException, as title: String) -> String {
        let stack = exception.callStackSymbols.prefix(24).joined(separator: "\n")
        return "\(title): \(exception.name.rawValue): \(exception.reason ?? "no reason")\n\(stack)"
    }
}

// An exception nobody catches ends the process; the system's crash report follows this line.
NSSetUncaughtExceptionHandler { exception in
    Log.error(.app, Application.describe(exception, as: "uncaught exception"))
}

let application = Application.shared
let delegate = AppDelegate()
application.delegate = delegate
// Menu bar app: no Dock icon and no main window.
application.setActivationPolicy(.accessory)
application.run()
