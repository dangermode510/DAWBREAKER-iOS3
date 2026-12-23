#!/bin/sh
# Spectral editing on Linux (no Xcode): compiles the real Model/SpectralEdit.swift with the real
# RealFFT (Engine/FFTConvolver.swift, tools/cpu/vdsp_shim.swift standing in for Accelerate) and
# measures it: a box with no change gives the file back sample for sample; Cut silences a tone
# inside the box and leaves a tone outside it in frequency, and the audio outside it in time,
# untouched; −6 dB is −6 dB; Keep Only keeps the box's band and silences the rest in its time;
# soft edges (no click at the box's ends); the spectrogram shows a tone in its row; CPU for a
# 10-second box. Then the wiring: the audio editor's Functions menu (never the clip's right-click
# menu), the editor, the undo step.
# Usage: tools/spectraledit/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
awk '/^import Accelerate$/ { next } /^\/\/\/ Floats in memory/ { exit } { print }' "$app/Engine/FFTConvolver.swift" > "$work/fft.swift"
grep -q "final class RealFFT" "$work/fft.swift" || { echo "spectraledit: could not lift RealFFT"; exit 1; }
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failed.append(msg) } }
let sr = 48_000.0
func tone(_ hz: Double, _ seconds: Double, _ amp: Double = 0.5) -> [Float] {
    (0..<Int(seconds * sr)).map { Float(amp * sin(2 * Double.pi * hz * Double($0) / sr)) }
}
func rms(_ x: [Float], _ r: Range<Int>) -> Double {
    sqrt(r.reduce(0.0) { $0 + Double(x[$1]) * Double(x[$1]) } / Double(max(r.count, 1)))
}
/// The level of `hz` in x[r] (a single-bin DFT, Hann).
func level(_ x: [Float], _ r: Range<Int>, _ hz: Double) -> Double {
    var re = 0.0, im = 0.0, wsum = 0.0
    for (i, s) in r.enumerated() {
        let w = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(r.count))
        let ph = 2 * Double.pi * hz * Double(s) / sr
        re += Double(x[s]) * w * cos(ph); im += Double(x[s]) * w * sin(ph); wsum += w
    }
    return 2 * sqrt(re * re + im * im) / wsum
}
func db(_ a: Double, _ b: Double) -> Double { 20 * log10(max(a, 1e-12) / max(b, 1e-12)) }

// Low tone 200 Hz + high tone 5 kHz, 3 s.
let low = tone(200, 3), high = tone(5000, 3)
let mix = zip(low, high).map { $0 + $1 }
let box = SpectralSelection(startSeconds: 1.0, endSeconds: 2.0, lowHz: 3000, highHz: 8000)

// Unity: 0 dB changes nothing.
let same = SpectralEdit.process(mix, sampleRate: sr, box: box, action: .gain(dB: 0))
let maxErr = zip(same, mix).map { abs($0 - $1) }.max() ?? 1
check(maxErr < 1e-5, "a 0 dB box gives the audio back (largest difference \(maxErr))")

// Cut the 5 kHz tone between 1 and 2 s.
let cut = SpectralEdit.process(mix, sampleRate: sr, box: box, action: .cut)
let inside = Int(1.2 * sr)..<Int(1.8 * sr)
check(db(level(cut, inside, 5000), level(mix, inside, 5000)) < -60, "Cut silences the box (5 kHz down \(String(format: "%.1f", db(level(cut, inside, 5000), level(mix, inside, 5000)))) dB)")
check(abs(db(level(cut, inside, 200), level(mix, inside, 200))) < 0.1, "Cut leaves a tone below the box's band as it was")
let before = 0..<Int(0.9 * sr), after = Int(2.1 * sr)..<mix.count
let outErr = (before.map { abs(cut[$0] - mix[$0]) } + after.map { abs(cut[$0] - mix[$0]) }).max() ?? 1
check(outErr < 1e-5, "outside the box's time the audio is as it was (largest difference \(outErr))")
let untouched = SpectralEdit.span(box, frames: mix.count, sampleRate: sr)
check(untouched.lowerBound > 0 && untouched.upperBound < mix.count && (0..<untouched.lowerBound).allSatisfy { cut[$0] == mix[$0] },
      "samples before the rebuilt span are copied exactly")

