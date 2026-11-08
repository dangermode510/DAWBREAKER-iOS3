// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The kit effects: definitions, main-thread designs and displays
//
// DSP in Engine/Kit/EQDSP.swift, TimeFXDSP.swift, DynamicsFXDSP.swift. Each is a regular
// stock Audio FX (Quick Track's Audio FX slots, its own window), never 500-series. TRUEPHASE EQ,
// MIRROR EQ and FINISHER draw their own face (UI/EffectFaces.swift); the rest use KitFace.

enum KitEffects {
    static let all: [KitDefinition] = [truePhase, mirror, quadPress, halo, tapGrid, offset, mangle, finisher]

    // MARK: TRUEPHASE EQ

    static let truePhase: KitDefinition = {
        var sections: [KitSection] = []
        for b in 1...TruePhaseEQ.bandCount {
            let kind = TruePhaseEQ.kinds[b - 1]
            let gain: KitControl = b == 1 || b == 8 ? .stepKnob("truephase.gain\(b)") : .knob("truephase.gain\(b)")
            sections.append(KitSection("\(b) · \(kind)", [.toggle("truephase.on\(b)"), .knob("truephase.freq\(b)"), gain, .knob("truephase.q\(b)")]))
        }
        sections.append(KitSection("OUTPUT", [.keys("truephase.view"), .big("truephase.output")]))
        let d = KitDefinition(typeID: "danger.truephase", name: "TRUEPHASE EQ",
                              subtitle: "Linear-phase 8-band EQ · no phase shift", kind: .audioEffect, category: .eq,
                              tags: ["eq", "linear phase", "linear", "phase", "mastering", "equalizer", "parametric", "fir"],
                              params: TruePhaseEQ.params, sections: sections, effect: { TruePhaseDSP() })
        d.accent = Color(red: 0.45, green: 0.80, blue: 0.95)
        d.display = KitDisplay(height: 230) { AnyView(KitEQDisplay(instance: $0, mode: .truePhase)) }
        d.face = { InstrumentFaces.truePhase($0) }
        d.onChange = { inst in
            let v = inst.playingValues
            let rate = inst.sampleRate
            inst.design(v.map { String($0) }.joined(separator: ",") + "@\(rate)") { TruePhaseEQ.kernel(v, sampleRate: rate) }
        }
        return d
    }()

    // MARK: MIRROR EQ

    static let mirror: KitDefinition = {
        let d = KitDefinition(typeID: "danger.mirror", name: "MIRROR EQ",
                              subtitle: "Match the tone of a reference · linear phase", kind: .audioEffect, category: .eq,
                              tags: ["match", "match eq", "reference", "copy eq", "fingerprint", "eq", "mastering", "tone match"],
                              params: MirrorEQ.params,
                              sections: [KitSection("LEARN", [.keys("mirror.learn"), .toggle("mirror.on")]),
                                         KitSection("CURVE", [.big("mirror.amount"), .knob("mirror.smooth"), .knob("mirror.range")]),
                                         KitSection("LIMITS", [.knob("mirror.lowcut"), .knob("mirror.highcut")]),
                                         KitSection("OUTPUT", [.big("mirror.output")])],
                              effect: { MirrorDSP() })
        d.accent = Color(red: 0.75, green: 0.62, blue: 0.98)
        d.takesAudio = true
        d.display = KitDisplay(height: 230) { AnyView(KitEQDisplay(instance: $0, mode: .mirror)) }
        d.face = { InstrumentFaces.mirror($0) }
        d.onImport = { inst, file, name in
            inst.model.status = "Reading \(name)…"
            let url = QuickSamplerHost.audioFolder.appendingPathComponent(file)
            let rate = inst.sampleRate
            DispatchQueue.global(qos: .userInitiated).async { [weak inst] in
                let buffer = AudioClipStore.decode(url, to: rate)
                let spectrum = buffer.map { MirrorEQ.spectrum(left: $0.left, right: $0.right, frames: $0.frames, sampleRate: rate) }
                DispatchQueue.main.async {
                    guard let inst else { return }
                    guard let spectrum, !spectrum.isEmpty else { inst.model.status = "Couldn't read \(name)"; return }
                    inst.model.setMany("reference") { _, x in
                        x.numbers["reference"] = spectrum
                        x.strings["referenceName"] = name
                    }
                    inst.model.status = "Reference: \(name)"
                }
            }
        }
        d.onChange = { inst in
            let learn = Int(inst.model.value("mirror.learn").rounded())
            let was = inst.cache["learning"] as? Int ?? 0
            inst.cache["learning"] = learn
            // LEARN switched off (or to the other side): keep what was heard.
            if was != 0 && was != learn, let dsp = inst.processor?.dsp as? MirrorDSP {
                let heard = dsp.analyser.average
                if !heard.isEmpty {
                    let key = was == 1 ? "reference" : "current"
                    DispatchQueue.main.async {
                        inst.model.setMany("learn \(key)") { _, x in
                            x.numbers[key] = heard
                            if key == "reference" { x.strings["referenceName"] = "Learned from input" }
                        }
                        inst.model.status = key == "reference" ? "Reference learned" : "Current sound learned"
                    }
                }
            }
            let v = inst.playingValues
            let ix = MirrorEQ.ix
            let ref = inst.model.extras.numbers["reference"] ?? [], cur = inst.model.extras.numbers["current"] ?? []
            let on = v[ix["mirror.on"]] >= 0.5
            let curve = on ? MirrorEQ.curve(reference: ref, current: cur, amount: v[ix["mirror.amount"]], smoothing: v[ix["mirror.smooth"]],
                                            range: v[ix["mirror.range"]], low: v[ix["mirror.lowcut"]], high: v[ix["mirror.highcut"]])
                           : [Double](repeating: 0, count: MirrorEQ.bands)
            inst.cache["curve"] = curve
            let rate = inst.sampleRate
            inst.design(curve.map { String(format: "%.3f", $0) }.joined(separator: ",") + "@\(rate)") { MirrorEQ.kernel(curve: curve, sampleRate: rate) }
        }
        return d
    }()

