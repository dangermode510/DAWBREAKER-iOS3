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
cp ../../DAWBREAKER.swiftpm/Engine/RenderWorkers.swift ../../DAWBREAKER.swiftpm/Engine/DSPClock.swift ../../DAWBREAKER.swiftpm/Engine/RealtimeCalls.swift stubs.swift main.swift "$OUT/Sources/multicore/"
# The iPadOS SDK hides os_workgroup and <fenv.h> from Swift (Codemagic build 56 failed on them);
# only Engine/RealtimeCalls.swift may reach them, by name through dlsym.
here=$(pwd)
if grep -rnE 'os_workgroup_[a-z_]+\(|os_workgroup_t\b|os_workgroup_join_token|\.osWorkgroup\b|\bfenv_t\b|\bfe[gs]etenv\(' "$here/../../DAWBREAKER.swiftpm" --include=*.swift | grep -v 'Engine/RealtimeCalls.swift'; then
  echo "  FAIL os_workgroup / fenv used outside Engine/RealtimeCalls.swift (does not compile for iPadOS)"; exit 1
fi
cd "$OUT" && swift build -c release && .build/release/multicore
