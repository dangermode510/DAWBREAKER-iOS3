#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
d=DAWBREAKER.swiftpm/Native
exe=$(mktemp)
trap 'rm -f "$exe"' EXIT
"${CXX:-c++}" -std=c++17 -O3 -ffp-contract=off -Wno-attributes -I"$d" tools/aliasing/main.cpp "$d/Saturation.cpp" "$d/Oversampler2x.cpp" -o "$exe"
"$exe"
