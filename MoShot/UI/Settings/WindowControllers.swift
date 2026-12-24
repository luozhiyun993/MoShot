import AppKit
import SwiftUI

/// Hosts the settings window. MoShot has no Dock icon, so the app is activated to bring it forward.
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    /// Builds the content with the given tab showing, or the default one for `nil`.
    private let makeContent: (Int?) -> SettingsView

    init(makeContent: @escaping (Int?) -> SettingsView) {
        self.makeContent = makeContent
        // The panes redraw themselves; the title bar is AppKit's and has to be told.
        NotificationCenter.default.addObserver(forName: L10n.languageChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.window?.title = L10n.settingsTitle
            }
        }
    }

    /// - Parameter tab: a tab to switch to; `nil` leaves an open window as it is.
    func show(tab: Int? = nil) {
        if let window, let tab {
            // The tab is the view's own state, so a window that is already open gets new content.
            window.contentViewController = NSHostingController(rootView: makeContent(tab))
        }
        if window == nil {
            let host = NSHostingController(rootView: makeContent(tab))
            let window = NSWindow(contentViewController: host)
            window.title = L10n.settingsTitle
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            // Give the window its real size before centring; SwiftUI would otherwise size it later.
            window.setContentSize(host.view.fittingSize)
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Explains the Screen Recording permission and walks the user to System Settings and back.
@MainActor
final class PermissionGuideController {
    private var window: NSWindow?
    /// What the relaunched app should do first, so the user ends up where they were going.
    private let relaunchArgument: String

    init(relaunchArgument: String = AppDelegate.startSelectionArgument) {
        self.relaunchArgument = relaunchArgument
    }

    func show() {
        if window == nil {
            let view = PermissionGuideView(
                accessWasLost: PermissionManager.screenRecordingAccessWasLost,
                onRenew: {
                    Task { await PermissionManager.renewScreenRecordingAccess() }
                },
                onOpenSettings: {
                    PermissionManager.requestScreenRecordingAccess()
                    PermissionManager.openScreenRecordingSettings()
                },
                onRestart: { [relaunchArgument] in
                    // Pick up where the user left off: go straight to selecting after the restart.
                    PermissionManager.relaunch(arguments: [relaunchArgument])
                },
                onLater: { [weak self] in self?.window?.close() }
            )
            let host = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: host)
            window.title = "MoShot"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.setContentSize(host.view.fittingSize)
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct PermissionGuideView: View {
    /// MoShot had the permission before, so the old entry in System Settings is what stands in the way.
    var accessWasLost: Bool
    var onRenew: () -> Void
    var onOpenSettings: () -> Void
    var onRestart: () -> Void
    var onLater: () -> Void

    /// A copy signed with the release certificate only gets here after it replaced one that was
    /// not, so this is the last time.
    private var lostBody: String {
        CodeSigner.running == .release ? L10n.permissionLostBodyLastTime : L10n.permissionLostBody
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.dashed.badge.record")
                    .font(.system(size: 34))
                    .foregroundStyle(.red)
                Text(accessWasLost ? L10n.permissionLostTitle : L10n.permissionTitle)
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(accessWasLost ? lostBody : L10n.permissionBody)
                .fixedSize(horizontal: false, vertical: true)
            Text(accessWasLost ? L10n.permissionLostSteps : L10n.permissionSteps)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !accessWasLost {
                // MoShot cannot see the stale entry, so the way out is offered to everyone.
                HStack(spacing: 4) {
                    Text(L10n.permissionStuckHint)
                        .foregroundStyle(.secondary)
                    Button(L10n.renewPermission, action: onRenew)
                        .buttonStyle(.link)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button(L10n.later, action: onLater)
                Spacer()
                Button(L10n.restartMoShot, action: onRestart)
                if accessWasLost {
                    Button(L10n.renewPermission, action: onRenew)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button(L10n.openSystemSettings, action: onOpenSettings)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
