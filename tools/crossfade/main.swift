// R CROSSFADE: crossfades between two audio clips on one track (Model/Crossfades.swift).
import Foundation

var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: @autoclosure () -> String) { if ok { passed += 1 } else { failed.append(msg()) } }
func near(_ a: Double, _ b: Double, _ e: Double = 1e-9) -> Bool { abs(a - b) <= e }

func clip(_ start: Double, _ length: Double, offset: Double = 0, kind: RegionKind = .audio) -> Region {
    var r = Region(kind: kind, name: "c", startBeats: start, lengthBeats: length)
    r.offsetBeats = offset
    return r
}

// Partners: touching and overlapping audio clips pair up; gaps, MIDI, looped and muted clips don't.
do {
    let a = clip(0, 8), b = clip(8, 8, offset: 4), far = clip(20, 4)
    let all = [a, b, far]
    check(Crossfade.rightPartner(of: a, in: all)?.id == b.id, "touching clips: the right clip is the left one's partner")
    check(Crossfade.leftPartner(of: b, in: all)?.id == a.id, "touching clips: the left clip is the right one's partner")
    check(Crossfade.rightPartner(of: b, in: all) == nil, "a gap means no partner")
    check(Crossfade.leftPartner(of: far, in: all) == nil, "a gap means no partner (left)")
    var looped = b; looped.looped = true
    check(Crossfade.rightPartner(of: a, in: [a, looped]) == nil, "looped clips take no crossfade")
    var muted = b; muted.muted = true
    check(Crossfade.rightPartner(of: a, in: [a, muted]) == nil, "muted clips take no crossfade")
    let midi = clip(8, 8, kind: .midi)
    check(Crossfade.rightPartner(of: a, in: [a, midi]) == nil, "MIDI clips take no crossfade")
    let over = clip(6, 8, offset: 4)
    check(Crossfade.rightPartner(of: a, in: [a, over])?.id == over.id, "overlapping clips pair up")
    check(near(Crossfade.junction(a, over), 7), "the junction of an overlap is its middle")
    check(near(Crossfade.junction(a, b), 8), "the junction of touching clips is the join")
    let inside = clip(2, 3)
    check(Crossfade.rightPartner(of: a, in: [a, inside]) == nil, "a clip lying inside another is no partner")
    let nearest = clip(8, 2, offset: 4), later = clip(7.5, 4, offset: 4)
    check(Crossfade.rightPartner(of: a, in: [a, nearest, later])?.id == later.id, "the earliest-starting right clip is the partner")
}

// Applying: the overlap equals both fades and is centred on the junction.
for len in stride(from: 0.25, through: 6.0, by: 0.25) {
    let a = clip(0, 8), b = clip(8, 8, offset: 8)
    let (na, nb) = Crossfade.applied(left: a, right: b, length: len, leftContentBeats: 32)
    let overlap = na.endBeats - nb.startBeats
    check(near(overlap, len), "length \(len): the overlap is the crossfade (\(overlap))")
    check(near(na.fadeOutBeats, overlap) && near(nb.fadeInBeats, overlap), "length \(len): both fades span the overlap")
    check(near((na.endBeats + nb.startBeats) / 2, 8), "length \(len): centred on the join")
    check(near(Crossfade.length(na, nb), len), "length \(len): read back")
    check(near(na.startBeats, 0) && near(na.offsetBeats, 0), "length \(len): the left clip's start stays")
    check(near(nb.endBeats, 16), "length \(len): the right clip's end stays")
    // Every beat of the song plays the same audio as before: the right clip's content stays put.
    check(near(nb.startBeats - nb.offsetBeats, b.startBeats - b.offsetBeats), "length \(len): the right clip's audio doesn't slide")
    // Back off: 0 = the clips meet at the join again with no fades there.
    let (oa, ob) = Crossfade.applied(left: na, right: nb, length: 0, leftContentBeats: 32)
    check(near(oa.endBeats, 8) && near(ob.startBeats, 8) && oa.fadeOutBeats == 0 && ob.fadeInBeats == 0, "length \(len): 0 takes it off")
    check(Crossfade.length(oa, ob) == 0, "length \(len): none read back")
    // Re-applying from the crossfaded pair keeps the same junction.
    let (ra, rb) = Crossfade.applied(left: na, right: nb, length: len / 2, leftContentBeats: 32)
    check(near((ra.endBeats + rb.startBeats) / 2, 8) && near(ra.endBeats - rb.startBeats, len / 2), "length \(len): narrowing stays centred")
}

