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
                if s.spatialSpectrum {
                    s.frequencySpectrum(points.map { CGPoint(x:$0.x,y:$0.top) }, plot: plot, k: k,
                                        fill: opacity*0.24, edge: opacity)
                } else {
                    s.band(points, accent.alpha(opacity*0.24), clip: plot)
                    s.line(points.map { CGPoint(x:$0.x,y:$0.top) }, 1.5*k, accent.alpha(opacity), clip: plot)
                }
            }
        }
        // The approved face is a waterfall of stacked spectra, not a heat map. A deeper,
        // older spectrum moves upward; each trace is an actual measured frequency slice.
        // Never synthesize gaps. Clip all curves to the display and group them into alpha bins.
        var layers = (0..<8).map { DrawLayer(accent.alpha(0.10+Double($0)*0.10),
                                               .stroke(width: max(0.55, 0.8*k), round: false), clip: plot) }
        var frequencyLayers = s.spatialSpectrum ? (0..<8).map { age in
            SpatialSpectrumInk.colors.map {
                DrawLayer($0.alpha(0.10+Double(age)*0.10), .stroke(width: max(0.55, 0.8*k), round: false), clip: plot)
            }
        } : []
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
            let ageBand = min(7, Int(age*8))
            if s.spatialSpectrum {
                for (ink, row) in SpatialSpectrumInk.segments(points, plot: plot) {
                    if let band = SpatialSpectrumInk.colors.firstIndex(of: ink) {
                        frequencyLayers[ageBand][band].lines.append(row)
                    }
                }
            } else {
                layers[ageBand].lines.append(points)
            }
        }
        if s.spatialSpectrum {
            for age in frequencyLayers { for layer in age where !layer.lines.isEmpty { s.shapes.add(layer) } }
        } else {
            for layer in layers { s.shapes.add(layer) }
        }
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
        selected = nil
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
    private var pitchAdvanced = false
    private static let pitchDetailCode = 700
    var tapCloses: Bool { true }
    func tapLocal(_ code: Int) {
        if !shape && code == Self.pitchDetailCode { pitchAdvanced.toggle() }
    }
    func tapHUD(at point: CGPoint, graph: CGRect, p: FaceParams) -> Int? {
        // PITCHLINE is a direct-control effect, not a clip-note editor or contextual HUD.
        guard shape else { return nil }
        // Lead drawn above harmonies. A note pick opens its voice controls, never a global
        // fake note edit: SHAPESHIFT transforms an incoming voice, it has no clip editor.
        if let note = hits.reversed().first(where: { $0.rect.insetBy(dx: -2, dy: -2).contains(point) }) {
            selected = note
            return max(0,note.voice-1)
        }
        selected = nil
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
        history = PitchFaceHistory(count: 120, channels: shape ? 6 : 3, stride: 4)
    }
    func titles(_ p: FaceParams) -> (String, String) { ("", "") }
    func hud(_ i: Int, _ p: FaceParams) -> FaceHUD {
        if !shape { return FaceHUD(title: "") }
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
        return FaceHUD(title:"Lead", chip:"shape.hmode",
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
        func valid(_ x: Float) -> Float { x.isFinite && x > 0 && x <= 127 ? x : .nan }
        if shape {
            guard meters.count > 7, meters[1] > 0.0001, meters[0] > 0 else { return Array(repeating: .nan, count: 6) }
            return [meters[0],meters[3],meters[4],meters[5],meters[6],meters[7]].map(valid)
        }
        guard meters.count > 7 else { return Array(repeating: .nan, count: 3) }
        let sung = meters[3] > 0.0001 ? valid(meters[0]) : .nan
        let target = sung.isFinite ? valid(meters[1]) : .nan
        let output = meters[7] > 0.0001 ? valid(meters[6]) : .nan
        return [sung, target, output]
    }
    var titleRoom: CGFloat { 12 }
    var axisRoom: CGFloat { shape ? 27 : 12 }
    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        if !shape { drawPitchLine(&s, g, k: k, p: p); return [] }
        let plot = CGRect(x:g.minX+31*k,y:g.minY+28*k,width:max(1,g.width-31*k),height:max(1,g.height-28*k))
        s.fill(plot, FaceTone.graph)
        if let f = feed, !inputStopped { history.push(version:f.history.version, values: Self.voiceValues(f.meters,shape:true)) }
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
        let order = Array((2..<voices).reversed()) + [1]
        for v in order {
            let color = voiceColors[v]
            for run in Self.runs(samples,voice:v) {
                let yy = y(Float(run.pitch))
                let r = CGRect(x:plot.minX+CGFloat(run.first)*dx+0.5*k,y:yy-row*0.38,
                               width:max(2*k,CGFloat(run.last-run.first+1)*dx-1*k),height:max(3*k,row*0.76))
                let note = NoteHit(voice:v,pitch:run.pitch,first:history.serial+run.first,last:history.serial+run.last,rect:r)
                hits.append(note)
                let same = picked == v && selected.map { old in old.voice == v && old.pitch == note.pitch && old.first <= note.last && old.last >= note.first } == true
                s.round(r,min(4*k,r.height/3),color.alpha(same ? 0.98 : v==1 ? 0.84 : 0.46),clip:plot)
                if same { s.roundEdge(r, min(4*k,r.height/3),max(1,1.5*k),FaceTone.ink) }
            }
        }
        // Show the detected input even when the wet lead is muted or the transform is
        // Whisper. The lead's trace is separate from that real input, not inferred from its
        // note blocks. A one-sample run gets a dot instead of an invisible one-point line.
        for traceVoice in [0, 1] {
            var line: [CGPoint] = [], lines: [[CGPoint]] = []
            for (j, frame) in samples.enumerated() {
                if frame[traceVoice].isFinite {
                    line.append(CGPoint(x:plot.minX+(CGFloat(j)+0.5)*dx,y:y(frame[traceVoice])))
                } else if !line.isEmpty { lines.append(line); line=[] }
            }
            if !line.isEmpty { lines.append(line) }
            let color = traceVoice == 0 ? voiceColors[0] : FaceInk.rgb(255,206,37)
            s.lines(lines.filter { $0.count > 1 },1.5*k,color,round:true,clip:plot)
            for single in lines where single.count == 1 { s.dot(single[0], 3*k, color) }
        }
        if valid.isEmpty {
            let index = 1
            let level = inputStopped ? 0 : (feed.flatMap { $0.meters.indices.contains(index) ? $0.meters[index] : nil } ?? 0)
            let status = level > 0.0001 ? "Waiting for a stable pitch" : "Waiting for audio"
            s.text(status, CGPoint(x:plot.midX,y:plot.midY-12*k),15*k,.semibold,FaceTone.ink,.center)
            s.text("Play or sing a single pitched note", CGPoint(x:plot.midX,y:plot.midY+10*k),12*k,.regular,FaceTone.ink2,.center)
            s.text("Tap Lead or a voice above for controls",
                   CGPoint(x:plot.midX,y:plot.midY+29*k),11*k,.regular,FaceTone.ink2,.center)
        }
        // Subtle voice keys keep every actual parameter available when the recording is silent.
        // The graph itself is pickable across a whole note block.
        let labels = ["Input / Out","Lead","Voice 1","Voice 2","Voice 3","Voice 4","Double"]
        controls.removeAll(keepingCapacity:true)
        var nodes: [FaceNode] = []
        let slot = g.width/CGFloat(labels.count)
        for (i,label) in labels.enumerated() {
            let x = g.minX+slot*(CGFloat(i)+0.5)
            let color = i < voiceColors.count ? voiceColors[i] : accent
            let index = i==0 ? 6 : i-1
            let button = CGRect(x:g.minX+CGFloat(i)*slot,y:g.minY-5*k,width:slot,height:26*k)
            let on = !(1...4).contains(index) || p.on("shape.h\(index).on")
            s.text(label,CGPoint(x:x,y:g.minY+8*k),11*k,.medium,on ? color : FaceTone.ink3,.center)
            controls.append((button,index))
            // The detected note may scroll away or disappear. Controls belong to the
            // voice function/key, not a transient note rectangle in the measured history.
            let at = CGPoint(x:x,y:g.minY+8*k)
            nodes.append(FaceNode(at:at,hud:index,ink:color,dim:!on,showsMarker:false))
        }
        return nodes
    }
}

