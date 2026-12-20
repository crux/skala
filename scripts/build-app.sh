#!/bin/bash
# Usage: build-app.sh [VERSION] [CHANNEL]
# Builds the Swift package in release mode and wraps the binary into
# build/<APP_NAME>.app, then seals the bundle with an ad-hoc signature.
#   VERSION  CFBundleShortVersionString. Empty: the version from git
#            (version.sh), as for local and dev builds.
#   CHANNEL  dev: the identity of the dev channel, which installs next to
#            the released app: "<APP_NAME> (dev)", <BUNDLE_ID>.dev, in
#            build/<APP_NAME> Dev.app. Its settings and its log are its own.
# CFBundleVersion is the number of commits, so every build counts up.
# BUILD_DIR (environment, default build) is where the bundle goes; the DMG
# builds use their own folder, so they do not replace the local app.
# Uses APP_NAME and BUNDLE_ID from release.env, packaging/macos/Info.plist,
# packaging/macos/AppIcon.icon and stations.example.json. Overwrites the
# files of an existing bundle.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib.sh
load_env release.env

VERSION=${1:-$(bash scripts/version.sh)}
CHANNEL=${2:-}
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
OUT=${BUILD_DIR:-build}
SHOWN=$APP_NAME
ID=$BUNDLE_ID
APP="$OUT/$APP_NAME.app"
if [ "$CHANNEL" = dev ]; then
	SHOWN="$APP_NAME (dev)"
	ID="$BUNDLE_ID.dev"
	APP="$OUT/$APP_NAME Dev.app"
fi

swift build -c release --product "$APP_NAME"
bin="$(swift build -c release --show-bin-path)/$APP_NAME"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$bin" "$APP/Contents/MacOS/$APP_NAME"
cp packaging/macos/Info.plist "$APP/Contents/Info.plist"
cp stations.example.json "$APP/Contents/Resources/"

plist="$APP/Contents/Info.plist"
pb() { /usr/libexec/PlistBuddy -c "$1" "$plist"; }
# Single quotes inside the command keep values with spaces in one piece.
pb "Set :CFBundleName '$SHOWN'"
pb "Set :CFBundleDisplayName '$SHOWN'"
pb "Set :CFBundleIdentifier '$ID'"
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
