// 500 RACK bays (tools/rackbays/check.sh): adding never moves a unit, the header menu swaps in
// place keeping IN and Dry / Wet, and the menu's folders come in the rack's order.
var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failed.append(msg) } }
func ids(_ r: Rack) -> [UUID?] { (0..<Rack.slotCount).map { r.slots[$0]?.instanceID } }
/// True when every unit in `before` is still in its bay in `after`.
func stayed(_ before: [UUID?], _ after: Rack) -> Bool { (0..<Rack.slotCount).allSatisfy { before[$0] == nil || after.slots[$0]?.instanceID == before[$0] } }
let a = PluginSource.internalModule(typeID: "danger.a"), b = PluginSource.internalModule(typeID: "danger.b")
let clip = PluginSource.internalModule(typeID: "danger.redclip")

// Adding: the tapped bay, else the first empty bay (Red Clip the last empty bay); nobody moves.
var rack = Rack()
_ = try? rack.load(a, into: 0); _ = try? rack.load(a, into: 3)
var held = ids(rack)
_ = try? rack.add(clip)
check(rack.slots[7]?.source == clip && stayed(held, rack), "Red Clip fills the last empty bay, nothing moves")
held = ids(rack)
_ = try? rack.add(b)
check(rack.slots[1]?.source == b && stayed(held, rack), "a module added from elsewhere fills the first empty bay, nothing moves")
try? rack.move(from: 7, to: 2)        // Red Clip dragged in front of empty bays by hand
held = ids(rack)
_ = try? rack.add(a)
check(stayed(held, rack) && rack.slots[2]?.source == clip, "a module added after Red Clip leaves Red Clip (and every other unit) in its bay")
for _ in 0..<8 { _ = try? rack.add(b) }
check(rack.slots[..<Rack.slotCount].allSatisfy { $0 != nil } && (try? rack.add(b)) == nil, "the ninth module is refused (8 max)")
var quick = Rack()
_ = try? quick.load(a, into: 4)
let q = try? quick.add(.internalModule(typeID: "q.eq"))
check(q != nil && quick.slots[4]?.source == a && quick.slots[Rack.slotCount]?.source == .internalModule(typeID: "q.eq"), "a Quick Track Audio FX never lands in a bay")

// The header menu swap: same bay, IN and Dry / Wet kept, neighbours untouched.
var r2 = Rack()
_ = try? r2.load(a, into: 1); _ = try? r2.load(a, into: 2); _ = try? r2.load(a, into: 4)
r2.slots[2]?.bypassed = true; r2.slots[2]?.dryWet = 0.35
let around = ids(r2), old = r2.slots[2]?.instanceID
let s = try? r2.swapModule(at: 2, with: b)
check(r2.slots[2]?.source == b && r2.slots[2]?.instanceID == s?.instanceID && s?.instanceID != old, "the picked module takes the unit's bay as a new instance")
check(r2.slots[2]?.bypassed == true && r2.slots[2]?.dryWet == 0.35, "the swapped unit keeps IN and Dry / Wet")
check([0, 1, 3, 4, 5, 6, 7].allSatisfy { r2.slots[$0]?.instanceID == around[$0] }, "a swap never moves another unit")
check((try? r2.swapModule(at: 0, with: b)) == nil && r2.slots[0] == nil, "a swap never fills an empty bay")
check((try? r2.swapModule(at: 4, with: .internalModule(typeID: "q.eq"))) == nil && r2.slots[4]?.source == a, "a module that cannot sit in the bay leaves the unit as it was")

// The menu: DANGER AUDIO first, then the categories in the rack's order, second folders kept.
struct Entry { let id: String; let name: String; let cats: [String]; let own: Bool }
let entries = [Entry(id: "x", name: "ZED", cats: ["UTILITY"], own: true), Entry(id: "y", name: "ALPHA", cats: ["EQ", "DYNAMICS"], own: false),
               Entry(id: "z", name: "GLOW", cats: ["DYNAMICS"], own: true), Entry(id: "w", name: "AMP", cats: ["AMPS"], own: false),
               Entry(id: "v", name: "ODD", cats: ["NEWCAT"], own: false)]
let folders = RackModuleMenu.folders(entries, categories: \.cats, isOwn: \.own, name: \.name)
check(folders.map(\.key) == ["DANGER AUDIO", "DYNAMICS", "EQ", "AMPS", "UTILITY", "NEWCAT"], "folders: DANGER AUDIO, the rack's order, unknown last (got \(folders.map(\.key)))")
check(folders[0].items.map(\.name) == ["GLOW", "ZED"], "DANGER AUDIO lists the own designs A to Z")
check(folders[1].items.map(\.name) == ["ALPHA", "GLOW"], "a module with a second category shows in both folders, A to Z")
check(RackModuleMenu.categoryOrder.prefix(7) == ["DYNAMICS", "EQ", "AMPS", "CHANNEL STRIP", "SATURATION", "DISTORTION", "MODULATION"], "the first folders match the standalone 500 RACK")

print("rack bays: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }

// CPU: adds and swaps are menu picks on the main thread, never in the audio path; time them anyway.
let start = Date()
for i in 0..<100_000 {
    var r = Rack()
    _ = try? r.add(a); _ = try? r.add(clip); _ = try? r.swapModule(at: 0, with: i & 1 == 0 ? b : a)
}
let us = Date().timeIntervalSince(start) / 100_000 * 1e6
print(String(format: "rack bays: %.3f µs for two adds and a swap (main thread only)", us))
if us > 50 { print("  FAIL adds and a swap must stay well under 50 µs"); exit(1) }
