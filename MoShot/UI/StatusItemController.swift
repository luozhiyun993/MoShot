import AppKit

/// The menu bar item: a menu while idle, a red timer that stops the recording when clicked.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let settings: AppSettings
    private let actions: Actions
    private var isIdle = true

    struct Actions {
        var screenshot: () -> Void
        var recognizeText: () -> Void
        var recordRegion: () -> Void
        var recordFullScreen: () -> Void
        var stop: () -> Void
        var pinClipboard: () -> Void
        var togglePins: () -> Void
        var restorePin: () -> Void
        var closeAllPins: () -> Void
        var openRecordingsFolder: () -> Void
        var openScreenshotsFolder: () -> Void
        var reportProblem: () -> Void
        var openSettings: () -> Void
        /// The version that can be installed, if a check found one.
        var availableUpdate: () -> String?
        var showUpdate: () -> Void
        /// How many pictures are pinned, whether they are hidden, and whether one can be brought back.
        var pinState: () -> (count: Int, hidden: Bool, canRestore: Bool)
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
        isIdle = true
        button.image = idleImage()
        button.title = ""
        button.contentTintColor = nil
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func showBusy() {
        guard let button = statusItem.button else { return }
        isIdle = false
        let image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "MoShot")
        image?.isTemplate = true
        button.image = image
        button.title = ""
    }

    func showRecording(elapsed: TimeInterval) {
        guard let button = statusItem.button else { return }
        isIdle = false
        // No menu while recording: a click on the item stops the recording.
        statusItem.menu = nil
        let image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: L10n.stopRecording)?
            .withSymbolConfiguration(.init(paletteColors: [.white, .systemRed]))
        image?.isTemplate = false
        button.image = image
        button.imagePosition = .imageLeading
        button.attributedTitle = NSAttributedString(
            string: " " + RecordingHUDModel.clock(elapsed),
            attributes: Fonts.attributes(Fonts.monospacedDigits(ofSize: 12, weight: .medium))
        )
    }

    /// Call when pins appear or disappear: the icon carries a dot while any are on screen.
    func refreshIcon() {
        guard isIdle else { return }
        statusItem.button?.image = idleImage()
    }

    private func idleImage() -> NSImage? {
        guard let symbol = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "MoShot") else { return nil }
        guard actions.pinState().count > 0 else {
            symbol.isTemplate = true
            return symbol
        }
        let size = CGSize(width: symbol.size.width + 5, height: symbol.size.height)
        let image = NSImage(size: size, flipped: false) { _ in
            symbol.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
            NSColor.black.setFill()
            NSBezierPath(ovalIn: CGRect(x: size.width - 5, y: size.height - 5.5, width: 4.5, height: 4.5)).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "MoShot"
        return image
    }

    @objc private func buttonClicked() {
        actions.stop()
    }

    // MARK: - Menu

    /// The menu is rebuilt each time it opens, so shortcuts and the pin entries are always current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let pins = actions.pinState()

        menu.addItem(item(L10n.takeScreenshot, #selector(screenshot), shortcut: .screenshot))
        menu.addItem(item(L10n.recognizeText, #selector(recognizeText), shortcut: .recognizeText))
        menu.addItem(.separator())
        menu.addItem(item(L10n.recordRegion, #selector(recordRegion), shortcut: .record))
        menu.addItem(item(L10n.recordFullScreen, #selector(recordFullScreen)))
        menu.addItem(.separator())

        let pinMenu = NSMenu()
        pinMenu.autoenablesItems = false
        pinMenu.addItem(item(L10n.pinClipboard, #selector(pinClipboard), shortcut: .pinClipboard))
        pinMenu.addItem(.separator())
        let toggle = item(pins.hidden ? L10n.showAllPins : L10n.hideAllPins, #selector(togglePins), shortcut: .togglePins)
        toggle.isEnabled = pins.count > 0
        pinMenu.addItem(toggle)
        let restore = item(L10n.restoreClosedPin, #selector(restorePin))
        restore.isEnabled = pins.canRestore
        pinMenu.addItem(restore)
        let closeAll = item(L10n.closeAllPins, #selector(closeAllPins))
        closeAll.isEnabled = pins.count > 0
        pinMenu.addItem(closeAll)
        let pinItem = NSMenuItem(title: L10n.pinsMenu, action: nil, keyEquivalent: "")
        pinItem.submenu = pinMenu
        menu.addItem(pinItem)
        menu.addItem(.separator())

        menu.addItem(item(L10n.openScreenshotsFolder, #selector(openScreenshotsFolder)))
        menu.addItem(item(L10n.openRecordingsFolder, #selector(openRecordingsFolder)))
        menu.addItem(.separator())
        if let version = actions.availableUpdate() {
            menu.addItem(item(L10n.updateMenuItem(version), #selector(showUpdate)))
        }
        menu.addItem(item(L10n.reportProblem, #selector(reportProblem)))
        let settingsItem = item(L10n.settingsMenu, #selector(openSettings))
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)
        menu.addItem(NSMenuItem(title: L10n.quit, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ action: Selector, shortcut: ShortcutAction? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        if let shortcut, let equivalent = settings.combo(for: shortcut)?.menuKeyEquivalent {
            item.keyEquivalent = equivalent.key
            item.keyEquivalentModifierMask = equivalent.mask
        }
        return item
    }

    @objc private func screenshot() { actions.screenshot() }
    @objc private func recognizeText() { actions.recognizeText() }
    @objc private func recordRegion() { actions.recordRegion() }
    @objc private func recordFullScreen() { actions.recordFullScreen() }
    @objc private func pinClipboard() { actions.pinClipboard() }
    @objc private func togglePins() { actions.togglePins() }
    @objc private func restorePin() { actions.restorePin() }
    @objc private func closeAllPins() { actions.closeAllPins() }
    @objc private func openRecordingsFolder() { actions.openRecordingsFolder() }
    @objc private func openScreenshotsFolder() { actions.openScreenshotsFolder() }
    @objc private func reportProblem() { actions.reportProblem() }
    @objc private func openSettings() { actions.openSettings() }
    @objc private func showUpdate() { actions.showUpdate() }
}
