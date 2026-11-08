import Foundation
var pass = 0, fail = 0
func check(_ c: Bool, _ m: String) { if c { pass += 1 } else { fail += 1; print("FAIL:", m) } }
let state = try! JSONEncoder().encode(PluginState(values: Array(repeating: 0.5, count: 75), presetName: "X"))
check(MS26Stock.stateFromAUFullState(state) == state, "raw state")
let bin = try! PropertyListSerialization.data(fromPropertyList: ["manufacturer": 1415866226, "ms26State": state] as [String: Any], format: .binary, options: 0)
check(MS26Stock.stateFromAUFullState(bin) == state, "data in binary plist")
let xml = try! PropertyListSerialization.data(fromPropertyList: ["data": String(decoding: state, as: UTF8.self)] as [String: Any], format: .xml, options: 0)
check(MS26Stock.stateFromAUFullState(xml) == state, "json text in xml plist")
let nested = try! PropertyListSerialization.data(fromPropertyList: ["outer": ["inner": [state]]] as [String: Any], format: .binary, options: 0)
check(MS26Stock.stateFromAUFullState(nested) == state, "nested")
let asDict = try! PropertyListSerialization.data(fromPropertyList: ["values": Array(repeating: 0.5, count: 75), "presetName": "X"] as [String: Any], format: .binary, options: 0)
check(MS26Stock.stateFromAUFullState(asDict) != nil, "dictionary form")
let wrong = try! JSONEncoder().encode(PluginState(values: [1, 2], presetName: "X"))
check(MS26Stock.stateFromAUFullState(wrong) == nil, "wrong value count rejected")
check(MS26Stock.stateFromAUFullState(Data("nothing".utf8)) == nil && MS26Stock.stateFromAUFullState(nil) == nil, "junk/nil")
print("au state: \(pass) passed, \(fail) failed"); exit(fail == 0 ? 0 : 1)
