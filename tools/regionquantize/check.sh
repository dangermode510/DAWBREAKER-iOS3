#!/bin/sh
# A MIDI region's Quantize and playback rows on Linux (no Xcode): every Quantize grid (notes,
# triplets, 1/16 and 1/8 Swing A–F, tuplets), Q-Swing, Q-Strength, Q-Range, Q-Flam, Q-Velocity,
# Q-Length, Classic / Smart, Transpose, Velocity, Dynamics, Gate Time, Delay. Compiles
# Model/RegionQuantize.swift with the MIDI track player and the pure parts it uses, runs
# Tests/RegionQuantizeSelfTest.swift, times building a dense quantized plan (CPU), then checks the
# sources keep the rules (menu, Inspector, playback paths, no one-finger-hold menus).
# Usage: tools/regionquantize/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
final class RealtimeLock {
    private let m = NSLock()
    func lock() { m.lock() }
    func unlock() { m.unlock() }
    func tryLock() -> Bool { m.try() }
    func withLock<T>(_ body: () throws -> T) rethrows -> T { m.lock(); defer { m.unlock() }; return try body() }
}
enum TrackColor: String, Codable { case red }
struct AudioTake: Codable, Equatable {}
struct MidiRegionTake: Codable, Equatable { var notes: [MidiNote] = []; var controls: [MidiControl] = [] }
struct ChordMark: Codable, Equatable {}
enum StretchMode: String, Codable { case auto }
struct WarpMarker: Codable, Equatable {}
SWIFT
{
  echo "import Foundation"
  awk '/^enum RegionKind/' "$app/Model/Regions.swift"
  awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"
  awk '/^struct Region: Codable/,/^}/' "$app/Model/Regions.swift"
  awk '/^struct MidiNote: Codable/,/^}/' "$app/Model/Regions.swift"
  # The decoder old songs open through (missing keys get their defaults).
  awk '/^extension Region \{/,/^}/' "$app/Model/Regions.swift"
  awk '/^enum GrooveSwing/,/^}/' "$app/Model/BeatGrid.swift"
  echo "enum AUv3Unit {"
  awk '/    struct MIDIEventBytes \{/,/^    \}/' "$app/Engine/AUv3Host.swift"
  echo "}"
} > "$work/lifted.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
RegionQuantizeSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("regionquantize: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }

// CPU: the plan is built on the main thread when a region changes (never on the audio thread).
// A 64-bar take of 4,096 loose notes, quantized Smart with flam, swing, Q-Velocity and Q-Length,
// built 50 times; then the player runs a minute of it in 256-frame blocks at 48 kHz.
var region = Region(kind: .midi, name: "CPU", startBeats: 0, lengthBeats: 256)
for i in 0..<4096 { region.notes.append(MidiNote(pitch: 36 + i % 48, startBeats: Double(i) / 16 + Double(i % 7) * 0.009, lengthBeats: 0.2, velocity: 30 + i % 90)) }
region.params.quantize = .swing16D; region.params.qAlgorithm = .smart; region.params.qFlam = 20
region.params.qVelocity = 30; region.params.qLength = 50; region.params.transpose = 3; region.params.delayTicks = 30
let t0 = DispatchTime.now().uptimeNanoseconds
var plan = MidiPlan.empty
for _ in 0..<50 { plan = MidiPlan.build(regions: [region]) }
let buildMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6 / 50
let player = MidiTrackPlayer()
let frames = 256, sr = 48000.0
let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1024)
let blocks = Int(sr * 60 / Double(frames))
var frame: Int64 = 0, emitted = 0
let start = DispatchTime.now().uptimeNanoseconds
for _ in 0..<blocks {
    let h = HostTiming(tempo: 120, beat: Double(frame) / (sr * 60 / 120), playing: true, recording: false, sampleRate: sr, valid: true, frame: frame)
    emitted += player.process(frames: frames, host: h, plan: plan, incoming: out, incomingCount: 0, out: out, capacity: 1024)
    frame += Int64(frames)
}
let pct = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9 / 60 * 100
print(String(format: "regionquantize CPU: quantized track, %d events out: %.4f %% of one core; plan of 4,096 notes built in %.2f ms (main thread, on change only)", emitted, pct, buildMs))
if pct > 2 { print("  FAIL over 2 % of a core"); failed.append("cpu") }
if buildMs > 50 { print("  FAIL the plan takes over 50 ms to build"); failed.append("build") }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/stubs.swift" "$work/lifted.swift" "$app/Model/MIDIInputRouting.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Model/MIDI2Note.swift" "$app/Model/MidiControls.swift" \
  "$app/Model/Scales.swift" "$app/Model/PunchRecording.swift" "$app/Engine/Flashback.swift" "$app/Engine/MidiTrackPlayer.swift" \
  "$app/Model/TrackPlayback.swift" "$app/Model/ChordFollow.swift" "$app/Model/RegionQuantize.swift" "$app/Tests/RegionQuantizeSelfTest.swift" "$work/main.swift" -o "$work/regionquantize"
"$work/regionquantize"

fail=0
rule() { if ! grep -q "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule Engine/MidiTrackPlayer.swift 'MidiNote.performed(r.playbackNotes)' "playback must play the region's quantized notes"
rule Model/Regions.swift 'MidiNote.performed(playbackNotes)' "Join must hear the region's quantized notes"
rule UI/TracksRegionView.swift 'region.playbackNotes' "the clip must draw where its notes play"
rule Model/GhostNotes.swift 'r.playbackNotes' "ghost notes must show where notes play"
rule UI/TracksMenus.swift 'RegionParameterMenuItems(region: region' "the clip menu must carry Quantize and the region rows"
rule Editors/PianoRollView.swift 'RegionParameterMenuItems(region: region' "the piano roll menu must carry Quantize and the region rows"
rule UI/TrackInspectorPanel.swift 'regionQuantize(track, region)' "the Inspector must have the Region page's Quantize section"
rule UI/TrackInspectorPanel.swift '"Q-Algorithm"' "the Inspector must have Q-Algorithm"
rule Model/Regions.swift 'decodeIfPresent(RegionParameters.self, forKey: .params)' "old songs must open with neutral region rows"
rule Tests/SelfTest.swift 'RegionQuantizeSelfTest.run(check)' "the in-app self-test must run R REGION QUANTIZE"
for f in UI/RegionParameterMenu.swift Model/RegionQuantize.swift Model/Session+RegionParams.swift; do
  if grep -q '\.contextMenu\|onLongPressGesture' "$app/$f"; then echo "  FAIL $f opens a menu on a one-finger hold"; fail=1; fi
done
[ $fail -eq 0 ] && echo "regionquantize sources: ok"
exit $fail
