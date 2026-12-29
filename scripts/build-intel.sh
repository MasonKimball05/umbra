#!/bin/bash
# On the Mac: builds the Intel/AMD Ubuntu package on the mini and brings it back to dist/. Usage: scripts/build-intel.sh [--test]
# The mini has that kind of processor, so nothing is emulated. (Emulating it in Docker here used about 7 of 10 cores.)
# --test runs the tests there first. The mini needs Swift and libvte-2.91-gtk4-dev, and runs the build through
# `heavy` when it's there, so its desktop and hosted apps go first. UMBRA_BUILD_HOST picks another computer.
set -euo pipefail
cd "$(dirname "$0")/.."
host=${UMBRA_BUILD_HOST:-mini}
dir=.cache/umbra-build   # in the home folder there; .build stays between runs, so the next one is quick
version=$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' Sources/UmbraCore/AI.swift)
deb=umbra_${version}_amd64.deb
ssh "$host" "mkdir -p $dir && rm -rf $dir/dist"
rsync -a --delete --exclude /.build --exclude /dist --exclude /spikes --exclude /docs --exclude .DS_Store ./ "$host:$dir/"
ssh "$host" bash -s -- "$dir" "${1:-}" <<'THERE'
set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"
cd "$1"
heavy=(); command -v heavy > /dev/null && heavy=(heavy)
[[ $(dpkg --print-architecture) == amd64 ]] || { echo "This computer isn't Intel/AMD."; exit 1; }
if [[ ${2:-} == --test ]]; then "${heavy[@]}" swift test < /dev/null; fi
"${heavy[@]}" scripts/build-linux.sh < /dev/null
THERE
mkdir -p dist
scp -q "$host:$dir/dist/$deb" "dist/$deb.new"
mv "dist/$deb.new" "dist/$deb"
echo "dist/$deb"
