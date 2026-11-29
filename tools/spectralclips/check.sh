#!/bin/sh
# Run on a Mac with Xcode: sh tools/spectralclips/check.sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
app="$root/DAWBREAKER.swiftpm"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
grep -q 'case auto24 = "Auto Assign 24"' "$app/Model/Settings.swift"
grep -q 'case auto96 = "Auto Assign 96"' "$app/Model/Settings.swift"
if grep -q 'clipSpectralMode' "$app/Model/Settings.swift" ||
   grep -q 'SettingsRow(title: "Clip Content Color"' "$app/UI/SettingsAppPanes.swift" ||
   grep -Eq 'SpectralWaveHost|ClipSpectralPalette|MIDIPreviewBands' "$app/UI/TracksRegionView.swift"; then
    echo "FAIL spectral colors leaked into global settings or arrangement"; exit 1
fi
grep -Fq 'static let vuHeight: CGFloat = 96 * 1.2' "$app/UI/AltMixer.swift"
test "$(grep -c 'AltArcVU.*frame(height: Self.vuHeight)' "$app/UI/AltMixer.swift")" -eq 2
grep -q 'MIDIPreviewBands.band(n.pitch)' "$app/UI/MixerStripParts.swift"
grep -q 'MIDIPreviewBands.band(n.pitch)' "$app/UI/FaderDockScope.swift"
grep -q 'MIDIPreviewColors.mixerKey' "$app/UI/AltMixer.swift"
grep -q 'MIDIPreviewColors.faderKey' "$app/UI/TrackRoutingMenu.swift"
grep -q 'PreviewAudioBands.add' "$app/UI/MixerStripParts.swift"
grep -q 'PreviewAudioBands.add' "$app/UI/FaderDockScope.swift"
grep -q 'MIDIPreviewColors.pianoRollKey' "$app/Editors/PianoRollView.swift"
grep -q 'MIDIPreviewBands.band(n.pitch)' "$app/Editors/RollNoteGrid.swift"
# Test the actual absolute pitch mapping independently of SwiftUI.
sed -n '/^enum MIDIPreviewBands {/,/^}/p' "$app/UI/ClipSpectralColors.swift" > "$work/Bands.swift"
cat > "$work/main.swift" <<'SWIFT'
precondition(MIDIPreviewBands.count == 7)
let pitches = [24, 36, 48, 60, 67, 76, 84, 96, 127]
precondition(pitches.map(MIDIPreviewBands.band) == [0, 0, 1, 2, 3, 4, 5, 6, 6])
for pitch in 0..<127 {
    precondition(MIDIPreviewBands.band(pitch) <= MIDIPreviewBands.band(pitch + 1))
}
print("R MIDI PREVIEW BANDS: pass")
SWIFT
xcrun swiftc "$work/Bands.swift" "$work/main.swift" -o "$work/midibands"
"$work/midibands"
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
