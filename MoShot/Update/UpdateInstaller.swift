import CryptoKit
import Foundation
import Security

/// Downloads a release, checks it and puts it where the running app is.
///
/// Nothing here touches the user interface: every step works on the files it is given, so the
/// steps can be tested in a temporary folder.
enum UpdateInstaller {
    /// A release zip is a few megabytes. Anything far beyond that is not one.
    static let largestArchive = 200_000_000

    // MARK: - Whether this copy can replace itself

    /// Why the running copy is not replaced in place; the release page is offered instead.
    enum Blocker: Equatable, Sendable {
        /// Signed with a certificate, which a development build is. The release is ad-hoc signed:
        /// putting it in place would change the signature and lose permissions that would have stayed.
        case ownSignature
        /// macOS runs a quarantined app that was never moved from a read-only copy elsewhere.
        case translocated
        case folderNotWritable
        /// The release has no zip with a checksum.
        case noArchive
    }

    static func blocker(for bundle: URL, release: ReleaseInfo, isAdHocSigned: Bool) -> Blocker? {
        if release.archive == nil {
            return .noArchive
        }
        if bundle.path.contains("/AppTranslocation/") {
            return .translocated
        }
        if !isAdHocSigned {
            return .ownSignature
        }
        let manager = FileManager.default
        if !manager.isWritableFile(atPath: bundle.deletingLastPathComponent().path) || !manager.isWritableFile(atPath: bundle.path) {
            return .folderNotWritable
        }
        return nil
    }

    /// Whether the app at `bundle` carries an ad-hoc signature, as the released builds do.
    /// `false` also when it has no signature that can be read.
    static func isAdHocSigned(_ bundle: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code else { return false }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let flags = (information as? [String: Any])?[kSecCodeInfoFlags as String] as? UInt32
        else { return false }
        return flags & SecCodeSignatureFlags.adhoc.rawValue != 0
    }

    // MARK: - Download

