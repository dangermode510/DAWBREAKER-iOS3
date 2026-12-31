#!/bin/sh
# Snap Edits to Zero Crossings (Model/ClipZeroCrossing.swift) and the drag edit modes
# (Model/DragEditMode.swift) on Linux (no Xcode): lifts Region and the two rule sets, then checks
# that cuts land on real zero crossings of what the clip plays (offset, looped, stretched clips)
# and where Grid / Slip / Spot land a drag.
# Usage: tools/zerocross/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
enum TrackColor: String, Codable { case red }
struct ChordMark: Codable, Equatable {}
enum StretchMode: String, Codable { case auto }
struct WarpMarker: Codable, Equatable {}
extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }
struct Track {
    var regions: [Region] = []
    func region(_ id: UUID) -> Region? { regions.first { $0.id == id } }
}
SWIFT
{
  echo "import Foundation"
  awk '/^enum RegionKind/' "$app/Model/Regions.swift"
  awk '/^struct Region: Codable/,/^}/' "$app/Model/Regions.swift"
  awk '/^extension Region \{/,/^}/' "$app/Model/Regions.swift"
  awk '/^struct MidiNote: Codable/,/^}/' "$app/Model/Regions.swift"
  awk '/^enum GrooveSwing/,/^}/' "$app/Model/BeatGrid.swift"
  awk '/^struct MidiControl: Codable/,/^}/' "$app/Model/MidiControls.swift"
  awk '/^enum MidiControls /,/^}/' "$app/Model/MidiControls.swift"
  awk '/^struct AudioTake: Codable/,/^}/' "$app/Model/AudioTakesChords.swift"
  awk '/^extension Region \{/,/^}/' "$app/Model/AudioTakesChords.swift"
  cat "$app/Model/RegionQuantize.swift"
  awk '/^enum ClipZeroCrossing/,/^}/' "$app/Model/ClipZeroCrossing.swift"
  awk '/^enum DragEditMode/,/^}/' "$app/Model/DragEditMode.swift"
} > "$work/lifted.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func expect(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failed.append(msg) } }

let rate = 48_000.0, tempo = 120.0          // 1 beat = 0.5 s = 24 000 frames
// A 100 Hz sine starting at phase 0.3: crossings every 240 frames, none on a whole beat.
let n = 48_000 * 8
let wave: [Float] = (0..<n).map { Float(sin(2 * Double.pi * 100 * Double($0) / rate + 0.3)) }
func crossesAt(_ f: Int) -> Bool { f > 0 && f < n && (wave[f] == 0 || (wave[f - 1] < 0) != (wave[f] < 0)) }
func frame(_ beat: Double, _ r: Region) -> Int {
    Int(((ClipZeroCrossing.fileSeconds(at: beat, in: r, tempo: tempo) ?? -1) * rate).rounded())
}

do { // nearest(): finds a real crossing, the closest one, and gives up beyond reach
    let f = 10_000
    let z = ClipZeroCrossing.nearest(to: f, frames: n, reach: 480) { wave[$0] }
    expect(crossesAt(z), "nearest isn't a crossing (\(z))")
    expect(abs(z - f) <= 120, "nearest is \(abs(z - f)) frames away; crossings are every 240")
    var closer = false
    for d in 0..<abs(z - f) where crossesAt(f - d) || crossesAt(f + d) { closer = true }
    expect(!closer, "a closer crossing was skipped")
    let flat: [Float] = Array(repeating: 0.5, count: 1000)
    expect(ClipZeroCrossing.nearest(to: 500, frames: 1000, reach: 100) { flat[$0] } == 500, "no crossing should leave the frame")
    expect(ClipZeroCrossing.nearest(to: 1, frames: 2, reach: 10) { _ in 0 } == 1, "tiny buffer")
}
do { // a plain clip with an offset: the moved beat is a crossing in the file, within 10 ms
    var r = Region(kind: .audio, name: "A", startBeats: 8, lengthBeats: 4)
    r.offsetBeats = 1.37
    for cut in [9.0, 10.25, 11.5] {
        let b = ClipZeroCrossing.beat(near: cut, in: r, tempo: tempo, sampleRate: rate, frames: n) { wave[$0] }
        expect(crossesAt(frame(b, r)), "cut \(cut) didn't land on a crossing")
        expect(abs(b - cut) * 60 / tempo <= ClipZeroCrossing.reachSeconds + 1e-9, "cut \(cut) moved more than 10 ms")
    }
}
do { // a looped clip: the file position wraps with the loop
    var r = Region(kind: .audio, name: "L", startBeats: 0, lengthBeats: 8, looped: true)
    r.loopLengthBeats = 2
    let b = ClipZeroCrossing.beat(near: 5.1, in: r, tempo: tempo, sampleRate: rate, frames: n) { wave[$0] }
    let f = frame(b, r)
    expect(f < 2 * 24_000, "looped position didn't wrap (\(f))")
    expect(crossesAt(f), "looped cut isn't a crossing")
}
do { // a clip that follows the tempo, or a MIDI clip: left on the grid
    var r = Region(kind: .audio, name: "S", startBeats: 0, lengthBeats: 8)
    r.followTempo = true
    expect(ClipZeroCrossing.beat(near: 3, in: r, tempo: tempo, sampleRate: rate, frames: n) { wave[$0] } == 3, "stretched clip moved")
    let m = Region(kind: .midi, name: "M", startBeats: 0, lengthBeats: 8)
    expect(ClipZeroCrossing.fileSeconds(at: 3, in: m, tempo: tempo) == nil, "MIDI clip mapped")
}
do { // drag modes
    let snap: (Double) -> Double = { ($0 / 0.25).rounded() * 0.25 }
    expect(DragEditMode.grid.land(3.13, snap: snap) == 3.25, "grid should snap")
    expect(DragEditMode.spot.land(3.13, snap: snap) == 3.25, "spot drags (trims, copies) snap")
    expect(DragEditMode.slip.land(3.13, snap: snap) == 3.13, "slip should land where let go")
    expect(DragEditMode.slip.land(-2, snap: snap) == 0, "slip never before bar 1")
    expect(DragEditMode.allCases.map(\.rawValue) == ["Grid", "Slip", "Spot"], "menu order")
}
print("zerocross: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/stubs.swift" "$work/lifted.swift" "$app/Model/MIDI2Voice.swift" "$app/Model/MIDITakeFolders.swift" "$work/main.swift" -o "$work/zerocross"
"$work/zerocross"
