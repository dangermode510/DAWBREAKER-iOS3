#!/bin/sh
# Compile the real MIDI Groove Pool model on Linux and check capture/application/persistence.
# The Session and SwiftUI wiring needs an Apple SDK; check its source integration here.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
struct MidiNote: Equatable {
    static let minimumLengthBeats = 1.0 / 960
    var pitch: Int
    var startBeats: Double
    var lengthBeats: Double = 0.25
    var velocity: Int
    var muted: Bool? = nil
}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ name: String) { if ok { passed += 1 } else { failed.append(name) } }
let source = [MidiNote(pitch: 36, startBeats: 0.04, velocity: 120),
              MidiNote(pitch: 38, startBeats: 0.53, velocity: 60),
              MidiNote(pitch: 36, startBeats: 4.06, velocity: 120),
              MidiNote(pitch: 38, startBeats: 4.51, velocity: 60),
              MidiNote(pitch: 42, startBeats: 0.25, velocity: 127, muted: true)]
guard let g = GrooveTemplate.capture(name: "Drum Feel", notes: source, origin: 0, length: 8, beatsPerBar: 4) else { fatalError("capture failed") }
check(g.steps.count == 16 && abs(g.steps[0].offsetBeats - 0.05) < 0.0001 && abs(g.steps[2].offsetBeats - 0.02) < 0.0001,
      "repeated cycles average their timing; muted notes stay out")
check(abs(g.steps[0].level - 1.3333333333) < 0.0001 && abs(g.steps[2].level - 0.6666666667) < 0.0001,
      "accents follow mean velocity")
let shifted = GrooveTemplate.capture(name: "Three", notes: [MidiNote(pitch: 60, startBeats: 2.04, velocity: 90)],
                                     origin: 2, length: 3, beatsPerBar: 3)
check(shifted?.steps.count == 12 && abs((shifted?.steps[0].offsetBeats ?? 0) - 0.04) < 0.0001,
      "three-beat bars and trimmed clip origins keep their phase")
let audio = GrooveTemplate.captureOnsets(name: "Break", onsets: [(beat: 2.04, peak: 0.8), (beat: 2.53, peak: 0.4)],
                                         origin: 2, length: 4, beatsPerBar: 4)
check(audio != nil && abs((audio?.steps[0].offsetBeats ?? 0) - 0.04) < 0.0001
      && (audio?.steps[0].level ?? 0) > (audio?.steps[2].level ?? 0),
      "audio onsets share groove timing and retain relative accents")
let target = [MidiNote(pitch: 36, startBeats: 12, velocity: 90), MidiNote(pitch: 38, startBeats: 12.5, velocity: 90)]
let applied = g.applying(to: target, origin: 12, end: 16)
check(abs(applied[0].startBeats - 12.05) < 0.0001 && abs(applied[1].startBeats - 12.52) < 0.0001,
      "groove phase starts at target clip, independent of song position")
check(applied.map(\.velocity) == [120, 60] && applied.map(\.pitch) == [36, 38], "accents change velocity without changing pitch")
check(g.applying(to: target, origin: 12, end: 16, strength: 0) == target, "zero strength is neutral")
let strummed = [MidiNote(pitch: 60, startBeats: 12.01, velocity: 90), MidiNote(pitch: 64, startBeats: 12.03, velocity: 90)]
let strumResult = g.applying(to: strummed, origin: 12, end: 16)
check(abs((strumResult[1].startBeats - strumResult[0].startBeats) - 0.02) < 0.0001,
      "a target chord keeps its original strum spread")
let half = g.applying(to: target, origin: 12, end: 16, strength: 0.5)
check(abs(half[0].startBeats - 12.025) < 0.0001 && half[0].velocity == 105, "half strength blends timing and accents")
let late = [MidiNote(pitch: 36, startBeats: 15.99, velocity: 90)]
check(g.applying(to: late, origin: 12, end: 16)[0].startBeats < 16, "an end-of-clip note stays inside the clip")
check(GrooveTemplate.capture(name: "Empty", notes: [], origin: 0, length: 4, beatsPerBar: 4) == nil,
      "an empty source cannot make a groove")
check(GrooveTemplate.capture(name: "Bad", notes: source, origin: 0, length: 8, beatsPerBar: .infinity) == nil,
      "invalid time signatures cannot allocate a groove")
let bad = GrooveTemplate(name: "Bad", stepBeats: 0.25, steps: [.init(offsetBeats: .infinity, level: .nan)])
check(bad.sanitized?.steps == [.init(offsetBeats: 0, level: 1)], "damaged values sanitize to neutral")
let blank = GrooveTemplate(name: "  \n", stepBeats: 0.25, steps: [.init(offsetBeats: 0, level: 1)])
check(blank.sanitized?.name == "Groove", "blank saved names have a readable fallback")
var duplicate = g; duplicate.id = UUID()
let recalled = GrooveTemplate.recalled([g, duplicate, g])
check(recalled.count == 2 && recalled[0].name == "Drum Feel" && recalled[1].name == "Drum Feel 2",
      "duplicate saved IDs are dropped and duplicate names are made distinct")
