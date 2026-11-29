#!/bin/sh
# Run on a Mac with Xcode: sh tools/spectralclips/check.sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
app="$root/DAWBREAKER.swiftpm"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
grep -q 'case auto24 = "Auto Assign 24"' "$app/Model/Settings.swift"
grep -q 'case auto96 = "Auto Assign 96"' "$app/Model/Settings.swift"
grep -q 'clipSpectralMode = ClipSpectralMode(rawValue: string("clipSpectralMode", "")) ?? .classic' "$app/Model/Settings.swift"
grep -q 'SettingsRow(title: "Clip Content Color"' "$app/UI/SettingsAppPanes.swift"
# Lift the actual analyzer, not a reimplementation. Accelerate requires Apple SDKs.
{
  printf '%s\n' 'import Foundation' 'import Accelerate'
  sed -n '/^struct ClipSpectralData {/,/^enum ClipSpectralPalette {/p' "$app/UI/ClipSpectralColors.swift" | sed '$d'
} > "$work/Analyzer.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
final class ClipBuffer {
    let frames: Int
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>
    init(_ hz: Double, rate: Double, inverted: Bool = false) {
        frames = Int(rate * 0.5)
        left = .allocate(capacity: frames); right = .allocate(capacity: frames)
        for i in 0..<frames {
            let x = hz == 0 ? Float(0) : Float(sin(2 * Double.pi * hz * Double(i) / rate))
            left[i] = x; right[i] = inverted ? -x : x
        }
    }
    deinit { left.deallocate(); right.deallocate() }
}
for rate in [44100.0, 48000.0, 96000.0] {
    for (hz, index) in [(60.0, 0), (1000.0, 1), (8000.0, 2)] {
        let buffer = ClipBuffer(hz, rate: rate, inverted: true)
        let data = ClipSpectralData.analyze(buffer, rate: rate)!
        let mix = data.mix(from: Int(rate * 0.15), to: Int(rate * 0.3))!
        let powers = [mix.low, mix.mid, mix.high]
        precondition(powers[index] > 0.9, "Wrong spectral band for \(hz) Hz at \(rate): \(powers)")
        precondition(data.bands.count == ((buffer.frames + ClipSpectralData.hop - 1) / ClipSpectralData.hop) * 3)
    }
    let silence = ClipBuffer(0, rate: rate)
    precondition(ClipSpectralData.analyze(silence, rate: rate)!.mix(from: 0, to: silence.frames) == nil)
}
print("R SPECTRAL CLIPS: low/mid/high, anti-phase stereo, silence, rate and cache size: pass")
SWIFT
xcrun swiftc -O "$work/Analyzer.swift" "$work/main.swift" -o "$work/spectralclips"
"$work/spectralclips"
