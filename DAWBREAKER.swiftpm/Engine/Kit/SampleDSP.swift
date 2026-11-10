// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - GRAIN and VAULT: the sample instruments (DSP)

/// Decoded audio the audio thread plays (decoded at the engine's rate on the main side).
/// `owner` keeps whatever owns the memory (a ClipBuffer) alive as long as this is.
final class KitSampleData {
    let left: UnsafePointer<Float>
    let right: UnsafePointer<Float>
    let frames: Int
    let owner: AnyObject?
    let name: String

    init(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, owner: AnyObject?, name: String) {
        self.left = left
        self.right = right
        self.frames = frames
        self.owner = owner
        self.name = name
    }

    /// Owns its own copy (tests, generated sounds).
    convenience init(left: [Float], right: [Float], name: String) {
        let n = min(left.count, right.count)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: max(n, 1)), r = UnsafeMutablePointer<Float>.allocate(capacity: max(n, 1))
        for i in 0..<n { l[i] = left[i]; r[i] = right[i] }
        self.init(left: l, right: r, frames: n, owner: KitOwnedPointers(l, r), name: name)
    }

    /// Cubic read at a fractional frame (0 outside).
    @inline(__always) func read(_ pos: Double) -> (Float, Float) {
        let i = Int(floor(pos))
        guard i >= 1 && i < frames - 2 else {
            guard i >= 0 && i < frames else { return (0, 0) }
            return (left[i], right[i])
        }
        let f = Float(pos - Double(i))
        @inline(__always) func h(_ p: UnsafePointer<Float>) -> Float {
            let xm1 = p[i - 1], x0 = p[i], x1 = p[i + 1], x2 = p[i + 2]
            let c1 = 0.5 * (x1 - xm1), c2 = xm1 - 2.5 * x0 + 2 * x1 - 0.5 * x2, c3 = 0.5 * (x2 - xm1) + 1.5 * (x0 - x1)
            return ((c3 * f + c2) * f + c1) * f + x0
        }
        return (h(left), h(right))
    }
}

final class KitOwnedPointers {
    let l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>
    init(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>) { self.l = l; self.r = r }
    deinit { l.deallocate(); r.deallocate() }
}

/// GRAIN's sound, handed over as one object.
final class GrainSource {
    let sample: KitSampleData?
    /// The face's picture of the sound (|peak| per bin, main thread only).
    let overview: [Float]
    init(_ s: KitSampleData?, overview: [Float] = []) { sample = s; self.overview = overview }

    /// |peak| of each of `bins` equal stretches (the face's waveform).
    static func overview(_ s: KitSampleData, bins: Int = 320) -> [Float] {
        guard s.frames > 0, bins > 0 else { return [] }
        var out = [Float](repeating: 0, count: bins)
        for b in 0..<bins {
            let a = b * s.frames / bins, e = max(a + 1, (b + 1) * s.frames / bins)
            var m: Float = 0
            var i = a
            while i < min(e, s.frames) { m = max(m, abs(s.left[i]), abs(s.right[i])); i += 1 }
            out[b] = m
        }
        return out
    }
}

// MARK: GRAIN

