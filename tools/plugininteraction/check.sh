#!/bin/sh
# Real Kit host + actual DSP/native core, scoped by the existing self-test inventory.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
KT_MAIN="$here/main.swift" sh "$here/../knobtaper/build_kits.sh" "$work"
test -x "$work/kits"
"$work/kits"
