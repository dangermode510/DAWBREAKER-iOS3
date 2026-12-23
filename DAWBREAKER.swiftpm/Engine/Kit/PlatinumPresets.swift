// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PLATINUM SYNTH: factory presets (original; their sounds are the built-in generated
// sources, `PlatinumGenerated`, so no audio file ships)

struct PlatinumPreset {
    let name: String
    let category: String
    let subcategory: String
    let character: String
    let rating: Int
    let notes: String
    let tags: [String]
    /// Parameter values that differ from the init sound (ids as in `Platinum.params`).
    let values: [String: Double]
    /// Source sounds: source key ("a"…"d") → (file, analysis mode).
    let files: [String: (file: String, mode: String)]
    var macroNames: [String] = Platinum.defaultMacroNames

    static let categories = ["Keys", "Bass", "Lead", "Pad", "Texture"]
    static let subcategories = ["Synth Keys", "Pluck", "Mallet", "Hybrid", "Electric"]
    static let characters = ["Glassy", "Dark", "Warm", "Gritty", "Evolving"]
}

enum PlatinumPresets {
    /// The eight macros' standard rows (matrix slots 1–8), and the main rack (chorus, delay, plate).
    static func base(_ macros: [Double] = [50, 30, 50, 30, 0, 0, 30, 15]) -> [String: Double] {
        var v: [String: Double] = [:]
        let rows: [(Int, Int, Double)] = [(13, Platinum.Dest.mf1Cutoff, 60), (14, Platinum.Dest.morphX, 50), (15, Platinum.Dest.width, 60),
                                          (16, Platinum.Dest.grainDensity, 50), (17, Platinum.Dest.ampAttack, 70), (18, Platinum.Dest.ampRelease, 60),
                                          (19, Platinum.Dest.reverbMix, 80), (20, Platinum.Dest.delayMix, 80)]
        for (k, row) in rows.enumerated() {
            v["pt.mx\(k + 1).src"] = Double(row.0); v["pt.mx\(k + 1).dst"] = Double(row.1); v["pt.mx\(k + 1).amt"] = row.2
        }
        for (k, m) in macros.enumerated() { v["pt.macro\(k + 1)"] = m }
        // Source filters and main filter 2 start off: a preset switches on what it uses (each
        // filter left running costs every voice).
        for s in Platinum.sources { v["pt.\(s).sf.on"] = 0 }
        v["pt.mf2.on"] = 0
        // Main rack: tape delay and plate (mix starts low; Space and Delay raise them). Slot 1 is
        // left for a preset's own colour (chorus, drive …).
        v["pt.fx.main.1.type"] = 0
        v["pt.fx.main.2.type"] = 2; v["pt.fx.main.2.p1"] = 45; v["pt.fx.main.2.p2"] = 35; v["pt.fx.main.2.p3"] = 5
        v["pt.fx.main.3.type"] = 3; v["pt.fx.main.3.p1"] = 60; v["pt.fx.main.3.p2"] = 40; v["pt.fx.main.3.p3"] = 10
        // XY pads: XY 1 = cutoff / resonance, XY 2 = grain density / additive tilt.
        let xyRows: [(Int, Int, Double)] = [(21, Platinum.Dest.mf1Cutoff, 40), (22, Platinum.Dest.mf1Res, 40),
                                            (23, Platinum.Dest.grainDensity, 50), (24, Platinum.Dest.addTilt, 50)]
        for (k, row) in xyRows.enumerated() {
            let s = 9 + k
            v["pt.mx\(s).src"] = Double(row.0); v["pt.mx\(s).dst"] = Double(row.1); v["pt.mx\(s).amt"] = row.2
        }
        return v
    }

    static func merge(_ a: [String: Double], _ b: [String: Double]) -> [String: Double] { a.merging(b) { $1 } }

    /// A source with only VA on.
    static func va(_ s: String, wave: Int, coarse: Double = 0, vol: Double = -6, uni: Int = 1) -> [String: Double] {
        ["pt.\(s).on": 1, "pt.\(s).va.on": 1, "pt.\(s).va.wave": Double(wave), "pt.\(s).va.coarse": coarse, "pt.\(s).vol": vol,
         "pt.\(s).va.uniOn": uni > 1 ? 1 : 0, "pt.\(s).va.uniVoices": Double(uni)]
    }