enum Grain {
    static let modes = ["CLASSIC", "GRANULAR", "WARP"]
    static let maxGrains = 16
    static let params: [KitParam] = KitCommon.params("grain", voices: 8, maxVoices: 16) + [
        .steps("grain.mode", "MODE", modes, 1),
        .count("grain.root", "ROOT KEY", 24, 96, NoteName.sampleRoot, auto: false),
        .knob("grain.start", "START", 0, 100, 0, .percent),
        .knob("grain.end", "END", 0, 100, 100, .percent),
        .toggle("grain.loop", "LOOP", on: true),
        .knob("grain.position", "POSITION", 0, 100, 30, .percent),
        .knob("grain.scan", "SCAN", -200, 200, 10, .percent),
        .knob("grain.size", "GRAIN SIZE", 10, 500, 90, .milliseconds, log: true),
        .knob("grain.density", "DENSITY", 2, 120, 24, log: true),
        .knob("grain.pitchScatter", "PITCH SCATTER", 0, 12, 0.1),
        .knob("grain.posScatter", "POS SCATTER", 0, 100, 8, .percent),
        .knob("grain.spread", "STEREO SPREAD", 0, 100, 60, .percent),
        .knob("grain.reverse", "REVERSE", 0, 100, 0, .percent),
        .toggle("grain.keys", "KEYS SET PITCH", on: true),
        .knob("grain.cutoff", "CUTOFF", 30, 18000, 14000, .hertz, log: true),
        .knob("grain.reso", "RESONANCE", 0, 100, 10, .percent),
        .knob("grain.aA", "ATTACK", 0.001, 10, 0.05, log: true),
        .knob("grain.aD", "DECAY", 0.005, 10, 1, log: true),
        .knob("grain.aS", "SUSTAIN", 0, 100, 90, .percent),
        .knob("grain.aR", "RELEASE", 0.005, 10, 0.6, log: true),
        .knob("grain.velocity", "VELOCITY", 0, 100, 50, .percent)
    ]
    static let ix = KitIndex(params)
    static let common = KitCommon(ix, prefix: "grain")
    static let mode = ix["grain.mode"], root = ix["grain.root"], start = ix["grain.start"], end = ix["grain.end"], loop = ix["grain.loop"]
    static let position = ix["grain.position"], scan = ix["grain.scan"], size = ix["grain.size"], density = ix["grain.density"]
    static let pitchScatter = ix["grain.pitchScatter"], posScatter = ix["grain.posScatter"], spread = ix["grain.spread"]
    static let reverse = ix["grain.reverse"], keys = ix["grain.keys"], cutoff = ix["grain.cutoff"], reso = ix["grain.reso"]
    static let aA = ix["grain.aA"], aD = ix["grain.aD"], aS = ix["grain.aS"], aR = ix["grain.aR"], velocity = ix["grain.velocity"]
}

struct GrainVoice: KitVoice {
    var aEnv = KitADSR()
    var filterL = KitSVF(), filterR = KitSVF()
    var glide = KitGlide()
    var vel: Float = 1
    var note = 60
    /// CLASSIC: the play head (frames). GRANULAR / WARP: where the cloud reads.
    var head: Double = 0
    var clock: Float = 0
    var noise = KitNoise()
    /// The grains (fixed memory, no arrays on the audio thread).
    let grains = GrainSlots()
    var sample: KitSampleData?
    var done = false

    init() {}
    var active: Bool { aEnv.active }

    mutating func envs(_ c: KitSynthContext, _ v: KitValues) {
        aEnv.set(attack: v[Grain.aA], decay: v[Grain.aD], sustain: v[Grain.aS] / 100, release: v[Grain.aR], sampleRate: Double(c.sampleRate))
    }

    mutating func start(note n: Int, velocity: Float, legato: Bool, _ c: KitSynthContext, _ v: KitValues) {
        note = n
        glide.start(n, legato: legato, glide: c.glide, sampleRate: c.sampleRate, always: c.glide > 0 && aEnv.active)
        envs(c, v)
        if !legato {
            vel = kitVelocity(velocity, v.f(Grain.velocity) / 100)
            aEnv.start()
            filterL.reset(); filterR.reset()
            grains.clear()
            done = false
            clock = 1
            let frames = Double(sample?.frames ?? 0)
            head = v.int(Grain.mode) == 0 ? frames * v[Grain.start] / 100 : frames * v[Grain.position] / 100
        }
    }

    mutating func release(_ c: KitSynthContext, _ v: KitValues) { envs(c, v); aEnv.gate(false) }
    mutating func kill() { aEnv.kill() }

