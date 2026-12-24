import AVFoundation
import Foundation
import Security
import Testing
@testable import MoShot

private func temporaryDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("moshot-tests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct AppVersionTests {
    @Test func readsVersionsAndTags() {
        #expect(AppVersion("0.3.4")?.numbers == [0, 3, 4])
        #expect(AppVersion("v0.3.4")?.numbers == [0, 3, 4])
        #expect(AppVersion(" 1.2 ")?.description == "1.2.0")
        #expect(AppVersion("2")?.description == "2.0.0")
    }

    @Test func comparesNumberByNumber() throws {
        #expect(try #require(AppVersion("0.10.0")) > #require(AppVersion("0.9.9")))
        #expect(try #require(AppVersion("1.0")) > #require(AppVersion("0.99.99")))
        #expect(try #require(AppVersion("0.3.4")) > #require(AppVersion("0.3.3")))
        #expect(try #require(AppVersion("0.3")) == #require(AppVersion("0.3.0")))
        #expect(try !(#require(AppVersion("0.3.3")) > #require(AppVersion("0.3.3"))))
        #expect(try #require(AppVersion("0.3.3.1")) > #require(AppVersion("0.3.3")))
    }

    @Test func refusesWhatIsNotAPlainVersion() {
        for text in ["", "v", "abc", "0.4.0-beta", "1..2", "1.2.", "1.2.3.4.5", "１.２", "-1.0", "1.2 3", "99999999.0"] {
            #expect(AppVersion(text) == nil, "\(text)")
        }
    }
}

