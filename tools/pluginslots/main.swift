import Foundation

var failures = 0, passed = 0
func check(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failures += 1; print("FAIL: \(msg)") } }

// Order
let slots: [String?] = ["x", nil, "a", nil, "b", "c", nil]
check(PluginChainOrder.moved(slots, range: 1..<7, from: 0, to: 2) == ["x", "b", "c", "a", nil, nil, nil], "first to last packs")
check(PluginChainOrder.moved(slots, range: 1..<7, from: 2, to: 0) == ["x", "c", "a", "b", nil, nil, nil], "last to first")
check(PluginChainOrder.moved(slots, range: 1..<7, from: 1, to: 1) == ["x", "a", "b", "c", nil, nil, nil], "no move only packs")
check(PluginChainOrder.moved(slots, range: 1..<7, from: 3, to: 0) == nil, "from past the loaded slots")
check(PluginChainOrder.moved(slots, range: 1..<7, from: 0, to: 3) == nil, "to past the loaded slots")
check(PluginChainOrder.moved(slots, range: 1..<9, from: 0, to: 1) == nil, "range outside the slots")
check(PluginChainOrder.moved(slots, range: 0..<1, from: 0, to: 0) == slots, "a zone with one plug-in is untouched")
// Sixteen slots: Efx Rack 0..<8 untouched by a Quick zone move.
var rack: [Int?] = Array(repeating: nil, count: 16)
rack[0] = 100; rack[3] = 103; rack[8] = 1; rack[10] = 2; rack[15] = 3
let r2 = PluginChainOrder.moved(rack, range: 8..<16, from: 2, to: 0)!
check(Array(r2[0..<8]) == Array(rack[0..<8]), "other zone untouched")
check(Array(r2[8..<16]) == [3, 1, 2, nil, nil, nil, nil, nil], "quick zone re-ordered and packed")
// Every order reachable, the set of plug-ins always kept.
for from in 0..<3 { for to in 0..<3 {
    let o = PluginChainOrder.moved(rack, range: 8..<16, from: from, to: to)!
    check(Set(o.compactMap { $0 }) == Set(rack.compactMap { $0 }), "move \(from)→\(to) keeps every plug-in")
    let loaded = o[8..<16].compactMap { $0 }
    check(loaded[to] == [1, 2, 3][from], "move \(from)→\(to) lands at \(to)")
} }

// Rows
check(PluginSlotRows.uniform([.init(midiLoaded: 2, audioLoaded: 0), .init(midiLoaded: nil, audioLoaded: 5)]) == PluginSlotRows(midi: 3, audio: 6), "busiest strip + 1")
check(PluginSlotRows.uniform([.init(midiLoaded: nil, audioLoaded: 0)]) == PluginSlotRows(midi: nil, audio: 1), "returns only")
check(PluginSlotRows.uniform([]) == PluginSlotRows(midi: nil, audio: 1), "empty mixer")
check(PluginSlotRows.uniform([.init(midiLoaded: 8, audioLoaded: 8)]) == PluginSlotRows(midi: 9, audio: 9), "full keeps FULL row")

// Heights
let c = PluginSlotMetrics.classic, a = PluginSlotMetrics.alternate
check(c.sectionHeight(rows: 1) == 26 && c.sectionHeight(rows: 3) == 70, "classic sections")
check(c.sectionHeight(rows: 0) == c.sectionHeight(rows: 1), "never less than one row")
check(c.totalHeight(PluginSlotRows(midi: 1, audio: 1)) == 86, "classic total")
check(a.totalHeight(PluginSlotRows(midi: nil, audio: 2)) == 74, "alternate audio only")
check(a.totalHeight(PluginSlotRows(midi: 2, audio: 3)) == a.sectionHeight(rows: 2) + 8 + 40 + 8 + a.sectionHeight(rows: 3), "alternate total")
// Same rows → same height on every strip (the faders line up).
let rows = PluginSlotRows.uniform([.init(midiLoaded: 1, audioLoaded: 4), .init(midiLoaded: 3, audioLoaded: 0)])
check(c.totalHeight(rows) == c.totalHeight(PluginSlotRows(midi: 4, audio: 5)), "uniform heights")
check(c.pitch == 22 && a.pitch == 34, "drag pitch")

