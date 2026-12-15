import Foundation

extension SelfTest {
    static let updateArgument = "--update"

    /// `--self-test --update`: runs an update from start to finish in a temporary folder. A copy
    /// of the running app is zipped and described the way GitHub describes a release; the steps
    /// of a real update then fetch that description, download the zip, check it, unpack it and
    /// put it in the place of a stand-in for the installed app. Nothing goes online, the running
    /// app is not touched and it does not restart.
    static func runUpdate() async -> Bool {
        func log(_ message: String) {
            FileHandle.standardOutput.write(Data(("[self-test] " + message + "\n").utf8))
        }
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("moshot-update-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        guard let version = AppVersion.current, let identifier = Bundle.main.bundleIdentifier else {
            log("FAILED: the running app has no version")
            return false
        }

        do {
            // The release: a zip of this app and GitHub's description of it.
            let feedFolder = root.appendingPathComponent("feed", isDirectory: true)
            try manager.createDirectory(at: feedFolder, withIntermediateDirectories: true)
            let zip = feedFolder.appendingPathComponent("MoShot-\(version).zip")
            guard run("/usr/bin/ditto", ["-c", "-k", "--keepParent", Bundle.main.bundleURL.path, zip.path]) else {
                log("FAILED: could not zip the running app")
                return false
            }
            let size = (try manager.attributesOfItem(atPath: zip.path))[.size] as? Int ?? 0
            let checksum = try UpdateInstaller.sha256(of: zip)
            func describe(checksum: String) throws -> URL {
                let release: [String: Any] = [
                    "tag_name": "v\(version)", "html_url": feedFolder.absoluteString, "draft": false, "prerelease": false,
                    "assets": [[
                        "name": zip.lastPathComponent, "browser_download_url": zip.absoluteString, "size": size,
                        "digest": "sha256:" + checksum,
                    ]],
                ]
                let file = feedFolder.appendingPathComponent("latest-\(checksum.prefix(6)).json")
                try JSONSerialization.data(withJSONObject: release).write(to: file)
                return file
            }
            let session = URLSession(configuration: .ephemeral)

            // The installed app: a stand-in that the update replaces.
            let installed = root.appendingPathComponent("Applications/MoShot.app", isDirectory: true)
            try manager.createDirectory(at: installed, withIntermediateDirectories: true)
            try Data("old".utf8).write(to: installed.appendingPathComponent("old.txt"))

            // 1. A download that does not match its checksum is refused and deleted.
            let wrongSource = UpdateSource(feed: try describe(checksum: String(repeating: "0", count: 64)), downloadPrefix: nil, pagePrefix: nil)
            guard let wrong = try await UpdateChecker.latest(from: wrongSource, session: session, currentVersion: version.description),
                  let wrongArchive = wrong.archive
            else {
                log("FAILED: the release description was not understood")
                return false
            }
            let wrongFolder = try UpdateInstaller.makeStagingFolder(for: installed)
            defer { UpdateInstaller.removeStagingFolder(at: wrongFolder.path) }
            var refused = false
            do {
                _ = try await UpdateInstaller.download(wrongArchive, into: wrongFolder, session: session, userAgent: "MoShot/self-test") { _ in }
            } catch UpdateError.checksumMismatch {
                refused = !manager.fileExists(atPath: wrongFolder.appendingPathComponent("download.zip").path)
            }
            UpdateInstaller.removeStagingFolder(at: wrongFolder.path)
            log("wrong checksum: \(refused ? "refused, file deleted" : "ACCEPTED")")

            // 2. The real thing.
            let source = UpdateSource(feed: try describe(checksum: checksum), downloadPrefix: nil, pagePrefix: nil)
            guard let release = try await UpdateChecker.latest(from: source, session: session, currentVersion: version.description),
                  let archive = release.archive
            else {
                log("FAILED: the release description was not understood")
                return false
            }
            log("release: \(release.version), \(archive.name), \(archive.size) bytes, sha256 \(archive.sha256.prefix(12))…")
            let blocker = UpdateInstaller.blocker(for: installed, release: release, isAdHocSigned: true)
            log("can replace the stand-in: \(blocker.map { "no, \($0)" } ?? "yes")")
            log("this app is ad-hoc signed: \(UpdateInstaller.isAdHocSigned(Bundle.main.bundleURL))")

            let staging = try UpdateInstaller.makeStagingFolder(for: installed)
            // Whatever goes wrong below, the copy of the app in there does not stay behind.
            defer { UpdateInstaller.removeStagingFolder(at: staging.path) }
            let steps = Steps()
            let downloaded = try await UpdateInstaller.download(archive, into: staging, session: session, userAgent: "MoShot/self-test") { fraction in
                steps.add(fraction)
            }
            log("download: \(steps.count) progress reports, last \(steps.last)")
            let app = try UpdateInstaller.unpack(downloaded, in: staging)
            try UpdateInstaller.verify(app, bundleIdentifier: identifier, version: release.version)
            log("unpacked and verified: \(identifier) \(release.version), signature holds")

            // 3. A package that was changed after signing is refused.
            var tamperedRefused = false
            // Beside the folder of the update, not in it: that one holds only what an update puts there.
            let tampered = root.appendingPathComponent("tampered", isDirectory: true)
            try manager.createDirectory(at: tampered, withIntermediateDirectories: true)
            let tamperedApp = tampered.appendingPathComponent("MoShot.app")
            try manager.copyItem(at: app, to: tamperedApp)
            let plist = tamperedApp.appendingPathComponent("Contents/Resources/extra.txt")
            try Data("added after signing".utf8).write(to: plist)
            do {
                try UpdateInstaller.verify(tamperedApp, bundleIdentifier: identifier, version: release.version)
            } catch {
                tamperedRefused = true
            }
            log("changed after signing: \(tamperedRefused ? "refused" : "ACCEPTED")")
            var wrongVersionRefused = false
            do {
                try UpdateInstaller.verify(app, bundleIdentifier: identifier, version: AppVersion("99.0")!)
            } catch {
                wrongVersionRefused = true
            }
            log("another version than announced: \(wrongVersionRefused ? "refused" : "ACCEPTED")")

            // 4. Replace, and undo.
            let backup = try UpdateInstaller.swap(current: installed, new: app, in: staging)
            let replaced = manager.fileExists(atPath: installed.appendingPathComponent("Contents/Info.plist").path)
                && !manager.fileExists(atPath: installed.appendingPathComponent("old.txt").path)
                && manager.fileExists(atPath: backup.appendingPathComponent("old.txt").path)
            log("replace: \(replaced ? "the new app is in place, the old one is set aside" : "WRONG")")
            let restored = UpdateInstaller.restore(current: installed, backup: backup, in: staging)
                && manager.fileExists(atPath: installed.appendingPathComponent("old.txt").path)
            log("undo: \(restored ? "the old app is back" : "WRONG")")

            let removed = UpdateInstaller.removeStagingFolder(at: staging.path) && !manager.fileExists(atPath: staging.path)
            log("clean-up: \(removed ? "nothing left" : "LEFT BEHIND \(staging.path)")")

            let passed = refused && blocker == nil && steps.count > 0 && steps.last == 1 && tamperedRefused && wrongVersionRefused
                && replaced && restored && removed
            log(passed ? "PASSED" : "FAILED")
            return passed
        } catch let error as UpdateError {
            log("FAILED: \(error.logText)")
            return false
        } catch {
            log("FAILED: \(error.localizedDescription)")
            return false
        }
    }

    /// The progress reports of a download, collected from whatever thread they arrive on.
    private final class Steps: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Double] = []

        func add(_ value: Double) {
            lock.withLock { values.append(value) }
        }

        var count: Int { lock.withLock { values.count } }
        var last: Double { lock.withLock { values.last ?? -1 } }
    }

    private static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
