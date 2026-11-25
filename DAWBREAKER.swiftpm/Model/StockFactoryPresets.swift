// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Factory presets of the stock plug-ins (2026-11-10)
//
// PRISM EQ, DOWNSHIFT, Q-Sampler and every kit plug-in (TRUEPHASE EQ … HORNLINE) come with
// factory presets, next to the ones MS26, Red Clip and Console E already had. A preset is the
// values it sets, by the plug-in's own parameter IDs (the one parameter map: automation, Learn
// and cards use the same IDs); everything it doesn't name goes back to the plug-in's default.
// What the plug-in holds that is not a knob stays: a loaded sample (Q-Sampler,
// MORPHEIND), learned curves (MIRROR EQ), PRISM EQ's analyzer and display settings.
//
// PRISM EQ presets name the bands they draw ("prismeq.2.freq" …): a band a preset names is
// switched on (a node on the display), the others are off.
//
// Where they show: Library › Plug-in Presets (a folder per plug-in, factory first), the PRESET
// key and Show Presets on slots and cards (Factory Presets), and search. Loading one is one
// undo step. Pure (no SwiftUI): tools/factorypresets/check.sh checks every value on Linux.

struct StockFactoryPreset: Hashable, Identifiable {
    let typeID: String
    let name: String
    /// The group inside the plug-in's list ("Vocals", "Drums" …).
    let folder: String
    let values: [String: Double]

    /// Also its Library and Favorites id.
    var id: String { "factory.\(typeID).\(name)" }
}

enum StockFactoryPresets {
    static let all: [StockFactoryPreset] = prism + downshift + quickSampler + kitEffects + kitInstruments + chop

    static func presets(for typeID: String) -> [StockFactoryPreset] { all.filter { $0.typeID == typeID } }

    // MARK: State

    /// PRISM EQ: a fresh patch with the preset's bands, keeping how the face is set up
    /// (analyzer, display range, piano strip).
    static func prismState(_ p: StockFactoryPreset, current: PrismPatch) -> PrismPatch {
        var out = PrismPatch()
        out.analyzer = current.analyzer
        out.displayRange = current.displayRange
        out.piano = current.piano
        out.analyzerResolution = current.analyzerResolution
        out.analyzerSpeed = current.analyzerSpeed
        out.analyzerRange = current.analyzerRange
        out.analyzerTilt = current.analyzerTilt
        // Bands first switched on, then their values (a shape before its slope or gain).
        for (id, _) in p.values {
            if let i = PrismParam.index(of: ParameterID(id)), i < PrismParam.outputIndex { out.bands[i / PrismParam.perBand].used = true }
        }
        for (id, v) in p.values.sorted(by: { $0.key < $1.key }) {
            if let i = PrismParam.index(of: ParameterID(id)) { PrismParam.set(i, v, in: &out) }
        }
        if let lin = p.values["prismeq.linear"] { out.linearPhase = lin >= 0.5 }
        if let c = p.values["prismeq.character"] { out.character = min(max(Int(c), 0), PrismPatch.characters.count - 1) }
        if let a = p.values["prismeq.autogain"] { out.autoGain = a >= 0.5 }
        out.sanitize()
        return out
    }

    /// DOWNSHIFT: its defaults with the preset's values.
    static func downshiftState(_ p: StockFactoryPreset) -> DownshiftPatch {
        var values = [Double](repeating: .nan, count: DownshiftParam.count)
        for (id, v) in p.values {
            if let i = DownshiftParam.index(of: ParameterID(id)) { values[i] = DownshiftParam.specs[i].clamped(v) }
        }
        var out = values.withUnsafeBufferPointer { DownshiftParam.applying(pointer: $0.baseAddress!, to: DownshiftPatch()) }
        out.sanitize()
        return out
    }

    /// Q-Sampler: the sound, its mode, slices and loop stay; every knob the preset names is
    /// set and the rest of the sound-shaping knobs go back to their defaults.
    static func quickSamplerState(_ p: StockFactoryPreset, current: QSPatch, specs: [ParameterSpec]) -> QSPatch {
        var out = current
        let keepsSample: Set<String> = ["qs.start", "qs.end", "qs.rootCents", "qs.loopCrossfade"]
        for spec in specs where !keepsSample.contains(spec.id.rawValue) {
            guard let a = QSAuto.byID[spec.id.rawValue] else { continue }
            a.set(spec.clamped(p.values[spec.id.rawValue] ?? spec.defaultValue), in: &out)
        }
        if p.values["qs.cutoff"] != nil || p.values["qs.resonance"] != nil { out.filterOn = (p.values["qs.filterOn"] ?? 1) >= 0.5 }
        out.sanitize()
        return out
    }

    /// A kit plug-in: every value at the preset's or its default; extras (samples, curves) stay.
    /// KARATE SAMPLER keeps the sound's chops and their set-up (`Chop.keptByPresets`).
    static func kitState(_ p: StockFactoryPreset, defaults: [String: Double], current: KitState?) -> KitState {
        var values = defaults
        if p.typeID == Chop.typeID, let current {
            for (id, v) in current.values where values[id] != nil && Chop.keptByPresets(id) { values[id] = v }
        }
        for (id, v) in p.values where values[id] != nil { values[id] = v }
        return KitState(values: values, extras: current?.extras ?? KitExtras())
    }

    // MARK: Helpers

    private static func set(_ typeID: String, _ folder: String, _ list: [(String, [String: Double])]) -> [StockFactoryPreset] {
        list.map { StockFactoryPreset(typeID: typeID, name: $0.0, folder: folder, values: $0.1) }
    }

    /// One PRISM EQ band: shape, frequency, gain, Q (and anything else, by field name).
    private static func band(_ n: Int, _ shape: PrismShape, _ freq: Double, gain: Double = 0, q: Double = 0.707,
                             _ extra: [String: Double] = [:]) -> [String: Double] {
        var v: [String: Double] = ["prismeq.\(n).shape": Double(shape.rawValue), "prismeq.\(n).freq": freq, "prismeq.\(n).q": q]
        if shape.hasGain { v["prismeq.\(n).gain"] = gain }
        for (k, x) in extra { v["prismeq.\(n).\(k)"] = x }
        return v
    }

    private static func merge(_ parts: [String: Double]...) -> [String: Double] {
        parts.reduce(into: [:]) { $0.merge($1) { _, new in new } }
    }

    /// Cut slopes by dB/oct, as PRISM's SLOPE steps count them.
    private static func slope(_ db: Int) -> Double { Double(PrismBand.slopes.firstIndex(of: db) ?? 3) }

    // MARK: PRISM EQ

