// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - DANGER FLUX: the preset generator and the factory bank
//
// GENERATE builds a whole chain from a CATEGORY's rules: which pedals always play, which may
// join (with a chance), the orders that suit the style, curated ranges for the knobs that
// matter, and the macros. INTENSITY pushes the "how much" knobs (drive, mix, depth, feedback,
// macros) up their curated range; the rest are picked inside theirs. Musical rules run last
// (long delay feedback and a long reverb never stack, total wet stays in reach, a heavy
// resampler keeps its filter). The same CATEGORY, INTENSITY and SEED always give the same
// chain, so a saved song and the factory bank come back exactly.
//
// RANDOMIZE keeps which pedals are on and their order and picks new values for the rest.
// Pure (Foundation only): the Linux checks run it.

enum FluxGenerator {
    /// A knob's curated range; `scales` = INTENSITY pushes it up the range.
    struct Range {
        let lo: Double
        let hi: Double
        let scales: Bool
    }

    struct Recipe {
        /// Pedals that always play.
        let core: [Int]
        /// Pedals that may join, with their chance at INTENSITY 50 % (more intensity, more pedals).
        let optional: [(Int, Double)]
        /// Orders that suit the style (pedals not named follow in the standard order).
        let orders: [[Int]]
        /// Ranges for this style, over the generic ones (ids without the "flux." prefix).
        let ranges: [String: Range]
        /// Macro ranges (WARMTH … CHAOS by id).
        let macros: [String: Range]
    }

    /// The standard order: tone first, then time, then space.
    static let standardOrder = [Flux.saturation, Flux.tape, Flux.resampler, Flux.chorus, Flux.tremolo, Flux.reverse, Flux.delay, Flux.reverb]

    private static func r(_ lo: Double, _ hi: Double, _ scales: Bool = false) -> Range { Range(lo: lo, hi: hi, scales: scales) }
    private static func amount(_ lo: Double, _ hi: Double) -> Range { Range(lo: lo, hi: hi, scales: true) }

    /// Every pedal knob's safe, musical range (what RANDOMIZE and every category start from).
    static let generic: [String: Range] = [
        "sat.drive": amount(2, 16), "sat.type": r(0, 3), "sat.tone": r(-35, 30), "sat.bias": r(0, 40), "sat.mix": amount(60, 100),
        "lofi.rate": r(9000, 26_000), "lofi.bits": r(9, 14), "lofi.filter": r(40, 90), "lofi.char": r(0, 2),
        "lofi.noise": amount(0, 25), "lofi.jitter": amount(0, 20), "lofi.mix": amount(50, 100),
        "tape.drive": amount(0, 9), "tape.speed": r(0, 2), "tape.sat": amount(15, 60), "tape.wow": amount(5, 30),
        "tape.flutter": amount(5, 30), "tape.hiss": amount(0, 20), "tape.dropouts": amount(0, 10), "tape.bump": r(20, 70),
        "tape.mix": amount(70, 100),
        "chorus.rate": r(0.15, 1.4), "chorus.depth": amount(20, 60), "chorus.voices": r(1, 3), "chorus.spread": r(40, 100),
        "chorus.delay": r(6, 16), "chorus.feedback": r(-20, 25), "chorus.tone": r(4000, 12_000), "chorus.mix": amount(20, 50),
        "trem.rate": r(1.5, 8), "trem.depth": amount(20, 60), "trem.wave": r(0, 2), "trem.phase": r(0, 120), "trem.pan": r(0, 60),
        "trem.sync": r(0, 1), "trem.div": r(2, 8), "trem.mix": amount(70, 100),
        "rev.length": r(250, 900), "rev.sync": r(0, 1), "rev.div": r(5, 10), "rev.play": r(0, 1), "rev.xfade": r(20, 60),
        "rev.feedback": amount(0, 35), "rev.texture": r(0, 50), "rev.mix": amount(20, 45),
        "delay.timeL": r(180, 700), "delay.timeR": r(220, 800), "delay.sync": r(1, 1), "delay.divL": r(5, 8), "delay.divR": r(6, 9),
        "delay.feedback": amount(15, 50), "delay.pingpong": r(0, 1), "delay.lowcut": r(80, 300), "delay.highcut": r(3000, 9000),
        "delay.mod": r(0, 30), "delay.width": r(60, 100), "delay.mix": amount(12, 32),
        "verb.mode": r(0, 3), "verb.decay": amount(1, 4), "verb.predelay": r(5, 45), "verb.damping": r(25, 65), "verb.size": r(35, 85),
        "verb.diffusion": r(50, 90), "verb.mod": r(10, 45), "verb.width": r(70, 100), "verb.mix": amount(10, 30),
    ]

