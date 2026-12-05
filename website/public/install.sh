#!/bin/bash
# Installs the latest Inès into /Applications and opens it.
#   curl -fsSL https://project-ines.thisismyn07.workers.dev/install.sh | bash
set -euo pipefail

DMG_URL="https://github.com/rit3zh/Ines/releases/latest/download/Ines.dmg"
BUNDLE_ID="prod-ine-s.Ine-s"
APP="/Applications/Inès.app"

if [[ "$(uname -m)" != "arm64" ]]; then
	echo "Inès needs a Mac with Apple silicon." >&2
	exit 1
fi

IFS=. read -r major minor _ <<<"$(sw_vers -productVersion).0"
if (( major < 27 || (major == 27 && minor < 2) )); then
	echo "Inès needs macOS 27.2 or later. This Mac has $(sw_vers -productVersion)." >&2
	exit 1
fi

TMP="$(mktemp -d)"
MOUNT="$TMP/mount"
trap 'hdiutil detach -quiet "$MOUNT" 2>/dev/null || true; rm -rf "$TMP"' EXIT

echo "Downloading Inès…"
curl -fL --progress-bar "$DMG_URL" -o "$TMP/Ines.dmg"

echo "Installing to Applications…"
mkdir -p "$MOUNT"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$MOUNT" "$TMP/Ines.dmg"
SRC=("$MOUNT"/*.app)
[[ -d "${SRC[0]}" ]] || { echo "The download didn't contain Inès.app." >&2; exit 1; }

osascript -e "quit app id \"$BUNDLE_ID\"" 2>/dev/null || true
rm -rf "$APP"
ditto "${SRC[0]}" "$APP"
# Drop quarantine (no Gatekeeper prompt) and any other stray attributes the copy picked up.
xattr -cr "$APP" 2>/dev/null || true

echo "Done. Opening Inès. Look for it in your menu bar."
open "$APP"
