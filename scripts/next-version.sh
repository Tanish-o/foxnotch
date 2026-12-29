#!/bin/bash
# Prints the version the next release gets, or nothing if the app hasn't
# changed since the last one.
#
# MARKETING_VERSION in Config/FoxNotch.xcconfig is the first version of a
# series. Once it is released, each release adds one to the last number
# (0.0.1, 0.0.2, …). Raise it (e.g. to 0.1.0) to start a new series.
set -euo pipefail
cd "$(dirname "$0")/.."

BASE=$(sed -n 's/^MARKETING_VERSION = //p' Config/FoxNotch.xcconfig)
SERIES=${BASE%.*}
LAST=$(git tag --list "v$SERIES.*" --sort=-v:refname | head -1)
if [[ -z "$LAST" ]]; then echo "$BASE"; exit; fi
git diff --quiet "$LAST" HEAD -- FoxNotch FoxNotch.xcodeproj Config && exit
PATCH=$((${LAST##*.} + 1))
FIRST=${BASE##*.}
echo "$SERIES.$((PATCH > FIRST ? PATCH : FIRST))"