// Hidden audio limits each side.
do {
    let a = clip(0, 8), b = clip(8, 8, offset: 1)
    let (na, nb) = Crossfade.applied(left: a, right: b, length: 4, leftContentBeats: 9)
    check(near(nb.startBeats, 7), "the right clip reaches back only as far as its hidden audio (1 beat)")
    check(near(na.endBeats, 9), "the left clip runs on only as far as its file (1 beat)")
    check(near(na.fadeOutBeats, 2) && near(nb.fadeInBeats, 2), "the fades span the overlap it got")
    let (xa, xb) = Crossfade.applied(left: a, right: clip(8, 8), length: 4, leftContentBeats: 8)
    check(Crossfade.length(xa, xb) == 0 && near(xa.endBeats, 8) && near(xb.startBeats, 8), "no hidden audio either side: no crossfade")
    let (ua, ub) = Crossfade.applied(left: a, right: b, length: 4, leftContentBeats: nil)
    check(near(ua.endBeats, 10) && near(ub.startBeats, 7), "unknown file length counts as enough")
}

// Never past the other clip's far end; other fades shrink to fit.
do {
    var a = clip(0, 2); a.fadeInBeats = 1.8
    var b = clip(2, 1, offset: 8); b.fadeOutBeats = 0.9
    let (na, nb) = Crossfade.applied(left: a, right: b, length: 10, leftContentBeats: 64)
    check(na.endBeats <= b.endBeats - Region.minimumLengthBeats + 1e-9, "the left clip stops short of the right clip's end")
    check(nb.startBeats >= a.startBeats + Region.minimumLengthBeats - 1e-9, "the right clip stops short of the left clip's start")
    check(na.fadeInBeats + na.fadeOutBeats <= na.lengthBeats + 1e-9, "the left clip's fades fit")
    check(nb.fadeInBeats + nb.fadeOutBeats <= nb.lengthBeats + 1e-9, "the right clip's fades fit")
}

// A side with a crossfade is found from either clip; a plain fade or a bare join is not one.
do {
    let a = clip(0, 8), b = clip(8, 8, offset: 8)
    let (na, nb) = Crossfade.applied(left: a, right: b, length: 2, leftContentBeats: 32)
    check(Crossfade.active(nb, atStart: true, in: [na, nb]).map { $0.left.id == a.id && $0.right.id == b.id } == true, "the right clip's start finds the crossfade")
    check(Crossfade.active(na, atStart: false, in: [na, nb]).map { $0.left.id == a.id && $0.right.id == b.id } == true, "the left clip's end finds the crossfade")
    check(Crossfade.active(na, atStart: true, in: [na, nb]) == nil && Crossfade.active(nb, atStart: false, in: [na, nb]) == nil, "the far sides have none")
    var faded = b; faded.fadeInBeats = 1
    check(Crossfade.active(faded, atStart: true, in: [a, faded]) == nil, "touching clips with a plain fade: no crossfade")
}

// Drag: twice the distance from the junction, either side.
check(near(Crossfade.dragged(to: 9, junction: 8), 2) && near(Crossfade.dragged(to: 7, junction: 8), 2), "a drag asks for twice its distance")

// Equal power: the engine's sine fades over the overlap sum to constant power (no dip, no bump).
do {
    var worst = 0.0
    for i in 0...1000 {
        let t = Double(i) / 1000
        let gin = sin(t * .pi / 2), gout = sin((1 - t) * .pi / 2)
        worst = max(worst, abs(gin * gin + gout * gout - 1))
    }
    check(worst < 1e-9, "equal-power: in² + out² = 1 across the crossfade (worst \(worst))")
}

