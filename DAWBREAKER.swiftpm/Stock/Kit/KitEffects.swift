// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The kit effects: definitions, main-thread designs and displays
//
// DSP in Engine/Kit/EQDSP.swift, TimeFXDSP.swift, DynamicsFXDSP.swift, PitchLineDSP.swift, DefuseDSP.swift, TimebombDSP.swift,
// LufsMeterDSP.swift, ScannerDSP.swift, BunkerDSP.swift, BlastRadiusDSP.swift, ShrapnelDSP.swift, DetonatorDSP.swift,
// WiretapDSP.swift, SwingShiftDSP.swift, OutpostDSP.swift (with OutboardIO.swift) and ModFXDSP.swift
// (FLANGER, PHASER, ENSEMBLE).
// Each is a regular stock Audio FX (Quick Track's Audio FX slots, its own window), never
// 500-series. TRUEPHASE EQ, MIRROR EQ and FINISHER draw their own face (UI/EffectFaces.swift);
// QUADPRESS, HALO, TAPGRID and MANGLE draw theirs in UI/EffectFacesMore.swift, PITCHLINE in
// UI/EffectFacesPitch.swift, DEFUSE in UI/EffectFacesDefuse.swift, TIMEBOMB in UI/EffectFacesTimebomb.swift, LUFS METER,
// SCANNER and BUNKER in UI/EffectFacesUtility.swift, BLAST RADIUS, SHRAPNEL and DETONATOR in UI/EffectFacesMotion.swift,
// WIRETAP, SWINGSHIFT and OUTPOST in UI/EffectFacesVoice.swift; FLANGER, PHASER and ENSEMBLE in
// UI/EffectFacesModFX.swift; SUPER SAMPLER (SuperSamplerDSP.swift) in
// UI/EffectFacesSuperSampler.swift; SHAPESHIFT (ShapeshiftDSP.swift) in UI/EffectFacesShapeshift.swift; the Vintage EQ family
// (Stock/Kit/VintageEQStock.swift) in UI/VintageEQFaces.swift; the vintage compressors (OPTO, FET,
// VCA, RED COMP, BUS COMP; Stock/Kit/VintageCompressors.swift) in UI/VintageCompFaces.swift. Only OFFSET
// still uses KitFace (with its display).