@Suite(.timeLimit(.minutes(1))) struct UpdateCheckerTests {
    /// What GitHub answered for 0.3.3, cut down to the fields that are read and a few that are not.
    private func release(
        tag: String = "v0.3.3", page: String = "https://github.com/luozhiyun993/MoShot/releases/tag/v0.3.3",
        draft: Bool = false, prerelease: Bool = false, zipName: String = "MoShot-0.3.3.zip",
        zipURL: String = "https://github.com/luozhiyun993/MoShot/releases/download/v0.3.3/MoShot-0.3.3.zip",
        size: Int = 2_797_481, digest: String? = "sha256:61fcc7f7f26fcb79993f921308d349baa5f86ec5b9955952d6a3273c0db1f5f1"
    ) throws -> Data {
        var zip: [String: Any] = ["name": zipName, "browser_download_url": zipURL, "size": size, "content_type": "application/zip", "state": "uploaded"]
        zip["digest"] = digest
        let symbols: [String: Any] = [
            "name": "MoShot-0.3.3.dSYM.zip", "size": 5_957_690,
            "browser_download_url": "https://github.com/luozhiyun993/MoShot/releases/download/v0.3.3/MoShot-0.3.3.dSYM.zip",
            "digest": "sha256:a3fe0d10934eddadce887f438331004450cb6ba715bfd20974b071a115a5f1b9",
        ]
        let object: [String: Any] = [
            "tag_name": tag, "html_url": page, "draft": draft, "prerelease": prerelease, "name": "MoShot 0.3.3",
            "body": "notes", "assets": [symbols, zip],
        ]
        return try JSONSerialization.data(withJSONObject: object)
    }

    @Test func readsARelease() throws {
        let info = try #require(try UpdateChecker.parse(release(), source: .github))
        #expect(info.version == AppVersion("0.3.3"))
        #expect(info.page.absoluteString == "https://github.com/luozhiyun993/MoShot/releases/tag/v0.3.3")
        let archive = try #require(info.archive)
        #expect(archive.name == "MoShot-0.3.3.zip")
        #expect(archive.size == 2_797_481)
        #expect(archive.sha256 == "61fcc7f7f26fcb79993f921308d349baa5f86ec5b9955952d6a3273c0db1f5f1")
        #expect(archive.url.absoluteString.hasSuffix("/v0.3.3/MoShot-0.3.3.zip"))
    }

    @Test func skipsDraftsPreReleasesAndOtherTags() throws {
        #expect(try UpdateChecker.parse(release(draft: true), source: .github) == nil)
        #expect(try UpdateChecker.parse(release(prerelease: true), source: .github) == nil)
        #expect(try UpdateChecker.parse(release(tag: "nightly"), source: .github) == nil)
        #expect(try UpdateChecker.parse(release(tag: "v0.4.0-beta"), source: .github) == nil)
    }

    @Test func aReleaseWithoutACheckablePackageHasNoArchive() throws {
        // No checksum, a malformed one, another file name, a size that is no zip of MoShot.
        #expect(try UpdateChecker.parse(release(digest: nil), source: .github)?.archive == nil)
        #expect(try UpdateChecker.parse(release(digest: "sha256:1234"), source: .github)?.archive == nil)
        #expect(try UpdateChecker.parse(release(digest: "md5:61fcc7f7f26fcb79993f921308d349ba"), source: .github)?.archive == nil)
        #expect(try UpdateChecker.parse(release(zipName: "MoShot.zip"), source: .github)?.archive == nil)
        #expect(try UpdateChecker.parse(release(size: 0), source: .github)?.archive == nil)
        #expect(try UpdateChecker.parse(release(size: 3_000_000_000), source: .github)?.archive == nil)
        // The version in the name is the version of the tag.
        #expect(try UpdateChecker.parse(release(tag: "v0.3.4"), source: .github)?.archive == nil)
    }

    @Test func aDownloadFromElsewhereIsNotFollowed() throws {
        let elsewhere = [
            "https://example.com/MoShot-0.3.3.zip",
            "http://github.com/luozhiyun993/MoShot/releases/download/v0.3.3/MoShot-0.3.3.zip",
            "https://github.com/someone/MoShot/releases/download/v0.3.3/MoShot-0.3.3.zip",
            "https://github.com/luozhiyun993/MoShot/releases/download/../../../../someone/x/MoShot-0.3.3.zip",
            "https://github.com.example.com/luozhiyun993/MoShot/releases/download/v0.3.3/MoShot-0.3.3.zip",
            "file:///tmp/MoShot-0.3.3.zip",
        ]
        for address in elsewhere {
            #expect(try UpdateChecker.parse(release(zipURL: address), source: .github)?.archive == nil, "\(address)")
        }
    }

    @Test func aPageFromElsewhereIsAnError() throws {
        #expect(throws: UpdateError.self) {
            try UpdateChecker.parse(release(page: "https://example.com/releases/tag/v0.3.3"), source: .github)
        }
        #expect(throws: UpdateError.self) {
            try UpdateChecker.parse(Data("<html>rate limited</html>".utf8), source: .github)
        }
    }

    @Test func aLocalSourceAllowsLocalFiles() throws {
        let source = UpdateSource(feed: URL(fileURLWithPath: "/tmp/latest.json"), downloadPrefix: nil, pagePrefix: nil)
        let info = try #require(try UpdateChecker.parse(release(page: "file:///tmp/", zipURL: "file:///tmp/MoShot-0.3.3.zip"), source: source))
        #expect(info.archive?.url.isFileURL == true)
    }

    @Test func fetchesFromAFile() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let feed = directory.appendingPathComponent("latest.json")
        try release(page: "file:///tmp/", zipURL: "file:///tmp/MoShot-0.3.3.zip").write(to: feed)
        let source = UpdateSource(feed: feed, downloadPrefix: nil, pagePrefix: nil)
        let info = try await UpdateChecker.latest(from: source, session: URLSession(configuration: .ephemeral), currentVersion: "0.0.1")
        #expect(info?.version == AppVersion("0.3.3"))
    }

    @Test func aMissingFeedIsReportedAsOffline() async {
        let source = UpdateSource(feed: URL(fileURLWithPath: "/nonexistent/moshot/latest.json"), downloadPrefix: nil, pagePrefix: nil)
        do {
            _ = try await UpdateChecker.latest(from: source, session: URLSession(configuration: .ephemeral), currentVersion: "0.0.1")
            Issue.record("a feed that is not there gave an answer")
        } catch {
            guard case .offline = error else {
                Issue.record("expected .offline, got \(error)")
                return
            }
        }
    }
}

