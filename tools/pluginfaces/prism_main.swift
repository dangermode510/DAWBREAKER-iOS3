// PRISM EQ's approved face ↔ its patch (Model/PluginFacePrism.swift), run by tools/pluginfaces/check.sh.
import Foundation

var failed: [String] = []
func expect(_ ok: Bool, _ what: String) { if !ok { failed.append(what) } }
/// Through JSON, as the web view hands it over.
func wire(_ o: [String: Any]) -> [String: Any] {
    let d = try! JSONSerialization.data(withJSONObject: o)
    return try! JSONSerialization.jsonObject(with: d) as! [String: Any]
}

var p = PrismPatch()
var b = PrismBand(); b.used = true; b.shape = .lowCut; b.frequency = 34; b.slope = 48
p.bands[0] = b
b = PrismBand(); b.used = true; b.frequency = 330; b.gain = -2; b.q = 1.2; b.dynamic = true; b.dynamicRange = -9; b.threshold = -34
b.placement = .mid; b.spectral = true; b.resonance = true; b.spectralDensity = 45; b.externalKey = true
b.attack = 40; b.release = 90; b.spectralTilt = false
b.autoThreshold = true; b.triggerFree = true; b.triggerLow = 150; b.triggerHigh = 4_000
p.bands[5] = b
b = PrismBand(); b.used = true; b.shape = .highShelf; b.frequency = 10_500; b.gain = 3; b.enabled = false
p.bands[9] = b
p.linearPhase = true; p.resolution = 3; p.character = 0; p.analyzer = 2; p.analyzerRange = 2; p.analyzerTilt = 4
p.displayRange = 24; p.piano = true; p.gainQ = true; p.autoGain = true; p.invert = true
p.gainScale = 150; p.outputGain = -3.5; p.outputPan = -0.25
p.sanitize()

// 1. round trip: same patch, same slots, same solo
let s = wire(PluginFacePrism.state(p, solo: 5))
let (back, solo) = PluginFacePrism.patch(s, over: p)
expect(back == p, "a patch comes back from the face unchanged")
expect(solo == 5, "SOLO stays on its band (got \(String(describing: solo)))")
expect((s["bands"] as? [[String: Any]])?.count == 3, "the face lists only the bands in use")

// 2. the face deletes the middle band: its slot empties, the others keep theirs
var e = s
var rows = e["bands"] as! [[String: Any]]
rows.remove(at: 1)
e["bands"] = rows
e["solo"] = NSNull()
let (gone, noSolo) = PluginFacePrism.patch(e, over: p)
expect(!gone.bands[5].used && gone.bands[0].used && gone.bands[9].used, "a deleted band empties only its own slot")
expect(gone.bands[9].frequency == 10_500 && !gone.bands[9].enabled, "the other bands keep their settings")
expect(noSolo == nil, "no SOLO when the face has none")

// 3. the face adds a band (no slot yet): it takes the first free slot
rows = s["bands"] as! [[String: Any]]
rows.append(["used": 1, "on": 1, "sh": 0, "f": 2700, "g": 4.5, "q": 0.6, "sl": 24, "pl": 0, "dy": 0, "rg": -6, "th": -30,
             "ex": 0, "sp": 0, "rs": 0, "dn": 50])
e = s; e["bands"] = rows
let (added, _) = PluginFacePrism.patch(wire(e), over: p)
expect(added.bands[1].used && added.bands[1].frequency == 2700 && added.bands[1].gain == 4.5, "a new band lands in the first free slot")
expect(added.bands.filter(\.used).count == 4, "four bands after one is added")

// 4. modes and knobs
var m = s
m["phase"] = 1; m["k"] = ["SCALE": 80.0, "OUTPUT": 6.0, "PAN": 50.0]
let (moded, _) = PluginFacePrism.patch(wire(m), over: p)
expect(!moded.linearPhase && moded.naturalPhase, "PHASE: NATURAL")
expect(moded.gainScale == 80 && moded.outputGain == 6 && abs(moded.outputPan - 0.5) < 1e-9,
       "SCALE, OUTPUT and PAN reach the patch")
var timed = s
var timedRows = timed["bands"] as! [[String: Any]]
timedRows[1]["at"] = 12.0; timedRows[1]["re"] = 80.0; timedRows[1]["tlo"] = 300.0; timedRows[1]["tf"] = 0
timed["bands"] = timedRows
let (timedBack, _) = PluginFacePrism.patch(wire(timed), over: p)
expect(timedBack.bands[5].attack == 12 && timedBack.bands[5].release == 80 && timedBack.bands[5].triggerLow == 300
       && !timedBack.bands[5].triggerFree && timedBack.bands[0].attack == 50,
       "each band's ATTACK, RELEASE and TRIGGERING reach that band only")

// 5. a band dragged past its range is held inside it
rows = s["bands"] as! [[String: Any]]
rows[0]["f"] = 99_999.0
e = s; e["bands"] = rows
let (held, _) = PluginFacePrism.patch(wire(e), over: p)
expect(held.bands[0].frequency <= PrismBand.maxFrequency, "frequency held inside 10 Hz to 30 kHz")

// 6. the Instances page's curve: flat when nothing is on, a bell's gain at its frequency, OUTPUT added
var flat = PrismPatch(); flat.outputGain = 0
expect(PluginFacePrism.response(flat).allSatisfy { abs($0) < 1e-9 }, "Instances curve: flat with no band")
var bell = PrismPatch(); bell.bands[0].used = true; bell.bands[0].shape = .bell; bell.bands[0].frequency = 632.456; bell.bands[0].gain = 6
bell.bands[0].q = 1; bell.gainScale = 50; bell.outputGain = -2
let rc = PluginFacePrism.response(bell, count: 97)
expect(abs(rc[48] - 1) < 0.05 && abs(rc[0] + 2) < 0.05, "Instances curve: bell at half SCALE plus OUTPUT (peak \(rc[48]), floor \(rc[0]))")
bell.bands[0].enabled = false
expect(PluginFacePrism.response(bell).allSatisfy { abs($0 + 2) < 1e-9 }, "Instances curve: a switched-off band is left out")

for f in failed { print("  FAIL " + f) }
print("pluginfaces prism: \(failed.isEmpty ? "passed" : "\(failed.count) failed")")
exit(failed.isEmpty ? 0 : 1)