    /// The factory presets, levelled: a held three-note chord sits near -24 dBFS RMS with peaks
    /// under -6 dBFS, so stepping through them doesn't jump in loudness.
    static let all: [PlatinumPreset] = written.map { p in levelled(p, by: levels[p.name] ?? 0) }

    /// Level trims in dB, measured by holding C3 + G3 + E4 for 2.5 s at the default master.
    private static let levels: [String: Double] = [
        "After Hours Glass": 6, "Ashwood Chimes": 1.5, "Blue Hour Keys": -8, "Frost on Tape": 9.5, "Memory Static": -17,
        "Velvet Stairwell": 7, "Sub Current": -5.5, "Rubber Floor": -12, "Granite Pulse": -6.5, "Neon Ribbon": -2,
        "Choir Lead": 9, "Wire Saw": -3, "Slow Aurora": 2, "Paper Lanterns": -8.5, "Hollow Cathedral": -5.5,
        "Grain Fields": 5, "Dust Engine": -1.5, "Spectral Breath": 1.5, "Glass Rain": 8
    ]

    /// MASTER takes the trim up to its +6 dB top; the rest raises every playing source's volume.
    private static func levelled(_ p: PlatinumPreset, by dB: Double) -> PlatinumPreset {
        var v = p.values
        v["pt.master"] = min(dB, 6)
        let rest = dB - 6
        if rest > 0 {
            for (i, s) in Platinum.sources.enumerated() where (v["pt.\(s).on"] ?? (i == 0 ? 1 : 0)) >= 0.5 {
                v["pt.\(s).vol"] = min((v["pt.\(s).vol"] ?? -6) + rest, 6)
            }
        }
        return PlatinumPreset(name: p.name, category: p.category, subcategory: p.subcategory, character: p.character, rating: p.rating,
                              notes: p.notes, tags: p.tags, values: v, files: p.files, macroNames: p.macroNames)
    }