    private static let S = Flux.saturation, L = Flux.resampler, T = Flux.tape, C = Flux.chorus
    private static let M = Flux.tremolo, V = Flux.reverse, D = Flux.delay, R = Flux.reverb

    /// One recipe per CATEGORY (same order as `Flux.categories`).
    static let recipes: [Recipe] = [
        // TRAP: dark plate / atmos space, synced eighth echoes, a little grit.
        Recipe(core: [S, D, R], optional: [(T, 0.5), (C, 0.3), (V, 0.25), (L, 0.15)], orders: [[S, T, C, V, D, R], [S, T, L, C, D, V, R]],
               ranges: ["sat.drive": amount(4, 14), "delay.divL": r(5, 6), "delay.divR": r(6, 8), "delay.feedback": amount(20, 45),
                        "delay.highcut": r(3500, 7000), "delay.mix": amount(14, 30), "verb.mode": r(1, 3), "verb.decay": amount(1.5, 4.5),
                        "verb.mix": amount(10, 26), "verb.damping": r(40, 70)],
               macros: ["warmth": amount(0, 30), "space": amount(10, 40)]),
        // R&B: smooth chorus, warm tape, plate.
        Recipe(core: [T, C, R], optional: [(S, 0.5), (D, 0.6), (M, 0.2)], orders: [[S, T, C, M, D, R]],
               ranges: ["chorus.rate": r(0.2, 0.9), "chorus.depth": amount(20, 50), "chorus.mix": amount(20, 40),
                        "verb.mode": r(1, 2), "verb.decay": amount(1.8, 3.5), "verb.mix": amount(15, 30), "delay.divL": r(8, 8),
                        "delay.divR": r(8, 9), "delay.feedback": amount(15, 35), "delay.mix": amount(10, 22), "tape.wow": amount(5, 20)],
               macros: ["warmth": amount(20, 50), "space": amount(15, 40), "movement": amount(5, 25)]),
        // TRAP SOUL: hazy tape, dotted echoes, big washed space.
        Recipe(core: [T, C, D, R], optional: [(L, 0.35), (V, 0.3), (S, 0.3)], orders: [[S, T, L, C, V, D, R], [T, L, C, D, V, R]],
               ranges: ["delay.divL": r(6, 6), "delay.divR": r(8, 9), "delay.feedback": amount(30, 55), "delay.mix": amount(16, 32),
                        "verb.mode": r(2, 3), "verb.decay": amount(2.5, 6), "verb.mix": amount(18, 35), "tape.wow": amount(15, 35),
                        "lofi.rate": r(12_000, 22_000), "lofi.bits": r(10, 14)],
               macros: ["warmth": amount(30, 60), "space": amount(30, 60), "age": amount(10, 30), "movement": amount(10, 30)]),
        // WEST COAST: bright tube grit, wide chorus, bouncing echoes.
        Recipe(core: [S, C, D], optional: [(T, 0.5), (M, 0.3), (R, 0.6)], orders: [[S, T, C, M, D, R]],
               ranges: ["sat.type": r(0, 0), "sat.tone": r(0, 35), "chorus.rate": r(0.3, 1.5), "chorus.depth": amount(30, 60),
                        "delay.divL": r(5, 5), "delay.divR": r(8, 8), "delay.feedback": amount(20, 40), "delay.pingpong": r(0, 1),
                        "verb.mode": r(0, 1), "verb.decay": amount(0.8, 2)],
               macros: ["warmth": amount(20, 40), "movement": amount(15, 40)]),
        // LO-FI: crushed sampler into worn tape.
        Recipe(core: [L, T], optional: [(S, 0.5), (C, 0.3), (R, 0.6), (M, 0.2)], orders: [[S, T, L, C, M, R], [S, L, T, C, M, R]],
               ranges: ["lofi.rate": r(8000, 16_000), "lofi.bits": r(8, 12), "lofi.filter": r(50, 90), "lofi.char": r(1, 2),
                        "lofi.noise": amount(10, 35), "lofi.jitter": amount(5, 25), "tape.wow": amount(20, 50), "tape.flutter": amount(15, 40),
                        "tape.hiss": amount(15, 40), "tape.dropouts": amount(0, 25), "tape.speed": r(0, 1), "verb.mode": r(0, 1),
                        "verb.mix": amount(10, 20)],
               macros: ["age": amount(30, 70), "warmth": amount(20, 50)]),
        // VINTAGE SOUL: tube, tape bump, plate, slap echo.
        Recipe(core: [S, T, R], optional: [(C, 0.25), (M, 0.3), (D, 0.4)], orders: [[S, T, C, M, D, R]],
               ranges: ["sat.type": r(0, 0), "sat.drive": amount(4, 12), "tape.speed": r(1, 1), "tape.bump": r(40, 80),
                        "tape.wow": amount(5, 20), "verb.mode": r(0, 1), "verb.decay": amount(1, 2.5), "delay.sync": r(0, 0),
                        "delay.timeL": r(80, 140), "delay.timeR": r(90, 160), "delay.feedback": amount(5, 20), "delay.mix": amount(10, 25),
                        "trem.rate": r(3, 6), "trem.wave": r(0, 1)],
               macros: ["warmth": amount(30, 60), "age": amount(15, 35)]),
        // HIP-HOP: punchy saturation, tape, a touch of sampler.
        Recipe(core: [S, T], optional: [(L, 0.45), (D, 0.4), (R, 0.5)], orders: [[S, T, L, D, R], [L, S, T, D, R]],
               ranges: ["sat.drive": amount(6, 16), "sat.type": r(0, 1), "lofi.rate": r(18_000, 30_000), "lofi.bits": r(12, 14),
                        "delay.divL": r(9, 9), "delay.divR": r(8, 9), "verb.mode": r(0, 0), "verb.decay": amount(0.6, 1.4)],
               macros: ["warmth": amount(20, 50), "age": amount(10, 40)]),
        // AMBIENT: long modulated space.
        Recipe(core: [C, D, R], optional: [(V, 0.5), (T, 0.4), (M, 0.25)], orders: [[T, C, M, V, D, R], [T, C, D, V, R]],
               ranges: ["verb.mode": r(2, 3), "verb.decay": amount(6, 16), "verb.size": r(70, 100), "verb.mix": amount(30, 55),
                        "verb.mod": r(40, 80), "delay.feedback": amount(45, 75), "delay.mix": amount(25, 40), "delay.pingpong": r(0, 1),
                        "delay.mod": r(20, 50), "chorus.depth": amount(30, 60), "chorus.rate": r(0.1, 0.5), "rev.length": r(600, 1600),
                        "rev.mix": amount(20, 40)],
               macros: ["space": amount(40, 80), "movement": amount(20, 50)]),
        // CINEMATIC: reverse swells into big halls.
        Recipe(core: [V, D, R], optional: [(S, 0.4), (T, 0.3), (C, 0.3)], orders: [[S, T, C, D, V, R], [S, T, C, V, D, R]],
               ranges: ["rev.length": r(800, 2000), "rev.mix": amount(30, 55), "rev.xfade": r(40, 80), "verb.mode": r(2, 3),
                        "verb.decay": amount(4, 12), "verb.mix": amount(30, 50), "delay.divL": r(8, 10), "delay.divR": r(9, 10),
                        "delay.feedback": amount(35, 60)],
               macros: ["space": amount(40, 80), "warmth": amount(10, 40)]),
        // EXPERIMENTAL: anything goes, in any order, with chaos.
        Recipe(core: [L, V, M], optional: [(S, 0.5), (T, 0.5), (C, 0.5), (D, 0.5), (R, 0.5)], orders: [],
               ranges: ["trem.wave": r(2, 4), "trem.rate": r(2, 12), "lofi.rate": r(2000, 10_000), "lofi.bits": r(4, 8),
                        "lofi.filter": r(0, 50), "rev.play": r(0, 1), "rev.feedback": amount(20, 60), "chorus.feedback": r(-70, 70)],
               macros: ["chaos": amount(30, 80), "movement": amount(20, 60), "age": amount(10, 50)]),
        // VOCAL TEXTURES: a doubler, tidy echoes, a plate.
        Recipe(core: [S, C, D, R], optional: [(V, 0.3), (T, 0.3)], orders: [[S, T, C, V, D, R]],
               ranges: ["sat.drive": amount(2, 8), "sat.mix": amount(40, 80), "chorus.voices": r(2, 3), "chorus.depth": amount(15, 35),
                        "chorus.mix": amount(15, 30), "chorus.delay": r(12, 22), "delay.divL": r(6, 6), "delay.divR": r(8, 8),
                        "delay.feedback": amount(15, 35), "delay.mix": amount(10, 22), "delay.highcut": r(3000, 6000),
                        "delay.lowcut": r(200, 400), "verb.mode": r(1, 1), "verb.decay": amount(1.5, 3), "verb.mix": amount(12, 25),
                        "verb.predelay": r(20, 60)],
               macros: ["space": amount(15, 40)]),
        // SYNTH TEXTURES: lush chorus, panning tremolo, wide echoes.
        Recipe(core: [C, D, R], optional: [(M, 0.5), (T, 0.4), (S, 0.4), (V, 0.25)], orders: [[S, T, C, M, D, V, R], [S, T, M, C, D, R]],
               ranges: ["chorus.voices": r(3, 4), "chorus.depth": amount(40, 70), "chorus.mix": amount(40, 60), "trem.pan": r(40, 100),
                        "trem.sync": r(1, 1), "trem.div": r(5, 8), "delay.pingpong": r(1, 1), "verb.mode": r(2, 3)],
               macros: ["movement": amount(20, 60), "space": amount(20, 50)]),
        // DRUM PROCESSING: weight and crunch, a short room; no pitch wobble.
        Recipe(core: [S], optional: [(T, 0.6), (L, 0.4), (R, 0.5), (D, 0.2)], orders: [[S, T, L, D, R]],
               ranges: ["sat.drive": amount(8, 24), "sat.type": r(1, 3), "sat.mix": amount(50, 100), "tape.sat": amount(30, 70),
                        "tape.bump": r(40, 90), "tape.speed": r(1, 2), "tape.wow": r(0, 0), "tape.flutter": r(0, 0), "tape.dropouts": r(0, 0),
                        "lofi.rate": r(16_000, 30_000), "lofi.bits": r(10, 14), "lofi.mix": amount(40, 80), "verb.mode": r(0, 0),
                        "verb.decay": amount(0.3, 1), "verb.size": r(20, 45), "verb.mix": amount(8, 18), "delay.divL": r(2, 2),
                        "delay.divR": r(3, 3), "delay.feedback": amount(5, 20), "delay.mix": amount(6, 14)],
               macros: ["warmth": amount(20, 50)]),
        // MASTER COLOR: gentle glue only.
        Recipe(core: [S, T], optional: [(C, 0.15), (R, 0.1)], orders: [[S, T, C, R]],
               ranges: ["sat.drive": amount(1, 5), "sat.type": r(0, 1), "sat.mix": amount(30, 70), "sat.tone": r(-15, 15),
                        "sat.bias": r(0, 20), "tape.drive": amount(0, 4), "tape.sat": amount(10, 30), "tape.wow": r(0, 6),
                        "tape.flutter": r(0, 6), "tape.hiss": r(0, 5), "tape.dropouts": r(0, 0), "tape.bump": r(20, 50), "tape.speed": r(2, 2),
                        "chorus.depth": amount(5, 15), "chorus.mix": amount(5, 15), "verb.mode": r(0, 0), "verb.mix": amount(3, 8)],
               macros: ["warmth": amount(5, 25), "age": r(0, 10)]),
    ]

