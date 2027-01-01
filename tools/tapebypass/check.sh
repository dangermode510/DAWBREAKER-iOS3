#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
root="$PWD"
w=$(mktemp -d);trap 'rm -rf "$w"' EXIT
# Build the same actual ModuleBase / FXModule / EffectCatalog test host as knobtaper.
cat "$root/tools/tapebypass/main.swift" > "$w/main.swift"
printf '\ntapebypassAudit()\n' >> "$w/main.swift"
mkdir -p "$w/out"
KT_MAIN="$w/main.swift" sh "$root/tools/knobtaper/build_modules.sh" "$w/out"
test -x "$w/out/modules"
"$w/out/modules"
