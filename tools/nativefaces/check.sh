#!/bin/sh
# The native plug-in faces (Model/NativeFace*.swift, UI/NativeFaceView.swift) on Linux, no Xcode:
#   1. every native face (dynamics and spectrum families) draws idle (no strip) and with a point picked (strip and HUD under the
#      display), More widens its HUD to the right at the same height and left edge, Less closes
#      it, a drag on the first ring or slider moves its parameter inside one begin / end, ✕ closes;
#   2. every parameter id a native face uses exists in its plug-in's parameter list;
#   3. with NATIVEFACES_PICTURES=<dir>: each face drawn as a picture beside its mock-up
#      (render.py; needs python3 + Pillow and the mock-ups unpacked under NATIVEFACES_MOCKUPS).
# Usage: tools/nativefaces/check.sh [path/to/swiftc]
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
"$swiftc" -O -o "$work/nf" "$app/Graphics/DrawList.swift" "$app"/Model/NativeFace*.swift "$here/main.swift"
"$work/nf" "$work" || fail=1

# 2: ids in the faces are the plug-ins' own.
for id in $(grep -ho '"[a-z0-9]*\.[a-z0-9.]*"' "$app"/Model/NativeFaceDynamics.swift "$app"/Model/NativeFaceSpectrum.swift | tr -d '"' | sort -u); do
    if ! grep -rqF "\"$id\"" "$app/Catalog" "$app/Stock" "$app/Engine"; then echo "FAIL: $id is no plug-in's parameter"; fail=1; fi
done
# TRUEPHASE EQ's band ids are built per band ("truephase.freq\(n)"): the plug-in builds them the same way.
for part in on freq gain q; do
    grep -qF "\"truephase.$part\\(n)\"" "$app/Engine/Kit/EQDSP.swift" || { echo "FAIL: truephase.$part<n> is not TRUEPHASE EQ's"; fail=1; }
done
echo "parameter ids: checked"

# The face entry: native first, the web face for the rest.
grep -q 'if NativeFaces.has(definition.name) { return AnyView(NativeKitFace(instance: self)) }' "$app/Stock/Kit/KitPlugin.swift" \
    || { echo "FAIL: kit plug-ins don't open native faces"; fail=1; }

if [ -n "${NATIVEFACES_PICTURES:-}" ]; then
    mkdir -p "$NATIVEFACES_PICTURES"
    for f in "$work"/*.json; do python3 -I "$here/render.py" "$f" "$NATIVEFACES_PICTURES/$(basename "$f" .json).png"; done
    echo "pictures: $NATIVEFACES_PICTURES"
fi
[ $fail -eq 0 ] && echo "nativefaces: passed" || { echo "nativefaces: FAILED"; exit 1; }