// MARK: - PITCHLINE direct controls
//
// This face lives in the normal plug-in shell. It is intentionally not a note roll:
// the separate NOTES page edits recorded notes; here we tune the incoming voice.
// NativeFaceEngine uses the same parameter IDs, menus and begin/set/end transactions.

private extension VoicePitchFace {
    static let inputInk = FaceInk.rgb(255, 117, 84)
    static let outputInk = FaceInk.rgb(58, 229, 130)
    static let primaryKnobs: [FaceCtl] = [
        FaceCtl("pitchline.speed", "Retune speed", .ring),
        FaceCtl("pitchline.amount", "Amount", .ring),
        FaceCtl("pitchline.humanize", "Humanize", .ring),
        FaceCtl("pitchline.flex", "Flex tune", .ring),
        FaceCtl("pitchline.formant", "Formant shift", .ring),
        FaceCtl("pitchline.mix", "Mix", .ring)
    ]
    static let detailKnobs: [FaceCtl] = [
        FaceCtl("pitchline.vibrato", "Keep vibrato", .ring),
        FaceCtl("pitchline.detune", "Detune", .ring),
        FaceCtl("pitchline.transpose", "Transpose", .ring)
    ]

    func drawPitchLine(_ s: inout FaceScene, _ g: CGRect, k: CGFloat, p: FaceParams) {
        // Fixed control areas; the graph and readouts never move under a finger because
        // detector values or the target note changed. No additional animations or timers.
        let gap = min(5 * k, g.width / 80)
        let headerH = min(58 * k, g.height * 0.19)
        let switchesH = min(32 * k, g.height * 0.11)
        let controlsH = min(CGFloat(pitchAdvanced ? 143 : 126) * k, g.height * 0.36)
        let choiceRow = CGRect(x: g.minX, y: g.minY, width: g.width, height: headerH)
        let switchRow = CGRect(x: g.minX, y: choiceRow.maxY + gap, width: g.width, height: switchesH)
        let knobs = CGRect(x: g.minX, y: g.maxY - controlsH, width: g.width, height: controlsH)
        let live = CGRect(x: g.minX, y: switchRow.maxY + gap * 2, width: g.width,
                          height: max(1, knobs.minY - switchRow.maxY - gap * 3))
        let choices: [(String, String, CGFloat)] = [
            ("pitchline.root", "Key", 1),
            ("pitchline.scale", "Scale", 2),
            ("pitchline.range", "Voice", 1.5),
            ("pitchline.style", "Style", 1.25),
            ("pitchline.mode", "Mode", 1.7)
        ]
        let total = choices.reduce(CGFloat(0)) { $0 + $1.2 }
        let unit = max(1, (choiceRow.width - gap * CGFloat(choices.count - 1)) / total)
        var x = choiceRow.minX
        let classic = p.value("pitchline.style") >= 0.5
        for (id, title, weight) in choices {
            let r = CGRect(x: x, y: choiceRow.minY, width: unit * weight, height: choiceRow.height)
            let shown = id == "pitchline.mode" && classic ? "LIVE · Classic" : p.text(id)
            choice(&s, r, id: id, title: title, value: shown, k: k, p: p)
            x += r.width + gap
        }
        let switches: [(String, String)] = [
            ("pitchline.songkey", "Follow project key"), ("pitchline.learn", "Learn voice"),
            ("pitchline.formanton", classic ? "Formant · Modern only" : "Preserve formant")
        ]
        let switchUnit = max(1, (switchRow.width - gap * 3) / 4)
        for (i, item) in switches.enumerated() {
            let r = CGRect(x: switchRow.minX + CGFloat(i) * (switchUnit + gap), y: switchRow.minY,
                           width: switchUnit, height: switchRow.height)
            toggle(&s, r, id: item.0, title: item.1, k: k, p: p, available: item.0 != "pitchline.formanton" || !classic)
        }
        let detailKey = CGRect(x: switchRow.minX + 3 * (switchUnit + gap), y: switchRow.minY,
                              width: switchUnit, height: switchRow.height)
        s.round(detailKey, 5 * k, FaceTone.graph)
        s.roundEdge(detailKey, 5 * k, max(0.7, k), pitchAdvanced ? accent.alpha(0.7) : FaceTone.hudEdge)
        fitted(&s, pitchAdvanced ? "Basic controls" : "More controls", in: detailKey, size: 12 * k,
               weight: .medium, ink: FaceTone.ink)
        s.localKeys.append((detailKey, Self.pitchDetailCode))

        if let f = feed, !inputStopped {
            history.push(version: f.history.version, values: Self.voiceValues(f.meters, shape: false))
        }
        let measured = inputStopped ? [Float](repeating: .nan, count: 3) : Self.voiceValues(feed?.meters ?? [], shape: false)
        correctionMonitor(&s, live, k: k, values: measured)

        if pitchAdvanced {
            let topH = knobs.height * 0.62
            let top = CGRect(x: knobs.minX, y: knobs.minY, width: knobs.width, height: topH)
            knobRow(&s, top, controls: Self.detailKnobs, k: k, p: p)
            let bottom = CGRect(x: knobs.minX, y: top.maxY + gap, width: knobs.width,
                                height: max(1, knobs.maxY - top.maxY - gap))
            s.text("Pitch-class bypass", CGPoint(x: bottom.minX + gap, y: bottom.minY + min(12 * k, bottom.height * 0.26)),
                   min(11 * k, bottom.height * 0.28), .medium, FaceTone.ink2)
            let rowY = bottom.minY + min(16 * k, bottom.height * 0.32)
            let w = max(1, (bottom.width - gap * 11) / 12)
            let names = ["C","C♯","D","D♯","E","F","F♯","G","G♯","A","A♯","B"]
            for n in 0..<12 {
                let r = CGRect(x: bottom.minX + CGFloat(n) * (w + gap), y: rowY, width: w, height: max(1, bottom.maxY - rowY))
                toggle(&s, r, id: "pitchline.bypass\(n)", title: names[n], k: k, p: p)
            }
        } else {
            knobRow(&s, knobs, controls: Self.primaryKnobs, k: k, p: p)
        }
    }

