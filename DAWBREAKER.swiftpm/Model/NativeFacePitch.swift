// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// Native pitch faces. Every sample comes from the plug-in's own meters or its input tap;
// history is bounded, follows elapsed audio (not display frames), and never fabricates notes.
final class PitchFaceHistory {
    let count: Int, channels: Int, stride: Int
    private(set) var samples: [[Float]]
    private(set) var serial = 0
    private var mark: Int?
    init(count: Int, channels: Int, stride: Int) {
        self.count = count; self.channels = channels; self.stride = stride
        samples = Array(repeating: Array(repeating: .nan, count: channels), count: count)
    }
    func clear() {
        samples = Array(repeating: Array(repeating: .nan, count: channels), count: count)
        mark = nil
    }
    func push(version: Int, values: [Float]) {
        guard version > 0, values.count == channels else { return }
        guard let mark else { self.mark = version; samples[count - 1] = values; return }
        let elapsed = version - mark
        guard elapsed >= stride else { return }
        let advance = min(count, elapsed / stride)
        self.mark = version - elapsed % stride
        serial += elapsed / stride
        samples.removeFirst(advance)
        for _ in 0..<(advance - 1) { samples.append(Array(repeating: .nan, count: channels)) }
        samples.append(values)
    }
}

final class PhantomFace: FaceDesign, FaceFed {
    let name = "PHANTOM", accent = FaceInk.rgb(48, 138, 255)
    var feed: FaceFeed? {
        didSet { feed?.spectrum.stereoEnergy = true }
    }
    private let waterfall = PitchFaceHistory(count: 40, channels: 56, stride: 8)
    private var idleSeconds: Double = 0
    private var inputIdle = false