    mutating func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int,
                         _ c: KitSynthContext, _ v: KitValues) {
        guard let s = sample, s.frames > 4 else {
            for _ in from..<to { _ = aEnv.next() }
            return
        }
        let sr = c.sampleRate
        let frames = Double(s.frames)
        let mode = v.int(Grain.mode)
        let rootN = Float(v.int(Grain.root))
        let a = frames * v[Grain.start] / 100, b = max(a + 64, frames * v[Grain.end] / 100)
        let loop = v.on(Grain.loop)
        let keys = v.on(Grain.keys)
        let size = v.f(Grain.size) * 0.001 * sr
        let density = v.f(Grain.density)
        let pScat = v.f(Grain.pitchScatter), posScat = v.f(Grain.posScatter) / 100
        let spread = v.f(Grain.spread) / 100, rev = v.f(Grain.reverse) / 100
        let scan = v[Grain.scan] / 100
        let cut = v.f(Grain.cutoff), res = v.f(Grain.reso) / 100 * 0.9
        filterL.set(cutoff: cut, resonance: res, sampleRate: sr)
        filterR.set(cutoff: cut, resonance: res, sampleRate: sr)
        let g0 = grains.p
        let sub = 16
        let norm: Float = mode == 2 ? 0.7 : 1 / max(1, sqrtf(density * size / sr))
        let rateHz = mode == 2 ? max(4, 2.2 / max(size / sr, 0.005)) : density
        var i = from
        while i < to {
            let n = min(sub, to - i)
            // Pitch for this stretch.
            var gl: Float = 0
            for _ in 0..<n { gl = glide.next() }
            let note = gl + c.bend
            let ratio = Double(keys ? powf(2, (note - rootN) / 12) : powf(2, c.bend / 12))
            for k in 0..<n {
                let ae = aEnv.next()
                var outL: Float = 0, outR: Float = 0
                if mode == 0 {
                    if !done {
                        let (x, y) = s.read(head)
                        outL = x; outR = y
                        head += ratio
                        if head >= b {
                            if loop { head = a + (head - b) } else { done = true }
                        }
                    }
                } else {
                    // The cloud's centre moves through the sound at SCAN (WARP: 100 % = as recorded).
                    head += scan
                    if head >= b { head = a + (head - b) }
                    if head < a { head = b - (a - head) }
                    clock += rateHz / sr
                    if clock >= 1 {
                        clock -= 1
                        var slot = 0
                        for q in 1..<Grain.maxGrains where g0[q].progress > g0[slot].progress { slot = q }
                        let len = max(32, size * (mode == 2 ? 1 : (0.75 + noise.unit() * 0.5)))
                        let scatter = Double((noise.unit() * 2 - 1) * posScat) * (b - a) * 0.5
                        let semis = (noise.unit() * 2 - 1) * pScat
                        var gr = ratio * Double(powf(2, semis / 12))
                        if noise.unit() < rev { gr = -gr }
                        let (pl, pr) = KitMath.pan((noise.unit() * 2 - 1) * spread)
                        g0[slot].start(pos: min(max(head + scatter, 0), frames - 4), rate: gr, length: len,
                                       gainL: pl * 1.41 * norm, gainR: pr * 1.41 * norm)
                    }
                    for q in 0..<Grain.maxGrains where g0[q].age < g0[q].len {
                        // Hann window by rotation (one cos per grain, not per sample).
                        let w = 0.5 - 0.5 * g0[q].c
                        let (x, y) = s.read(g0[q].pos)
                        outL += x * w * g0[q].gainL
                        outR += y * w * g0[q].gainR
                        g0[q].step()
                        if g0[q].pos < 0 || g0[q].pos >= frames - 3 { g0[q].age = g0[q].len }
                    }
                }
                let g = ae * vel * 0.8
                l[i + k] += filterL.processFast(outL, .lowpass) * g
                r[i + k] += filterR.processFast(outR, .lowpass) * g
            }
            filterL.settle(); filterR.settle()
            i += n
        }
    }
}

/// One grain: where it reads, how fast, its age and its window (a rotating phasor).
struct GrainState {
    var pos: Double = 0, rate: Double = 1
    var age: Float = 1, len: Float = 0
    var gainL: Float = 0, gainR: Float = 0
    var c: Float = 1, s: Float = 0, cd: Float = 1, sd: Float = 0
    /// How far through its life (finished or unused grains are past 1: free to reuse).
    var progress: Float { age / max(len, 1) }
    mutating func start(pos p: Double, rate r: Double, length: Float, gainL l: Float, gainR g: Float) {
        pos = p; rate = r; age = 0; len = length; gainL = l; gainR = g
        let w = 2 * Float.pi / length
        c = 1; s = 0; cd = cosf(w); sd = sinf(w)
    }
    @inline(__always) mutating func step() {
        pos += rate
        age += 1
        let nc = c * cd - s * sd
        s = s * cd + c * sd
        c = nc
    }
}

