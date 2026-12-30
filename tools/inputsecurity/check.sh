#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{
  echo 'import Foundation'
  awk '/^enum PluginFaceWire {/,/^}/' "$app/Model/PluginFaceBridge.swift"
} > "$work/Wire.swift"
{
  cat "$here/store-fixture.swift"
  awk '/^    func importProject\(from picked: URL, requireAllPackageMedia: Bool = false\) throws -> URL \{/,/^    }/' "$app/Model/ProjectStore.swift"
  awk '/^    private func importPackageAudio\(/,/^    }/' "$app/Model/ProjectStore.swift"
  echo '}'
} > "$work/Store.swift"
${SWIFTC:-swiftc} "$app/Model/InputPath.swift" "$app/Model/ForeignLibraryInput.swift" "$app/Model/ProjectPackage.swift" "$app/Model/ProjectRename.swift" "$app/Model/ImportLimits.swift" "$app/Engine/SampleLink.swift" "$app/Model/LibrarySearchRank.swift" "$app/Vendor/YouTubeKit/Sources/YouTubeKit/ProviderBoundary.swift" "$work/Wire.swift" "$work/Store.swift" "$here/main.swift" -o "$work/check"
"$work/check" "$work/expression.json"
node "$here/wire-test.cjs" "$work/expression.json"
python3 "$here/developer.py"