    static let prism: [StockFactoryPreset] = {
        let t = "danger.prismeq"
        return set(t, "Vocals", [
            ("Vocal Clarity", merge(band(1, .lowCut, 90, ["slope": slope(18)]), band(2, .bell, 280, gain: -2.5, q: 1.2),
                                    band(3, .bell, 3200, gain: 2, q: 0.9), band(4, .highShelf, 11000, gain: 2.5, q: 0.7))),
            ("Vocal Air", merge(band(1, .lowCut, 80, ["slope": slope(12)]), band(2, .highShelf, 12000, gain: 4, q: 0.6))),
            ("De-Harsh Vocal", merge(band(1, .lowCut, 85, ["slope": slope(18)]),
                                     band(2, .bell, 3500, gain: 0, q: 2, ["dyn": 1, "range": -6, "thresh": -32]),
                                     band(3, .bell, 7000, gain: 0, q: 3, ["dyn": 1, "range": -8, "thresh": -36]))),
            ("Podcast Voice", merge(band(1, .lowCut, 70, ["slope": slope(24)]), band(2, .bell, 180, gain: 1.5, q: 0.8),
                                    band(3, .bell, 400, gain: -3, q: 1), band(4, .bell, 2500, gain: 2, q: 1))),
            ("Backing Vocals Tuck", merge(band(1, .lowCut, 150, ["slope": slope(18)]), band(2, .bell, 1000, gain: -2, q: 0.7),
                                          band(3, .highShelf, 9000, gain: 1.5, q: 0.7))),
        ]) + set(t, "Drums", [
            ("Kick Punch", merge(band(1, .lowCut, 30, ["slope": slope(24)]), band(2, .bell, 60, gain: 3, q: 1.4),
                                 band(3, .bell, 350, gain: -4, q: 1.5), band(4, .bell, 3500, gain: 3, q: 1.2))),
            ("Snare Crack", merge(band(1, .lowCut, 90, ["slope": slope(12)]), band(2, .bell, 200, gain: 2, q: 1.2),
                                  band(3, .bell, 900, gain: -2, q: 1.5), band(4, .bell, 5000, gain: 3, q: 1))),
            ("Overheads Shine", merge(band(1, .lowCut, 250, ["slope": slope(18)]), band(2, .bell, 600, gain: -1.5, q: 1),
                                      band(3, .highShelf, 10000, gain: 3, q: 0.7))),
            ("Drum Bus Weight", merge(band(1, .lowShelf, 80, gain: 2.5, q: 0.7), band(2, .bell, 450, gain: -2, q: 0.9),
                                      band(3, .highShelf, 8000, gain: 2, q: 0.7))),
        ]) + set(t, "Bass", [
            ("Bass Definition", merge(band(1, .lowCut, 35, ["slope": slope(24)]), band(2, .bell, 90, gain: 2, q: 1),
                                      band(3, .bell, 250, gain: -2.5, q: 1.4), band(4, .bell, 800, gain: 2.5, q: 1.2))),
            ("Ducked by Kick", merge(band(1, .bell, 60, gain: 0, q: 1.2, ["dyn": 1, "range": -8, "thresh": -30, "key": 1]))),
            ("Sub Tighten", merge(band(1, .lowCut, 28, ["slope": slope(48)]), band(2, .bell, 50, gain: 0, q: 1.5, ["dyn": 1, "range": -5, "thresh": -24]))),
        ]) + set(t, "Instruments", [
            ("Acoustic Guitar", merge(band(1, .lowCut, 100, ["slope": slope(18)]), band(2, .bell, 220, gain: -2.5, q: 1.2),
                                      band(3, .highShelf, 9000, gain: 2.5, q: 0.7))),
            ("Electric Guitar Mids", merge(band(1, .lowCut, 90, ["slope": slope(12)]), band(2, .highCut, 9000, ["slope": slope(12)]),
                                           band(3, .bell, 1600, gain: 2.5, q: 1))),
            ("Piano Clarity", merge(band(1, .lowCut, 45, ["slope": slope(12)]), band(2, .bell, 300, gain: -2, q: 0.9),
                                    band(3, .bell, 4500, gain: 1.5, q: 0.8))),
            ("Synth Pad Space", merge(band(1, .lowCut, 200, ["slope": slope(24)]), band(2, .bell, 800, gain: -2, q: 0.7),
                                      band(3, .highShelf, 6000, gain: -2, q: 0.6))),
            ("Telephone", merge(band(1, .lowCut, 400, ["slope": slope(48)]), band(2, .highCut, 3200, ["slope": slope(48)]),
                                band(3, .bell, 1500, gain: 4, q: 1.5))),
        ]) + set(t, "Mix & Master", [
            ("Gentle Master", merge(band(1, .lowCut, 22, ["slope": slope(24)]), band(2, .lowShelf, 90, gain: 1, q: 0.7),
                                    band(3, .bell, 300, gain: -1, q: 0.8), band(4, .highShelf, 12000, gain: 1.5, q: 0.6),
                                    ["prismeq.linear": 1])),
            ("Mud Cut", merge(band(1, .bell, 300, gain: -3, q: 1))),
            ("Mid / Side Width", merge(band(1, .lowCut, 120, ["slope": slope(12), "place": Double(PrismPlacement.side.rawValue)]),
                                       band(2, .highShelf, 8000, gain: 2.5, q: 0.7, ["place": Double(PrismPlacement.side.rawValue)]))),
            ("Warm Tilt", merge(band(1, .tiltShelf, 900, gain: -1.5, q: 0.7), ["prismeq.character": 2])),
            ("Bright Tilt", merge(band(1, .tiltShelf, 900, gain: 1.5, q: 0.7))),
        ])
    }()

    // MARK: DOWNSHIFT

    static let downshift: [StockFactoryPreset] = {
        let t = "danger.downshift"
        return set(t, "Grooves", [
            ("Half Speed All Audio", ["downshift.gear": 1, "downshift.loop": 9, "downshift.smooth": 10, "downshift.smoothmode": 1]),
            ("Half-Time Groove", ["downshift.gear": 1, "downshift.loop": 5, "downshift.smooth": 10, "downshift.smoothmode": 1]),
            ("Triplet Drag", ["downshift.gear": 0, "downshift.loop": 5, "downshift.smooth": 8, "downshift.smoothmode": 0]),
            ("Two-Bar Slowdown", ["downshift.gear": 1, "downshift.loop": 6, "downshift.smooth": 20, "downshift.smoothmode": 1]),
            ("Quarter Speed Drone", ["downshift.gear": 2, "downshift.loop": 7, "downshift.smooth": 120, "downshift.smoothmode": 2]),
        ]) + set(t, "Pitch", [
            ("Octave Down", ["downshift.gear": 1, "downshift.loop": 0, "downshift.smooth": 4, "downshift.smoothmode": 1]),
            ("Fifth Down", ["downshift.gear": 0, "downshift.loop": 0, "downshift.smooth": 4, "downshift.smoothmode": 1]),
            ("Sub Doubler", ["downshift.gear": 1, "downshift.loop": 1, "downshift.smooth": 6, "downshift.smoothmode": 1,
                             "downshift.bandhigh": 250, "downshift.mix": 50]),
        ]) + set(t, "FX", [
            ("Tape Stop Drop", ["downshift.gear": 2, "downshift.loop": 5, "downshift.smooth": 300, "downshift.smoothmode": 3,
                                "downshift.fadein": 3, "downshift.fadeout": 3]),
            ("Swell Pads", ["downshift.gear": 1, "downshift.loop": 6, "downshift.smooth": 400, "downshift.smoothmode": 2, "downshift.mix": 60]),
            ("Slowed Highs Only", ["downshift.gear": 1, "downshift.loop": 5, "downshift.bandlow": 2500, "downshift.smoothmode": 1]),
            ("Build Into Drop", ["downshift.gear": 1, "downshift.loop": 5, "downshift.fadein": 7, "downshift.fadeout": 0]),
        ])
    }()

    // MARK: Q-Sampler

