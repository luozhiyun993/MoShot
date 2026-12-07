import Foundation

/// Builds the link that opens a new GitHub issue with the version, the system and the latest
/// crash already filled in. Nothing is sent: the user reads the page, attaches the diagnostics
/// package and submits it themselves.
enum IssueReporter {
    static let repository = "luozhiyun993/MoShot"
    /// Field names here are the `id`s in `.github/ISSUE_TEMPLATE/bug_report.yml`.
    static let template = "bug_report.yml"
    /// Browsers and GitHub both give up on very long links.
    static let maxLength = 6000

    static func url(version: String, system: String, crash: CrashSummary?) -> URL {
        // The stack is the long part: show less of it until the link fits, then leave it out.
        for frames in [12, 8, 5, 3, 0] {
            var fields = [("template", template)]
            if let crash, !crash.exception.isEmpty {
                fields.append(("title", "Crash: \(crash.exception)"))
            }
            fields.append(("version", version))
            fields.append(("system", system))
            if let crash, frames > 0 {
                fields.append(("crash", crash.text(maxFrames: frames)))
            }
            let query = fields.map { "\($0.0)=\(encode($0.1))" }.joined(separator: "&")
            let link = "https://github.com/\(repository)/issues/new?\(query)"
            if link.count <= maxLength || frames == 0, let url = URL(string: link) {
                return url
            }
        }
        return URL(string: "https://github.com/\(repository)/issues/new")!
    }

    /// Everything but letters, digits and `-._~` is escaped; a bare `+` would arrive as a space.
    private static func encode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        // `alphanumerics` covers letters of every script; only ASCII may stay as it is.
        let ascii = CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(127))
        return value.addingPercentEncoding(withAllowedCharacters: allowed.intersection(ascii)) ?? ""
    }
}
