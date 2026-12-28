#!/bin/sh
# R VELOCITY on Linux (no Xcode): a drawn note and a played key at the same velocity reach the
# instrument the same. Compiles the MIDI track player, the track's shape and Model/NoteVelocity.swift
# (as tools/trackplayback does), runs Tests/VelocityParitySelfTest.swift (regions vs live keys vs
# piano roll auditions at every velocity, a drawn chord's frames and gate, the 127 default, older
# songs' 100, the Pencil's note length), times a dense
# hard-hit take (CPU, percent of one core), then checks the sources keep the rules.
# Usage: tools/velocity/check.sh [path/to/swiftc]   (or SWIFTC=...)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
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
  awk '/^enum GrooveSwing/,/^}/' "$app/Model/BeatGrid.swift"
  echo "enum AUv3Unit {"
  awk '/    struct MIDIEventBytes \{/,/^    \}/' "$app/Engine/AUv3Host.swift"
  echo "}"
  # A MIDI region's Quantize and playback rows (Region.params, Region.playbackNotes).
  cat "$app/Model/RegionQuantize.swift"
} > "$work/lifted.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
VelocityParitySelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("velocity: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }

// CPU: a chord of six notes at 121 … 127 every 16th for a minute, with a live key every 8 blocks,
// 256-frame blocks at 48 kHz.
var region = Region(kind: .midi, name: "CPU", startBeats: 0, lengthBeats: 128)
for s in 0..<512 { for (i, p) in [48, 60, 64, 67, 71, 84].enumerated() {
    region.notes.append(MidiNote(pitch: p, startBeats: Double(s) / 4, lengthBeats: 0.2, velocity: NoteVelocity.newNotes - (s + i) % 7))
} }
let plan = MidiPlan.build(regions: [region])
let player = MidiTrackPlayer()
let frames = 256, sr = 48000.0
let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1024)
let keys = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 2)
let blocks = Int(sr * 60 / Double(frames))
var frame: Int64 = 0, emitted = 0
let start = DispatchTime.now().uptimeNanoseconds
for k in 0..<blocks {
    let beat = Double(frame) / (sr * 60 / 120)
    let h = HostTiming(tempo: 120, beat: beat, playing: true, recording: false, sampleRate: sr, valid: true, frame: frame)
    keys[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 10, length: 3, b0: k % 16 < 8 ? 0x90 : 0x80, b1: UInt8(55 + k % 12), b2: 127, port: 0)
    emitted += player.process(frames: frames, host: h, plan: plan, incoming: keys, incomingCount: k % 8 == 0 ? 1 : 0, out: out, capacity: 1024)
    frame += Int64(frames)
}
let pct = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9 / 60 * 100
print(String(format: "velocity CPU: hard-hit track, %d events out: %.4f %% of one core", emitted, pct))
if pct > 2 { print("  FAIL over 2 % of a core"); failed.append("cpu") }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/stubs.swift" "$work/lifted.swift" "$app/Model/MIDIInputRouting.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Model/MIDI2Note.swift" "$app/Model/MidiControls.swift" \
  "$app/Model/Scales.swift" "$app/Model/PunchRecording.swift" "$app/Engine/Flashback.swift" "$app/Engine/MidiTrackPlayer.swift" \
  "$app/Model/TrackPlayback.swift" "$app/Model/ChordFollow.swift" "$app/Model/NoteVelocity.swift" "$app/Tests/VelocityParitySelfTest.swift" "$work/main.swift" -o "$work/velocity"
"$work/velocity"

fail=0
rule() { if ! grep -qF "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule Model/Session.swift '@Published var noteVelocity = NoteVelocity.newNotes' "new notes must start at the hard default"
rule Editors/PianoRollView.swift 'ForEach(NoteVelocity.menu' "the Alternate theme's New notes menu must offer the shared list"
rule Editors/PianoRollView.swift 'defaultValue: Double(NoteVelocity.newNotes - 1) / 126' "the Alternate Vel slider must reset to the default"
rule Editors/BeatSequencerView.swift 'ForEach(NoteVelocity.menu' "the Step Sequencer's VEL menu must offer the shared list"
rule Editors/RollNoteGrid.swift 'velocity: velocity)], trackID: track.id, seconds: NoteVelocity.auditionSeconds)' "a drawn note must sound long enough to hear"
rule Editors/RollNoteGrid.swift 'lengthBeats: drawnLength(at: start, pitch: p)' "the Pencil's note must take NewNoteLength, not one snap"
rule Editors/RollNoteGrid.swift 'session.lastNoteLength = n.lengthBeats' "a tapped note must set the next note's length"
rule Model/Session+Files.swift 'v.newNoteVelocity = noteVelocity' "the new-note velocity must save with the song"
rule Model/ProjectRecall.swift 'NoteVelocity.restored' "older songs must read through the legacy rule"
for f in Editors/RollNoteGrid.swift Editors/PianoRollView.swift UI/PlaySurfaceView.swift UI/KeyHost.swift; do
  if grep -nE 'velocity: (100|80|64)\b' "$app/$f" >/dev/null; then echo "  FAIL $f puts notes down at a fixed velocity"; fail=1; fi
done
[ $fail -eq 0 ] && echo "velocity sources: ok"
exit $fail