    static let quickSampler: [StockFactoryPreset] = {
        let t = "danger.quicksampler"
        return set(t, "Keys & Pads", [
            ("Soft Pad", ["qs.ampAttack": 0.6, "qs.ampDecay": 1.5, "qs.ampSustain": 0.8, "qs.ampRelease": 1.8,
                          "qs.filterOn": 1, "qs.cutoff": 3500, "qs.resonance": 0.1, "qs.velocity": 0.4]),
            ("Plucked", ["qs.ampAttack": 0.001, "qs.ampDecay": 0.35, "qs.ampSustain": 0, "qs.ampRelease": 0.25,
                         "qs.filterOn": 1, "qs.cutoff": 1800, "qs.filterEnvDepth": 0.45, "qs.filterDecay": 0.25]),
            ("Dark Keys", ["qs.filterOn": 1, "qs.cutoff": 1200, "qs.resonance": 0.15, "qs.filterKeyTracking": 0.5,
                           "qs.ampRelease": 0.4]),
            ("Wobble Pad", ["qs.ampAttack": 0.3, "qs.ampRelease": 1.2, "qs.filterOn": 1, "qs.cutoff": 2400,
                            "qs.lfo2Rate": 0.4, "qs.lfo2Amount": 0.5]),
        ]) + set(t, "Bass & Leads", [
            ("Sub Bass", ["qs.coarse": -12, "qs.filterOn": 1, "qs.cutoff": 600, "qs.ampRelease": 0.1, "qs.velocity": 0.5]),
            ("Glide Lead", ["qs.glide": 0.12, "qs.filterOn": 1, "qs.cutoff": 5000, "qs.resonance": 0.2, "qs.drive": 0.3]),
            ("Vibrato Lead", ["qs.lfo1Rate": 5.5, "qs.lfo1Amount": 0.15, "qs.ampRelease": 0.3]),
        ]) + set(t, "Drums & FX", [
            ("Punchy Hit", ["qs.ampAttack": 0, "qs.ampDecay": 0.25, "qs.ampSustain": 0, "qs.ampRelease": 0.05,
                            "qs.pitchEnvDepth": 7, "qs.pitchEnvTime": 0.03, "qs.drive": 0.25, "qs.filterOn": 1]),
            ("808 Drop", ["qs.pitchEnvDepth": 12, "qs.pitchEnvTime": 0.08, "qs.ampDecay": 1.2, "qs.ampSustain": 0, "qs.ampRelease": 0.3,
                          "qs.drive": 0.35, "qs.filterOn": 1]),
            ("Lo-Fi Chop", ["qs.filterOn": 1, "qs.cutoff": 3000, "qs.drive": 0.5, "qs.fine": -12, "qs.ampRelease": 0.05]),
            ("Riser", ["qs.pitchEnvDepth": -24, "qs.pitchEnvTime": 2.5, "qs.ampAttack": 1.5, "qs.ampRelease": 0.8]),
        ])
    }()

    // MARK: Kit effects

