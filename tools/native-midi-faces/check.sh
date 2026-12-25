#!/bin/sh
# Exercise real native MIDI face scene, touch/HUD descriptors, MidiActivity, and CONTROL timing.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
EXTRA="$app/Graphics/DrawList.swift $app/Engine/StereoFieldTap.swift $app/Model/NativeMidiFace.swift $(printf '%s ' "$app"/Model/NativeFace*.swift)" MAIN="$here/main.swift" exec sh "$here/../dspsession/check.sh"
