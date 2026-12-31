// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// Native modulation faces, based on the owner's Dec 22 graph-first references. All displays
// consume the slot's actual metering or parameter state. No preview oscillator or wall clock.
struct ModulationMaths {
    var response: (String, FaceParams, Double, Double) -> Double
    var points: (String, Int, FaceParams) -> [CGPoint]
    var sampled: (String, Int, FaceParams) -> [Double]
    var snap: (FaceParams, Double) -> Double
    var metadata: (String, Int, FaceParams) -> [CGPoint] = { _,_,_ in [] }
}

/// A graph with interactions other than relative parameter-node drags. The native engine gives
/// it the graph at touch-down, then keeps that same coordinate space until release or cancellation.
protocol ModulationGraphGesture: AnyObject {
    func beginGraph(_ pt: CGPoint, graph: CGRect, p: FaceParams) -> (Int?, [FaceEvent])?
    func moveGraph(_ pt: CGPoint, p: FaceParams) -> [FaceEvent]
    func endGraph() -> [FaceEvent]
}

enum ModulationFaces {
    static let names = ["CHORUS", "ENSEMBLE", "SCANNER", "FLANGER", "PHASER", "HALO", "AFTERLIFE",
                        "MEMORY", "BUNKER", "PULSE", "TIMEBOMB", "DETONATOR", "MOTION PAD", "WIRETAP", "DUST"]
    static let blue = FaceInk.rgb(45, 128, 244), red = FaceInk.rgb(218, 45, 84)
    static let purple = FaceInk.rgb(147, 65, 239), orange = FaceInk.rgb(248, 135, 29)
    static let green = FaceInk.rgb(17, 216, 143), cyan = FaceInk.rgb(14, 188, 224), gold = FaceInk.rgb(234, 180, 15)
    static func make(_ name: String, maths: ModulationMaths) -> FaceDesign? {
        guard names.contains(name) else { return nil }
        return ModulationFace(name, maths: maths)
    }
}

/// All math here is display-side. The running engine's instantaneous measurements are passed
/// through the same FaceFeed as the existing stock native faces.
final class ModulationFace: FaceDesign, FaceFed, ModulationGraphGesture {
    let name: String
    let accent: FaceInk
    var maths: ModulationMaths
    var feed: FaceFeed?
    var tab = 0
    var tabs: [String] {
        switch name {
        case "PULSE": return ["Volume", "Pan", "Filter", "Pitch"]
        case "TIMEBOMB": return ["Time map", "Volume map", "Jog"]
        default: return []
        }
    }
    func selectTab(_ i: Int) { if tabs.indices.contains(i) { tab = i } }
    let axisRoom: CGFloat = 25
    private var traces: [[Double]] = []
    private var lastMeters: [Float] = []
    private var waterfall: [[Float]] = []
    private var lastSpectrum = -1
    private var dragGraph: CGRect = .zero
    private var graphEdit: String?
    private var editingLane = 0
    private var editPoints: [CGPoint] = []
    private var editMeta: [CGPoint] = []
    private var editingHandle = false
    private var editIndex = 0
    private var editSlot = 0
    private var editOptions = false
    private var jogSpan = 4.0

    init(_ name: String, maths: ModulationMaths) {
        self.name = name; self.maths = maths
        switch name {
        case "FLANGER": accent = ModulationFaces.orange
        case "AFTERLIFE", "CHORUS": accent = ModulationFaces.blue
        case "SCANNER", "DETONATOR": accent = ModulationFaces.purple
        case "MEMORY", "DUST": accent = ModulationFaces.gold
        case "TIMEBOMB", "ENSEMBLE": accent = ModulationFaces.red
        case "HALO", "WIRETAP", "MOTION PAD": accent = ModulationFaces.cyan
        default: accent = ModulationFaces.green
        }
    }
    private func id(_ suffix: String) -> String {
        let prefix: String
        switch name {
        case "AFTERLIFE": prefix = "al"
        case "MEMORY": prefix = "mem"
        case "PULSE": prefix = "pu"
        case "MOTION PAD": prefix = "mp"
        case "DETONATOR": prefix = "det"
        default: prefix = name.lowercased()
        }
        return prefix + "." + suffix
    }
    private func meter(_ i: Int) -> Double? {
        guard let m = feed?.meters, m.indices.contains(i), m[i].isFinite else { return nil }
        return Double(m[i])
    }
    func titles(_ p: FaceParams) -> (String, String) {
        switch name {
        case "CHORUS": return ("Chorus", p.text(id("rate")))
        case "ENSEMBLE": return ("Voices", p.text(id("rate")))
        case "SCANNER": return ("Scanner", p.text(id("rate")))
        case "FLANGER": return ("Frequency", "Comb response")
        case "PHASER": return ("Frequency", p.text(id("stages")) + " stages")
        case "HALO", "AFTERLIFE": return ("Early reflections", "Tail · " + p.text(id("decay")))
        case "MEMORY": return ("Tape motion", "")
        case "BUNKER": return ("Source", "Output · Sub")
        case "DETONATOR": return ("Modulation", "16 steps")
        case "MOTION PAD": return ("X · " + p.text(id("xtarget")), "Y · " + p.text(id("ytarget")))
        case "WIRETAP": return ("Carrier", p.text(id("bands")) + " bands")
        case "DUST": return ("Granular delay", p.text(id("source")))
        default: return ("", "")
        }
    }