/// A voice's grains in fixed memory.
final class GrainSlots {
    let p: UnsafeMutablePointer<GrainState>
    init() { p = .allocate(capacity: Grain.maxGrains); p.initialize(repeating: GrainState(), count: Grain.maxGrains) }
    deinit { p.deallocate() }
    func clear() { for k in 0..<Grain.maxGrains { p[k].age = 1; p[k].len = 0 } }
}

final class GrainSynth: KitPolySynth<GrainVoice> {
    private(set) var source: KitSampleData?
    init() { super.init(maxVoices: 16, common: Grain.common) }

    override func take(_ object: AnyObject) {
        guard let g = object as? GrainSource else { return }
        source = g.sample
        for i in voices.indices { voices[i].kill(); voices[i].sample = g.sample }
        alloc.clear()
    }

    override func meter(_ out: UnsafeMutablePointer<Float>) {
        super.meter(out)
        // Where the newest voice reads, and its grains (fractions of the sound).
        let frames = Float(max(source?.frames ?? 1, 1))
        var newest = -1
        for i in voices.indices where voices[i].active { newest = i }
        out[2] = newest >= 0 ? Float(voices[newest].head) / frames : -1
        for k in 0..<Grain.maxGrains {
            let g = newest >= 0 ? voices[newest].grains.p[k] : GrainState()
            out[3 + k] = newest >= 0 && g.age < g.len ? Float(g.pos) / frames : -1
        }
    }
}

// MARK: VAULT

/// One mapped sound.
struct VaultZone: Codable, Equatable {
    var file: String
    var name: String
    var root: Int
    var low: Int
    var high: Int
    var lowVel: Int = 1
    var highVel: Int = 127
    var tune: Double = 0            // cents
    var gain: Double = 0            // dB
    var pan: Double = 0
    var loop = false
    var oneShot = false
}

/// The map as the audio thread plays it: zones with their decoded sounds.
final class VaultMap {
    let zones: [VaultZone]
    let samples: [KitSampleData?]
    init(zones: [VaultZone], samples: [KitSampleData?]) {
        self.zones = zones
        self.samples = samples
    }

    /// Main thread: zones for files dropped in. A note name in the file name (C3, F#2, Bb1)
    /// sets the root; the rest go one key each from C3 up (drum hits). Rooted zones split the
    /// keyboard halfway between neighbours.
    static func autoMap(_ files: [(file: String, name: String)], startingAt: Int = NoteName.sampleRoot) -> [VaultZone] {
        var rooted: [VaultZone] = [], loose: [VaultZone] = []
        for f in files {
            if let n = noteNumber(in: f.name) {
                rooted.append(VaultZone(file: f.file, name: f.name, root: n, low: n, high: n))
            } else {
                loose.append(VaultZone(file: f.file, name: f.name, root: 0, low: 0, high: 0))
            }
        }
        rooted.sort { $0.root < $1.root }
        for i in rooted.indices {
            rooted[i].low = i == 0 ? 0 : (rooted[i - 1].root + rooted[i].root) / 2 + 1
            rooted[i].high = i == rooted.count - 1 ? 127 : (rooted[i].root + rooted[i + 1].root) / 2
        }
        var key = startingAt
        for i in loose.indices {
            loose[i].root = key; loose[i].low = key; loose[i].high = key
            loose[i].oneShot = true
            key = min(127, key + 1)
        }
        return rooted + loose
    }

