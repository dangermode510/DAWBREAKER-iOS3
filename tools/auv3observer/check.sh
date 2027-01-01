#!/bin/sh
set -eu
cd "$(dirname "$0")"
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
mkdir -p "$OUT/Sources/observer"
cat > "$OUT/Package.swift" <<'PKG'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "observer",
    dependencies: [.package(url: "https://github.com/apple/swift-atomics.git", "1.3.1"..<"2.0.0")],
    targets: [.executableTarget(name: "observer", dependencies: [.product(name: "Atomics", package: "swift-atomics")])])
PKG
cp ../../DAWBREAKER.swiftpm/Engine/AUv3ParameterChanges.swift main.swift "$OUT/Sources/observer/"
(cd "$OUT" && swift run -c release observer)
python3 source_check.py
