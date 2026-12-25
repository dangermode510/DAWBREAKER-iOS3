// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// Native pitch faces. Every sample comes from the plug-in's own meters or its input tap;
// history is bounded, follows elapsed audio (not display frames), and never fabricates notes.
final class PitchFaceHistory {
    let count: Int, channels: Int, stride: Int
    private(set) var samples: [[Float]]
    private var mark: Int?
    init(count: Int, channels: Int, stride: Int) {
        self.count = count; self.channels = channels; self.stride = stride
        samples = Array(repeating: Array(repeating: .nan, count: channels), count: count)
    }
    func push(version: Int, values: [Float]) {
        guard version > 0, values.count == channels else { return }
        guard let mark else { self.mark = version; samples[count - 1] = values; return }
        let elapsed = version - mark
        guard elapsed >= stride else { return }
        let advance = min(count, elapsed / stride)
        self.mark = version - elapsed % stride
        samples.removeFirst(advance)
        for _ in 0..<(advance - 1) { samples.append(Array(repeating: .nan, count: channels)) }
        samples.append(values)
    }
}

final class PhantomFace: FaceDesign, FaceFed {
    let name = "PHANTOM", accent = FaceInk.rgb(34, 222, 208)
    var feed: FaceFeed?
    private let waterfall = PitchFaceHistory(count: 40, channels: 56, stride: 8)
    func titles(_ p: FaceParams) -> (String, String) { ("Spectral waterfall", "") }
    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: "Spectral freeze", controls: [FaceCtl("ph.decay", "Decay", .ring), FaceCtl("ph.smear", "Smear", .ring),
            FaceCtl("ph.harm", "Harmonics", .ring), FaceCtl("ph.pitch", "Pitch", .ring)],
            more: [FaceCtl("ph.fade", "Freeze fade", .ring), FaceCtl("ph.atmos", "Atmosphere", .ring),
                   FaceCtl("ph.mix", "Mix", .ring), FaceCtl("ph.output", "Output", .slider)],
            foot: [.menu("ph.res"), .toggle("ph.freeze", "Hold")])
    }
    func settings(_ hud: Int?, _ p: FaceParams) -> [String] { ["ph.res", "ph.freeze"] }
    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        s.text("Decay  " + p.text("ph.decay"), CGPoint(x: g.midX, y: g.minY - 18*k), 13*k, .medium, FaceTone.ink, .center)
        let held = p.on("ph.freeze")
        let button = CGRect(x: g.maxX - 88*k, y: g.minY - 43*k, width: 88*k, height: 39*k)
        s.round(button.insetBy(dx: 3*k, dy: 6*k), 6*k, held ? accent.alpha(0.26) : FaceTone.bar)
        s.text(held ? "Hold" : "Live", CGPoint(x: button.midX, y: button.midY + 4*k), 13*k, .semibold, held ? accent : FaceTone.ink, .center)
        s.toggleKeys.append((button, "ph.freeze"))
        let plot = CGRect(x: g.minX, y: g.minY, width: g.width, height: g.height)
        s.fill(plot, FaceTone.graph)
        let fx = FaceFrequency(plot: plot)
        for hz in [20.0, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000] {
            let x = fx.x(hz)
            s.line([CGPoint(x:x,y:g.minY),CGPoint(x:x,y:g.maxY)], 0.7*k, FaceTone.grid)
            s.text(hz < 1000 ? "\(Int(hz))" : "\(Int(hz/1000))k", CGPoint(x:x,y:g.maxY+17*k), 10*k, .regular, FaceTone.ink2, .center)
        }
        if let f = feed {
            let spectrum = f.spectrum.db
            let vals: [Float] = (0..<56).map { i in spectrum[min(spectrum.count - 1, Int((Double(i)+0.5)/56*Double(spectrum.count)))] }
            waterfall.push(version: f.history.version, values: vals)
            // Frozen DSP spectrum is the actual captured moment, independent of the live input;
            // show it behind the advancing live waterfall. The DSP's fade controls visibility.
            if f.meters.count > 56, f.meters[56] > 0 {
                let opacity = Double(min(max(f.meters[56],0),1))
                let points = (0..<56).map { i -> DrawStripPoint in
                    let db = f.meters[i]
                    let level = db.isFinite ? CGFloat(min(max((db+84)/84,0),1)) : 0
                    return DrawStripPoint(x: plot.minX + plot.width * (CGFloat(i)+0.5)/56,
                                          top: plot.maxY-plot.height*level, bottom: plot.maxY)
                }
                s.band(points, accent.alpha(opacity*0.24), clip: plot)
                s.line(points.map { CGPoint(x:$0.x,y:$0.top) }, 1.5*k, accent.alpha(opacity), clip: plot)
            }
        }
        let dx = plot.width/56, dy = plot.height/CGFloat(waterfall.count)
        // Quantized colour bins, a maximum of eight draw layers and ~2240 rects, not per-cell draw calls.
        var layers = (0..<8).map { DrawLayer(accent.alpha(0.08+Double($0)*0.115), clip: plot) }
        for (row, vals) in waterfall.samples.enumerated() {
            for (col, db) in vals.enumerated() where db.isFinite && db > -78 {
                let bucket = min(7,max(0,Int((db+78)/78*8)))
                layers[bucket].rects.append(CGRect(x:plot.minX+CGFloat(col)*dx, y:plot.minY+CGFloat(row)*dy, width:dx, height:max(1,dy-0.5*k)))
            }
        }
        for layer in layers { s.shapes.add(layer) }
        s.text("Live input", CGPoint(x: plot.minX + 8*k,y:plot.minY + 17*k), 11*k, .medium, FaceTone.ink)
        if held { s.text("Held spectrum", CGPoint(x:plot.minX+8*k,y:plot.maxY-8*k), 11*k, .medium, accent) }
        return [FaceNode(at:CGPoint(x:plot.midX,y:plot.midY),hud:0,dragY:"ph.decay")]
    }
}

