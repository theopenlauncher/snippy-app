#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Builds the release zip and its signed appcast.xml, ready to attach to a GitHub release.
# Uploads nothing. See "Releasing" in README.md.
#
#   scripts/release.sh            version comes from Config/Snippy.xcconfig,
#                                 notes from docs/releases/v<version>.md

set -euo pipefail
cd "$(dirname "$0")/.."

REPO_URL="https://github.com/theopenlauncher/snippy-app"
KEY_ACCOUNT="xyz.elipseday.snippy"
DERIVED="build/ReleaseDerivedData"

fail() { echo "error: $*" >&2; exit 1; }
plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist"; }

VERSION=$(sed -n 's/^MARKETING_VERSION = //p' Config/Snippy.xcconfig)
TAG="v$VERSION"
NOTES="docs/releases/$TAG.md"
OUT="build/release/$TAG"
[ -f "$NOTES" ] || fail "write the release notes first: $NOTES"

echo "Building Snippy $VERSION…"
mkdir -p build
LOG="build/release-build.log"
xcodebuild -project Snippy.xcodeproj -scheme Snippy -configuration Release \
    -destination "generic/platform=macOS" -derivedDataPath "$DERIVED" clean build >"$LOG" 2>&1 \
    || { tail -30 "$LOG" >&2; fail "build failed, full log in $LOG"; }

APP="$DERIVED/Build/Products/Release/Snippy.app"
TOOLS="$DERIVED/SourcePackages/artifacts/sparkle/Sparkle/bin"
codesign --verify --deep --strict "$APP"
[ "$(plist "$APP" CFBundleShortVersionString)" = "$VERSION" ] || fail "built app has the wrong version"
ARCHS=$(lipo -archs "$APP/Contents/MacOS/Snippy")
[[ "$ARCHS" == *arm64* && "$ARCHS" == *x86_64* ]] || fail "the app is not universal (found: $ARCHS)"
[ "$("$TOOLS/generate_keys" --account "$KEY_ACCOUNT" -p)" = "$(plist "$APP" SUPublicEDKey)" ] \
    || fail "the update key in your Keychain doesn't match SUPublicEDKey in Config/Info.plist"

rm -rf "$OUT"
mkdir -p "$OUT"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/Snippy-$VERSION.zip"
cp "$NOTES" "$OUT/Snippy-$VERSION.md"
"$TOOLS/generate_appcast" --account "$KEY_ACCOUNT" --embed-release-notes --maximum-deltas 0 \
    --download-url-prefix "$REPO_URL/releases/download/$TAG/" \
    --link "$REPO_URL" --full-release-notes-url "$REPO_URL/releases" "$OUT"
rm "$OUT/Snippy-$VERSION.md"
grep -q 'sparkle:edSignature' "$OUT/appcast.xml" || fail "appcast.xml has no update signature"

cat <<EOF

Ready in $OUT:
  Snippy-$VERSION.zip
  appcast.xml   (signed: don't edit it, run this script again instead)

Attach both files, with these names, to the GitHub release tagged $TAG and mark it as the latest
release, not a pre-release. Or, after pushing the commit to main:

  gh release create $TAG $OUT/Snippy-$VERSION.zip $OUT/appcast.xml --target main --latest \\
      --title "Snippy $TAG" --notes-file $NOTES
EOF