    // MARK: QUADPRESS

    static let quadPress: KitDefinition = {
        let names = ["LOW", "LO-MID", "HI-MID", "HIGH"]
        var sections: [KitSection] = [KitSection("CROSSOVERS", [.knob("quadpress.x1"), .knob("quadpress.x2"), .knob("quadpress.x3")])]
        for b in 1...4 {
            sections.append(KitSection(names[b - 1], [.big("quadpress.thresh\(b)"), .knob("quadpress.ratio\(b)"), .knob("quadpress.attack\(b)"),
                                                       .knob("quadpress.release\(b)"), .knob("quadpress.expand\(b)"), .knob("quadpress.gain\(b)"),
                                                       .toggle("quadpress.solo\(b)"), .toggle("quadpress.bypass\(b)")]))
        }
        sections.append(KitSection("OUTPUT", [.keys("quadpress.detect"), .knob("quadpress.mix"), .big("quadpress.output")]))
        let d = KitDefinition(typeID: "danger.quadpress", name: "QUADPRESS",
                              subtitle: "Four-band compressor / expander", kind: .audioEffect, category: .dynamics,
                              tags: ["multiband", "multi band", "compressor", "4 band", "four band", "expander", "dynamics", "mastering"],
                              params: QuadPress.params, sections: sections, effect: { QuadPressDSP() })
        d.accent = Color(red: 0.98, green: 0.55, blue: 0.35)
        d.display = KitDisplay(height: 190) { AnyView(QuadPressDisplay(instance: $0)) }
        return d
    }()

    // MARK: HALO

    static let halo: KitDefinition = {
        let d = KitDefinition(typeID: "danger.halo", name: "HALO",
                              subtitle: "Algorithmic reverb · decay shaping by frequency", kind: .audioEffect, category: .reverb,
                              tags: ["reverb", "hall", "room", "plate", "cathedral", "ambience", "space", "algorithmic", "freeze", "verb"],
                              params: Halo.params,
                              sections: [KitSection("SPACE", [.stepKnob("halo.room"), .knob("halo.predelay"), .big("halo.decay"), .knob("halo.size")]),
                                         KitSection("CHARACTER", [.knob("halo.attack"), .knob("halo.density"), .knob("halo.early"), .knob("halo.width")]),
                                         KitSection("DECAY SHAPE", [.knob("halo.lowmult"), .knob("halo.lowfreq"), .knob("halo.highmult"), .knob("halo.highfreq")]),
                                         KitSection("MOTION", [.knob("halo.moddepth"), .knob("halo.modrate")]),
                                         KitSection("OUTPUT", [.knob("halo.lowcut"), .knob("halo.highcut"), .toggle("halo.freeze"), .big("halo.mix")])],
                              effect: { HaloDSP() })
        d.accent = Color(red: 0.98, green: 0.45, blue: 0.75)
        d.display = KitDisplay(height: 190) { AnyView(HaloDisplay(instance: $0)) }
        return d
    }()

    // MARK: TAPGRID