// Automatic crossfades (AutoCrossfade): joins a moved / pasted / trimmed clip makes.
do {
    let L = 0.5
    let a = clip(0, 8), b = clip(8, 8, offset: 4)
    var out = AutoCrossfade.apply([a, b], touched: [b.id], length: L, content: { _ in 32 })
    check(near(Crossfade.length(out[0], out[1]), L), "auto: touching clips get the crossfade (\(Crossfade.length(out[0], out[1])))")
    check(near((out[0].endBeats + out[1].startBeats) / 2, 8), "auto: centred on the join")
    out = AutoCrossfade.apply([a, b], touched: [a.id], length: L, content: { _ in 32 })
    check(near(Crossfade.length(out[0], out[1]), L), "auto: the left clip moved works the same")
    out = AutoCrossfade.apply([a, b], touched: [], length: L, content: { _ in 32 })
    check(out == [a, b], "auto: clips no edit touched stay as they are")
    out = AutoCrossfade.apply([a, b], touched: [b.id], length: 0, content: { _ in 32 })
    check(out == [a, b], "auto: Off changes nothing")
    let over = clip(6, 8, offset: 4)
    out = AutoCrossfade.apply([a, over], touched: [over.id], length: L, content: { _ in 32 })
    check(near(Crossfade.length(out[0], out[1]), L) && near((out[0].endBeats + out[1].startBeats) / 2, 6),
          "auto: an overlap is taken over by the later clip from its start, crossfaded there")
    check(near(out[1].endBeats, over.endBeats) && near(out[1].startBeats - out[1].offsetBeats, over.startBeats - over.offsetBeats),
          "auto: the later clip's audio stays where it was")
    var faded = b; faded.fadeInBeats = 2
    out = AutoCrossfade.apply([a, faded], touched: [faded.id], length: L, content: { _ in 32 })
    check(out == [a, faded], "auto: a fade of the clip's own on that side is kept")
    let x = Crossfade.applied(left: a, right: b, length: 2, leftContentBeats: 32)
    out = AutoCrossfade.apply([x.left, x.right], touched: [x.right.id], length: L, content: { _ in 32 })
    check(near(Crossfade.length(out[0], out[1]), 2), "auto: a crossfade already there keeps its length")
    let gap = clip(10, 4, offset: 4)
    out = AutoCrossfade.apply([a, gap], touched: [gap.id], length: L, content: { _ in 32 })
    check(out == [a, gap], "auto: a gap gets nothing")
    let m1 = clip(0, 8, kind: .midi), m2 = clip(8, 8, offset: 4, kind: .midi)
    out = AutoCrossfade.apply([m1, m2], touched: [m2.id], length: L, content: { _ in 32 })
    check(out == [m1, m2], "auto: MIDI clips get nothing")
    let c = clip(16, 4, offset: 4)
    out = AutoCrossfade.apply([a, b, c], touched: [b.id], length: L, content: { _ in 32 })
    check(near(Crossfade.length(out[0], out[1]), L) && near(Crossfade.length(out[1], out[2]), L), "auto: both sides of a clip dropped between two")
    check(near(AutoCrossfade.beats(ms: 10, tempo: 120), 0.02), "auto: 10 ms at 120 BPM is 0.02 beats")
    for yes in ["Move region", "Move 3 regions", "Copy region", "Copy 2 regions", "Paste region", "Paste regions", "Trim region",
                "Trim 4 regions", "Nudge right", "Copy clip to track"] {
        check(AutoCrossfade.applies(to: yes), "auto: \(yes) applies it")
    }
    for no in ["Crossfade", "Fade", "Split", "Move Track", "Copy automation to Volume", "Paste notes", "Trim Note Ends"] {
        check(!AutoCrossfade.applies(to: no), "auto: \(no) leaves crossfades alone")
    }
    var moved = b; moved.startBeats = 9
    check(AutoCrossfade.touched(before: [a, b], after: [a, moved]) == [b.id], "auto: a moved clip is touched")
    let fresh = clip(30, 2)
    check(AutoCrossfade.touched(before: [a, b], after: [a, b, fresh]) == [fresh.id], "auto: a new clip is touched")
    var gained = b; gained.gainDecibels = -3
    check(AutoCrossfade.touched(before: [a, b], after: [a, gained]).isEmpty, "auto: a clip that only changed gain isn't")
}

print("crossfade: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }

// CPU: a live crossfade drag step on the main thread (never on the audio thread).
let many = (0..<64).map { clip(Double($0) * 4, 4, offset: 2) }
let t0 = DispatchTime.now().uptimeNanoseconds
var sink = 0.0
for i in 0..<20000 {
    let b = many[i % 63 + 1]
    if let a = Crossfade.leftPartner(of: b, in: many) {
        let p = Crossfade.applied(left: a, right: b, length: Double(i % 8) / 4, leftContentBeats: 64)
        sink += Crossfade.length(p.left, p.right)
    }
}
let us = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e3 / 20000
print(String(format: "crossfade CPU: one drag step on a 64-clip track: %.2f µs (main thread, per pointer move) [%.0f]", us, sink))
if us > 200 { print("  FAIL a crossfade step takes over 0.2 ms"); failed.append("cpu") }
if !failed.isEmpty { exit(1) }
