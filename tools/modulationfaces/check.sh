#!/bin/sh
# Native modulation-face geometry/gestures and frozen response on Linux (without UIKit).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"$swiftc" -Onone -whole-module-optimization -o "$work/check" "$app/Graphics/DrawList.swift" "$app/Engine/StereoFieldTap.swift" "$app"/Model/NativeFace*.swift "$app/Model/NativeModulationResponse.swift" "$here/main.swift"
"$work/check" "${MODULATION_PICTURES:-$work}"
