import AppKit

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
// Menu bar app: no Dock icon and no main window.
application.setActivationPolicy(.accessory)
application.run()
