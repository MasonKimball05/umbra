#!/bin/bash
# Builds dist/Umbra.app. Usage: scripts/build-mac.sh [debug|release]
set -euo pipefail
cd "$(dirname "$0")/.."
config=${1:-release}
version=$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' Sources/UmbraCore/AI.swift)
swift build -c "$config" --product UmbraMac
swift build -c "$config" --product umbra-mcp
bin=$(swift build -c "$config" --show-bin-path)
app=dist/Umbra.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/UmbraMac" "$app/Contents/MacOS/Umbra"
cp "$bin/umbra-mcp" "$app/Contents/MacOS/umbra-mcp"
# SwiftTerm brings its own resources, where it has any.
for bundle in "$bin"/*.bundle; do [ -e "$bundle" ] && cp -R "$bundle" "$app/Contents/Resources/"; done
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
cp -R Resources/Umbra.icns Resources/icons "$app/Contents/Resources/"
# Only for this Mac: a Developer ID would be needed to give it to others.
codesign --force --sign - "$app/Contents/MacOS/umbra-mcp" "$app" 2>/dev/null
echo "$app"