    static let tapGrid: KitDefinition = {
        let d = KitDefinition(typeID: "danger.tapgrid", name: "TAPGRID",
                              subtitle: "Multi-tap delay · 26 taps with tone, pitch and pan", kind: .audioEffect, category: .delay,
                              tags: ["delay", "multi tap", "multitap", "taps", "echo", "rhythmic", "pitch", "designer", "pattern"],
                              params: TapGrid.params,
                              sections: [KitSection("TAPS", [.knob("tapgrid.taps"), .toggle("tapgrid.sync"), .stepKnob("tapgrid.grid")]),
                                         KitSection("FEEDBACK", [.big("tapgrid.feedback"), .knob("tapgrid.fbtap")]),
                                         KitSection("OUTPUT", [.knob("tapgrid.lowcut"), .knob("tapgrid.highcut"), .big("tapgrid.mix")])],
                              effect: { TapGridDSP() })
        d.accent = Color(red: 0.40, green: 0.90, blue: 0.60)
        d.display = KitDisplay(height: 300) { AnyView(TapGridDisplay(instance: $0)) }
        return d
    }()

    // MARK: OFFSET

    static let offset: KitDefinition = {
        let d = KitDefinition(typeID: "danger.offset", name: "OFFSET",
                              subtitle: "Sample delay per side · phase and swap", kind: .audioEffect, category: .utility,
                              tags: ["sample delay", "delay", "samples", "align", "phase", "haas", "nudge", "time align", "offset"],
                              params: Offset.params,
                              sections: [KitSection("LEFT", [.big("offset.left"), .toggle("offset.flipL")]),
                                         KitSection("RIGHT", [.big("offset.right"), .toggle("offset.flipR")]),
                                         KitSection("CHANNELS", [.toggle("offset.link"), .toggle("offset.swap"), .knob("offset.output")])],
                              effect: { OffsetDSP() })
        d.accent = Color(red: 0.85, green: 0.85, blue: 0.40)
        d.display = KitDisplay(height: 64) { AnyView(OffsetDisplay(instance: $0)) }
        d.onChange = { inst in
            // LINK: the other side follows the side that moved.
            let l = inst.model.value("offset.left"), r = inst.model.value("offset.right")
            let lastL = inst.cache["l"] as? Double ?? l, lastR = inst.cache["r"] as? Double ?? r
            inst.cache["l"] = l; inst.cache["r"] = r
            guard inst.model.value("offset.link") >= 0.5, l != r else { return }
            let follow = l != lastL ? l : (r != lastR ? r : l)
            DispatchQueue.main.async { inst.model.setMany("link") { v, _ in v[Offset.left] = follow; v[Offset.right] = follow } }
        }
        return d
    }()

    // MARK: MANGLE

    static let mangle: KitDefinition = {
        let d = KitDefinition(typeID: "danger.mangle", name: "MANGLE",
                              subtitle: "Drive, filter, squash and thump in one box", kind: .audioEffect, category: .distortion,
                              tags: ["distortion", "multi effect", "filter", "fuzz", "bitcrush", "fold", "compressor", "phat", "lfo", "wobble", "fat"],
                              params: Mangle.params,
                              sections: [KitSection("DRIVE", [.keys("mangle.drive"), .big("mangle.amount"), .knob("mangle.tone")]),
                                         KitSection("FILTER", [.keys("mangle.mode"), .big("mangle.cutoff"), .knob("mangle.reso")]),
                                         KitSection("ENVELOPE", [.knob("mangle.envamt"), .knob("mangle.envatk"), .knob("mangle.envrel")]),
                                         KitSection("LFO", [.knob("mangle.lfoamt"), .knob("mangle.lforate"), .toggle("mangle.lfosync"),
                                                            .stepKnob("mangle.lfodiv"), .stepKnob("mangle.lfoshape")]),
                                         KitSection("WEIGHT", [.knob("mangle.squash"), .knob("mangle.thump")]),
                                         KitSection("OUTPUT", [.keys("mangle.order"), .knob("mangle.mix"), .big("mangle.output")])],
                              effect: { MangleDSP() })
        d.accent = Color(red: 0.98, green: 0.35, blue: 0.30)
        d.display = KitDisplay(height: 150) { AnyView(MangleDisplay(instance: $0)) }
        return d
    }()

    // MARK: FINISHER

