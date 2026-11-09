#!/bin/sh
# Builds Engine/RenderWorkers.swift with swift-atomics (fetched by SwiftPM) and checks it on Linux.
# Needs a Swift toolchain (6.0.3 works) and network access for the first fetch.
set -e
cd "$(dirname "$0")"
OUT=${TMPDIR:-/tmp}/dawbreaker-multicore
mkdir -p "$OUT/Sources/multicore"
cat > "$OUT/Package.swift" <<'PKG'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "multicore",
    dependencies: [.package(url: "https://github.com/apple/swift-atomics.git", "1.2.0"..<"2.0.0")],
    targets: [.executableTarget(name: "multicore", dependencies: [.product(name: "Atomics", package: "swift-atomics")])])
PKG
cp ../../DAWBREAKER.swiftpm/Engine/RenderWorkers.swift ../../DAWBREAKER.swiftpm/Engine/DSPClock.swift stubs.swift main.swift "$OUT/Sources/multicore/"
cd "$OUT" && swift build -c release && .build/release/multicore
