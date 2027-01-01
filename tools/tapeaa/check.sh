#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
native=DAWBREAKER.swiftpm/Native
w=${TAPE_TEST_BINARY:-$(mktemp)}
trap 'if [ -z "${TAPE_TEST_BINARY:-}" ];then rm -f "$w";fi' EXIT
"${CXX:-clang++}" -std=c++20 -O3 -ffp-contract=off -Wall -Wextra -Werror -I "$native" tools/tapeaa/main.cpp "$native/Saturation.cpp" "$native/Oversampler2x.cpp" -o "$w"
"$w"