let overfull = (0..<65).map { _ in GrooveTemplate(name: "Groove", stepBeats: 0.25, steps: [.init(offsetBeats: 0, level: 1)]) }
let bounded = GrooveTemplate.recalled(overfull)
check(bounded.count == 64 && Set(bounded.map(\.name)).count == 64, "the saved pool is bounded and every name is distinct")
let back = (try? JSONEncoder().encode(g)).flatMap { try? JSONDecoder().decode(GrooveTemplate.self, from: $0) }
check(back == g, "project groove data round trips")
print("groovepool: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -swift-version 5 "$work/stubs.swift" "$app/Model/GroovePool.swift" "$work/main.swift" -o "$work/check"
"$work/check"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let rate = 44_100.0
let attacks = [1.04, 7.95, 8.05]
let frames = Int(rate * 9)
var audio = [Float](repeating: 0, count: frames)
var seed: UInt32 = 777
for attack in attacks {
    let start = Int(attack * rate)
    for k in 0..<min(3000, frames - start) {
        seed = seed &* 1664525 &+ 1013904223
        let noise = Float(Double(seed) / 4294967296 * 2 - 1)
        let t = Float(k)
        audio[start + k] += 0.6 * noise * expf(-t / 300) + 0.4 * sinf(2 * .pi * 70 * t / Float(rate)) * expf(-t / 900)
    }
}
let map = FlexTimeMap(sourceTempo: 120)
let found = audio.withUnsafeBufferPointer { p in
    AudioGrooveAnalysis.onsets(left: p.baseAddress!, right: p.baseAddress!, frames: frames,
                              sampleRate: rate, map: map, origin: 0, length: 18, cached: nil)
}
let seconds = found.map { $0.beat / 2 }
let matched = attacks.allSatisfy { t in seconds.contains { abs($0 - t) < 0.012 } }
if !matched || found.count != attacks.count {
    print("  FAIL chunked audio transients near eight-second boundary: \(seconds)")
    exit(1)
}
let trimmed = audio.withUnsafeBufferPointer { p in
    AudioGrooveAnalysis.onsets(left: p.baseAddress!, right: p.baseAddress!, frames: frames,
                              sampleRate: rate, map: map, origin: 14, length: 4, cached: nil)
}
if trimmed.count != 2 || trimmed.contains(where: { $0.beat < 14 }) {
    print("  FAIL trimmed audio region should scan only its visible source: \(trimmed.map { $0.beat })")
    exit(1)
}
let cached = audio.withUnsafeBufferPointer { p in
    AudioGrooveAnalysis.onsets(left: p.baseAddress!, right: p.baseAddress!, frames: frames,
                              sampleRate: rate, map: map, origin: 0, length: 18, cached: attacks)
}
if cached.count != 3 || cached.contains(where: { $0.peak <= 0 }) {
    print("  FAIL cached transients retain onset levels")
    exit(1)
}
print("groovepool audio: 3 passed, 0 failed")
SWIFT
{ echo 'import Foundation'; awk '/^final class ClipBuffer/,/^}/' "$app/Engine/AudioClips.swift"; } > "$work/clipbuffer.swift"
"$swiftc" -swift-version 5 -O "$app/Engine/WavePeaks.swift" "$app/Engine/ClipMemory.swift" \
    "$app/Engine/TransientDetector.swift" "$app/Engine/StretchEngine.swift" "$app/Model/FlexTime.swift" \
    "$app/Model/NoteTune.swift" "$app/Engine/FlexCache.swift" "$work/clipbuffer.swift" \
    "$app/Model/AudioGrooveAnalysis.swift" "$work/main.swift" -o "$work/audio_check"
"$work/audio_check"
grep -Eq 'groovePool = GrooveTemplate.recalled.*decodeIfPresent' "$app/Model/Project.swift"
grep -Eq 'edit\("Capture Groove"\)' "$app/Model/Session+GroovePool.swift"
grep -Eq 'edit\("Apply Groove"\)' "$app/Model/Session+GroovePool.swift"
grep -Eq 'region.playbackNotes' "$app/Model/Session+GroovePool.swift"
grep -Eq 'TransientDetector.detect' "$app/Model/AudioGrooveAnalysis.swift"
grep -Eq 'DispatchQueue.global' "$app/Model/Session+GroovePool.swift"
grep -Eq 'captureAudioGroove' "$app/UI/AudioClipMenu.swift"
grep -Eq 'r.params.quantize = .off' "$app/Model/Session+GroovePool.swift"
grep -Eq 'Label\("Groove Pool"' "$app/UI/RegionParameterMenu.swift"
grep -Eq 'pool.count <= 16' "$app/UI/RegionParameterMenu.swift"
echo 'groovepool source wiring: passed'
