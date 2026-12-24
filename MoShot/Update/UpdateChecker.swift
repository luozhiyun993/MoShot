import Foundation

/// A version such as "0.3.4", compared number by number.
struct AppVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    let numbers: [Int]

    /// Reads "0.3.4" and a tag such as "v0.3.4". Anything that is not plain numbers between dots is
    /// not a version MoShot installs, a pre-release tag such as "0.4.0-beta" included.
    init?(_ text: String) {
        var text = Substring(text.trimmingCharacters(in: .whitespaces))
        if text.first == "v" || text.first == "V" {
            text = text.dropFirst()
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 4 else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 6, part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber),
                  let number = Int(part)
            else { return nil }
            numbers.append(number)
        }
        // "0.3" and "0.3.0" are the same version.
        while numbers.count > 1, numbers.last == 0 {
            numbers.removeLast()
        }
        self.numbers = numbers
    }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        for index in 0..<max(lhs.numbers.count, rhs.numbers.count) {
            let left = index < lhs.numbers.count ? lhs.numbers[index] : 0
            let right = index < rhs.numbers.count ? rhs.numbers[index] : 0
            if left != right {
                return left < right
            }
        }
        return false
    }

    var description: String {
        (numbers + Array(repeating: 0, count: max(0, 3 - numbers.count))).map(String.init).joined(separator: ".")
    }

    /// The version of the running app.
    static var current: AppVersion? {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap(AppVersion.init)
    }
}

/// What a release on GitHub offers.
struct ReleaseInfo: Equatable, Sendable {
    /// The zip that holds the app, with the checksum GitHub computed when it was uploaded.
    struct Archive: Equatable, Sendable {
        var name: String
        var url: URL
        var size: Int
        /// Lowercase hexadecimal.
        var sha256: String
    }

    var version: AppVersion
    /// The release notes in the browser.
    var page: URL
    /// `nil` when the release has no zip MoShot could check; the page is then the only way.
    var archive: Archive?
}

enum UpdateError: Error, Equatable {
    case offline(String)
    case rateLimited
    case unexpectedAnswer(String)
    case checksumMismatch
    case invalidPackage(String)
    /// The package is a MoShot, but someone else signed it.
    case wrongSigner
    case cannotReplace(String)
    case cannotLaunch(String)
    /// The update failed and the app could not be put back either: the path is where it is kept.
    case stranded(String)

    /// What the user reads.
    func message(version: AppVersion?) -> String {
        switch self {
        case .offline(let reason): L10n.updateOffline(reason)
        case .rateLimited: L10n.updateRateLimited
        case .unexpectedAnswer: L10n.updateUnexpectedAnswer
        case .checksumMismatch: L10n.updateChecksumMismatch
        case .invalidPackage: L10n.updateInvalidPackage(version?.description ?? "")
        case .wrongSigner: L10n.updateWrongSigner(version?.description ?? "")
        case .cannotReplace(let reason): L10n.updateCannotReplace(reason)
        case .cannotLaunch(let reason): L10n.updateCannotLaunch(reason)
        case .stranded(let path): L10n.updateStranded(path)
        }
    }

    /// What the log reads: the same in every language, with the detail the user is spared.
    var logText: String {
        switch self {
        case .offline(let reason): "could not reach the server: \(reason)"
        case .rateLimited: "the server is limiting requests"
        case .unexpectedAnswer(let detail): "unexpected answer: \(detail)"
        case .checksumMismatch: "the download does not match the published checksum"
        case .invalidPackage(let detail): "invalid package: \(detail)"
        case .wrongSigner: "the package is not signed with the release certificate"
        case .cannotReplace(let reason): "could not replace the app: \(reason)"
        case .cannotLaunch(let reason): "could not launch the new version: \(reason)"
        case .stranded(let path): "the previous app could not be put back; it is kept in \(Log.tidy(path))"
        }
    }
}

