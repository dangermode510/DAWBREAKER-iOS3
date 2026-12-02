#!/bin/sh
# Spectral clip colours: the source rules, the MIDI pitch bands and the real clip analyzer
# (UI/ClipSpectralColors.swift › ClipSpectralData, lifted as written, not reimplemented).
# On a Mac with Xcode the analyzer runs on Accelerate. On Linux it runs on a plain-Swift stand-in
# for vDSP_fft_zip (vdsp_zip_shim.swift), which is first proven against a direct DFT. What only
# Xcode / the iPad build proves: that the file compiles against the real Accelerate and SwiftUI
# (the colour palette and the views that draw it).
# Usage: sh tools/spectralclips/check.sh   (SWIFTC=path/to/swiftc on Linux)
set -eu
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
root=$(CDPATH= cd -- "$here/../.." && pwd)
app="$root/DAWBREAKER.swiftpm"
if command -v xcrun >/dev/null 2>&1; then swiftc="xcrun swiftc"; apple=1; else swiftc=${SWIFTC:-swiftc}; apple=0; fi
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
$swiftc "$work/Bands.swift" "$work/main.swift" -o "$work/midibands"
"$work/midibands"
# Lift the actual analyzer, not a reimplementation. Accelerate on a Mac; the stand-in elsewhere.
shim=""
if [ "$apple" = 0 ]; then
  shim="$here/vdsp_zip_shim.swift"
  mkdir "$work/shimtest"
  cat > "$work/shimtest/main.swift" <<'SWIFT'
import Foundation
// The stand-in must equal a direct DFT (forward e^(−2πi kn/N), unscaled), or nothing it runs counts.
for log2n in [3, 6, 12] {
    let n = 1 << log2n
    var rng = UInt64(0x9E3779B97F4A7C15) &* UInt64(log2n)
    func next() -> Float { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return Float(Int64(bitPattern: rng >> 11) % 2000) / 1000 - 1 }
    let x = (0..<n).map { _ in (next(), next()) }
    var re = x.map { $0.0 }, im = x.map { $0.1 }
    let setup = vDSP_create_fftsetup(vDSP_Length(log2n), FFTRadix(kFFTRadix2))!
    re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
        var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
        vDSP_fft_zip(setup, &split, 1, vDSP_Length(log2n), FFTDirection(FFT_FORWARD))
    } }
    var worst = 0.0
    for k in Swift.stride(from: 0, to: n, by: max(1, n / 64)) {
        var a = 0.0, b = 0.0
        for t in 0..<n {
            let w = -2 * Double.pi * Double(k * t % n) / Double(n)
            a += Double(x[t].0) * cos(w) - Double(x[t].1) * sin(w)
            b += Double(x[t].0) * sin(w) + Double(x[t].1) * cos(w)
        }
        worst = max(worst, abs(a - Double(re[k])), abs(b - Double(im[k])))
    }
    precondition(worst < 1e-3 * Double(n).squareRoot(), "vDSP_fft_zip stand-in differs from a DFT at N=\(n): \(worst)")
}
print("R FFT STAND-IN equals a direct DFT (N = 8, 64, 4096): pass")
SWIFT
  $swiftc -O "$shim" "$work/shimtest/main.swift" -o "$work/shimtest/run"
  "$work/shimtest/run"
fi
{
  printf '%s\n' 'import Foundation'
  [ "$apple" = 1 ] && printf '%s\n' 'import Accelerate'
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
$swiftc -O $shim "$work/Analyzer.swift" "$work/main.swift" -o "$work/spectralclips"
"$work/spectralclips"
[ "$apple" = 1 ] || echo "spectral clips: Linux pass on the FFT stand-in; Accelerate and the SwiftUI palette/views are proven only by Xcode / the iPad build"
