#!/bin/sh
# Real module and KitEffectProcessor tests; no fake routing/gain model.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
KT_MAIN="$here/modules.swift" sh "$here/../knobtaper/build_modules.sh" "$work"
"$work/modules"
MAIN="$here/kit.swift" sh "$here/../plugindsp/check.sh"
