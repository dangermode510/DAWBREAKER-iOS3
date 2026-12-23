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
    static let all: [StockFactoryPreset] = prism + downshift + quickSampler + spaces + kitEffects + kitInstruments

    static let spaces: [StockFactoryPreset] = SpacesRoom.allCases.enumerated().map { index, room in
        StockFactoryPreset(typeID: SpacesRoom.effectTypeID, name: room.title, folder: "Playback Spaces",
                           values: ["spaces.room": Double(index), "spaces.brightness": 0,
                                    "spaces.enabled": 1, "spaces.autoBypass": 1])
    }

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
    /// RESONANCE keeps its tuning and project-key choice unless the preset explicitly sets them.
    static func kitState(_ p: StockFactoryPreset, defaults: [String: Double], current: KitState?) -> KitState {
        var values = defaults
        if p.typeID == Resonance.typeID {
            for id in ["rs.root", "rs.scale", "rs.songkey"] where p.values[id] == nil {
                if let previous = current?.values[id] { values[id] = previous }
            }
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
            ("Streaming Ready", ["finisher.target": 1, "finisher.lufs": -14, "finisher.character": 0, "finisher.glue": 30, "finisher.ceiling": -1]),
            ("Warm Master", ["finisher.target": 1, "finisher.lufs": -14, "finisher.character": 1, "finisher.glue": 40, "finisher.eq2": 1, "finisher.eq6": -0.5]),
            ("Punchy Beat", ["finisher.target": 2, "finisher.lufs": -11, "finisher.character": 2, "finisher.glue": 50, "finisher.eq1": 1.5, "finisher.eq5": 1]),
            ("Open and Airy", ["finisher.target": 1, "finisher.lufs": -14, "finisher.character": 3, "finisher.eq6": 2, "finisher.width": 120]),
            ("Loud Club", ["finisher.target": 3, "finisher.lufs": -9, "finisher.character": 2, "finisher.glue": 60, "finisher.ceiling": -0.5]),
            ("Gentle Dynamic", ["finisher.target": 0, "finisher.lufs": -16, "finisher.character": 0, "finisher.glue": 15, "finisher.ceiling": -1.5]),
        ])
        + set("danger.finisher", "Mastering Suite", [
            ("Multiband Glue", ["finisher.target": 1, "finisher.lufs": -14, "finisher.dyn.on": 1, "finisher.dyn.adaptive": 1, "finisher.dyn.auto": 1,
                                "finisher.dyn.cthr1": -24, "finisher.dyn.cratio1": 2, "finisher.dyn.cthr2": -22, "finisher.dyn.cratio2": 1.6,
                                "finisher.dyn.cthr3": -22, "finisher.dyn.cratio3": 1.6, "finisher.dyn.cthr4": -26, "finisher.dyn.cratio4": 1.8,
                                "finisher.max.mode": 2]),
            ("Loud and Punchy", ["finisher.target": 2, "finisher.lufs": -10, "finisher.gain": 6, "finisher.max.mode": 1, "finisher.max.char": 2,
                                 "finisher.max.transient": 35, "finisher.dyn.on": 1, "finisher.dyn.cthr1": -20, "finisher.dyn.cratio1": 2.5,
                                 "finisher.dyn.catt1": 30, "finisher.dyn.lthr4": -14]),
            ("Bright and Wide", ["finisher.target": 1, "finisher.lufs": -14, "finisher.exc.on": 1, "finisher.exc.amount1": 0, "finisher.exc.amount2": 0.2,
                                 "finisher.exc.amount3": 0.6, "finisher.exc.amount4": 1.2, "finisher.img.on": 1, "finisher.img.width1": 0,
                                 "finisher.img.width2": 100, "finisher.img.width3": 120, "finisher.img.width4": 135]),
            ("Warm Tape Master", ["finisher.target": 1, "finisher.lufs": -13, "finisher.character": 1, "finisher.exc.on": 1, "finisher.exc.type1": 0,
                                  "finisher.exc.type2": 0, "finisher.exc.type3": 0, "finisher.exc.type4": 0, "finisher.exc.amount1": 0.6,
                                  "finisher.exc.amount2": 0.6, "finisher.exc.mix1": 40, "finisher.exc.mix2": 40, "finisher.max.mode": 2,
                                  "finisher.max.char": 5]),
            ("Locked to -14", ["finisher.target": 1, "finisher.lufs": -14, "finisher.lock": 1, "finisher.max.mode": 0, "finisher.ceiling": -1]),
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
        ]) + timebomb + newEffects + modulationFX + vintageCompressors + superSampler + shapeshift + dust + fracture + motionPad + phantom + memory + afterlife + impact + pulse + resonance + scorch + hush + lockstep + spectralPress + micCheck

    /// SUPER SAMPLER (2026-12-01): 100 presets in seven folders. Each names only what differs from
    /// the defaults (RATE on at 16 kHz with anti-alias, sinc and reconstruction; every other stage off).
    static let superSampler: [StockFactoryPreset] =
        set(SuperSampler.typeID, "Underwater & Atmospheric", [
            ("Deep Dive", ["ss.rate": 11025, "ss.post.on": 1, "ss.post.freq": 500, "ss.post.res": 25, "ss.post.slope": 3, "ss.drv.on": 1,
                              "ss.drv.mode": 3, "ss.drv.drive": 8, "ss.noise.on": 1, "ss.noise": -54]),
            ("Submerged Keys", ["ss.post.on": 1, "ss.post.freq": 900, "ss.post.res": 35, "ss.post.slope": 2]),
            ("Pool Room", ["ss.rate": 22050, "ss.pre.on": 1, "ss.pre.mode": 1, "ss.pre.freq": 150, "ss.post.on": 1, "ss.post.freq": 1200,
                              "ss.post.res": 15]),
            ("Murky Depths", ["ss.rate": 8000, "ss.post.on": 1, "ss.post.freq": 400, "ss.post.slope": 4, "ss.drv.on": 1, "ss.drv.drive": 10]),
            ("Through the Wall", ["ss.pre.on": 1, "ss.pre.mode": 1, "ss.pre.freq": 120, "ss.post.on": 1, "ss.post.freq": 700, "ss.post.slope": 5]),
            ("Ocean Floor", ["ss.rate": 6000, "ss.post.on": 1, "ss.post.freq": 300, "ss.post.res": 40, "ss.post.slope": 3, "ss.noise.on": 1,
                                "ss.noise": -48]),
            ("Fog Bank", ["ss.rate": 12000, "ss.jitter": 15, "ss.post.on": 1, "ss.post.freq": 1800, "ss.noise.on": 1, "ss.noise": -50,
                             "ss.noise.color": 2]),
            ("Distant Tide Radio", ["ss.rate": 11025, "ss.pre.on": 1, "ss.pre.mode": 1, "ss.pre.freq": 400, "ss.post.on": 1, "ss.post.mode": 2,
                                       "ss.post.freq": 1200, "ss.post.res": 30, "ss.bc.on": 1, "ss.bits": 10, "ss.noise.on": 1, "ss.noise": -46,
                                       "ss.noise.color": 2]),
            ("Bubble Chamber", ["ss.rate": 9000, "ss.jitter": 30, "ss.post.on": 1, "ss.post.freq": 1000, "ss.post.res": 70]),
            ("Glass Tank", ["ss.rate": 22050, "ss.post.on": 1, "ss.post.mode": 2, "ss.post.freq": 2200, "ss.post.res": 55, "ss.mix": 70]),
            ("Cold Current", ["ss.rate": 14000, "ss.pre.on": 1, "ss.pre.mode": 1, "ss.pre.freq": 200, "ss.post.on": 1, "ss.post.freq": 1500,
                                 "ss.post.res": 20, "ss.post.slope": 3, "ss.drv.on": 1, "ss.drv.mode": 2, "ss.drv.drive": 5]),
            ("Night Swim", ["ss.post.on": 1, "ss.post.freq": 1100, "ss.post.slope": 2, "ss.noise.on": 1, "ss.noise": -58, "ss.mix": 85]),
            ("Sunken Pad", ["ss.rate": 8000, "ss.interp": 1, "ss.post.on": 1, "ss.post.freq": 650, "ss.post.res": 30, "ss.post.slope": 3,
                               "ss.drv.on": 1, "ss.drv.mode": 3, "ss.drv.drive": 6]),
            ("Pressure Drop", ["ss.rate": 5000, "ss.post.on": 1, "ss.post.freq": 350, "ss.post.slope": 7, "ss.drv.on": 1, "ss.drv.drive": 12]),
            ("Haze Layer", ["ss.rate": 18000, "ss.jitter": 10, "ss.post.on": 1, "ss.post.freq": 3000, "ss.noise.on": 1, "ss.noise": -56,
                               "ss.mix": 60]),
            ("Wide Weather", ["ss.rate": 12000, "ss.jitter": 25, "ss.clock": 1, "ss.post.on": 1, "ss.post.freq": 2200, "ss.noise.on": 1,
                                 "ss.noise": -52, "ss.noise.color": 0]),
            ("Mist Vocal", ["ss.rate": 20000, "ss.pre.on": 1, "ss.pre.mode": 1, "ss.pre.freq": 250, "ss.post.on": 1, "ss.post.freq": 2800,
                               "ss.post.res": 15, "ss.mix": 50]),
            ("Lagoon", ["ss.rate": 10000, "ss.post.on": 1, "ss.post.freq": 800, "ss.post.res": 45, "ss.post.slope": 2, "ss.drv.on": 1,
                           "ss.drv.mode": 2, "ss.drv.drive": 4]),
            ("Undertow", ["ss.rate": 7000, "ss.post.on": 1, "ss.post.freq": 450, "ss.post.res": 30, "ss.post.slope": 4, "ss.noise.on": 1,
                             "ss.noise": -50]),
            ("Cloud Cover", ["ss.rate": 24000, "ss.post.on": 1, "ss.post.freq": 1600, "ss.drv.on": 1, "ss.drv.mode": 3, "ss.drv.drive": 3,
                                "ss.noise.on": 1, "ss.noise": -60, "ss.mix": 75]),
        ])
        + set(SuperSampler.typeID, "Vintage Samplers", [
            ("Twelve Bit Drum Machine", ["ss.rate": 26040, "ss.interp": 0, "ss.aa": 0, "ss.recon": 0, "ss.bc.on": 1, "ss.bits": 12, "ss.quant": 1,
                                            "ss.drv.on": 1, "ss.drv.drive": 4]),
            ("Slow Twelve Bit Drums", ["ss.rate": 13020, "ss.interp": 0, "ss.aa": 0, "ss.recon": 0, "ss.bc.on": 1, "ss.bits": 12, "ss.quant": 1,
                                          "ss.drv.on": 1, "ss.drv.drive": 5]),
            ("Classic Sixteen Bit Sampler", ["ss.rate": 32000, "ss.interp": 1, "ss.aastr": 60, "ss.bc.on": 1, "ss.bits": 16]),
            ("Dusty Rack Sampler", ["ss.rate": 22050, "ss.bc.on": 1, "ss.bits": 12, "ss.post.on": 1, "ss.post.freq": 9000, "ss.post.slope": 3,
                                       "ss.drv.on": 1, "ss.drv.mode": 3, "ss.drv.drive": 4]),
            ("Early Digital Keyboard", ["ss.rate": 20000, "ss.interp": 1, "ss.aastr": 50, "ss.bc.on": 1, "ss.bits": 8, "ss.post.on": 1,
                                           "ss.post.freq": 7000]),
            ("Eight Bit Sampling Keyboard", ["ss.rate": 11025, "ss.interp": 0, "ss.aa": 0, "ss.bc.on": 1, "ss.bits": 8]),
            ("Boom Bap Chop", ["ss.rate": 26040, "ss.aastr": 30, "ss.bc.on": 1, "ss.bits": 12, "ss.drv.on": 1, "ss.drv.mode": 3, "ss.drv.drive": 6,
                                  "ss.post.on": 1, "ss.post.freq": 11000]),
            ("Velvet Twelve", ["ss.rate": 30000, "ss.bc.on": 1, "ss.bits": 12, "ss.dither": 2, "ss.post.on": 1, "ss.post.freq": 12000]),
            ("Nineties Loop Slicer", ["ss.rate": 22050, "ss.interp": 1, "ss.bc.on": 1, "ss.bits": 16, "ss.drv.on": 1, "ss.drv.drive": 5]),
            ("Crate Digger", ["ss.rate": 26040, "ss.bc.on": 1, "ss.bits": 12, "ss.pre.on": 1, "ss.pre.mode": 1, "ss.pre.freq": 40, "ss.post.on": 1,
                                 "ss.post.freq": 10000, "ss.noise.on": 1, "ss.noise": -58, "ss.noise.color": 2]),
            ("Rack Unit Warmth", ["ss.rate": 32000, "ss.bc.on": 1, "ss.bits": 14, "ss.drv.on": 1, "ss.drv.mode": 2, "ss.drv.drive": 6]),
            ("Dark Floppy Sampler", ["ss.rate": 15000, "ss.bc.on": 1, "ss.bits": 12, "ss.post.on": 1, "ss.post.freq": 5000, "ss.post.slope": 3]),
            ("Phrase Sampler", ["ss.rate": 24000, "ss.interp": 0, "ss.bc.on": 1, "ss.bits": 12]),
            ("Bright Studio Sampler", ["ss.rate": 44100, "ss.bc.on": 1, "ss.bits": 16, "ss.drv.on": 1, "ss.drv.drive": 3]),
            ("Grainy Twelve Lead", ["ss.rate": 26040, "ss.interp": 1, "ss.aa": 0, "ss.bc.on": 1, "ss.bits": 12]),
            ("Hip Hop Workstation", ["ss.rate": 40000, "ss.bc.on": 1, "ss.bits": 12, "ss.drv.on": 1, "ss.drv.drive": 6, "ss.post.on": 1,
                                        "ss.post.freq": 14000]),
            ("Soul Chop", ["ss.rate": 22050, "ss.bc.on": 1, "ss.bits": 12, "ss.drv.on": 1, "ss.drv.mode": 3, "ss.drv.drive": 8, "ss.post.on": 1,
                              "ss.post.freq": 8000, "ss.post.res": 10, "ss.noise.on": 1, "ss.noise": -62]),
            ("Sampled Strings", ["ss.rate": 18000, "ss.bc.on": 1, "ss.bits": 12, "ss.post.on": 1, "ss.post.freq": 6000, "ss.post.slope": 2,
                                    "ss.mix": 90]),
            ("Low Rate Bass Sampler", ["ss.rate": 12000, "ss.bc.on": 1, "ss.bits": 12, "ss.post.on": 1, "ss.post.freq": 3000, "ss.drv.on": 1,
                                          "ss.drv.mode": 2, "ss.drv.drive": 5]),
            ("Aliased Twelve", ["ss.rate": 26040, "ss.interp": 0, "ss.aa": 0, "ss.recon": 0, "ss.bc.on": 1, "ss.bits": 12]),
        ])
        + set(SuperSampler.typeID, "Warm Digital", [
            ("Warm Converter", ["ss.rate": 44100, "ss.bc.on": 1, "ss.bits": 16, "ss.dither": 2, "ss.drv.on": 1, "ss.drv.mode": 2, "ss.drv.drive": 4]),
            ("Soft Sixteen", ["ss.rate": 48000, "ss.bc.on": 1, "ss.bits": 16, "ss.drv.on": 1, "ss.drv.drive": 3, "ss.post.on": 1,
                                 "ss.post.freq": 16000]),
            ("Desk Into Digital", ["ss.rate": 44100, "ss.drv.on": 1, "ss.drv.mode": 3, "ss.drv.drive": 6, "ss.bc.on": 1, "ss.bits": 16,
                                      "ss.order": 4]),
            ("Smooth Fourteen", ["ss.rate": 36000, "ss.bc.on": 1, "ss.bits": 14, "ss.dither": 2]),
            ("Velvet Rate", ["ss.rate": 30000, "ss.drv.on": 1, "ss.drv.mode": 2, "ss.drv.drive": 5, "ss.post.on": 1, "ss.post.freq": 12000]),
            ("Rounded Highs", ["ss.rate": 32000, "ss.post.on": 1, "ss.post.freq": 10000, "ss.drv.on": 1, "ss.drv.drive": 3]),
            ("Gentle Grit", ["ss.rate": 28000, "ss.bc.on": 1, "ss.bits": 14, "ss.drv.on": 1, "ss.drv.drive": 6, "ss.mix": 70]),
            ("Tape Then Digital", ["ss.rate": 36000, "ss.bc.on": 1, "ss.bits": 14, "ss.drv.on": 1, "ss.drv.mode": 3, "ss.drv.drive": 9,
                                      "ss.order": 4]),
            ("Warm Keys", ["ss.rate": 26040, "ss.bc.on": 1, "ss.bits": 14, "ss.drv.on": 1, "ss.drv.mode": 2, "ss.drv.drive": 6, "ss.post.on": 1,
                              "ss.post.freq": 9000]),
            ("Silk Twelve", ["ss.rate": 40000, "ss.bc.on": 1, "ss.bits": 12, "ss.dither": 2, "ss.shape": 60]),
            ("Mellow Bus", ["ss.rate": 44100, "ss.drv.on": 1, "ss.drv.mode": 3, "ss.drv.drive": 4, "ss.post.on": 1, "ss.post.freq": 14000,
                               "ss.mix": 60]),
            ("Honey Drive", ["ss.rate": 32000, "ss.drv.on": 1, "ss.drv.mode": 2, "ss.drv.drive": 10, "ss.drv.tone": -20, "ss.post.on": 1,
                                "ss.post.freq": 12000]),
            ("Clean Vintage Converter", ["ss.rate": 48000, "ss.interp": 1, "ss.bc.on": 1, "ss.bits": 16, "ss.dither": 1]),
            ("Low Warmth", ["ss.rate": 36000, "ss.drv.on": 1, "ss.drv.mode": 2, "ss.drv.drive": 7, "ss.drv.tone": -40, "ss.post.on": 1,
                               "ss.post.freq": 14000]),
            ("Smooth Vocal Crunch", ["ss.rate": 30000, "ss.bc.on": 1, "ss.bits": 14, "ss.drv.on": 1, "ss.drv.drive": 5, "ss.pre.on": 1,
                                        "ss.pre.mode": 1, "ss.pre.freq": 90, "ss.mix": 45]),
        ])
        + set(SuperSampler.typeID, "Lo-Fi & Nostalgia", [
            ("Cassette Memory", ["ss.rate": 22050, "ss.drv.on": 1, "ss.drv.mode": 3, "ss.drv.drive": 10, "ss.post.on": 1, "ss.post.freq": 7000,
                                    "ss.post.slope": 2, "ss.noise.on": 1, "ss.noise": -50, "ss.noise.color": 2]),
            ("Old Answering Machine", ["ss.rate": 8000, "ss.bc.on": 1, "ss.bits": 8, "ss.post.on": 1, "ss.post.mode": 2, "ss.post.freq": 1500,
                                          "ss.post.res": 30, "ss.drv.on": 1, "ss.drv.mode": 1, "ss.drv.drive": 8]),
            ("Toy Keyboard", ["ss.interp": 0, "ss.aa": 0, "ss.bc.on": 1, "ss.bits": 6]),
            ("Handheld Game", ["ss.interp": 0, "ss.aa": 0, "ss.recon": 0, "ss.bc.on": 1, "ss.bits": 4, "ss.quant": 1]),
            ("Telephone Line", ["ss.rate": 8000, "ss.bc.on": 1, "ss.bits": 8, "ss.pre.on": 1, "ss.pre.mode": 1, "ss.pre.freq": 300,
                                   "ss.pre.slope": 2, "ss.post.on": 1, "ss.post.freq": 3400, "ss.post.slope": 2, "ss.drv.on": 1, "ss.drv.drive": 6]),
            ("Worn Radio", ["ss.rate": 11025, "ss.post.on": 1, "ss.post.mode": 2, "ss.post.freq": 1800, "ss.post.res": 25, "ss.drv.on": 1,
                               "ss.drv.mode": 2, "ss.drv.drive": 8, "ss.noise.on": 1, "ss.noise": -48, "ss.noise.color": 2]),
            ("Bedroom Tape", ["ss.rate": 26040, "ss.drv.on": 1, "ss.drv.mode": 3, "ss.drv.drive": 8, "ss.post.on": 1, "ss.post.freq": 9000,
                                 "ss.noise.on": 1, "ss.noise": -56, "ss.noise.color": 2, "ss.mix": 80]),
            ("Dial Up Memory", ["ss.rate": 8000, "ss.interp": 0, "ss.bc.on": 1, "ss.bits": 6, "ss.post.on": 1, "ss.post.mode": 2,
                                   "ss.post.freq": 2000, "ss.post.res": 40]),
            ("Home Video Afternoon", ["ss.rate": 18000, "ss.jitter": 20, "ss.drv.on": 1, "ss.drv.mode": 3, "ss.drv.drive": 6, "ss.post.on": 1,
                                         "ss.post.freq": 6000, "ss.noise.on": 1, "ss.noise": -52, "ss.noise.color": 2]),
            ("Faded Photo", ["ss.rate": 14000, "ss.bc.on": 1, "ss.bits": 10, "ss.post.on": 1, "ss.post.freq": 4000, "ss.post.res": 10,
                                "ss.post.slope": 2, "ss.noise.on": 1, "ss.noise": -58]),
            ("Pocket Recorder", ["ss.rate": 11025, "ss.bc.on": 1, "ss.bits": 8, "ss.dither": 2, "ss.pre.on": 1, "ss.pre.mode": 1,
                                    "ss.pre.freq": 200, "ss.post.on": 1, "ss.post.freq": 4500, "ss.noise.on": 1, "ss.noise": -50,
                                    "ss.noise.color": 0]),
            ("Broken Portable Player", ["ss.jitter": 45, "ss.drv.on": 1, "ss.drv.mode": 3, "ss.drv.drive": 12, "ss.post.on": 1,
                                           "ss.post.freq": 5000, "ss.noise.on": 1, "ss.noise": -46, "ss.noise.color": 2]),
            ("Lo-Fi Study", ["ss.rate": 22050, "ss.bc.on": 1, "ss.bits": 12, "ss.drv.on": 1, "ss.drv.mode": 3, "ss.drv.drive": 6, "ss.post.on": 1,
                                "ss.post.freq": 6500, "ss.post.slope": 2, "ss.noise.on": 1, "ss.noise": -58, "ss.mix": 85]),
            ("Rainy Window", ["ss.post.on": 1, "ss.post.freq": 3500, "ss.post.res": 15, "ss.noise.on": 1, "ss.noise": -44, "ss.mix": 70]),
            ("Attic Find", ["ss.rate": 12000, "ss.bc.on": 1, "ss.bits": 10, "ss.drv.on": 1, "ss.drv.mode": 2, "ss.drv.drive": 6, "ss.pre.on": 1,
                               "ss.pre.mode": 1, "ss.pre.freq": 120, "ss.post.on": 1, "ss.post.freq": 3800, "ss.noise.on": 1, "ss.noise": -50,
                               "ss.noise.color": 2]),
        ])
        + set(SuperSampler.typeID, "Drum Destruction", [
            ("Crushed Kick", ["ss.drv.on": 1, "ss.drv.mode": 1, "ss.drv.drive": 18, "ss.bc.on": 1, "ss.bits": 8, "ss.rate": 22050, "ss.order": 4,
                                 "ss.match": 1]),
            ("Snare Shredder", ["ss.drv.on": 1, "ss.drv.mode": 6, "ss.drv.drive": 16, "ss.bc.on": 1, "ss.bits": 6, "ss.interp": 0, "ss.aa": 0,
                                   "ss.order": 4, "ss.match": 1]),
            ("Breakbeat Grinder", ["ss.rate": 12000, "ss.interp": 0, "ss.aa": 0, "ss.bc.on": 1, "ss.bits": 8, "ss.drv.on": 1, "ss.drv.mode": 1,
                                      "ss.drv.drive": 14, "ss.match": 1]),
            ("Clipped Hats", ["ss.pre.on": 1, "ss.pre.mode": 1, "ss.pre.freq": 4000, "ss.drv.on": 1, "ss.drv.mode": 5, "ss.drv.drive": 20,
                                 "ss.bc.on": 1, "ss.bits": 10, "ss.match": 1, "ss.rs.on": 0]),
            ("Room Smasher", ["ss.drv.on": 1, "ss.drv.mode": 6, "ss.drv.drive": 24, "ss.rate": 20000, "ss.post.on": 1, "ss.post.freq": 9000,
                                 "ss.match": 1]),
            ("Distorted Loop", ["ss.drv.on": 1, "ss.drv.mode": 2, "ss.drv.drive": 20, "ss.bc.on": 1, "ss.bits": 10, "ss.rate": 26040, "ss.match": 1]),
            ("Kick Fold", ["ss.drv.on": 1, "ss.drv.mode": 4, "ss.drv.drive": 18, "ss.drv.bias": 20, "ss.post.on": 1, "ss.post.freq": 3000,
                              "ss.post.res": 20, "ss.match": 1, "ss.rs.on": 0]),
            ("Trash Kit", ["ss.rate": 9000, "ss.interp": 0, "ss.aa": 0, "ss.recon": 0, "ss.bc.on": 1, "ss.bits": 6, "ss.quant": 1, "ss.drv.on": 1,
                              "ss.drv.mode": 1, "ss.drv.drive": 12, "ss.match": 1]),
            ("Overdriven Break", ["ss.drv.on": 1, "ss.drv.mode": 3, "ss.drv.drive": 22, "ss.rate": 30000, "ss.post.on": 1, "ss.post.freq": 12000,
                                     "ss.match": 1]),
            ("Bit Bomb Drums", ["ss.bc.on": 1, "ss.bits": 5, "ss.drv.on": 1, "ss.drv.mode": 5, "ss.drv.drive": 16, "ss.rate": 18000, "ss.aa": 0,
                                   "ss.order": 2, "ss.match": 1]),
        ])
        + set(SuperSampler.typeID, "Extreme Bitcrushing", [
            ("Three Bits", ["ss.interp": 0, "ss.aa": 0, "ss.recon": 0, "ss.bc.on": 1, "ss.bits": 3, "ss.match": 1]),
            ("Four Bit Fizz", ["ss.rate": 22050, "ss.interp": 0, "ss.aa": 0, "ss.bc.on": 1, "ss.bits": 4, "ss.quant": 1, "ss.match": 1]),
            ("Five Bit Static", ["ss.rate": 12000, "ss.interp": 0, "ss.aa": 0, "ss.bc.on": 1, "ss.bits": 5, "ss.dither": 1, "ss.match": 1]),
            ("Square Wave Voice", ["ss.rate": 8000, "ss.interp": 0, "ss.aa": 0, "ss.recon": 0, "ss.bc.on": 1, "ss.bits": 3, "ss.quant": 1,
                                      "ss.post.on": 1, "ss.post.freq": 6000, "ss.match": 1]),
            ("Digital Rubble", ["ss.rate": 4000, "ss.interp": 0, "ss.aa": 0, "ss.recon": 0, "ss.bc.on": 1, "ss.bits": 4, "ss.match": 1]),
            ("Byte Storm", ["ss.rate": 6000, "ss.interp": 0, "ss.aa": 0, "ss.jitter": 60, "ss.bc.on": 1, "ss.bits": 4, "ss.bclink": 1,
                               "ss.match": 1]),
            ("Aliased Ghost", ["ss.rate": 1500, "ss.interp": 0, "ss.aa": 0, "ss.recon": 0, "ss.bc.on": 1, "ss.bits": 6, "ss.mix": 60, "ss.match": 1]),
            ("Data Rot", ["ss.rate": 3000, "ss.interp": 0, "ss.aa": 0, "ss.bc.on": 1, "ss.bits": 3, "ss.dither": 2, "ss.match": 1]),
            ("Pixel Crush", ["ss.rate": 5000, "ss.interp": 0, "ss.aa": 0, "ss.recon": 0, "ss.bc.on": 1, "ss.bits": 5, "ss.quant": 1,
                                "ss.drv.on": 1, "ss.drv.mode": 5, "ss.drv.drive": 10, "ss.match": 1]),
            ("Zero Headroom", ["ss.bc.on": 1, "ss.bits": 3, "ss.quant": 1, "ss.drv.on": 1, "ss.drv.mode": 1, "ss.drv.drive": 24, "ss.rate": 11025,
                                  "ss.interp": 0, "ss.aa": 0, "ss.order": 3, "ss.match": 1]),
        ])
        + set(SuperSampler.typeID, "Experimental & Creative", [
            ("Jitter Swarm", ["ss.rate": 9000, "ss.jitter": 100, "ss.clock": 1, "ss.post.on": 1, "ss.post.freq": 5000, "ss.mix": 70]),
            ("Fold Back Bits", ["ss.drv.on": 1, "ss.drv.mode": 4, "ss.drv.drive": 20, "ss.drv.bias": 35, "ss.bc.on": 1, "ss.bits": 6,
                                   "ss.order": 4, "ss.match": 1, "ss.rs.on": 0]),
            ("Resonant Decimator", ["ss.pre.on": 1, "ss.pre.mode": 2, "ss.pre.freq": 800, "ss.pre.res": 80, "ss.rate": 4000, "ss.interp": 0,
                                       "ss.aa": 0, "ss.match": 1]),
            ("Biased Fuzz Gate", ["ss.drv.on": 1, "ss.drv.mode": 6, "ss.drv.drive": 26, "ss.drv.bias": 100, "ss.post.on": 1, "ss.post.freq": 6000,
                                     "ss.match": 1, "ss.rs.on": 0]),
            ("Split Stereo Bits", ["ss.bc.on": 1, "ss.bits": 6, "ss.dither": 1, "ss.bclink": 1, "ss.rate": 11025, "ss.jitter": 20, "ss.clock": 1]),
            ("High Pass Ghost", ["ss.pre.on": 1, "ss.pre.mode": 1, "ss.pre.freq": 2500, "ss.pre.res": 40, "ss.pre.slope": 3, "ss.rate": 6000,
                                    "ss.interp": 0, "ss.aa": 0, "ss.noise.on": 1, "ss.noise": -44, "ss.noise.color": 2, "ss.mix": 50]),
            ("Truncated Shimmer", ["ss.rate": 44100, "ss.interp": 0, "ss.aa": 0, "ss.recon": 0, "ss.bc.on": 1, "ss.bits": 7, "ss.quant": 1,
                                      "ss.pre.on": 1, "ss.pre.mode": 1, "ss.pre.freq": 1500, "ss.mix": 40]),
            ("Order Flip", ["ss.drv.on": 1, "ss.drv.mode": 4, "ss.drv.drive": 14, "ss.bc.on": 1, "ss.bits": 6, "ss.rate": 8000, "ss.interp": 0,
                               "ss.aa": 0, "ss.order": 5, "ss.match": 1]),
            ("Noise Sculpture", ["ss.bc.on": 1, "ss.bits": 6, "ss.dither": 2, "ss.shape": 100, "ss.noise.on": 1, "ss.noise": -30,
                                    "ss.noise.color": 2, "ss.post.on": 1, "ss.post.mode": 2, "ss.post.freq": 3000, "ss.post.res": 50, "ss.rs.on": 0]),
            ("Granular Static", ["ss.rate": 2500, "ss.jitter": 80, "ss.clock": 1, "ss.bc.on": 1, "ss.bits": 8, "ss.drv.on": 1, "ss.drv.mode": 5,
                                    "ss.drv.drive": 8, "ss.mix": 60, "ss.match": 1]),
        ])

    /// OPTO, FET, VCA, RED COMP and BUS COMP (2026-11-25): starting points as engineers set the
    /// hardware. FET ratio values are the button set less one (4 = 0, 8 = 1, 12 = 3, 20 = 7, all four = 14).
    /// OPTICAL's presets (Engine/Kit/OpticalPresets.swift, levelled and measured by tools/optical).
    static let opticalPresets: [StockFactoryPreset] = OpticalPresets.all.map {
        StockFactoryPreset(typeID: Optical.typeID, name: $0.name, folder: $0.category, values: $0.values)
    }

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
        + opticalPresets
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
            ("Mix Bus Glue", ["redcomp.ratio": 1, "redcomp.threshold": 0, "redcomp.attack": 6, "redcomp.auto": 1, "redcomp.makeup": 2]),
            ("Loud Master", ["redcomp.ratio": 1, "redcomp.threshold": 2, "redcomp.attack": 6, "redcomp.auto": 1, "redcomp.makeup": 4,
                             "redcomp.limit": 1, "redcomp.limthresh": 10]),
            ("Gentle Master", ["redcomp.ratio": 0, "redcomp.threshold": 2, "redcomp.attack": 7, "redcomp.release": 0.8, "redcomp.makeup": 1]),
        ]) + set("danger.redcomp", "Parallel", [
            ("Parallel Drums", ["redcomp.ratio": 5, "redcomp.threshold": -18, "redcomp.attack": 1, "redcomp.release": 0.2,
                                "redcomp.makeup": 16, "redcomp.mix": 45]),
            ("Vocal Thickener", ["redcomp.ratio": 3, "redcomp.threshold": -13, "redcomp.attack": 3, "redcomp.auto": 1,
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

    /// FLANGER, PHASER and ENSEMBLE (2026-12-08). Division indexes are TempoSync.names
    /// (2 = 1 BAR, 4 = 1/2, 7 = 1/4, 10 = 1/8).
    static let modulationFX: [StockFactoryPreset] =
        set("danger.stockflanger", "Flanger", [
            ("Jet Sweep", ["flanger.rate": 0.15, "flanger.depth": 85, "flanger.delay": 2, "flanger.feedback": 75]),
            ("Hollow Flange", ["flanger.invert": 1, "flanger.feedback": -70, "flanger.depth": 70, "flanger.rate": 0.25]),
            ("Tape Flange", ["flanger.shape": 0, "flanger.rate": 0.08, "flanger.depth": 60, "flanger.delay": 1, "flanger.feedback": 20, "flanger.highcut": 9000]),
            ("Metallic Comb", ["flanger.rate": 0.5, "flanger.depth": 35, "flanger.delay": 0.8, "flanger.feedback": 90]),
            ("Synced Bar Sweep", ["flanger.sync": 1, "flanger.division": 2, "flanger.depth": 80, "flanger.feedback": 60]),
            ("Wide Stereo Shimmer", ["flanger.stereo": 180, "flanger.rate": 0.6, "flanger.depth": 50, "flanger.feedback": 30, "flanger.mix": 60]),
            ("Vocal Throw Flange", ["flanger.rate": 0.2, "flanger.depth": 70, "flanger.delay": 2.5, "flanger.feedback": 55, "flanger.mix": 45, "flanger.highcut": 8000]),
            ("Drum Bus Whoosh", ["flanger.sync": 1, "flanger.division": 1, "flanger.depth": 90, "flanger.feedback": 80, "flanger.mix": 70]),
        ]) + set("danger.stockphaser", "Phaser", [
            ("Classic Four Stage", ["phaser.stages": 1, "phaser.rate": 0.4, "phaser.depth": 70, "phaser.feedback": 30]),
            ("Slow Swirl", ["phaser.stages": 2, "phaser.rate": 0.12, "phaser.depth": 85, "phaser.feedback": 50, "phaser.stereo": 120]),
            ("Resonant Twelve", ["phaser.stages": 5, "phaser.rate": 0.3, "phaser.depth": 80, "phaser.feedback": 75]),
            ("Two Stage Wobble", ["phaser.stages": 0, "phaser.rate": 2.5, "phaser.depth": 50, "phaser.feedback": 0]),
            ("Synced Eighths", ["phaser.sync": 1, "phaser.division": 10, "phaser.stages": 3, "phaser.depth": 60, "phaser.feedback": 40]),
            ("Keys Phase", ["phaser.stages": 1, "phaser.rate": 0.6, "phaser.depth": 55, "phaser.centre": 900, "phaser.feedback": 20, "phaser.mix": 70]),
            ("Vocal Haze", ["phaser.stages": 2, "phaser.rate": 0.2, "phaser.depth": 60, "phaser.centre": 1200, "phaser.feedback": 25, "phaser.mix": 40]),
            ("Negative Throat", ["phaser.stages": 3, "phaser.rate": 0.35, "phaser.depth": 75, "phaser.feedback": -65]),
        ]) + set("danger.stockensemble", "Ensemble", [
            ("Lush Strings", ["ensemble.voices": 6, "ensemble.rate": 0.5, "ensemble.depth": 60, "ensemble.shimmer": 35, "ensemble.mix": 70]),
            ("Wide Pad", ["ensemble.voices": 4, "ensemble.rate": 0.3, "ensemble.depth": 50, "ensemble.spread": 100, "ensemble.mix": 60]),
            ("Clean Doubler", ["ensemble.voices": 2, "ensemble.character": 0, "ensemble.depth": 25, "ensemble.shimmer": 10, "ensemble.mix": 40]),
            ("Vintage Bucket", ["ensemble.voices": 3, "ensemble.character": 1, "ensemble.tone": 6000, "ensemble.depth": 65, "ensemble.shimmer": 40]),
            ("Vocal Thickener", ["ensemble.voices": 3, "ensemble.character": 0, "ensemble.depth": 30, "ensemble.shimmer": 15, "ensemble.spread": 70, "ensemble.mix": 30]),
            ("Shimmer Keys", ["ensemble.voices": 4, "ensemble.shimmerrate": 7, "ensemble.shimmer": 60, "ensemble.depth": 40, "ensemble.mix": 55]),
            ("Dark Choir", ["ensemble.voices": 6, "ensemble.character": 1, "ensemble.tone": 4000, "ensemble.depth": 70, "ensemble.mix": 65]),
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

    /// SHAPESHIFT (2026-12-01): vocal starting points. Harmony intervals are scale steps unless
    /// HARMONY is SEMITONES (2 = a third, 4 = a fifth, 7 = an octave).
    static let shapeshift: [StockFactoryPreset] =
        set(Shapeshift.typeID, "Natural", [
            ("Octave Up Natural", ["shape.pitch": 12]),
            ("Octave Down Natural", ["shape.pitch": -12]),
            ("Fifth Up", ["shape.pitch": 7]),
            ("Bigger Voice", ["shape.formant": -3]),
            ("Smaller Voice", ["shape.formant": 3]),
            ("Deep Narrator", ["shape.pitch": -5, "shape.formant": -2]),
        ]) + set(Shapeshift.typeID, "Doubles and Width", [
            ("Tight Double", ["shape.double": 70, "shape.dbl.detune": 6, "shape.dbl.delay": 12, "shape.dbl.width": 70, "shape.humanize": 30]),
            ("Wide Double", ["shape.double": 85, "shape.dbl.detune": 10, "shape.dbl.delay": 24, "shape.dbl.width": 100, "shape.humanize": 40]),
            ("Loose Stack", ["shape.double": 100, "shape.dbl.detune": 16, "shape.dbl.delay": 40, "shape.dbl.width": 90, "shape.humanize": 70]),
            ("Octave Doubles", ["shape.double": 70, "shape.dbl.width": 90, "shape.h1.on": 1, "shape.h1.int": 7, "shape.h1.level": -14, "shape.h1.pan": 0,
                                "shape.h2.on": 1, "shape.h2.int": -7, "shape.h2.level": -14, "shape.h2.pan": 0]),
            ("Chorus Line", ["shape.double": 100, "shape.dbl.detune": 22, "shape.dbl.delay": 30, "shape.humanize": 90, "shape.lead": -3]),
        ]) + set(Shapeshift.typeID, "Harmonies", [
            ("Third Above", ["shape.h1.on": 1, "shape.h1.int": 2, "shape.h1.level": -5, "shape.h1.pan": -25]),
            ("Third Below", ["shape.h1.on": 1, "shape.h1.int": -2, "shape.h1.level": -5, "shape.h1.pan": 25]),
            ("Thirds Both Ways", ["shape.h1.on": 1, "shape.h1.int": 2, "shape.h1.pan": -50, "shape.h2.on": 1, "shape.h2.int": -2, "shape.h2.pan": 50]),
            ("Power Fifths", ["shape.h1.on": 1, "shape.h1.int": 4, "shape.h1.level": -4, "shape.h1.pan": -35,
                              "shape.h2.on": 1, "shape.h2.int": -3, "shape.h2.level": -6, "shape.h2.pan": 35]),
            ("Gospel Stack", ["shape.h1.on": 1, "shape.h1.int": 2, "shape.h1.pan": -40, "shape.h2.on": 1, "shape.h2.int": 4, "shape.h2.pan": 40,
                              "shape.h3.on": 1, "shape.h3.int": -3, "shape.h3.pan": -80, "shape.h3.level": -9,
                              "shape.h4.on": 1, "shape.h4.int": 7, "shape.h4.pan": 80, "shape.h4.level": -10, "shape.humanize": 45]),
            ("Wide Choir", ["shape.double": 60, "shape.h1.on": 1, "shape.h1.int": 2, "shape.h1.pan": -70, "shape.h2.on": 1, "shape.h2.int": 4, "shape.h2.pan": 70,
                            "shape.h3.on": 1, "shape.h3.int": -3, "shape.h3.pan": -100, "shape.h3.level": -8,
                            "shape.h4.on": 1, "shape.h4.int": -7, "shape.h4.pan": 100, "shape.h4.level": -10, "shape.humanize": 60]),
            ("Fourths and Fifths", ["shape.hmode": 1, "shape.h1.on": 1, "shape.h1.int": 5, "shape.h1.pan": -45, "shape.h2.on": 1, "shape.h2.int": 7, "shape.h2.pan": 45]),
            ("Low Octave Support", ["shape.h1.on": 1, "shape.h1.int": -7, "shape.h1.level": -8, "shape.h1.pan": 0, "shape.h1.formant": -2]),
        ]) + set(Shapeshift.typeID, "Character", [
            ("Small Bright Voice", ["shape.pitch": 4, "shape.formant": 5]),
            ("Giant", ["shape.pitch": -9, "shape.formant": -6]),
            ("Cartoon", ["shape.pitch": 9, "shape.transform": 1]),
            ("Slowed Down", ["shape.pitch": -4, "shape.transform": 1]),
            ("Hollow Formant", ["shape.formant": 8, "shape.mix": 60]),
        ]) + set(Shapeshift.typeID, "Creative", [
            ("Robot Lead", ["shape.transform": 2]),
            ("Robot Choir", ["shape.transform": 2, "shape.h1.on": 1, "shape.h1.int": 2, "shape.h2.on": 1, "shape.h2.int": 4, "shape.h3.on": 1, "shape.h3.int": -7]),
            ("Whisper Layer", ["shape.transform": 3, "shape.mix": 40]),
            ("Ghost Octaves", ["shape.transform": 3, "shape.h1.on": 1, "shape.h1.int": 7, "shape.h2.on": 1, "shape.h2.int": -7, "shape.lead": -12]),
            ("Detuned Swarm", ["shape.double": 100, "shape.dbl.detune": 30, "shape.dbl.delay": 55, "shape.humanize": 100,
                               "shape.h1.on": 1, "shape.h1.int": 0, "shape.h1.pan": -100, "shape.h2.on": 1, "shape.h2.int": 0, "shape.h2.pan": 100]),
        ])

    /// DUST (2026-12-01): granular textures from the track (INPUT) unless a preset says SAMPLE.
    static let dust: [StockFactoryPreset] =
        set(Dust.typeID, "Clouds", [
            ("Soft Cloud", ["dust.size": 180, "dust.density": 24, "dust.pscat": 20, "dust.spread": 70, "dust.mix": 45]),
            ("Thick Haze", ["dust.size": 400, "dust.density": 40, "dust.pscat": 35, "dust.spread": 90, "dust.tone": 6000, "dust.mix": 55]),
            ("Grain Shimmer", ["dust.voices": 2, "dust.chord": 1, "dust.size": 250, "dust.density": 20, "dust.spread": 80, "dust.feedback": 35, "dust.mix": 40]),
            ("Dust Storm", ["dust.size": 30, "dust.density": 160, "dust.pscat": 60, "dust.chaos": 70, "dust.spread": 100, "dust.mix": 50]),
            ("Long Smear", ["dust.position": 50, "dust.size": 900, "dust.density": 12, "dust.pscat": 40, "dust.shape": 0, "dust.mix": 60]),
        ]) + set(Dust.typeID, "Frozen", [
            ("Freeze Pad", ["dust.freeze": 1, "dust.size": 500, "dust.density": 30, "dust.pscat": 25, "dust.spread": 90, "dust.mix": 100]),
            ("Frozen Scan", ["dust.freeze": 1, "dust.scan": 25, "dust.size": 300, "dust.density": 25, "dust.spread": 70, "dust.mix": 100]),
            ("Frozen Choir", ["dust.freeze": 1, "dust.voices": 4, "dust.chord": 3, "dust.size": 600, "dust.density": 12, "dust.spread": 100, "dust.mix": 100]),
            ("Ice Drone", ["dust.freeze": 1, "dust.pitch": -12, "dust.size": 1000, "dust.density": 10, "dust.tone": 3000, "dust.mix": 100]),
        ]) + set(Dust.typeID, "Pitched", [
            ("Octave Halo", ["dust.voices": 2, "dust.chord": 1, "dust.size": 160, "dust.density": 30, "dust.spread": 60, "dust.mix": 40]),
            ("Fifth Stack", ["dust.voices": 3, "dust.chord": 2, "dust.size": 200, "dust.density": 20, "dust.spread": 80, "dust.mix": 45]),
            ("Major Bloom", ["dust.voices": 4, "dust.chord": 3, "dust.size": 300, "dust.density": 14, "dust.spread": 90, "dust.mix": 50]),
            ("Minor Bloom", ["dust.voices": 4, "dust.chord": 4, "dust.size": 300, "dust.density": 14, "dust.spread": 90, "dust.mix": 50]),
            ("Octave Sparkle", ["dust.pscatter": 24, "dust.pquant": 2, "dust.size": 80, "dust.density": 40, "dust.spread": 100, "dust.mix": 35]),
            ("Fifths Rain", ["dust.pscatter": 19, "dust.pquant": 3, "dust.size": 90, "dust.density": 30, "dust.spread": 100, "dust.mix": 40]),
        ]) + set(Dust.typeID, "Rhythmic", [
            ("Sixteenth Grains", ["dust.sync": 1, "dust.rate": 3, "dust.size": 60, "dust.shape": 2, "dust.mix": 60]),
            ("Triplet Spray", ["dust.sync": 1, "dust.rate": 4, "dust.size": 50, "dust.shape": 2, "dust.pscat": 30, "dust.spread": 100, "dust.mix": 60]),
            ("Loose Stutter", ["dust.sync": 1, "dust.rate": 5, "dust.size": 40, "dust.jitter": 40, "dust.shape": 4, "dust.mix": 70]),
            ("Eighth Swells", ["dust.sync": 1, "dust.rate": 1, "dust.size": 250, "dust.shape": 3, "dust.mix": 60]),
        ]) + set(Dust.typeID, "Strange", [
            ("Backwards Fog", ["dust.reverse": 100, "dust.size": 350, "dust.density": 20, "dust.spread": 80, "dust.mix": 55]),
            ("Half Reverse", ["dust.reverse": 50, "dust.size": 150, "dust.density": 30, "dust.pscat": 20, "dust.mix": 50]),
            ("Chaos Engine", ["dust.chaos": 100, "dust.pscatter": 12, "dust.pscat": 50, "dust.jitter": 60, "dust.spread": 100, "dust.mix": 55]),
            ("Feedback Bloom", ["dust.feedback": 75, "dust.voices": 2, "dust.chord": 2, "dust.size": 300, "dust.tone": 5000, "dust.mix": 45]),
            ("Underwater Grains", ["dust.pitch": -5, "dust.tone": 900, "dust.size": 220, "dust.density": 26, "dust.mix": 55]),
        ])

    /// FRACTURE (2026-12-01): settings over the four patterns (A busy, B sparse, C ratchets and
    /// pitch, D stops); a song's own patterns stay its own.
    static let fracture: [StockFactoryPreset] =
        set(Fracture.typeID, "Beat Repeat", [
            ("Busy Glitch", ["fr.pattern": 0, "fr.grid": 1, "fr.repeat": 2]),
            ("Sparse Accents", ["fr.pattern": 1, "fr.grid": 1, "fr.repeat": 1]),
            ("Eighth Repeats", ["fr.pattern": 0, "fr.grid": 0, "fr.repeat": 1]),
            ("Thirty-Second Rolls", ["fr.pattern": 2, "fr.grid": 3, "fr.repeat": 4]),
        ]) + set(Fracture.typeID, "Glitch", [
            ("Triplet Shards", ["fr.pattern": 0, "fr.grid": 2, "fr.repeat": 3, "fr.variation": 15]),
            ("Half Bar Loop", ["fr.pattern": 0, "fr.steps": 8, "fr.grid": 1]),
            ("Four Step Stab", ["fr.pattern": 2, "fr.steps": 4, "fr.grid": 1, "fr.repeat": 3]),
            ("Hard Edges", ["fr.pattern": 0, "fr.smooth": 0.5]),
            ("Soft Edges", ["fr.pattern": 0, "fr.smooth": 12]),
        ]) + set(Fracture.typeID, "Pitch and Filter", [
            ("Octave Jumps", ["fr.pattern": 2, "fr.pitch": 12]),
            ("Fifth Jumps", ["fr.pattern": 2, "fr.pitch": 7]),
            ("Two Octaves", ["fr.pattern": 2, "fr.pitch": 24]),
            ("Dark Sweeps", ["fr.pattern": 2, "fr.filter": 250, "fr.res": 30]),
            ("Screaming Sweeps", ["fr.pattern": 2, "fr.filter": 900, "fr.res": 90]),
        ]) + set(Fracture.typeID, "Stops", [
            ("Tape Stops", ["fr.pattern": 3, "fr.grid": 1]),
            ("Long Stops", ["fr.pattern": 3, "fr.grid": 0]),
            ("Wide Scratch", ["fr.pattern": 0, "fr.scratch": 100]),
            ("Tight Scratch", ["fr.pattern": 0, "fr.scratch": 20]),
        ]) + set(Fracture.typeID, "Random", [
            ("Light Variation", ["fr.pattern": 1, "fr.variation": 10]),
            ("Wild Variation", ["fr.pattern": 0, "fr.variation": 45]),
            ("Total Chaos", ["fr.pattern": 2, "fr.variation": 80, "fr.grid": 3]),
            ("Parallel Glitch", ["fr.pattern": 0, "fr.variation": 20, "fr.mix": 50]),
        ])

    /// MOTION PAD (2026-12-01): a MODE and its feel, ready to hold.
    static let motionPad: [StockFactoryPreset] =
        set(MotionPad.typeID, "Filter", [
            ("Sweep Filter", ["mp.mode": 0, "mp.y": 35]),
            ("Screaming Sweep", ["mp.mode": 0, "mp.y": 85]),
            ("Slow Return Filter", ["mp.mode": 0, "mp.y": 40, "mp.release": 900]),
        ]) + set(MotionPad.typeID, "Echo", [
            ("Echo Throw", ["mp.mode": 1, "mp.echo": 60]),
            ("Long Echo Throw", ["mp.mode": 1, "mp.echo": 80, "mp.y": 70]),
            ("Free Echo", ["mp.mode": 1, "mp.sync": 0, "mp.echo": 60]),
            ("Dub Siren Space", ["mp.mode": 5, "mp.echo": 75, "mp.y": 75]),
        ]) + set(MotionPad.typeID, "Repeat and Stutter", [
            ("Beat Repeat", ["mp.mode": 2]),
            ("Pitched Repeat", ["mp.mode": 2, "mp.y": 80]),
            ("Stutter Gate", ["mp.mode": 3]),
            ("Breakdown", ["mp.mode": 6]),
        ]) + set(MotionPad.typeID, "Stops", [
            ("Tape Stop", ["mp.mode": 4]),
            ("Slow Tape Stop", ["mp.mode": 4, "mp.x": 20]),
            ("Quick Brake", ["mp.mode": 4, "mp.x": 85, "mp.release": 300]),
        ]) + set(MotionPad.typeID, "Custom", [
            ("Repeat and Pitch", ["mp.mode": 7, "mp.xtarget": 5, "mp.ytarget": 6]),
            ("Gate and Filter", ["mp.mode": 7, "mp.xtarget": 7, "mp.ytarget": 1]),
            ("Echo Time and Filter", ["mp.mode": 7, "mp.xtarget": 3, "mp.ytarget": 1]),
        ])

    /// PHANTOM (2026-12-01): freezes, trails, blurs, partials and pitched ghosts.
    static let phantom: [StockFactoryPreset] =
        set(Phantom.typeID, "Freeze", [
            ("Held Moment", ["ph.freeze": 1, "ph.fade": 60]),
            ("Frozen Pad", ["ph.freeze": 1, "ph.fade": 300, "ph.atmos": 40]),
            ("Ghost Cloud", ["ph.freeze": 1, "ph.fade": 600, "ph.atmos": 80, "ph.smear": 30]),
        ]) + set(Phantom.typeID, "Decay", [
            ("Spectral Trail", ["ph.decay": 2500]),
            ("Endless Bloom", ["ph.decay": 12_000, "ph.atmos": 30]),
            ("Rising Trail", ["ph.decay": 1500, "ph.pitch": 12, "ph.mix": 40]),
        ]) + set(Phantom.typeID, "Smear", [
            ("Blurred Tones", ["ph.smear": 60]),
            ("Wash", ["ph.smear": 100, "ph.atmos": 50]),
            ("Underwater Haze", ["ph.smear": 40, "ph.atmos": 70, "ph.harm": -30]),
        ]) + set(Phantom.typeID, "Harmonics", [
            ("Partials Only", ["ph.harm": 100]),
            ("Noise Ghost", ["ph.harm": -100]),
            ("Glass Tones", ["ph.harm": 80, "ph.res": 2, "ph.decay": 800]),
        ]) + set(Phantom.typeID, "Pitch", [
            ("Octave Up Ghost", ["ph.pitch": 12, "ph.atmos": 20, "ph.mix": 50]),
            ("Octave Down", ["ph.pitch": -12]),
            ("Fifth Above", ["ph.pitch": 7, "ph.mix": 40]),
            ("Deep Phantom", ["ph.pitch": -24, "ph.decay": 3000, "ph.atmos": 40, "ph.mix": 60]),
        ]) + set(Phantom.typeID, "Space", [
            ("Airy Width", ["ph.atmos": 35, "ph.mix": 50]),
            ("Haunted Room", ["ph.atmos": 60, "ph.decay": 1800, "ph.mix": 45]),
        ])

    /// MEMORY (2026-12-01): worn tape, cassettes, old radios and records. Defaults: TAPE, WOW and
    /// FLUTTER on; DRIFT, STEREO, DROPOUTS, DUST and RADIO off.
    static let memory: [StockFactoryPreset] =
        set(Memory.typeID, "Tape", [
            ("Warm Tape", ["mem.drive": 9, "mem.tone": 45, "mem.wow": 15, "mem.flutter": 15]),
            ("Hot Tape", ["mem.drive": 18, "mem.tone": 40, "mem.wow": 20]),
            ("Clean Machine", ["mem.drive": 3, "mem.tone": 15, "mem.wow": 8, "mem.flutter": 10]),
        ]) + set(Memory.typeID, "Cassette", [
            ("Old Cassette", ["mem.drive": 10, "mem.tone": 65, "mem.wow": 45, "mem.flutter": 40, "mem.driftOn": 1, "mem.dustOn": 1,
                              "mem.crackle": 0, "mem.hiss": 35]),
            ("Chewed Tape", ["mem.wow": 80, "mem.wowRate": 1.2, "mem.flutter": 60, "mem.dropOn": 1, "mem.dropRate": 55, "mem.dropDepth": 75,
                             "mem.stereoOn": 1, "mem.stereo": 60]),
            ("Mixtape Memory", ["mem.drive": 8, "mem.tone": 55, "mem.wow": 35, "mem.flutter": 30, "mem.driftOn": 1, "mem.drift": 40,
                                "mem.stereoOn": 1, "mem.stereo": 35]),
        ]) + set(Memory.typeID, "Wobble", [
            ("Seasick", ["mem.wow": 100, "mem.wowRate": 0.4, "mem.flutterOn": 0, "mem.driftOn": 1, "mem.drift": 60]),
            ("Warped Record", ["mem.wow": 70, "mem.wowRate": 0.55, "mem.flutter": 10, "mem.dustOn": 1, "mem.crackle": 45, "mem.hiss": 10]),
            ("Nervous Motor", ["mem.wow": 10, "mem.flutter": 90, "mem.flutterRate": 18]),
        ]) + set(Memory.typeID, "Dust", [
            ("Dusty Record", ["mem.tapeOn": 0, "mem.wow": 12, "mem.flutterOn": 0, "mem.dustOn": 1, "mem.crackle": 60, "mem.hiss": 15]),
            ("Attic Find", ["mem.tone": 70, "mem.wow": 30, "mem.dustOn": 1, "mem.crackle": 80, "mem.hiss": 30, "mem.dropOn": 1, "mem.dropRate": 20]),
        ]) + set(Memory.typeID, "Radio", [
            ("Old Radio", ["mem.radioOn": 1, "mem.tune": 1400, "mem.band": 35, "mem.dustOn": 1, "mem.crackle": 15, "mem.hiss": 30]),
            ("Telephone", ["mem.radioOn": 1, "mem.tune": 1700, "mem.band": 15, "mem.wowOn": 0, "mem.flutterOn": 0]),
            ("Distant Station", ["mem.radioOn": 1, "mem.tune": 900, "mem.band": 25, "mem.driftOn": 1, "mem.dropOn": 1, "mem.dropRate": 40,
                                 "mem.dustOn": 1, "mem.hiss": 50]),
        ]) + set(Memory.typeID, "Wear", [
            ("Worn Edges", ["mem.stereoOn": 1, "mem.stereo": 70, "mem.dropOn": 1, "mem.dropRate": 25, "mem.dropDepth": 40]),
            ("Fading Memory", ["mem.tone": 80, "mem.wow": 50, "mem.driftOn": 1, "mem.drift": 70, "mem.dropOn": 1, "mem.dropRate": 60,
                               "mem.dropDepth": 85, "mem.dustOn": 1, "mem.hiss": 40, "mem.mix": 80]),
        ])

    /// AFTERLIFE (2026-12-01): shimmers, reversed swells, frozen pads and shaped tails.
    static let afterlife: [StockFactoryPreset] =
        set(Afterlife.typeID, "Space", [
            ("Wide Hall", ["al.size": 75, "al.decay": 3.5, "al.mix": 30]),
            ("Endless Cathedral", ["al.size": 100, "al.decay": 20, "al.diffusion": 90, "al.mix": 40]),
            ("Small Dark Room", ["al.size": 20, "al.decay": 0.9, "al.highcut": 3500, "al.mix": 25]),
        ]) + set(Afterlife.typeID, "Shimmer", [
            ("Octave Shimmer", ["al.shimmer": 45, "al.shimmerPitch": 4, "al.decay": 8, "al.size": 80, "al.mix": 40]),
            ("Fifth Heaven", ["al.shimmer": 40, "al.shimmerPitch": 3, "al.decay": 10, "al.size": 85, "al.mix": 40]),
            ("Two Octaves Up", ["al.shimmer": 35, "al.shimmerPitch": 6, "al.decay": 12, "al.highcut": 12_000, "al.mix": 35]),
            ("Sinking Shimmer", ["al.shimmer": 50, "al.shimmerPitch": 0, "al.decay": 9, "al.lowcut": 40, "al.mix": 40]),
        ]) + set(Afterlife.typeID, "Reverse", [
            ("Backwards Swell", ["al.reverse": 100, "al.reverseLen": 800, "al.decay": 2.5, "al.mix": 45]),
            ("Ghost Rewind", ["al.reverse": 70, "al.reverseLen": 1400, "al.decay": 5, "al.shimmer": 25, "al.mix": 40]),
        ]) + set(Afterlife.typeID, "Freeze", [
            ("Frozen Pad", ["al.freeze": 1, "al.size": 90, "al.mix": 60]),
            ("Infinite Shimmer", ["al.freeze": 1, "al.shimmer": 30, "al.size": 100, "al.mix": 55]),
        ]) + set(Afterlife.typeID, "Shaped", [
            ("Gated Drums", ["al.shape": 1, "al.shapeTime": 250, "al.size": 55, "al.decay": 3, "al.mix": 35]),
            ("Slow Swell", ["al.shape": 2, "al.shapeTime": 1200, "al.decay": 6, "al.mix": 45]),
            ("Ducked Vocal Hall", ["al.shape": 3, "al.shapeTime": 500, "al.decay": 4, "al.size": 70, "al.mix": 35]),
        ]) + set(Afterlife.typeID, "Motion", [
            ("Drifting Space", ["al.mod": 80, "al.modRate": 0.3, "al.decay": 6, "al.mix": 40]),
            ("Narrow Tail", ["al.width": 30, "al.decay": 2.5, "al.mix": 30]),
            ("Extra Wide", ["al.width": 150, "al.decay": 4, "al.mix": 35]),
        ])

    /// IMPACT (2026-12-01): drum hits made snappier, softer, tighter or longer.
    static let impact: [StockFactoryPreset] =
        set(Impact.typeID, "Drums", [
            ("Snappy Kit", ["im.lowAtk": 30, "im.midAtk": 50, "im.highAtk": 40]),
            ("Tight Room", ["im.lowSus": -40, "im.midSus": -50, "im.highSus": -30]),
            ("Big Room", ["im.lowSus": 30, "im.midSus": 50, "im.highSus": 30, "im.length": 600]),
            ("Soft Hits", ["im.lowAtk": -40, "im.midAtk": -50, "im.highAtk": -50]),
        ]) + set(Impact.typeID, "Kick", [
            ("Kick Punch", ["im.punch": 70, "im.xlow": 120]),
            ("Long 808", ["im.lowSus": 60, "im.length": 900, "im.xlow": 100]),
            ("Kick Click", ["im.midAtk": 60, "im.highAtk": 40, "im.xlow": 100]),
        ]) + set(Impact.typeID, "Snare", [
            ("Snare Crack", ["im.midAtk": 70, "im.highAtk": 30, "im.xlow": 180, "im.xhigh": 4000]),
            ("Fat Snare", ["im.lowSus": 30, "im.midSus": 40, "im.sat": 35, "im.drive": 12]),
        ]) + set(Impact.typeID, "Saturate", [
            ("Parallel Crunch", ["im.sat": 50, "im.drive": 15, "im.midAtk": 20]),
            ("Dirty Smack", ["im.sat": 70, "im.drive": 20, "im.punch": 40, "im.highAtk": 30]),
        ]) + set(Impact.typeID, "Mix", [
            ("Drum Bus Glue", ["im.lowAtk": 15, "im.midAtk": 20, "im.highAtk": 10, "im.midSus": -10, "im.sat": 20, "im.mix": 70]),
            ("Tame Cymbals", ["im.highSus": -50, "im.highAtk": -20, "im.xhigh": 6000]),
            ("Loop Tighten", ["im.lowSus": -30, "im.midSus": -40, "im.highSus": -40, "im.length": 200]),
        ])

    /// PULSE (2026-12-01): pumps, gates, sweeps and wobbles. Shapes: 1 DUCK, 2 PUMP, 3 GATE,
    /// 4 STUTTER, 5 RAMP UP, 6 RAMP DOWN, 7 TRIANGLE, 8 SINE, 9 SWELL, 10 BOUNCE, 11 STAIRS.
    static let pulse: [StockFactoryPreset] =
        set(Pulse.typeID, "Pump", [
            ("Quarter Duck", ["pu.volShape": 1, "pu.rate": 6]),
            ("Deep Pump", ["pu.volShape": 2, "pu.rate": 6, "pu.volDepth": 100]),
            ("Gentle Breathing", ["pu.volShape": 2, "pu.rate": 6, "pu.volDepth": 45]),
            ("Half-Note Swell", ["pu.volShape": 9, "pu.rate": 7, "pu.volDepth": 80]),
        ]) + set(Pulse.typeID, "Gate", [
            ("Eighth Gate", ["pu.volShape": 3, "pu.rate": 4, "pu.smooth": 2]),
            ("Sixteenth Chop", ["pu.volShape": 3, "pu.rate": 2, "pu.smooth": 1]),
            ("Stutter Bar", ["pu.volShape": 4, "pu.rate": 6, "pu.smooth": 1.5]),
            ("Triplet Gate", ["pu.volShape": 3, "pu.rate": 3, "pu.smooth": 2]),
        ]) + set(Pulse.typeID, "Filter", [
            ("Rising Sweep Bar", ["pu.volOn": 0, "pu.filterOn": 1, "pu.filterShape": 5, "pu.rate": 8, "pu.reso": 35]),
            ("Wobble Eighths", ["pu.volOn": 0, "pu.filterOn": 1, "pu.filterShape": 8, "pu.rate": 4, "pu.filterLow": 200, "pu.filterHigh": 3000, "pu.reso": 55]),
            ("Pumping Filter", ["pu.volShape": 1, "pu.filterOn": 1, "pu.filterShape": 1, "pu.filterLow": 400, "pu.filterHigh": 12_000]),
            ("High-Pass Lift", ["pu.volOn": 0, "pu.filterOn": 1, "pu.filterType": 1, "pu.filterShape": 6, "pu.rate": 9,
                                "pu.filterLow": 30, "pu.filterHigh": 1500]),
        ]) + set(Pulse.typeID, "Pan", [
            ("Auto Pan Quarter", ["pu.volOn": 0, "pu.panOn": 1, "pu.panShape": 8, "pu.rate": 6, "pu.panDepth": 70]),
            ("Ping Pong Eighths", ["pu.volOn": 0, "pu.panOn": 1, "pu.panShape": 3, "pu.rate": 5, "pu.panDepth": 90, "pu.smooth": 4]),
        ]) + set(Pulse.typeID, "Pitch", [
            ("Tape Dip", ["pu.volOn": 0, "pu.pitchOn": 1, "pu.pitchShape": 9, "pu.pitchDepth": 2, "pu.rate": 7]),
            ("Octave Stairs", ["pu.volOn": 0, "pu.pitchOn": 1, "pu.pitchShape": 11, "pu.pitchDepth": 12, "pu.rate": 8, "pu.mix": 70]),
            ("Seasick Wobble", ["pu.volOn": 0, "pu.pitchOn": 1, "pu.pitchShape": 8, "pu.pitchDepth": 0.4, "pu.rate": 7]),
        ]) + set(Pulse.typeID, "Triggered", [
            ("Kick Ducker (Sidechain)", ["pu.trigger": 3, "pu.mode": 1, "pu.volShape": 1, "pu.rate": 5, "pu.threshold": -24]),
            ("Hit Follower (Audio)", ["pu.trigger": 1, "pu.mode": 1, "pu.volShape": 10, "pu.rate": 6, "pu.threshold": -18]),
            ("Note Gate (MIDI)", ["pu.trigger": 2, "pu.mode": 1, "pu.volShape": 6, "pu.rate": 7, "pu.smooth": 2]),
            ("Note Filter Pluck (MIDI)", ["pu.trigger": 2, "pu.mode": 1, "pu.volOn": 0, "pu.filterOn": 1, "pu.filterShape": 6, "pu.rate": 5,
                                          "pu.reso": 40]),
        ])

    /// RESONANCE (2026-12-01): sympathetic strings, chords, bells and drones. Scales by position
    /// in MusicScale.all (0 major, 1 natural minor, 4 dorian, 9 major pentatonic, 10 minor pentatonic).
    static let resonance: [StockFactoryPreset] =
        set(Resonance.typeID, "Scale", [
            ("Sympathetic Strings", ["rs.mode": 0, "rs.scale": 0, "rs.songkey": 0, "rs.voices": 12, "rs.decay": 3, "rs.damp": 40, "rs.mix": 35]),
            ("Minor Pentatonic Halo", ["rs.mode": 0, "rs.scale": 10, "rs.songkey": 0, "rs.voices": 10, "rs.decay": 5, "rs.mix": 40]),
            ("Dorian Shimmer", ["rs.mode": 0, "rs.scale": 4, "rs.songkey": 0, "rs.octave": 3, "rs.voices": 8, "rs.decay": 4, "rs.tone": 70, "rs.mix": 40]),
        ]) + set(Resonance.typeID, "Chord", [
            ("Major Glow", ["rs.mode": 1, "rs.chord": 0, "rs.voices": 9, "rs.decay": 4, "rs.mix": 40]),
            ("Minor 7 Pad", ["rs.mode": 1, "rs.chord": 5, "rs.voices": 12, "rs.decay": 8, "rs.damp": 50, "rs.mix": 50]),
            ("Sus Air", ["rs.mode": 1, "rs.chord": 3, "rs.octave": 3, "rs.voices": 9, "rs.decay": 6, "rs.tone": 75, "rs.mix": 35]),
            ("Power Drone", ["rs.mode": 1, "rs.chord": 8, "rs.octave": 1, "rs.voices": 6, "rs.decay": 12, "rs.mix": 45]),
        ]) + set(Resonance.typeID, "Overtones", [
            ("String Body", ["rs.mode": 2, "rs.voices": 12, "rs.decay": 1.5, "rs.damp": 60, "rs.mix": 40]),
            ("Organ Pipe", ["rs.mode": 2, "rs.voices": 8, "rs.decay": 6, "rs.damp": 20, "rs.width": 30, "rs.mix": 45]),
        ]) + set(Resonance.typeID, "Metal", [
            ("Bell Tower", ["rs.mode": 3, "rs.stretch": 70, "rs.voices": 10, "rs.decay": 8, "rs.damp": 30, "rs.transient": 60, "rs.mix": 50]),
            ("Bar Chime", ["rs.mode": 3, "rs.stretch": 100, "rs.octave": 3, "rs.voices": 6, "rs.decay": 3, "rs.transient": 80, "rs.mix": 45]),
            ("Plate Metal", ["rs.mode": 3, "rs.stretch": 45, "rs.voices": 16, "rs.decay": 2, "rs.damp": 60, "rs.width": 90, "rs.mix": 40]),
        ]) + set(Resonance.typeID, "Drums", [
            ("Tuned Snare Ring", ["rs.mode": 1, "rs.chord": 1, "rs.voices": 6, "rs.decay": 0.6, "rs.transient": 100, "rs.mix": 30]),
            ("Melodic Hats", ["rs.mode": 0, "rs.scale": 9, "rs.songkey": 0, "rs.octave": 4, "rs.voices": 8, "rs.decay": 0.8, "rs.transient": 80, "rs.mix": 35]),
            ("Kick Tone", ["rs.mode": 2, "rs.octave": 0, "rs.voices": 3, "rs.decay": 0.5, "rs.damp": 80, "rs.transient": 100, "rs.mix": 30]),
        ])

    /// SPECTRAL PRESS (2026-12-01): a compressor per frequency. Each preset names only what differs
    /// from the defaults (DOWN, THRESHOLD −30, TILT −3, RATIO 3, RANGE 12, 10 / 150 ms, SMOOTHING 30 %).
    static let spectralPress: [StockFactoryPreset] =
        set(SpectralPress.typeID, "Mix Bus", [
            ("Gentle Spectral Glue", ["sp.threshold": -36, "sp.ratio": 1.8, "sp.range": 4, "sp.release": 250, "sp.smooth": 60]),
            ("Even Out the Mix", ["sp.threshold": -40, "sp.ratio": 2.5, "sp.range": 6, "sp.smooth": 50]),
            ("Dense and Upfront", ["sp.mode": 1, "sp.threshold": -36, "sp.ratio": 2, "sp.range": 6, "sp.smooth": 50, "sp.mix": 60]),
        ]) + set(SpectralPress.typeID, "Mastering", [
            ("Tame the Harsh Top", ["sp.threshold": -42, "sp.ratio": 4, "sp.range": 6, "sp.low": 2500, "sp.attack": 5, "sp.release": 80]),
            ("Smooth Low Mids", ["sp.threshold": -30, "sp.ratio": 2.5, "sp.range": 5, "sp.low": 150, "sp.high": 600, "sp.smooth": 60]),
            ("Lift the Detail", ["sp.mode": 1, "sp.threshold": -45, "sp.ratio": 1.6, "sp.range": 4, "sp.low": 1500, "sp.mix": 70]),
        ]) + set(SpectralPress.typeID, "Vocals", [
            ("Vocal Smoother", ["sp.threshold": -36, "sp.ratio": 4, "sp.range": 8, "sp.low": 800, "sp.attack": 3, "sp.release": 60]),
            ("Sibilance and Ring", ["sp.threshold": -44, "sp.ratio": 6, "sp.range": 10, "sp.low": 3500, "sp.attack": 1, "sp.release": 40, "sp.smooth": 10]),
            ("Bring Up the Breath", ["sp.mode": 1, "sp.threshold": -40, "sp.ratio": 2, "sp.range": 8, "sp.low": 2000]),
        ]) + set(SpectralPress.typeID, "Drums", [
            ("Room Up, Hits Steady", ["sp.mode": 1, "sp.threshold": -34, "sp.ratio": 2.5, "sp.range": 10, "sp.attack": 2, "sp.release": 300]),
            ("Cymbal Wash Control", ["sp.threshold": -40, "sp.ratio": 5, "sp.range": 10, "sp.low": 5000, "sp.release": 200]),
            ("Kick and Snare Tone Lock", ["sp.threshold": -24, "sp.ratio": 3, "sp.range": 8, "sp.high": 800, "sp.attack": 15]),
        ]) + set(SpectralPress.typeID, "Sound Design", [
            ("Flatten Everything", ["sp.threshold": -50, "sp.tilt": 0, "sp.ratio": 20, "sp.range": 30, "sp.attack": 1, "sp.release": 20, "sp.smooth": 0]),
            ("Spectral Freeze-Dry", ["sp.mode": 1, "sp.threshold": -20, "sp.ratio": 10, "sp.range": 24, "sp.smooth": 80]),
            ("What It Takes", ["sp.threshold": -40, "sp.ratio": 6, "sp.range": 18, "sp.delta": 1]),
        ])

    /// LOCKSTEP (2026-12-01): starting points; ANALYZE finds the real settings for a pair of tracks.
    /// Each preset names only what differs from the defaults (DELAY 0, ROTATE 0, INVERT off).
    static let lockstep: [StockFactoryPreset] =
        set(Lockstep.typeID, "Starting Points", [
            ("Flip Polarity", ["ls.invert": 1]),
            ("Snare Bottom", ["ls.invert": 1, "ls.delay": -0.4]),
            ("Overheads to Close Mics", ["ls.delay": -3.5]),
            ("Room Mic to Close Mics", ["ls.delay": -8.7]),
            ("Amp Against DI", ["ls.delay": -1.2, "ls.rotate": -35]),
        ])

    /// MIC CHECK (2026-12-21): the microphone and placement for a job. Each preset names only what
    /// differs from the defaults (BIG BOTTLE at 15 cm on axis, recorded on a flat mic, DRIVE 10 %).
    static let micCheck: [StockFactoryPreset] = {
        func mic(_ name: String) -> Double { Double(MicCheck.models.firstIndex { $0.name == name } ?? 0) }
        return set(MicCheck.typeID, "Vocals", [
            ("Big Tube Lead", ["miccheck.mic": mic("BIG BOTTLE"), "miccheck.distance": 12]),
            ("Glossy Rap Vocal", ["miccheck.mic": mic("HEAT SINK"), "miccheck.distance": 8, "miccheck.drive": 20]),
            ("Airy Pop Vocal", ["miccheck.mic": mic("SILK TUBE"), "miccheck.distance": 15]),
            ("Smooth R&B Close", ["miccheck.mic": mic("VELVET TUBE"), "miccheck.distance": 5, "miccheck.lowcut": 1]),
            ("Dark Ballad", ["miccheck.mic": mic("GRAND TUBE"), "miccheck.distance": 20]),
            ("Vintage Soul", ["miccheck.mic": mic("WARM HALO"), "miccheck.drive": 45]),
            ("Studio Standard", ["miccheck.mic": mic("FET STANDARD"), "miccheck.distance": 15]),
            ("Rock Scream", ["miccheck.mic": mic("WORKHORSE"), "miccheck.distance": 3, "miccheck.drive": 55]),
        ]) + set(MicCheck.typeID, "Voice and Podcast", [
            ("Late Night Radio", ["miccheck.mic": mic("RADIO DYNAMIC"), "miccheck.distance": 4]),
            ("Even Broadcast", ["miccheck.mic": mic("TALK DYNAMIC"), "miccheck.distance": 6]),
            ("Velvet Narrator", ["miccheck.mic": mic("RIBBON SPEECH"), "miccheck.distance": 10]),
            ("Phone Take Rescue", ["miccheck.mic": mic("VELVET TUBE"), "miccheck.source": 2]),
            ("Stage Mic to Studio", ["miccheck.mic": mic("SILK TUBE"), "miccheck.source": 1]),
        ]) + set(MicCheck.typeID, "Drums", [
            ("Kick Click", ["miccheck.mic": mic("EGG KICK"), "miccheck.distance": 5]),
            ("Kick Scoop", ["miccheck.mic": mic("SCOOP KICK"), "miccheck.distance": 8]),
            ("Snare Crack", ["miccheck.mic": mic("CRACK SNARE"), "miccheck.distance": 4]),
            ("Workhorse Snare", ["miccheck.mic": mic("WORKHORSE"), "miccheck.distance": 4, "miccheck.axis": 20]),
            ("Tom Punch", ["miccheck.mic": mic("TOM DYNAMIC"), "miccheck.distance": 5]),
            ("Clean Overheads", ["miccheck.mic": mic("OVERHEAD PENCIL"), "miccheck.distance": 60, "miccheck.drive": 0]),
            ("Hats Off Axis", ["miccheck.mic": mic("SHIMMER PENCIL"), "miccheck.distance": 20, "miccheck.axis": 45]),
        ]) + set(MicCheck.typeID, "Instruments", [
            ("Guitar Cab Ribbon", ["miccheck.mic": mic("STEEL RIBBON"), "miccheck.distance": 6]),
            ("Guitar Cab Edge", ["miccheck.mic": mic("FLAT FACE SILVER"), "miccheck.distance": 3, "miccheck.axis": 30]),
            ("Bass Cab", ["miccheck.mic": mic("PUNCH FET"), "miccheck.distance": 10]),
            ("Acoustic Guitar", ["miccheck.mic": mic("SMOOTH PENCIL"), "miccheck.distance": 25]),
            ("Piano Pair Feel", ["miccheck.mic": mic("SQUARE FET VINTAGE"), "miccheck.distance": 30, "miccheck.pattern": 2]),
            ("Horns", ["miccheck.mic": mic("TWIN RIBBON"), "miccheck.distance": 40]),
        ]) + set(MicCheck.typeID, "Lo-Fi", [
            ("Crystal Radio", ["miccheck.mic": mic("CRYSTAL"), "miccheck.drive": 60]),
            ("Old Broadcast", ["miccheck.mic": mic("BROADCAST TUBE"), "miccheck.drive": 70, "miccheck.lowcut": 2]),
            ("Through the Foam", ["miccheck.mic": mic("STUDIO DYNAMIC FOAM"), "miccheck.axis": 30]),
        ])
    }()

    /// HUSH (2026-12-01): voice and dialog clean-up. Each preset names only what differs from the
    /// defaults (DENOISE 12 dB following the noise, SENSITIVITY 0, ADAPT 5 %, DEREVERB off, ROOM
    /// DECAY 0.8 s, EARLY 40 ms, SMOOTHING 50 %).
    static let hush: [StockFactoryPreset] =
        set(Hush.typeID, "Vocals", [
            ("Light Hiss Lift", ["hush.noise": 6, "hush.smooth": 40]),
            ("Home Studio Vocal", ["hush.noise": 10, "hush.verb": 6, "hush.decay": 0.5]),
            ("Fan Under the Take", ["hush.noise": 16, "hush.sense": 3, "hush.smooth": 60]),
        ]) + set(Hush.typeID, "Dialog", [
            ("Interview Clean-Up", ["hush.noise": 15, "hush.verb": 8, "hush.decay": 0.6, "hush.early": 30]),
            ("Street Dialog", ["hush.noise": 18, "hush.adapt": 12, "hush.smooth": 65]),
            ("Phone Recording", ["hush.noise": 20, "hush.sense": 4, "hush.smooth": 70, "hush.output": 2]),
        ]) + set(Hush.typeID, "Podcast", [
            ("Podcast Voice", ["hush.noise": 14, "hush.verb": 5, "hush.decay": 0.4, "hush.early": 25]),
            ("Learn the Room Tone", ["hush.mode": 1, "hush.noise": 18]),
            ("Noisy Guest", ["hush.noise": 22, "hush.sense": 5, "hush.adapt": 10, "hush.smooth": 70]),
        ]) + set(Hush.typeID, "Room", [
            ("Small Room Dry", ["hush.noise": 6, "hush.verb": 12, "hush.decay": 0.4, "hush.early": 20]),
            ("Live Room Tamed", ["hush.noise": 6, "hush.verb": 16, "hush.decay": 1.2, "hush.early": 50]),
            ("Hall to Booth", ["hush.noise": 4, "hush.verb": 24, "hush.decay": 2.4, "hush.early": 60, "hush.smooth": 65]),
        ]) + set(Hush.typeID, "Repair", [
            ("Hum and Hiss Floor", ["hush.noise": 24, "hush.sense": 2, "hush.smooth": 60]),
            ("Hear What Goes", ["hush.listen": 1]),
            ("Gentle Restore", ["hush.noise": 8, "hush.sense": -3, "hush.verb": 4, "hush.smooth": 35]),
        ])

    /// SCORCH (2026-12-01): multiband saturation for mixes, buses and sounds. Each preset names only
    /// what differs from the defaults (TUBE 6 dB low, TAPE 4 / 3 / 2 dB above; 120 Hz, 1 kHz, 6 kHz).
    static let scorch: [StockFactoryPreset] =
        set(Scorch.typeID, "Mix Bus", [
            ("Gentle Glue", ["scorch.drive1": 3, "scorch.drive2": 2, "scorch.drive3": 2, "scorch.drive4": 1]),
            ("Warm Tape Bus", ["scorch.type1": 0, "scorch.drive1": 6, "scorch.drive2": 5, "scorch.drive3": 4, "scorch.drive4": 3, "scorch.mix": 80]),
            ("Tube Master Density", ["scorch.drive1": 4, "scorch.type2": 1, "scorch.drive2": 3, "scorch.drive3": 2, "scorch.drive4": 1, "scorch.mix": 60]),
        ]) + set(Scorch.typeID, "Drums", [
            ("Thick Kick, Clean Top", ["scorch.drive1": 12, "scorch.drive2": 6, "scorch.drive3": 0, "scorch.drive4": 0]),
            ("Crushed Room", ["scorch.type1": 2, "scorch.drive1": 10, "scorch.type2": 2, "scorch.drive2": 12, "scorch.type3": 2, "scorch.drive3": 12,
                              "scorch.drive4": 6, "scorch.mix": 50]),
            ("Snare Crack", ["scorch.x2": 800, "scorch.type3": 2, "scorch.drive3": 10, "scorch.drive4": 4]),
        ]) + set(Scorch.typeID, "Bass", [
            ("808 Growl", ["scorch.x1": 90, "scorch.drive1": 3, "scorch.type2": 1, "scorch.drive2": 15, "scorch.drive3": 9, "scorch.level3": -3]),
            ("Folded Sub Edge", ["scorch.x1": 100, "scorch.type1": 0, "scorch.drive1": 2, "scorch.type2": 3, "scorch.drive2": 14, "scorch.mix": 70]),
            ("Tube Bass Warmth", ["scorch.drive1": 9, "scorch.type2": 1, "scorch.drive2": 6, "scorch.drive3": 2, "scorch.drive4": 0]),
        ]) + set(Scorch.typeID, "Vocals", [
            ("Vocal Presence", ["scorch.x1": 200, "scorch.drive1": 0, "scorch.type2": 1, "scorch.drive3": 6, "scorch.drive4": 3]),
            ("Radio Edge", ["scorch.drive1": 0, "scorch.level1": -12, "scorch.type2": 2, "scorch.drive2": 14, "scorch.type3": 2, "scorch.drive3": 14,
                            "scorch.level4": -12]),
            ("Airy Tape Top", ["scorch.x3": 8000, "scorch.drive1": 0, "scorch.drive2": 0, "scorch.drive4": 8]),
        ]) + set(Scorch.typeID, "Sound Design", [
            ("Wavefold Synth", ["scorch.type1": 3, "scorch.type2": 3, "scorch.type3": 3, "scorch.type4": 3, "scorch.drive1": 12, "scorch.drive2": 18,
                                "scorch.drive3": 18, "scorch.drive4": 12]),
            ("Broken Speaker", ["scorch.drive1": 0, "scorch.level1": -12, "scorch.type2": 2, "scorch.drive2": 24, "scorch.type3": 2, "scorch.drive3": 24,
                                "scorch.level4": -12, "scorch.output": -6]),
            ("Hot Highs Only", ["scorch.drive1": 0, "scorch.drive2": 0, "scorch.drive3": 6, "scorch.type4": 2, "scorch.drive4": 16]),
        ])
}
