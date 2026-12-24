import AppKit
import Combine

/// Looks for a new version, tells the settings window and the menu about it, and installs it when
/// the user asks.
///
/// MoShot goes online for this and for nothing else: one request to GitHub for the latest release
/// and, after the user confirmed, the download of that release.
@MainActor
final class UpdateController: ObservableObject {
    enum State: Equatable {
        /// Not checked since launch.
        case idle
        case checking
        case upToDate
        case available(ReleaseInfo)
        case downloading(ReleaseInfo, Double)
        case installing(ReleaseInfo)
        /// The release is there when the failure was in getting or installing it.
        case failed(String, ReleaseInfo?)
    }

    private enum Key {
        static let stagingFolder = "updateStagingFolder"
        static let updatedFrom = "updatedFromVersion"
        static let lastCheck = "updateLastCheck"
    }

    @Published private(set) var state: State = .idle
    /// Why "Update" did nothing, shown under the row until the next action.
    @Published private(set) var notice: String?

    private let settings: AppSettings
    private let defaults: UserDefaults
    private let source: UpdateSource
    private let session: URLSession
    private let bundle: URL
    private let currentVersion: AppVersion
    private var signer: CodeSigner
    /// A recording, a screenshot or a result that is not saved yet; the app does not restart under it.
    var isBusy: () -> Bool = { false }

    /// A request for the latest release is on its way. One that nobody asked for does not show
    /// in `state`, so this is what keeps a second one from starting.
    private var isChecking = false
    /// The user is waiting for the answer of that request.
    private var checkIsManual = false
    private var installTask: Task<Void, Never>?
    /// The row says where the app went after an update that could not be undone. Only a check
    /// the user asks for takes that away.
    private var showsStrandedApp = false
    private var firstTimer: Timer?
    private var timer: Timer?
    private var subscription: AnyCancellable?

    /// How old the last answer has to be before MoShot asks again on its own.
    static let checkInterval: TimeInterval = 24 * 3600
    static let firstCheckDelay: TimeInterval = 10
    /// How often a running MoShot looks at whether a check is due. A check that failed, say right
    /// after waking without a network, is tried again this much later and not a day later.
    static let dueInterval: TimeInterval = 3600

    init(settings: AppSettings, defaults: UserDefaults = .standard, source: UpdateSource = .github) {
        self.settings = settings
        self.defaults = defaults
        self.source = source
        bundle = Bundle.main.bundleURL
        currentVersion = AppVersion.current ?? AppVersion("0")!
        signer = .running
        // No cookies and no cache on disk: a check leaves nothing behind.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        // Otherwise the system adds the user's list of languages to every request.
        configuration.httpAdditionalHeaders = ["Accept-Language": "en"]
        session = URLSession(configuration: configuration)
    }

    /// The release that can be installed or looked at, in whatever state the row is.
    var release: ReleaseInfo? {
        switch state {
        case .available(let release), .downloading(let release, _), .installing(let release): release
        case .failed(_, let release): release
        case .idle, .checking, .upToDate: nil
        }
    }

    /// Why the running copy offers the release page and not an installation.
    var blocker: UpdateInstaller.Blocker? {
        release.flatMap { UpdateInstaller.blocker(for: bundle, release: $0, signer: signer) }
    }

    var userAgent: String {
        "MoShot/\(currentVersion)"
    }

    // MARK: - Checking

    /// Starts the checks that run on their own, if the user turned them on, and follows the switch.
    /// A development build never checks on its own.
    func startAutomaticChecks() {
        guard Bundle.main.bundleIdentifier?.hasSuffix(".debug") != true else { return }
        subscription = settings.$autoCheckUpdates.removeDuplicates().sink { [weak self] enabled in
            // The switch already shows the new value; the property changes after this returns.
            DispatchQueue.main.async { self?.schedule(enabled: enabled) }
        }
    }

