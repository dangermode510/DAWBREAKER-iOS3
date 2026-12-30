#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
${CXX:-c++} -std=c++20 -O2 DAWBREAKER.swiftpm/Native/BassTuner.cpp tools/808tuner/main.cpp -o "$out/check"
"$out/check"
