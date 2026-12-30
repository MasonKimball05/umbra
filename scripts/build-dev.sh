#!/bin/bash
# Builds Umbra Dev, puts it in /Applications and opens it. It runs beside the real Umbra, with its own name, icon,
# settings and links, and never touches the real one's. Usage: scripts/build-dev.sh [--fresh] [--no-open]
# --fresh starts it as new, with the setup screens. Its old settings go to the Trash.
set -euo pipefail
cd "$(dirname "$0")/.."
fresh= opens=1
for word in "$@"; do case $word in --fresh) fresh=1 ;; --no-open) opens= ;; *) echo "Usage: scripts/build-dev.sh [--fresh] [--no-open]"; exit 1 ;; esac; done
name="Umbra Dev" id=com.masonkimball.Umbra.dev
app="/Applications/$name.app" data="$HOME/Library/Application Support/$name"

UMBRA_DEV=1 scripts/build-mac.sh debug

# Only this one, by its whole path, and as if you had quit it.
running() { pgrep -f "^$app/Contents/MacOS/Umbra( |\$)" || true; }
for pid in $(running); do kill "$pid"; done
for _ in $(seq 50); do [ -z "$(running)" ] && break; sleep 0.1; done
[ -z "$(running)" ] || { echo "$name is still open. Quit it, then run this again."; exit 1; }

if [ -n "$fresh" ]; then
    [ ! -e "$data" ] || mv "$data" "$HOME/.Trash/$name settings $(date +%Y-%m-%d-%H%M%S)"
    defaults delete "$id" > /dev/null 2>&1 || true
fi
if [ -e "$app" ] && [ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist" 2> /dev/null)" != "$id" ]; then echo "$app is another app, so it's left alone."; exit 1; fi
rm -rf "$app"
ditto "dist/$name.app" "$app"
rm -rf "dist/$name.app"
echo "$app"
[ -z "$opens" ] || open "$app"
