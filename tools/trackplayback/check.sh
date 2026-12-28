#!/bin/sh
# Track Inspector playback parameters on Linux (no Xcode): Transpose, Velocity, Key / Velocity
# Limit, Delay, No Transpose (Song Transpose) and No Reset. Compiles Model/TrackPlayback.swift
# with the MIDI track player and the pure parts it uses (as tools/midikeys does), runs
# Tests/TrackPlaybackSelfTest.swift, times a shaped track playing a dense take with live keys
# (CPU, percent of one core), then checks the sources keep the rules.
# Usage: tools/trackplayback/check.sh [path/to/swiftc]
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
  echo "enum AUv3Unit {"
  awk '/    struct MIDIEventBytes \{/,/^    \}/' "$app/Engine/AUv3Host.swift"
  echo "}"
  # A MIDI region's Quantize and playback rows (Region.params, Region.playbackNotes).
  cat "$app/Model/RegionQuantize.swift"
} > "$work/lifted.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
TrackPlaybackSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("trackplayback: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }

// CPU: a shaped MIDI track (transposed, offset, limited, delayed) playing a chord every beat
// with a live key pressed and released every 8 blocks, 256-frame blocks at 48 kHz, one minute.
var region = Region(kind: .midi, name: "CPU", startBeats: 0, lengthBeats: 256)
for b in 0..<256 { for p in [48, 60, 64, 67, 71, 84] { region.notes.append(MidiNote(pitch: p, startBeats: Double(b), lengthBeats: 0.9, velocity: 40 + b % 80)) } }
var pb = TrackPlayback(); pb.transpose = 7; pb.velocity = 12; pb.setKeyLimit(low: 50); pb.setKeyLimit(high: 80); pb.delayMs = 20
let shape = pb.shape(songTranspose: -3, ignoresSong: false, tempo: 120)
let t0 = DispatchTime.now().uptimeNanoseconds
let plan = MidiPlan.build(regions: [region], shape: shape)
let buildMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
let player = MidiTrackPlayer()
player.shape = shape
let frames = 256, sr = 48000.0
let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1024)
let keys = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 2)
let blocks = Int(sr * 60 / Double(frames))
var frame: Int64 = 0, emitted = 0
let start = DispatchTime.now().uptimeNanoseconds
for k in 0..<blocks {
    let beat = Double(frame) / (sr * 60 / 120)
    let h = HostTiming(tempo: 120, beat: beat, playing: true, recording: false, sampleRate: sr, valid: true, frame: frame)
    keys[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 10, length: 3, b0: k % 16 < 8 ? 0x90 : 0x80, b1: UInt8(55 + k % 12), b2: 90, port: 0)
    emitted += player.process(frames: frames, host: h, plan: plan, incoming: keys, incomingCount: k % 8 == 0 ? 1 : 0, out: out, capacity: 1024)
    frame += Int64(frames)
}
let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
let pct = seconds / 60 * 100
print(String(format: "trackplayback CPU: shaped track, %d events out: %.4f %% of one core; plan of 1,536 notes built in %.2f ms", emitted, pct, buildMs))
if pct > 2 { print("  FAIL over 2 % of a core"); failed.append("cpu") }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/stubs.swift" "$work/lifted.swift" "$app/Model/MIDIInputRouting.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Model/MIDI2Note.swift" "$app/Model/MidiControls.swift" \
  "$app/Model/Scales.swift" "$app/Model/PunchRecording.swift" "$app/Engine/Flashback.swift" "$app/Engine/MidiTrackPlayer.swift" \
  "$app/Model/TrackPlayback.swift" "$app/Model/ChordFollow.swift" "$app/Tests/TrackPlaybackSelfTest.swift" "$work/main.swift" -o "$work/trackplayback"
"$work/trackplayback"

fail=0
rule() { if ! grep -q "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule Engine/AudioEngine.swift 'MidiPlan.build(regions: trackRegions, shape: shape, follow: follow)' "regions must play through the track's shape and Follow Chords"
rule Engine/AudioEngine.swift 'cached.follow == follow' "a chord change must rebuild a following track's plan"
rule Engine/AudioEngine.swift 'cached.shape == shape' "a changed shape must rebuild the plan"
rule Engine/AudioEngine.swift 'p.shape = shape' "live keys must play through the track's shape"
rule Model/Session+Tracks.swift 'playback != after.playback' "a frozen track's playback parameters must be locked"
rule UI/TrackInspectorPanel.swift 'session.setTrackPlayback(track.id, "Transpose"' "the Inspector's Transpose row must edit the track"
rule UI/SettingsProjectPanes.swift 'setSongTranspose' "Song Transpose must be in Settings › Project"
if grep -q 'notBuilt(' "$app/UI/TrackInspectorPanel.swift"; then echo "  FAIL the Inspector still has rows marked not built"; fail=1; fi
[ $fail -eq 0 ] && echo "trackplayback sources: ok"
exit $fail