    // MARK: Generate

    /// The whole chain a CATEGORY makes at this INTENSITY (0…100) and SEED, as values by id.
    static func generate(category: Int, intensity: Double, seed: Int) -> [String: Double] {
        let cat = min(max(category, 0), recipes.count - 1)
        let recipe = recipes[cat]
        let amt = min(max(intensity / 100, 0), 1)
        var rng = FluxRandom(seed: UInt32(truncatingIfNeeded: seed &* 31 &+ cat &* 7919 &+ 17))
        var out: [String: Double] = [:]
        for p in Flux.params { out[p.spec.id.rawValue] = p.spec.defaultValue }

        // Pedals on: the core, and optional ones by chance (more INTENSITY, more pedals).
        var playing = Set(recipe.core)
        for (pedal, chance) in recipe.optional where Double(rng.unit()) < min(chance * (0.5 + amt), 0.95) { playing.insert(pedal) }
        for p in 0..<Flux.pedalCount { out[Flux.params[Flux.onIndex[p]].spec.id.rawValue] = playing.contains(p) ? 1 : 0 }

        // Every pedal knob from its range (style range over the generic one).
        for (key, generic) in generic.sorted(by: { $0.key < $1.key }) {
            let range = recipe.ranges[key] ?? generic
            out["flux." + key] = pick(range, amt, &rng, spec: spec("flux." + key))
        }
        for name in ["warmth", "movement", "age", "space", "chaos"] {
            out["flux." + name] = recipe.macros[name].map { pick($0, amt, &rng, spec: spec("flux." + name)) } ?? 0
        }

        // Order: one of the style's, the rest in the standard order (EXPERIMENTAL shuffles).
        var order: [Int]
        if recipe.orders.isEmpty {
            order = standardOrder
            for i in stride(from: order.count - 1, to: 0, by: -1) {
                let j = Int(rng.unit() * Float(i + 1)) % (i + 1)
                order.swapAt(i, j)
            }
        } else {
            let first = recipe.orders[Int(rng.unit() * Float(recipe.orders.count)) % recipe.orders.count]
            order = first + standardOrder.filter { !first.contains($0) }
        }
        for (s, p) in order.enumerated() { out["flux.slot\(s + 1)"] = Double(p) }

        musicalRules(&out, experimental: cat == 9)
        out["flux.gencat"] = Double(cat)
        out["flux.intensity"] = amt * 100
        out["flux.seed"] = Double(min(max(seed, 0), 99_999))
        out["flux.preset"] = 0
        return out
    }

