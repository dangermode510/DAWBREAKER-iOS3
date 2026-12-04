import Foundation

var failures = 0, passed = 0
func check(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failures += 1; print("FAIL: \(msg)") } }

// Widths
check(QuickCardMetrics.width(controls: 0) == 170 && QuickCardMetrics.width(controls: 3) == 186, "card widths")
check(QuickCardMetrics.pitch(controls: 3) == 198 && QuickCardMetrics.pitch(controls: 3, recordMark: true) == 220, "room with gap and record mark")

// Landing → chain position, every pair.
for from in 0..<8 { for landing in 0..<8 {
    let at = PluginSlotDrop.insertAt(from: from, landing: landing)
    check(PluginSlotDrop.movedPosition(from: from, insertAt: at) == (landing == from ? nil : landing), "landing \(landing) from \(from)")
} }

// Cards of different widths.
let cards = (0..<4).map { _ in UUID() }
let widths = [QuickCardMetrics.pitch(controls: 3), QuickCardMetrics.pitch(controls: 0),
              QuickCardMetrics.pitch(controls: 3, recordMark: true), QuickCardMetrics.pitch(controls: 2)]
let p0 = RackUnitReorder.plan(ids: cards, widths: widths, moving: 0)!
check(p0.isNoMove(20), "short drag stays")
check(RackUnitReorder.landing(p0, before: p0.before(130)) == 1, "past the next middle lands second")
check(RackUnitReorder.landing(p0, before: p0.before(10_000)) == 3, "far right lands last")
check(p0.offsets(130)[cards[1]] == -widths[0], "passed card slides by the dragged card's room")
check(p0.offsets(130)[cards[2]] == nil, "card not passed stays")
check(p0.clamped(10_000) == widths[1] + widths[2] + widths[3], "the drag stops at the row's end")
let p3 = RackUnitReorder.plan(ids: cards, widths: widths, moving: 3)!
check(RackUnitReorder.landing(p3, before: p3.before(-10_000)) == 0, "far left lands first")
check(RackUnitReorder.landing(p3, before: p3.before(0)) == 3, "no drag lands where it was")
// The landing from `before` agrees with the one from the drag itself.
for d in stride(from: -900.0, through: 900, by: 37) {
    for p in [p0, p3] { check(RackUnitReorder.landing(p, before: p.before(d)) == RackUnitReorder.landing(p, delta: d), "landing by before = by delta at \(d)") }
}
check(RackUnitReorder.plan(ids: cards, widths: [1, 2], moving: 0) == nil, "one width per card")
check(RackUnitReorder.plan(ids: cards, widths: widths, moving: 4) == nil, "no plan for a missing card")

// The hold-and-drag: the section folds to tiles that keep its open width, the dragged
// tile under the finger (no shift), wherever it is in the row.
for n in 1...12 { for k in 0..<n {
    let controls = (0..<n).map { ($0 * 7) % 5 }
    let marks = (0..<n).map { $0 == n / 2 }
    guard let f = QuickCardMetrics.fold(controls: controls, marks: marks, moving: k) else { check(false, "fold \(k)/\(n)"); continue }
    let open = (0..<n).map { QuickCardMetrics.pitch(controls: controls[$0], recordMark: marks[$0]) }
    let tiles = marks.map { QuickCardMetrics.tilePitch(recordMark: $0) }
    check(abs(f.width - (open.reduce(0, +) - QuickCardMetrics.spacing)) < 0.001, "fold keeps the open width \(k)/\(n)")
    check(f.pad >= 0 && f.pad + tiles.reduce(0, +) - QuickCardMetrics.spacing <= f.width + 0.001, "tiles fit \(k)/\(n)")
    let openMiddle = open[..<k].reduce(0, +) + QuickCardMetrics.width(controls: controls[k]) / 2
    let tileMiddle = f.pad + tiles[..<k].reduce(0, +) + QuickCardMetrics.tileWidth / 2
    check(abs(openMiddle - (tileMiddle + f.shift)) < 0.001, "shift puts the tile's middle where the card's was \(k)/\(n)")
    check(abs(f.shift) < 0.001, "the dragged tile folds under the finger \(k)/\(n)")
} }
check(QuickCardMetrics.fold(controls: [3], marks: [false, true], moving: 0) == nil, "one mark per card")
check(QuickCardMetrics.fold(controls: [3], marks: [false], moving: 1) == nil, "no fold for a missing card")
// Folded tiles: one width, so the plan is even.
let tilePlan = RackUnitReorder.plan(ids: cards, widths: cards.map { _ in QuickCardMetrics.tilePitch() }, moving: 0)!
check(RackUnitReorder.landing(tilePlan, before: tilePlan.before(QuickCardMetrics.tilePitch() * 0.8)) == 1, "a tile dragged past the next tile's middle lands second")
check(QuickCardMetrics.hold > 0 && QuickCardMetrics.hold < 0.5, "hold before drag stays short")

// Equal-height mixer slots can hit the last neighbor's midpoint exactly at the clamped
// drag edge. The midpoint belongs to the destination, including at the far end.
let slotIDs = (0..<3).map { _ in UUID() }
let slotRows = slotIDs.map { TrackReorderPlan.Row(id: $0, parent: nil, length: 22) }
let slotPlan = TrackReorderPlan(rows: slotRows, moving: slotIDs[0])!
check(slotPlan.targetIndex(110) == 2 && slotPlan.before(110) == nil,
      "equal-height slot reaches the last position at the clamped edge")
check(PluginSlotDrop.movedPosition(from: 0, insertAt: slotPlan.units.count) == 2,
      "the end insertion moves the first slot after the last")
check(slotPlan.targetIndex(22 * 1.5) == 1, "crossing a midpoint advances one slot")
let reverseSlotPlan = TrackReorderPlan(rows: slotRows, moving: slotIDs[2])!
check(reverseSlotPlan.before(-22) == slotIDs[1], "reverse midpoint tie stays before the sibling")

// The chain move itself (Audio FX zone 8..<16).
var rack: [String?] = Array(repeating: nil, count: 16)
rack[8] = "A"; rack[9] = "B"; rack[10] = "C"
let to = PluginSlotDrop.movedPosition(from: 0, insertAt: PluginSlotDrop.insertAt(from: 0, landing: 2))!
check(PluginChainOrder.moved(rack, range: 8..<16, from: 0, to: to)?[8..<11].map { $0 } == ["B", "C", "A"], "first card dragged last plays last")

// CPU: plans are made once per drag and offsets once per finger move; time 100,000 of each.
let t0 = Date()
var sink = 0
for i in 0..<100_000 {
    if let p = RackUnitReorder.plan(ids: cards, widths: widths, moving: i & 3) { sink &+= p.offsets(Double(i % 900) - 450).count }
}
let us = Date().timeIntervalSince(t0) * 1e6 / 100_000
print("plan + offsets: \(String(format: "%.2f", us)) µs each (sink \(sink))")
check(us < 50, "a drag step costs under 50 µs")

print("quickreorder: \(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
