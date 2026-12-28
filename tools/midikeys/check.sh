#!/bin/sh
# MIDI keyboards on Linux (no Xcode): a track's MIDI Input / MIDI In Channel filter, device port
# numbers, recorded controller data (sustain, wheels, bend) in regions, and the MIDI track player
# recording, playing, chasing and releasing it. Compiles Model/MIDIInputRouting.swift,
# Model/MidiControls.swift, Engine/MidiTrackPlayer.swift with the pure parts it uses (Scale Lock,
# Label Punch, Flashback's ring, the Region and MidiNote types lifted out of Model/Regions.swift)
# and runs Tests/MIDIKeyboardSelfTest.swift, then times the player with recorded controllers
# (CPU, percent of one core). Usage: tools/midikeys/check.sh [path/to/swiftc]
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
  awk '/^enum GrooveSwing/,/^}/' "$app/Model/BeatGrid.swift"
  awk '/^enum InstrumentScale/,/^}/' "$app/Model/Settings.swift"
  awk '/^struct TuningSettings/,/^}/' "$app/Model/Settings.swift"
  echo "enum AUv3Unit {"
  awk '/    struct MIDIEventBytes \{/,/^    \}/' "$app/Engine/AUv3Host.swift"
  echo "}"
  # A MIDI region's Quantize and playback rows (Region.params, Region.playbackNotes).
  cat "$app/Model/RegionQuantize.swift"
} > "$work/lifted.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
MIDIKeyboardSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
MIDI2SelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("midikeys: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }

// CPU: one MIDI track playing a dense take (a chord every beat, pedal every bar, a bend sweep of
// 64 moves a beat), 256-frame blocks at 48 kHz, with a locate every 64 blocks (the chase).
var region = Region(kind: .midi, name: "CPU", startBeats: 0, lengthBeats: 256)
for b in 0..<256 { for p in [60, 64, 67, 71] { region.notes.append(MidiNote(pitch: p, startBeats: Double(b), lengthBeats: 0.9, velocity: 90)) } }
for bar in 0..<64 {
    region.controls.append(MidiControl(beat: Double(bar * 4), controller: 64, value: 127))
    region.controls.append(MidiControl(beat: Double(bar * 4) + 3.9, controller: 64, value: 0))
}
for i in 0..<(256 * 64) { region.controls.append(MidiControl(beat: Double(i) / 64, controller: MidiControl.pitchBend, value: 8192 + (i % 64) * 100)) }
region.controls.sort { $0.beat < $1.beat }
let plan = MidiPlan.build(regions: [region])
let player = MidiTrackPlayer()
let frames = 256, sr = 48000.0
let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1024)
let none = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1)
let blocks = Int(sr * 60 / Double(frames))      // one minute of audio
var frame: Int64 = 0, emitted = 0
let start = DispatchTime.now().uptimeNanoseconds
for k in 0..<blocks {
    if k % 64 == 0 { frame = Int64(k) * 1000 % Int64(sr * 100) }
    let beat = Double(frame) / (sr * 60 / 120)
    let h = HostTiming(tempo: 120, beat: beat, playing: true, recording: false, sampleRate: sr, valid: true, frame: frame)
    emitted += player.process(frames: frames, host: h, plan: plan, incoming: none, incomingCount: 0, out: out, capacity: 1024)
    frame += Int64(frames)
}
let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
let pct = seconds / 60 * 100
print(String(format: "midikeys CPU: player with %d controller moves, %d events out: %.4f %% of one core", plan.controls.count, emitted, pct))
if pct > 2 { print("  FAIL over 2 % of a core"); failed.append("cpu") }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/stubs.swift" "$work/lifted.swift" "$app/Model/MIDIInputRouting.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Model/MIDI2Note.swift" "$app/Model/MidiControls.swift" \
  "$app/Model/Scales.swift" "$app/Model/PunchRecording.swift" "$app/Engine/Flashback.swift" "$app/Engine/MidiTrackPlayer.swift" "$app/Model/TrackPlayback.swift" "$app/Model/ChordFollow.swift" \
  "$app/Tests/MIDIKeyboardSelfTest.swift" "$app/Tests/MIDI2SelfTest.swift" "$app/Engine/PreviewSynth.swift" "$app/Engine/Tuning.swift" "$app/Engine/MasterPitchMIDI.swift" "$work/main.swift" -o "$work/midikeys"
"$work/midikeys"
