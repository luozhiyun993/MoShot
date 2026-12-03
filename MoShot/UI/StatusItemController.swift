import AppKit

/// The menu bar item: a menu while idle, a red timer that stops the recording when clicked.
@MainActor
final class StatusItemController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let settings: AppSettings
    private let actions: Actions
    private var recordItem: NSMenuItem?

    struct Actions {
        var recordRegion: () -> Void
        var recordFullScreen: () -> Void
        var stop: () -> Void
        var openFolder: () -> Void
        var openSettings: () -> Void
    }

    init(settings: AppSettings, actions: Actions) {
        self.settings = settings
        self.actions = actions
        super.init()
        statusItem.button?.target = self
        statusItem.button?.action = #selector(buttonClicked)
        showIdle()
    }

    func showIdle() {
        guard let button = statusItem.button else { return }
        let image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "MoShot")
        image?.isTemplate = true
        button.image = image
        button.title = ""
        button.contentTintColor = nil
        statusItem.menu = makeMenu()
    }

    func showBusy() {
        guard let button = statusItem.button else { return }
        let image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "MoShot")
        image?.isTemplate = true
        button.image = image
        button.title = ""
    }

    func showRecording(elapsed: TimeInterval) {
        guard let button = statusItem.button else { return }
        // No menu while recording: a click on the item stops the recording.
        statusItem.menu = nil
        let image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: L10n.stopRecording)?
            .withSymbolConfiguration(.init(paletteColors: [.white, .systemRed]))
        image?.isTemplate = false
        button.image = image
        button.imagePosition = .imageLeading
        button.attributedTitle = NSAttributedString(
            string: " " + RecordingHUDModel.clock(elapsed),
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)]
        )
    }

    /// Updates the shortcut shown next to "Record Region".
    func refreshShortcut() {
        guard let recordItem else { return }
        apply(settings.hotkey, to: recordItem)
    }

    @objc private func buttonClicked() {
        actions.stop()
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()

        let record = item(L10n.recordRegion, #selector(recordRegion))
        apply(settings.hotkey, to: record)
        recordItem = record
        menu.addItem(record)
        menu.addItem(item(L10n.recordFullScreen, #selector(recordFullScreen)))
        menu.addItem(.separator())
        menu.addItem(item(L10n.openSaveFolder, #selector(openFolder)))
        menu.addItem(.separator())
        let settingsItem = item(L10n.settingsMenu, #selector(openSettings))
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)
        let quit = NSMenuItem(title: L10n.quit, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        return menu
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func apply(_ combo: KeyCombo, to item: NSMenuItem) {
        if let equivalent = combo.menuKeyEquivalent {
            item.keyEquivalent = equivalent.key
            item.keyEquivalentModifierMask = equivalent.mask
        } else {
            item.keyEquivalent = ""
        }
    }

    @objc private func recordRegion() { actions.recordRegion() }
    @objc private func recordFullScreen() { actions.recordFullScreen() }
    @objc private func openFolder() { actions.openFolder() }
    @objc private func openSettings() { actions.openSettings() }
}
