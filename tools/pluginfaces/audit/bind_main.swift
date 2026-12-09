// Binds every face's controls to its plug-in's parameters exactly as the app does (PluginFaceBinding,
// with the pins) and prints what is left: face controls with no parameter, parameters with no control.
import Foundation
func rows(_ p: String) -> [[String]] { (try! String(contentsOfFile: p, encoding: .utf8)).split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) } }
var real: [String: [ParameterSpec]] = [:]
for r in rows(CommandLine.arguments[1]) where r.count >= 6 {
    let names = r[5].isEmpty ? [] : r[5].components(separatedBy: "/")
    real[r[0], default: []].append(ParameterSpec(id: ParameterID(r.count > 6 ? r[6] : r[0] + "." + r[1]), label: r[1], minimum: Double(r[3])!, maximum: Double(r[4])!, defaultValue: Double(r[3])!, unit: ParameterUnit(rawValue: r[2]) ?? .none, stepNames: names))
}
var face: [String: [PluginFaceControl]] = [:], order: [String] = []
for r in rows(CommandLine.arguments[2]) where r.count >= 6 {
    if face[r[0]] == nil { order.append(r[0]) }
    face[r[0], default: []].append(PluginFaceControl(kind: r[1], label: r[2], lo: Double(r[3]), hi: Double(r[4]), choices: Int(r[5])))
}
var total = 0
for n in order {
    guard let a = real[n] else { print("\(n): NO REAL PARAMS LISTED"); continue }
    let c = face[n]!, b = PluginFaceBinding(c, a, pins: PluginFaceDesigns.pins(n))
    let un = c.filter { b.specs[$0.label] == nil }.map(\.label)
    let used = Set(b.specs.values.map(\.label)), left = a.filter { !used.contains($0.label) }.map(\.label)
    total += un.count
    if CommandLine.arguments.count > 3 { for (l, sp) in b.specs.sorted(by: { $0.key < $1.key }) where l != sp.label { print("  ~ \(n): \(l) -> \(sp.label) [\(sp.id.rawValue)]") } }
    if !un.isEmpty || !left.isEmpty { print("\(n): face-only [\(un.joined(separator: ", "))]  | real not on face [\(left.joined(separator: ", "))]") }
}
print("unbound face controls: \(total)")
