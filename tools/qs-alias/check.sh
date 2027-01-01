#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
native=DAWBREAKER.swiftpm/Native
"${CXX:-clang++}" -std=c++20 -O3 -ffp-contract=off -I "$native" tools/qs-alias/main.cpp -o "$work/read"
"$work/read"
# Exact app voice source uses Clang's native vector extension, same as Xcode.
"${CXX:-clang++}" -std=c++20 -O3 -ffp-contract=off -Wall -Wextra -Werror -I "$native" tools/qs-alias/voice.cpp "$native/QSVoice.cpp" -o "$work/voice"
"$work/voice"
