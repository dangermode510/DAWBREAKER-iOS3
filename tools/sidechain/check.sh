#!/bin/sh
# Real module and KitEffectProcessor tests; no fake routing/gain model.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
native="$here/../../DAWBREAKER.swiftpm/Native"
"${CXX:-clang++}" -std=c++20 -O2 -ffp-contract=off -I"$native" "$native/KitTime.cpp" "$here/halo_native.cpp" -o "$work/halo-native"
"$work/halo-native"
KT_MAIN="$here/modules.swift" sh "$here/../knobtaper/build_modules.sh" "$work"
"$work/modules"
MAIN="$here/kit.swift" sh "$here/../plugindsp/check.sh"