    private static let written: [PlatinumPreset] = [
        PlatinumPreset(name: "After Hours Glass", category: "Keys", subcategory: "Synth Keys", character: "Glassy", rating: 5,
                       notes: "A glassy keys patch with a soft granular vocal layer.", tags: ["KEYS", "EVOLVING", "TEMPO SYNC"],
                       values: merge(base([61, 42, 72, 28, 0, 0, 38, 17]), [
                        "pt.a.on": 1, "pt.a.va.on": 0, "pt.a.add.on": 1, "pt.a.spec.on": 0, "pt.a.add.shape": 0, "pt.a.vol": -3, "pt.a.route": 2,
                        "pt.a.add.partials": 16, "pt.a.add.pvar": 20, "pt.a.add.sym": -6, "pt.a.spec.vol": -14,
                        "pt.b.on": 1, "pt.b.va.on": 0, "pt.b.gran.on": 1, "pt.b.gran.density": 1, "pt.b.gran.size": 40, "pt.voices": 4, "pt.b.vol": -9, "pt.b.pan": -0.2, "pt.b.tune": 12, "pt.b.route": 0,
                                                "pt.d.on": 1, "pt.d.va.wave": 5, "pt.d.vol": -24, "pt.d.pan": 0.3, "pt.d.route": 7,
                        "pt.mf2.on": 1, "pt.mf1.type": 0, "pt.mf1.cutoff": 900, "pt.mf1.res": 22, "pt.mf2.type": 2, "pt.mf2.cutoff": 4200, "pt.mf2.res": 38,
                        "pt.env1.a": 24, "pt.env1.d": 850, "pt.env1.s": 48, "pt.env1.r": 1400,
                        "pt.fx.d.1.type": 4, "pt.fx.d.1.p1": 30, "pt.fx.d.1.p2": 40, "pt.fx.d.1.p3": 60,
                        "pt.arp.div": 5, "pt.arp.gate": 62, "pt.arp.swing": 14]),
                       files: ["a": ("gen:glass", "full"), "b": ("gen:choir", "sample")]),
        PlatinumPreset(name: "Ashwood Chimes", category: "Keys", subcategory: "Mallet", character: "Warm", rating: 4,
                       notes: "Bell partials over a soft triangle, with a short plate.", tags: ["KEYS", "MALLET"],
                       values: merge(base([55, 20, 50, 10, 0, 10, 35, 5]), [
                        "pt.a.va.on": 0, "pt.a.add.on": 1, "pt.a.add.shape": 5, "pt.a.add.partials": 16, "pt.a.route": 0,
                        "pt.b.on": 1, "pt.b.va.wave": 3, "pt.b.vol": -12, "pt.b.route": 0,
                        "pt.env1.a": 2, "pt.env1.d": 1600, "pt.env1.s": 0, "pt.env1.r": 1200, "pt.mf1.cutoff": 2400, "pt.voices": 6]),
                       files: [:]),
        PlatinumPreset(name: "Blue Hour Keys", category: "Keys", subcategory: "Electric", character: "Dark", rating: 4,
                       notes: "Rounded tine-like keys with a slow chorus.", tags: ["KEYS", "ELECTRIC"],
                       values: merge(base([35, 10, 60, 0, 0, 10, 25, 10]), [
                        "pt.a.va.on": 0, "pt.a.add.on": 1, "pt.a.add.shape": 3, "pt.a.add.fund": 80, "pt.a.add.fifths": 30, "pt.a.add.partials": 8,
                        "pt.b.on": 1, "pt.b.va.wave": 4, "pt.b.tune": 12, "pt.b.vol": -16,
                        "pt.env1.a": 3, "pt.env1.d": 2200, "pt.env1.s": 20, "pt.env1.r": 600, "pt.mf1.cutoff": 1200,
                        "pt.fx.main.1.type": 1, "pt.fx.main.1.p1": 30, "pt.fx.main.1.p2": 45, "pt.fx.main.1.p3": 45, "pt.voices": 6]), files: [:]),
        PlatinumPreset(name: "Frost on Tape", category: "Keys", subcategory: "Hybrid", character: "Evolving", rating: 3,
                       notes: "Spectral voice smear under square keys; the MSEG moves the morph.", tags: ["KEYS", "EVOLVING"],
                       values: merge(base([45, 60, 60, 40, 10, 30, 40, 20]), [
                        "pt.a.va.wave": 1, "pt.a.vol": -9, "pt.a.route": 0,
                        "pt.b.on": 1, "pt.b.va.on": 0, "pt.b.spec.on": 1, "pt.b.spec.mode": 1, "pt.b.vol": -6, "pt.b.route": 2, "pt.mf2.on": 1,
                        "pt.morph.on": 1, "pt.mx13.src": 5, "pt.mx13.dst": Double(Platinum.Dest.morphX), "pt.mx13.amt": 60,
                        "pt.mseg.time": 6, "pt.mseg.loop": 1, "pt.voices": 4]),
                       files: ["b": ("gen:voice", "full")]),
        PlatinumPreset(name: "Memory Static", category: "Keys", subcategory: "Synth Keys", character: "Gritty", rating: 4,
                       notes: "Pulse keys through drive, dust underneath.", tags: ["KEYS", "LO-FI"],
                       values: merge(base([50, 20, 40, 50, 0, 10, 20, 25]), [
                        "pt.a.va.wave": 2, "pt.a.va.sym": 30, "pt.a.vol": -6,
                        "pt.b.on": 1, "pt.b.va.on": 0, "pt.b.smp.on": 1, "pt.b.smp.loopOn": 1, "pt.b.smp.loopMode": 1, "pt.b.vol": -18,
                        "pt.fx.main.4.type": 4, "pt.fx.main.4.p1": 45, "pt.fx.main.4.p2": 35, "pt.fx.main.4.p3": 70,
                        "pt.env1.a": 4, "pt.env1.d": 700, "pt.env1.s": 40, "pt.env1.r": 500, "pt.voices": 6]),
                       files: ["b": ("gen:tape", "sample")]),
        PlatinumPreset(name: "Velvet Stairwell", category: "Keys", subcategory: "Pluck", character: "Warm", rating: 4,
                       notes: "Plucked string sample with a warm saw bed; the arp climbs two octaves.", tags: ["KEYS", "ARP"],
                       values: merge(base([50, 20, 50, 0, 0, 20, 30, 30]), [
                        "pt.a.va.on": 0, "pt.a.smp.on": 1, "pt.a.smp.vol": 0, "pt.a.vol": -3,
                        "pt.b.on": 1, "pt.b.va.wave": 0, "pt.b.vol": -15, "pt.b.route": 0,
                        "pt.arp.on": 1, "pt.arp.mode": 2, "pt.arp.octaves": 2, "pt.arp.div": 5,
                        "pt.env1.a": 2, "pt.env1.d": 900, "pt.env1.s": 30, "pt.env1.r": 500, "pt.voices": 6]),
                       files: ["a": ("gen:string", "full")]),
        PlatinumPreset(name: "Sub Current", category: "Bass", subcategory: "Synth Keys", character: "Dark", rating: 5,
                       notes: "Mono saw and sub with glide; Env 2 opens the filter.", tags: ["BASS", "MONO"],
                       values: merge(base([30, 0, 20, 0, 0, 0, 0, 0]), merge(va("a", wave: 0), merge(va("b", wave: 4, coarse: -12, vol: -4), [
                        "pt.mono": 1, "pt.glide": 60, "pt.mf1.type": 0, "pt.mf1.cutoff": 300, "pt.mf1.res": 35, "pt.mf.routing": 1, "pt.mf2.on": 0,
                        "pt.b.route": 0, "pt.mx13.src": 1, "pt.mx13.dst": Double(Platinum.Dest.mf1Cutoff), "pt.mx13.amt": 55,
                        "pt.env2.a": 2, "pt.env2.d": 300, "pt.env2.s": 10, "pt.env1.a": 2, "pt.env1.s": 90, "pt.env1.r": 120,
                        "pt.fx.main.1.on": 0, "pt.fx.main.2.on": 0]))), files: [:]),
        PlatinumPreset(name: "Rubber Floor", category: "Bass", subcategory: "Pluck", character: "Gritty", rating: 4,
                       notes: "Synced square bass with drive.", tags: ["BASS", "SYNC"],
                       values: merge(base([40, 0, 0, 30, 0, 0, 0, 0]), merge(va("a", wave: 1), [
                        "pt.a.va.sync": 45, "pt.mx13.src": 1, "pt.mx13.dst": Double(Platinum.Dest.mf1Cutoff), "pt.mx13.amt": 45,
                        "pt.mf1.cutoff": 500, "pt.mf2.on": 0, "pt.mf.routing": 1, "pt.env1.a": 1, "pt.env1.d": 400, "pt.env1.s": 50, "pt.env1.r": 90,
                        "pt.fx.main.4.type": 4, "pt.fx.main.4.p1": 40, "pt.fx.main.4.p3": 80, "pt.fx.main.3.on": 0])), files: [:]),
        PlatinumPreset(name: "Granite Pulse", category: "Bass", subcategory: "Hybrid", character: "Dark", rating: 3,
                       notes: "Additive organ low end with a sampled pluck on top.", tags: ["BASS"],
                       values: merge(base([35, 0, 20, 0, 0, 0, 10, 0]), [
                        "pt.a.va.on": 0, "pt.a.add.on": 1, "pt.a.add.shape": 4, "pt.a.add.partials": 24, "pt.a.tune": -12,
                        "pt.b.on": 1, "pt.b.va.on": 0, "pt.b.smp.on": 1, "pt.b.vol": -9, "pt.mf1.cutoff": 700, "pt.env1.s": 80, "pt.voices": 6]),
                       files: ["b": ("gen:string", "sample")]),
        PlatinumPreset(name: "Neon Ribbon", category: "Lead", subcategory: "Synth Keys", character: "Glassy", rating: 5,
                       notes: "Unison saw lead; LFO 1 adds vibrato from the mod wheel.", tags: ["LEAD", "UNISON"],
                       values: merge(base([65, 0, 70, 0, 0, 10, 25, 30]), merge(va("a", wave: 0, uni: 4), [
                        "pt.mono": 1, "pt.glide": 40, "pt.mf1.cutoff": 2400, "pt.mf2.on": 0, "pt.mf.routing": 1,
                        "pt.mx13.src": 3, "pt.mx13.dst": Double(Platinum.Dest.pitch), "pt.mx13.amt": 2, "pt.lfo1.rate": 5.5])), files: [:]),
        PlatinumPreset(name: "Choir Lead", category: "Lead", subcategory: "Hybrid", character: "Evolving", rating: 4,
                       notes: "A sung vowel resynthesised: pitch line corrected, formants held while you play.", tags: ["LEAD", "VOCAL"],
                       values: merge(base([55, 20, 40, 0, 0, 10, 35, 20]), [
                        "pt.a.va.on": 0, "pt.a.add.on": 1, "pt.a.add.shape": 0, "pt.a.pitch.on": 1, "pt.a.form.on": 1, "pt.a.form.mode": 1,
                        "pt.a.add.partials": 40, "pt.mono": 1, "pt.mf1.cutoff": 5000, "pt.mf2.on": 0, "pt.mf.routing": 1]),
                       files: ["a": ("gen:voice", "full")]),
        PlatinumPreset(name: "Wire Saw", category: "Lead", subcategory: "Electric", character: "Gritty", rating: 3,
                       notes: "Hard synced saw with phaser.", tags: ["LEAD"],
                       values: merge(base([60, 0, 30, 0, 0, 0, 15, 20]), merge(va("a", wave: 0), [
                        "pt.a.va.sync": 60, "pt.mx13.src": 3, "pt.mx13.dst": Double(Platinum.Dest.vaSym), "pt.mx13.amt": 30,
                        "pt.fx.main.4.type": 5, "pt.mf1.cutoff": 3000, "pt.mf2.on": 0, "pt.mf.routing": 1])), files: [:]),
        PlatinumPreset(name: "Slow Aurora", category: "Pad", subcategory: "Hybrid", character: "Evolving", rating: 5,
                       notes: "Glass partials, choir grains and a saw, morphing; the global LFO sweeps the plate.", tags: ["PAD", "MORPH"],
                       values: merge(base([50, 50, 80, 40, 60, 60, 60, 20]), [
                        "pt.a.va.on": 0, "pt.a.add.on": 1, "pt.a.add.shape": 6, "pt.a.add.partials": 12, "pt.a.add.panOn": 1,
                        "pt.b.on": 1, "pt.b.va.on": 0, "pt.b.gran.on": 1, "pt.b.gran.timeMode": 1, "pt.b.gran.stretch": 20, "pt.b.gran.density": 1, "pt.b.gran.size": 40,
                        "pt.c.on": 1, "pt.c.va.wave": 0, "pt.c.vol": -10,
                        "pt.morph.on": 1, "pt.mx13.src": 4, "pt.mx13.dst": Double(Platinum.Dest.morphY), "pt.mx13.amt": 40, "pt.lfo2.rate": 0.1,
                        "pt.mx14.src": 10, "pt.mx14.dst": Double(Platinum.Dest.reverbMix), "pt.mx14.amt": 20, "pt.glfo.rate": 0.05,
                        "pt.env1.a": 900, "pt.env1.s": 80, "pt.env1.r": 2500, "pt.mf1.cutoff": 1500, "pt.voices": 4]),
                       files: ["b": ("gen:choir", "sample")]),
        PlatinumPreset(name: "Paper Lanterns", category: "Pad", subcategory: "Synth Keys", character: "Warm", rating: 4,
                       notes: "Warm detuned saws, slow attack.", tags: ["PAD"],
                       values: merge(base([45, 10, 70, 0, 50, 50, 50, 10]), merge(va("a", wave: 0, uni: 3), merge(va("b", wave: 3, coarse: 12, vol: -14), [
                        "pt.env1.a": 700, "pt.env1.s": 85, "pt.env1.r": 1800, "pt.mf1.cutoff": 1100, "pt.voices": 6]))), files: [:]),
        PlatinumPreset(name: "Hollow Cathedral", category: "Pad", subcategory: "Hybrid", character: "Dark", rating: 4,
                       notes: "Formant-shaped additive organ, deep plate.", tags: ["PAD", "VOCAL"],
                       values: merge(base([35, 20, 60, 0, 40, 60, 75, 0]), [
                        "pt.a.va.on": 0, "pt.a.add.on": 1, "pt.a.add.shape": 4, "pt.a.add.partials": 24, "pt.a.form.on": 1, "pt.a.form.select": 3.4,
                        "pt.env1.a": 500, "pt.env1.s": 90, "pt.env1.r": 2200, "pt.mf1.cutoff": 2600, "pt.voices": 6]), files: [:]),
        PlatinumPreset(name: "Grain Fields", category: "Pad", subcategory: "Hybrid", character: "Evolving", rating: 4,
                       notes: "Scanning grains of a choir; Texture thickens them.", tags: ["PAD", "GRANULAR"],
                       values: merge(base([55, 30, 70, 50, 40, 60, 55, 10]), [
                        "pt.a.va.on": 0, "pt.a.gran.on": 1, "pt.a.gran.timeMode": 1, "pt.a.gran.stretch": 30, "pt.a.gran.size": 70,
                        "pt.a.gran.density": 2, "pt.voices": 4, "pt.env1.a": 600, "pt.env1.s": 90, "pt.env1.r": 2000, "pt.mf1.cutoff": 3000]),
                       files: ["a": ("gen:choir", "sample")]),
        PlatinumPreset(name: "Dust Engine", category: "Texture", subcategory: "Hybrid", character: "Gritty", rating: 3,
                       notes: "Looped tape dust through the B rack's drive.", tags: ["TEXTURE", "LO-FI"],
                       values: merge(base([50, 30, 60, 50, 20, 40, 40, 30]), [
                        "pt.a.va.on": 0, "pt.a.smp.on": 1, "pt.a.smp.loopOn": 1, "pt.a.smp.loopMode": 1, "pt.a.route": 5,
                        "pt.fx.b.1.type": 4, "pt.fx.b.1.p1": 55, "pt.fx.b.1.p3": 80, "pt.env1.a": 200, "pt.env1.s": 100, "pt.env1.r": 1500]),
                       files: ["a": ("gen:tape", "sample")]),
        PlatinumPreset(name: "Spectral Breath", category: "Texture", subcategory: "Hybrid", character: "Evolving", rating: 4,
                       notes: "A voice's spectrum as noise, blurred and frozen.", tags: ["TEXTURE", "SPECTRAL"],
                       values: merge(base([50, 40, 60, 30, 30, 50, 50, 20]), [
                        "pt.a.va.on": 0, "pt.a.spec.on": 1, "pt.a.spec.mode": 1, "pt.a.spec.fx1Type": 1, "pt.a.spec.fx1Mix": 60,
                        "pt.a.spec.fx1Len": 400, "pt.a.spec.fx2On": 1, "pt.a.spec.fx2Type": 2, "pt.a.spec.fx2Mix": 40, "pt.a.spec.fx2Len": 900,
                        "pt.env1.a": 300, "pt.env1.s": 90, "pt.env1.r": 1800, "pt.voices": 4]),
                       files: ["a": ("gen:voice", "full")]),
        PlatinumPreset(name: "Glass Rain", category: "Texture", subcategory: "Mallet", character: "Glassy", rating: 4,
                       notes: "Random arp over the glass bells, wide delay.", tags: ["TEXTURE", "ARP"],
                       values: merge(base([65, 20, 80, 0, 0, 30, 45, 45]), [
                        "pt.a.va.on": 0, "pt.a.smp.on": 1, "pt.arp.on": 1, "pt.arp.mode": 4, "pt.arp.octaves": 3, "pt.arp.div": 6,
                        "pt.env1.a": 1, "pt.env1.d": 1200, "pt.env1.s": 0, "pt.env1.r": 900, "pt.mf1.cutoff": 6000, "pt.voices": 6]),
                       files: ["a": ("gen:glass", "sample")])
    ]

