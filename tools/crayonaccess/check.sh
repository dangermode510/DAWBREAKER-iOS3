#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -module-cache-path "$tmp/modules" DAWBREAKER.swiftpm/Model/CrayonThemeAccess.swift tools/crayonaccess/main.swift -o "$tmp/check"
"$tmp/check"
swiftc -frontend -parse DAWBREAKER.swiftpm/Model/CrayonThemeAccess.swift DAWBREAKER.swiftpm/UI/CrayonThemePaywall.swift
