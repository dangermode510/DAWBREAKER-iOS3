#!/bin/sh
# Help bubbles (Catalog/HelpText.swift) on Linux (no Xcode): every key with a help tag and every
# ? key's window has words, every named shortcut is a real row of UI/Shortcuts.swift, the words
# fit the bubble and read as plain sentences, and the bubble never leaves the screen.
# Plug-in help comes from the catalogs: the app's self-test (R HELP TIPS) checks it.
# Usage: tools/helptips/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${1:-swiftc}
OUT=$(mktemp -d)
python3 -I "$here/scan.py" "$APP" > "$OUT/used.swift"
"$SWIFTC" -O "$APP/Catalog/HelpText.swift" "$OUT/used.swift" "$here/main.swift" -o "$OUT/helptips"
"$OUT/helptips"