    /// The init sound: source A's saw, the default filters, no FX.
    static let initValues: [String: Double] = [:]
}

// MARK: - What a preset saves besides the knobs

extension PlatinumPresets {
    /// A preset's source sounds as the plug-in keeps them (KitExtras.strings), and its name.
    static func extras(_ p: PlatinumPreset) -> [String: String] {
        var x: [String: String] = ["preset": p.name]
        for (key, f) in p.files {
            x["file.\(key)"] = f.file
            x["name.\(key)"] = PlatinumGenerated.name(f.file)
            x["mode.\(key)"] = f.mode
        }
        return x
    }

    /// Extras a preset replaces (sounds and the preset name); anything else stays.
    static func isPatchString(_ key: String) -> Bool {
        key == "preset" || ["file.", "name.", "mode."].contains { key.hasPrefix($0) }
    }
    static func isPatchNumber(_ key: String) -> Bool { key.hasPrefix("snap.") }

    static func preset(named name: String) -> PlatinumPreset? { all.first { $0.name == name } }
}

// MARK: - Transform snapshots
//
// Eight snapshots of the eight macros (the Simple page's transform pad). Picking one sets the
// macros to it (one undo step); dragging across the pad blends the snapshots round the finger.
// Until one is saved (KitExtras.numbers "snap.<n>") each is a fixed move away from the macros
// the patch had when loaded ("snap.base"), so every preset's pad does something sensible.