enum KitEffects {
    static let all: [KitDefinition] = {
        let defs: [KitDefinition] = [truePhase, mirror, quadPress, halo, tapGrid, offset, mangle, finisher, pitchLine, vocalFormant, defuse, timebomb, superSampler, shapeshift, dust, fracture, motionPad, phantom, memory, afterlife, impact, pulse, resonance, scorch, hush, lockstep, spectralPress,
                                     levelMeter, exciter, chorus, flanger, phaser, ensemble, lufsMeter, scanner, bunker, blastRadius, shrapnel, detonator, wiretap, swingShift,
                                     outpost, ConsoleEChannel.definition] + VintageEQStock.all + StudioFXSuite.all + VintageCompressors.all
        // The main-thread parameter writer must know every original stock ID,
        // including the separate full-window versions of existing rack DSP.
        // One-time registration happens before the catalog is exposed.
        for d in defs { KitParamCatalog.register(typeID: d.typeID, params: d.params) }
        return defs
    }()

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
        d.face = { InstrumentFaces.truePhase($0) }
        d.onChange = { inst in
            let v = inst.playingValues
            let rate = inst.sampleRate
            inst.design(v.map { String($0) }.joined(separator: ",") + "@\(rate)", { TruePhaseEQ.kernel(v, sampleRate: rate) }) { k in
                if let k = k as? KitKernel, k.deviation != inst.model.designDeviation { inst.model.designDeviation = k.deviation }
            }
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
        d.face = { InstrumentFaces.mirror($0) }
        d.onImport = { inst, file, name in
            inst.model.status = "Reading \(name)…"
            let rate = inst.sampleRate
            DispatchQueue.global(qos: .userInitiated).async { [weak inst] in
                let buffer = AudioClipStore.decode(QuickSamplerHost.fileURL(file), to: rate)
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
            let curve = MirrorEQ.curve(values: inst.playingValues, extras: inst.model.extras)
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
        d.face = { InstrumentFaces.quadPress($0) }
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
        d.face = { InstrumentFaces.halo($0) }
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
        d.face = { InstrumentFaces.tapGrid($0) }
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
        d.face = { InstrumentFaces.mangle($0) }
        return d
    }()

    // MARK: FINISHER

    static let finisher: KitDefinition = {
        var eq: [KitControl] = [.big("finisher.eqamount")]
        for i in 1...6 { eq.append(.knob("finisher.eq\(i)")) }
        // DYNAMICS, EXCITER and IMAGER: the module's power, crossovers and mode, then each band.
        var dynamics: [KitControl] = [.toggle("finisher.dyn.on"), .knob("finisher.dyn.x1"), .knob("finisher.dyn.x2"), .knob("finisher.dyn.x3"),
                                      .keys("finisher.dyn.mode"), .keys("finisher.dyn.detect"), .toggle("finisher.dyn.adaptive"), .toggle("finisher.dyn.auto")]
        var exciter: [KitControl] = [.toggle("finisher.exc.on"), .knob("finisher.exc.x1"), .knob("finisher.exc.x2"), .knob("finisher.exc.x3"),
                                     .keys("finisher.exc.mode")]
        var imager: [KitControl] = [.toggle("finisher.img.on"), .knob("finisher.img.x1"), .knob("finisher.img.x2"), .knob("finisher.img.x3")]
        for b in 1...4 {
            dynamics += ["on", "solo"].map { .toggle("finisher.dyn.\($0)\(b)") }
                + ["cthr", "cratio", "catt", "crel", "cknee", "lthr", "lratio", "latt", "lrel", "lknee", "par", "gain"].map { .knob("finisher.dyn.\($0)\(b)") }
            exciter += [.toggle("finisher.exc.on\(b)"), .toggle("finisher.exc.solo\(b)"), .knob("finisher.exc.amount\(b)"),
                        .knob("finisher.exc.mix\(b)"), .keys("finisher.exc.type\(b)")]
            imager += [.toggle("finisher.img.on\(b)"), .toggle("finisher.img.solo\(b)"), .knob("finisher.img.width\(b)")]
        }
        imager += [.toggle("finisher.img.link"), .toggle("finisher.img.st.on"), .knob("finisher.img.st.delay"), .keys("finisher.img.st.mode")]
        let d = KitDefinition(typeID: "danger.finisher", name: "FINISHER",
                              subtitle: "Mastering suite · maximizer, multiband dynamics, exciter, imager", kind: .audioEffect, category: .dynamics,
                              tags: ["mastering", "master", "assistant", "loudness", "lufs", "limiter", "finish", "polish", "auto",
                                     "reference", "match", "dynamics match", "reference track", "maximizer", "true peak", "multiband",
                                     "compressor", "exciter", "harmonics", "saturation", "imager", "stereo width", "crossover",
                                     "stereoize", "width spectrum", "stereo independence"],
                              params: Finisher.params,
                              sections: [KitSection("ASSIST", [.toggle("finisher.assist.on"), .toggle("finisher.analyze"), .keys("finisher.target"),
                                                               .keys("finisher.character")]),
                                         KitSection("TONE", eq),
                                         KitSection("GLUE · WIDTH", [.knob("finisher.glue"), .knob("finisher.width")]),
                                         KitSection("DYNAMICS", dynamics),
                                         KitSection("EXCITER", exciter),
                                         KitSection("IMAGER", imager),
                                         KitSection("MAXIMIZER", [.toggle("finisher.max.on"), .big("finisher.gain"), .knob("finisher.ceiling"),
                                                                  .knob("finisher.max.char"), .knob("finisher.max.transient"), .keys("finisher.max.mode"),
                                                                  .toggle("finisher.max.tp"), .knob("finisher.max.ind.transient"),
                                                                  .knob("finisher.max.ind.sustain"), .toggle("finisher.max.ind.link"),
                                                                  .knob("finisher.lufs"), .toggle("finisher.lock")]),
                                         KitSection("OUTPUT", [.knob("finisher.input"), .knob("finisher.output"), .toggle("finisher.gainmatch"),
                                                               .toggle("finisher.on")])],
                              effect: { FinisherDSP() })
        d.accent = Color(red: 0.95, green: 0.80, blue: 0.35)
        d.face = { InstrumentFaces.finisher($0) }
        d.takesAudio = true
        // IMAGER's vectorscope reads the output (StereoFieldRing, written only while it is on screen).
        d.stereoField = true
        // A reference: its tone (MIRROR EQ's bands) and how it moves, kept with the song.
        d.onImport = { inst, file, name in
            inst.model.status = "Reading \(name)…"
            let rate = inst.sampleRate
            DispatchQueue.global(qos: .userInitiated).async { [weak inst] in
                let buffer = AudioClipStore.decode(QuickSamplerHost.fileURL(file), to: rate)
                let read = buffer.map { b in
                    (MirrorEQ.spectrum(left: b.left, right: b.right, frames: b.frames, sampleRate: rate),
                     Finisher.dynamics(of: Finisher.envelope(left: b.left, right: b.right, frames: b.frames, sampleRate: rate)))
                }
                DispatchQueue.main.async {
                    guard let inst else { return }
                    guard let read, !read.0.isEmpty, read.1.lufs > -70 else { inst.model.status = "Couldn't read \(name)"; return }
                    inst.model.setMany("Reference") { v, x in
                        x.numbers["refSpectrum"] = read.0
                        x.numbers["refDynamics"] = read.1.numbers
                        x.strings["referenceName"] = name
                        v[Finisher.target] = Double(Finisher.referenceTarget)
                    }
                    inst.model.status = "Reference: \(name) · " + String(format: "%.1f LUFS · spread %.1f LU · LRA %.1f LU", read.1.lufs, read.1.spread, read.1.lra)
                }
            }
        }
        d.onChange = { inst in
            // A numeric LOUDNESS TARGET picked is also the MAXIMIZER's TARGET (not when both moved
            // at once, as a preset does).
            let target = Int(inst.model.value("finisher.target").rounded()), lufs = inst.model.value("finisher.lufs")
            let lastTarget = inst.cache["target"] as? Int, lastLUFS = inst.cache["lufs"] as? Double
            inst.cache["target"] = target
            inst.cache["lufs"] = lufs
            if let lastTarget, lastTarget != target, lastLUFS == lufs, target >= 0, target < Finisher.targetLUFS.count {
                inst.model.set("finisher.lufs", Finisher.targetLUFS[target])
            }
            // TARGET LOCK off: its ride is written into LOUDNESS GAIN (the DSP holds it until then).
            let locked = inst.model.value("finisher.lock") >= 0.5, wasLocked = inst.cache["locked"] as? Bool ?? false
            inst.cache["locked"] = locked
            if wasLocked && !locked, let dsp = inst.processor?.dsp as? FinisherDSP, dsp.lockOffset != 0 {
                let gain = min(max(inst.model.value("finisher.gain") + Double(dsp.lockOffset), 0), 24)
                inst.model.setMany("Keep Target Lock") { v, _ in v[Finisher.gain] = gain }
            }
            let listening = inst.model.value("finisher.analyze") >= 0.5
            let was = inst.cache["listening"] as? Bool ?? false
            inst.cache["listening"] = listening
            if listening && !was { inst.model.status = "Listening… play the loudest part of the song" }
            guard was && !listening, let dsp = inst.processor?.dsp as? FinisherDSP else { return }
            let heard = dsp.heard()
            guard heard.lufs > -70 else { inst.model.status = "Nothing heard: play the song while LISTEN is on"; return }
            let character = Int(inst.model.value("finisher.character").rounded())
            let x = inst.model.extras
            if target == Finisher.referenceTarget, let refSpectrum = x.numbers["refSpectrum"], let ref = Finisher.Dynamics(x.numbers["refDynamics"]) {
                let envelope = dsp.heardEnvelope(), name = x.strings["referenceName"] ?? "the reference"
                let ceiling = inst.model.value("finisher.ceiling"), amount = inst.model.value("finisher.eqamount") / 100
                inst.model.status = "Matching \(name)…"
                DispatchQueue.global(qos: .userInitiated).async { [weak inst] in
                    let m = Finisher.match(heardSpectrum: heard.spectrum, heard: envelope, referenceSpectrum: refSpectrum, reference: ref,
                                           ceilingDB: ceiling, eqAmount: amount)
                    DispatchQueue.main.async {
                        guard let inst else { return }
                        guard let m else { inst.model.status = "Too little heard to match: play the song while LISTEN is on"; return }
                        inst.model.setMany("Match Reference") { v, _ in
                            for i in 0..<6 { v[Finisher.eq1 + i] = m.eq[i] }
                            v[Finisher.glue] = m.glue
                            v[Finisher.gain] = m.gain
                        }
                        inst.model.status = "Matched \(name) · " + String(format: "spread %.1f LU (ref %.1f) · LRA %.1f LU (ref %.1f) · gain %+.1f dB",
                                                                                  m.predicted.spread, m.reference.spread, m.predicted.lra, m.reference.lra, m.gain)
                    }
                }
                return
            }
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

    // MARK: PITCHLINE

    static let pitchLine: KitDefinition = {
        let d = KitDefinition(typeID: "danger.pitchline", name: "PITCHLINE",
                              subtitle: "Pitch correction · Live under 1 ms · note editing", kind: .audioEffect, category: .pitch,
                              tags: ["pitch correction", "tune", "vocal", "hard tune", "humanize", "flex tune",
                                     "vibrato", "melody", "notes", "formant", "timbre", "modern", "classic", "robot", "live", "low latency", "high quality", "soprano", "alto", "tenor", "baritone", "bass", "key", "scale"],
                              params: PitchLine.params,
                              sections: [KitSection("KEY", [.stepKnob("pitchline.root"), .stepKnob("pitchline.scale"), .toggle("pitchline.songkey")]
                                                    + (0..<12).map { KitControl.toggle("pitchline.bypass\($0)") }),
                                         KitSection("MODE", [.keys("pitchline.mode"), .keys("pitchline.style")]),
                                         KitSection("FORMANT", [.toggle("pitchline.formanton"), .knob("pitchline.formant")]),
                                         KitSection("VOICE", [.keys("pitchline.range"), .toggle("pitchline.learn")]),
                                         KitSection("CORRECTION", [.big("pitchline.speed"), .knob("pitchline.amount"), .knob("pitchline.humanize"),
                                                                   .knob("pitchline.flex"), .knob("pitchline.vibrato")]),
                                         KitSection("OUTPUT", [.knob("pitchline.detune"), .knob("pitchline.transpose"), .big("pitchline.mix")])],
                              effect: { PitchLineDSP() })
        d.accent = Color(red: 0.95, green: 0.20, blue: 0.27)
        d.migrate = PitchLine.migrate
        d.face = { InstrumentFaces.pitchLine($0) }
        return d
    }()

    // MARK: FORMANT

    static let vocalFormant: KitDefinition = {
        let d = KitDefinition(typeID: "danger.vocalformant", name: "FORMANT",
                              subtitle: "Monophonic vocal formant shift · zero look-ahead", kind: .audioEffect, category: .pitch,
                              tags: ["formant", "vocal", "voice", "timbre", "character", "monophonic", "live", "low latency"],
                              params: VocalFormant.params,
                              sections: [KitSection("VOICE", [.big("vform.shift"), .knob("vform.protect")]),
                                         KitSection("OUTPUT", [.knob("vform.mix"), .knob("vform.output")])],
                              effect: { VocalFormantDSP() })
        d.accent = Color(red: 0.75, green: 0.57, blue: 1)
        d.face = { InstrumentFaces.vocalFormant($0) }
        return d
    }()

    // MARK: DEFUSE

    static let defuse: KitDefinition = {
        let d = KitDefinition(typeID: "danger.defuse", name: "DEFUSE",
                              subtitle: "Resonance suppressor · finds and tames harsh rings across the whole spectrum", kind: .audioEffect, category: .eq,
                              tags: ["resonance", "resonance suppressor", "harsh", "harshness", "ring", "ringing", "whistle", "boxy", "sibilance",
                                     "de-ess", "de-harsh", "smooth", "tame", "dynamic eq", "spectral", "vocal", "mastering", "mid side", "delta"],
                              params: Defuse.params,
                              sections: [KitSection("DETECT", [.big("defuse.depth"), .knob("defuse.sharp"), .knob("defuse.select")]),
                                         KitSection("TIMING", [.knob("defuse.attack"), .knob("defuse.release")]),
                                         KitSection("FOCUS", [.knob("defuse.low"), .knob("defuse.high"), .knob("defuse.lowweight"), .knob("defuse.highweight")]),
                                         KitSection("OUTPUT", [.keys("defuse.mode"), .toggle("defuse.delta"), .big("defuse.mix")])],
                              effect: { DefuseDSP() })
        d.accent = Color(red: 0.70, green: 0.95, blue: 0.25)
        d.face = { InstrumentFaces.defuse($0) }
        return d
    }()

    // MARK: SUPER SAMPLER

    static let superSampler: KitDefinition = {
        let d = KitDefinition(typeID: "danger.supersampler", name: "SUPER SAMPLER",
                              subtitle: "Resampler · bitcrusher · filters · drive, in any order", kind: .audioEffect, category: .distortion,
                              tags: ["sample rate", "resample", "downsample", "decimate", "aliasing", "bitcrush", "bit crusher", "bit depth",
                                     "lo-fi", "lofi", "vintage sampler", "12 bit", "8 bit", "crunch", "dither", "jitter", "filter", "drive",
                                     "saturation", "fold", "fuzz", "underwater", "nostalgia", "degrade"],
                              params: SuperSampler.params,
                              sections: [KitSection("RATE", [.toggle("ss.rs.on"), .big("ss.rate"), .knob("ss.jitter"), .toggle("ss.aa"),
                                                             .knob("ss.aastr"), .toggle("ss.recon"), .keys("ss.interp"), .keys("ss.clock")]),
                                         KitSection("BITS", [.toggle("ss.bc.on"), .big("ss.bits"), .keys("ss.quant"), .keys("ss.dither"),
                                                             .knob("ss.shape"), .keys("ss.bclink")]),
                                         KitSection("DRIVE", [.toggle("ss.drv.on"), .stepKnob("ss.drv.mode"), .big("ss.drv.drive"),
                                                              .knob("ss.drv.tone"), .knob("ss.drv.bias"), .toggle("ss.drv.comp")]),
                                         KitSection("PRE FILTER", [.toggle("ss.pre.on"), .keys("ss.pre.mode"), .knob("ss.pre.freq"),
                                                                   .knob("ss.pre.res"), .stepKnob("ss.pre.slope")]),
                                         KitSection("POST FILTER", [.toggle("ss.post.on"), .keys("ss.post.mode"), .knob("ss.post.freq"),
                                                                    .knob("ss.post.res"), .stepKnob("ss.post.slope")]),
                                         KitSection("OUTPUT", [.stepKnob("ss.order"), .keys("ss.quality"), .toggle("ss.match"), .knob("ss.input"),
                                                               .toggle("ss.noise.on"), .knob("ss.noise"), .keys("ss.noise.color"), .knob("ss.mix"),
                                                               .big("ss.output")])],
                              effect: { SuperSamplerDSP() })
        d.accent = Color(red: 0.10, green: 0.80, blue: 0.95)
        d.face = { InstrumentFaces.superSampler($0) }
        return d
    }()

    // MARK: DUST

    static let dust: KitDefinition = {
        let d = KitDefinition(typeID: "danger.dust", name: "DUST",
                              subtitle: "Granular texture · clouds from the track or a sample, freeze, chords, motion", kind: .audioEffect, category: .delay,
                              tags: ["granular", "grain", "grains", "cloud", "texture", "freeze", "ambient", "pad", "shimmer", "stretch",
                                     "glitch", "scatter", "reverse", "atmosphere", "drone", "sample", "resynthesis"],
                              params: Dust.params,
                              sections: [KitSection("SOURCE", [.keys("dust.source"), .toggle("dust.freeze"), .big("dust.position"), .knob("dust.scan")]),
                                         KitSection("GRAINS", [.knob("dust.size"), .knob("dust.density"), .toggle("dust.sync"), .stepKnob("dust.rate"),
                                                               .stepKnob("dust.shape")]),
                                         KitSection("PITCH", [.big("dust.pitch"), .knob("dust.fine"), .knob("dust.pscatter"), .keys("dust.pquant"),
                                                              .knob("dust.voices"), .stepKnob("dust.chord")]),
                                         KitSection("SCATTER", [.knob("dust.pscat"), .knob("dust.jitter"), .knob("dust.reverse"), .knob("dust.spread"),
                                                                .knob("dust.chaos")]),
                                         KitSection("MOTION", [.keys("dust.motion"), .stepKnob("dust.motionLen")]),
                                         KitSection("OUTPUT", [.knob("dust.feedback"), .knob("dust.tone"), .big("dust.mix"), .knob("dust.output")])],
                              effect: { DustDSP() })
        d.accent = Color(red: 0.86, green: 0.78, blue: 0.56)
        d.takesAudio = true
        d.face = { InstrumentFaces.dust($0) }
        d.onImport = { inst, file, name in
            inst.model.setMany("Import Sound") { v, x in
                x.strings["file"] = file
                x.strings["name"] = name
                v[Dust.source] = 1              // a sound brought in is what the grains read
            }
        }
        d.onChange = { inst in DustWork.update(inst) }
        return d
    }()

    // MARK: FRACTURE

    static let fracture: KitDefinition = {
        let d = KitDefinition(typeID: "danger.fracture", name: "FRACTURE",
                              subtitle: "Glitch sequencer · repeats, reverse, scratch, tape stop, pitch and filter on the grid", kind: .audioEffect,
                              category: .modulation,
                              tags: ["glitch", "stutter", "repeat", "beat repeat", "reverse", "scratch", "tape stop", "pitch", "filter", "sequencer",
                                     "step", "probability", "chance", "ratchet", "roll", "random", "variation", "pattern", "chop", "edit"],
                              params: Fracture.params,
                              sections: [KitSection("SEQUENCE", [.keys("fr.pattern"), .stepKnob("fr.grid"), .knob("fr.steps"), .knob("fr.variation")]),
                                         KitSection("MOVES", [.stepKnob("fr.repeat"), .knob("fr.pitch"), .knob("fr.filter"), .knob("fr.res"),
                                                              .knob("fr.scratch")]),
                                         KitSection("OUTPUT", [.knob("fr.smooth"), .big("fr.mix"), .knob("fr.output")])],
                              effect: { FractureDSP() })
        d.accent = Color(red: 0.80, green: 0.35, blue: 1.0)
        d.face = { InstrumentFaces.fracture($0) }
        // The four patterns (factory or the song's own) go to the audio as one program, only when they change.
        d.onChange = { inst in
            let numbers = inst.model.extras.numbers
            let key = (0..<4).map { "\(numbers[Fracture.patternKey($0)] ?? [])" }.joined(separator: "|")
            guard inst.cache["fractureKey"] as? String != key else { return }
            inst.cache["fractureKey"] = key
            inst.hand(Fracture.program(extras: inst.model.extras))
        }
        return d
    }()

    // MARK: MEMORY

    static let memory: KitDefinition = {
        let d = KitDefinition(typeID: "danger.memory", name: "MEMORY",
                              subtitle: "Tape and old-media wear · wow, flutter, drift, dropouts, dust, radio", kind: .audioEffect,
                              category: .modulation,
                              tags: ["tape", "cassette", "wow", "flutter", "drift", "lofi", "lo-fi", "vintage", "worn", "dropout",
                                     "dust", "crackle", "hiss", "vinyl", "radio", "saturation", "pitch", "wobble", "nostalgia"],
                              params: Memory.params,
                              sections: [KitSection("TAPE", [.toggle("mem.tapeOn"), .knob("mem.drive"), .knob("mem.tone")]),
                                         KitSection("WOW", [.toggle("mem.wowOn"), .knob("mem.wow"), .knob("mem.wowRate")]),
                                         KitSection("FLUTTER", [.toggle("mem.flutterOn"), .knob("mem.flutter"), .knob("mem.flutterRate")]),
                                         KitSection("DRIFT", [.toggle("mem.driftOn"), .knob("mem.drift")]),
                                         KitSection("STEREO", [.toggle("mem.stereoOn"), .knob("mem.stereo")]),
                                         KitSection("DROPOUTS", [.toggle("mem.dropOn"), .knob("mem.dropRate"), .knob("mem.dropDepth")]),
                                         KitSection("DUST", [.toggle("mem.dustOn"), .knob("mem.crackle"), .knob("mem.hiss")]),
                                         KitSection("RADIO", [.toggle("mem.radioOn"), .knob("mem.tune"), .knob("mem.band")]),
                                         KitSection("OUTPUT", [.big("mem.mix"), .knob("mem.output")])],
                              effect: { MemoryDSP() })
        d.accent = Color(red: 0.96, green: 0.66, blue: 0.70)
        d.face = { InstrumentFaces.memory($0) }
        return d
    }()

    // MARK: AFTERLIFE

    static let afterlife: KitDefinition = {
        let d = KitDefinition(typeID: "danger.afterlife", name: "AFTERLIFE",
                              subtitle: "Experimental reverb · shimmer, reverse, freeze, decay shaping", kind: .audioEffect,
                              category: .reverb,
                              tags: ["reverb", "shimmer", "reverse", "freeze", "infinite", "ambient", "space", "hall", "diffusion",
                                     "octave", "pitch", "gated", "swell", "ducked", "wide", "pad", "drone", "tail"],
                              params: Afterlife.params,
                              sections: [KitSection("SPACE", [.knob("al.predelay"), .big("al.size"), .big("al.decay"), .knob("al.diffusion")]),
                                         KitSection("SHIMMER", [.knob("al.shimmer"), .keys("al.shimmerPitch")]),
                                         KitSection("FREEZE", [.toggle("al.freeze")]),
                                         KitSection("REVERSE", [.knob("al.reverse"), .knob("al.reverseLen")]),
                                         KitSection("MOTION", [.knob("al.mod"), .knob("al.modRate")]),
                                         KitSection("TONE", [.knob("al.lowcut"), .knob("al.highcut")]),
                                         KitSection("DECAY SHAPE", [.keys("al.shape"), .knob("al.shapeTime")]),
                                         KitSection("OUTPUT", [.knob("al.width"), .big("al.mix"), .knob("al.output")])],
                              effect: { AfterlifeDSP() })
        d.accent = Color(red: 1.0, green: 0.92, blue: 0.66)
        d.face = { InstrumentFaces.afterlife($0) }
        return d
    }()

    // MARK: IMPACT

    static let impact: KitDefinition = {
        let d = KitDefinition(typeID: "danger.impact", name: "IMPACT",
                              subtitle: "Three-band transient shaper · attack, sustain, punch, parallel saturation", kind: .audioEffect,
                              category: .dynamics,
                              tags: ["transient", "shaper", "attack", "sustain", "punch", "drums", "kick", "snare", "multiband",
                                     "crossover", "saturation", "parallel", "envelope", "snap", "tight", "smack"],
                              params: Impact.params,
                              sections: [KitSection("CROSSOVER", [.knob("im.xlow"), .knob("im.xhigh"), .knob("im.length")]),
                                         KitSection("LOW", [.big("im.lowAtk"), .big("im.lowSus")]),
                                         KitSection("MID", [.big("im.midAtk"), .big("im.midSus")]),
                                         KitSection("HIGH", [.big("im.highAtk"), .big("im.highSus")]),
                                         KitSection("PUNCH", [.knob("im.punch")]),
                                         KitSection("SATURATE", [.knob("im.sat"), .knob("im.drive")]),
                                         KitSection("OUTPUT", [.toggle("im.auto"), .big("im.mix"), .knob("im.output")])],
                              effect: { ImpactDSP() })
        d.accent = Color(red: 0.92, green: 1.0, blue: 0.30)
        d.face = { InstrumentFaces.impact($0) }
        return d
    }()

    // MARK: SPECTRAL PRESS

    static let spectralPress: KitDefinition = {
        let d = KitDefinition(typeID: "danger.spectralpress", name: "SPECTRAL PRESS",
                              subtitle: "Spectral compressor · every frequency pressed on its own", kind: .audioEffect, category: .dynamics,
                              tags: ["spectral", "spectral compressor", "compressor", "spectral dynamics", "upward compression", "density",
                                     "smooth", "tame", "mastering", "mix bus", "vocal", "harsh", "resonance", "multiband"],
                              params: SpectralPress.params,
                              sections: [KitSection("PRESS", [.keys("sp.mode"), .big("sp.threshold"), .knob("sp.ratio"), .knob("sp.range"), .knob("sp.tilt")]),
                                         KitSection("TIME", [.knob("sp.attack"), .knob("sp.release"), .knob("sp.smooth")]),
                                         KitSection("FOCUS", [.keys("sp.stereo"), .knob("sp.low"), .knob("sp.high")]),
                                         KitSection("OUTPUT", [.toggle("sp.delta"), .big("sp.mix"), .knob("sp.output")])],
                              effect: { SpectralPressDSP() })
        d.accent = Color(red: 0.72, green: 1.0, blue: 0.65)
        d.face = { InstrumentFaces.spectralPress($0) }
        return d
    }()

    // MARK: LOCKSTEP

    static let lockstep: KitDefinition = {
        let d = KitDefinition(typeID: "danger.lockstep", name: "LOCKSTEP",
                              subtitle: "Phase and timing alignment · lines a track up with another", kind: .audioEffect, category: .utility,
                              tags: ["phase", "alignment", "align", "time alignment", "polarity", "invert", "phase rotation", "delay",
                                     "multi-mic", "drums", "bass", "di", "amp", "overheads", "room mic", "comb filtering", "sidechain"],
                              params: Lockstep.params,
                              sections: [KitSection("ALIGN", [.big("ls.delay"), .knob("ls.rotate"), .toggle("ls.invert")])],
                              effect: { LockstepDSP() })
        d.accent = Color(red: 0.30, green: 0.96, blue: 0.36)
        d.face = { InstrumentFaces.lockstep($0) }
        return d
    }()

    // MARK: HUSH

    static let hush: KitDefinition = {
        let d = KitDefinition(typeID: "danger.hush", name: "HUSH",
                              subtitle: "Voice clean-up · takes out steady noise and the room", kind: .audioEffect, category: .utility,
                              tags: ["denoise", "denoiser", "noise reduction", "noise", "hiss", "hum", "room tone", "dereverb", "de-reverb",
                                     "reverb removal", "room", "dialog", "dialogue", "voice", "vocal", "podcast", "restoration", "clean up"],
                              params: Hush.params,
                              sections: [KitSection("LISTEN", [.keys("hush.listen")]),
                                         KitSection("DENOISE", [.keys("hush.mode"), .big("hush.noise"), .knob("hush.sense"), .knob("hush.adapt")]),
                                         KitSection("DEREVERB", [.big("hush.verb"), .knob("hush.decay"), .knob("hush.early")]),
                                         KitSection("OUTPUT", [.knob("hush.smooth"), .knob("hush.output")])],
                              effect: { HushDSP() })
        d.accent = Color(red: 0.48, green: 0.92, blue: 0.84)
        d.face = { InstrumentFaces.hush($0) }
        return d
    }()

    // MARK: SCORCH

    static let scorch: KitDefinition = {
        var sections = [KitSection("SPLIT", [.knob("scorch.x1"), .knob("scorch.x2"), .knob("scorch.x3")])]
        for b in 1...Scorch.bandCount {
            sections.append(KitSection(Scorch.names[b - 1], [.big("scorch.drive\(b)"), .keys("scorch.type\(b)"), .knob("scorch.level\(b)"),
                                                            .toggle("scorch.solo\(b)")]))
        }
        sections.append(KitSection("OUTPUT", [.big("scorch.mix"), .knob("scorch.output")]))
        let d = KitDefinition(typeID: "danger.scorch", name: "SCORCH",
                              subtitle: "Multiband saturation · tape, tube, clip, fold per band", kind: .audioEffect, category: .saturation,
                              tags: ["saturation", "saturator", "multiband", "distortion", "drive", "tape", "tube", "clip", "fold", "wavefolder",
                                     "harmonics", "warmth", "density", "exciter", "mastering", "bass"],
                              params: Scorch.params, sections: sections, effect: { ScorchDSP() })
        d.accent = Color(red: 1.0, green: 0.48, blue: 0.30)
        d.face = { InstrumentFaces.scorch($0) }
        return d
    }()

    // MARK: RESONANCE

    static let resonance: KitDefinition = {
        let d = KitDefinition(typeID: "danger.resonance", name: "RESONANCE",
                              subtitle: "Tuned resonator bank · scale, chord, overtones, stretched", kind: .audioEffect,
                              category: .filter,
                              tags: ["resonator", "resonance", "modal", "tuned", "scale", "chord", "harmonic", "inharmonic", "bell",
                                     "string", "metal", "ring", "drone", "melodic", "texture", "sympathetic", "comb"],
                              params: Resonance.params,
                              sections: [KitSection("NOTES", [.keys("rs.mode"), .keys("rs.root"), .keys("rs.octave"), .keys("rs.scale"),
                                                              .keys("rs.chord"), .knob("rs.stretch"), .big("rs.voices")]),
                                         KitSection("RING", [.big("rs.decay"), .knob("rs.damp")]),
                                         KitSection("EXCITE", [.knob("rs.amount"), .knob("rs.tone"), .knob("rs.transient")]),
                                         KitSection("SPACE", [.knob("rs.width")]),
                                         KitSection("OUTPUT", [.big("rs.mix"), .knob("rs.output")])],
                              effect: { ResonanceDSP() })
        d.accent = Color(red: 1.0, green: 0.76, blue: 0.62)
        d.face = { InstrumentFaces.resonance($0) }
        return d
    }()

    // MARK: PULSE

    static let pulse: KitDefinition = {
        let d = KitDefinition(typeID: "danger.pulsecurve", name: "PULSE",
                              subtitle: "Drawable rhythmic modulation · volume, pan, filter, pitch", kind: .audioEffect,
                              category: .modulation,
                              tags: ["rhythm", "pump", "duck", "sidechain", "gate", "trance", "volume", "pan", "filter", "pitch",
                                     "curve", "draw", "envelope", "lfo", "tempo", "sync", "trigger", "midi", "one shot", "shaper"],
                              params: Pulse.params,
                              sections: [KitSection("CYCLE", [.keys("pu.trigger"), .toggle("pu.sync"), .keys("pu.rate"), .knob("pu.hz"), .keys("pu.mode")]),
                                         KitSection("VOLUME", [.toggle("pu.volOn"), .keys("pu.volShape"), .big("pu.volDepth")]),
                                         KitSection("PAN", [.toggle("pu.panOn"), .keys("pu.panShape"), .knob("pu.panDepth")]),
                                         KitSection("FILTER", [.toggle("pu.filterOn"), .keys("pu.filterShape"), .keys("pu.filterType"),
                                                               .knob("pu.filterLow"), .knob("pu.filterHigh"), .knob("pu.reso")]),
                                         KitSection("PITCH", [.toggle("pu.pitchOn"), .keys("pu.pitchShape"), .knob("pu.pitchDepth")]),
                                         KitSection("TRIGGER", [.knob("pu.threshold"), .knob("pu.smooth")]),
                                         KitSection("OUTPUT", [.big("pu.mix"), .knob("pu.output")])],
                              effect: { PulseDSP() })
        d.accent = Color(red: 1.0, green: 0.48, blue: 0.56)
        d.face = { InstrumentFaces.pulse($0) }
        d.onChange = { inst in PulseWork.update(inst) }
        return d
    }()

    // MARK: PHANTOM

    static let phantom: KitDefinition = {
        let d = KitDefinition(typeID: "danger.phantom", name: "PHANTOM",
                              subtitle: "Spectral freeze · smear, decay, harmonics, pitch and atmosphere", kind: .audioEffect,
                              category: .pitch,
                              tags: ["spectral", "spectrum", "freeze", "drone", "smear", "blur", "decay", "trail", "harmonics", "partials",
                                     "noise", "pitch", "shift", "octave", "atmosphere", "ambient", "resynthesis", "fft", "ghost"],
                              params: Phantom.params,
                              sections: [KitSection("FREEZE", [.toggle("ph.freeze"), .knob("ph.fade")]),
                                         KitSection("SPECTRUM", [.knob("ph.smear"), .knob("ph.decay"), .knob("ph.harm")]),
                                         KitSection("PITCH", [.big("ph.pitch")]),
                                         KitSection("SPACE", [.knob("ph.atmos"), .keys("ph.res")]),
                                         KitSection("OUTPUT", [.big("ph.mix"), .knob("ph.output")])],
                              effect: { PhantomDSP() })
        d.accent = Color(red: 0.66, green: 1.0, blue: 0.92)
        d.face = { InstrumentFaces.phantom($0) }
        return d
    }()

    // MARK: MOTION PAD

    static let motionPad: KitDefinition = {
        let d = KitDefinition(typeID: "danger.motionpad", name: "MOTION PAD",
                              subtitle: "Touch effects · hold the pad for filter, echo, repeat, stutter or tape stop", kind: .audioEffect,
                              category: .modulation,
                              tags: ["xy", "pad", "touch", "performance", "live", "momentary", "filter", "echo", "delay", "throw", "dub",
                                     "repeat", "beat repeat", "stutter", "gate", "tape stop", "breakdown", "macro", "gesture", "dj"],
                              params: MotionPad.params,
                              sections: [KitSection("PAD", [.keys("mp.mode"), .big("mp.x"), .big("mp.y"), .toggle("mp.touch"), .toggle("mp.hold")]),
                                         KitSection("CUSTOM", [.stepKnob("mp.xtarget"), .stepKnob("mp.ytarget")]),
                                         KitSection("GESTURE", [.keys("mp.gesture"), .stepKnob("mp.gestureLen")]),
                                         KitSection("OUTPUT", [.toggle("mp.sync"), .knob("mp.echo"), .knob("mp.release"), .big("mp.mix"),
                                                               .knob("mp.output")])],
                              effect: { MotionPadDSP() })
        d.accent = Color(red: 1.0, green: 0.45, blue: 0.26)
        d.face = { InstrumentFaces.motionPad($0) }
        d.onChange = { inst in MotionPadWork.update(inst) }
        return d
    }()

    // MARK: SHAPESHIFT

    static let shapeshift: KitDefinition = {
        var sections = [KitSection("LEAD", [.keys("shape.mode"), .stepKnob("shape.transform"), .big("shape.pitch"), .knob("shape.fine"),
                                            .big("shape.formant"), .knob("shape.lead"), .knob("shape.leadpan")]),
                        KitSection("KEY", [.toggle("shape.songkey"), .stepKnob("shape.root"), .stepKnob("shape.scale"), .keys("shape.hmode"),
                                           .stepKnob("shape.range")]),
                        KitSection("DOUBLE", [.big("shape.double"), .knob("shape.dbl.detune"), .knob("shape.dbl.delay"), .knob("shape.dbl.width")])]
        for n in 1...Shapeshift.harmonies {
            let p = "shape.h\(n)"
            sections.append(KitSection("VOICE \(n)", [.toggle(p + ".on"), .big(p + ".int"), .knob(p + ".formant"), .knob(p + ".level"), .knob(p + ".pan")]))
        }
        sections.append(KitSection("OUTPUT", [.knob("shape.glide"), .knob("shape.humanize"), .knob("shape.input"), .big("shape.mix"), .knob("shape.output")]))
        let d = KitDefinition(typeID: "danger.shapeshift", name: "SHAPESHIFT",
                              subtitle: "Vocal transformer · pitch and formants apart, doubles, harmonies in key", kind: .audioEffect, category: .pitch,
                              tags: ["vocal", "voice", "pitch shift", "formant", "formant shift", "harmony", "harmonizer", "harmonies", "double",
                                     "doubler", "thicken", "octave", "gender", "character", "robot", "whisper", "key", "scale", "choir", "stack"],
                              params: Shapeshift.params, sections: sections, effect: { ShapeshiftDSP() })
        d.accent = Color(red: 1.00, green: 0.42, blue: 0.66)
        d.face = { InstrumentFaces.shapeshift($0) }
        return d
    }()

    // MARK: TIMEBOMB

    static let timebomb: KitDefinition = {
        let d = KitDefinition(typeID: "danger.timebomb", name: "TIMEBOMB",
                              subtitle: "Time and volume patterns · repeat, reverse, slow, scratch and gate on the grid", kind: .audioEffect,
                              category: .modulation,
                              tags: ["time", "time bend", "stutter", "repeat", "beat repeat", "reverse", "tape stop", "half speed", "scratch",
                                     "glitch", "gate", "trance gate", "volume", "pump", "sidechain", "tremolo", "chop", "pattern", "loop", "roll"],
                              params: Timebomb.params,
                              sections: [KitSection("PATTERN", [.keys("timebomb.slot"), .keys("timebomb.length"), .keys("timebomb.snap")]),
                                         KitSection("TIME", [.knob("timebomb.smooth"), .big("timebomb.timemix")]),
                                         KitSection("VOLUME", [.knob("timebomb.attack"), .knob("timebomb.release"), .knob("timebomb.tension"),
                                                               .big("timebomb.volmix")])],
                              effect: { TimebombDSP() })
        d.accent = Color(red: 1.0, green: 0.36, blue: 0.84)
        d.face = { InstrumentFaces.timebomb($0) }
        // Every slot's two patterns (factory or the slot's own) go to the audio as one program.
        d.onChange = { inst in
            let model = inst.model
            let key = (1...Timebomb.slotCount).map { s in
                "\(model.value(Timebomb.timeID(s)))/\(model.value(Timebomb.volumeID(s)))"
            }.joined(separator: ",") + "|" + model.extras.numbers.keys.sorted().map { "\($0)=\(model.extras.numbers[$0] ?? [])" }.joined(separator: ";")
            guard inst.cache["timebombKey"] as? String != key else { return }
            inst.cache["timebombKey"] = key
            inst.hand(Timebomb.program(values: model.values, extras: model.extras))
        }
        return d
    }()

    // MARK: LEVEL METER (stock Audio FX, not LUFS METER or a 500 RACK module)

    static let levelMeter: KitDefinition = {
        let d = KitDefinition(typeID: "danger.levelmeter", name: "LEVEL METER",
                              subtitle: "Stereo peak, true peak, RMS and clipping · transparent monitoring",
                              kind: .audioEffect, category: .metering,
                              tags: ["meter", "level", "level meter", "dB", "dbfs", "rms", "peak", "true peak",
                                     "clipping", "headroom", "loudness", "stereo", "utility"],
                              params: LevelMeter.params,
                              sections: [KitSection("DISPLAY", [.keys("levelmeter.mode"), .keys("levelmeter.range")])],
                              effect: { LevelMeterDSP() })
        d.accent = Color(red: 0.30, green: 0.88, blue: 0.70)
        d.face = { InstrumentFaces.levelMeter($0) }
        return d
    }()

    // MARK: EXCITER (independent stock effect, not SOUND IMPROVED / 500 RACK)

    static let exciter: KitDefinition = {
        let d = KitDefinition(typeID: "danger.stockexciter", name: "EXCITER",
                              subtitle: "Harmonic enhancement · warm even and bright odd overtones",
                              kind: .audioEffect, category: .distortion,
                              tags: ["exciter", "harmonics", "air", "presence", "brightness", "saturation",
                                     "enhance", "vocal", "mixing", "tone"],
                              params: StockExciter.params,
                              sections: [
                                KitSection("COLOR", [.keys("exciter.color")]),
                                KitSection("HARMONICS", [.big("exciter.frequency"), .knob("exciter.drive"), .knob("exciter.harmonics")]),
                                KitSection("BLEND", [.knob("exciter.mix"), .knob("exciter.output")])
                              ],
                              effect: { StockExciterDSP() })
        d.accent = Color(red: 0.38, green: 0.80, blue: 1.0)
        d.face = { InstrumentFaces.stockExciter($0) }
        return d
    }()

    // MARK: CHORUS (dedicated stock modulator, separate from 500 RACK CHORUS)

    static let chorus: KitDefinition = {
        let d = KitDefinition(typeID: "danger.stockchorus", name: "CHORUS",
                              subtitle: "Stereo delay modulation · classic and dimension modes",
                              kind: .audioEffect, category: .modulation,
                              tags: ["chorus", "modulation", "stereo", "width", "dimension", "d-mode",
                                     "detune", "movement", "rate", "depth", "ensemble"],
                              params: StockChorus.params,
                              sections: [
                                KitSection("MODE", [.keys("chorus.mode")]),
                                KitSection("MOVEMENT", [.big("chorus.rate"), .knob("chorus.depth"), .knob("chorus.width")]),
                                KitSection("TONE & BLEND", [.knob("chorus.feedback"), .big("chorus.mix")])
                              ],
                              effect: { StockChorusDSP() })
        d.accent = Color(red: 0.66, green: 0.50, blue: 1.0)
        d.face = { InstrumentFaces.stockChorus($0) }
        return d
    }()

    // MARK: FLANGER, PHASER, ENSEMBLE (Engine/Kit/ModFXDSP.swift)

    static let flanger: KitDefinition = {
        let d = KitDefinition(typeID: "danger.stockflanger", name: "FLANGER",
                              subtitle: "Swept short delay with feedback · comb sweeps, jet and hollow flange",
                              kind: .audioEffect, category: .modulation,
                              tags: ["flanger", "flange", "jet", "comb", "sweep", "modulation", "feedback", "through", "tape", "whoosh", "stereo"],
                              params: StockFlanger.params,
                              sections: [KitSection("SWEEP", [.big("flanger.rate"), .toggle("flanger.sync"), .stepKnob("flanger.division"), .keys("flanger.shape")]),
                                         KitSection("COMB", [.knob("flanger.delay"), .big("flanger.depth"), .knob("flanger.feedback"), .toggle("flanger.invert")]),
                                         KitSection("OUTPUT", [.knob("flanger.stereo"), .knob("flanger.highcut"), .big("flanger.mix"), .knob("flanger.output")])],
                              effect: { StockFlangerDSP() })
        d.accent = Color(red: 0.88, green: 0.36, blue: 1.0)
        d.face = { InstrumentFaces.stockFlanger($0) }
        return d
    }()

    static let phaser: KitDefinition = {
        let d = KitDefinition(typeID: "danger.stockphaser", name: "PHASER",
                              subtitle: "Swept all-pass stages · 2 to 12 stages, resonant feedback",
                              kind: .audioEffect, category: .modulation,
                              tags: ["phaser", "phase", "all-pass", "allpass", "notch", "sweep", "swirl", "modulation", "feedback", "stages", "stereo"],
                              params: StockPhaser.params,
                              sections: [KitSection("SWEEP", [.big("phaser.rate"), .toggle("phaser.sync"), .stepKnob("phaser.division"), .keys("phaser.shape")]),
                                         KitSection("STAGES", [.keys("phaser.stages"), .knob("phaser.centre"), .big("phaser.depth"), .knob("phaser.feedback")]),
                                         KitSection("OUTPUT", [.knob("phaser.stereo"), .big("phaser.mix"), .knob("phaser.output")])],
                              effect: { StockPhaserDSP() })
        d.accent = Color(red: 0.80, green: 0.95, blue: 0.20)
        d.face = { InstrumentFaces.stockPhaser($0) }
        return d
    }()

    static let ensemble: KitDefinition = {
        let d = KitDefinition(typeID: "danger.stockensemble", name: "ENSEMBLE",
                              subtitle: "Multi-voice chorus ensemble · 2 to 6 voices, slow sweep and shimmer",
                              kind: .audioEffect, category: .modulation,
                              tags: ["ensemble", "chorus", "strings", "bbd", "bucket brigade", "voices", "shimmer", "lush", "wide", "modulation", "stereo", "dimension"],
                              params: StockEnsemble.params,
                              sections: [KitSection("VOICES", [.knob("ensemble.voices"), .knob("ensemble.spread"), .keys("ensemble.character")]),
                                         KitSection("MOTION", [.big("ensemble.rate"), .knob("ensemble.depth"), .knob("ensemble.shimmerrate"), .knob("ensemble.shimmer")]),
                                         KitSection("OUTPUT", [.knob("ensemble.tone"), .big("ensemble.mix"), .knob("ensemble.output")])],
                              effect: { StockEnsembleDSP() })
        d.accent = Color(red: 0.20, green: 0.86, blue: 0.98)
        d.face = { InstrumentFaces.stockEnsemble($0) }
        return d
    }()

    // MARK: LUFS METER

    static let lufsMeter: KitDefinition = {
        let d = KitDefinition(typeID: "danger.lufsmeter", name: "LUFS METER",
                              subtitle: "Loudness meter · momentary, short-term, integrated, range and true peak", kind: .audioEffect, category: .metering,
                              tags: ["loudness", "lufs", "lu", "meter", "loudness meter", "integrated", "momentary", "short-term", "true peak",
                                     "dbtp", "range", "lra", "streaming", "broadcast", "mastering"],
                              params: LufsMeter.params,
                              sections: [KitSection("TARGET", [.keys("lufs.target"), .keys("lufs.peak")]),
                                         KitSection("MEASURE", [.toggle("lufs.pause"), .toggle("lufs.autoreset")])],
                              effect: { LufsMeterDSP() })
        d.accent = Color(red: 0.40, green: 1.0, blue: 0.62)
        d.face = { InstrumentFaces.lufsMeter($0) }
        return d
    }()

    // MARK: SCANNER

    static let scanner: KitDefinition = {
        let d = KitDefinition(typeID: "danger.scanner", name: "SCANNER",
                              subtitle: "Organ scanner vibrato and chorus · V1–V3, C1–C3", kind: .audioEffect, category: .modulation,
                              tags: ["vibrato", "chorus", "organ", "scanner", "tonewheel", "wobble", "pitch", "modulation", "keys"],
                              params: Scanner.params,
                              sections: [KitSection("MODE", [.keys("scanner.mode")]),
                                         KitSection("SWEEP", [.big("scanner.rate"), .knob("scanner.phase")]),
                                         KitSection("CHORUS", [.knob("scanner.chorus")]),
                                         KitSection("LINE", [.knob("scanner.tone"), .knob("scanner.output")])],
                              effect: { ScannerDSP() })
        d.accent = Color(red: 1.0, green: 0.64, blue: 0.22)
        d.face = { InstrumentFaces.scanner($0) }
        return d
    }()

    // MARK: BUNKER

    static let bunker: KitDefinition = {
        let d = KitDefinition(typeID: "danger.bunker", name: "BUNKER",
                              subtitle: "Sub-octave generator · adds the octave below the bass", kind: .audioEffect, category: .pitch,
                              tags: ["sub", "sub bass", "subharmonic", "octave", "octave down", "808", "bass", "low end", "kick", "weight"],
                              params: Bunker.params,
                              sections: [KitSection("OCTAVE", [.keys("bunker.octave")]),
                                         KitSection("DETECT", [.big("bunker.focus"), .knob("bunker.sense"), .knob("bunker.glide")]),
                                         KitSection("TONE", [.knob("bunker.shape")]),
                                         KitSection("OUTPUT", [.big("bunker.sub"), .knob("bunker.dry")])],
                              effect: { BunkerDSP() })
        d.accent = Color(red: 0.66, green: 0.50, blue: 1.0)
        d.face = { InstrumentFaces.bunker($0) }
        return d
    }()

    // MARK: BLAST RADIUS

    static let blastRadius: KitDefinition = {
        var sections = [KitSection("SPLIT", [.knob("blast.x1"), .knob("blast.x2"), .knob("blast.x3")])]
        for b in 1...BlastRadius.bandCount {
            sections.append(KitSection(BlastRadius.names[b - 1], [.big("blast.width\(b)"), .knob("blast.gain\(b)"), .toggle("blast.solo\(b)")]))
        }
        sections.append(KitSection("OUTPUT", [.knob("blast.output")]))
        let d = KitDefinition(typeID: "danger.blastradius", name: "BLAST RADIUS",
                              subtitle: "Multiband stereo imager · width per band", kind: .audioEffect, category: .imaging,
                              tags: ["stereo", "imager", "width", "wide", "widen", "multiband", "mid side", "mono", "bass mono", "correlation", "spread"],
                              params: BlastRadius.params, sections: sections, effect: { BlastRadiusDSP() })
        d.accent = Color(red: 1.0, green: 0.86, blue: 0.24)
        d.face = { InstrumentFaces.blastRadius($0) }
        return d
    }()

    // MARK: SHRAPNEL

    static let shrapnel: KitDefinition = {
        let d = KitDefinition(typeID: "danger.shrapnel", name: "SHRAPNEL",
                              subtitle: "Spectral gate · every frequency gated by its own level", kind: .audioEffect, category: .filter,
                              tags: ["spectral", "gate", "spectral gate", "fft", "glitch", "metallic", "texture", "sound design", "noise", "sweep"],
                              params: Shrapnel.params,
                              sections: [KitSection("BAND", [.big("shrapnel.center"), .knob("shrapnel.width")]),
                                         KitSection("GATE", [.big("shrapnel.threshold"), .knob("shrapnel.super"), .knob("shrapnel.sub"), .knob("shrapnel.outside")]),
                                         KitSection("MOTION", [.knob("shrapnel.smooth"), .knob("shrapnel.rate"), .knob("shrapnel.depth")]),
                                         KitSection("OUTPUT", [.knob("shrapnel.mix")])],
                              effect: { ShrapnelDSP() })
        d.accent = Color(red: 0.68, green: 0.78, blue: 1.0)
        d.face = { InstrumentFaces.shrapnel($0) }
        return d
    }()

    // MARK: DETONATOR

    static let detonator: KitDefinition = {
        var sections: [KitSection] = []
        for (l, id) in Detonator.laneIDs.enumerated() {
            sections.append(KitSection(Detonator.lanes[l], [.toggle("det.\(id).on"), .stepKnob("det.\(id).length"), .keys("det.\(id).rate"),
                                                            .knob("det.\(id).glide")] + (0..<Detonator.steps).map { .knob(Detonator.stepID(l, $0)) }))
        }
        sections.append(KitSection("SOUND", [.keys("det.filtertype"), .knob("det.resonance"), .knob("det.depth"), .knob("det.drivemax"),
                                             .knob("det.mix"), .knob("det.output")]))
        let d = KitDefinition(typeID: "danger.detonator", name: "DETONATOR",
                              subtitle: "Step effects · filter, drive, pan and gate sequenced to the beat", kind: .audioEffect, category: .modulation,
                              tags: ["step", "sequencer", "step fx", "filter", "drive", "pan", "gate", "trance gate", "rhythm", "pattern", "chop", "tempo"],
                              params: Detonator.params, sections: sections, effect: { DetonatorDSP() })
        d.accent = Color(red: 1.0, green: 0.38, blue: 0.14)
        d.face = { InstrumentFaces.detonator($0) }
        return d
    }()
    // MARK: WIRETAP

    static let wiretap: KitDefinition = {
        let d = KitDefinition(typeID: "danger.wiretap", name: "WIRETAP",
                              subtitle: "Vocoder · 5 to 20 bands, synth, sidechain or noise carrier", kind: .audioEffect, category: .filter,
                              tags: ["vocoder", "robot", "voice", "talk", "synth voice", "carrier", "sidechain", "formant", "bands", "vocal", "choir"],
                              params: Wiretap.params,
                              sections: [KitSection("CARRIER", [.keys("wiretap.carrier"), .keys("wiretap.wave"), .knob("wiretap.transpose")]),
                                         KitSection("BANDS", [.stepKnob("wiretap.bands"), .knob("wiretap.low"), .knob("wiretap.high"), .knob("wiretap.q")]),
                                         KitSection("VOICE", [.big("wiretap.formant"), .knob("wiretap.attack"), .knob("wiretap.release"), .knob("wiretap.unvoiced")]),
                                         KitSection("OUTPUT", [.knob("wiretap.spread"), .knob("wiretap.mix"), .knob("wiretap.output")])],
                              effect: { WiretapDSP() })
        d.accent = Color(red: 1.0, green: 0.32, blue: 0.62)
        d.face = { InstrumentFaces.wiretap($0) }
        return d
    }()

    // MARK: SWINGSHIFT

    static let swingShift: KitDefinition = {
        let d = KitDefinition(typeID: "danger.swingshift", name: "SWINGSHIFT",
                              subtitle: "Swings straight audio to the beat · 1/8 or 1/16", kind: .audioEffect, category: .pitch,
                              tags: ["swing", "groove", "shuffle", "time", "feel", "timing", "loop", "drums", "quantize", "bounce"],
                              params: SwingShift.params,
                              sections: [KitSection("GRID", [.keys("swing.grid")]),
                                         KitSection("SWING", [.big("swing.amount")]),
                                         KitSection("MODE", [.keys("swing.mode"), .knob("swing.grain")]),
                                         KitSection("OUTPUT", [.knob("swing.mix")])],
                              effect: { SwingShiftDSP() })
        d.accent = Color(red: 0.30, green: 0.86, blue: 1.0)
        d.face = { InstrumentFaces.swingShift($0) }
        return d
    }()

    // MARK: OUTPOST

    static let outpost: KitDefinition = {
        let d = KitDefinition(typeID: "danger.outpost", name: "OUTPOST",
                              subtitle: "Hardware insert · out to your interface and back", kind: .audioEffect, category: .utility,
                              tags: ["i/o", "io", "insert", "hardware", "outboard", "external", "interface", "send", "return", "ping", "latency", "analog"],
                              params: Outpost.params,
                              sections: [KitSection("ROUTE", [.stepKnob("outpost.send"), .stepKnob("outpost.return")]),
                                         KitSection("LEVELS", [.big("outpost.sendlevel"), .big("outpost.returnlevel"), .toggle("outpost.invert")]),
                                         KitSection("TIMING", [.knob("outpost.latency")]),
                                         KitSection("OUTPUT", [.knob("outpost.mix")])],
                              effect: { OutpostDSP() })
        d.accent = Color(red: 0.62, green: 0.90, blue: 0.30)
        d.face = { InstrumentFaces.outpost($0) }
        d.onChange = { inst in
            // The pairs it uses open on the interface; a new LATENCY re-times the song (delay compensation).
            guard let dsp = inst.processor?.dsp as? OutpostDSP else { return }
            let v = inst.model.values
            dsp.use(send: Int(v[Outpost.send].rounded()), ret: Int(v[Outpost.ret].rounded()))
            let latency = min(max(Int(v[Outpost.latency].rounded()), 0), Outpost.maxLatency)
            if latency != dsp.reportedLatency {
                dsp.reportedLatency = latency
                inst.graphChanged?()
            }
        }
        return d
    }()
}

// MARK: - Displays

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
