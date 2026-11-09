#!/bin/sh
# Plug-in lists by type, then category (Model/PluginFolders.swift) on Linux (no Xcode): folder
# order, A to Z inside a folder, empty folders left out, unknown categories last, menu titles,
# and which Library ids count as Danger Audio for search. Usage: tools/pluginfolders/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${1:-swiftc}
OUT=$(mktemp -d)
"$SWIFTC" -O "$APP/Model/PluginFolders.swift" "$here/main.swift" -o "$OUT/pluginfolders"
"$OUT/pluginfolders"
