#!/bin/sh
# Reads the compile errors (file:line) of a commit's Codemagic "DAWBREAKER error map" build from
# its GitHub check run, without a Codemagic login (codemagic/scripts/error_map.py).
# Usage: tools/codemagic/errors.sh <commit>
set -e
sha=$(git rev-parse "${1:-HEAD}")
here=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp)
gh api "repos/tabdanger/DAWBREAKER/commits/$sha/check-runs" \
  --jq '.check_runs[] | "== \(.name): \(.status) \(.conclusion // "")", (.output.text // "")' > "$tmp"
grep "^== " "$tmp" || echo "No check runs yet for $sha."
ERROR_MAP_REV="$sha" python3 "$here/codemagic/scripts/error_map.py" decode "$tmp"
rm -f "$tmp"
