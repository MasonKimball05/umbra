#!/bin/bash
# On Ubuntu 26.04: builds dist/umbra_<version>_<arch>.deb. Usage: scripts/build-linux.sh
# Needs Swift 6.2 or newer and libvte-2.91-gtk4-dev. The package itself needs neither.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' Sources/UmbraCore/AI.swift)
arch=$(dpkg --print-architecture)
for product in umbra umbra-mcp; do swift build -c release --static-swift-stdlib --product $product; done
bin=$(swift build -c release --static-swift-stdlib --show-bin-path)
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
chmod 755 "$root"
install -Dm755 -s "$bin/umbra" "$root/usr/bin/umbra"
install -Dm755 -s "$bin/umbra-mcp" "$root/usr/bin/umbra-mcp"
install -Dm644 Resources/com.masonkimball.Umbra.desktop -t "$root/usr/share/applications"
install -Dm644 Resources/icons/earthshine.png "$root/usr/share/icons/hicolor/512x512/apps/com.masonkimball.Umbra.png"
install -Dm644 Resources/icons/*.png -t "$root/usr/share/umbra/icons"
install -Dm644 CHANGELOG.md -t "$root/usr/share/umbra"
install -Dm644 LICENSE "$root/usr/share/doc/umbra/copyright"
install -Dm644 .build/checkouts/SwiftTerm/LICENSE "$root/usr/share/doc/umbra/SwiftTerm-LICENSE"
mkdir "$root/DEBIAN"
cat > "$root/DEBIAN/control" <<C
Package: umbra
Version: $version
Architecture: $arch
Maintainer: Mason Kimball
Section: utils
Priority: optional
Depends: libgtk-4-1 (>= 4.22), libvte-2.91-gtk4-0 (>= 0.84), libglib2.0-0t64, libpango-1.0-0, libcairo2, libc6, libgcc-s1, libstdc++6, openssh-client, adwaita-icon-theme
Suggests: tailscale
Description: Terminal with notes from your AI
 Terminals on this computer and over SSH, files between your devices, and a
 panel where an AI can suggest commands and follow along.
C
mkdir -p dist
dpkg-deb --root-owner-group --build "$root" "dist/umbra_${version}_$arch.deb"