    private func schedule(enabled: Bool) {
        firstTimer?.invalidate()
        firstTimer = nil
        timer?.invalidate()
        timer = nil
        guard enabled else { return }
        let first = Timer(timeInterval: Self.firstCheckDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
        RunLoop.main.add(first, forMode: .common)
        firstTimer = first
        let repeating = Timer(timeInterval: Self.dueInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
        repeating.tolerance = 300
        RunLoop.main.add(repeating, forMode: .common)
        timer = repeating
    }

    /// The check nobody asked for: only with the switch on, and only when the last answer is a day old.
    private func checkIfDue() {
        guard settings.autoCheckUpdates else { return }
        if let last = defaults.object(forKey: Key.lastCheck) as? Date, abs(Date().timeIntervalSince(last)) < Self.checkInterval {
            return
        }
        check(manual: false)
    }

    /// Asks GitHub for the latest release.
    /// - Parameter manual: the user asked. A failure is then shown; otherwise it only goes to the log.
    func check(manual: Bool) {
        switch state {
        case .checking, .downloading, .installing: return
        case .idle, .upToDate, .available, .failed: break
        }
        if manual {
            notice = nil
            state = .checking
            checkIsManual = true
            showsStrandedApp = false
        }
        // A request that is already on its way answers this one too.
        guard !isChecking else { return }
        isChecking = true
        Task { [source, session, currentVersion] in
            let result: Result<ReleaseInfo?, UpdateError>
            do throws(UpdateError) {
                result = .success(try await UpdateChecker.latest(from: source, session: session, currentVersion: currentVersion.description))
            } catch {
                result = .failure(error)
            }
            self.finishCheck(result)
        }
    }

    private func finishCheck(_ result: Result<ReleaseInfo?, UpdateError>) {
        let manual = checkIsManual
        isChecking = false
        checkIsManual = false
        // An installation that began while the answer was on its way keeps the row.
        let rowIsFree = switch state {
        case .downloading, .installing: false
        case .failed: manual || !showsStrandedApp
        case .idle, .checking, .upToDate, .available: true
        }
        switch result {
        case .success(let latest):
            defaults.set(Date(), forKey: Key.lastCheck)
            if let latest, latest.version > currentVersion {
                Log.info(.update, "version \(latest.version) is available; this is \(currentVersion)"
                    + (latest.archive == nil ? "; the release has no package with a checksum" : ""))
                if rowIsFree { state = .available(latest) }
            } else {
                Log.info(.update, "up to date at \(currentVersion); latest is \(latest?.version.description ?? "none")")
                if rowIsFree { state = .upToDate }
            }
        case .failure(let error):
            Log.warning(.update, "check failed: \(error.logText)")
            // A check nobody asked for fails quietly and leaves what was known in place.
            if manual, rowIsFree { state = .failed(error.message(version: nil), nil) }
        }
    }

    // MARK: - Installing

    /// "Update" was clicked: confirms, then downloads, checks, replaces the app and restarts.
    func install(confirm: Bool = true) {
        guard installTask == nil, case .available(let release) = state, let archive = release.archive, blocker == nil else { return }
        guard !isBusy() else {
            notice = L10n.updateBusy
            return
        }
        notice = nil
        if confirm {
            guard confirmInstall(of: release) else { return }
            // The question was on screen for a while: a recording may have begun, and a check that
            // was on its way may have found something else.
            guard installTask == nil, state == .available(release) else { return }
            guard !isBusy() else {
                notice = L10n.updateBusy
                return
            }
        }
        Log.info(.update, "installing \(release.version) over \(currentVersion)")
        state = .downloading(release, 0)
        installTask = Task { [session, bundle, userAgent] in
            defer { self.installTask = nil }
            var staging: URL?
            do {
                let folder = try UpdateInstaller.makeStagingFolder(for: bundle)
                staging = folder
                // Written down now, so the next launch clears it away if this one does not get to.
                self.defaults.set(folder.path, forKey: Key.stagingFolder)
                let zip = try await UpdateInstaller.download(archive, into: folder, session: session, userAgent: userAgent) { fraction in
                    Task { @MainActor in self.downloaded(fraction, of: release) }
                }
                // "Cancel" may have been clicked as the last bytes came in.
                try Task.checkCancellation()
                Log.info(.update, "downloaded \(archive.size) bytes, checksum matches")
                self.state = .installing(release)
                let identifier = Bundle.main.bundleIdentifier ?? ""
                let app = try await Task.detached {
                    let app = try UpdateInstaller.unpack(zip, in: folder)
                    try UpdateInstaller.verify(app, bundleIdentifier: identifier, version: release.version)
                    return app
                }.value
                // The last moment to stay out of a recording that began during the download.
                guard !self.isBusy() else {
                    self.discard(folder)
                    self.state = .available(release)
                    self.notice = L10n.updateBusy
                    return
                }
                let backup = try UpdateInstaller.swap(current: bundle, new: app, in: folder)
                Log.info(.update, "replaced the app; starting \(release.version)")
                self.defaults.set(self.currentVersion.description, forKey: Key.updatedFrom)
                self.launchReplacement(release, backup: backup, staging: folder)
            } catch is CancellationError {
                Log.info(.update, "download cancelled")
                self.discard(staging)
                self.state = .available(release)
            } catch let error as UpdateError {
                Log.error(.update, "update failed: \(error.logText)")
                if case .stranded(let path) = error {
                    self.strand(URL(fileURLWithPath: path), staging: staging, release: release)
                } else {
                    self.discard(staging)
                    self.state = .failed(error.message(version: release.version), release)
                }
            } catch {
                Log.error(.update, "update failed: \(Log.describe(error))")
                self.discard(staging)
                self.state = .failed(UpdateError.cannotReplace(error.localizedDescription).message(version: release.version), release)
            }
        }
    }

    private func downloaded(_ fraction: Double, of release: ReleaseInfo) {
        if case .downloading(release, _) = state {
            state = .downloading(release, fraction)
        }
    }

    /// Removes the folder of an update that did not happen.
    private func discard(_ staging: URL?) {
        guard let staging else { return }
        UpdateInstaller.removeStagingFolder(at: staging.path)
        forget(staging)
    }

    /// Takes the folder out of the preferences, so the next launch leaves it alone.
    private func forget(_ staging: URL?) {
        guard let staging, defaults.string(forKey: Key.stagingFolder) == staging.path else { return }
        defaults.removeObject(forKey: Key.stagingFolder)
        defaults.removeObject(forKey: Key.updatedFrom)
    }

    func cancelDownload() {
        guard case .downloading = state else { return }
        installTask?.cancel()
    }

    private func confirmInstall(of release: ReleaseInfo) -> Bool {
        let alert = NSAlert()
        alert.messageText = L10n.updateConfirmTitle(release.version.description)
        // Permissions given to an ad-hoc signed copy do not carry over; those of a release do.
        alert.informativeText = signer == .release ? L10n.updateConfirmBody : L10n.updateConfirmBodyRenewing
        alert.addButton(withTitle: L10n.updateAndRestart)
        alert.addButton(withTitle: L10n.cancel)
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Starts the app that is now in place and quits. If it does not start, the replaced app is
    /// put back and this copy keeps running.
    private func launchReplacement(_ release: ReleaseInfo, backup: URL, staging: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: bundle, configuration: configuration) { [weak self] _, error in
            let reason = error?.localizedDescription
            Task { @MainActor in
                if let reason {
                    self?.replacementDidNotStart(reason, release: release, backup: backup, staging: staging)
                } else {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    private func replacementDidNotStart(_ reason: String, release: ReleaseInfo, backup: URL, staging: URL) {
        Log.error(.update, "the new version did not start: \(reason); putting the previous one back")
        if UpdateInstaller.restore(current: bundle, backup: backup, in: staging) {
            discard(staging)
            state = .failed(UpdateError.cannotLaunch(reason).message(version: release.version), release)
        } else {
            strand(backup, staging: staging, release: release)
        }
    }

    /// The previous app could not be put back where it was. It leaves the temporary folder for
    /// one the system does not empty, and the user is shown where it is.
    private func strand(_ backup: URL, staging: URL?, release: ReleaseInfo) {
        let kept = UpdateInstaller.keep(backup, in: FileLocations.applicationSupport.appendingPathComponent("Previous Version", isDirectory: true))
        if kept == backup {
            // Still in the folder of the update, which therefore stays.
            forget(staging)
        } else {
            discard(staging)
        }
        let failure = UpdateError.stranded(kept.path)
        Log.error(.update, failure.logText)
        showsStrandedApp = true
        state = .failed(failure.message(version: release.version), release)
        NSWorkspace.shared.activateFileViewerSelecting([kept])
    }

    /// Call early in a launch: if this run follows an update, says so in the log, and once the
    /// copy that started this one has had time to quit, removes what the update left behind.
    /// The folder of an update that was cut short by a quit goes the same way.
    static func finishPendingUpdate(defaults: UserDefaults = .standard) {
        guard let folder = defaults.string(forKey: Key.stagingFolder) else { return }
        let previous = defaults.string(forKey: Key.updatedFrom)
        defaults.removeObject(forKey: Key.updatedFrom)
        if let previous {
            Log.info(.update, "updated from \(previous) to \(AppVersion.current?.description ?? "?")")
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(8))
            let (removed, left) = await Task.detached(priority: .utility) {
                (UpdateInstaller.removeStagingFolder(at: folder), UpdateInstaller.isStagingFolder(folder))
            }.value
            if removed {
                Log.info(.update, previous != nil ? "removed the previous version" : "removed what an unfinished update left behind")
            } else if left {
                Log.warning(.update, "could not remove what the update left behind; the next launch tries again")
            } else {
                Log.info(.update, "nothing left to remove from the update")
            }
            // Only now: a quit before this point leaves the folder to the next launch, and so
            // does a folder that would not go.
            if !left, defaults.string(forKey: Key.stagingFolder) == folder {
                defaults.removeObject(forKey: Key.stagingFolder)
            }
        }
    }

    // MARK: - Opening pages

    func openReleasePage() {
        NSWorkspace.shared.open(release?.page ?? UpdateSource.releasesPage)
    }

    #if DEBUG
    /// `--update-now`: checks and, if there is a newer release, installs it without the question.
    func checkAndInstallForTesting() {
        Task { [source, session, currentVersion] in
            do throws(UpdateError) {
                let latest = try await UpdateChecker.latest(from: source, session: session, currentVersion: currentVersion.description)
                guard let latest, latest.version > currentVersion else {
                    Log.info(.update, "up to date at \(currentVersion); latest is \(latest?.version.description ?? "none")")
                    self.state = .upToDate
                    return
                }
                Log.info(.update, "version \(latest.version) is available; this is \(currentVersion)")
                self.state = .available(latest)
                if let blocker = self.blocker {
                    Log.info(.update, "not installing: \(blocker)")
                } else {
                    self.install(confirm: false)
                }
            } catch {
                Log.warning(.update, "check failed: \(error.logText)")
                self.state = .failed(error.message(version: nil), nil)
            }
        }
    }

    /// `--ui-update <name>`: puts the row in a state without going online, for looking at it.
    func showSample(_ name: String) {
        let archive = ReleaseInfo.Archive(
            name: "MoShot-9.9.9.zip", url: URL(string: "https://example.invalid/MoShot-9.9.9.zip")!, size: 2_800_000,
            sha256: String(repeating: "0", count: 64)
        )
        let release = ReleaseInfo(version: AppVersion("9.9.9")!, page: UpdateSource.releasesPage, archive: archive)
        // A development build is not signed like a release; the samples show what a release shows.
        signer = name == "ownsignature" ? .other : .release
        switch name {
        case "checking": state = .checking
        case "uptodate": state = .upToDate
        case "available", "ownsignature": state = .available(release)
        case "nopackage": state = .available(ReleaseInfo(version: release.version, page: release.page, archive: nil))
        case "downloading": state = .downloading(release, 0.42)
        case "installing": state = .installing(release)
        case "failed": state = .failed(UpdateError.checksumMismatch.message(version: release.version), release)
        case "offline": state = .failed(UpdateError.offline("The Internet connection appears to be offline.").message(version: nil), nil)
        case "busy":
            state = .available(release)
            notice = L10n.updateBusy
        default: break
        }
    }
    #endif
}
