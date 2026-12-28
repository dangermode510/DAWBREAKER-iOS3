#!/bin/sh
# Pure URL/media/geometry tests plus actual production call-order and identity gates.
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc=${SWIFTC:-swiftc}
"$swiftc" -O -swift-version 5 -parse-as-library "$root/DAWBREAKER.swiftpm/Engine/SampleLink.swift" "$root/tools/samplelink/main.swift" -o "$work/check"
"$work/check"
"$swiftc" -frontend -parse "$root/DAWBREAKER.swiftpm/Engine/AudioClips.swift" "$root/DAWBREAKER.swiftpm/Engine/SampleLinkImport.swift" "$root/DAWBREAKER.swiftpm/Engine/SampleVideoSource.swift" "$root/DAWBREAKER.swiftpm/Stock/QuickSamplerStock.swift" "$root/DAWBREAKER.swiftpm/UI/QuickSamplerFace.swift" "$root/tools/samplelinkwav/main.swift" "$root/DAWBREAKER.swiftpm/Tests/QuickSamplerSelfTest.swift"
python3 "$root/tools/samplelink/wiring.py"
