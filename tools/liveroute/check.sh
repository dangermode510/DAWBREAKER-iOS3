#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
native="$here/../../DAWBREAKER.swiftpm/Native"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
${CXX:-clang++} -std=c++20 -O2 -Wall -Wextra -Werror "$here/main.cpp" "$native/LiveInputRate.cpp" -I"$native" -o "$work/test"
"$work/test"
python3 "$here/wiring.py"