    /// "Piano C3", "bass_F#2", "Pad Bb1 soft" → MIDI note, named as the piano roll names keys (C3 = 48).
    static func noteNumber(in name: String) -> Int? {
        let chars = Array(name.uppercased())
        let letters: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        var i = 0
        while i < chars.count {
            if let base = letters[chars[i]], i == 0 || !chars[i - 1].isLetter {
                var j = i + 1
                var semis = base
                if j < chars.count && (chars[j] == "#" || chars[j] == "S") && j + 1 < chars.count && (chars[j + 1].isNumber || chars[j + 1] == "-") { semis += 1; j += 1 }
                else if j < chars.count && chars[j] == "B" && j + 1 < chars.count && (chars[j + 1].isNumber || chars[j + 1] == "-") { semis -= 1; j += 1 }
                var neg = false
                if j < chars.count && chars[j] == "-" { neg = true; j += 1 }
                if j < chars.count, let d = chars[j].wholeNumberValue, j + 1 >= chars.count || !chars[j + 1].isNumber {
                    let octave = neg ? -d : d
                    let n = (octave + 1) * 12 + semis
                    if (0...127).contains(n) { return n }
                }
            }
            i += 1
        }
        return nil
    }
}

enum Vault {
    static let modes = ["LOW", "BAND", "HIGH"]
    static let params: [KitParam] = KitCommon.params("vault", voices: 24, maxVoices: 48) + [
        .knob("vault.tune", "TUNE", -24, 24, 0),
        .knob("vault.velocity", "VELOCITY", 0, 100, 70, .percent),
        .steps("vault.mode", "FILTER", modes, 0),
        .knob("vault.cutoff", "CUTOFF", 30, 20000, 20000, .hertz, log: true),
        .knob("vault.reso", "RESONANCE", 0, 100, 0, .percent),
        .knob("vault.fEnv", "FILTER ENV", -100, 100, 0, .percent),
        .knob("vault.velCut", "VEL › CUTOFF", 0, 100, 0, .percent),
        .knob("vault.aA", "ATTACK", 0.0005, 10, 0.001, log: true),
        .knob("vault.aD", "DECAY", 0.005, 20, 2, log: true),
        .knob("vault.aS", "SUSTAIN", 0, 100, 100, .percent),
        .knob("vault.aR", "RELEASE", 0.005, 10, 0.25, log: true),
        .knob("vault.fA", "F ATTACK", 0.0005, 10, 0.001, log: true),
        .knob("vault.fD", "F DECAY", 0.005, 10, 0.5, log: true),
        .count("vault.selected", "ZONE", 1, 512, 1, auto: false)
    ]
    static let ix = KitIndex(params)
    static let common = KitCommon(ix, prefix: "vault")
    static let tune = ix["vault.tune"], velocity = ix["vault.velocity"], mode = ix["vault.mode"], cutoff = ix["vault.cutoff"]
    static let reso = ix["vault.reso"], fEnv = ix["vault.fEnv"], velCut = ix["vault.velCut"]
    static let aA = ix["vault.aA"], aD = ix["vault.aD"], aS = ix["vault.aS"], aR = ix["vault.aR"], fA = ix["vault.fA"], fD = ix["vault.fD"]
}

/// One zone playing inside a voice.
struct VaultPlayer {
    var zone = -1
    var pos: Double = 0
    var rate: Double = 1
    var gainL: Float = 0, gainR: Float = 0
}

struct VaultVoice: KitVoice {
    var players = [VaultPlayer](repeating: VaultPlayer(), count: 2)
    var aEnv = KitADSR(), fEnv = KitADSR()
    var fl = KitSVF(), fr = KitSVF()
    var glide = KitGlide()
    var vel: Float = 1
    var note = 60
    var oneShot = false
    var map: VaultMap?

    init() {}
    var active: Bool { aEnv.active }

    mutating func envs(_ c: KitSynthContext, _ v: KitValues) {
        let sr = Double(c.sampleRate)
        aEnv.set(attack: v[Vault.aA], decay: v[Vault.aD], sustain: v[Vault.aS] / 100, release: v[Vault.aR], sampleRate: sr)
        fEnv.set(attack: v[Vault.fA], decay: v[Vault.fD], sustain: 0, release: v[Vault.aR], sampleRate: sr)
    }

