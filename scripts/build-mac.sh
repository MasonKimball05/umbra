#!/bin/bash
# Builds dist/Umbra.app. Usage: scripts/build-mac.sh [debug|release]
# UMBRA_DEV makes dist/Umbra Dev.app instead, as scripts/build-dev.sh does.
# UMBRA_SIGN names a Developer ID to sign it with, for giving it to others.
set -euo pipefail
cd "$(dirname "$0")/.."
config=${1:-release}
version=$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' Sources/UmbraCore/AI.swift)
swift build -c "$config" --product UmbraMac
swift build -c "$config" --product umbra-mcp
bin=$(swift build -c "$config" --show-bin-path)
app="dist/Umbra${UMBRA_DEV:+ Dev}.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/UmbraMac" "$app/Contents/MacOS/Umbra"
cp "$bin/umbra-mcp" "$app/Contents/MacOS/umbra-mcp"
# SwiftTerm brings its own resources, where it has any.
for bundle in "$bin"/*.bundle; do [ -e "$bundle" ] && cp -R "$bundle" "$app/Contents/Resources/"; done
cp .build/checkouts/SwiftTerm/LICENSE "$app/Contents/Resources/SwiftTerm License.txt"
sed "s/VERSION/$version/" Resources/Info.plist > "$app/Contents/Info.plist"
if [ ! -e Resources/Umbra.icns ] || [ scripts/icons.swift -nt Resources/Umbra.icns ]; then
    set=$(mktemp -d)/Umbra.iconset
    mkdir "$set"
    swiftc -O scripts/icons.swift -o "$set/../draw"
    for size in 16 32 128 256 512; do
        "$set/../draw" earthshine "$set/icon_${size}x${size}.png" $size
        "$set/../draw" earthshine "$set/icon_${size}x${size}@2x.png" $((size * 2))
    done
    iconutil -c icns "$set" -o Resources/Umbra.icns
    cp "$set/icon_256x256.png" Resources/umbra.png
    mkdir -p Resources/icons
    for look in $(sed -n 's/^    ("\([a-z]*\)", .*/\1/p' scripts/icons.swift); do "$set/../draw" "$look" "Resources/icons/$look.png" 512; done
fi
cp -R Resources/Umbra.icns Resources/icons CHANGELOG.md "$app/Contents/Resources/"
if [ -n "${UMBRA_DEV:-}" ]; then
    # Another app to macOS, so the real one's settings, links and permissions stay its own.
    change() { /usr/libexec/PlistBuddy -c "Set $1 $2" "$app/Contents/Info.plist"; }
    change CFBundleName "Umbra Dev"
    change CFBundleDisplayName "Umbra Dev"
    change CFBundleIdentifier com.masonkimball.Umbra.dev
    change CFBundleURLTypes:0:CFBundleURLName "Umbra Dev"
    change CFBundleURLTypes:0:CFBundleURLSchemes:0 umbra-dev
    set=$(mktemp -d)/Umbra.iconset
    mkdir "$set"
    swiftc scripts/icons.swift -o "$set/../draw"
    for size in 16 32 128 256 512; do
        "$set/../draw" dev "$set/icon_${size}x${size}.png" $size
        "$set/../draw" dev "$set/icon_${size}x${size}@2x.png" $((size * 2))
    done
    iconutil -c icns "$set" -o "$app/Contents/Resources/Umbra.icns"
fi
if [ -n "${UMBRA_SIGN:-}" ] && [ -z "${UMBRA_DEV:-}" ]; then
    # For others, with a Developer ID: what's inside first, then the app.
    codesign --force --options runtime --timestamp --sign "$UMBRA_SIGN" "$app/Contents/MacOS/umbra-mcp"
    codesign --force --options runtime --timestamp --entitlements Resources/Umbra.entitlements --sign "$UMBRA_SIGN" "$app"
    codesign --verify --strict --deep "$app"
else
    # Only for this Mac. It can't update itself.
    codesign --force --sign - "$app/Contents/MacOS/umbra-mcp" "$app" 2>/dev/null
fi
echo "$app"