    /// Flat, single-line choice rectangle. Long real scale/voice names fit their own column
    /// without truncation; the system menu still lists the complete choice vocabulary.
    func choice(_ s: inout FaceScene, _ r: CGRect, id: String, title: String, value: String, k: CGFloat, p: FaceParams) {
        s.round(r, 5 * k, FaceTone.graph)
        s.roundEdge(r, 5 * k, max(0.7, k), FaceTone.hudEdge)
        let labelRect = CGRect(x: r.minX + 6 * k, y: r.minY, width: max(1, r.width - 12 * k), height: r.height * 0.45)
        fitted(&s, title, in: labelRect, size: 11 * k, weight: .medium, ink: FaceTone.ink2, align: .left)
        let valueRect = CGRect(x: r.minX + 6 * k, y: labelRect.maxY, width: max(1, r.width - 23 * k), height: r.height * 0.52)
        fitted(&s, value, in: valueRect, size: 16 * k, weight: .semibold, ink: FaceTone.ink, align: .left)
        let c = CGPoint(x: r.maxX - 10 * k, y: valueRect.midY)
        s.line([CGPoint(x: c.x - 3 * k, y: c.y - 2 * k), CGPoint(x: c.x, y: c.y + 1 * k),
                CGPoint(x: c.x + 3 * k, y: c.y - 2 * k)], max(0.8, 1.2 * k), FaceTone.ink2)
        if p.has(id) { s.choiceKeys.append((r, id)) }
    }

