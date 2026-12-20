#!/bin/bash
# Usage: publish-dev.sh
# Replaces the rolling pre-release "dev" with dist/<APP_NAME>-dev.dmg and
# its .sha256. Runs in CI on every push to the release branch, with
# GH_TOKEN set. The dev tag belongs to CI: never push it by hand, and
# switch off "push all tags" in Git clients such as Fork.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib.sh
load_env release.env

dmg="dist/$APP_NAME-dev.dmg"
[ -f "$dmg" ] || die "missing $dmg; run make dmg-dev first"
commit=$(git rev-parse HEAD)

notes=$(mktemp)
{
	echo "The newest build of \`${RELEASE_BRANCH:-main}\`, for testing. It installs as **$APP_NAME (dev)** next to $APP_NAME, with its own settings, and shares \`~/.config/skala\` with it. Run one of them at a time."
	echo
	echo "Version \`$(bash scripts/version.sh)\`, commit \`${commit:0:7}\`: $(git log -1 --pretty=%s)"
} > "$notes"

gh release delete dev --yes --cleanup-tag >/dev/null 2>&1 || true
gh release create dev \
	--prerelease \
	--title "$NAME dev" \
	--target "$commit" \
	--notes-file "$notes" \
	"$dmg" "$dmg.sha256"
echo "==> dev release: ${commit:0:7}"
