#!/bin/sh
# Quick swipe comping (Model/SwipeComp.swift) on Linux (no Xcode): lifts Region, the audio take
# folder rules and the SwipeComp rules, then swipes takes across folders and checks the cuts,
# the active takes, the joins and that every piece's audio stays lined up.
# Usage: tools/swipecomp/check.sh [path/to/swiftc]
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
  awk '/^enum SwipeComp/,/^}/' "$app/Model/SwipeComp.swift"
} > "$work/lifted.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func expect(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failed.append(msg) } }
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

// Three takes recorded at different file positions, packed into one folder over beats 4…20.
func folderTrack() -> (Track, UUID, [UUID]) {
    let clips = [UUID(), UUID(), UUID()]
    var parts: [Region] = []
    for (i, c) in clips.enumerated() {
        var r = Region(kind: .audio, name: "Vox", startBeats: 4, lengthBeats: 16)
        r.audioClipID = c
        r.offsetBeats = Double(i) * 2          // each take's file starts at a different place
        r.gainDecibels = Double(-i)
        parts.append(r)
    }
    var f = Region.takeFolder(packing: parts)
    f.fadeInBeats = 0.5; f.fadeOutBeats = 1
    var other = Region(kind: .audio, name: "Other", startBeats: 30, lengthBeats: 4)
    other.audioClipID = UUID()
    return (Track(regions: [f, other]), f.id, clips)
}
// The file position (beats from file start) each take is playing at song beat `b`.
func fileBeat(_ t: Track, _ b: Double) -> (clip: UUID?, pos: Double)? {
    guard let r = t.regions.first(where: { $0.isTakeFolder && $0.startBeats <= b + 1e-9 && $0.endBeats > b + 1e-9 }) else { return nil }
    return (r.audioClipID, b - r.startBeats + r.offsetBeats)
}