    mutating func start(note n: Int, velocity: Float, legato: Bool, _ c: KitSynthContext, _ v: KitValues) {
        note = n
        glide.start(n, legato: legato, glide: c.glide, sampleRate: c.sampleRate, always: c.glide > 0 && aEnv.active)
        envs(c, v)
        guard !legato else { return }
        vel = velocity
        let velocityInt = Int(velocity * 127)
        players[0].zone = -1; players[1].zone = -1
        oneShot = false
        if let map {
            var slot = 0
            for (z, zone) in map.zones.enumerated() where slot < 2 {
                guard n >= zone.low, n <= zone.high, velocityInt >= zone.lowVel, velocityInt <= zone.highVel, map.samples[z] != nil else { continue }
                let g = KitMath.dbGain(Float(zone.gain)) * kitVelocity(velocity, v.f(Vault.velocity) / 100)
                let (pl, pr) = KitMath.pan(Float(zone.pan))
                players[slot] = VaultPlayer(zone: z, pos: 0, rate: 1, gainL: g * pl * 1.41, gainR: g * pr * 1.41)
                if zone.oneShot { oneShot = true }
                slot += 1
            }
        }
        aEnv.start(); fEnv.start()
        fl.reset(); fr.reset()
    }

    mutating func release(_ c: KitSynthContext, _ v: KitValues) {
        guard !oneShot else { return }
        envs(c, v); aEnv.gate(false); fEnv.gate(false)
    }
    mutating func kill() { aEnv.kill(); fEnv.kill(); players[0].zone = -1; players[1].zone = -1 }

    mutating func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int,
                         _ c: KitSynthContext, _ v: KitValues) {
        guard let map, players[0].zone >= 0 || players[1].zone >= 0 else {
            for _ in from..<to { _ = aEnv.next() }
            if aEnv.active && (players[0].zone < 0 && players[1].zone < 0) { aEnv.kill() }
            return
        }
        let sr = c.sampleRate
        let mode: KitSVF.Mode = KitSVF.mode(min(v.int(Vault.mode), 2))
        let cut = v.f(Vault.cutoff), res = v.f(Vault.reso) / 100 * 0.95, fAmt = v.f(Vault.fEnv) / 100
        let velCut = v.f(Vault.velCut) / 100
        let filterOn = cut < 19_900 || fAmt != 0 || mode != .lowpass
        let tune = v.f(Vault.tune)
        for i in from..<to {
            let ae = aEnv.next(), fe = fEnv.next()
            let n = glide.next() + c.bend + tune
            var outL: Float = 0, outR: Float = 0
            for p in 0..<2 where players[p].zone >= 0 {
                let z = players[p].zone
                guard let s = map.samples[z] else { players[p].zone = -1; continue }
                let zone = map.zones[z]
                let ratio = Double(powf(2, (n - Float(zone.root) + Float(zone.tune) / 100) / 12))
                let (x, y) = s.read(players[p].pos)
                outL += x * players[p].gainL
                outR += y * players[p].gainR
                players[p].pos += ratio
                if players[p].pos >= Double(s.frames - 3) {
                    if zone.loop && !zone.oneShot { players[p].pos = 0 } else { players[p].zone = -1 }
                }
            }
            if filterOn {
                if i & 7 == 0 || i == from {
                    let c2 = cut * powf(2, fAmt * fe * 6 - velCut * (1 - vel) * 4)
                    fl.set(cutoff: c2, resonance: res, sampleRate: sr); fr.set(cutoff: c2, resonance: res, sampleRate: sr)
                }
                outL = fl.process(outL, mode); outR = fr.process(outR, mode)
            }
            l[i] += outL * ae
            r[i] += outR * ae
        }
        if players[0].zone < 0 && players[1].zone < 0 { aEnv.kill() }
    }
}

final class VaultSynth: KitPolySynth<VaultVoice> {
    private(set) var map: VaultMap?
    init() { super.init(maxVoices: 48, common: Vault.common) }

    override func take(_ object: AnyObject) {
        guard let m = object as? VaultMap else { return }
        map = m
        for i in voices.indices { voices[i].kill(); voices[i].map = m }
        alloc.clear()
    }
}