    static let finisher: KitDefinition = {
        var eq: [KitControl] = [.big("finisher.eqamount")]
        for i in 1...6 { eq.append(.knob("finisher.eq\(i)")) }
        let d = KitDefinition(typeID: "danger.finisher", name: "FINISHER",
                              subtitle: "Mastering assistant · listens, then sets EQ, glue and loudness", kind: .audioEffect, category: .dynamics,
                              tags: ["mastering", "master", "assistant", "loudness", "lufs", "limiter", "finish", "polish", "auto"],
                              params: Finisher.params,
                              sections: [KitSection("LISTEN", [.toggle("finisher.analyze"), .keys("finisher.target")]),
                                         KitSection("CHARACTER", [.keys("finisher.character")]),
                                         KitSection("TONE", eq),
                                         KitSection("DYNAMICS · SPACE", [.knob("finisher.glue"), .knob("finisher.width")]),
                                         KitSection("OUTPUT", [.big("finisher.gain"), .knob("finisher.ceiling"), .toggle("finisher.on")])],
                              effect: { FinisherDSP() })
        d.accent = Color(red: 0.95, green: 0.80, blue: 0.35)
        d.display = KitDisplay(height: 170) { AnyView(FinisherDisplay(instance: $0)) }
        d.face = { InstrumentFaces.finisher($0) }
        d.onChange = { inst in
            let listening = inst.model.value("finisher.analyze") >= 0.5
            let was = inst.cache["listening"] as? Bool ?? false
            inst.cache["listening"] = listening
            if listening && !was { inst.model.status = "Listening… play the loudest part of the song" }
            guard was && !listening, let dsp = inst.processor?.dsp as? FinisherDSP else { return }
            let heard = dsp.heard()
            guard heard.lufs > -70 else { inst.model.status = "Nothing heard: play the song while LISTEN is on"; return }
            let character = Int(inst.model.value("finisher.character").rounded())
            let target = Int(inst.model.value("finisher.target").rounded())
            let s = Finisher.settings(spectrum: heard.spectrum, integratedLUFS: heard.lufs, character: character, target: target)
            DispatchQueue.main.async {
                inst.model.setMany("finish") { v, _ in
                    for i in 0..<6 { v[Finisher.eq1 + i] = s.eq[i] }
                    v[Finisher.gain] = s.gain
                }
                inst.model.status = String(format: "Heard %.1f LUFS · gain %+.1f dB", heard.lufs, s.gain)
            }
        }
        return d
    }()
}

// MARK: - Displays

/// TRUEPHASE: the curve with a draggable point per band. MIRROR: reference, current and the
/// match curve.
struct KitEQDisplay: View {
    enum Mode { case truePhase, mirror }
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    let mode: Mode
    @ObservedObject private var model: KitModel
    @State private var dragging: Int? = nil

    init(instance: KitInstance, mode: Mode) {
        self.instance = instance
        self.mode = mode
        _model = ObservedObject(wrappedValue: instance.model)
    }