    static let kitEffects: [StockFactoryPreset] =
        set("danger.truephase", "Mixing", [
            ("Clean Low End", ["truephase.on1": 1, "truephase.freq1": 30, "truephase.gain1": 3, "truephase.freq3": 220, "truephase.gain3": -2]),
            ("Vocal Presence", ["truephase.on1": 1, "truephase.freq1": 90, "truephase.freq4": 350, "truephase.gain4": -2,
                                "truephase.freq6": 3500, "truephase.gain6": 2, "truephase.freq7": 12000, "truephase.gain7": 2]),
            ("Master Polish", ["truephase.on1": 1, "truephase.freq1": 22, "truephase.freq2": 70, "truephase.gain2": 1,
                               "truephase.freq4": 400, "truephase.gain4": -1, "truephase.freq7": 13000, "truephase.gain7": 1.5]),
            ("Drum Bus Snap", ["truephase.freq2": 70, "truephase.gain2": 2, "truephase.freq4": 450, "truephase.gain4": -2.5,
                               "truephase.freq6": 5000, "truephase.gain6": 2.5]),
            ("Band Limit", ["truephase.on1": 1, "truephase.freq1": 150, "truephase.on8": 1, "truephase.freq8": 8000]),
        ])
        + set("danger.mirror", "Matching", [
            ("Full Match", ["mirror.amount": 100, "mirror.smooth": 0.4, "mirror.range": 12]),
            ("Gentle Match", ["mirror.amount": 50, "mirror.smooth": 0.7, "mirror.range": 6]),
            ("Tone Only (No Lows)", ["mirror.amount": 80, "mirror.lowcut": 150, "mirror.range": 9]),
            ("Exaggerate", ["mirror.amount": 150, "mirror.smooth": 0.5, "mirror.range": 18]),
            ("Opposite", ["mirror.amount": -100, "mirror.smooth": 0.6]),
        ])
        + set("danger.quadpress", "Dynamics", [
            ("Gentle Glue", ["quadpress.thresh1": -20, "quadpress.ratio1": 1.8, "quadpress.thresh2": -20, "quadpress.ratio2": 1.6,
                             "quadpress.thresh3": -20, "quadpress.ratio3": 1.6, "quadpress.thresh4": -22, "quadpress.ratio4": 1.8]),
            ("Master Control", ["quadpress.x1": 100, "quadpress.x2": 800, "quadpress.x3": 6000,
                                "quadpress.thresh1": -16, "quadpress.ratio1": 2.5, "quadpress.attack1": 30, "quadpress.release1": 300,
                                "quadpress.thresh2": -18, "quadpress.ratio2": 1.8, "quadpress.thresh3": -18, "quadpress.ratio3": 1.8,
                                "quadpress.thresh4": -20, "quadpress.ratio4": 2.2, "quadpress.attack4": 3]),
            ("Vocal De-Ess", ["quadpress.x3": 6000, "quadpress.thresh1": 0, "quadpress.ratio1": 1, "quadpress.thresh2": 0, "quadpress.ratio2": 1,
                              "quadpress.thresh3": -24, "quadpress.ratio3": 3, "quadpress.thresh4": -30, "quadpress.ratio4": 6,
                              "quadpress.attack4": 1, "quadpress.release4": 60]),
            ("Tighten Bass", ["quadpress.x1": 90, "quadpress.thresh1": -22, "quadpress.ratio1": 4, "quadpress.attack1": 15,
                              "quadpress.release1": 150, "quadpress.thresh2": 0, "quadpress.ratio2": 1,
                              "quadpress.thresh3": 0, "quadpress.ratio3": 1, "quadpress.thresh4": 0, "quadpress.ratio4": 1]),
            ("Upward Air", ["quadpress.thresh4": -30, "quadpress.ratio4": 1.5, "quadpress.gain4": 3, "quadpress.mix": 70]),
            ("Parallel Squash", ["quadpress.thresh1": -36, "quadpress.ratio1": 8, "quadpress.thresh2": -36, "quadpress.ratio2": 8,
                                 "quadpress.thresh3": -36, "quadpress.ratio3": 8, "quadpress.thresh4": -36, "quadpress.ratio4": 8,
                                 "quadpress.attack2": 2, "quadpress.attack3": 2, "quadpress.mix": 40, "quadpress.output": 3]),
        ])
        + set("danger.halo", "Spaces", [
            ("Vocal Plate", ["halo.room": 3, "halo.predelay": 30, "halo.decay": 1.8, "halo.size": 55, "halo.lowcut": 180, "halo.mix": 22]),
            ("Small Room", ["halo.room": 0, "halo.predelay": 5, "halo.decay": 0.6, "halo.size": 30, "halo.early": 60, "halo.mix": 18]),
            ("Concert Hall", ["halo.room": 1, "halo.predelay": 25, "halo.decay": 3.2, "halo.size": 80, "halo.mix": 25]),
            ("Drum Chamber", ["halo.room": 2, "halo.predelay": 10, "halo.decay": 1.2, "halo.size": 45, "halo.density": 85, "halo.mix": 20]),
            ("Cathedral", ["halo.room": 4, "halo.predelay": 40, "halo.decay": 8, "halo.size": 95, "halo.mix": 30]),
        ]) + set("danger.halo", "Atmospheres", [
            ("Endless Bloom", ["halo.room": 5, "halo.decay": 18, "halo.size": 100, "halo.moddepth": 50, "halo.mix": 40]),
            ("Dark Wash", ["halo.room": 7, "halo.decay": 5, "halo.highcut": 4500, "halo.highmult": 0.3, "halo.mix": 35]),
            ("Freeze Pad", ["halo.room": 6, "halo.decay": 12, "halo.freeze": 1, "halo.mix": 50]),
        ])
        + set("danger.tapgrid", "Delays", [
            ("Quarter Echo", ["tapgrid.taps": 1, "tapgrid.grid": 7, "tapgrid.feedback": 35, "tapgrid.fbtap": 1, "tapgrid.mix": 25,
                              "tapgrid.pan1": 0, "tapgrid.level1": -4]),
            ("Ping-Pong Eighths", ["tapgrid.taps": 2, "tapgrid.grid": 5, "tapgrid.feedback": 40, "tapgrid.fbtap": 2, "tapgrid.mix": 28,
                                   "tapgrid.pan1": -1, "tapgrid.pan2": 1]),
            ("Dotted Throw", ["tapgrid.sync": 0, "tapgrid.taps": 1, "tapgrid.time1": 375, "tapgrid.feedback": 45, "tapgrid.fbtap": 1,
                              "tapgrid.mix": 30, "tapgrid.pan1": 0, "tapgrid.highcut": 6000]),
            ("Slapback", ["tapgrid.sync": 0, "tapgrid.taps": 1, "tapgrid.time1": 110, "tapgrid.level1": -6, "tapgrid.pan1": 0,
                          "tapgrid.feedback": 0, "tapgrid.mix": 30]),
            ("Rhythmic Cascade", ["tapgrid.taps": 8, "tapgrid.grid": 3, "tapgrid.feedback": 15, "tapgrid.fbtap": 8, "tapgrid.mix": 30]),
            ("Octave Shimmer Taps", ["tapgrid.taps": 4, "tapgrid.grid": 5, "tapgrid.pitch2": 12, "tapgrid.pitch4": 12,
                                     "tapgrid.feedback": 30, "tapgrid.mix": 30, "tapgrid.lowcut": 400]),
            ("Dub Delay", ["tapgrid.taps": 1, "tapgrid.grid": 6, "tapgrid.feedback": 70, "tapgrid.fbtap": 1, "tapgrid.lowcut": 300,
                           "tapgrid.highcut": 3500, "tapgrid.cutoff1": 2500, "tapgrid.pan1": 0, "tapgrid.mix": 30]),
        ])
        + set("danger.offset", "Alignment", [
            ("Flip Left Polarity", ["offset.flipL": 1]),
            ("Flip Right Polarity", ["offset.flipR": 1]),
            ("Swap Sides", ["offset.swap": 1]),
            ("Haas Widen", ["offset.right": 960]),
            ("Mic Distance Fix (1 ms)", ["offset.left": 48, "offset.right": 48, "offset.link": 1]),
        ])
        + set("danger.mangle", "Distortion", [
            ("Warm Tube", ["mangle.drive": 0, "mangle.amount": 25, "mangle.tone": 8000, "mangle.mode": 0, "mangle.cutoff": 12000]),
            ("Fuzz Box", ["mangle.drive": 1, "mangle.amount": 70, "mangle.tone": 5000, "mangle.squash": 40]),
            ("Wavefolder", ["mangle.drive": 2, "mangle.amount": 55, "mangle.cutoff": 6000, "mangle.reso": 30]),
            ("Bit Crusher", ["mangle.drive": 4, "mangle.amount": 60, "mangle.mix": 70]),
            ("Drum Smash", ["mangle.drive": 0, "mangle.amount": 60, "mangle.squash": 70, "mangle.thump": 4, "mangle.mix": 50]),
        ]) + set("danger.mangle", "Filters", [
            ("Auto-Wah", ["mangle.order": 1, "mangle.mode": 1, "mangle.cutoff": 500, "mangle.reso": 60, "mangle.envamt": 70,
                          "mangle.envatk": 4, "mangle.envrel": 150, "mangle.amount": 15]),
            ("Tempo Sweep", ["mangle.order": 1, "mangle.mode": 0, "mangle.cutoff": 1500, "mangle.reso": 45, "mangle.lfoamt": 60,
                             "mangle.lfosync": 1, "mangle.lfodiv": 2, "mangle.amount": 10]),
            ("Radio", ["mangle.mode": 1, "mangle.cutoff": 1800, "mangle.reso": 20, "mangle.drive": 0, "mangle.amount": 40]),
            ("Stutter Gate", ["mangle.mode": 0, "mangle.cutoff": 8000, "mangle.lfoamt": 90, "mangle.lfoshape": 2, "mangle.lfodiv": 6,
                              "mangle.amount": 10]),
        ])
        + set("danger.finisher", "Mastering", [
            ("Streaming Ready", ["finisher.target": 1, "finisher.character": 0, "finisher.glue": 30, "finisher.ceiling": -1]),
            ("Warm Master", ["finisher.target": 1, "finisher.character": 1, "finisher.glue": 40, "finisher.eq2": 1, "finisher.eq6": -0.5]),
            ("Punchy Beat", ["finisher.target": 2, "finisher.character": 2, "finisher.glue": 50, "finisher.eq1": 1.5, "finisher.eq5": 1]),
            ("Open and Airy", ["finisher.target": 1, "finisher.character": 3, "finisher.eq6": 2, "finisher.width": 120]),
            ("Loud Club", ["finisher.target": 3, "finisher.character": 2, "finisher.glue": 60, "finisher.ceiling": -0.5]),
            ("Gentle Dynamic", ["finisher.target": 0, "finisher.character": 0, "finisher.glue": 15, "finisher.ceiling": -1.5]),
        ])
        + set("danger.pitchline", "Vocals", [
            ("Natural Vocal", ["pitchline.speed": 60, "pitchline.amount": 85, "pitchline.humanize": 40, "pitchline.flex": 30, "pitchline.vibrato": 60]),
            ("Tight Pop", ["pitchline.speed": 15, "pitchline.amount": 100, "pitchline.humanize": 20, "pitchline.vibrato": 20]),
            ("Hard Tune", ["pitchline.speed": 0, "pitchline.amount": 100, "pitchline.humanize": 0, "pitchline.flex": 0, "pitchline.vibrato": 0]),
            ("Gentle Fix", ["pitchline.speed": 120, "pitchline.amount": 60, "pitchline.humanize": 60, "pitchline.flex": 60, "pitchline.vibrato": 80]),
            ("Classic Hard Tune", ["pitchline.style": 1, "pitchline.speed": 0, "pitchline.amount": 100, "pitchline.humanize": 0, "pitchline.vibrato": 0]),
            ("Studio Polish", ["pitchline.mode": 2, "pitchline.speed": 40, "pitchline.amount": 90, "pitchline.humanize": 30, "pitchline.flex": 20, "pitchline.vibrato": 60]),
        ]) + set("danger.pitchline", "Voices", [
            ("Soprano Lead", ["pitchline.range": 0, "pitchline.speed": 30, "pitchline.humanize": 30, "pitchline.vibrato": 50]),
            ("Tenor Lead", ["pitchline.range": 1, "pitchline.speed": 30, "pitchline.humanize": 30, "pitchline.vibrato": 50]),
            ("Deep Bass Voice", ["pitchline.range": 2, "pitchline.speed": 45, "pitchline.humanize": 40]),
        ]) + set("danger.pitchline", "Effects", [
            ("Octave Down", ["pitchline.transpose": -12, "pitchline.speed": 20]),
            ("Fifth Up", ["pitchline.transpose": 7, "pitchline.speed": 20]),
            ("Big Voice", ["pitchline.formant": -5, "pitchline.speed": 30, "pitchline.humanize": 30]),
            ("Small Voice", ["pitchline.formant": 5, "pitchline.speed": 30, "pitchline.humanize": 30]),
        ])
        + set("danger.defuse", "Vocals", [
            ("Smooth Vocal", ["defuse.depth": 5, "defuse.sharp": 50, "defuse.select": 40, "defuse.low": 150, "defuse.high": 12_000]),
            ("Harsh Vocal Fix", ["defuse.depth": 9, "defuse.sharp": 60, "defuse.select": 30, "defuse.attack": 2, "defuse.release": 40,
                                 "defuse.low": 1500, "defuse.high": 9000, "defuse.highweight": 140]),
            ("Soft Sibilance", ["defuse.depth": 8, "defuse.sharp": 40, "defuse.select": 30, "defuse.attack": 0, "defuse.release": 50,
                                "defuse.low": 2000, "defuse.high": 12_000, "defuse.lowweight": 0]),
        ]) + set("danger.defuse", "Instruments", [
            ("Boxy Room Cleanup", ["defuse.depth": 7, "defuse.sharp": 30, "defuse.select": 40, "defuse.attack": 20, "defuse.release": 150,
                                   "defuse.low": 120, "defuse.high": 1200]),
            ("Tame Bright Guitar", ["defuse.depth": 6, "defuse.sharp": 60, "defuse.select": 40, "defuse.low": 1500, "defuse.high": 8000]),
            ("Ringing Snare", ["defuse.depth": 10, "defuse.sharp": 80, "defuse.select": 30, "defuse.attack": 0, "defuse.release": 120,
                               "defuse.low": 150, "defuse.high": 6000]),
        ]) + set("danger.defuse", "Mix and Master", [
            ("Gentle Master", ["defuse.depth": 2.5, "defuse.sharp": 50, "defuse.select": 50, "defuse.attack": 10, "defuse.release": 120,
                               "defuse.low": 200, "defuse.high": 16_000, "defuse.mix": 70]),
            ("Side Only Smoothing", ["defuse.mode": 4, "defuse.depth": 6, "defuse.sharp": 50, "defuse.select": 40, "defuse.low": 800]),
            ("Harsh Bus Smoothing", ["defuse.mode": 2, "defuse.depth": 4, "defuse.sharp": 40, "defuse.select": 50, "defuse.low": 2000,
                                     "defuse.high": 10_000]),
        ]) + timebomb + newEffects + vintageCompressors