    /// Parameter names below are the DSP's real IDs. Numeric controls live on the selected
    /// contextual card; switches and choices not in its foot row are in the native options menu.
    private func rawGroups(_ index: Int) -> (String, [String], [String], [String]) {
        switch name {
        case "CHORUS": return ("Voice \(index + 1)", ["rate","depth","feedback"], ["width","mix"], ["mode"])
        case "ENSEMBLE": return ("Voice \(index + 1)", ["voices","rate","depth"], ["shimmer","shimmerrate","spread","tone","mix","output"], ["character"])
        case "SCANNER": return ("Voice \(index + 1)", ["rate","phase","chorus","tone"], ["output"], ["mode"])
        case "FLANGER": return ("Delay sweep", ["rate","depth","delay"], ["feedback","stereo","highcut","mix","output"], ["sync","division","shape","invert"])
        case "PHASER": return ("Phase sweep", ["rate","depth","centre"], ["feedback","stereo","mix","output"], ["sync","division","shape","stages"])
        case "HALO": return ("Room decay", ["predelay","decay","duck"], ["lowcut","highcut","duckThreshold","duckRelease","mix","size","density","attack","early","lowmult","lowfreq","highmult","highfreq","moddepth","modrate","width"], ["room","freeze","sync"])
        case "AFTERLIFE": return ("Shimmer", ["predelay","decay","duck","mix"], ["wetLow","wetHigh","duckThreshold","duckRelease","shimmer","size","diffusion","reverse","reverseLen","mod","modRate","lowcut","highcut","shapeTime","width","output"], ["shimmerPitch","freeze","shape","sync"])
        case "MEMORY": return index == 1
            ? ("Flutter", ["flutter","flutterRate","drift"], ["crackle","hiss","dropRate","dropDepth","mix","output"], ["flutterOn","driftOn","dropOn","dustOn"])
            : ("Wow", ["drive","tone","wow"], ["wowRate","stereo","dropRate","dropDepth","crackle","hiss","tune","band","mix","output"], ["tapeOn","wowOn","stereoOn","dropOn","dustOn","radioOn"])
        case "BUNKER": return ("Focus", ["focus","sense","shape"], ["glide","sub","dry"], ["octave"])
        case "DUST": return ("Grain cloud", ["position","size","density"], ["scan","pitch","fine","pscatter","pscat","jitter","reverse","spread","chaos","voices","feedback","tone","mix","output"], ["source","freeze","sync","rate","pquant","shape","chord","motion","motionLen"])
        case "MOTION PAD": return ("Motion pad", ["x","y","release","mix"], ["echo","output"], ["mode","hold","sync","xtarget","ytarget","gesture","gestureLen","touch"])
        case "WIRETAP": return ("Band \(index + 1)", ["transpose","bands","formant","unvoiced"], ["low","high","q","attack","release","spread","mix","output"], ["carrier","wave"])
        case "PULSE":
            let options = [["volDepth"],["panDepth"],["filterLow","filterHigh","reso"],["pitchDepth"]]
            let lane = min(max(index,0),3)
            return ("Point", options[lane] + ["smooth","mix"], ["hz","threshold","output"], ["trigger","mode","sync","rate","volOn","volShape","panOn","panShape","filterOn","filterShape","filterType","pitchOn","pitchShape"])
        case "TIMEBOMB": return ("Point", ["tension","smooth",tab == 0 ? "timemix" : "volmix"], ["attack","release","timemix","volmix"], ["length","slot","snap"])
        case "DETONATOR":
            let lane = ["filter","drive","pan","gate"][min(index / 16,3)]
            return (lane.capitalized, [lane+".s\(index%16+1)",lane+".glide","resonance","depth"], [lane+".length","drivemax","mix","output"], [lane+".on",lane+".rate","filtertype"])
        default: return (name,[],[],[])
        }
    }
    /// Each expanded card keeps a bounded number of controls. Longer groups have named
    /// additional cards offered in the native Options menu rather than clipping at the edge.
    func advancedCards(_ index: Int, _ p: FaceParams) -> [(Int,String)] {
        let base = index >= 100 ? index / 100 - 1 : index
        let more = rawGroups(base).2
        var cards: [(Int,String)] = []
        if more.count > 5 {
            for start in stride(from: 5, to: more.count, by: 5) {
                let code = (base+1)*100 + start/5
                let labels = more[start..<min(start+5,more.count)].map { p.label(id($0)).capitalized }
                cards.append((code,labels.joined(separator:" · ")))
            }
        }
        return cards
    }
    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        let base = index >= 100 ? index / 100 - 1 : index
        let (rawTitle, rawMain, rawMore, switches) = rawGroups(base)
        let start = index >= 100 ? (index % 100)*5 : 0
        let title = index >= 100 ? rawTitle + " settings" : rawTitle
        let main = index >= 100 ? Array(rawMore.dropFirst(start).prefix(5)) : rawMain
        var more = index >= 100 ? [] : Array(rawMore.prefix(5))
        if name == "TIMEBOMB" {
            let slot = min(max(Int(p.value("timebomb.slot"))+1,1),12)
            more.append(tab == 0 ? "time\(slot)" : "vol\(slot)")
        }
        func ctl(_ key: String) -> FaceCtl {
            let i = id(key)
            return FaceCtl(i, p.label(i).capitalized, name == "MOTION PAD" || key == "position" ? .slider : .ring)
        }
        let mainIDs = main.filter { p.has(id($0)) }
        let moreIDs = more.filter { p.has(id($0)) && !mainIDs.contains($0) }
        let s = switches.filter { p.has(id($0)) }
        let chip = s.first(where: { p.choices(id($0)) != nil }).map(id)
        var foot = s.filter { p.isSwitch(id($0)) && p.choices(id($0)) == nil }.prefix(2).map { FaceFoot.toggle(id($0), p.label(id($0)).capitalized) }
        if (name == "HALO" || name == "AFTERLIFE") && p.has(id("sync")) { foot.append(.labeled(id("sync"), "Sync")) }
        return FaceHUD(title: title, chip: chip, controls: mainIDs.map(ctl), more: moreIDs.map(ctl), foot: foot)
    }
    func settings(_ hud: Int?, _ p: FaceParams) -> [String] {
        let all: [Int]
        switch name {
        case "PULSE": all = [0,1,2,3]
        case "MEMORY": all = [0,1]
        case "DETONATOR": all = [0,16,32,48]
        default: all = [hud ?? 0]
        }
        var seen = Set<String>()
        return all.flatMap { rawGroups($0 >= 100 ? $0 / 100 - 1 : $0).3 }.map(id).filter { p.has($0) && seen.insert($0).inserted }
    }
    func tapHUD(at: CGPoint, graph: CGRect, p: FaceParams) -> Int? {
        if name == "MEMORY" { return at.y < graph.midY ? 0 : 1 }
        if name == "PULSE" { return tab }
        return 0
    }

    private func plot(_ g: CGRect, x: Double, y: Double) -> CGPoint {
        CGPoint(x: g.minX + g.width * CGFloat(x), y: g.maxY - g.height * CGFloat(y))
    }
    private func node(_ g: CGRect, x: Double, y: Double, hud: Int, dx: String? = nil, dy: String? = nil, ink: FaceInk? = nil) -> FaceNode {
        FaceNode(at: plot(g,x:x,y:y), hud:hud,dragX:dx.map(id),dragY:dy.map(id),ink:ink)
    }
    private func addTrace() {
        guard let m = feed?.meters, m != lastMeters, m.allSatisfy(\.isFinite) else { return }
        lastMeters = m
        traces.append(m.map(Double.init))
        if traces.count > 96 { traces.removeFirst(traces.count - 96) }
    }
    private func waveform(_ s: inout FaceScene, _ g: CGRect, _ k: CGFloat, _ ink: FaceInk, out: Bool) {
        MeterDraw.wave(&s, feed?.history, x0:g.minX,x1:g.maxX,mid:g.midY,amp:g.height*0.5,output:out,ink:ink,clip:g)
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        guard g.width > 0, g.height > 0 else { return [] }
        FaceGrid.draw(&s,g,columns: name == "DETONATOR" ? 16 : 12,rows:6,k:k,ink:FaceTone.grid)
        switch name {
        case "CHORUS","ENSEMBLE","SCANNER","MEMORY":
            addTrace()
            let colors = [ModulationFaces.blue,ModulationFaces.red,ModulationFaces.purple,ModulationFaces.orange,ModulationFaces.cyan,ModulationFaces.gold]
            var n = 2
            if name == "ENSEMBLE" { n = min(6,max(2,Int(p.value(id("voices"))))) }
            let lane = name == "MEMORY" ? 1 : 0
            var nodes: [FaceNode] = []
            for i in 0..<n {
                let ink = name == "MEMORY" ? (i == 0 ? FaceTone.ink2 : accent) : colors[i]
                let data = traces.compactMap { row -> Double? in
                    let index = name == "MEMORY" ? (i == 0 ? 3 : 4) : i + lane
                    guard row.indices.contains(index) else { return nil }
                    let v = row[index]
                    switch name {
                    case "ENSEMBLE": return 0.5 + (v - (6 + 1.6 * Double(i))) / 10
                    case "CHORUS": return 0.5 + v * 0.4
                    case "SCANNER": return 0.1 + 0.8*v/8
                    default: return i == 0 ? 0.75 + v*0.2 : 0.25 + v*0.2
                    }
                }
                let pts = data.enumerated().map { plot(g,x:Double($0.offset)/Double(max(1,data.count-1)),y:min(max($0.element,0.03),0.97)) }
                s.line(pts,2*k,ink,clip:g)
                // The LFO trace shows the moving signal; the control is a stationary voice/lane.
                let x = Double(i+1)/Double(n+1), y = name == "MEMORY" ? (i == 0 ? 0.75 : 0.25) : 0.5
                nodes.append(node(g,x:x,y:y,hud:i,dx:name == "MEMORY" ? nil : "rate",dy:name == "MEMORY" ? (i == 0 ? "wow" : "flutter") : (name == "SCANNER" ? "phase" : "depth"),ink:ink))
            }
            if name == "MEMORY" {
                s.text("Wow",CGPoint(x:g.minX+4*k,y:g.minY+14*k),12*k,.medium,FaceTone.ink2)
                s.text("Flutter",CGPoint(x:g.minX+4*k,y:g.midY+14*k),12*k,.medium,accent)
            }
            return nodes
        case "FLANGER","PHASER":
            for i in 0..<2 {
                let fallback = p.value(id(name == "FLANGER" ? "delay" : "centre"))
                let measured = meter(i) ?? fallback
                let state = measured > 0 ? measured : fallback
                let points = (0...240).map { j -> CGPoint in
                    let x = Double(j)/240, hz = 20*pow(1000,x)
                    return plot(g,x:x,y:min(max((maths.response(name,p,hz,state)+48)/60,0),1))
                }
                s.line(points,2*k,accent.alpha(i == 0 ? 1 : 0.6),clip:g)
                if i == 0 {
                    s.band(points.map { DrawStripPoint(x:$0.x,top:$0.y,bottom:g.maxY) },accent.alpha(0.10),clip:g)
                }
            }
            return [node(g,x:0.42,y:0.50,hud:0,dx:name == "FLANGER" ? "delay" : "centre",dy:"depth")]
        case "HALO","AFTERLIFE":
            if let spectrum = feed?.spectrum, spectrum.version != lastSpectrum {
                lastSpectrum = spectrum.version
                waterfall.append(spectrum.db)
                if waterfall.count > 14 { waterfall.removeFirst(waterfall.count-14) }
            }
            for (row, values) in waterfall.enumerated() {
                let depth = Double(row+1)/Double(max(1,waterfall.count))
                let ps = values.enumerated().map { plot(g,x:Double($0.offset)/Double(max(1,values.count-1)), y:0.08+depth*0.38+0.5*min(max((Double($0.element)+100)/100,0),1)) }
                if s.spatialSpectrum {
                    s.frequencySpectrum(ps, plot: g, k: k, fill: 0, edge: 0.10+0.65*depth)
                } else {
                    s.line(ps,1*k,accent.alpha(0.10+0.65*depth),clip:g)
                }
            }
            waveform(&s,g,k,accent.alpha(0.35),out:true)
            return [node(g,x:0.51,y:p.norm(id("decay")),hud:0,dx:"predelay",dy:"decay")]
        case "BUNKER":
            waveform(&s,g,k,FaceTone.ink2.alpha(0.55),out:false)
            waveform(&s,g,k,accent,out:true)
            if let hz = meter(0), hz > 0 { s.text(String(format:"%.1f Hz",hz),CGPoint(x:g.minX+8*k,y:g.minY+20*k),12*k,.medium,accent) }
            return [node(g,x:0.3,y:0.35,hud:0,dx:"focus",dy:"sense"),node(g,x:0.7,y:0.35,hud:0,dy:"sub")]
        case "DUST":
            waveform(&s,g,k,FaceTone.ink2.alpha(0.65),out:false)
            let position = meter(2).map { min(max($0,0),1) } ?? p.norm(id("position"))
            let x = plot(g,x:position,y:0.5).x, spread = g.width*CGFloat(p.norm(id("size")))*0.25+8*k
            s.fill(CGRect(x:x-spread,y:g.minY,width:spread*2,height:g.height),accent.alpha(0.12),clip:g)
            s.line([CGPoint(x:x,y:g.minY),CGPoint(x:x,y:g.maxY)],1.5*k,accent,clip:g)
            if let m = feed?.meters, (meter(1) ?? 0) > 0 {
                for (i,v) in m.dropFirst(8).prefix(32).enumerated() where v >= 0 && v <= 1 {
                    let pt = plot(g,x:Double(v),y:0.30+Double(i%7)/16)
                    s.dot(pt,2.6*k,accent.alpha(0.85))
                }
            }
            return [node(g,x:p.norm(id("position")),y:0.5,hud:0,dx:"position",dy:"size")]
        case "MOTION PAD":
            if let spectrum = feed?.spectrum {
                let n = 64
                for i in 0..<n {
                    let db = Double(spectrum.db[i*(spectrum.db.count-1)/(n-1)])
                    let value = min(max((db+100)/100,0),1)
                    let w = g.width/CGFloat(n), h = CGFloat(value)*g.height*0.55
                    s.fill(CGRect(x:g.minX+CGFloat(i)*w,y:g.maxY-h,width:max(1,w-1*k),height:h),(s.spatialSpectrum ? SpatialSpectrumInk.at(Double(i)/Double(n-1)) : accent).alpha(0.4))
                }
            }
            let pos = (meter(2) ?? 0) > 0 || p.value(id("gesture")) == 2
            let x = pos ? meter(0) ?? p.norm(id("x")) : p.norm(id("x"))
            let y = pos ? meter(1) ?? p.norm(id("y")) : p.norm(id("y"))
            let pt = plot(g,x:x,y:y)
            s.line([CGPoint(x:pt.x,y:g.minY),CGPoint(x:pt.x,y:g.maxY)],k,accent.alpha(0.5))
            s.line([CGPoint(x:g.minX,y:pt.y),CGPoint(x:g.maxX,y:pt.y)],k,accent.alpha(0.5))
            return [node(g,x:p.norm(id("x")),y:p.norm(id("y")),hud:0,dx:"x",dy:"y")]
        case "WIRETAP":
            let count = min(20,max(5,Int(p.value(id("bands")))))
            var nodes:[FaceNode] = []
            for i in 0..<count {
                let v = min(max(meter(i) ?? 0,0),1), width = g.width/CGFloat(count)
                let lo = max(20,p.value(id("low"))), hi = max(lo,p.value(id("high")))
                let hz = lo*pow(hi/lo,Double(i)/Double(max(1,count-1)))
                let outputDB = feed.map { $0.spectrum.db[$0.spectrum.point(hz)] } ?? -120
                let out = min(max((Double(outputDB)+90)/90,0),1)
                let left = g.minX+CGFloat(i)*width+2*k, bar = max(1,(width-4*k)/2)
                let inputRect = CGRect(x:left,y:g.maxY-CGFloat(v)*g.height,width:bar,height:CGFloat(v)*g.height)
                let outputRect = CGRect(x:left+bar,y:g.maxY-CGFloat(out)*g.height,width:bar,height:CGFloat(out)*g.height)
                let hue = SpatialSpectrumInk.hz(hz)
                s.fill(inputRect,s.spatialSpectrum ? hue.alpha(0.42) : accent.alpha(0.85),clip:g)
                s.fill(outputRect,s.spatialSpectrum ? hue.alpha(0.9) : ModulationFaces.green.alpha(0.80),clip:g)
                nodes.append(node(g,x:(Double(i)+0.5)/Double(count),y:0.5,hud:i,dy:"formant"))
            }
            return nodes
        case "PULSE","TIMEBOMB":
            if name == "TIMEBOMB" && tab == 2 {
                waveform(&s,g,k,FaceTone.ink2.alpha(0.40),out:false)
                waveform(&s,g,k,accent.alpha(0.85),out:true)
                s.text("Drag left to scratch back · release to resume",CGPoint(x:g.minX+8*k,y:g.minY+18*k),12*k,.medium,FaceTone.ink2)
                return []
            }
            waveform(&s,g,k,FaceTone.ink2.alpha(0.25),out:false)
            let values = maths.sampled(name,tab,p)
            let points = values.enumerated().map { plot(g,x:Double($0.offset)/Double(max(1,values.count-1)),y:$0.element) }
            s.line(points,2*k,accent,clip:g)
            s.band(points.map { DrawStripPoint(x:$0.x,top:$0.y,bottom:g.maxY) },accent.alpha(0.12),clip:g)
            if let phase = meter(0), phase >= 0, phase <= 1 {
                let x = plot(g,x:phase,y:0).x
                s.line([CGPoint(x:x,y:g.minY),CGPoint(x:x,y:g.maxY)],1*k,FaceTone.ink2.alpha(0.7))
            }
            let anchors = maths.points(name,tab,p)
            if name == "PULSE" {
                let controls = maths.metadata(name,tab,p)
                for i in 0..<min(max(0,anchors.count-1),controls.count) {
                    let a = plot(g,x:Double(anchors[i].x),y:Double(anchors[i].y))
                    let c = plot(g,x:Double(controls[i].x),y:Double(controls[i].y))
                    let b = plot(g,x:Double(anchors[i+1].x),y:Double(anchors[i+1].y))
                    s.line([a,c,b],k,accent.alpha(0.28),clip:g)
                    s.dot(c,3*k,FaceTone.ink2)
                }
            }
            return anchors.map { FaceNode(at:plot(g,x:Double($0.x),y:Double($0.y)),hud:tab) }
        case "DETONATOR":
            let names = ["filter","drive","pan","gate"], colors = [ModulationFaces.blue,ModulationFaces.cyan,ModulationFaces.purple,ModulationFaces.gold]
            let area = detArea(g)
            for lane in 0..<4 {
                let row = detRow(area,lane), cw = row.width/16, prefix = names[lane]
                s.text(prefix.capitalized,CGPoint(x:g.minX+3*k,y:row.midY),11*k,.medium,FaceTone.ink2)
                let active = Int(meter(lane) ?? -1)
                let len = Int(p.value(id(prefix+".length")))
                for step in 0..<16 {
                    let value = p.norm(id(prefix+".s\(step+1)"))
                    let on = p.on(id(prefix+".on")) && step < len
                    let y = lane == 2 ? row.midY : row.maxY
                    let h = CGFloat(lane == 2 ? (value-0.5)*2 : value) * row.height * (lane == 2 ? 0.45 : 0.9)
                    let r = CGRect(x:row.minX+CGFloat(step)*cw+1*k,y:min(y,y-h),width:max(1,cw-2*k),height:max(1,abs(h)))
                    s.round(r,2*k,colors[lane].alpha(on ? 0.9 : 0.25),clip:row)
                    if active == step && on { s.roundEdge(CGRect(x:row.minX+CGFloat(step)*cw,y:row.minY,width:cw,height:row.height),2*k,1*k,FaceTone.ink) }
                }
            }
            return []
        default: return []
        }
    }
    private func detArea(_ g: CGRect) -> CGRect { CGRect(x:g.minX+g.width*0.12,y:g.minY,width:g.width*0.88,height:g.height) }
    private func detRow(_ g: CGRect,_ lane: Int) -> CGRect {
        CGRect(x:g.minX,y:g.minY+CGFloat(lane)*g.height/4,width:g.width,height:g.height/4).insetBy(dx:0,dy:3)
    }
    private func xy(_ pt: CGPoint,_ g: CGRect) -> (Double,Double) {
        (min(max(Double((pt.x-g.minX)/max(g.width,1)),0),1), min(max(Double((g.maxY-pt.y)/max(g.height,1)),0),1))
    }
    func beginGraph(_ pt: CGPoint, graph g: CGRect, p: FaceParams) -> (Int?,[FaceEvent])? {
        guard g.contains(pt) else { return nil }
        dragGraph = g
        switch name {
        case "MOTION PAD":
            graphEdit = "motion"
            let v = xy(pt,g)
            return (0,[.begin("mp.x"),.set("mp.x",v.0),.set("mp.y",v.1),.setValue("mp.touch",1)])
        case "PULSE","TIMEBOMB":
            if name == "TIMEBOMB" && tab == 2 {
                graphEdit = "jog"
                jogSpan = max(1,meter(5) ?? 4)
                return (0,edit(pt,p:p))
            }
            graphEdit = "curve"
            editingLane = tab
            editSlot = Int(p.value("timebomb.slot"))
            editOptions = name == "TIMEBOMB"
            editPoints = maths.points(name,tab,p)
            if editPoints.count < 2 { editPoints = [CGPoint(x:0,y:0.5),CGPoint(x:1,y:0.5)] }
            editMeta = maths.metadata(name,tab,p)
            if editMeta.count != editPoints.count { editMeta = Array(repeating:.zero,count:editPoints.count) }
            editingHandle = false
            var inserted = false
            let raw = xy(pt,g), x = editOptions ? maths.snap(p,raw.0) : raw.0
            let near = editPoints.indices.min { a,b in
                hypot((editPoints[a].x-CGFloat(x))*g.width,(editPoints[a].y-CGFloat(raw.1))*g.height) < hypot((editPoints[b].x-CGFloat(x))*g.width,(editPoints[b].y-CGFloat(raw.1))*g.height)
            }
            let handle = name == "PULSE" ? editMeta.dropLast().indices.min { a,b in
                hypot((editMeta[a].x-CGFloat(x))*g.width,(editMeta[a].y-CGFloat(raw.1))*g.height) < hypot((editMeta[b].x-CGFloat(x))*g.width,(editMeta[b].y-CGFloat(raw.1))*g.height)
            } : nil
            if let handle, hypot((editMeta[handle].x-CGFloat(x))*g.width,(editMeta[handle].y-CGFloat(raw.1))*g.height)<14 {
                editingHandle = true; editIndex = handle
            } else if let near, hypot((editPoints[near].x-CGFloat(x))*g.width,(editPoints[near].y-CGFloat(raw.1))*g.height)<24 {
                editIndex = near
            } else if editPoints.count < (name == "PULSE" ? 32 : 64) {
                inserted = true
                editIndex = editPoints.firstIndex { $0.x >= x } ?? editPoints.count-1
                editIndex = min(max(1,editIndex),editPoints.count-1)
                editPoints.insert(CGPoint(x:x,y:raw.1),at:editIndex)
                if name == "PULSE" {
                    let a = editPoints[editIndex], b = editPoints[editIndex+1]
                    editMeta.insert(CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2),at:editIndex)
                } else { editMeta.insert(.zero,at:editIndex) }
            } else { editIndex = near ?? 0 }
            return (tab,[.begin("modulation.curve")]+(inserted ? edit(pt,p:p) : []))
        case "DETONATOR":
            let area = detArea(g)
            guard area.contains(pt) else { return nil }
            editingLane = min(3,max(0,Int((pt.y-area.minY)/area.height*4)))
            let row = detRow(area,editingLane)
            editIndex = min(15,max(0,Int((pt.x-row.minX)/row.width*16)))
            graphEdit = "det"
            return (editingLane*16+editIndex,[.begin(stepID)]+edit(pt,p:p))
        default: return nil
        }
    }
    private var stepID: String { "det."+["filter","drive","pan","gate"][editingLane]+".s\(editIndex+1)" }
    private func edit(_ pt: CGPoint,p: FaceParams) -> [FaceEvent] {
        switch graphEdit {
        case "motion":
            let v = xy(pt,dragGraph)
            return [.set("mp.x",v.0),.set("mp.y",v.1)]
        case "jog": return [.act("JOG",["value":(1-xy(pt,dragGraph).0)*jogSpan]) ]
        case "det":
            return [.set(stepID,xy(pt,detRow(detArea(dragGraph),editingLane)).1)]
        case "curve":
            let raw = xy(pt,dragGraph)
            let x = editOptions ? maths.snap(p,raw.0) : raw.0
            let lo = editIndex == 0 ? 0 : Double(editPoints[editIndex-1].x)
            let hi = editIndex == editPoints.count-1 ? 1 : Double(editPoints[editIndex+1].x)
            let time = editIndex == 0 ? 0 : editIndex == editPoints.count-1 ? 1 : min(max(x,lo),hi)
            if editingHandle {
                let lower = Double(editPoints[editIndex].x), upper = Double(editPoints[editIndex+1].x)
                editMeta[editIndex] = CGPoint(x:min(max(raw.0,lower),upper),y:raw.1)
            } else {
                let old = editPoints[editIndex]
                let next = CGPoint(x:time,y:raw.1)
                editPoints[editIndex] = next
                if name == "PULSE" {
                    editMeta[editIndex].x += (next.x-old.x)/2; editMeta[editIndex].y += (next.y-old.y)/2
                    if editIndex > 0 { editMeta[editIndex-1].x += (next.x-old.x)/2; editMeta[editIndex-1].y += (next.y-old.y)/2 }
                }
            }
            return curvePacket()
        default: return []
        }
    }
    private func curvePacket() -> [FaceEvent] {
            var packet:[String:Double] = ["lane":Double(editingLane),"slot":Double(editSlot),"count":Double(editPoints.count)]
            for (i,v) in editPoints.enumerated() {
                packet["x\(i)"] = Double(v.x); packet["y\(i)"] = Double(v.y)
                packet["a\(i)"] = Double(editMeta[i].x); packet["b\(i)"] = Double(editMeta[i].y)
            }
            return [.act("MODULATION CURVE",packet)]
    }

    /// TIMEBOMB's outgoing editor has one selectable shape for the segment ending at a node.
    func changeSegmentShape(_ raw: Int, p: FaceParams) -> [FaceEvent] {
        guard name == "TIMEBOMB", tab < 2, (0...4).contains(raw) else { return [] }
        editingLane = tab; editSlot = Int(p.value("timebomb.slot"))
        editPoints = maths.points(name,tab,p); editMeta = maths.metadata(name,tab,p)
        guard editPoints.count >= 2, editMeta.count == editPoints.count else { return [] }
        let i = min(max(editIndex,1),editPoints.count-1)
        editMeta[i] = CGPoint(x:Double(raw),y: [0,0.5,0.5,0.2,0][raw])
        return [.begin("modulation.curve")] + curvePacket() + [.end("modulation.curve")]
    }
    func removeCurvePoint(p: FaceParams) -> [FaceEvent] {
        guard name == "PULSE" || (name == "TIMEBOMB" && tab < 2) else { return [] }
        editingLane = tab; editSlot = Int(p.value("timebomb.slot"))
        editPoints = maths.points(name,tab,p); editMeta = maths.metadata(name,tab,p)
        guard editMeta.count == editPoints.count, editIndex > 0, editIndex + 1 < editPoints.count else { return [] }
        editPoints.remove(at:editIndex); editMeta.remove(at:editIndex)
        editIndex = min(editIndex,editPoints.count-2)
        return [.begin("modulation.curve")] + curvePacket() + [.end("modulation.curve")]
    }
    func clearCurve(p: FaceParams) -> [FaceEvent] {
        guard name == "PULSE" || (name == "TIMEBOMB" && tab < 2) else { return [] }
        editingLane = tab; editSlot = Int(p.value("timebomb.slot")); editIndex = 0
        let y = name == "TIMEBOMB" ? (tab == 0 ? 0.0 : 1.0) : (tab == 0 ? 1.0 : 0.5)
        editPoints = [CGPoint(x:0,y:y),CGPoint(x:1,y:y)]
        editMeta = name == "PULSE" ? [CGPoint(x:0.5,y:y),CGPoint(x:1,y:y)] : [.zero,.zero]
        return [.begin("modulation.curve")] + curvePacket() + [.end("modulation.curve")]
    }
    func moveGraph(_ pt: CGPoint, p: FaceParams) -> [FaceEvent] { edit(pt,p:p) }
    func endGraph() -> [FaceEvent] {
        defer { graphEdit = nil }
        switch graphEdit {
        case "motion": return [.setValue("mp.touch",0),.end("mp.x")]
        case "jog": return [.act("JOG",["value":-1])]
        case "det": return [.end(stepID)]
        case "curve": return [.end("modulation.curve")]
        default: return []
        }
    }
}
