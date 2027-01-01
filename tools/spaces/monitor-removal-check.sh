#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${SWIFTC:-swiftc}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
python3 "$here/monitor_removal.py"
"$swiftc" -O -swift-version 5 "$here/monitor_removal_main.swift" "$app/Model/Spaces.swift" "$app/Model/SpacesRoom.swift" "$app/Model/SpacesCatalog.swift" -o "$work/check"
"$work/check"
"$swiftc" -frontend -parse "$app/Model/Settings.swift" "$app/Model/Session+Settings.swift" "$app/UI/AltMixer.swift" "$app/UI/SettingsAppPanes.swift" "$app/UI/SpacesPanel.swift" "$app/Tests/SpacesSelfTest.swift"
