#!/bin/bash
# Usage: make-dmg.sh APP_PATH VOLNAME OUTPUT_DMG
# Builds a drag-install DMG: the app next to an /Applications link.
# Writes OUTPUT_DMG.sha256 next to it. Works in a fresh temp folder;
# nothing is deleted.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib.sh

APP=${1:?usage: make-dmg.sh APP_PATH VOLNAME OUTPUT_DMG}
VOLNAME=${2:?usage: make-dmg.sh APP_PATH VOLNAME OUTPUT_DMG}
OUT=${3:?usage: make-dmg.sh APP_PATH VOLNAME OUTPUT_DMG}

stage=$(mktemp -d)
app_name=$(basename "$APP")
ditto "$APP" "$stage/$app_name"

# Re-seal before packaging. Edits after signing (for example patching
# Info.plist) break the ad-hoc seal; a quarantined download then reports
# "damaged and can't be opened" on Apple Silicon. A fresh ad-hoc signature
# brings back the normal "unidentified developer -> Open Anyway" path.
codesign --force --deep --sign - "$stage/$app_name"

ln -s /Applications "$stage/Applications"
hdiutil create -quiet -volname "$VOLNAME" -srcfolder "$stage" -ov -format UDZO "$OUT"
sha256_file "$OUT"
echo "==> $OUT"