enum PlatinumSnapshots {
    static let names = ["Init", "Glow", "Dark", "Air", "Motion", "Wide", "Dust", "Bloom"]
    static let count = 8
    /// Pad layout: four across, two down.
    static let columns = 4, rows = 2

    /// Each default snapshot's move from the base, by macro (Brightness, Motion, Width, Texture,
    /// Attack, Release, Space, Delay).
    private static let moves: [[Double]] = [
        [0, 0, 0, 0, 0, 0, 0, 0],
        [25, 10, 5, 0, 0, 10, 15, 5],
        [-35, -10, -10, 10, 0, 0, 5, 0],
        [15, 5, 20, 0, 10, 20, 25, 10],
        [5, 45, 10, 10, 0, 0, 5, 15],
        [0, 10, 40, 0, 0, 5, 10, 10],
        [-10, 15, 0, 45, 0, 0, 5, 15],
        [10, 15, 15, 10, 40, 35, 30, 10]
    ]

    static func base(_ extras: KitExtras, values: [Double]) -> [Double] {
        if let b = extras.numbers["snap.base"], b.count == Platinum.macroCount { return b }
        return Platinum.macro.map { values[$0] }
    }

    /// Snapshot `k` (0-based): saved, or the default move from the base.
    static func macros(_ k: Int, extras: KitExtras, values: [Double]) -> [Double] {
        if let s = extras.numbers["snap.\(k + 1)"], s.count == Platinum.macroCount { return s }
        let b = base(extras, values: values)
        return (0..<Platinum.macroCount).map { min(max(b[$0] + moves[k][$0], 0), 100) }
    }

