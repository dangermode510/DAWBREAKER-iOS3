#!/bin/sh
# Ownership cycles (retain cycles) on Linux, no Xcode: tools/cycles/scan.py reads every Swift
# source for the shapes that make one (stored closures keeping self, links or timers aimed at
# self never invalidated, strong delegates in classes). First the scan must catch every leak
# in its fixture (and pass the safe forms there), then the app must have none.
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
out=$(python3 "$here/scan.py" "$here/fixture" || true)
want="Leaky.swift:3: delegate
Leaky.swift:8: stored closure
Leaky.swift:11: link or timer
Leaky.swift:13: stored closure"
echo "$want" | while read -r w; do
  echo "$out" | grep -q "$w" || { echo "cycles: the scan missed fixture leak '$w'"; exit 1; }
done
n=$(echo "$out" | grep -c "^  ")
[ "$n" = 4 ] || { echo "cycles: fixture should give exactly 4 findings, got $n:"; echo "$out"; exit 1; }
echo "cycles: fixture 4 of 4 leaks caught, safe forms passed"
python3 "$here/scan.py" "$app"