    func toggle(_ s: inout FaceScene, _ r: CGRect, id: String, title: String, k: CGFloat,
                p: FaceParams, available: Bool = true) {
        let active = p.on(id) && available
        s.round(r, 4 * k, active ? accent.alpha(0.22) : FaceTone.graph)
        s.roundEdge(r, 4 * k, max(0.7, k), active ? accent.alpha(0.8) : FaceTone.hudEdge)
        fitted(&s, title, in: r.insetBy(dx: min(4 * k, r.width * 0.1), dy: 0), size: 12 * k,
               weight: active ? .semibold : .medium, ink: available ? FaceTone.ink : FaceTone.ink3)
        // In Classic mode the saved formant control is retained but the DSP doesn't use it.
        // Expose the actual switch again as soon as the user selects Modern.
        if p.has(id) && available { s.toggleKeys.append((r, id)) }
    }

    func knobRow(_ s: inout FaceScene, _ r: CGRect, controls: [FaceCtl], k: CGFloat, p: FaceParams) {
        s.fill(r, FaceTone.graph)
        let w = r.width / CGFloat(controls.count)
        let classic = p.value("pitchline.style") >= 0.5
        for (i, ctl) in controls.enumerated() {
            let cell = CGRect(x: r.minX + CGFloat(i) * w, y: r.minY, width: w, height: r.height)
            let label = CGRect(x: cell.minX + 3 * k, y: cell.minY, width: max(1, w - 6 * k), height: cell.height * 0.25)
            let inClassic = classic && (ctl.id == "pitchline.flex" || ctl.id == "pitchline.formant")
            let unavailable = inClassic || (ctl.id == "pitchline.formant" && !p.on("pitchline.formanton"))
            fitted(&s, ctl.label, in: label, size: 12 * k, weight: .medium, ink: unavailable ? FaceTone.ink3 : FaceTone.ink2)
            let radius = max(1, min(31 * k, min(w * 0.40, cell.height * 0.33)))
            let c = CGPoint(x: cell.midX, y: cell.midY + cell.height * 0.1)
            let a0 = Double.pi * 0.77, a1 = Double.pi * 2.23
            let normalized = p.norm(ctl.id)
            let t = normalized.isFinite ? min(max(normalized, 0), 1) : 0
            let end = a0 + (a1 - a0) * t
            s.line(FaceGeometry.arc(c, radius, from: a0, to: a1), max(1.3, 3 * k), FaceTone.grid)
            s.line(FaceGeometry.arc(c, radius, from: a0, to: end), max(1.3, 3 * k), accent.alpha(unavailable ? 0.28 : 1))
            let value = CGRect(x: c.x-radius*0.82, y: c.y-radius*0.56, width: radius*1.64, height: radius*1.12)
            let unit = ctl.id == "pitchline.detune" ? " ¢" :
                (ctl.id == "pitchline.formant" || ctl.id == "pitchline.transpose" ? " st" : "")
            let readout = p.text(ctl.id)
            fitted(&s, readout + unit, in: value, size: 15 * k, weight: .semibold,
                   ink: unavailable ? FaceTone.ink3 : FaceTone.ink)
            if p.has(ctl.id) && !unavailable { s.controlKeys.append((cell, ctl)) }
        }
    }

