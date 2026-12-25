import Foundation

final class Params: FaceParams {
    var values:[String:Double] = ["ensemble.voices":3,"wiretap.bands":16,"timebomb.length":2,"timebomb.slot":0,
                                 "det.filter.length":16,"det.drive.length":16,"det.pan.length":16,"det.gate.length":16]
    func has(_ id:String)->Bool { true }
    func norm(_ id:String)->Double { values[id].map { min(max($0,0),1) } ?? 0.5 }
    func value(_ id:String)->Double { values[id] ?? 0 }
    func range(_ id:String)->ClosedRange<Double> { 0...100 }
    func text(_ id:String)->String { String(format:"%.1f",value(id)) }
    func choices(_ id:String)->[String]? { nil }
    func isSwitch(_ id:String)->Bool { id.hasSuffix("On") || id.hasSuffix(".on") || id.hasSuffix(".sync") || id.hasSuffix(".freeze") }
    func label(_ id:String)->String { String(id.split(separator:".").last ?? "") }
}

let p = Params(), size = CGSize(width:926,height:600)
let maths = ModulationMaths(response:{ name,p,hz,state in
    if name == "FLANGER" { return NativeModulationResponse.flanger(hz:hz,rate:48_000,delayMs:max(state,1.5),feedback:0.2,cutoff:12000,dry:0.5,wet:0.5,output:0) }
    return NativeModulationResponse.phaser(hz:hz,rate:48_000,coefficient:-0.91,stages:4,feedback:0.4,dry:0.5,wet:0.5,output:0)
},points:{_,_,_ in [CGPoint(x:0,y:0.25),CGPoint(x:0.5,y:0.8),CGPoint(x:1,y:0.5)]},
sampled:{_,_,_ in (0...64).map { 0.5+0.4*sin(Double($0)/64*2*Double.pi) }},snap:{_,x in (x*8).rounded()/8},
metadata:{name,_,_ in name == "PULSE" ? [CGPoint(x:0.2,y:0.8),CGPoint(x:0.75,y:1),.zero] : [.zero,.zero,.zero]})
var failures = 0
func check(_ condition:Bool,_ message:String) {
    if !condition { failures += 1; print("FAIL: "+message) }
}
let path = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath:path,withIntermediateDirectories:true)
func json(_ s: FaceScene, _ size: CGSize) -> [String: Any] {
    func ink(_ i: FaceInk) -> [Double] { [i.r, i.g, i.b, i.a] }
    func rect(_ r: CGRect) -> [Double] { [r.minX, r.minY, r.width, r.height].map { Double($0) } }
    var layers: [[String: Any]] = []
    for l in s.shapes.layers {
        var d: [String: Any] = ["ink": ink(l.paint)]
        switch l.mode {
        case .fill: d["mode"] = "fill"
        case .stroke(let w, let r): d["mode"] = "stroke"; d["width"] = Double(w); d["round"] = r
        }
        if let c = l.clip { d["clip"] = rect(c) }
        d["rects"] = l.rects.map(rect)
        d["ellipses"] = l.ellipses.map(rect)
        d["strips"] = l.strips.map { $0.map { [Double($0.x), Double($0.top), Double($0.bottom)] } }
        d["lines"] = l.lines.map { $0.map { [Double($0.x), Double($0.y)] } }
        layers.append(d)
    }
    let texts: [[String: Any]] = s.texts.map { t in
        let w: String
        switch t.weight { case .regular: w = "regular"; case .medium: w = "medium"; case .semibold: w = "semibold"; case .bold: w = "bold" }
        let al: String
        switch t.align { case .left: al = "left"; case .center: al = "center"; case .right: al = "right" }
        return ["text": t.text, "x": Double(t.at.x), "y": Double(t.at.y), "size": Double(t.size), "weight": w, "ink": ink(t.ink), "align": al]
    }
    var out: [String: Any] = ["w": Double(size.width), "h": Double(size.height), "layers": layers, "texts": texts]
    if let r = s.scope { out["scope"] = rect(r) }
    return out
}