final class VoicePitchFace: FaceDesign, FaceFed {
    let name: String, accent: FaceInk
    var feed: FaceFeed?
    let shape: Bool
    private let history: PitchFaceHistory
    private let voiceColors = [FaceInk.rgb(184,189,196), .rgb(255,85,153), .rgb(0,216,154), .rgb(49,150,255), .rgb(255,172,33), .rgb(180,100,255)]
    init(shape: Bool) {
        self.shape = shape
        name = shape ? "SHAPESHIFT" : "PITCHLINE"
        accent = shape ? .rgb(255,85,153) : .rgb(255,55,84)
        history = PitchFaceHistory(count: 120, channels: shape ? 6 : 2, stride: 4)
    }
    func titles(_ p: FaceParams) -> (String, String) { (shape ? "Voice and harmonies" : "Live correction", shape ? "" : "Notes: window bar") }
    func hud(_ i: Int, _ p: FaceParams) -> FaceHUD {
        if !shape {
            return FaceHUD(title:"Correction", controls:[FaceCtl("pitchline.speed","Speed",.ring), FaceCtl("pitchline.amount","Amount",.ring),
                FaceCtl("pitchline.humanize","Humanize",.ring), FaceCtl("pitchline.flex","Flex tune",.ring)],
                more:[FaceCtl("pitchline.vibrato","Vibrato",.ring), FaceCtl("pitchline.detune","Detune",.ring), FaceCtl("pitchline.transpose","Transpose",.ring),
                      FaceCtl("pitchline.formant","Formant",.ring), FaceCtl("pitchline.mix","Mix",.slider)],
                foot:[.menu("pitchline.mode"),.menu("pitchline.style"),.toggle("pitchline.formanton","Formant")])
        }
        if i == 5 {
            return FaceHUD(title:"Double", controls:[FaceCtl("shape.double","Double",.ring), FaceCtl("shape.dbl.detune","Detune",.ring),
                FaceCtl("shape.dbl.delay","Spread",.ring), FaceCtl("shape.dbl.width","Width",.ring)])
        }
        if i == 6 {
            return FaceHUD(title:"Input and output", controls:[FaceCtl("shape.input","Input",.slider), FaceCtl("shape.output","Output",.slider),
                FaceCtl("shape.mix","Mix",.ring), FaceCtl("shape.glide","Smooth",.ring), FaceCtl("shape.humanize","Humanize",.ring)],
                foot:[.menu("shape.mode"),.menu("shape.transform")])
        }
        if i > 0 {
            let h = "shape.h\(i)"
            return FaceHUD(title:"Voice \(i)", power:h+".on", controls:[FaceCtl(h+".int","Interval",.ring), FaceCtl(h+".formant","Formant",.ring),
                FaceCtl(h+".level","Level",.slider), FaceCtl(h+".pan","Pan",.ring)], foot:[.menu("shape.hmode")], accent:voiceColors[i+1])
        }
        return FaceHUD(title:"Lead", controls:[FaceCtl("shape.pitch","Pitch",.ring), FaceCtl("shape.fine","Fine",.ring),
               FaceCtl("shape.formant","Formant",.ring), FaceCtl("shape.lead","Lead",.slider), FaceCtl("shape.leadpan","Pan",.ring)],
               foot:[.menu("shape.mode"),.menu("shape.transform")])
    }
    func settings(_ hud: Int?, _ p: FaceParams) -> [String] {
        if shape { return ["shape.mode","shape.transform","shape.range","shape.root","shape.scale","shape.songkey","shape.hmode"] + (1...4).map {"shape.h\($0).on"} }
        return ["pitchline.mode","pitchline.style","pitchline.range","pitchline.learn","pitchline.root","pitchline.scale","pitchline.songkey","pitchline.formanton"] + (0..<12).map {"pitchline.bypass\($0)"}
    }
    static func voiceValues(_ meters: [Float], shape: Bool) -> [Float] {
        let level = shape ? 1 : 3
        guard meters.count > (shape ? 7 : 3), meters[level] > 0.0001, meters[0] > 0 else {
            return Array(repeating: .nan, count: shape ? 6 : 2)
        }
        return (shape ? [meters[0],meters[3],meters[4],meters[5],meters[6],meters[7]] : [meters[0],meters[1]]).map {
            $0.isFinite && $0 > 0 && $0 <= 127 ? $0 : .nan
        }
    }
    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let plot = CGRect(x:g.minX+31*k,y:g.minY+27*k,width:max(1,g.width-31*k),height:max(1,g.height-27*k))
        s.fill(plot, FaceTone.graph)
        if let f = feed { history.push(version:f.history.version, values: Self.voiceValues(f.meters,shape:shape)) }
        let voices = history.channels
        let samples = history.samples
        let valid = samples.flatMap { $0 }.filter(\.isFinite)
        let lo = min(36, Int(valid.min() ?? 36)-2), hi = max(84, Int(valid.max() ?? 84)+2)
        let row = plot.height/CGFloat(hi-lo+1)
        let y: (Float)->CGFloat = { plot.maxY-(CGFloat($0)-CGFloat(lo)+0.5)*row }
        let dx = plot.width/CGFloat(history.count)
        for n in lo...hi {
            let yy = y(Float(n))
            if [1,3,6,8,10].contains(n%12) { s.fill(CGRect(x:plot.minX,y:yy-row/2,width:plot.width,height:row),FaceTone.base) }
            if n%12==0 {
                s.line([CGPoint(x:plot.minX,y:yy+row/2),CGPoint(x:plot.maxX,y:yy+row/2)],0.8*k,FaceTone.grid)
                s.text("C\(n/12-1)",CGPoint(x:plot.minX-5*k,y:yy+4*k),10*k,.regular,FaceTone.ink2,.right)
            }
        }
        for i in 0...8 {
            let x = plot.minX+plot.width*CGFloat(i)/8
            s.line([CGPoint(x:x,y:plot.minY),CGPoint(x:x,y:plot.maxY)],0.7*k,FaceTone.grid)
            if i%2==0 { s.text(i==8 ? "Now" : String(format:"−%.1f s",Double(8-i)*0.75),CGPoint(x:x,y:plot.maxY+17*k),10*k,.regular,FaceTone.ink2,i==8 ? .right : .center) }
        }
        for v in 0..<voices {
            let color = !shape && v == 1 ? accent : voiceColors[v]
            var blocks = DrawLayer(color.alpha(v==0 ? 0.55 : 0.86),clip:plot)
            for (j, frame) in samples.enumerated() where frame[v].isFinite {
                let yy = y(frame[v])
                blocks.rects.append(CGRect(x:plot.minX+CGFloat(j)*dx,y:yy-max(1.5,row*0.3),width:dx+0.25,height:max(3,row*0.6)))
            }
            s.shapes.add(blocks)
        }
        let labels = shape ? ["Input","Lead","Voice 1","Voice 2","Voice 3","Voice 4","Double"] : ["Input","Target"]
        var nodes: [FaceNode] = []
        let slot = g.width/CGFloat(labels.count)
        for (i,label) in labels.enumerated() {
            let x = g.minX + slot*(CGFloat(i)+0.5)
            let color = !shape && i == 1 ? accent : (i < voiceColors.count ? voiceColors[i] : accent)
            s.text(label,CGPoint(x:x,y:g.minY+9*k),11*k,.medium,color,.center)
            if shape || i > 0 {
                let index = shape ? (i == 0 ? 6 : i-1) : 0
                nodes.append(FaceNode(at:CGPoint(x:x,y:g.minY+19*k),hud:index,ink:color,
                                      dim: shape && (1...4).contains(index) && !p.on("shape.h\(index).on")))
            }
        }
        return nodes
    }
}
