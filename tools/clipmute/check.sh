#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
python3 "$here/extract.py" "$here/../../DAWBREAKER.swiftpm/Model/Session+Regions.swift" > "$work/main.swift"
"${SWIFTC:-swiftc}" "$work/main.swift" -o "$work/check"
"$work/check"