@Suite(.timeLimit(.minutes(1))) struct UpdateInstallerTests {
    private func archive(for file: URL, sha256: String? = nil, size: Int? = nil) throws -> ReleaseInfo.Archive {
        let length = (try FileManager.default.attributesOfItem(atPath: file.path))[.size] as? Int ?? 0
        return ReleaseInfo.Archive(
            name: file.lastPathComponent, url: file, size: size ?? length, sha256: try sha256 ?? UpdateInstaller.sha256(of: file)
        )
    }

    @Test func checksumOfAFile() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("abc.txt")
        try Data("abc".utf8).write(to: file)
        #expect(try UpdateInstaller.sha256(of: file) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func downloadKeepsAFileThatMatches() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("package.zip")
        let content = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try content.write(to: file)
        let staging = directory.appendingPathComponent("staging")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let downloaded = try await UpdateInstaller.download(
            archive(for: file), into: staging, session: URLSession(configuration: .ephemeral), userAgent: "MoShot/test"
        ) { _ in }
        #expect(try Data(contentsOf: downloaded) == content)
    }

    @Test func downloadRefusesAnotherChecksumOrSize() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("package.zip")
        try Data(repeating: 7, count: 100_000).write(to: file)
        let session = URLSession(configuration: .ephemeral)
        let wrong = [
            try archive(for: file, sha256: String(repeating: "a", count: 64)),
            try archive(for: file, size: 99_999),
            try archive(for: file, size: 100_001),
        ]
        for (index, archive) in wrong.enumerated() {
            let staging = directory.appendingPathComponent("staging-\(index)")
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            await #expect(throws: UpdateError.checksumMismatch) {
                _ = try await UpdateInstaller.download(archive, into: staging, session: session, userAgent: "MoShot/test") { _ in }
            }
        }
    }

    /// A folder that looks like an app from a distance: enough for everything but the signature.
    private func makeApp(at url: URL, identifier: String = "io.github.luozhiyun993.moshot", version: String = "1.2.3") throws {
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": identifier, "CFBundleShortVersionString": version, "CFBundleExecutable": "MoShot",
            "CFBundlePackageType": "APPL",
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        // A real program, so the folder can be signed where a test needs that.
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: contents.appendingPathComponent("MacOS/MoShot"))
    }

    private func zip(_ item: URL, to archive: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--keepParent", item.path, archive.path]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    @Test func unpackFindsTheApp() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = directory.appendingPathComponent("source/MoShot.app")
        try makeApp(at: app)
        let archive = directory.appendingPathComponent("MoShot-1.2.3.zip")
        try zip(app, to: archive)
        let unpacked = try UpdateInstaller.unpack(archive, in: directory)
        #expect(unpacked.lastPathComponent == "MoShot.app")
        #expect(FileManager.default.fileExists(atPath: unpacked.appendingPathComponent("Contents/Info.plist").path))
    }

    @Test func unpackRefusesAZipWithoutTheApp() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let other = directory.appendingPathComponent("source/Other.app")
        try makeApp(at: other)
        let archive = directory.appendingPathComponent("Other.zip")
        try zip(other, to: archive)
        #expect(invalidPackage(containing: "no MoShot.app") { _ = try UpdateInstaller.unpack(archive, in: directory) })
        let noZip = directory.appendingPathComponent("not-a-zip.zip")
        try Data("hello".utf8).write(to: noZip)
        #expect(invalidPackage(containing: "ditto") { _ = try UpdateInstaller.unpack(noZip, in: directory.appendingPathComponent("second")) })
    }

    /// A zip can carry a link named MoShot.app that points at something else on the Mac.
    @Test func unpackRefusesALinkInPlaceOfTheApp() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: source.appendingPathComponent("MoShot.app").path, withDestinationPath: "/System/Applications/Calculator.app")
        let archive = directory.appendingPathComponent("link.zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", source.path, archive.path]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(invalidPackage(containing: "no MoShot.app") { _ = try UpdateInstaller.unpack(archive, in: directory.appendingPathComponent("out")) })
    }

    /// True when `body` throws `.invalidPackage` with `text` in its detail: which check refused
    /// matters, since an unsigned folder fails the last one whatever the others do.
    private func invalidPackage(containing text: String, _ body: () throws -> Void) -> Bool {
        do {
            try body()
            return false
        } catch UpdateError.invalidPackage(let detail) {
            return detail.contains(text)
        } catch {
            return false
        }
    }

    private func requirement(_ text: String) throws -> SecRequirement {
        var requirement: SecRequirement?
        #expect(SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess)
        return try #require(requirement)
    }

    private func sign(_ app: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["--force", "--sign", "-", app.path]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    @Test func verifyAcceptsASignedAppAndRefusesItOnceChanged() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = directory.appendingPathComponent("MoShot.app")
        try makeApp(at: app)
        try Data("first".utf8).write(to: app.appendingPathComponent("Contents/Resources/note.txt"))
        try sign(app)
        let version = try #require(AppVersion("1.2.3"))
        // Any signature will do here; whose it has to be is the next test.
        let any = try requirement("identifier MoShot or identifier \"io.github.luozhiyun993.moshot\"")
        try UpdateInstaller.verify(app, bundleIdentifier: "io.github.luozhiyun993.moshot", version: version, requirement: any)

        // Signed, so these two can only be refused for the reason they name.
        #expect(invalidPackage(containing: "not com.example.other") {
            try UpdateInstaller.verify(app, bundleIdentifier: "com.example.other", version: version)
        })
        #expect(invalidPackage(containing: "version 1.2.3, not 1.2.4") {
            try UpdateInstaller.verify(app, bundleIdentifier: "io.github.luozhiyun993.moshot", version: #require(AppVersion("1.2.4")))
        })

        try Data("second".utf8).write(to: app.appendingPathComponent("Contents/Resources/note.txt"))
        #expect(invalidPackage(containing: "signature does not hold") {
            try UpdateInstaller.verify(app, bundleIdentifier: "io.github.luozhiyun993.moshot", version: version, requirement: any)
        })
    }

    @Test func verifyRefusesASignatureThatIsNotTheReleaseCertificate() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = directory.appendingPathComponent("MoShot.app")
        try makeApp(at: app)
        try sign(app)
        let version = try #require(AppVersion("1.2.3"))
        #expect(CodeSigner(of: app) == .adHoc)
        #expect(throws: UpdateError.wrongSigner) {
            try UpdateInstaller.verify(app, bundleIdentifier: "io.github.luozhiyun993.moshot", version: version)
        }
        #expect(invalidPackage(containing: "no certificate to check it against") {
            try UpdateInstaller.verify(app, bundleIdentifier: "io.github.luozhiyun993.moshot", version: version, requirement: nil)
        })
    }

    @Test func tellsWhoSignedAnApp() throws {
        #expect(CodeSigner.releaseCertificate.count == 40)
        #expect(CodeSigner.releaseRequirement != nil)
        // Signed by Apple: a certificate, but not MoShot's.
        #expect(CodeSigner(of: URL(fileURLWithPath: "/System/Applications/Calculator.app")) == .other)
        #expect(CodeSigner(of: URL(fileURLWithPath: "/nowhere/MoShot.app")) == .other)
    }

    @Test func verifyRefusesAnotherAppAnotherVersionAndNoSignature() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = directory.appendingPathComponent("MoShot.app")
        try makeApp(at: app)
        let version = try #require(AppVersion("1.2.3"))
        #expect(invalidPackage(containing: "not com.example.other") {
            try UpdateInstaller.verify(app, bundleIdentifier: "com.example.other", version: version)
        })
        #expect(invalidPackage(containing: "version 1.2.3, not 1.2.4") {
            try UpdateInstaller.verify(app, bundleIdentifier: "io.github.luozhiyun993.moshot", version: #require(AppVersion("1.2.4")))
        })
        // The right app and version, but what it holds is not what a signature covers: the
        // program in it was signed on its own, as something else.
        let apple = try requirement("anchor apple")
        #expect(invalidPackage(containing: "signature does not hold") {
            try UpdateInstaller.verify(app, bundleIdentifier: "io.github.luozhiyun993.moshot", version: version, requirement: apple)
        })
        #expect(CodeSigner(of: app) == .other)
    }

    @Test func swapPutsTheNewAppInPlaceAndKeepsTheOld() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let current = directory.appendingPathComponent("Applications/MoShot.app")
        let new = directory.appendingPathComponent("staging/new/MoShot.app")
        try makeApp(at: current, version: "1.0")
        try makeApp(at: new, version: "2.0")
        let staging = directory.appendingPathComponent("staging")

        let backup = try UpdateInstaller.swap(current: current, new: new, in: staging)
        #expect(Bundle(url: current)?.infoDictionary?["CFBundleShortVersionString"] as? String == "2.0")
        #expect(Bundle(url: backup)?.infoDictionary?["CFBundleShortVersionString"] as? String == "1.0")
        #expect(!FileManager.default.fileExists(atPath: new.path))

        #expect(UpdateInstaller.restore(current: current, backup: backup, in: staging))
        let restored = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: current.appendingPathComponent("Contents/Info.plist")), format: nil
        ) as? [String: Any]
        #expect(restored?["CFBundleShortVersionString"] as? String == "1.0")
        #expect(!FileManager.default.fileExists(atPath: backup.path))
    }

    @Test func aFailedSwapLeavesTheOldAppWhereItWas() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let current = directory.appendingPathComponent("Applications/MoShot.app")
        try makeApp(at: current, version: "1.0")
        let missing = directory.appendingPathComponent("staging/new/MoShot.app")
        #expect(throws: UpdateError.self) {
            try UpdateInstaller.swap(current: current, new: missing, in: directory.appendingPathComponent("staging"))
        }
        #expect(FileManager.default.fileExists(atPath: current.appendingPathComponent("Contents/Info.plist").path))
    }

    /// What a volume that cannot exchange two items gets: two moves, and back again.
    @Test func swapAndRestoreAlsoWorkInTwoMoves() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let current = directory.appendingPathComponent("Applications/MoShot.app")
        let new = directory.appendingPathComponent("staging/new/MoShot.app")
        try makeApp(at: current, version: "1.0")
        try makeApp(at: new, version: "2.0")
        let staging = directory.appendingPathComponent("staging")
        func version(at url: URL) throws -> String? {
            let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")), format: nil)
            return (plist as? [String: Any])?["CFBundleShortVersionString"] as? String
        }

        let backup = try UpdateInstaller.swap(current: current, new: new, in: staging, inOneStep: false)
        #expect(try version(at: current) == "2.0")
        #expect(try version(at: backup) == "1.0")
        #expect(backup.path.hasPrefix(staging.appendingPathComponent("old").path))
        #expect(!FileManager.default.fileExists(atPath: new.path))

        #expect(UpdateInstaller.restore(current: current, backup: backup, in: staging, inOneStep: false))
        #expect(try version(at: current) == "1.0")
        #expect(!FileManager.default.fileExists(atPath: backup.path))
    }

    @Test func restoreSaysSoWhenTheOldAppIsGone() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let current = directory.appendingPathComponent("Applications/MoShot.app")
        try makeApp(at: current, version: "2.0")
        let staging = directory.appendingPathComponent("staging")
        let missing = staging.appendingPathComponent("old/MoShot.app")
        #expect(!UpdateInstaller.restore(current: current, backup: missing, in: staging))
    }

    @Test func anAppThatCouldNotBePutBackIsKeptElsewhere() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let backup = directory.appendingPathComponent("staging/old/MoShot.app")
        try makeApp(at: backup, version: "1.0")
        let safe = directory.appendingPathComponent("Previous Version")
        // An older one from another time makes way.
        try makeApp(at: safe.appendingPathComponent("MoShot.app"), version: "0.5")

        let kept = UpdateInstaller.keep(backup, in: safe)
        #expect(kept == safe.appendingPathComponent("MoShot.app"))
        #expect(Bundle(url: kept)?.infoDictionary?["CFBundleShortVersionString"] as? String == "1.0")
        #expect(!FileManager.default.fileExists(atPath: backup.path))
        // Nothing to move: the answer is where it was said to be.
        #expect(UpdateInstaller.keep(backup, in: safe) == backup)
    }

    @Test func aFolderWithSomethingElseInItIsNotRemoved() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = directory.appendingPathComponent(UpdateInstaller.stagingPrefix + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("new"), withIntermediateDirectories: true)
        try Data("zip".utf8).write(to: folder.appendingPathComponent("download.zip"))
        #expect(UpdateInstaller.isStagingFolder(folder.path))
        try Data("mine".utf8).write(to: folder.appendingPathComponent("thesis.txt"))
        #expect(!UpdateInstaller.isStagingFolder(folder.path))
        #expect(!UpdateInstaller.removeStagingFolder(at: folder.path))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("thesis.txt").path))
        try FileManager.default.removeItem(at: folder.appendingPathComponent("thesis.txt"))
        #expect(UpdateInstaller.removeStagingFolder(at: folder.path))
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func onlyAFolderOfAnUpdateIsRemoved() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let staging = directory.appendingPathComponent(UpdateInstaller.stagingPrefix + UUID().uuidString)
        let other = directory.appendingPathComponent("Documents")
        let lookalike = directory.appendingPathComponent(UpdateInstaller.stagingPrefix + "Documents")
        for folder in [staging, other, lookalike] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        #expect(!UpdateInstaller.removeStagingFolder(at: other.path))
        #expect(!UpdateInstaller.removeStagingFolder(at: lookalike.path))
        #expect(!UpdateInstaller.removeStagingFolder(at: staging.path + "/../Documents"))
        #expect(FileManager.default.fileExists(atPath: other.path))
        #expect(FileManager.default.fileExists(atPath: lookalike.path))
        #expect(UpdateInstaller.removeStagingFolder(at: staging.path))
        #expect(!FileManager.default.fileExists(atPath: staging.path))
        // The folder around it is not the system's own, so it stays.
        #expect(FileManager.default.fileExists(atPath: directory.path))
    }

    @Test func reasonsNotToReplaceTheRunningCopy() throws {
        let directory = temporaryDirectory()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.appendingPathComponent("locked").path)
            try? FileManager.default.removeItem(at: directory)
        }
        let app = directory.appendingPathComponent("MoShot.app")
        try makeApp(at: app)
        let archive = ReleaseInfo.Archive(name: "MoShot-2.0.0.zip", url: URL(fileURLWithPath: "/tmp/x.zip"), size: 1, sha256: "")
        let page = URL(fileURLWithPath: "/tmp")
        let version = try #require(AppVersion("2.0"))
        let release = ReleaseInfo(version: version, page: page, archive: archive)

        #expect(UpdateInstaller.blocker(for: app, release: release, signer: .release) == nil)
        #expect(UpdateInstaller.blocker(for: app, release: release, signer: .adHoc) == nil)
        #expect(UpdateInstaller.blocker(for: app, release: release, signer: .other) == .ownSignature)
        #expect(UpdateInstaller.blocker(
            for: app, release: ReleaseInfo(version: version, page: page, archive: nil), signer: .release
        ) == .noArchive)
        let translocated = URL(fileURLWithPath: "/private/var/folders/ab/T/AppTranslocation/1234/d/MoShot.app")
        #expect(UpdateInstaller.blocker(for: translocated, release: release, signer: .release) == .translocated)

        let locked = directory.appendingPathComponent("locked")
        try makeApp(at: locked.appendingPathComponent("MoShot.app"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        #expect(UpdateInstaller.blocker(for: locked.appendingPathComponent("MoShot.app"), release: release, signer: .release) == .folderNotWritable)
    }
}