// Insert / remove (a slot dragged onto another strip, ⌘V)
let q: [String?] = ["x", nil, "a", nil, "b", nil]
check(PluginChainOrder.inserted(q, range: 1..<6, item: "n", at: 1) == ["x", "a", "n", "b", nil, nil], "insert between, packed")
check(PluginChainOrder.inserted(q, range: 1..<6, item: "n", at: 0) == ["x", "n", "a", "b", nil, nil], "insert at the top")
check(PluginChainOrder.inserted(q, range: 1..<6, item: "n", at: 99) == ["x", "a", "b", "n", nil, nil], "past the end = last")
check(PluginChainOrder.inserted(q, range: 1..<6, item: "n", at: -3) == ["x", "n", "a", "b", nil, nil], "below zero = first")
check(PluginChainOrder.inserted(["a", "b"], range: 0..<2, item: "n", at: 0) == nil, "a full range refuses")
check(PluginChainOrder.inserted(q, range: 1..<9, item: "n", at: 0) == nil, "insert: range outside the slots")
let rm = PluginChainOrder.removed(q, range: 1..<6, at: 0)
check(rm?.item == "a" && rm?.slots == ["x", "b", nil, nil, nil, nil], "remove packs the rest")
check(PluginChainOrder.removed(q, range: 1..<6, at: 2) == nil, "remove past the loaded slots")
// Where a slot lands in a box under the finger (classic: pad 3, row 20, gap 2).
check(PluginSlotDrop.position(y: 0, metrics: c, loaded: 3) == 0, "top of the box = first")
check(PluginSlotDrop.position(y: 3 + 22 * 1 - 1, metrics: c, loaded: 3) == 1, "between slot 1 and 2")
check(PluginSlotDrop.position(y: 3 + 22 * 1 + 8, metrics: c, loaded: 3) == 1, "upper half of slot 2 goes before it")
check(PluginSlotDrop.position(y: 3 + 22 * 1 + 16, metrics: c, loaded: 3) == 2, "lower half of slot 2 goes after it")
check(PluginSlotDrop.position(y: 500, metrics: c, loaded: 3) == 3, "below the slots = last")
check(PluginSlotDrop.position(y: 30, metrics: c, loaded: 0) == 0, "an empty box = first")
check(PluginSlotDrop.position(y: .nan, metrics: c, loaded: 2) == 0, "no number = first")
// Verdicts
check(PluginSlotDrop.verdict(section: .audioFX, sameTrack: false, copy: false, takesPlugins: true, takesMidi: false, loaded: 3) == .accepts, "audio onto a bus")
check(PluginSlotDrop.verdict(section: .midiFX, sameTrack: false, copy: false, takesPlugins: true, takesMidi: false, loaded: 0) == .refuses("MIDI TRACKS ONLY"), "MIDI FX onto a bus")
check(PluginSlotDrop.verdict(section: .audioFX, sameTrack: false, copy: false, takesPlugins: false, takesMidi: true, loaded: 0) == .refuses("NO PLUG-INS"), "folder main")
check(PluginSlotDrop.verdict(section: .audioFX, sameTrack: false, copy: false, takesPlugins: true, takesMidi: true, loaded: 8) == .refuses("FULL"), "full box refuses")
check(PluginSlotDrop.verdict(section: .audioFX, sameTrack: true, copy: false, takesPlugins: true, takesMidi: true, loaded: 8) == .accepts, "a move inside a full chain")
check(PluginSlotDrop.verdict(section: .audioFX, sameTrack: true, copy: true, takesPlugins: true, takesMidi: true, loaded: 8) == .refuses("FULL"), "a copy inside a full chain")
// Moves inside the own chain
check(PluginSlotDrop.movedPosition(from: 0, insertAt: 2) == 1, "down one")
check(PluginSlotDrop.movedPosition(from: 2, insertAt: 0) == 0, "to the top")
check(PluginSlotDrop.movedPosition(from: 1, insertAt: 1) == nil && PluginSlotDrop.movedPosition(from: 1, insertAt: 2) == nil, "its own place = no move")

print("pluginslots: \(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
