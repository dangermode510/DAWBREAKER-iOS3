// Appended to the real kits_main.swift rig definitions by the targeted native audit.
// Use the original Taper.response's exact signal, threshold and click detector,
// independently of face readout and waveform-travel classifications.
let targets: [(String, String, [String: Double])] = [
    ("SHAPESHIFT", "shape.leadpan", [:]),
    ("SHAPESHIFT", "shape.h1.pan", ["shape.h1.on": 1]),
    ("SHAPESHIFT", "shape.dbl.delay", ["shape.double": 100]),
    ("MEMORY", "mem.wow", [:]),
    ("MEMORY", "mem.drift", ["mem.driftOn": 1]),
    ("MEMORY", "mem.mix", [:]),
    ("MEMORY", "mem.output", [:]),
]
for (name,id,preset) in targets {
    let rig = rigs.first { $0.name == name }!
    let pi = rig.index.lookup(id)!
    let spec = rig.index.params[pi].spec
    var base = rig.defaults
    for (id,v) in preset { base[rig.index[id]] = v }
    let response = Taper.response { a,b,instant,input in
        render(rig,base,(pi,spec.denormalized(a)),input,jump:b.map {(pi,spec.denormalized($0))},instant:instant)
    }
    let failed = response.problems.contains { $0.hasPrefix("click:") }
    let ms = response.ms.map { String($0) } ?? "nil"
    print("AUTOMATION\t\(id)\t\(failed ? 1 : 0)\t\(response.clickDB)\t\(response.clickLevelDB)\t\(response.clickFloorDB)\t\(ms)")
}
