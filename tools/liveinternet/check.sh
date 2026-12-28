#!/bin/sh
# Native CryptoKit on Apple; Linux Swift Crypto API-compatible package for tests only.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm/Model"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$app/LiveLANProtocol.swift" "$app/MIDI2Voice.swift" "$app/LiveInternetCrypto.swift" "$app/LiveInternetLink.swift" "$tmp/"
cat "$here/link-fixture.swift" >> "$tmp/LiveInternetLink.swift"
cp "$here/main.swift" "$tmp/main.swift"
if [ "$(uname -s)" = Darwin ]; then
    swiftc -swift-version 5 -D LIVE_INTERNET_TEST "$tmp/"*.swift -o "$tmp/check"
    "$tmp/check"
else
    mkdir -p "$tmp/Sources/LiveInternetCheck"
    mv "$tmp/"*.swift "$tmp/Sources/LiveInternetCheck/"
    cat > "$tmp/Package.swift" <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "LiveInternetCheck",
    dependencies: [.package(url: "https://github.com/apple/swift-crypto.git", revision: "e8d6eba1fef23ae5b359c46b03f7d94be2f41fed")],
    targets: [.executableTarget(name: "LiveInternetCheck", dependencies: [.product(name: "Crypto", package: "swift-crypto")],
        swiftSettings: [.define("LIVE_INTERNET_TEST")])])
SWIFT
    swift run --package-path "$tmp" -c release LiveInternetCheck
fi
