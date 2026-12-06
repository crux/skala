#!/bin/bash
# Usage: icon-preview.sh
# Renders packaging/macos/AppIcon.icon with Apple's own renderer (ictool,
# part of Xcode) in light and dark appearance, then opens both images.
# This replaces the preview of the Icon Composer app: edit the SVG layers
# and icon.json as text, then run this script.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib.sh

ictool="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
[ -x "$ictool" ] || die "ictool not found: $ictool"

mkdir -p build
for rendition in Default Dark; do
	"$ictool" packaging/macos/AppIcon.icon --export-image \
		--output-file "build/icon-$rendition.png" \
		--platform macOS --rendition "$rendition" \
		--width 512 --height 512 --scale 1 >/dev/null
done
open build/icon-Default.png build/icon-Dark.png
