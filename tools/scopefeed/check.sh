#!/bin/sh
# R SCOPE FEED on Linux (no Xcode): real stereo through the real mixer graph into the stereo
# field STEREO SPREAD's and FINISHER's scopes draw (tools/scopefeed/main.swift says what is
# checked). Built by the tools/dspsession recipe around this check's main, with the stock
# effect host (Engine/KitCore.swift), the stock DSP (Engine/Kit/), STEREO SPREAD's bridge and
# the scopes' own maths (Engine/StereoFieldTap.swift) added.
# Usage: SWIFTC=path/to/swiftc tools/scopefeed/check.sh
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
# The dspsession build, with its one-protocol excerpt of KitCore.swift left out (the whole file joins).
sed -e 's#awk ./^protocol StockMultiOutput/,/^}/. "$A/Engine/KitCore.swift"; ##' \
    -e "s#^here=.*#here=\"$here/../dspsession\"#" "$here/../dspsession/check.sh" > "$W/build.sh"
grep -q 'protocol StockMultiOutput' "$W/build.sh" && { echo "FAIL: the dspsession recipe changed; update tools/scopefeed/check.sh"; exit 1; }
awk '/^final class StudioFXBridge/,/^}/' "$app/Stock/Kit/StudioFXSuite.swift" > "$W/bridge.swift"
MAIN="$here/main.swift" EXTRA="$W/bridge.swift $app/Engine/KitCore.swift $app/Engine/KitDSP.swift $app/Engine/StereoFieldTap.swift $(ls "$app"/Engine/Kit/*.swift | tr '\n' ' ')" \
  sh "$W/build.sh"
