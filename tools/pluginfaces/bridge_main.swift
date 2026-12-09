import Foundation
var failed = 0
func check(_ ok: Bool, _ m: String) { if !ok { failed += 1; print("FAIL: \(m)") } }
// Resampler: a 48 kHz sine comes out at 32 kHz, with no seam between calls.
var r = PluginFaceResampler(from: 48_000)
var out: [Float] = []
var buf = [Float](repeating: 0, count: 2 * 480)
var n = 0
for block in 0..<100 {
    for i in 0..<480 { let t = Double(block * 480 + i) / 48_000; let v = Float(sin(2 * .pi * 440 * t)); buf[2*i] = v; buf[2*i+1] = -v }
    buf.withUnsafeBufferPointer { r.push($0.baseAddress!, count: 480, into: &out) }
    n += 480
}
check(abs(out.count / 2 - 32_000) <= 1, "48 kHz → 32 kHz count \(out.count / 2)")
var worst: Float = 0
for i in 0..<(out.count / 2) { let t = Double(i) / 32_000; let e = abs(out[2*i] - Float(sin(2 * .pi * 440 * t))); worst = max(worst, e); check(out[2*i+1] == -out[2*i], "right channel") ; if failed > 0 { break } }
check(worst < 0.01, "resampled sine error \(worst)")
// Base64 round trip.
let b = PluginFaceWire.base64([1, -0.5, 0.25])
let d = Data(base64Encoded: b)!
check(d.count == 12 && d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: Float.self) } == -0.5, "base64 floats")
// Binding: by name, kind, range, choices; percent scaling; steps from 0.
let specs = [
    ParameterSpec(id: "x.decay", label: "DECAY", minimum: 0.2, maximum: 30, defaultValue: 2.4, unit: .none, taper: .logarithmic),
    ParameterSpec(id: "x.room", label: "SPACE", minimum: 0, maximum: 7, defaultValue: 1, unit: .steps, stepNames: ["A","B","C","D","E","F","G","H"]),
    ParameterSpec(id: "x.mix", label: "MIX", minimum: 0, maximum: 1, defaultValue: 0.3, unit: .percent),
    ParameterSpec(id: "x.freeze", label: "FREEZE", minimum: 0, maximum: 1, defaultValue: 0, unit: .toggle),
    ParameterSpec(id: "x.ratio", label: "RATIO", minimum: 1, maximum: 4, defaultValue: 2, unit: .steps, stepNames: ["1", "2", "3", "4"]),
]
let controls = [
    PluginFaceControl(kind: "k", label: "DECAY", lo: 0.2, hi: 30), PluginFaceControl(kind: "s", label: "SPACE", choices: 8),
    PluginFaceControl(kind: "k", label: "MIX", lo: 0, hi: 100), PluginFaceControl(kind: "t", label: "FREEZE"),
    PluginFaceControl(kind: "s", label: "RATIO", choices: 4), PluginFaceControl(kind: "k", label: "NOT HERE", lo: 0, hi: 1),
]
let bind = PluginFaceBinding(controls, specs)
check(bind.specs.count == 5 && bind.specs["NOT HERE"] == nil, "bound \(bind.specs.keys.sorted())")
check(bind.scale["MIX"] == 100 && bind.scale["DECAY"] == 1, "percent scale")
let ratio = bind.specs["RATIO"]!
check(bind.toFace(ratio, 3) == 2 && bind.fromFace(ratio, 2) == 3 && bind.fromFace(ratio, 9) == 4, "steps counted from 0")
check(bind.fromFace(bind.specs["FREEZE"]!, 0.7) == 1, "toggle")
let ranges = bind.ranges { $0.defaultValue }
check((ranges["SPACE"] as? [String: Any])?["o"] as? [String] == ["A","B","C","D","E","F","G","H"], "choice names")
check(PluginFaceWire.json(ranges) != "{}", "ranges are JSON")
// A knob on a stepped parameter of the same name (DOWNSHIFT's FADE IN): bound, steps and names.
let fades = ParameterSpec.steps("t.fade", label: "FADE IN", names: ["OFF", "1 BAR", "2 BARS"], defaultIndex: 0)
let knobOnSteps = PluginFaceBinding([PluginFaceControl(kind: "k", label: "FADE IN", lo: 0, hi: 2000)], [fades])
check(knobOnSteps.specs["FADE IN"]?.id == fades.id, "a knob binds a stepped parameter of its own name")
check(((knobOnSteps.ranges { $0.defaultValue })["FADE IN"] as? [String: Any])?["o"] as? [String] == ["OFF", "1 BAR", "2 BARS"], "the knob reads the step names")
check(knobOnSteps.fromFace(fades, 1.4) == 1, "the knob lands on a step")
check(PluginFaceBinding([PluginFaceControl(kind: "k", label: "SPEED", lo: 0, hi: 2000)], [fades]).specs.isEmpty, "a knob never takes a stepped parameter by a guess")
// Pins come before the name match: SCORCH's SOLO 2 is the second band's SOLO, whatever the order.
let solos = (1...4).map { ParameterSpec(id: ParameterID("scorch.solo\($0)"), label: "SOLO", minimum: 0, maximum: 1, defaultValue: 0, unit: .toggle) }
let pinned = PluginFaceBinding((1...4).map { PluginFaceControl(kind: "t", label: "SOLO \($0)") }, solos.reversed(), pins: PluginFaceDesigns.pins("SCORCH"))
check((1...4).allSatisfy { pinned.specs["SOLO \($0)"]?.id.rawValue == "scorch.solo\($0)" }, "pinned band controls")
// A −1…1 pan on a face that reads ±100 is scaled like a 0…1 percent.
let pan = PluginFaceBinding([PluginFaceControl(kind: "k", label: "T1 PAN", lo: -100, hi: 100)], [ParameterSpec(id: "t.pan1", label: "T1 PAN", minimum: -1, maximum: 1, defaultValue: 0, unit: .pan)])
check(pan.scale["T1 PAN"] == 100, "pan read in percent")
// The page holds every file, in order, and a script can't close its own tag.
let page = PluginFaceDesigns.page { name in name == "dbface_f3" ? "//dbface_f3 a</script>b" : "//" + name }
check(page != nil && page!.contains("a<\\/script>b"), "script text escaped")
let order = PluginFaceDesigns.files.map { page!.range(of: "//dbface_" + $0)?.lowerBound }
check(!order.contains(nil) && order == order.sorted { $0! < $1! }, "files in order")
check(PluginFaceDesigns.page { $0 == "dbface_sp" ? nil : "" } == nil, "missing file → no page")
check(!PluginFaceDesigns.has(name: "CONSOLE E") && PluginFaceDesigns.names.count == 81, "81 faces, CONSOLE E keeps its plate")
print("pluginfaces bridge: \(failed == 0 ? "passed" : "\(failed) failed")")
exit(failed == 0 ? 0 : 1)