    /// A slot that sleeps (or a stopped render engine) sends no more pairs, so neither its
    /// analyzer nor its audio-time waterfall would advance. Drop stale live traces after a
    /// short real-time grace period; never change the held DSP spectrum or any parameter.
    @discardableResult
    func updateInputActivity(received: Bool, seconds: Double) -> Bool {
        if received {
            let changed = inputIdle
            idleSeconds = 0; inputIdle = false
            return changed
        }
        guard !inputIdle else { return false }
        idleSeconds += max(0,seconds)
        guard idleSeconds >= 0.5 else { return false }
        inputIdle = true
        feed?.spectrum.clear()
        waterfall.clear()
        return true
    }
    func titles(_ p: FaceParams) -> (String, String) { ("Spectral freeze", "") }
    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: "Freeze", power: "ph.freeze",
            controls: [FaceCtl("ph.fade", "Fade", .ring), FaceCtl("ph.smear", "Smear", .ring), FaceCtl("ph.decay", "Decay", .ring)],
            more: [FaceCtl("ph.atmos", "Atmosphere", .ring), FaceCtl("ph.mix", "Mix", .ring),
                   FaceCtl("ph.harm", "Harmonics", .ring), FaceCtl("ph.pitch", "Pitch", .ring), FaceCtl("ph.output", "Output", .slider)],
            foot: [.toggle("ph.freeze", "Freeze"), .menu("ph.res")])
    }
    func settings(_ hud: Int?, _ p: FaceParams) -> [String] { ["ph.res", "ph.freeze"] }
    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let decay = p.value("ph.decay")
        let readout = decay == 0 ? "Decay off · 0 ms" : decay >= 1000 ? String(format: "%.1f s", decay/1000) : p.text("ph.decay")
        s.text(readout, CGPoint(x: g.midX, y: g.minY - 18*k), 14*k, .bold, accent, .center)
        let held = p.on("ph.freeze")
        let button = CGRect(x: g.maxX - 88*k, y: g.minY - 43*k, width: 88*k, height: 39*k)
        // Keep the approved Live/Hold readout in the same place, with a subtle active
        // accent indicating that it is also the freeze switch.
        s.text(held ? "Hold" : "Live", CGPoint(x: button.midX, y: button.midY + 4*k), 13*k, .semibold, held ? accent : FaceTone.ink, .center)
        s.line([CGPoint(x:button.midX-17*k,y:button.midY+12*k), CGPoint(x:button.midX+17*k,y:button.midY+12*k)],
               1*k, accent.alpha(held ? 1 : 0.55))
        s.toggleKeys.append((button, "ph.freeze"))
        let plot = CGRect(x: g.minX, y: g.minY, width: g.width, height: g.height)
        s.fill(plot, FaceTone.graph)
        let fx = FaceFrequency(plot: plot)
        for hz in [20.0, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000] {
            let x = fx.x(hz)
            s.line([CGPoint(x:x,y:g.minY),CGPoint(x:x,y:g.maxY)], 0.7*k, FaceTone.grid)
            s.text(hz < 1000 ? "\(Int(hz))" : "\(Int(hz/1000))k", CGPoint(x:x,y:g.maxY+17*k), 10*k, .regular, FaceTone.ink2, .center)
        }
        var hasHeldSound = false
        if let f = feed {
            let spectrum = f.spectrum.db
            // Preserve narrow partials instead of sampling one arbitrary FFT display point
            // per band. The 56 bins are the same logarithmic bands as the held DSP meter.
            let vals: [Float] = (0..<56).map { i in
                let lo = i * spectrum.count / 56
                let hi = max(lo + 1, (i + 1) * spectrum.count / 56)
                return spectrum[lo..<hi].max() ?? -120
            }
            waterfall.push(version: f.history.version, values: vals)
            // Frozen DSP spectrum is the actual captured moment, independent of the live input;
            // show it behind the advancing live waterfall. The DSP's fade controls visibility.
            if (held || !inputIdle), f.meters.count > 56, f.meters[56] > 0,
               f.meters.prefix(56).contains(where: { $0.isFinite && $0 > -90 }) {
                hasHeldSound = true
                let opacity = Double(min(max(f.meters[56],0),1))
                let points = (0..<56).map { i -> DrawStripPoint in
                    let db = f.meters[i]
                    let level = db.isFinite ? CGFloat(min(max((db+90)/90,0),1)) : 0
                    return DrawStripPoint(x: plot.minX + plot.width * (CGFloat(i)+0.5)/56,
                                          top: plot.maxY-plot.height*level, bottom: plot.maxY)
                }
                s.band(points, accent.alpha(opacity*0.24), clip: plot)
                s.line(points.map { CGPoint(x:$0.x,y:$0.top) }, 1.5*k, accent.alpha(opacity), clip: plot)
            }
        }
        // The approved face is a waterfall of stacked spectra, not a heat map. A deeper,
        // older spectrum moves upward; each trace is an actual measured frequency slice.
        // Never synthesize gaps. Clip all curves to the display and group them into alpha bins.
        var layers = (0..<8).map { DrawLayer(accent.alpha(0.10+Double($0)*0.10),
                                               .stroke(width: max(0.55, 0.8*k), round: false), clip: plot) }
        var hasLiveSound = false
        for (row, vals) in waterfall.samples.enumerated() where vals.contains(where: { $0.isFinite && $0 > -90 }) {
            hasLiveSound = true
            let age = CGFloat(row)/CGFloat(max(1,waterfall.count-1))
            let base = plot.minY + plot.height*(0.64 + age*0.34)
            let points = vals.enumerated().map { i, db -> CGPoint in
                let level = db.isFinite ? CGFloat(min(max((db+90)/90,0),1)) : 0
                return CGPoint(x:plot.minX + plot.width*(CGFloat(i)+0.5)/56,
                               y:base-plot.height*level*0.66)
            }
            layers[min(7, Int(age*8))].lines.append(points)
        }
        for layer in layers { s.shapes.add(layer) }
        if !hasLiveSound && !hasHeldSound {
            let prompt = held ? "No spectrum captured · switch to Live and play audio" : "Waiting for audio at this plug-in’s input"
            s.text(prompt, CGPoint(x: plot.midX, y: plot.midY - 28*k), 13*k, .regular, FaceTone.ink2, .center)
            s.text("Tap the display for controls", CGPoint(x:plot.midX,y:plot.midY + 30*k), 11*k, .regular, FaceTone.ink2, .center)
        }
        return [FaceNode(at:CGPoint(x:plot.midX,y:plot.midY),hud:0,dragY:"ph.decay")]
    }
}

