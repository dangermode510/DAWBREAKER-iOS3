// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the stock plug-ins' factory presets (Model/StockFactoryPresets.swift), R FACTORY PRESETS
//
// Every value names a real parameter of its plug-in and sits in that parameter's range; names
// are unique per plug-in; every stock plug-in without presets of its own gets some; and each
// state builder lands the values (PRISM bands switched on, a kit's extras kept, Q-Sampler's
// sample kept). Run on Linux by tools/factorypresets/check.sh.

extension SelfTest {
    static func stockFactoryPresetRegressions(_ check: (Bool, String) -> Void) {
        let all = StockFactoryPresets.all
        let qsSpecs = QSAuto.allCases.map { a in ParameterSpec(id: ParameterID(a.id), label: a.key, minimum: -1e9, maximum: 1e9, defaultValue: 0, unit: .none) }
        let prismExtras: Set<String> = ["prismeq.linear", "prismeq.character", "prismeq.autogain"]
        // Every value is one of the plug-in's parameters, inside its range.
        var bad: [String] = []
        for p in all {
            for (id, v) in p.values {
                let spec: ParameterSpec?
                switch p.typeID {
                case "danger.prismeq": spec = prismExtras.contains(id) ? .toggle(ParameterID(id), label: id) : PrismParam.spec(ParameterID(id))
                case "danger.downshift": spec = DownshiftParam.spec(ParameterID(id))
                case "danger.quicksampler": spec = QSAuto.byID[id] != nil ? qsSpecs.first { $0.id.rawValue == id } : nil
                default: spec = KitParamCatalog.byType[p.typeID]?.params.first { $0.spec.id.rawValue == id }?.spec
                }
                if id == "prismeq.character" { if !(0...2).contains(v) { bad.append("\(p.name) \(id)") }; continue }
                guard let spec else { bad.append("\(p.name): \(id) is not a parameter"); continue }
                if v < spec.minimum || v > spec.maximum { bad.append("\(p.name): \(id) = \(v) outside \(spec.minimum)…\(spec.maximum)") }
            }
        }
        check(bad.isEmpty, "R FACTORY PRESETS: every value is a real parameter in range" + (bad.isEmpty ? "" : " — " + bad.prefix(6).joined(separator: "; ")))
        let types = Set(all.map(\.typeID))
        let expected = Set(KitParamCatalog.byType.keys).subtracting([Chop.typeID]).union(["danger.prismeq", "danger.downshift", "danger.quicksampler"])
        check(!types.contains(Chop.typeID), "R FACTORY PRESETS: retired Karate is not offered")
        check(types == expected, "R FACTORY PRESETS: every stock plug-in without presets of its own has some (missing \(expected.subtracting(types).sorted()))")
        check(Set(all.map(\.id)).count == all.count, "R FACTORY PRESETS: names are unique per plug-in")
        // TIMEBOMB presets fill slots with factory patterns (a misspelt name is −1: out of range above).
        let bombs = StockFactoryPresets.presets(for: Timebomb.typeID)
        check(bombs.allSatisfy { p in (1...Timebomb.slotCount).contains { s in
            (p.values[Timebomb.timeID(s)] ?? 0) > 0 || (p.values[Timebomb.volumeID(s)] ?? 0) > 0 } },
              "R FACTORY PRESETS: every TIMEBOMB preset fills slots with patterns")
        check(types.allSatisfy { t in StockFactoryPresets.presets(for: t).count >= 3 }, "R FACTORY PRESETS: at least three presets each")
        // SUPER SAMPLER: 100 presets in its seven folders, in these counts.
        let ss = StockFactoryPresets.presets(for: SuperSampler.typeID)
        let ssFolders: [(String, Int)] = [("Underwater & Atmospheric", 20), ("Vintage Samplers", 20), ("Warm Digital", 15), ("Lo-Fi & Nostalgia", 15),
                                          ("Drum Destruction", 10), ("Extreme Bitcrushing", 10), ("Experimental & Creative", 10)]
        check(ss.count == 100 && ssFolders.allSatisfy { f in ss.filter { $0.folder == f.0 }.count == f.1 },
              "R FACTORY PRESETS: SUPER SAMPLER has 100 presets in its seven folders (\(ss.count))")

        // PRISM EQ: the named bands come on, the rest stay off; the face's display settings stay.
        if let vocal = all.first(where: { $0.name == "Vocal Clarity" }) {
            var current = PrismPatch(); current.displayRange = 24; current.bands[10].used = true
            let p = StockFactoryPresets.prismState(vocal, current: current)
            check(p.bands.filter(\.used).count == 4 && p.bands[0].shape == .lowCut && p.bands[0].slope == 18
                  && abs(p.bands[2].frequency - 3200) < 1e-9 && p.bands[2].gain == 2 && p.displayRange == 24 && !p.bands[10].used,
                  "R FACTORY PRESETS: a PRISM preset draws its bands and keeps the display")
        } else { check(false, "R FACTORY PRESETS: Vocal Clarity exists") }
        if let duck = all.first(where: { $0.name == "Ducked by Kick" }) {
            let b = StockFactoryPresets.prismState(duck, current: PrismPatch()).bands[0]
            check(b.dynamic && b.externalKey && b.dynamicRange == -8, "R FACTORY PRESETS: a PRISM preset sets the dynamics and KEY EXT")
        }
        // DOWNSHIFT: the values over its defaults.
        if let half = all.first(where: { $0.name == "Sub Doubler" }) {
            let d = StockFactoryPresets.downshiftState(half)
            check(d.gear == 1 && d.loop == 1 && d.mix == 50 && abs(d.bandHigh - 250) < 1e-9 && d.power, "R FACTORY PRESETS: DOWNSHIFT takes the preset over its defaults")
        }
        // Q-Sampler: the sound stays, the knobs move, unnamed knobs reset.
        if let sub = all.first(where: { $0.name == "Sub Bass" }) {
            var cur = QSPatch(); cur.sampleFile = "voice.wav"; cur.start = 0.2; cur.drive = 0.9
            let q = StockFactoryPresets.quickSamplerState(sub, current: cur, specs: qsSpecs)
            check(q.sampleFile == "voice.wav" && q.start == 0.2 && q.coarse == -12 && q.cutoff == 600 && q.filterOn && q.drive == 0,
                  "R FACTORY PRESETS: Q-Sampler keeps its sample and resets the knobs a preset doesn't name")
        }
        // Kit plug-ins: defaults under the preset, extras (samples, curves) kept.
        if let hall = all.first(where: { $0.name == "Concert Hall" }), let params = KitParamCatalog.byType["danger.halo"]?.params {
            let defaults = Dictionary(params.map { ($0.spec.id.rawValue, $0.spec.defaultValue) }, uniquingKeysWith: { a, _ in a })
            var cur = KitState(); cur.values = ["halo.freeze": 1, "halo.mix": 90]; cur.extras.strings["x"] = "kept"
            let s = StockFactoryPresets.kitState(hall, defaults: defaults, current: cur)
            check(s.values["halo.decay"] == 3.2 && s.values["halo.freeze"] == 0 && s.values["halo.mix"] == 25
                  && s.values.count == params.count && s.extras.strings["x"] == "kept",
                  "R FACTORY PRESETS: a kit preset sets every knob (its own or the default) and keeps the plug-in's extras")
        }
        // KARATE SAMPLER: a preset changes how the pads play, never the chops or the sound's set-up.
        if let acapella = all.first(where: { $0.typeID == Chop.typeID && $0.name == "Acapella" }) {
            let defaults = Dictionary(Chop.params.map { ($0.spec.id.rawValue, $0.spec.defaultValue) }, uniquingKeysWith: { a, _ in a })
            var cur = KitState()
            cur.values = [Chop.padID(0, .start): 0.25, Chop.padID(0, .end): 0.5, Chop.padID(3, .pitch): 7,
                          "chop.key": -3, "chop.bpm": 92, "chop.play": 2, "chop.vocals": 40]
            cur.extras.strings["file"] = "song.wav"
            let s = StockFactoryPresets.kitState(acapella, defaults: defaults, current: cur)
            check(s.values[Chop.padID(0, .start)] == 0.25 && s.values[Chop.padID(0, .end)] == 0.5 && s.values[Chop.padID(3, .pitch)] == 7
                  && s.values["chop.key"] == -3 && s.values["chop.bpm"] == 92 && s.extras.strings["file"] == "song.wav"
                  && s.values["chop.drumsOn"] == 0 && s.values["chop.play"] == 0 && s.values["chop.vocals"] == 100,
                  "R FACTORY PRESETS: KARATE SAMPLER presets keep the sound, its chops and pad settings, and reset the rest")
        }
    }
}
