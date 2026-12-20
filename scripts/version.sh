#!/bin/bash
# Usage: version.sh
# Prints the version of a build that is not a release, from git: the last
# release tag, the commits since it and the commit, for example
# 0.1.0-3-g9c5473e. Before the first release: 0.0.0-g<commit>. A changed
# working tree adds -dirty. Releases get their version from the tag instead.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib.sh
load_env release.env

if described=$(git describe --tags --match "${TAG_PREFIX}v[0-9]*" --dirty 2>/dev/null); then
	echo "${described#"${TAG_PREFIX}"v}"
else
	dirty=""
	git diff-index --quiet HEAD -- || dirty="-dirty"
	echo "0.0.0-g$(git rev-parse --short HEAD)$dirty"
fi
