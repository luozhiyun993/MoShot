import AppKit

/// The three things a user can do about a problem: export the diagnostics package, report the
/// problem on GitHub with the package ready to attach, and look at the log. Also notices, at
/// launch, that the previous run crashed.
///
/// Nothing here sends anything. The package is a file in MoShot's own folder and the issue is
/// a page in the browser; both leave the Mac only when the user submits them.
@MainActor
final class DiagnosticsController {
    private static let lastNoticedKey = "lastNoticedCrashReport"

    private let settings: AppSettings
    private let defaults: UserDefaults
    private let notice = CrashNoticeController()
    private var isBuilding = false

    /// Another card in the corner of the screen, which the crash notice should not cover.
    var occupiedCorner: () -> CGRect? = { nil }

    init(settings: AppSettings, defaults: UserDefaults = .standard) {
        self.settings = settings
        self.defaults = defaults
    }

    // MARK: - Commands

    /// Builds the package and selects it in Finder.
    func exportPackage() {
        makePackage { url, _ in
            ShareService.revealInFinder(url)
            ToastController.shared.show(L10n.diagnosticsExported)
        }
    }

    /// Builds the package, selects it in Finder, and opens a new issue with the details filled in.
    func reportProblem() {
        notice.dismiss(animated: true)
        makePackage { url, summary in
            ShareService.revealInFinder(url)
            let link = IssueReporter.url(version: summary.appVersion, system: summary.systemLine, crash: summary.crash)
            Trace.log("issue link \(link.absoluteString)")
            // The browser comes up last, in front, with the Finder window behind it to drag from.
            NSWorkspace.shared.open(link)
        }
    }

    func openLogFolder() {
        ShareService.openFolder(Log.directory)
    }

    private func makePackage(then finish: @escaping @MainActor (URL, DiagnosticsSummary) -> Void) {
        guard !isBuilding else { return }
        isBuilding = true
        Log.info(.diagnostics, "building a diagnostics package")
        Task {
            defer { isBuilding = false }
            let crash = await Task.detached(priority: .userInitiated) { DiagnosticsPackage.latestCrash() }.value
            let summary = DiagnosticsSummary.current(settings: settings, crash: crash)
            let text = summary.text()
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    try DiagnosticsPackage.build(summary: text)
                }.value
                finish(url, summary)
            } catch {
                Log.error(.diagnostics, "could not build the package: \(error.localizedDescription)")
                ToastController.shared.show(L10n.diagnosticsFailed, systemImage: "exclamationmark.triangle.fill", warning: true)
            }
        }
    }

    // MARK: - After a crash

    /// - Parameter previousStart: when the run before this one started, if it never ended properly.
    func checkPreviousRun(startedAt previousStart: Date?) {
        guard let previousStart else { return }
        Log.warning(.app, "the previous run did not end properly")
        Task {
            // The system takes a few seconds to write its report; look twice.
            for delay in [2, 10] {
                try? await Task.sleep(for: .seconds(delay))
                let reports = await Task.detached(priority: .utility) {
                    CrashReports.recent(since: previousStart.addingTimeInterval(-1))
                }.value
                let lastNoticed = defaults.string(forKey: Self.lastNoticedKey)
                guard let report = CrashReports.crashToNotice(among: reports, since: previousStart, lastNoticed: lastNoticed) else {
                    continue
                }
                defaults.set(report.name, forKey: Self.lastNoticedKey)
                Log.warning(.app, "it crashed: \(report.name)")
                showNotice()
                return
            }
            Log.info(.app, "no new crash report for it: force quit, power loss, or already shown")
        }
    }

    func showNotice() {
        notice.present(avoiding: occupiedCorner(), onReport: { [weak self] in self?.reportProblem() })
    }
}