    static func isSaved(_ k: Int, _ extras: KitExtras) -> Bool { extras.numbers["snap.\(k + 1)"]?.count == Platinum.macroCount }

    /// Macros blended at a point on the pad (x, y 0…1): bilinear between the four snapshot
    /// centres round it.
    static func blend(x: Double, y: Double, extras: KitExtras, values: [Double]) -> [Double] {
        let fx = min(max(x, 0), 1) * Double(columns) - 0.5, fy = min(max(y, 0), 1) * Double(rows) - 0.5
        let c0 = min(max(Int(fx.rounded(.down)), 0), columns - 1), r0 = min(max(Int(fy.rounded(.down)), 0), rows - 1)
        let c1 = min(c0 + 1, columns - 1), r1 = min(r0 + 1, rows - 1)
        let tx = min(max(fx - Double(c0), 0), 1), ty = min(max(fy - Double(r0), 0), 1)
        let a = macros(r0 * columns + c0, extras: extras, values: values), b = macros(r0 * columns + c1, extras: extras, values: values)
        let c = macros(r1 * columns + c0, extras: extras, values: values), d = macros(r1 * columns + c1, extras: extras, values: values)
        return (0..<Platinum.macroCount).map { i in
            let top = a[i] + (b[i] - a[i]) * tx, bottom = c[i] + (d[i] - c[i]) * tx
            return top + (bottom - top) * ty
        }
    }
}
