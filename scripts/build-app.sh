#!/bin/bash
# Builds a release MoShot.app and dist/MoShot-<version>.zip.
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
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(sed -nE 's/^ *MARKETING_VERSION: *"?([^"]+)"?$/\1/p' project.yml | head -1)"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
DERIVED="build/release"
APP="$DERIVED/Build/Products/Release/MoShot.app"
ZIP="dist/MoShot-${VERSION}.zip"

ARCH_SETTINGS=(ONLY_ACTIVE_ARCH=YES)
if [[ -z "${NATIVE_ONLY:-}" ]]; then
    ARCH_SETTINGS=(ONLY_ACTIVE_ARCH=NO "ARCHS=arm64 x86_64")
fi

xcodegen generate --quiet
rm -rf "$DERIVED"
# No debug info, so the build machine's paths stay out of the binary. Signing is redone below,
# after stripping, so that Config/Local.xcconfig never leaks a personal identity into a release.
xcodebuild -project MoShot.xcodeproj -scheme MoShot -configuration Release \
    -derivedDataPath "$DERIVED" \
    "${ARCH_SETTINGS[@]}" \
    GCC_GENERATE_DEBUGGING_SYMBOLS=NO \
    DEBUG_INFORMATION_FORMAT=dwarf \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
    build 2>&1 | grep -E "error:|BUILD (SUCCEEDED|FAILED)" || true
[[ -d "$APP" ]] || { echo "build failed: $APP is missing" >&2; exit 1; }

strip -x "$APP/Contents/MacOS/MoShot" 2>/dev/null
codesign --force --options runtime --timestamp=none \
    --entitlements MoShot/MoShot.entitlements \
    --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict "$APP"

mkdir -p dist
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

echo "app:     $APP"
echo "archs:   $(lipo -archs "$APP/Contents/MacOS/MoShot")"
echo "zip:     $ZIP ($(du -h "$ZIP" | cut -f1 | tr -d ' '))"
echo "sha256:  $(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
