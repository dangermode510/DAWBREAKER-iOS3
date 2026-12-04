#!/bin/sh
# Draws the vectorscope's three views from the iPad view's own layout and drawing code
# (Engine/StereoFieldTap.swift) fed a stereo test song, as PNGs: tools/stereofield/render.sh
# <out dir> [stereo|mono|wide|left]. Needs swiftc, python3 with PIL and node with playwright.
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
out=$(cd "${1:-.}" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$here/render.swift" "$work/main.swift"
${SWIFTC:-swiftc} -O -o "$work/render" "$app/Engine/StereoFieldTap.swift" "$work/main.swift"
"$work/render" "$out" "${2:-stereo}"
python3 -I "$here/render.py" "$out"
node "$here/shot.js" "$out"