@Suite struct ScreenRecordingAccessTests {
    @Test func isLostOnlyToAChangeOfSignature() {
        // The update from 0.3.4 or earlier, which did not write down who held the permission.
        #expect(PermissionManager.accessWasLost(hadAccess: true, holder: nil, running: .release))
        #expect(PermissionManager.accessWasLost(hadAccess: true, holder: .adHoc, running: .release))
        // From one release to the next it stays: whoever is without it switched it off.
        #expect(!PermissionManager.accessWasLost(hadAccess: true, holder: .release, running: .release))
        // Every ad-hoc signed build is another one to macOS.
        #expect(PermissionManager.accessWasLost(hadAccess: true, holder: .adHoc, running: .adHoc))
        #expect(!PermissionManager.accessWasLost(hadAccess: false, holder: nil, running: .release))
        #expect(!PermissionManager.accessWasLost(hadAccess: false, holder: nil, running: .adHoc))
    }
}

@Suite struct MicrophoneCheckTests {
    @Test func asksOnlyWhenTheSwitchIsOnAndNobodyWasAsked() {
        #expect(PermissionManager.microphoneCheck(wanted: true, status: .notDetermined) == .ask)
        #expect(PermissionManager.microphoneCheck(wanted: true, status: .authorized) == .nothing)
        #expect(PermissionManager.microphoneCheck(wanted: true, status: .denied) == .turnOff)
        #expect(PermissionManager.microphoneCheck(wanted: true, status: .restricted) == .turnOff)
        for status in [AVAuthorizationStatus.notDetermined, .authorized, .denied, .restricted] {
            #expect(PermissionManager.microphoneCheck(wanted: false, status: status) == .nothing)
        }
    }
}