    /// RANDOMIZE: new values for the pedals' knobs and the macros, keeping which pedals are on
    /// and their order (and input, output, Dry/Wet).
    static func randomize(_ current: [String: Double], category: Int, intensity: Double, seed: Int) -> [String: Double] {
        var out = generate(category: category, intensity: intensity, seed: seed)
        var keep = ["flux.input", "flux.output", "flux.mix", "flux.bypass"]
        keep += (0..<Flux.pedalCount).map { Flux.params[Flux.onIndex[$0]].spec.id.rawValue }
        keep += (1...Flux.pedalCount).map { "flux.slot\($0)" }
        for k in keep { if let v = current[k] { out[k] = v } }
        return out
    }

    /// The rules that keep a generated chain musical.
    static func musicalRules(_ v: inout [String: Double], experimental: Bool) {
        func on(_ key: String) -> Bool { (v["flux.\(key).on"] ?? 0) >= 0.5 }
        // Long delay feedback and a long reverb never stack.
        if on("delay") && on("verb"), (v["flux.delay.feedback"] ?? 0) > 60, (v["flux.verb.decay"] ?? 0) > 8 {
            v["flux.delay.feedback"] = 50
        }
        // The two space pedals together stay under 80 % wet.
        if on("delay") && on("verb") {
            let d = v["flux.delay.mix"] ?? 0, r = v["flux.verb.mix"] ?? 0
            if d + r > 80 { v["flux.verb.mix"] = max(5, 80 - d) }
        }
        // A heavy resampler keeps its filter on, unless the style is EXPERIMENTAL.
        if !experimental, (v["flux.lofi.rate"] ?? 48_000) < 6000 { v["flux.lofi.filter"] = max(v["flux.lofi.filter"] ?? 0, 40) }
        // Strong chorus feedback with deep modulation turns into a siren: tame the depth.
        if abs(v["flux.chorus.feedback"] ?? 0) > 50 { v["flux.chorus.depth"] = min(v["flux.chorus.depth"] ?? 0, 50) }
        // Heavy drive comes back near the input level.
        let drive = v["flux.sat.drive"] ?? 0
        v["flux.sat.output"] = drive > 6 ? max(-9, -(drive - 6) * 0.2) : 0
        // Feedback into REVERSE stays under the runaway point with a long grain.
        if (v["flux.rev.length"] ?? 0) > 1200 { v["flux.rev.feedback"] = min(v["flux.rev.feedback"] ?? 0, 40) }
    }

