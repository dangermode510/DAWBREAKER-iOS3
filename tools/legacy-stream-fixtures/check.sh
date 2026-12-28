#!/bin/sh
# This target cannot download or play media. It compiles only pure archived declarations
# and invented response fixtures; it never compiles the original player/network/solver.
set -eu
repo=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo/DAWBREAKER.swiftpm/Vendor/YouTubeKit/Sources/YouTubeKit"
lab="$repo/tools/legacy-stream-fixtures"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT HUP INT TERM
python3 "$lab/lift.py" "$source" "$work/lifted.swift"
"${SWIFTC:-swiftc}" -swift-version 5 -O "$work/lifted.swift" "$lab/main.swift" \
  "$source/Models/Stream.swift" "$source/Models/StreamQuery.swift" "$source/Models/Codecs.swift" \
  "$source/Models/ITag.swift" "$source/Models/FileExtension.swift" "$source/Remote/Models/RemoteStream.swift" \
  "$source/Extensions/Foundation.swift" "$source/Extensions/RegularExpression.swift" "$source/Errors.swift" \
  -o "$work/metadata-fixtures"
"$work/metadata-fixtures"
# Keep this diagnostic unlinked from shipped app targets and build generators.
for manifest in "$repo/DAWBREAKER.swiftpm/Package.swift" "$repo/xcode/generate.py" "$repo/xcode/project.yml"; do
  if grep -Eq 'legacy-stream-fixtures|Vendor/YouTubeKit|products:.*YouTubeKit|product\(name:.*YouTubeKit' "$manifest"; then
    printf '%s\n' "Offline lab or legacy library unexpectedly linked in $manifest" >&2
    exit 1
  fi
done
printf '%s\n' 'Offline fixture/production-linkage boundary passed'
