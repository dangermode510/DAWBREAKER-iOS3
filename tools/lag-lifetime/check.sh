#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc=${SWIFTC:-swiftc}
"$swiftc" -O -swift-version 5 "$app/Engine/Telemetry.swift" "$app/Model/LibraryFolderMemory.swift" "$here/main.swift" -o "$work/test"
"$work/test"
python3 "$here/source_check.py" "$app"
"$swiftc" -frontend -parse "$app/Engine/AudioEngine.swift" "$app/UI/DisplayClock.swift" "$app/UI/SampleFoldersView.swift" "$app/Model/Session+Files.swift" "$app/Model/LagReport.swift"