    /// A folder for the download, the unpacked app and the app that is replaced. It is on the
    /// volume the app is on, so that putting the new app in place is a rename.
    static func makeStagingFolder(for bundle: URL) throws(UpdateError) -> URL {
        let manager = FileManager.default
        do {
            let base = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: bundle, create: true)
            let folder = base.appendingPathComponent(stagingPrefix + UUID().uuidString, isDirectory: true)
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        } catch {
            throw .cannotReplace(error.localizedDescription)
        }
    }

    static let stagingPrefix = "MoShotUpdate-"

    /// Downloads the archive into `folder` and checks its size and checksum on the way.
    /// - Parameter progress: called with 0…1 as the bytes arrive.
    static func download(
        _ archive: ReleaseInfo.Archive, into folder: URL, session: URLSession, userAgent: String,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        var request = URLRequest(url: archive.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let destination = folder.appendingPathComponent("download.zip")
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle: FileHandle
        do {
            handle = try FileHandle(forWritingTo: destination)
        } catch {
            throw UpdateError.cannotReplace(error.localizedDescription)
        }
        defer { try? handle.close() }

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch let error as CancellationError {
            throw error
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw UpdateError.offline(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw UpdateError.unexpectedAnswer("HTTP \(http.statusCode) for the download")
        }

        var hash = SHA256()
        var buffer = Data()
        buffer.reserveCapacity(chunk)
        var received = 0
        var reported = 0.0
        func flush() throws {
            hash.update(data: buffer)
            do {
                try handle.write(contentsOf: buffer)
            } catch {
                // A full disk is not a network problem.
                throw UpdateError.cannotReplace(error.localizedDescription)
            }
            buffer.removeAll(keepingCapacity: true)
            let fraction = min(Double(received) / Double(archive.size), 1)
            if fraction - reported >= 0.01 || fraction == 1 {
                reported = fraction
                progress(fraction)
            }
        }
        do {
            for try await byte in bytes {
                buffer.append(byte)
                received += 1
                // More than was announced is not the file that was announced.
                guard received <= archive.size else { throw UpdateError.checksumMismatch }
                if buffer.count >= chunk {
                    try flush()
                    try Task.checkCancellation()
                }
            }
            try flush()
        } catch let error as UpdateError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw UpdateError.offline(error.localizedDescription)
        }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard received == archive.size, digest == archive.sha256 else {
            try? FileManager.default.removeItem(at: destination)
            throw UpdateError.checksumMismatch
        }
        return destination
    }

    private static let chunk = 1 << 16

    /// The SHA-256 of a file, in lowercase hexadecimal.
    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Unpack and check

    /// Unpacks the zip into a new folder inside `folder`.
    /// - Returns: the app found in it.
    static func unpack(_ zip: URL, in folder: URL) throws(UpdateError) -> URL {
        let target = folder.appendingPathComponent("new", isDirectory: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", zip.path, target.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            throw .invalidPackage("ditto did not start: \(error.localizedDescription)")
        }
        // A few megabytes take a moment. Without a limit, a ditto that hangs would leave the
        // row on "Installing…" with no way out.
        guard finished.wait(timeout: .now() + unpackLimit) == .success else {
            process.terminate()
            throw .invalidPackage("ditto did not finish in \(Int(unpackLimit)) s")
        }
        guard process.terminationStatus == 0 else {
            throw .invalidPackage("ditto ended with \(process.terminationStatus)")
        }
        let app = target.appendingPathComponent("MoShot.app", isDirectory: true)
        let values = try? app.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values?.isDirectory == true, values?.isSymbolicLink != true else {
            throw .invalidPackage("no MoShot.app in the zip")
        }
        return app
    }

    private static let unpackLimit: TimeInterval = 120

    /// Checks that the unpacked app is the MoShot that was announced and that its signature holds.
    static func verify(_ app: URL, bundleIdentifier: String, version: AppVersion) throws(UpdateError) {
        guard let bundle = Bundle(url: app), let info = bundle.infoDictionary else {
            throw .invalidPackage("no Info.plist")
        }
        guard bundle.bundleIdentifier == bundleIdentifier else {
            throw .invalidPackage("it is \(bundle.bundleIdentifier ?? "nothing"), not \(bundleIdentifier)")
        }
        guard let found = (info["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init), found == version else {
            throw .invalidPackage("it is version \(info["CFBundleShortVersionString"] as? String ?? "?"), not \(version)")
        }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else {
            throw .invalidPackage("the signature cannot be read")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        let status = SecStaticCodeCheckValidity(code, flags, nil)
        guard status == errSecSuccess else {
            throw .invalidPackage("the signature does not hold (\(status))")
        }
    }

    // MARK: - Replace

    /// Puts `new` where the app at `current` is and keeps the replaced app in `folder`.
    ///
    /// Where the volume can, the two change places in one step, so there is no moment without an
    /// app at `current`. Otherwise it takes two moves, and if the second fails the first is undone.
    /// - Returns: where the replaced app now is.
    /// - Throws: `.stranded` when the replaced app could not be put back; it is then still in `folder`,
    ///   which must not be removed.
    /// - Parameter inOneStep: false only in tests, to take the way of a volume that cannot exchange.
    @discardableResult
    static func swap(current: URL, new: URL, in folder: URL, inOneStep: Bool = true) throws(UpdateError) -> URL {
        let manager = FileManager.default
        let backup = folder.appendingPathComponent("old", isDirectory: true).appendingPathComponent(current.lastPathComponent)
        do {
            try manager.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            throw .cannotReplace(error.localizedDescription)
        }
        if inOneStep, exchange(new, current) {
            // The replaced app is now where the new one was.
            return (try? manager.moveItem(at: new, to: backup)) != nil ? backup : new
        }
        do {
            try manager.moveItem(at: current, to: backup)
        } catch {
            throw .cannotReplace(error.localizedDescription)
        }
        do {
            try manager.moveItem(at: new, to: current)
        } catch {
            let reason = error.localizedDescription
            do {
                try manager.moveItem(at: backup, to: current)
            } catch {
                throw .stranded(backup.path)
            }
            throw .cannotReplace(reason)
        }
        return backup
    }

    /// Undoes `swap`: the new app goes back into the folder and the replaced one returns.
    /// - Returns: false when the replaced app could not be put back. It is then still at `backup`,
    ///   and `folder` must not be removed.
    @discardableResult
    static func restore(current: URL, backup: URL, in folder: URL, inOneStep: Bool = true) -> Bool {
        let manager = FileManager.default
        let rejected = folder.appendingPathComponent("rejected", isDirectory: true).appendingPathComponent(current.lastPathComponent)
        try? manager.createDirectory(at: rejected.deletingLastPathComponent(), withIntermediateDirectories: true)
        if inOneStep, exchange(backup, current) {
            try? manager.moveItem(at: backup, to: rejected)
            return true
        }
        do {
            if manager.fileExists(atPath: current.path) {
                try manager.moveItem(at: current, to: rejected)
            }
            try manager.moveItem(at: backup, to: current)
            return true
        } catch {
            return false
        }
    }

    /// Makes two items change places in one step. False where the volume cannot do that.
    private static func exchange(_ first: URL, _ second: URL) -> Bool {
        renamex_np(first.path, second.path, UInt32(RENAME_SWAP)) == 0
    }

    /// Moves an app that could not be put back out of the temporary folder, which the system
    /// empties sooner or later, into `directory`.
    /// - Returns: where the app now is: in `directory`, or still at `backup` if it could not be moved.
    static func keep(_ backup: URL, in directory: URL) -> URL {
        let manager = FileManager.default
        let kept = directory.appendingPathComponent(backup.lastPathComponent)
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            if manager.fileExists(atPath: kept.path) {
                try manager.removeItem(at: kept)
            }
            try manager.moveItem(at: backup, to: kept)
            return kept
        } catch {
            return backup
        }
    }

    /// Whether `path` is a folder `removeStagingFolder` removes: named like the ones this code
    /// makes, and with nothing in it that this code does not put there. The path comes from the
    /// preferences, and nothing else there is to be trusted with a deletion.
    static func isStagingFolder(_ path: String) -> Bool {
        let folder = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        guard folder.lastPathComponent.hasPrefix(stagingPrefix),
              UUID(uuidString: String(folder.lastPathComponent.dropFirst(stagingPrefix.count))) != nil,
              let contents = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
        else { return false }
        return Set(contents).isSubset(of: stagingContents)
    }

    private static let stagingContents: Set<String> = ["download.zip", "new", "old", "rejected", ".DS_Store"]

    /// Removes what an update left behind, if it is a folder this code made.
    /// - Returns: true when there was such a folder and it is gone now.
    @discardableResult
    static func removeStagingFolder(at path: String) -> Bool {
        guard isStagingFolder(path) else { return false }
        let folder = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        let manager = FileManager.default
        try? manager.removeItem(at: folder)
        guard !manager.fileExists(atPath: folder.path) else { return false }
        // The system made the folder around it for this one purpose; an empty one is of no use.
        let parent = folder.deletingLastPathComponent()
        if parent.lastPathComponent.hasPrefix("NSIRD_"), (try? manager.contentsOfDirectory(atPath: parent.path))?.isEmpty == true {
            try? manager.removeItem(at: parent)
        }
        return true
    }
}
