#!/bin/sh
# Danger Audio's own apps built in (Model/AppStateConvert.swift) on Linux (no Xcode): an old
# song's Red Clip, Console E and 500 RACK app AUv3 state read into the built-in plug-ins' state
# (knobs, power, preset name, 500 RACK modules in order, mute / solo out of circuit, racks the
# Efx Rack can't play the same are left alone). Usage: tools/builtinapps/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${1:-swiftc}
OUT=$(mktemp -d)
# Only ParameterID (with its keyed-JSON conformance, as in the app) / ParameterValues from the parameter map (the rest needs the modules).
{ echo "import Foundation"; awk '/^struct ParameterID/,/^}/' "$APP/Catalog/ParameterMap.swift"; grep '^extension ParameterID: CodingKeyRepresentable' "$APP/Catalog/ParameterMap.swift"; grep '^typealias ParameterValues' "$APP/Catalog/ParameterMap.swift"; } > "$OUT/ids.swift"
"$SWIFTC" -O "$APP/Model/AppStateConvert.swift" "$OUT/ids.swift" "$here/main.swift" -o "$OUT/builtinapps"
"$OUT/builtinapps"