    var body: some View {
        GeometryReader { g in
            let size = g.size
            ZStack {
                KitFrequencyGrid(dbRange: 24)
                if mode == .mirror || model.value("truephase.view") >= 0.5 {
                    KitSpectrumView(instance: instance)
                }
                Canvas { ctx, sz in
                    if mode == .truePhase { drawTruePhase(ctx, sz) } else { drawMirror(ctx, sz) }
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(size))
        }
    }

    private func curvePath(_ sz: CGSize, _ db: (Double) -> Double) -> Path {
        var p = Path()
        let n = 160
        for i in 0..<n {
            let x = CGFloat(i) / CGFloat(n - 1) * sz.width
            let y = KitPlot.y(max(-30, min(30, db(KitPlot.hz(x, sz.width)))), sz.height, range: 24)
            if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
        }
        return p
    }

    private func drawTruePhase(_ ctx: GraphicsContext, _ sz: CGSize) {
        let v = model.values
        let rate = instance.sampleRate
        let accent = instance.definition.accent
        ctx.stroke(curvePath(sz) { TruePhaseEQ.db(at: $0, v, sampleRate: rate) }, with: .color(accent), lineWidth: 2)
        for b in 0..<TruePhaseEQ.bandCount {
            let n = b + 1
            let on = v[TruePhaseEQ.ix["truephase.on\(n)"]] >= 0.5
            let f = v[TruePhaseEQ.ix["truephase.freq\(n)"]]
            let gdb = (b == 0 || b == 7) ? 0 : v[TruePhaseEQ.ix["truephase.gain\(n)"]]
            let pt = CGPoint(x: KitPlot.x(f, sz.width), y: KitPlot.y(gdb, sz.height, range: 24))
            let r: CGFloat = dragging == b ? 9 : 7
            ctx.fill(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: 2 * r, height: 2 * r)),
                     with: .color(on ? accent : palette.textDisabled))
            ctx.draw(Text("\(n)").font(Hardware.label(8)).foregroundColor(palette.well), at: pt)
        }
    }

    private func drawMirror(_ ctx: GraphicsContext, _ sz: CGSize) {
        let x = model.extras.numbers
        func line(_ s: [Double]?, _ color: Color) {
            guard let s, s.count == MirrorEQ.bands else { return }
            let db = s.map { 10 * log10(max($0, 1e-20)) }
            let mean = db.reduce(0, +) / Double(db.count)
            ctx.stroke(curvePath(sz) { KitEQGrid.lookup(db.map { $0 - mean }, hz: $0) * 0.5 }, with: .color(color), lineWidth: 1.2)
        }
        line(x["reference"], Color(red: 0.45, green: 0.80, blue: 0.95).opacity(0.8))
        line(x["current"], palette.textSecondary)
        if let curve = instance.cache["curve"] as? [Double] {
            ctx.stroke(curvePath(sz) { KitEQGrid.lookup(curve, hz: $0) }, with: .color(instance.definition.accent), lineWidth: 2.2)
        }
        let name = model.extras.strings["referenceName"] ?? "No reference: LEARN REFERENCE, or import / drop a file"
        ctx.draw(Text("REFERENCE  \(name)").font(Hardware.label(8)).foregroundColor(palette.textSecondary), at: CGPoint(x: 6, y: 8), anchor: .leading)
        ctx.draw(Text(x["current"] == nil ? "CURRENT  learn it with LEARN CURRENT" : "CURRENT  learned")
                    .font(Hardware.label(8)).foregroundColor(palette.textSecondary), at: CGPoint(x: 6, y: 20), anchor: .leading)
    }

    private func dragGesture(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard mode == .truePhase else { return }
                let m = instance.model
                if dragging == nil {
                    // The nearest band point picks up.
                    var best = 0, bestD = CGFloat.greatestFiniteMagnitude
                    for b in 0..<TruePhaseEQ.bandCount {
                        let n = b + 1
                        let f = m.value("truephase.freq\(n)")
                        let gdb = (b == 0 || b == 7) ? 0 : m.value("truephase.gain\(n)")
                        let p = CGPoint(x: KitPlot.x(f, size.width), y: KitPlot.y(gdb, size.height, range: 24))
                        let d = hypot(p.x - g.startLocation.x, p.y - g.startLocation.y)
                        if d < bestD { bestD = d; best = b }
                    }
                    guard bestD < 40 else { return }
                    dragging = best
                    m.beginGesture()
                    if m.value("truephase.on\(best + 1)") < 0.5 { m.set("truephase.on\(best + 1)", 1) }
                }
                guard let b = dragging else { return }
                let n = b + 1
                m.set("truephase.freq\(n)", KitPlot.hz(g.location.x, size.width))
                if b != 0 && b != 7 { m.set("truephase.gain\(n)", KitPlot.db(g.location.y, size.height, range: 24)) }
            }
            .onEnded { _ in
                if dragging != nil { instance.model.endGesture() }
                dragging = nil
            }
    }
}

/// QUADPRESS: the four bands across the spectrum, each with its gain-reduction bar.
private struct QuadPressDisplay: View {
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @ObservedObject private var model: KitModel
    @StateObject private var meters: KitPoll<[Float]>

    init(instance: KitInstance) {
        self.instance = instance
        _model = ObservedObject(wrappedValue: instance.model)
        _meters = StateObject(wrappedValue: KitPoll([Float](repeating: 0, count: 8)) { [weak instance] in
            guard let m = instance?.mailbox.readMeters() else { return [] }
            return Array(m[0..<8]).map { ($0 * 4).rounded() / 4 }
        })
    }