    /// OPTO, FET, VCA, RED COMP and BUS COMP (2026-11-25): starting points as engineers set the
    /// hardware. FET ratio values are the button set less one (4 = 0, 8 = 1, 12 = 3, 20 = 7, all four = 14).
    static let vintageCompressors: [StockFactoryPreset] =
        set("danger.opto", "Vocals", [
            ("Smooth Vocal Leveling", ["opto.peak": 45, "opto.gain": 59.2]),
            ("Gentle Vocal Ride", ["opto.peak": 32, "opto.gain": 54.4]),
            ("Bright Vocal Limit", ["opto.peak": 50, "opto.gain": 67.8, "opto.mode": 1, "opto.emphasis": 60]),
        ]) + set("danger.opto", "Instruments", [
            ("Bass Leveler", ["opto.peak": 55, "opto.gain": 64.3]),
            ("Acoustic Guitar Glue", ["opto.peak": 38, "opto.gain": 56.1]),
            ("Mix Bus Leveling", ["opto.peak": 25, "opto.gain": 51.9, "opto.emphasis": 30]),
        ])
        + set("danger.fet", "Vocals", [
            ("Vocal Presence", ["fet.input": 30, "fet.output": 26, "fet.attack": 3, "fet.release": 5, "fet.ratio": 0]),
            ("Rap Vocal Control", ["fet.input": 34, "fet.output": 26, "fet.attack": 5, "fet.release": 6, "fet.ratio": 1]),
        ]) + set("danger.fet", "Drums", [
            ("All Buttons Room", ["fet.input": 36, "fet.output": 30, "fet.attack": 7, "fet.release": 7, "fet.ratio": 14]),
            ("Snare Smack", ["fet.input": 30, "fet.output": 27, "fet.attack": 1, "fet.release": 6, "fet.ratio": 1]),
            ("Drum Bus Grit", ["fet.input": 32, "fet.output": 26, "fet.attack": 2, "fet.release": 7, "fet.ratio": 0]),
        ]) + set("danger.fet", "Bass", [
            ("Bass Peak Limit", ["fet.input": 32, "fet.output": 26, "fet.attack": 4, "fet.release": 4, "fet.ratio": 3]),
            ("Brick Wall", ["fet.input": 36, "fet.output": 25, "fet.attack": 6, "fet.release": 5, "fet.ratio": 7]),
        ])
        + set("danger.vca", "Drums", [
            ("Kick Punch", ["vca.threshold": 490, "vca.ratio": 4, "vca.output": 5]),
            ("Snare Snap", ["vca.threshold": 400, "vca.ratio": 5, "vca.output": 6]),
            ("Drum Bus Squash", ["vca.threshold": 270, "vca.ratio": 6, "vca.output": 10]),
        ]) + set("danger.vca", "Bass & Instruments", [
            ("Bass Even Out", ["vca.threshold": 520, "vca.ratio": 3, "vca.output": 4]),
            ("Guitar Tighten", ["vca.threshold": 620, "vca.ratio": 2, "vca.output": 2]),
            ("Hard Limit", ["vca.threshold": 620, "vca.ratio": 8, "vca.output": 5]),
        ])
        + set("danger.redcomp", "Mix and Master", [
            ("Mix Bus Glue", ["redcomp.ratio": 1, "redcomp.threshold": -22, "redcomp.attack": 6, "redcomp.auto": 1, "redcomp.makeup": 2]),
            ("Loud Master", ["redcomp.ratio": 1, "redcomp.threshold": -20, "redcomp.attack": 6, "redcomp.auto": 1, "redcomp.makeup": 4,
                             "redcomp.limit": 1, "redcomp.limthresh": 10]),
            ("Gentle Master", ["redcomp.ratio": 0, "redcomp.threshold": -20, "redcomp.attack": 7, "redcomp.release": 0.8, "redcomp.makeup": 1]),
        ]) + set("danger.redcomp", "Parallel", [
            ("Parallel Drums", ["redcomp.ratio": 4, "redcomp.threshold": -40, "redcomp.attack": 1, "redcomp.release": 0.2,
                                "redcomp.makeup": 16, "redcomp.mix": 45]),
            ("Vocal Thickener", ["redcomp.ratio": 3, "redcomp.threshold": -35, "redcomp.attack": 3, "redcomp.auto": 1,
                                 "redcomp.makeup": 12, "redcomp.mix": 40]),
        ])
        + set("danger.buscomp", "Mix and Master", [
            ("Classic Mix Glue", ["buscomp.threshold": -4, "buscomp.ratio": 1, "buscomp.attack": 3, "buscomp.release": 4, "buscomp.makeup": 2]),
            ("Master Touch", ["buscomp.threshold": -2, "buscomp.ratio": 0, "buscomp.attack": 4, "buscomp.release": 4, "buscomp.makeup": 1,
                              "buscomp.hpf": 90]),
        ]) + set("danger.buscomp", "Drums", [
            ("Drum Bus Pump", ["buscomp.threshold": -10, "buscomp.ratio": 2, "buscomp.attack": 3, "buscomp.release": 0, "buscomp.makeup": 4]),
            ("Parallel Smash", ["buscomp.threshold": -15, "buscomp.ratio": 2, "buscomp.attack": 0, "buscomp.release": 1, "buscomp.makeup": 10,
                                "buscomp.mix": 40]),
            ("Room Glue", ["buscomp.threshold": -6, "buscomp.ratio": 1, "buscomp.attack": 2, "buscomp.release": 4, "buscomp.makeup": 3,
                           "buscomp.hpf": 150]),
        ])

