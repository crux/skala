#!/bin/bash
# Usage: dist.sh VERSION    a release: dist/<APP_NAME>-VERSION.dmg
#        dist.sh dev        the dev channel: dist/<APP_NAME>-dev.dmg
# Builds the app and packs it into a drag-install DMG with a .sha256 file
# next to it. The dev app has its own identity, so it installs next to
# the released one (build-app.sh). Overwrites an existing DMG of the same
# name; deletes nothing else.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib.sh
load_env release.env

CHANNEL=${1:?usage: dist.sh VERSION | dev}
# The bundles for DMGs go to their own folder, so the local app stays as it is.
export BUILD_DIR=build/dist
mkdir -p dist
if [ "$CHANNEL" = dev ]; then
	bash scripts/build-app.sh "" dev
	bash scripts/make-dmg.sh "$BUILD_DIR/$APP_NAME Dev.app" "$APP_NAME (dev)" "dist/$APP_NAME-dev.dmg"
else
	bash scripts/build-app.sh "$CHANNEL"
	bash scripts/make-dmg.sh "$BUILD_DIR/$APP_NAME.app" "$APP_NAME" "dist/$APP_NAME-$CHANNEL.dmg"
fi
