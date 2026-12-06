#!/bin/bash
# Usage: install.sh
# Copies build/<APP_NAME>.app to ~/Applications. A running Skala quits
# first, because macOS can kill an app whose files change under it.
# Afterwards the new copy starts again if Skala was running before.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib.sh
load_env release.env

target="$HOME/Applications/$APP_NAME.app"
was_running=0
if pgrep -x "$APP_NAME" >/dev/null; then
	was_running=1
	osascript -e "quit app id \"$BUNDLE_ID\""
	for _ in $(seq 50); do
		pgrep -x "$APP_NAME" >/dev/null || break
		sleep 0.2
	done
	! pgrep -x "$APP_NAME" >/dev/null || die "$APP_NAME did not quit"
fi

mkdir -p "$HOME/Applications"
ditto "build/$APP_NAME.app" "$target"
echo "==> $target"

if [ "$was_running" = 1 ]; then open "$target"; fi