    var body: some View {
        ZStack {
            KitFrequencyGrid(dbRange: 24)
            KitSpectrumView(instance: instance)
            Canvas { ctx, sz in
                let (f1, f2, f3) = QuadPress.crossovers(model.value("quadpress.x1"), model.value("quadpress.x2"), model.value("quadpress.x3"))
                let edges = [20.0, f1, f2, f3, 20_000]
                let accent = instance.definition.accent
                for b in 0..<4 {
                    let x0 = KitPlot.x(edges[b], sz.width), x1 = KitPlot.x(edges[b + 1], sz.width)
                    let gr = meters.value.count > b ? CGFloat(-meters.value[b]) : 0
                    let h = min(gr / 24, 1) * (sz.height - 20)
                    let rect = CGRect(x: x0 + 4, y: 14, width: max(x1 - x0 - 8, 2), height: h)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(accent.opacity(0.55)))
                    let name = ["LOW", "LO-MID", "HI-MID", "HIGH"][b]
                    ctx.draw(Text(String(format: "%@  %.1f dB", name, -Double(gr))).font(Hardware.label(8)).foregroundColor(palette.textPrimary),
                             at: CGPoint(x: (x0 + x1) / 2, y: 7))
                    if b > 0 {
                        var p = Path(); p.move(to: CGPoint(x: x0, y: 0)); p.addLine(to: CGPoint(x: x0, y: sz.height))
                        ctx.stroke(p, with: .color(accent), lineWidth: 1.5)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}

/// HALO: decay time across the frequencies (the DECAY SHAPE), soft-coloured.
private struct HaloDisplay: View {
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @ObservedObject private var model: KitModel

    init(instance: KitInstance) {
        self.instance = instance
        _model = ObservedObject(wrappedValue: instance.model)
    }

    var body: some View {
        ZStack {
            KitFrequencyGrid(dbRange: 24)
            KitSpectrumView(instance: instance)
            Canvas { ctx, sz in
                let decay = model.value("halo.decay")
                let maxT = max(decay * max(model.value("halo.lowmult"), 1) * 1.2, 1)
                var p = Path()
                p.move(to: CGPoint(x: 0, y: sz.height))
                let n = 120
                for i in 0..<n {
                    let x = CGFloat(i) / CGFloat(n - 1) * sz.width
                    let t = Halo.decayAt(KitPlot.hz(x, sz.width), decay: decay, lowMult: model.value("halo.lowmult"), lowFreq: model.value("halo.lowfreq"),
                                         highMult: model.value("halo.highmult"), highFreq: model.value("halo.highfreq"))
                    p.addLine(to: CGPoint(x: x, y: sz.height - CGFloat(t / maxT) * (sz.height - 18)))
                }
                p.addLine(to: CGPoint(x: sz.width, y: sz.height))
                p.closeSubpath()
                let colors = [Color(red: 0.98, green: 0.45, blue: 0.75), Color(red: 0.60, green: 0.45, blue: 0.98), Color(red: 0.35, green: 0.80, blue: 0.95)]
                ctx.fill(p, with: .linearGradient(Gradient(colors: colors.map { $0.opacity(0.55) }), startPoint: .zero, endPoint: CGPoint(x: sz.width, y: 0)))
                ctx.stroke(p, with: .color(instance.definition.accent), lineWidth: 1.5)
                let room = Halo.rooms[min(max(Int(model.value("halo.room").rounded()), 0), Halo.rooms.count - 1)]
                ctx.draw(Text(String(format: "%@ · %.2f s", room, decay)).font(Hardware.label(10)).foregroundColor(palette.textPrimary),
                         at: CGPoint(x: 8, y: 10), anchor: .leading)
                if model.value("halo.freeze") >= 0.5 {
                    ctx.draw(Text("FROZEN").font(Hardware.label(10)).foregroundColor(instance.definition.accent), at: CGPoint(x: sz.width - 8, y: 10), anchor: .trailing)
                }
            }
            .allowsHitTesting(false)
        }
    }
}

/// TAPGRID: the taps on a time line (drag a tap: sideways = time, up / down = level; tap one
/// to select it), and the selected tap's own knobs.
private struct TapGridDisplay: View {
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @ObservedObject private var model: KitModel
    @StateObject private var meters: KitPoll<[Float]>
    @State private var dragging: Int? = nil

    init(instance: KitInstance) {
        self.instance = instance
        _model = ObservedObject(wrappedValue: instance.model)
        _meters = StateObject(wrappedValue: KitPoll([Float](repeating: 0, count: TapGrid.maxTaps)) { [weak instance] in
            guard let m = instance?.mailbox.readMeters() else { return [] }
            return Array(m[0..<TapGrid.maxTaps]).map { ($0 * 50).rounded() / 50 }
        })
    }

    private var count: Int { Int(model.value("tapgrid.taps").rounded()) }
    private var selected: Int { min(max(Int(model.value("tapgrid.selected").rounded()), 1), count) }
    private var span: Double {
        var m = 500.0
        for t in 1...count { m = max(m, model.value("tapgrid.time\(t)")) }
        return min(TapGrid.maxMs, m * 1.15)
    }

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { g in
                let sz = g.size
                Canvas { ctx, size in
                    let accent = instance.definition.accent
                    // Grid lines when synced.
                    if model.value("tapgrid.sync") >= 0.5 {
                        let step = TapGrid.gridBeats[Int(model.value("tapgrid.grid").rounded())] * 60_000 / ModuleClock.tempo
                        var t = step
                        while t < span {
                            let x = CGFloat(t / span) * size.width
                            var p = Path(); p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height))
                            ctx.stroke(p, with: .color(palette.gridLine), lineWidth: 1)
                            t += step
                        }
                    }
                    for t in 1...count {
                        let ms = model.value("tapgrid.time\(t)"), db = model.value("tapgrid.level\(t)")
                        let muted = model.value("tapgrid.mute\(t)") >= 0.5
                        let x = CGFloat(ms / span) * size.width
                        let h = CGFloat((db + 60) / 66) * (size.height - 16)
                        let rect = CGRect(x: x - 5, y: size.height - h, width: 10, height: h)
                        let live = meters.value.count >= t ? CGFloat(min(meters.value[t - 1] * 3, 1)) : 0
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 3),
                                 with: .color(muted ? palette.textDisabled : accent.opacity(0.5 + 0.5 * Double(live))))
                        if t == selected {
                            ctx.stroke(Path(roundedRect: rect.insetBy(dx: -2, dy: -2), cornerRadius: 4), with: .color(palette.textPrimary), lineWidth: 1.5)
                        }
                        ctx.draw(Text("\(t)").font(Hardware.label(8)).foregroundColor(palette.textSecondary), at: CGPoint(x: x, y: size.height - h - 7))
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { gs in
                        let m = instance.model
                        if dragging == nil {
                            var best = 1, bestD = CGFloat.greatestFiniteMagnitude
                            for t in 1...count {
                                let x = CGFloat(m.value("tapgrid.time\(t)") / span) * sz.width
                                let d = abs(x - gs.startLocation.x)
                                if d < bestD { bestD = d; best = t }
                            }
                            dragging = best
                            m.set("tapgrid.selected", Double(best))
                            m.beginGesture()
                        }
                        guard let t = dragging, abs(gs.translation.width) + abs(gs.translation.height) > 3 else { return }
                        m.set("tapgrid.time\(t)", max(1, Double(gs.location.x / sz.width) * span))
                        m.set("tapgrid.level\(t)", Double(1 - gs.location.y / max(sz.height - 16, 1)) * 66 - 60)
                    }
                    .onEnded { _ in
                        if dragging != nil { instance.model.endGesture() }
                        dragging = nil
                    })
            }
            HStack(spacing: 10) {
                Text("TAP \(selected)").font(Hardware.label(10)).foregroundStyle(instance.definition.accent).frame(width: 52)
                KitKnob(id: "tapgrid.time\(selected)", instance: instance, value: model.value("tapgrid.time\(selected)"))
                KitKnob(id: "tapgrid.level\(selected)", instance: instance, value: model.value("tapgrid.level\(selected)"))
                KitKnob(id: "tapgrid.pan\(selected)", instance: instance, value: model.value("tapgrid.pan\(selected)"))
                KitKnob(id: "tapgrid.cutoff\(selected)", instance: instance, value: model.value("tapgrid.cutoff\(selected)"))
                KitKnob(id: "tapgrid.pitch\(selected)", instance: instance, value: model.value("tapgrid.pitch\(selected)"))
                Button {
                    let id = "tapgrid.mute\(selected)"
                    instance.model.set(id, instance.model.value(id) >= 0.5 ? 0 : 1)
                } label: {
                    let on = model.value("tapgrid.mute\(selected)") >= 0.5
                    Text("MUTE").font(Hardware.label(9)).foregroundStyle(on ? instance.definition.accent : palette.textPrimary)
                        .frame(width: 52, height: 30)
                        .neuKey(on: on, fill: palette.well, onFill: palette.panel, corner: 7)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
            .frame(height: 80)
        }
    }
}

/// OFFSET: each side's delay in samples and milliseconds.
private struct OffsetDisplay: View {
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @ObservedObject private var model: KitModel