do { // one swipe in the middle: three pieces, middle plays take 0, outer keep take 2
    var (t, id, clips) = folderTrack()
    let before = fileBeat(t, 6)!.pos
    let truthTake0At10: Double = { var r = t.region(id)!; r.activate(take: 0); return 10 - r.startBeats + r.offsetBeats }()
    expect(SwipeComp.swipe(&t, folder: id, take: 0, from: 12, to: 8), "swipe changed nothing")
    let plays = SwipeComp.plays(of: id, in: t)
    expect(plays.count == 3, "middle swipe should leave 3 pieces, got \(plays.count)")
    expect(plays.map(\.take) == [2, 0, 2], "takes \(plays.map(\.take))")
    expect(near(plays[0].end, 8) && near(plays[1].start, 8) && near(plays[1].end, 12) && near(plays[2].start, 12), "cut points \(plays)")
    expect(near(fileBeat(t, 6)!.pos, before), "left piece audio moved")
    expect(fileBeat(t, 10)!.clip == clips[0], "middle should play take 0's file")
    expect(near(fileBeat(t, 10)!.pos, truthTake0At10), "middle take 0 not lined up: \(fileBeat(t, 10)!.pos) vs \(truthTake0At10)")
    let fam = SwipeComp.family(of: plays.count > 0 ? t.regions.first { $0.isTakeFolder }!.id : id, in: t)
    expect(near(fam.first!.fadeInBeats, 0.5) && near(fam.last!.fadeOutBeats, 1), "outer fades lost")
    expect(fam.dropFirst().allSatisfy { near($0.fadeInBeats, 0) } && fam.dropLast().allSatisfy { near($0.fadeOutBeats, 0) }, "inner fades should be 0")
    expect(near(fam[1].gainDecibels, 0), "take 0 gain should come with it, got \(fam[1].gainDecibels)")
    expect(t.regions.contains { $0.name == "Other" }, "other region touched")
    expect(fam.allSatisfy { $0.takes.count == 3 }, "pieces must keep every take")

    // swipe take 2 back over the same stretch: one piece again, exactly the original
    let mid = fam[1].id
    expect(SwipeComp.swipe(&t, folder: mid, take: 2, from: 8, to: 12), "swipe back changed nothing")
    let back = SwipeComp.family(of: t.regions.first { $0.isTakeFolder }!.id, in: t)
    expect(back.count == 1, "swipe back should rejoin into 1 piece, got \(back.count)")
    expect(near(back[0].startBeats, 4) && near(back[0].lengthBeats, 16), "rejoined span wrong")
    expect(near(fileBeat(t, 6)!.pos, before) && near(back[0].fadeOutBeats, 1), "rejoined audio or fade wrong")
}
do { // swipe from the folder start: two pieces; past the folder edges is clamped
    var (t, id, _) = folderTrack()
    expect(SwipeComp.swipe(&t, folder: id, take: 1, from: -10, to: 10), "edge swipe changed nothing")
    let p = SwipeComp.plays(of: t.regions.first { $0.isTakeFolder }!.id, in: t)
    expect(p.count == 2 && p.map(\.take) == [1, 2] && near(p[0].start, 4) && near(p[0].end, 10), "edge swipe \(p)")
    let any = t.regions.first { $0.isTakeFolder }!.id
    expect(SwipeComp.swipe(&t, folder: any, take: 1, from: 0, to: 100), "whole swipe changed nothing")
    let w = SwipeComp.plays(of: any, in: t)
    expect(w.count == 1 && w[0].take == 1 && near(w[0].start, 4) && near(w[0].end, 20), "whole swipe \(w)")
}
do { // refused: a take that doesn't exist, a stretch shorter than the finest grid, a plain region
    var (t, id, _) = folderTrack()
    let copy = t.regions
    expect(!SwipeComp.swipe(&t, folder: id, take: 3, from: 8, to: 12), "take 3 accepted")
    expect(!SwipeComp.swipe(&t, folder: id, take: 0, from: 8, to: 8 + 1.0 / 512), "tiny swipe accepted")
    expect(!SwipeComp.swipe(&t, folder: t.regions[1].id, take: 0, from: 30, to: 32), "plain region accepted")
    expect(!SwipeComp.swipe(&t, folder: id, take: 2, from: 8, to: 12), "swiping the playing take changed something")
    expect(t.regions == copy, "a refused swipe changed regions")
}
do { // two swipes side by side with different takes, then a third that bridges them
    var (t, id, _) = folderTrack()
    SwipeComp.swipe(&t, folder: id, take: 0, from: 6, to: 10)
    let a = t.regions.first { $0.isTakeFolder }!.id
    SwipeComp.swipe(&t, folder: a, take: 1, from: 10, to: 14)
    var p = SwipeComp.plays(of: a, in: t)
    expect(p.map(\.take) == [2, 0, 1, 2], "side by side \(p.map(\.take))")
    SwipeComp.swipe(&t, folder: a, take: 0, from: 8, to: 16)
    p = SwipeComp.plays(of: t.regions.first { $0.isTakeFolder }!.id, in: t)
    expect(p.map(\.take) == [2, 0, 2], "bridge \(p.map(\.take))")
    expect(near(p[1].start, 6) && near(p[1].end, 16), "bridge span \(p)")
    // every piece of a family lines up: the same take's file position is continuous across cuts
    let fam = SwipeComp.family(of: t.regions.first { $0.isTakeFolder }!.id, in: t)
    for (l, r) in zip(fam, fam.dropFirst()) {
        var x = l, y = r; x.activate(take: 0); y.activate(take: 0)
        expect(near(x.offsetBeats + x.lengthBeats, y.offsetBeats), "take 0 not continuous at \(r.startBeats)")
    }
}
print("swipecomp: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/stubs.swift" "$work/lifted.swift" "$app/Model/MIDI2Voice.swift" "$app/Model/MIDITakeFolders.swift" "$work/main.swift" -o "$work/swipecomp"
"$work/swipecomp"
