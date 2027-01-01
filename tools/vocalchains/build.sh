#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
out=${1:?absolute build destination required}
mkdir -p "$out/stock" "$out/modules"
out=$(cd "$out" && pwd)
trap 'rm -f "$out/stock.main.swift" "$out/modules.main.swift"' EXIT
cat "$here/worker.swift" "$here/stock.swift" > "$out/stock.main.swift"
cat "$here/worker.swift" "$here/modules.swift" > "$out/modules.main.swift"
MAIN="$out/stock.main.swift" OUT="$out/stock" sh "$here/../plugindsp/check.sh" "${SWIFTC:-swiftc}"
KT_MAIN="$out/modules.main.swift" sh "$here/../knobtaper/build_modules.sh" "$out/modules"
test -x "$out/stock/check" && test -x "$out/modules/modules"