final class VoicePitchFace: FaceDesign, FaceFed {
    let name: String, accent: FaceInk
    var feed: FaceFeed?
    let shape: Bool
    private let history: PitchFaceHistory
    // The rack can stop calling a DSP when silent. Its last meter values are then stale,
    // not a sustained note. Clear once when the input tap stops advancing; do not add
    // synthetic history columns or wake the audio engine just to draw this view.
    private var idleSeconds: Double = 0
    private var inputStopped = false
    @discardableResult func updateInputActivity(received: Bool, seconds: Double) -> Bool {
        if received {
            let wasStopped = inputStopped
            idleSeconds = 0; inputStopped = false
            return wasStopped
        }
        guard !inputStopped else { return false }
        idleSeconds += max(0, seconds)
        guard idleSeconds >= 0.5 else { return false }
        inputStopped = true
        history.clear()
        selected = nil; selectedLabel = nil
        return true
    }
    private let voiceColors = [FaceInk.rgb(202,198,190), .rgb(255,127,28), .rgb(205,169,19), .rgb(183,101,28), .rgb(238,190,29), .rgb(205,129,38)]
    private struct NoteHit {
        let voice: Int, pitch: Int, first: Int, last: Int
        let rect: CGRect
    }
    private var hits: [NoteHit] = []
    private var selected: NoteHit?
    private var controls: [(CGRect,Int)] = []
    private var selectedLabel: String?
    var tapCloses: Bool { true }
    func tapHUD(at point: CGPoint, graph: CGRect, p: FaceParams) -> Int? {
        // Lead drawn above harmonies. A note pick opens its voice controls, never a global
        // fake note edit: SHAPESHIFT transforms an incoming voice, it has no clip editor.
        if let note = hits.reversed().first(where: { $0.rect.insetBy(dx: -2, dy: -2).contains(point) }) {
            selected = note
            selectedLabel = Self.noteName(note.pitch)
            return shape ? max(0,note.voice-1) : 0
        }
        selected = nil; selectedLabel = nil
        return controls.first(where: { $0.0.contains(point) })?.1
    }
    static func noteName(_ pitch: Int) -> String {
        ["C","C♯","D","D♯","E","F","F♯","G","G♯","A","A♯","B"][(pitch%12+12)%12] + String(pitch/12-1)
    }
    /// Group consecutive detected samples on the same MIDI row. Gaps and note changes end
    /// the block; the precise pitch trace, including vibrato, remains separate.
    static func runs(_ frames: [[Float]], voice: Int) -> [(first: Int, last: Int, pitch: Int)] {
        var out: [(Int,Int,Int)] = []
        var start: Int?, pitch = 0
        for i in 0...frames.count {
            let value = i < frames.count ? frames[i][voice] : .nan
            let n = value.isFinite ? Int(value.rounded()) : -1
            if let st = start, n != pitch { out.append((st,i-1,pitch)); start=nil }
            if n >= 0 && start == nil { start=i; pitch=n }
        }
        return out
    }
    init(shape: Bool) {
        self.shape = shape
        name = shape ? "SHAPESHIFT" : "PITCHLINE"
        accent = shape ? .rgb(255,127,28) : .rgb(255,55,84)
        history = PitchFaceHistory(count: 120, channels: shape ? 6 : 2, stride: 4)
    }
    func titles(_ p: FaceParams) -> (String, String) { (shape ? "" : "Live correction", shape ? "" : "Notes: window bar") }
    func hud(_ i: Int, _ p: FaceParams) -> FaceHUD {
        if !shape {
            switch i {
            case 1:
                return FaceHUD(title:"Voice and output", controls:[
                    FaceCtl("pitchline.vibrato","Vibrato",.ring), FaceCtl("pitchline.detune","Detune",.ring),
                    FaceCtl("pitchline.transpose","Transpose",.ring), FaceCtl("pitchline.formant","Formant",.ring),
                    FaceCtl("pitchline.mix","Mix",.slider)],
                    foot:[.labeled("pitchline.range","Voice"), .toggle("pitchline.learn","Learn"),
                          .toggle("pitchline.formanton","Formant"), .toggle("pitchline.songkey","Follow key")])
            case 2:
                let names = ["C","C♯","D","D♯","E","F","F♯","G","G♯","A","A♯","B"]
                return FaceHUD(title:"Bypass pitch classes",
                    foot:names.enumerated().map { .toggle("pitchline.bypass\($0.offset)", $0.element) },
                    footGridColumns:6)
            default:
                return FaceHUD(title:"Correction", controls:[FaceCtl("pitchline.speed","Speed",.ring),
                    FaceCtl("pitchline.amount","Amount",.ring), FaceCtl("pitchline.humanize","Humanize",.ring),
                    FaceCtl("pitchline.flex","Flex tune",.ring)],
                    foot:[.labeled("pitchline.root","Key"), .labeled("pitchline.scale","Scale"),
                          .labeled("pitchline.style","Style"), .labeled("pitchline.mode","Mode")])
            }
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
            return FaceHUD(title:(selected?.voice == i+1 ? selectedLabel.map { $0 + " · Voice \(i)" } : nil) ?? "Voice \(i)", power:h+".on", controls:[FaceCtl(h+".int","Interval",.ring), FaceCtl(h+".formant","Formant",.ring),
                FaceCtl(h+".level","Level",.slider), FaceCtl(h+".pan","Pan",.ring)], foot:[.menu("shape.hmode")], accent:voiceColors[i+1])
        }
        return FaceHUD(title:(selected?.voice == 1 ? selectedLabel.map { $0 + " · Lead" } : nil) ?? "Lead", chip:"shape.hmode",
               controls:[FaceCtl("shape.pitch","Pitch",.slider), FaceCtl("shape.formant","Formant",.ring), FaceCtl("shape.double","Double",.ring)],
               more:[FaceCtl("shape.dbl.detune","Detune",.ring), FaceCtl("shape.humanize","Humanize",.ring),
                     FaceCtl("shape.fine","Fine",.ring),FaceCtl("shape.lead","Lead",.slider),FaceCtl("shape.leadpan","Pan",.ring)],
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
    var titleRoom: CGFloat { shape ? 12 : 46 }
    var axisRoom: CGFloat { 27 }
    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let plot = CGRect(x:g.minX+31*k,y:g.minY+28*k,width:max(1,g.width-31*k),height:max(1,g.height-28*k))
        s.fill(plot, FaceTone.graph)
        if let f = feed, !inputStopped { history.push(version:f.history.version, values: Self.voiceValues(f.meters,shape:shape)) }
        let voices = history.channels
        let samples = history.samples
        let valid = samples.flatMap { $0 }.filter(\.isFinite)
        // Keep the plot tight to actual pitches, with at least one and a half octaves visible.
        // Do not invent a fixed 4-octave piano roll when the voice occupies one octave.
        let bottom = Int((valid.min() ?? 48).rounded())-3, top = Int((valid.max() ?? 65).rounded())+3
        let middle = (bottom+top)/2
        let lo = max(0,min(bottom,middle-9)), hi = min(127,max(top,middle+9))
        let row = plot.height/CGFloat(hi-lo+1)
        let y: (Float)->CGFloat = { plot.maxY-(CGFloat($0)-CGFloat(lo)+0.5)*row }
        let dx = plot.width/CGFloat(history.count)
        for n in lo...hi {
            let yy = y(Float(n))
            if [1,3,6,8,10].contains((n%12+12)%12) { s.fill(CGRect(x:plot.minX,y:yy-row/2,width:plot.width,height:row),FaceTone.base) }
            if row >= 6*k || n%12==0 {
                s.line([CGPoint(x:plot.minX,y:yy+row/2),CGPoint(x:plot.maxX,y:yy+row/2)],0.6*k,FaceTone.grid.alpha(n%12==0 ? 1 : 0.5))
                if (row >= 12*k && ![1,3,6,8,10].contains((n%12+12)%12)) || n%12==0 {
                    s.text(Self.noteName(n),CGPoint(x:plot.minX-5*k,y:yy+4*k),10*k,.regular,FaceTone.ink2,.right)
                }
            }
        }
        for i in 0...16 {
            let x = plot.minX+plot.width*CGFloat(i)/16
            s.line([CGPoint(x:x,y:plot.minY),CGPoint(x:x,y:plot.maxY)],0.7*k,FaceTone.grid.alpha(i%4==0 ? 1 : 0.5))
            if i%4==0 { s.text(i==16 ? "Now" : String(format:"%.1f s ago",Double(16-i)*0.375),CGPoint(x:x,y:plot.minY-7*k),10*k,.regular,FaceTone.ink2,i==16 ? .right : .left) }
        }
        // Harmonies underneath the orange lead. A contiguous pitch run is one rounded note
        // block; the unquantized measured pitch is the line through the lead, not an animation.
        hits.removeAll(keepingCapacity:true)
        let order = shape ? Array((2..<voices).reversed()) + [1] : [1]
        for v in order {
            let color = !shape && v == 1 ? accent : voiceColors[v]
            for run in Self.runs(samples,voice:v) {
                let yy = y(Float(run.pitch))
                let r = CGRect(x:plot.minX+CGFloat(run.first)*dx+0.5*k,y:yy-row*0.38,
                               width:max(2*k,CGFloat(run.last-run.first+1)*dx-1*k),height:max(3*k,row*0.76))
                let note = NoteHit(voice:v,pitch:run.pitch,first:history.serial+run.first,last:history.serial+run.last,rect:r)
                hits.append(note)
                let same = picked == (shape ? v : 1) && selected.map { old in old.voice == v && old.pitch == note.pitch && old.first <= note.last && old.last >= note.first } == true
                s.round(r,min(4*k,r.height/3),color.alpha(same ? 0.98 : v==1 ? 0.84 : 0.46),clip:plot)
                if same { s.roundEdge(r, min(4*k,r.height/3),max(1,1.5*k),FaceTone.ink) }
            }
        }
        // Show the detected input even when the wet lead is muted or the transform is
        // Whisper. The lead's trace is separate from that real input, not inferred from its
        // note blocks. A one-sample run gets a dot instead of an invisible one-point line.
        for traceVoice in (shape ? [0, 1] : [0]) {
            var line: [CGPoint] = [], lines: [[CGPoint]] = []
            for (j, frame) in samples.enumerated() {
                if frame[traceVoice].isFinite {
                    line.append(CGPoint(x:plot.minX+(CGFloat(j)+0.5)*dx,y:y(frame[traceVoice])))
                } else if !line.isEmpty { lines.append(line); line=[] }
            }
            if !line.isEmpty { lines.append(line) }
            let color = shape ? (traceVoice == 0 ? voiceColors[0] : FaceInk.rgb(255,206,37)) : FaceInk.rgb(255,117,84)
            s.lines(lines.filter { $0.count > 1 },1.5*k,color,round:true,clip:plot)
            for single in lines where single.count == 1 { s.dot(single[0], 3*k, color) }
        }
        if valid.isEmpty {
            let index = shape ? 1 : 3
            let level = inputStopped ? 0 : (feed.flatMap { $0.meters.indices.contains(index) ? $0.meters[index] : nil } ?? 0)
            let status = level > 0.0001 ? "Waiting for a stable pitch" : "Waiting for audio"
            s.text(status, CGPoint(x:plot.midX,y:plot.midY-12*k),15*k,.semibold,FaceTone.ink,.center)
            s.text("Play or sing a single pitched note", CGPoint(x:plot.midX,y:plot.midY+10*k),12*k,.regular,FaceTone.ink2,.center)
            s.text(shape ? "Tap Lead or a voice above for controls" : "Tap Target, Input or Bypass above for controls",
                   CGPoint(x:plot.midX,y:plot.midY+29*k),11*k,.regular,FaceTone.ink2,.center)
        }
        // Subtle voice keys keep every actual parameter available when the recording is silent.
        // The graph itself is pickable across a whole note block.
        let labels = shape ? ["Input / Out","Lead","Voice 1","Voice 2","Voice 3","Voice 4","Double"] : ["Input","Target","Bypass"]
        controls.removeAll(keepingCapacity:true)
        var nodes: [FaceNode] = []
        let slot = g.width/CGFloat(labels.count)
        for (i,label) in labels.enumerated() {
            let x = g.minX+slot*(CGFloat(i)+0.5)
            let color = !shape && i==1 ? accent : (i < voiceColors.count ? voiceColors[i] : accent)
            let index = shape ? (i==0 ? 6 : i-1) : (i==0 ? 1 : i==1 ? 0 : 2)
            let button = CGRect(x:g.minX+CGFloat(i)*slot,y:g.minY-5*k,width:slot,height:26*k)
            let on = !shape || !(1...4).contains(index) || p.on("shape.h\(index).on")
            s.text(label,CGPoint(x:x,y:g.minY+8*k),11*k,.medium,on ? color : FaceTone.ink3,.center)
            controls.append((button,index))
            let selectedRect = hits.first { note in
                (shape || index == 0) && picked == nodes.count && selected.map { old in old.voice == note.voice && old.pitch == note.pitch && old.first <= note.last && old.last >= note.first } == true
            }?.rect
            let at = selectedRect.map { CGPoint(x:$0.midX,y:$0.midY) } ?? CGPoint(x:x,y:g.minY+8*k)
            nodes.append(FaceNode(at:at,hud:index,ink:color,dim:!on,showsMarker:false))
        }
        return nodes
    }
}