    init(instance: KitInstance) {
        self.instance = instance
        _model = ObservedObject(wrappedValue: instance.model)
    }

    var body: some View {
        let rate = instance.sampleRate
        HStack {
            ForEach(["left", "right"], id: \.self) { side in
                let s = model.value("offset.\(side)")
                VStack(alignment: .leading, spacing: 2) {
                    Text(side.uppercased()).font(Hardware.label(9)).foregroundStyle(palette.textSecondary)
                    Text(String(format: "%.0f samples · %.2f ms · %.1f cm", s, s / rate * 1000, s / rate * 34_300))
                        .font(Hardware.readout(13)).foregroundStyle(palette.textPrimary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 8)
    }
}

/// MANGLE: where the filter is right now over the spectrum, and the drive's curve.
private struct MangleDisplay: View {
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @ObservedObject private var model: KitModel
    @StateObject private var cutoff: KitPoll<Float>

    init(instance: KitInstance) {
        self.instance = instance
        _model = ObservedObject(wrappedValue: instance.model)
        _cutoff = StateObject(wrappedValue: KitPoll(Float(1000)) { [weak instance] in
            ((instance?.mailbox.readMeters().first ?? 1000) / 10).rounded() * 10
        })
    }

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                KitFrequencyGrid(dbRange: 24)
                KitSpectrumView(instance: instance)
                Canvas { ctx, sz in
                    let f = Double(max(cutoff.value, 20))
                    let mode = Int(model.value("mangle.mode").rounded())
                    let q = 0.5 + model.value("mangle.reso") / 100 * 8
                    let kind: DAWBiquad.Kind = [.lowpass, .bandpass, .highpass, .notch][min(max(mode, 0), 3)]
                    var p = Path()
                    for i in 0..<120 {
                        let x = CGFloat(i) / 119 * sz.width
                        let db = KitCurve.biquadDB(kind, frequency: f, q: q, gainDB: 0, hz: KitPlot.hz(x, sz.width), sampleRate: 48_000)
                        let y = KitPlot.y(max(-24, min(24, db)), sz.height, range: 24)
                        if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    ctx.stroke(p, with: .color(instance.definition.accent), lineWidth: 2)
                }
                .allowsHitTesting(false)
            }
            Canvas { ctx, sz in
                let type = Int(model.value("mangle.drive").rounded())
                let amount = Float(model.value("mangle.amount") / 100)
                var held: Float = 0, count = 0
                var p = Path()
                for i in 0..<100 {
                    let x = Float(i) / 99 * 2 - 1
                    let y = Mangle.shape(x, type: type, amount: amount, held: &held, count: &count)
                    let pt = CGPoint(x: CGFloat(i) / 99 * sz.width, y: sz.height / 2 - CGFloat(max(-1.2, min(1.2, y))) * sz.height * 0.4)
                    if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
                ctx.stroke(p, with: .color(instance.definition.accent), lineWidth: 2)
                ctx.draw(Text(Mangle.drives[min(max(type, 0), Mangle.drives.count - 1)]).font(Hardware.label(9)).foregroundColor(palette.textSecondary),
                         at: CGPoint(x: 6, y: 8), anchor: .leading)
            }
            .frame(width: 130)
            .neuInset(palette.well, corner: 8, depth: 1.5)
        }
    }
}

/// FINISHER: loudness, peak and limiting as it plays; LISTEN's progress.
private struct FinisherDisplay: View {
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @StateObject private var meters: KitPoll<[Float]>

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: KitPoll([Float](repeating: -120, count: 5)) { [weak instance] in
            guard let m = instance?.mailbox.readMeters() else { return [] }
            return Array(m[0..<5]).map { ($0 * 10).rounded() / 10 }
        })
    }

