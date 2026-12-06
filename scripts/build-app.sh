#!/bin/bash
# Usage: build-app.sh VERSION [BUILD]
# Builds the Swift package in release mode and wraps the binary into
# build/<APP_NAME>.app, then seals the bundle with an ad-hoc signature.
#   BUILD  CFBundleVersion (default: VERSION)
# Uses APP_NAME and BUNDLE_ID from release.env, packaging/macos/Info.plist,
# packaging/macos/AppIcon.icon and stations.example.json. Overwrites the
# files of an existing bundle.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib.sh
load_env release.env

VERSION=${1:?usage: build-app.sh VERSION [BUILD]}
BUILD=${2:-$VERSION}
APP="build/$APP_NAME.app"

swift build -c release --product "$APP_NAME"
bin="$(swift build -c release --show-bin-path)/$APP_NAME"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$bin" "$APP/Contents/MacOS/$APP_NAME"
cp packaging/macos/Info.plist "$APP/Contents/Info.plist"
cp stations.example.json "$APP/Contents/Resources/"

plist="$APP/Contents/Info.plist"
pb() { /usr/libexec/PlistBuddy -c "$1" "$plist"; }
# Single quotes inside the command keep values with spaces in one piece.
pb "Set :CFBundleName '$APP_NAME'"
pb "Set :CFBundleDisplayName '$APP_NAME'"
pb "Set :CFBundleIdentifier '$BUNDLE_ID'"
pb "Set :CFBundleExecutable '$APP_NAME'"
pb "Set :CFBundleShortVersionString '$VERSION'"
pb "Set :CFBundleVersion '$BUILD'"

# App icon: actool compiles the layered .icon into Assets.car plus an
# AppIcon.icns fallback, and writes the plist keys that point to them.
icon_plist="$(mktemp -d)/icon.plist"
xcrun actool packaging/macos/AppIcon.icon \
	--compile "$APP/Contents/Resources" \
	--app-icon AppIcon \
	--platform macosx --target-device mac \
	--minimum-deployment-target "$(pb 'Print :LSMinimumSystemVersion')" \
	--output-partial-info-plist "$icon_plist" \
	--errors --warnings --output-format human-readable-text >/dev/null
pb "Merge $icon_plist"

# Seal the bundle after the last edit.
codesign --force --sign - "$APP"
echo "==> $APP ($VERSION)"
