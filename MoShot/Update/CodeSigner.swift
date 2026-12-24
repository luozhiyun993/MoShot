import Foundation
import Security

/// Who signed a copy of MoShot. It decides whether macOS keeps the permissions of that copy when it
/// is replaced, and whether MoShot may replace it.
enum CodeSigner: String, Sendable {
    /// No certificate: releases up to 0.3.4 and builds from source. macOS ties the permissions to
    /// that one build.
    case adHoc
    /// MoShot's own certificate, which releases are signed with. macOS ties the permissions to the
    /// certificate, so they carry over to the next release.
    case release
    /// Another certificate, such as a developer's own, or a signature that cannot be read.
    case other

    /// The SHA-1 fingerprint of the certificate releases are signed with, the form in which a code
    /// requirement names a certificate. `scripts/build-app.sh` reads it from this line.
    ///
    /// Copies that are already installed only accept an update signed with the certificate they
    /// know. To change it, first publish a version that accepts both, still signed with this one, and
    /// leave it as the latest release for a long time: MoShot only looks at the latest release, so
    /// whoever skips that version refuses the ones after it and has to download by hand.
    static let releaseCertificate = "86ca6fd34fe10f0fc3ebc9fda8b0fd7dda47b8ff"

    /// What the signature of a release has to satisfy. `nil` only if the text above is not a fingerprint.
    static var releaseRequirement: SecRequirement? {
        var requirement: SecRequirement?
        let text = "certificate leaf = H\"\(releaseCertificate)\""
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess else { return nil }
        return requirement
    }

    /// Reads who signed the app at `bundle`. This looks at the signature only; whether the files
    /// still match it is what `UpdateInstaller.verify` checks.
    init(of bundle: URL) {
        self = .other
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code else { return }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let flags = (information as? [String: Any])?[kSecCodeInfoFlags as String] as? UInt32
        else { return }
        if flags & SecCodeSignatureFlags.adhoc.rawValue != 0 {
            self = .adHoc
        } else if let requirement = Self.releaseRequirement,
                  SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSBasicValidateOnly), requirement) == errSecSuccess {
            self = .release
        }
    }

    /// The copy that is running.
    static let running = CodeSigner(of: Bundle.main.bundleURL)
}
