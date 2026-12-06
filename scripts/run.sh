#!/bin/bash
# Usage: run.sh
# Quits a running copy of the app, then runs build/<APP_NAME>.app in the
# foreground. The app's log streams to the terminal. Ctrl-C quits both.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib.sh
load_env release.env

pkill -x "$APP_NAME" 2>/dev/null || true

/usr/bin/log stream --style compact --level debug --predicate "subsystem == \"$BUNDLE_ID\"" &
logger=$!
trap 'kill $logger 2>/dev/null' EXIT

"build/$APP_NAME.app/Contents/MacOS/$APP_NAME"