// −6 dB.
let six = SpectralEdit.process(mix, sampleRate: sr, box: box, action: .gain(dB: -6))
let d6 = db(level(six, inside, 5000), level(mix, inside, 5000))
check(abs(d6 + 6) < 0.2, "−6 dB is −6 dB in the box (\(String(format: "%.2f", d6)) dB)")
let up = SpectralEdit.process(mix, sampleRate: sr, box: box, action: .gain(dB: 6))
check(abs(db(level(up, inside, 5000), level(mix, inside, 5000)) - 6) < 0.2, "+6 dB is +6 dB in the box")

// Keep Only the 3–8 kHz band from 1 to 2 s: the 200 Hz tone goes there, stays elsewhere.
let keep = SpectralEdit.process(mix, sampleRate: sr, box: box, action: .keepOnly)
check(db(level(keep, inside, 200), level(mix, inside, 200)) < -60, "Keep Only silences what is outside the band in the box's time")
check(abs(db(level(keep, inside, 5000), level(mix, inside, 5000))) < 0.1, "Keep Only keeps the band")
check(abs(db(level(keep, before, 200), level(mix, before, 200))) < 0.01, "Keep Only leaves the rest of the clip alone")

// No click: the cut's edge ramps over the 10 ms fade (no sample-to-sample jump bigger than the tones' own).
let edge = Int(0.95 * sr)..<Int(1.05 * sr)
let jumpCut = edge.dropFirst().map { abs(cut[$0] - cut[$0 - 1]) }.max() ?? 0
let jumpMix = edge.dropFirst().map { abs(mix[$0] - mix[$0 - 1]) }.max() ?? 0
check(jumpCut <= jumpMix * 1.05, "the box's edges are soft: no jump in the audio (\(jumpCut) vs \(jumpMix))")
let r1 = rms(cut, Int(0.99 * sr)..<Int(1.0 * sr)), r0 = rms(mix, Int(0.99 * sr)..<Int(1.0 * sr))
check(r1 > r0 * 0.6, "the fade starts at the box's edge, not before it")

// A box at the very start and end of the file.
let ends = SpectralEdit.process(mix, sampleRate: sr, box: SpectralSelection(startSeconds: 0, endSeconds: 3, lowHz: 3000, highHz: 8000), action: .cut)
check(db(level(ends, 0..<Int(0.2 * sr), 5000), level(mix, 0..<Int(0.2 * sr), 5000)) < -40
      && db(level(ends, Int(2.8 * sr)..<mix.count, 5000), level(mix, Int(2.8 * sr)..<mix.count, 5000)) < -40,
      "a box reaching the file's ends works to the first and last sample")
check(ends.count == mix.count, "the file keeps its length")

// Boxes that do nothing.
check(SpectralEdit.process(mix, sampleRate: sr, box: SpectralSelection(startSeconds: 1, endSeconds: 1, lowHz: 100, highHz: 200), action: .cut) == mix,
      "an empty box changes nothing")
let flipped = SpectralSelection(startSeconds: 2, endSeconds: 1, lowHz: 8000, highHz: 3000).clamped(seconds: 3, nyquist: sr / 2)
check(flipped == box, "a box drawn backwards is the same box")

// Axis.
let axis = SpectralAxis(highHz: 24_000)
check(abs(axis.position(ofHz: 30)) < 1e-9 && abs(axis.position(ofHz: 24_000) - 1) < 1e-9 && abs(axis.hz(atPosition: axis.position(ofHz: 1000)) - 1000) < 1e-6,
      "the frequency axis is log, 30 Hz to the top, and reads back")
check(SpectralAxis.label(120) == "120 Hz" && SpectralAxis.label(2400) == "2.4 kHz" && SpectralAxis.label(12_000) == "12 kHz", "axis labels")
check(SpectralAction.keys.map(\.label) == ["CUT", "-12 dB", "-6 dB", "+6 dB", "KEEP ONLY"], "the editor's keys")