/// Where MoShot learns about releases. Everything it reads from there is checked against this
/// before it is used: a release that points anywhere else is not followed.
struct UpdateSource: Equatable, Sendable {
    var feed: URL
    /// The start of every address a download or a release page may have. `nil` allows any address,
    /// which only the debug feed from a local file uses.
    var downloadPrefix: String?
    var pagePrefix: String?

    static let github = UpdateSource(
        feed: URL(string: "https://api.github.com/repos/luozhiyun993/MoShot/releases/latest")!,
        downloadPrefix: "https://github.com/luozhiyun993/MoShot/releases/download/",
        pagePrefix: "https://github.com/luozhiyun993/MoShot/releases/"
    )

    /// All releases, for when the latest one cannot be shown.
    static let releasesPage = URL(string: "https://github.com/luozhiyun993/MoShot/releases")!
}

/// Reads the latest release from GitHub.
enum UpdateChecker {
    private struct Release: Decodable {
        struct Asset: Decodable {
            var name: String
            var browser_download_url: String
            var size: Int?
            var digest: String?
        }

        var tag_name: String
        var html_url: String
        var draft: Bool?
        var prerelease: Bool?
        var assets: [Asset]?
    }

    /// GitHub's answer for one release.
    /// - Returns: `nil` for a release MoShot does not offer: a draft, a pre-release, or one whose
    ///   tag is not a plain version.
    static func parse(_ data: Data, source: UpdateSource) throws(UpdateError) -> ReleaseInfo? {
        let release: Release
        do {
            release = try JSONDecoder().decode(Release.self, from: data)
        } catch {
            throw .unexpectedAnswer("not a release: \(error.localizedDescription)")
        }
        guard release.draft != true, release.prerelease != true, let version = AppVersion(release.tag_name) else {
            return nil
        }
        guard let page = address(release.html_url, startingWith: source.pagePrefix) else {
            throw .unexpectedAnswer("the release page is somewhere unexpected")
        }
        // Exactly the name `scripts/build-app.sh` gives the zip; the dSYM zip sits next to it.
        let name = "MoShot-\(version).zip"
        var archive: ReleaseInfo.Archive?
        if let asset = release.assets?.first(where: { $0.name == name }),
           let url = address(asset.browser_download_url, startingWith: source.downloadPrefix),
           let size = asset.size, size > 0, size <= UpdateInstaller.largestArchive,
           let sha256 = checksum(asset.digest) {
            archive = ReleaseInfo.Archive(name: name, url: url, size: size, sha256: sha256)
        }
        return ReleaseInfo(version: version, page: page, archive: archive)
    }

    private static func address(_ text: String, startingWith prefix: String?) -> URL? {
        guard let url = URL(string: text) else { return nil }
        guard let prefix else { return url }
        // Compared after parsing, so that "…/releases/download/../../x" does not pass as a prefix.
        guard url.scheme == "https", url.absoluteString.hasPrefix(prefix), !url.path.contains("/../"),
              !url.path.hasSuffix("/.."), url.user == nil
        else { return nil }
        return url
    }

    /// "sha256:<64 hexadecimal digits>" as GitHub gives it.
    private static func checksum(_ digest: String?) -> String? {
        guard let digest, digest.hasPrefix("sha256:") else { return nil }
        let value = digest.dropFirst("sha256:".count).lowercased()
        guard value.count == 64, value.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return value
    }

    /// Asks for the latest release. The request carries the app's version in the user agent and
    /// nothing else about this Mac or its user.
    static func latest(from source: UpdateSource, session: URLSession, currentVersion: String) async throws(UpdateError) -> ReleaseInfo? {
        var request = URLRequest(url: source.feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("MoShot/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw .offline(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            let exhausted = http.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0"
            if http.statusCode == 429 || (http.statusCode == 403 && exhausted) {
                throw .rateLimited
            }
            // A repository without any release answers 404: nothing newer, not an error.
            if http.statusCode == 404 {
                return nil
            }
            throw .unexpectedAnswer("HTTP \(http.statusCode)")
        }
        return try parse(data, source: source)
    }
}