    var body: some View {
        let m = meters.value.count >= 5 ? meters.value : [Float](repeating: -120, count: 5)
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                meter("LOUDNESS", value: m[0], unit: "LUFS", range: (-40, 0))
                meter("PEAK", value: m[1], unit: "dB", range: (-40, 0))
                meter("LIMITING", value: m[2], unit: "dB", range: (-12, 0))
                Text(m[4] > 0.5 ? String(format: "LISTENING · %.0f s heard", m[3]) : "Press LISTEN and play the song's loudest section, then press it again.")
                    .font(Hardware.label(9)).foregroundStyle(m[4] > 0.5 ? instance.definition.accent : palette.textSecondary)
            }
            .frame(width: 280)
            ZStack {
                KitFrequencyGrid(dbRange: 24)
                KitSpectrumView(instance: instance)
            }
        }
    }

    private func meter(_ name: String, value: Float, unit: String, range: (Float, Float)) -> some View {
        HStack(spacing: 8) {
            Text(name).font(Hardware.label(9)).foregroundStyle(palette.textSecondary).frame(width: 70, alignment: .leading)
            GeometryReader { g in
                let t = CGFloat(min(max((value - range.0) / (range.1 - range.0), 0), 1))
                Capsule().fill(instance.definition.accent).frame(width: max(4, g.size.width * t))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 8)
            .padding(3)
            .background(NeuCapsule(style: .inset, fill: palette.well))
            Text(value <= -119 ? "—" : String(format: "%.1f %@", value, unit)).font(Hardware.readout(10)).foregroundStyle(palette.textPrimary).frame(width: 74, alignment: .trailing)
        }
    }
}
