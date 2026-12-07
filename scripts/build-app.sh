#!/bin/bash
# Builds a release MoShot.app, dist/MoShot-<version>.zip and dist/MoShot-<version>.dSYM.zip.
#
#   scripts/build-app.sh                 universal release build, ad-hoc signed
#   NATIVE_ONLY=1 scripts/build-app.sh   current architecture only (faster)
#   SIGN_IDENTITY="Developer ID Application: ..." scripts/build-app.sh
#
# The version comes from MARKETING_VERSION in project.yml.
#
# The app is ad-hoc signed by default: it runs anywhere, but macOS ties the Screen Recording
# permission to the exact build, so it is asked again after every update. Set SIGN_IDENTITY
# to a Developer ID to avoid that.
#
# The dSYM holds the debug information that is stripped from the app. scripts/symbolicate.sh
# uses it to turn the addresses in a user's crash report back into functions and line numbers,
# which only works with the dSYM of that exact build: keep it with every release.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(sed -nE 's/^ *MARKETING_VERSION: *"?([^"]+)"?$/\1/p' project.yml | head -1)"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
# Built outside the repository, at the same place on every machine: the compiler records the
# build folder in the debug information, and this one says nothing about who built it.
DERIVED="/private/tmp/moshot-release"
APP="$DERIVED/Build/Products/Release/MoShot.app"
DSYM="$DERIVED/Build/Products/Release/MoShot.app.dSYM"
ZIP="dist/MoShot-${VERSION}.zip"
DSYM_ZIP="dist/MoShot-${VERSION}.dSYM.zip"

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
echo "archs:   $(lipo -archs "$APP/Contents/MacOS/MoShot")"
echo "zip:     $ZIP ($(du -h "$ZIP" | cut -f1 | tr -d ' '))"
echo "sha256:  $(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
echo "dsym:    $DSYM_ZIP ($(du -h "$DSYM_ZIP" | cut -f1 | tr -d ' '), $DSYM_NOTE)"
echo "uuids:   $(dwarfdump --uuid "$APP/Contents/MacOS/MoShot" | awk '{print $2, $3}' | paste -sd' ' -)"