    /// LUFS METER, SCANNER, BUNKER, BLAST RADIUS, SHRAPNEL and DETONATOR (2026-11-18).
    static let newEffects: [StockFactoryPreset] =
        set("danger.lufsmeter", "Targets", [
            ("Streaming", ["lufs.target": 0, "lufs.peak": 0]),
            ("Spoken Word", ["lufs.target": 1, "lufs.peak": 0]),
            ("Immersive Music", ["lufs.target": 2, "lufs.peak": 0]),
            ("Broadcast", ["lufs.target": 3, "lufs.peak": 1]),
        ]) + set("danger.scanner", "Organ", [
            ("Gentle Vibrato", ["scanner.mode": 0]),
            ("Full Vibrato", ["scanner.mode": 2]),
            ("Classic Chorus", ["scanner.mode": 5, "scanner.chorus": 100]),
            ("Soft Chorus", ["scanner.mode": 3, "scanner.chorus": 70]),
            ("Wide Chorus", ["scanner.mode": 4, "scanner.phase": 90]),
            ("Slow Swirl", ["scanner.mode": 5, "scanner.rate": 3.5, "scanner.phase": 120]),
        ]) + set("danger.bunker", "Low End", [
            ("Bass Weight", ["bunker.focus": 90, "bunker.sub": -3, "bunker.shape": 10]),
            ("808 Rumble", ["bunker.focus": 70, "bunker.sub": 0, "bunker.glide": 30, "bunker.shape": 30]),
            ("Kick Sub", ["bunker.focus": 60, "bunker.sub": -2, "bunker.glide": 2, "bunker.sense": -30]),
            ("Two Octaves Down", ["bunker.octave": 1, "bunker.focus": 140, "bunker.sub": -4]),
            ("Small Speaker Sub", ["bunker.focus": 100, "bunker.shape": 60, "bunker.sub": -4]),
        ]) + set("danger.blastradius", "Mix", [
            ("Bass Mono, Wide Top", ["blast.width1": 0, "blast.width2": 100, "blast.width3": 130, "blast.width4": 160]),
            ("Mono Below 120 Hz", ["blast.x1": 120, "blast.width1": 0, "blast.width2": 100, "blast.width3": 100, "blast.width4": 100]),
            ("Focused Centre", ["blast.width1": 0, "blast.width2": 70, "blast.width3": 80, "blast.width4": 100]),
            ("Huge Pad", ["blast.width1": 60, "blast.width2": 150, "blast.width3": 180, "blast.width4": 200]),
            ("Master Polish", ["blast.width1": 0, "blast.width2": 100, "blast.width3": 110, "blast.width4": 120, "blast.x1": 140]),
        ]) + set("danger.shrapnel", "Textures", [
            ("Glass Partials", ["shrapnel.threshold": -35, "shrapnel.sub": -60, "shrapnel.width": 10, "shrapnel.center": 1500]),
            ("Breath Only", ["shrapnel.threshold": -40, "shrapnel.super": -60, "shrapnel.sub": 6, "shrapnel.width": 10]),
            ("Sweeping Whistle", ["shrapnel.threshold": -30, "shrapnel.width": 1.5, "shrapnel.outside": -60, "shrapnel.rate": 0.25, "shrapnel.depth": 2]),
            ("Metal Ghost", ["shrapnel.threshold": -25, "shrapnel.sub": -60, "shrapnel.smooth": 200, "shrapnel.mix": 60]),
            ("Thin Band Pulse", ["shrapnel.center": 3000, "shrapnel.width": 0.8, "shrapnel.outside": -24, "shrapnel.rate": 4, "shrapnel.depth": 0.5]),
        ]) + set("danger.detonator", "Rhythm", [
            ("Trance Gate", ["det.filter.on": 0, "det.gate.on": 1, "det.gate.glide": 5]),
            ("Filter Steps", ["det.filter.on": 1, "det.gate.on": 0, "det.filter.glide": 20, "det.resonance": 50]),
            ("Ping Pong Pan", ["det.filter.on": 0, "det.gate.on": 0, "det.pan.on": 1, "det.pan.glide": 10]),
            ("Dirty Stutter", ["det.filter.on": 0, "det.drive.on": 1, "det.gate.on": 1, "det.drivemax": 24, "det.gate.rate": 3]),
            ("Everything Moving", ["det.filter.on": 1, "det.drive.on": 1, "det.pan.on": 1, "det.gate.on": 1, "det.mix": 80]),
            ("Slow Triplet Filter", ["det.filter.on": 1, "det.gate.on": 0, "det.filter.rate": 4, "det.filter.glide": 60, "det.filtertype": 1]),
        ]) + set("danger.wiretap", "Voice", [
            ("Robot Voice", ["wiretap.carrier": 0, "wiretap.wave": 1, "wiretap.bands": 12, "wiretap.unvoiced": -18]),
            ("Octave Down Talker", ["wiretap.carrier": 0, "wiretap.transpose": -12, "wiretap.formant": -4]),
            ("Clear Speech", ["wiretap.carrier": 0, "wiretap.bands": 20, "wiretap.q": 2, "wiretap.unvoiced": -6]),
            ("Chord Choir", ["wiretap.carrier": 1, "wiretap.bands": 16, "wiretap.release": 120, "wiretap.spread": 60]),
            ("Whisper", ["wiretap.carrier": 2, "wiretap.bands": 20, "wiretap.unvoiced": -6]),
            ("Small Voice", ["wiretap.carrier": 0, "wiretap.transpose": 12, "wiretap.formant": 7]),
        ]) + set("danger.swingshift", "Groove", [
            ("Light Swing 1/16", ["swing.grid": 1, "swing.amount": 56]),
            ("Hip-Hop Swing", ["swing.grid": 1, "swing.amount": 62]),
            ("Triplet Shuffle", ["swing.grid": 1, "swing.amount": 66.7]),
            ("Eighth Shuffle", ["swing.grid": 0, "swing.amount": 66.7]),
            ("Drunk Swing", ["swing.grid": 1, "swing.amount": 74]),
            ("Tape Wobble Swing", ["swing.grid": 0, "swing.amount": 62, "swing.mode": 1]),
        ]) + set("danger.outpost", "Outboard", [
            ("Compressor on 3-4", ["outpost.send": 0, "outpost.return": 1, "outpost.sendlevel": 0, "outpost.returnlevel": 0]),
            ("Guitar Pedal (Instrument Level)", ["outpost.send": 0, "outpost.return": 1, "outpost.sendlevel": -12, "outpost.returnlevel": 12]),
            ("Parallel Blend", ["outpost.send": 0, "outpost.return": 1, "outpost.mix": 50]),
            ("Tape Machine on 5-6", ["outpost.send": 1, "outpost.return": 2]),
            ("Summing on 7-8", ["outpost.send": 2, "outpost.return": 3, "outpost.sendlevel": -6, "outpost.returnlevel": 6]),
        ])

