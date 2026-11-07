#!/bin/sh
# Mixer plug-in slots on Linux (no Xcode): the chain order rule (moves pack the loaded slots,
# other zones untouched), the uniform rows every strip of a mixer gets, and the slot stack's
# heights in both themes (Model/PluginSlotRules.swift). Usage: tools/pluginslots/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${1:-swiftc}
OUT=$(mktemp -d)
"$SWIFTC" -O "$APP/Model/PluginSlotRules.swift" "$here/main.swift" -o "$OUT/pluginslots"
"$OUT/pluginslots"