// Spectrogram: the 5 kHz tone lights its row.
let rows = 96, cols = 40
let pic = mix.withUnsafeBufferPointer { SpectralEdit.spectrogram($0.baseAddress!, frames: mix.count, from: 0, to: mix.count, sampleRate: sr, columns: cols, rows: rows) }
check(pic.count == rows * cols, "the picture is columns × rows")
let row5k = Int(axis.position(ofHz: 5000) * Double(rows)), row200 = Int(axis.position(ofHz: 200) * Double(rows)), row1k = Int(axis.position(ofHz: 1200) * Double(rows))
let c = 20 * rows
check(pic[c + row5k] > 200 && pic[c + row200] > 200, "both tones are bright in their rows (\(pic[c + row5k]), \(pic[c + row200]))")
check(pic[c + row1k] < 60, "between them it is dark (\(pic[c + row1k]))")
let picCut = cut.withUnsafeBufferPointer { SpectralEdit.spectrogram($0.baseAddress!, frames: cut.count, from: 0, to: cut.count, sampleRate: sr, columns: cols, rows: rows) }
check(picCut[c + row5k] < 40 && picCut[5 * rows + row5k] > 200, "after Cut the box is dark and the tone outside it still bright")

// CPU: a 10 s stereo box at 48 kHz (both channels).
let long = tone(1000, 12, 0.3)
let t0 = DispatchTime.now().uptimeNanoseconds
let a = SpectralEdit.process(long, sampleRate: sr, box: SpectralSelection(startSeconds: 1, endSeconds: 11, lowHz: 500, highHz: 2000), action: .gain(dB: -12))
let b = SpectralEdit.process(long, sampleRate: sr, box: SpectralSelection(startSeconds: 1, endSeconds: 11, lowHz: 500, highHz: 2000), action: .gain(dB: -12))
let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
print(String(format: "spectraledit CPU: a 10 s stereo box: %.0f ms (background queue, once per Apply)", ms))
check(a.count == long.count && b.count == long.count && ms < 3000, "a 10 s box applies in under 3 s on this machine")
print("spectraledit: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$here/../cpu/vdsp_shim.swift" "$work/fft.swift" "$app/Model/SpectralEdit.swift" "$work/main.swift" -o "$work/se" > "$work/build.log" 2>&1 || { cat "$work/build.log"; exit 1; }
"$work/se"
fail=0
rule() { if ! grep -qF -- "$2" "$app/$1"; then echo "  FAIL $1: $3"; fail=1; fi; }
rule Editors/AudioEditorView.swift 'session.openSpectralEditor(regionID: r.id, trackID: trackID)' "the audio editor's Functions menu has Spectral Edit…"
grep -q "openSpectralEditor" "$app/UI/AudioClipMenu.swift" && { echo "  FAIL UI/AudioClipMenu.swift: Spectral Edit… is out of the clip's right-click menu"; fail=1; }
rule UI/RootView.swift '.modifier(SpectralEditSheet())' "the Spectral Edit window is attached at the root"
rule Model/Session+SpectralEdit.swift 'self.edit("Spectral Edit") { p in' "an Apply is one undo step"
rule Model/Session+SpectralEdit.swift 'p.update(trackID) { $0.update(region: regionID) { $0.audioClipID = id } }' "only this clip plays the new file"
rule Model/Session+SpectralEdit.swift 'DispatchQueue.global(qos: .userInitiated).async' "the processing runs off the main thread"
rule Model/Session+SpectralEdit.swift 'self.project.track(trackID)?.region(regionID)?.audioClipID == clip.id' "a clip changed meanwhile is never overwritten"
rule Editors/SpectralEditorView.swift 'ForEach(SpectralAction.keys, id: \.self)' "the editor offers every action"
rule Editors/SpectralEditorView.swift '.task(id: t.clip.id) { await draw(t) }' "the picture redraws from the new audio after each Apply"
rule Editors/SpectralEditorView.swift 'let p = ColorPalette.face' "the picture uses the faces' palette roles"
[ "$fail" = 0 ] && echo "spectraledit sources: ok"
exit $fail
