#!/bin/bash
# Builds a release MoShot.app, dist/MoShot-<version>.zip and dist/MoShot-<version>.dSYM.zip.
# With one of the settings below the files are named MoShot-<version>-local instead.
#
#   scripts/build-app.sh                 universal release build, signed with the release certificate
#   NATIVE_ONLY=1 scripts/build-app.sh   current architecture only (faster)
#   SIGN_IDENTITY=- scripts/build-app.sh ad-hoc signed, for anyone without that certificate
#
# The version comes from MARKETING_VERSION in project.yml.
#
# Releases are signed with MoShot's own self-signed certificate, "MoShot Signing". macOS ties the
# Screen Recording permission to the certificate, so it lasts across updates; an ad-hoc signature
# changes with every build and loses it. The certificate is in the maintainer's login keychain, its
# fingerprint in MoShot/Update/CodeSigner.swift: installed copies refuse an update without it, so
# anything signed otherwise is for local use and must not be published.
#
# The dSYM holds the debug information that is stripped from the app. scripts/symbolicate.sh
# uses it to turn the addresses in a user's crash report back into functions and line numbers,
# which only works with the dSYM of that exact build: keep it with every release.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(sed -nE 's/^ *MARKETING_VERSION: *"?([^"]+)"?$/\1/p' project.yml | head -1)"
RELEASE_CERT="$(sed -nE 's/^ *static let releaseCertificate = "([0-9a-f]{40})"$/\1/p' MoShot/Update/CodeSigner.swift)"
[[ -n "$RELEASE_CERT" ]] || { echo "no release certificate in MoShot/Update/CodeSigner.swift" >&2; exit 1; }
# The certificate is named by its fingerprint: another one could have the same name.
SIGN_IDENTITY="${SIGN_IDENTITY:-$RELEASE_CERT}"
# Asked before the build, which takes a while. Never falls back to an ad-hoc signature on its own.
# Not in the "valid" list: macOS does not trust a self-signed certificate, and need not to sign with it.
IDENTITIES="$(security find-identity -p codesigning)"
if [[ "$SIGN_IDENTITY" == "$RELEASE_CERT" ]] && ! grep -qi "$RELEASE_CERT" <<<"$IDENTITIES"; then
    echo "the certificate \"MoShot Signing\" ($RELEASE_CERT) is not in the keychain." >&2
    echo "Import its backup, or build an ad-hoc signed app for yourself with SIGN_IDENTITY=-" >&2
    exit 1
fi
# Built outside the repository, at the same place on every machine: the compiler records the
# build folder in the debug information, and this one says nothing about who built it.
DERIVED="/private/tmp/moshot-release"
APP="$DERIVED/Build/Products/Release/MoShot.app"
DSYM="$DERIVED/Build/Products/Release/MoShot.app.dSYM"

ARCH_SETTINGS=(ONLY_ACTIVE_ARCH=YES)
if [[ -z "${NATIVE_ONLY:-}" ]]; then
    ARCH_SETTINGS=(ONLY_ACTIVE_ARCH=NO "ARCHS=arm64 x86_64")
fi

xcodegen generate --quiet
rm -rf "$DERIVED"
# Debug info goes into the dSYM and is stripped from the app, and source paths are recorded
# relative to the repository, so the build machine's paths stay out of both. Signing is redone
# below, after stripping, so that Config/Local.xcconfig never leaks a personal identity into a release.
xcodebuild -project MoShot.xcodeproj -scheme MoShot -configuration Release \
    -derivedDataPath "$DERIVED" \
    "${ARCH_SETTINGS[@]}" \
    DEBUG_INFORMATION_FORMAT=dwarf-with-dsym \
    SWIFT_SERIALIZE_DEBUGGING_OPTIONS=NO \
    "OTHER_SWIFT_FLAGS=\$(inherited) -file-prefix-map $PWD=. -file-compilation-dir ." \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
    build 2>&1 | grep -E "error:|BUILD (SUCCEEDED|FAILED)" || true
[[ -d "$APP" ]] || { echo "build failed: $APP is missing" >&2; exit 1; }
[[ -d "$DSYM" ]] || { echo "build failed: $DSYM is missing" >&2; exit 1; }
# Notes for relinking the debug info, full of this machine's paths; symbolication does not use them.
rm -rf "$DSYM/Contents/Resources/Relocations"

strip -x "$APP/Contents/MacOS/MoShot" 2>/dev/null
codesign --force --options runtime --timestamp=none \
    --entitlements MoShot/MoShot.entitlements \
    --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict "$APP"
SIGN_NOTE="release certificate, fine to publish"
# Only what may be published gets the name of a release, so a local build never takes its place.
NAME="MoShot-${VERSION}"
ARCHS="$(lipo -archs "$APP/Contents/MacOS/MoShot")"
if ! codesign --verify --strict --all-architectures -R="certificate leaf = H\"$RELEASE_CERT\"" "$APP" 2>/dev/null; then
    SIGN_NOTE="NOT THE RELEASE CERTIFICATE, keep it on this machine"
    [[ "$SIGN_IDENTITY" != "$RELEASE_CERT" ]] || { echo "the app is not signed with the release certificate" >&2; exit 1; }
    NAME="MoShot-${VERSION}-local"
elif [[ " $ARCHS " != *" arm64 "* || " $ARCHS " != *" x86_64 "* ]]; then
    SIGN_NOTE="release certificate, but NOT FOR EVERY MAC, keep it on this machine"
    NAME="MoShot-${VERSION}-local"
fi
ZIP="dist/${NAME}.zip"
DSYM_ZIP="dist/${NAME}.dSYM.zip"

mkdir -p dist
rm -f "$ZIP" "$DSYM_ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
ditto -c -k --keepParent "$DSYM" "$DSYM_ZIP"

# A dSYM that still names this machine or its user is for local use only.
DSYM_NOTE="no local paths, fine to publish"
if LC_ALL=C grep -rqa -e "$HOME" -e "/Users/$(id -un)" "$DSYM" "$APP"; then
    DSYM_NOTE="CONTAINS LOCAL PATHS, keep it on this machine"
fi

echo "app:     $APP"
echo "archs:   $ARCHS"
echo "signed:  $SIGN_NOTE"
echo "zip:     $ZIP ($(du -h "$ZIP" | cut -f1 | tr -d ' '))"
echo "sha256:  $(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
echo "dsym:    $DSYM_ZIP ($(du -h "$DSYM_ZIP" | cut -f1 | tr -d ' '), $DSYM_NOTE)"
echo "uuids:   $(dwarfdump --uuid "$APP/Contents/MacOS/MoShot" | awk '{print $2, $3}' | paste -sd' ' -)"