    /// Current note heads and a measured cents history, never an editable piano-roll. Only
    /// the input and post-insert output detector draw traces. The target is the center line.
    func correctionMonitor(_ s: inout FaceScene, _ r: CGRect, k: CGFloat, values: [Float]) {
        s.fill(r, FaceTone.graph)
        let noteHeight = min(66 * k, r.height * 0.43)
        let readouts: [(String, FaceInk)] = [("Input", Self.inputInk), ("Target", accent), ("Output", Self.outputInk)]
        let w = r.width / 3
        for (i, item) in readouts.enumerated() {
            let cell = CGRect(x: r.minX + CGFloat(i) * w, y: r.minY, width: w, height: noteHeight)
            let nameRect = CGRect(x: cell.minX, y: cell.minY, width: w, height: cell.height * 0.35)
            let noteRect = CGRect(x: cell.minX, y: nameRect.maxY, width: w, height: cell.height * 0.65)
            fitted(&s, item.0, in: nameRect, size: 11 * k, weight: .medium, ink: item.1)
            let value = values[i]
            let note = value.isFinite ? Self.noteName(Int(value.rounded())) : "—"
            fitted(&s, note, in: noteRect, size: 29 * k, weight: .semibold, ink: value.isFinite ? item.1 : FaceTone.ink3)
        }

        let margin = min(50 * k, r.width * 0.13)
        let plot = CGRect(x: r.minX + margin, y: r.minY + noteHeight + 3 * k,
                          width: max(1, r.width - margin - 9 * k),
                          height: max(1, r.height - noteHeight - 9 * k))
        let axis = [("+100¢", plot.minY), ("0¢", plot.midY), ("−100¢", plot.maxY)]
        for (label, y) in axis {
            s.line([CGPoint(x: plot.minX, y: y), CGPoint(x: plot.maxX, y: y)], max(0.7, k),
                   label == "0¢" ? accent.alpha(0.5) : FaceTone.grid, clip: plot)
            s.text(label, CGPoint(x: plot.minX - 4 * k, y: y + 3 * k), 9 * k, .regular, FaceTone.ink2, .right)
        }
        let samples = history.samples
        let dx = plot.width / CGFloat(max(1, samples.count - 1))
        let traces: [(Int, FaceInk)] = [(0, Self.inputInk), (2, Self.outputInk)]
        for (voice, ink) in traces {
            var line: [CGPoint] = [], lines: [[CGPoint]] = []
            for (i, frame) in samples.enumerated() {
                if frame[voice].isFinite, frame[1].isFinite {
                    let cents = CGFloat((frame[voice] - frame[1]) * 100)
                    let y = plot.midY - min(max(cents / 100, -1), 1) * plot.height / 2
                    line.append(CGPoint(x: plot.minX + dx * CGFloat(i), y: y))
                } else if !line.isEmpty {
                    lines.append(line); line = []
                }
            }
            if !line.isEmpty { lines.append(line) }
            s.lines(lines.filter { $0.count > 1 }, max(1, 1.4 * k), ink, round: true, clip: plot)
            for single in lines where single.count == 1 { s.dot(single[0], 2 * k, ink) }
        }
        if !values[0].isFinite {
            let meters = feed?.meters ?? []
            let level = !inputStopped && meters.indices.contains(3) ? meters[3] : 0
            let prompt = level > 0.0001 ? "Waiting for a stable pitch" : "Waiting for audio"
            fitted(&s, prompt, in: plot.insetBy(dx: 3 * k, dy: 2 * k), size: 14 * k, weight: .medium, ink: FaceTone.ink)
        }
    }

    func fitted(_ s: inout FaceScene, _ text: String, in r: CGRect, size: CGFloat,
                weight: FaceWeight, ink: FaceInk, align: FaceAlign = .center) {
        guard r.width > 0, r.height > 0 else { return }
        let fit = min(size, min(r.height * 0.78, size * r.width / max(1, FaceMetrics.width(text, size, bold: weight == .bold || weight == .semibold))))
        let x = align == .left ? r.minX : align == .right ? r.maxX : r.midX
        s.text(text, CGPoint(x: x, y: r.midY + fit * 0.33), fit, weight, ink, align)
    }
}
