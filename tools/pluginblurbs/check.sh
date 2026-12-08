#!/bin/sh
# What each Audio FX and MIDI FX does (Catalog/PluginBlurbs.swift) on Linux (no Xcode): lengths
# that fit the tile, plain wording, Audio Unit tags. Usage: tools/pluginblurbs/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${1:-swiftc}
OUT=$(mktemp -d)
"$SWIFTC" -O "$APP/Catalog/PluginBlurbs.swift" "$here/main.swift" -o "$OUT/pluginblurbs"
"$OUT/pluginblurbs"
