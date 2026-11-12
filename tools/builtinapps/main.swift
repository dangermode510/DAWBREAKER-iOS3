// Linux check for Model/AppStateConvert.swift (tools/builtinapps/check.sh).
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL: \(what)") } }
func plist(_ d: [String: Any]) -> Data { try! PropertyListSerialization.data(fromPropertyList: d, format: .binary, options: 0) }

// Red Clip: keys by case name, missing ones default, power carried.
let names = ["inputDB", "driveDB", "ceilingDB"], defaults: [Float] = [0, 0, -0.3]
let red = AppStateConvert.redClip(plist(["redclip.params": ["driveDB": 7.5, "inputDB": Double.nan], "redclip.power": false]), names: names, defaults: defaults)
let back = AppStateConvert.fullState(red)
check((back?["params"] as? [Float]) ?? (back?["params"] as? [Double])?.map(Float.init) == [0, 7.5, -0.3], "R BUILT-IN APPS: Red Clip knobs by name, NaN and missing at default")
check(back?["power"] as? Bool == false && back?["version"] as? Int == 1, "R BUILT-IN APPS: Red Clip power and version")
check(AppStateConvert.redClip(plist(["other": 1]), names: names, defaults: defaults) == nil && AppStateConvert.redClip(nil, names: names, defaults: defaults) == nil,
      "R BUILT-IN APPS: no Red Clip state gives defaults")

// Console E.
let ce = AppStateConvert.consoleE(plist(["ConsoleEStateVersion": 1, "ConsoleEValues": [1, 2, 3], "ConsoleEPresetName": "Vox"]))
check(ce?.values == [1, 2, 3] && ce?.name == "Vox", "R BUILT-IN APPS: Console E values and name")
check(AppStateConvert.consoleE(plist(["ConsoleEStateVersion": 2, "ConsoleEValues": [1]])) == nil, "R BUILT-IN APPS: unknown Console E version ignored")
check(AppStateConvert.consoleE(plist(["ConsoleEStateVersion": 1, "ConsoleEValues": [Double.infinity]])) == nil, "R BUILT-IN APPS: Console E non-finite refused")

// 500 RACK: ParameterValues encodes as a flat [id, value, ...] list, as the rack app writes it.
var params: ParameterValues = [ParameterID("press.threshold"): -12]
let pjson = String(decoding: try! JSONEncoder().encode(params), as: UTF8.self)
func rack(_ extra: String = "", input: Double = 0, faders: String = "[0,0,0]") -> Data {
    let json = #"{"slots":[{"id":"3F2504E0-4F89-11D3-9A0C-0305E82C3301","typeID":"danger.press","parameters":\#(pjson),"dryWet":0.5\#(extra)},null,{"id":"3F2504E0-4F89-11D3-9A0C-0305E82C3302","typeID":"danger.spring","parameters":[],"soloed":true}],"bayDecibels":\#(faders),"inputDecibels":\#(input),"outputDecibels":0}"#
    return plist(["dawbreaker500.rack": Data(json.utf8)])
}
let known: (String) -> Bool = { $0.hasPrefix("danger.") }
let m = AppStateConvert.rack500(rack(), freeBays: 8, known: known)
check(m?.map(\.typeID) == ["danger.press", "danger.spring"] && m?[0].parameters[ParameterID("press.threshold")] == -12 && m?[0].dryWet == 0.5,
      "R BUILT-IN APPS: 500 RACK modules in order with their knobs and Dry/Wet")
check(m?[0].bypassed == true && m?[1].bypassed == false, "R BUILT-IN APPS: another module soloed puts the rest out of circuit")
check(AppStateConvert.rack500(rack(input: 3), freeBays: 8, known: known) == nil, "R BUILT-IN APPS: 500 RACK input level kept as the app")
check(AppStateConvert.rack500(rack(faders: "[0,-6,0]"), freeBays: 8, known: known) == nil, "R BUILT-IN APPS: 500 RACK bay fader kept as the app")
check(AppStateConvert.rack500(rack(), freeBays: 1, known: known) == nil, "R BUILT-IN APPS: no room in the bays keeps the app")
check(AppStateConvert.rack500(rack(), freeBays: 8, known: { $0 == "danger.press" }) == nil, "R BUILT-IN APPS: unknown module keeps the app")
check(AppStateConvert.rack500(rack(#","muted":true"#), freeBays: 8, known: known)?[0].bypassed == true, "R BUILT-IN APPS: muted module out of circuit")
_ = params; params = [:]

print(failures == 0 ? "builtinapps: all checks passed" : "builtinapps: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
