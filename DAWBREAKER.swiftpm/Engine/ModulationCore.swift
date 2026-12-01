// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Modulation maths (audio thread, block rate)
//
// The sources and the route law, free of the graph so tools/modulation can run them. Every
// source gives 0…1. Values move once per block (a few ms) and through a one-pole smoother, so
// nothing a modulator moves ever steps audibly; plug-ins and AUv3s get one parameter value per
// block, the rate they are built for. No allocation, no locks: state is a plain struct the plan
// keeps in preallocated memory.

/// What a block tells the sources: its length, the song clock, and what the notes did.
struct ModBlock {
    var frames: Int
    var sampleRate: Double
    /// The song position at the block's first frame (quarter notes) and the tempo.
    var beat: Double
    var tempo: Double
    var playing: Bool
    /// Notes this block: how many started (and the last one's pitch and velocity, 0…127), how
    /// many ended, the latest pressure 0…127 (−1 = none came).
    var noteOns = 0
    var lastPitch = 60
    var lastVelocity = 100
    var noteOffs = 0
    var pressure = -1
    /// FOLLOWER: the block's peak level of the track's own sound, 0…1+ (SIDECHAIN: its key's,
    /// set by the plan for that source alone).
    var level: Double = 0

    var seconds: Double { Double(frames) / max(sampleRate, 1) }
    var beats: Double { seconds * tempo / 60 }
}

/// The settings a source runs on, copied out of `ModSource` when the plan is built.
struct ModSourceSettings {
    var kind: ModSourceKind
    var sync: Bool
    var syncBeats: Double
    var rateHz: Double
    var phase: Double
    var wave: ModWave
    var smoothRandom: Bool
    var steps: [Double]
    var stepCount: Int
    var glide: Double
    var points: [ModShapePoint]
    var loops: Bool
    var attack: Double, decay: Double, sustain: Double, release: Double
    var macroValue: Double
    var smoothing: Double
    var seed: UInt64

    init(_ s: ModSource) {
        kind = s.kind; sync = s.sync; syncBeats = max(1.0 / 64, s.syncBeats); rateHz = min(max(s.rateHz, 0.01), 50)
        phase = s.phase; wave = s.wave; smoothRandom = s.smoothRandom
        steps = Array((s.steps + Array(repeating: 0, count: 16)).prefix(16)).map { min(max($0, 0), 1) }
        stepCount = min(max(s.stepCount, 1), 16); glide = min(max(s.glide, 0), 1)
        var pts = s.points.filter { $0.time.isFinite && $0.level.isFinite }.sorted { $0.time < $1.time }
        if pts.isEmpty { pts = [ModShapePoint(time: 0, level: 0), ModShapePoint(time: 1, level: 0)] }
        points = pts.map { ModShapePoint(time: min(max($0.time, 0), 1), level: min(max($0.level, 0), 1)) }
        loops = s.loops
        attack = max(0.0005, s.attack); decay = max(0.0005, s.decay); sustain = min(max(s.sustain, 0), 1); release = max(0.0005, s.release)
        macroValue = min(max(s.macroValue, 0), 1); smoothing = max(0, s.smoothing)
        // A fixed seed from the source's id: RANDOM plays the same on every run of the song.
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.id.uuidString.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        seed = h | 1
    }
}

/// A source's running state.
struct ModSourceState {
    /// Free-running phase, 0…1 (timed sources), and time since the last note began (seconds).
    var phase: Double = 0
    var sinceNote: Double = 1e9
    var notesDown = 0
    /// ENVELOPE: level and stage (0 off, 1 attack, 2 decay/sustain, 3 release).
    var env: Double = 0
    var stage = 0
    /// RANDOM: the value held, the one gliding to, and which step of the clock made them.
    var held: Double = 0.5
    var next: Double = 0.5
    var lastIndex = Int.min
    var rng: UInt64 = 1
    /// Last raw value (VELOCITY, PITCH, PRESSURE hold theirs), and the smoothed output.
    var raw: Double = 0
    var out: Double = 0
    var started = false
}

enum ModCore {
    /// The LFO's wave at `phase` (0…1), 0…1.
    static func wave(_ w: ModWave, _ phase: Double) -> Double {
        let p = phase - floor(phase)
        switch w {
        case .sine: return 0.5 - 0.5 * cos(2 * Double.pi * p)          // starts at 0, peaks halfway
        case .triangle: return p < 0.5 ? 2 * p : 2 - 2 * p
        case .sawUp: return p
        case .sawDown: return 1 - p
        case .square: return p < 0.5 ? 1 : 0
        }
    }

    /// A SHAPE's level at `t` (0…1): straight lines between its points, held past the ends.
    static func shape(_ pts: [ModShapePoint], _ t: Double) -> Double {
        guard let first = pts.first else { return 0 }
        if t <= first.time { return first.level }
        for i in 1..<max(pts.count, 1) where i < pts.count {
            let a = pts[i - 1], b = pts[i]
            if t <= b.time {
                let span = b.time - a.time
                return span <= 0 ? b.level : a.level + (b.level - a.level) * (t - a.time) / span
            }
        }
        return pts[pts.count - 1].level
    }