    /// TIMEBOMB: each preset fills the SLOTS with factory patterns (by name; every other slot
    /// flat) and sets the knobs, so the slot keys play a set that belongs together. A name that
    /// isn't a factory pattern becomes −1, which R FACTORY PRESETS refuses (out of range).
    static let timebomb: [StockFactoryPreset] = {
        func slots(_ time: [String], _ volume: [String] = [], _ extra: [String: Double] = [:]) -> [String: Double] {
            var v: [String: Double] = [:]
            for s in 1...Timebomb.slotCount { v[Timebomb.timeID(s)] = 0; v[Timebomb.volumeID(s)] = 0 }
            for (i, name) in time.enumerated() where !name.isEmpty {
                v[Timebomb.timeID(i + 1)] = Double(TimebombFactory.timePatterns.firstIndex { $0.name == name }.map { $0 + 1 } ?? -1)
            }
            for (i, name) in volume.enumerated() where !name.isEmpty {
                v[Timebomb.volumeID(i + 1)] = Double(TimebombFactory.volumePatterns.firstIndex { $0.name == name }.map { $0 + 1 } ?? -1)
            }
            for (k, x) in extra { v[k] = x }
            return v
        }
        let t = Timebomb.typeID
        return set(t, "Repeats and Speed", [
            ("Beat Repeat Kit", slots(["Beat One Four Times", "First Half Twice", "Eighth Stutter", "Sixteenth Stutter", "Last Beat Roll",
                                       "Thirty-Second Roll", "Triplet Repeat", "Three Three Two"])),
            ("Tape Tricks", slots(["Tape Stop", "Long Tape Stop", "Tape Start", "Half Speed", "Half Speed Back Half", "Slow Down Speed Up"],
                                  [], ["timebomb.smooth": 8])),
            ("Reverse and Rewind", slots(["Reverse Last Beat", "Reverse Back Half", "Rewind Spin", "Double Speed Catch-Up"])),
            ("Scratch Box", slots(["Scratch Back Half", "Scratch Eighths", "Baby Scratch", "Wobble"], [], ["timebomb.smooth": 2])),
        ]) + set(t, "Gates and Pumps", [
            ("Trance Gates", slots([], ["Trance Gate One", "Trance Gate Two", "Trance Gate Three", "Three Three Two Gate", "Eighth Gate",
                                        "Sixteenth Chop"], ["timebomb.attack": 1, "timebomb.release": 8])),
            ("Pump and Duck", slots([], ["Pump Quarters", "Pump Eighths", "Soft Pump", "Duck Beat One", "Triplet Pump"],
                                    ["timebomb.tension": -30])),
            ("Tremolo Moves", slots([], ["Tremolo Eighths", "Tremolo Sixteenths", "Breath", "Wave Halves"], ["timebomb.release": 20])),
        ]) + set(t, "Transitions", [
            ("Build and Drop", slots(["", "Long Tape Stop", "Thirty-Second Roll", ""], ["Fade In Bar", "", "Last Beat Stutter", "Fade Out Bar"])),
            ("Glitch Chain", slots(["Glitch One", "Glitch Two", "Glitch Three", "Gallop", "Bounce"], ["", "Sixteenth Chop", "", "Ghost Sixteenths"],
                                   ["timebomb.smooth": 1.5])),
            ("Half Mix Stutter", slots(["Sixteenth Stutter", "Eighth Stutter"], [], ["timebomb.timemix": 55])),
        ])
    }()

    // MARK: Kit instruments

    /// KARATE SAMPLER: how the pads play and which stems sound. The sound, its chops, every pad's
    /// own settings, KEY SHIFT, SYNC and ORIGINAL BPM stay as they are.
    static let chop: [StockFactoryPreset] =
        set(Chop.typeID, "Stems", [
            ("Full Mix", ["chop.stems": 0]),
            ("All Stems", [:]),
            ("Acapella", ["chop.melodyOn": 0, "chop.bassOn": 0, "chop.drumsOn": 0]),
            ("Instrumental", ["chop.vocalsOn": 0]),
            ("Drums Only", ["chop.vocalsOn": 0, "chop.melodyOn": 0, "chop.bassOn": 0]),
            ("Bass and Drums", ["chop.vocalsOn": 0, "chop.melodyOn": 0]),
            ("Melody Only", ["chop.vocalsOn": 0, "chop.bassOn": 0, "chop.drumsOn": 0]),
            ("No Drums", ["chop.drumsOn": 0]),
            ("Vocal Up Front", ["chop.melody": 60, "chop.bass": 70, "chop.drums": 60]),
            ("Drums Tucked", ["chop.drums": 35]),
        ])
        + set(Chop.typeID, "Playing", [
            ("One Shot Chops", ["chop.play": 0]),
            ("Held Chops", ["chop.play": 1]),
            ("Looping Chops", ["chop.play": 2]),
            ("Choked Chops", ["chop.play": 0, "chop.choke": 1, "chop.voices": 8]),
            ("Mono Chops", ["chop.play": 0, "chop.voices": 1]),
            ("Soft Touch", ["chop.velocity": 100, "chop.volume": -3]),
            ("Even Hits", ["chop.velocity": 0]),
            ("Wide Bend", ["chop.bend": 12]),
        ])
        + set(Chop.typeID, "Keys", [
            ("Keys Held", ["chop.mode": 1, "chop.play": 1]),
            ("Keys Looping", ["chop.mode": 1, "chop.play": 2]),
            ("Keys Acapella", ["chop.mode": 1, "chop.play": 1, "chop.melodyOn": 0, "chop.bassOn": 0, "chop.drumsOn": 0]),
            ("Keys Melody", ["chop.mode": 1, "chop.play": 1, "chop.vocalsOn": 0, "chop.bassOn": 0, "chop.drumsOn": 0]),
        ])

