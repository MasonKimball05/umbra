#!/bin/bash
# Checks that the app and CHANGELOG.md have this version, and prints the release's words. Usage: scripts/release-notes.sh 1.2.0
set -euo pipefail
cd "$(dirname "$0")/.."
wanted=${1:?Which version?}
version=$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' Sources/UmbraCore/AI.swift)
[ "$version" = "$wanted" ] || { echo "The tag says $wanted, but the app is $version (Sources/UmbraCore/AI.swift)." >&2; exit 1; }
changes=$(awk -v heading="## $wanted" '$0 == heading { on = 1; next } /^## / { on = 0 } on' CHANGELOG.md)
[ -n "${changes//[[:space:]]/}" ] || { echo "CHANGELOG.md has nothing under \"## $wanted\"." >&2; exit 1; }
cat <<N
## What's New
$changes

## Installing
**Mac (macOS 26 or newer, Apple silicon):** download Umbra-$wanted.zip, open it and move Umbra to Applications.

**Ubuntu 26.04:** download the package for your processor (amd64 for Intel and AMD, arm64 for ARM), then run \`sudo apt install ./umbra_${wanted}_amd64.deb\` in the folder it's in.

From then on, Umbra tells you about new versions and updates itself.

<!-- needs macOS $(sed -n 's:.*LSMinimumSystemVersion</key><string>\(.*\)</string>.*:\1:p' Resources/Info.plist) -->
N