    /// The step value at a fractional step position, with glide (0 = hard steps).
    static func steps(_ values: [Double], count: Int, glide: Double, at position: Double) -> Double {
        let n = max(1, min(count, values.count))
        let p = position - floor(position / Double(n)) * Double(n)
        let i = Int(p) % n
        let frac = p - floor(p)
        let a = values[i], b = values[(i + 1) % n]
        guard glide > 0, frac > 1 - glide else { return a }
        let t = (frac - (1 - glide)) / glide
        return a + (b - a) * t
    }

    @inline(__always) static func random01(_ state: inout UInt64) -> Double {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Double(state >> 11) / Double(1 << 53)
    }

    /// Where a timed source is in its cycles: from the song position when locked to tempo (so
    /// it lines up the same on every play), else its own free-running phase.
    @inline(__always) static func cycles(_ s: ModSourceSettings, _ st: inout ModSourceState, _ b: ModBlock) -> Double {
        if s.sync && b.playing && b.tempo > 0 { return b.beat / s.syncBeats + s.phase }
        let rate = s.sync ? (b.tempo > 0 ? b.tempo / 60 / s.syncBeats : 2) : s.rateHz
        st.phase += rate * b.seconds
        st.phase -= floor(st.phase)
        return st.phase + s.phase
    }

    /// One block of a source: its new value 0…1 (smoothed).
    static func run(_ s: ModSourceSettings, _ st: inout ModSourceState, _ b: ModBlock) -> Double {
        if !st.started { st.started = true; st.rng = s.seed; st.held = random01(&st.rng); st.next = random01(&st.rng) }
        // Notes.
        st.notesDown = max(0, st.notesDown + b.noteOns - b.noteOffs)
        if b.noteOns > 0 { st.sinceNote = 0 } else { st.sinceNote += b.seconds }
        var raw: Double
        switch s.kind {
        case .lfo:
            raw = wave(s.wave, cycles(s, &st, b))
        case .shape:
            if s.loops {
                let c = cycles(s, &st, b)
                raw = shape(s.points, c - floor(c))
            } else {
                // One shot per note, `syncBeats` long in the song's time (or 1 / rate seconds).
                let length = s.sync ? s.syncBeats * 60 / max(b.tempo, 1) : 1 / s.rateHz
                raw = st.sinceNote > 1e8 ? s.points.last?.level ?? 0 : shape(s.points, min(1, st.sinceNote / max(length, 1e-4)))
            }
        case .random:
            let c = cycles(s, &st, b)
            let index = Int(floor(c))
            if index != st.lastIndex {
                st.held = st.lastIndex == Int.min ? st.held : st.next
                st.next = random01(&st.rng)
                st.lastIndex = index
            }
            raw = s.smoothRandom ? st.held + (st.next - st.held) * (c - floor(c)) : st.held
        case .steps:
            raw = steps(s.steps, count: s.stepCount, glide: s.glide, at: cycles(s, &st, b))
        case .envelope:
            if b.noteOns > 0 { st.stage = 1 }
            else if st.notesDown == 0 && (st.stage == 1 || st.stage == 2) { st.stage = 3 }
            let dt = b.seconds
            switch st.stage {
            case 1:
                st.env += dt / s.attack
                if st.env >= 1 { st.env = 1; st.stage = 2 }
            case 2:
                st.env = s.sustain + (st.env - s.sustain) * exp(-dt / (s.decay / 4))
            case 3:
                st.env *= exp(-dt / (s.release / 4))
                if st.env < 1e-4 { st.env = 0; st.stage = 0 }
            default: break
            }
            raw = st.env
        case .velocity:
            if b.noteOns > 0 { st.raw = Double(b.lastVelocity) / 127 }
            raw = st.raw
        case .pitch:
            if b.noteOns > 0 { st.raw = Double(b.lastPitch) / 127 }
            raw = st.raw
        case .pressure:
            if b.pressure >= 0 { st.raw = Double(b.pressure) / 127 }
            if st.notesDown == 0 && b.noteOffs > 0 { st.raw = 0 }
            raw = st.raw
        case .follower, .sidechain:
            let level = min(1, max(0, b.level))
            let tc = level > st.raw ? s.attack : s.release
            st.raw = level + (st.raw - level) * exp(-b.seconds / tc)
            raw = st.raw
        case .macro:
            raw = s.macroValue
        }
        raw = min(1, max(0, raw.isFinite ? raw : 0))
        // Smoothing: a one-pole glide per block (none at 0 s).
        if s.smoothing > 0 {
            let k = exp(-b.seconds / s.smoothing)
            st.out = raw + (st.out - raw) * k
        } else {
            st.out = raw
        }
        return st.out
    }

    /// A route's push on its target, as a share of the target's range (−1…1): the source (0…1)
    /// made bipolar or not, bent, inverted and scaled by depth.
    @inline(__always) static func push(source v: Double, depth: Double, bipolar: Bool, invert: Bool, curve: Double) -> Double {
        var x = bipolar ? v * 2 - 1 : v
        if curve != 0 {
            let k = pow(2, curve)              // curve 1: x², −1: √x (on the magnitude)
            x = (x < 0 ? -1 : 1) * pow(abs(x), k)
        }
        if invert { x = -x }
        return x * depth
    }

    /// The target's value: its own value (`base`, from the song or its automation) plus every
    /// route's push across its range, held inside the range.
    @inline(__always) static func apply(base: Double, pushes: Double, minimum: Double, maximum: Double) -> Double {
        min(maximum, max(minimum, base + pushes * (maximum - minimum)))
    }
}