func save(_ scene:FaceScene,_ filename:String) {
    do { try JSONSerialization.data(withJSONObject:json(scene,size)).write(to:URL(fileURLWithPath:path+"/"+filename+".json")) }
    catch { check(false,"save scene: \(error)") }
}
for name in ModulationFaces.names {
    guard let design = ModulationFaces.make(name,maths:maths) as? ModulationFace else { check(false,name+" registered"); continue }
    let engine = NativeFaceEngine(design:design)
    let feed = FaceFeed()
    design.feed = feed
    let zero = engine.scene(size,p)
    check(!zero.shapes.layers.isEmpty,name+" idle scene")
    // Marked synthetic test fixtures: app itself consumes real DSP mailbox/ring data.
    for f in 0..<64 {
        let v = Float(sin(Double(f)*0.1))
        feed.meters = (0..<64).map { i in name == "ENSEMBLE" ? Float(6+1.6*Double(i))+v : v }
        if name == "FLANGER" { feed.meters[0] = 1.5+v; feed.meters[1] = 1.5-v }
        if name == "PHASER" { feed.meters[0] = 700+v*200; feed.meters[1] = 700-v*200 }
        let samples = (0..<2048).flatMap { i -> [Float] in
            let t = Double(f*2048+i)/48_000
            let a = Float(sin(t*2*Double.pi*100)*0.35 + sin(t*2*Double.pi*730)*0.15)
            return [a,a]
        }
        samples.withUnsafeBufferPointer {
            feed.history.push(input:$0.baseAddress,inputPairs:2048,output:$0.baseAddress,outputPairs:2048)
            feed.spectrum.push($0.baseAddress!,count:2048)
        }
        _ = engine.scene(size,p)
    }
    let g = engine.layout(size).graph
    let t = CGPoint(x:g.midX,y:g.midY)
    let changed = engine.press(t,size:size,p:p,time:1)
    let moved = engine.move(CGPoint(x:g.midX+25,y:g.midY-35),size:size,p:p)
    let ended = engine.release(t,size:size,p:p)
    engine.step(1)
    check(engine.hudIndex != nil,name+" graph tap opens contextual HUD")
    switch name {
    case "MOTION PAD":
        check(changed.contains(.begin("mp.x")) && changed.contains(.setValue("mp.touch",1)),"MOTION PAD touch starts")
        check(moved.count == 2 && ended == [.setValue("mp.touch",0),.end("mp.x")],"MOTION PAD moves both axes and releases")
        _ = engine.scene(size,p); _ = engine.press(engine.layout(size).graph.origin,size:size,p:p,time:2)
        check(engine.cancel().contains(.setValue("mp.touch",0)),"MOTION PAD cancellation releases touch")
    case "PULSE","TIMEBOMB":
        check(changed.contains(.begin("modulation.curve")),name+" begins edit")
        check(moved.contains(where:{ if case .act("MODULATION CURVE",let packet) = $0 { return (packet["count"] ?? 0) >= 2 && packet["a0"] != nil }; return false }),name+" emits real ordered curve and segment controls")
        check(ended.contains(.end("modulation.curve")),name+" ends exactly once")
        if name == "TIMEBOMB" {
            check(design.changeSegmentShape(2,p:p).count == 3,"TIMEBOMB changes segment shape atomically")
            design.selectTab(2)
            _ = design.beginGraph(t, graph:g, p:p)
            check(design.endGraph() == [.act("JOG",["value":-1])],"TIMEBOMB releases jog")
            design.selectTab(0)
        }
    case "DETONATOR":
        check(changed.contains(where:{ if case .begin(let id) = $0 { return id.hasPrefix("det.") }; return false }),"DETONATOR begins step edit")
        check(moved.count == 1 && ended.count == 1,"DETONATOR ends step edit")
    default: break
    }
    let opened = engine.scene(size,p)
    check(!opened.texts.isEmpty,name+" open HUD")
    if let h = engine.hudIndex {
        let before = engine.hudFrame(engine.layout(size), design.hud(h, p)).card
        let anchor = engine.hudAnchor(engine.layout(size)), nodes = engine.nodes.map(\.at)
        // Real mailbox fixtures: LFO position, granular playhead, vocoder bands and XY
        // gesture playback all change while model parameters and the selected HUD stay fixed.
        for frame in 0..<10 {
            let t = Float(frame) / 10
            feed.meters = (0..<64).map { i in i % 2 == 0 ? 0.1 + t * 0.8 : 1 - t }
            _ = engine.scene(size, p)
            check(engine.hudFrame(engine.layout(size), design.hud(h, p)).card == before &&
                  engine.hudAnchor(engine.layout(size)) == anchor && engine.nodes.map(\.at) == nodes,
                  name+" static HUD/card and logical controls while signal moves")
        }
    }
    save(opened,name.replacingOccurrences(of:" ",with:"-"))
    check(!engine.scene(CGSize(width:600,height:350),p).shapes.layers.isEmpty,name+" compact scene")
    _ = engine.scene(size,p)
    engine.showAll()
    engine.step(1)
    _ = engine.scene(size,p)
    engine.dismiss()
    engine.step(1)
    check(engine.layout(size).strip.height == 0,name+" closes HUD")
}
// Known analytic values: a two-stage all-pass cascade crosses -180 degrees at its corner;
// with equally mixed dry/wet that produces its first notch. ZERO wet is exactly dry.
let flat = NativeModulationResponse.flanger(hz:1234,rate:48_000,delayMs:3.2,feedback:0.9,cutoff:8000,dry:1,wet:0,output:3)
check(abs(flat-3) < 1e-10,"FLANGER dry is flat")
let notch = NativeModulationResponse.phaser(hz:1000,rate:48_000,coefficient:(tan(.pi*1000/48_000)-1)/(tan(.pi*1000/48_000)+1),stages:2,feedback:0,dry:0.5,wet:0.5,output:0)
check(notch < -90,"PHASER two-stage notch located at corner")
let comb = NativeModulationResponse.flanger(hz:500,rate:48_000,delayMs:1,feedback:0,cutoff:20_000,dry:0.5,wet:0.5,output:0)
check(comb < -25,"FLANGER 1 ms comb notch near 500 Hz")
print("modulationfaces: \(failures == 0 ? "passed" : "\(failures) failures")")
exit(failures == 0 ? 0 : 1)