    static let kitInstruments: [StockFactoryPreset] =
        set("danger.spectra", "Pads", [
            ("Glass Morph Pad", ["spectra.engineA": 0, "spectra.engineB": 2, "spectra.morph": 40, "spectra.morphLFO": 30,
                                 "spectra.aA": 1.2, "spectra.aR": 2.5, "spectra.chorus": 40, "spectra.space": 50]),
            ("Cloud Choir", ["spectra.engineA": 3, "spectra.engineB": 1, "spectra.tuneB": 12, "spectra.motionA": 60,
                             "spectra.aA": 1.5, "spectra.aR": 3, "spectra.cutoff": 4000, "spectra.space": 60]),
            ("Evolving Spectrum", ["spectra.engineA": 2, "spectra.engineB": 3, "spectra.morphEnv": 70, "spectra.pA": 4, "spectra.pD": 6,
                                   "spectra.aA": 2, "spectra.aR": 4, "spectra.space": 55]),
        ]) + set("danger.spectra", "Keys & Leads", [
            ("Additive Bell", ["spectra.engineA": 1, "spectra.engineB": 1, "spectra.tuneB": 19, "spectra.aA": 0.002, "spectra.aD": 2.5,
                               "spectra.aS": 0, "spectra.aR": 1.5, "spectra.space": 35]),
            ("Bright Lead", ["spectra.engineA": 0, "spectra.shapeA": 70, "spectra.colorA": 60, "spectra.levelB": 30, "spectra.mono": 1,
                             "spectra.glide": 60, "spectra.cutoff": 9000, "spectra.vibrato": 15]),
            ("Spectral Pluck", ["spectra.engineA": 2, "spectra.aA": 0.002, "spectra.aD": 0.5, "spectra.aS": 0, "spectra.aR": 0.4,
                                "spectra.fEnv": 60, "spectra.fD": 0.3, "spectra.cutoff": 2500]),
        ])
        + set("danger.grain", "Textures", [
            ("Frozen Cloud", ["grain.mode": 1, "grain.scan": 0, "grain.size": 200, "grain.density": 40, "grain.posScatter": 20,
                              "grain.spread": 90, "grain.aA": 1, "grain.aR": 2.5]),
            ("Slow Scan", ["grain.mode": 1, "grain.scan": 25, "grain.size": 120, "grain.density": 30, "grain.aA": 0.5, "grain.aR": 1.5]),
            ("Shimmer Swarm", ["grain.mode": 1, "grain.size": 60, "grain.density": 80, "grain.pitchScatter": 0.3, "grain.spread": 100,
                               "grain.cutoff": 9000]),
            ("Reverse Haze", ["grain.mode": 1, "grain.reverse": 70, "grain.size": 250, "grain.density": 20, "grain.aA": 0.8, "grain.aR": 2]),
            ("Warp Loop", ["grain.mode": 2, "grain.loop": 1, "grain.keys": 1]),
            ("Classic Playback", ["grain.mode": 0, "grain.loop": 0]),
        ])
        + set("danger.volt", "Bass", [
            ("Fat Saw Bass", ["volt.shapeA": 0, "volt.shapeB": 0, "volt.detune": -12, "volt.fine": 5, "volt.cutoff": 900, "volt.reso": 25,
                              "volt.envAmt": 50, "volt.fD": 0.25, "volt.aR": 0.15, "volt.mono": 1, "volt.voices": 1]),
            ("Rubber Square Bass", ["volt.shapeA": 1, "volt.shapeB": 1, "volt.detune": -12, "volt.cutoff": 600, "volt.reso": 40,
                                    "volt.envAmt": 65, "volt.fD": 0.18, "volt.mono": 1, "volt.voices": 1, "volt.glide": 40]),
            ("FM Growl", ["volt.engine": 3, "volt.fmRatio": 1, "volt.fmDepth": 4, "volt.fmEnv": 5, "volt.cutoff": 2000, "volt.mono": 1, "volt.voices": 1]),
        ]) + set("danger.volt", "Leads", [
            ("Sync Scream", ["volt.engine": 1, "volt.syncPitch": 18, "volt.syncEnv": 30, "volt.cutoff": 7000, "volt.mono": 1,
                             "volt.glide": 50, "volt.vibrato": 10]),
            ("Classic Lead", ["volt.shapeA": 0, "volt.shapeB": 1, "volt.fine": 9, "volt.cutoff": 4000, "volt.reso": 30, "volt.mono": 1,
                              "volt.glide": 70, "volt.wheel": 60]),
        ]) + set("danger.volt", "Pads & Keys", [
            ("Warm Strings", ["volt.shapeA": 0, "volt.shapeB": 0, "volt.fine": 12, "volt.cutoff": 2200, "volt.envAmt": 10,
                              "volt.aA": 0.6, "volt.aR": 1.2, "volt.chorus": 60]),
            ("Table Sweep Pad", ["volt.engine": 2, "volt.table": 4, "volt.tableEnv": 8, "volt.fA": 2, "volt.fD": 4, "volt.aA": 0.8,
                                 "volt.aR": 2, "volt.chorus": 40]),
            ("Electric Keys", ["volt.engine": 3, "volt.fmRatio": 7, "volt.fmDepth": 1.5, "volt.fmEnv": 3, "volt.aD": 1.5, "volt.aS": 30,
                               "volt.aR": 0.6, "volt.cutoff": 6000]),
            ("Pluck", ["volt.shapeA": 4, "volt.width": 25, "volt.cutoff": 1200, "volt.envAmt": 70, "volt.fD": 0.2, "volt.fS": 0,
                       "volt.aD": 0.35, "volt.aS": 0, "volt.aR": 0.3]),
        ])
        + set("danger.vector", "Vector", [
            ("Circling Pad", ["vector.shape1": 8, "vector.shape2": 7, "vector.shape3": 10, "vector.motion": 1, "vector.motionRate": 0.15,
                              "vector.aA": 0.8, "vector.aR": 2]),
            ("Organ Blend", ["vector.shape1": 6, "vector.shape2": 3, "vector.coarse2": 12, "vector.shape3": 6, "vector.coarse3": -12,
                             "vector.aA": 0.005, "vector.aS": 100, "vector.aR": 0.1, "vector.fEnv": 0, "vector.cut1": 8000]),
            ("Metal Bells", ["vector.shape1": 9, "vector.shape2": 11, "vector.shape3": 8, "vector.ring": 40, "vector.aD": 2.5,
                             "vector.aS": 0, "vector.aR": 1.5]),
            ("Random Motion Lead", ["vector.shape1": 0, "vector.shape2": 4, "vector.motion": 3, "vector.motionRate": 2,
                                    "vector.mono": 1, "vector.glide": 50, "vector.cut1": 5000, "vector.res1": 35]),
            ("Vox Sweep", ["vector.shape1": 7, "vector.shape2": 7, "vector.coarse2": 7, "vector.motion": 2, "vector.motionRate": 0.2,
                           "vector.routing": 1, "vector.mode2": 1, "vector.cut2": 1200, "vector.aA": 0.4, "vector.aR": 1.2]),
        ])
        + set("danger.chamber", "Strings", [
            ("Full Section Legato", ["chamber.section": 4, "chamber.artic": 0, "chamber.attack": 0.25, "chamber.room": 45]),
            ("Violins Spiccato", ["chamber.section": 0, "chamber.artic": 5, "chamber.room": 35]),
            ("Cellos Warm", ["chamber.section": 2, "chamber.artic": 0, "chamber.vibrato": 55, "chamber.body": 75]),
            ("Pizzicato", ["chamber.section": 4, "chamber.artic": 2, "chamber.room": 40]),
            ("Tremolo Tension", ["chamber.section": 4, "chamber.artic": 3, "chamber.room": 50]),
            ("Solo Violin", ["chamber.section": 0, "chamber.players": 1, "chamber.spread": 0, "chamber.vibrato": 60]),
        ])
        + set("danger.hornline", "Brass & Winds", [
            ("Funk Section Stabs", ["hornline.instrument": 5, "hornline.artic": 1, "hornline.players": 4, "hornline.brightness": 75]),
            ("Solo Trumpet", ["hornline.instrument": 0, "hornline.vibrato": 30, "hornline.mono": 1]),
            ("Mellow Horn", ["hornline.instrument": 2, "hornline.brightness": 35, "hornline.room": 45]),
            ("Tenor Sax Growl", ["hornline.instrument": 3, "hornline.growl": 40, "hornline.breath": 45, "hornline.mono": 1]),
            ("Muted Trumpet", ["hornline.instrument": 0, "hornline.mute": 1, "hornline.brightness": 50]),
            ("Trombone Swells", ["hornline.instrument": 1, "hornline.artic": 4, "hornline.players": 3]),
        ])
}
