#!/bin/sh
# Immersive mixing on Linux (no Xcode): compiles the panner, the immersive master bus, the
# binaural render, the loudness meter, the sample-rate converter, the WAV / BW64 writer, the ADM
# document and the export options with stand-ins for the engine's lock and the export bit depth,
# and runs R IMMERSIVE (Tests/ImmersiveSelfTest.swift). Usage: tools/immersive/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
final class RealtimeLock {
    private let l = NSLock()
    func lock() { l.lock() }
    func unlock() { l.unlock() }
    func tryLock() -> Bool { l.try() }
    func withLock<T>(_ body: () throws -> T) rethrows -> T { l.lock(); defer { l.unlock() }; return try body() }
}
final class SampleBuffer {
    let capacity: Int
    let pointer: UnsafeMutablePointer<Float>
    init(capacity: Int) { self.capacity = max(capacity, 1); pointer = .allocate(capacity: self.capacity); pointer.initialize(repeating: 0, count: self.capacity) }
    deinit { pointer.deallocate() }
    func clear(_ frames: Int) { pointer.update(repeating: 0, count: min(frames, capacity)) }
}
enum ExportBitDepth: Int, CaseIterable, Identifiable, Codable {
    case b16 = 16, b24 = 24, b32Float = 32
    var id: Int { rawValue }
    var label: String { self == .b32Float ? "32-bit float" : "\(rawValue)-bit" }
}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
ImmersiveSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("immersive: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
# SmoothedValue lives in AudioProcessor.swift with types the check doesn't need: take just it.
{ echo "import Foundation"; awk '/^struct SmoothedValue/,/^}/' "$app/Engine/AudioProcessor.swift"; } > "$work/smoothed.swift"
"$swiftc" -O -swift-version 5 -module-name ImmersiveCheck -o "$work/check" "$work/stubs.swift" "$work/smoothed.swift" "$work/main.swift" \
    "$app/Model/Immersive.swift" "$app/Engine/VectorOps.swift" "$app/Engine/ImmersiveBus.swift" "$app/Engine/BinauralRenderer.swift" \
    "$app/Engine/ImmersiveLoudnessMeter.swift" "$app/Engine/StreamResampler.swift" "$app/Engine/ADMWriter.swift" "$app/Engine/ImmersiveExport.swift" \
    "$app/Tests/ImmersiveSelfTest.swift"
"$work/check"
