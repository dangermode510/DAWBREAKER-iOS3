#!/bin/sh
# The native plug-in faces (Model/NativeFace*.swift, UI/NativeFaceView.swift) on Linux, no Xcode:
#   1. every native face (dynamics, spectrum, band, FINISHER and drive families) draws idle (no strip) and with a point picked (strip and HUD under the
#      display), More widens its HUD to the left at the same height and right edge, Less closes
#      it, a drag on the first ring or slider moves its parameter inside one begin / end, ✕ closes;
#      the suite faces (FINISHER's six pages, STEREO SPREAD): every pill, header key, footer
#      switch and card switch acts on a tap the window takes as the finger lifts, More widens the
#      card at the same height, the stereo field sits only on Overview, Imager and STEREO SPREAD,
#      its picture keys and Expand work; a window move by the top bar fires no key;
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
"$swiftc" -O -o "$work/nf" "$app/Graphics/DrawList.swift" "$app/Engine/StereoFieldTap.swift" "$app"/Model/NativeFace*.swift "$app/Model/NativeModulationResponse.swift" "$here/main.swift"
"$work/nf" "$work" || fail=1


# 2: ids in the faces are the plug-ins' own.
faces="$app/Model/NativeFacePitch.swift $app/Model/NativeFaceMeters.swift $app/Model/NativeFaceLanes.swift $app/Model/NativeFacePrism.swift $app/Model/NativeFaceDynamics.swift $app/Model/NativeFaceSpectrum.swift $app/Model/NativeFaceBands.swift $app/Model/NativeFaceFinisher.swift $app/Model/NativeFaceDrive.swift $app/Model/NativeFaceStereo.swift $app/Model/NativeFaceDelay.swift $app/Model/NativeFaceUtility.swift $app/Model/NativeFaceModulation.swift"
for id in $(grep -ho '"[a-z][a-z0-9]*\.[a-zA-Z0-9.]*"' $faces | tr -d '"' | sort -u); do
    # A curve transaction is not a parameter. DETONATOR builds step IDs from the lane and step number.
    case "$id" in
        modulation.curve) continue ;;
        det.)
            grep -qF 'static func stepID(_ lane: Int, _ step: Int)' "$app/Engine/Kit/DetonatorDSP.swift" || { echo "FAIL: DETONATOR step-ID builder is missing"; fail=1; }
            continue ;;
    esac
    if ! grep -rqF "\"$id\"" "$app/Catalog" "$app/Stock" "$app/Engine"; then echo "FAIL: $id is no plug-in's parameter"; fail=1; fi
done
# Ids built per band ("truephase.freq\(n)", "scorch.drive\(n)"): the plug-in builds them the same way.
for pat in $(grep -ho '"[a-z]*\.[a-zA-Z.]*\\(n)"' $faces | sort -u); do
    stem=${pat%(n)\"}
    grep -rqF "$stem(" "$app/Engine/Kit" || { echo "FAIL: $pat is built by no plug-in"; fail=1; }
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