    private static func spec(_ id: String) -> ParameterSpec? { Flux.ix.lookup(id).map { Flux.params[$0].spec } }

    /// A value in `range`: amounts ride INTENSITY, the rest are picked; whole numbers for switches.
    private static func pick(_ range: Range, _ amt: Double, _ rng: inout FluxRandom, spec: ParameterSpec?) -> Double {
        let u = Double(rng.unit())
        let t = range.scales ? min(max(0.15 + 0.7 * amt + 0.3 * (u - 0.5), 0), 1) : u
        var v = range.lo + (range.hi - range.lo) * t
        if let spec {
            if spec.isSwitch || spec.unit == .steps { v = (range.lo + (range.hi - range.lo + 1) * u).rounded(.down) }
            v = spec.clamped(min(v, range.hi))
        }
        return v
    }

    // MARK: Factory bank

    struct Factory {
        let name: String
        let category: Int
        let seed: Int
        let intensity: Double
    }

    /// Three named chains per category, each a fixed SEED and INTENSITY.
    static let factory: [Factory] = {
        let names: [[String]] = [
            ["Night Bells", "808 Haze", "Plugg Glow"],
            ["Velvet Keys", "Silk Vox", "Late Night"],
            ["Slow Burn", "Midnight Tape", "Soul Drip"],
            ["Sunset Lead", "Lowrider Wobble", "Palm Echo"],
            ["Dusty Keys", "Cassette Nap", "Rainy Sampler"],
            ["Warm Wax", "Spring Session", "Golden Plate"],
            ["Crate Dust", "Basement Echo", "Boom Grit"],
            ["Glass Horizon", "Slow Bloom", "Floating Pad"],
            ["Trailer Swell", "Distant Choir", "Rewind Rise"],
            ["Broken Clock", "Glitch Garden", "Wrong Way"],
            ["Doubler Air", "Phone Ghost", "Reverse Halo"],
            ["Wide Pad", "Pulse Shimmer", "Analog Drift"],
            ["Drum Crush", "Room Smack", "Bit Hats"],
            ["Warm Master", "Vintage Print", "Gentle Glue"],
        ]
        var out: [Factory] = []
        for (c, list) in names.enumerated() {
            for (k, name) in list.enumerated() {
                out.append(Factory(name: name, category: c, seed: 101 + c * 37 + k * 11, intensity: [35, 55, 75][k]))
            }
        }
        return out
    }()

    /// A factory chain's values (PRESET set to its number, from 1).
    static func factoryValues(_ index: Int) -> [String: Double] {
        let f = factory[index]
        var v = generate(category: f.category, intensity: f.intensity, seed: f.seed)
        v["flux.preset"] = Double(index + 1)
        return v
    }

    /// The defaults as values (RESET), keeping the generator's CATEGORY and INTENSITY.
    static func initValues(keeping current: [String: Double]) -> [String: Double] {
        var out: [String: Double] = [:]
        for p in Flux.params { out[p.spec.id.rawValue] = p.spec.defaultValue }
        for k in ["flux.gencat", "flux.intensity"] { if let v = current[k] { out[k] = v } }
        return out
    }
}
