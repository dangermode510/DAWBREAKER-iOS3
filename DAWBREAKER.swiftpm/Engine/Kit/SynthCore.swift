// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The kit instruments' shared voice engine
//
// `KitPolySynth<Voice>` turns MIDI into voices: allocation and stealing, the sustain pedal,
// pitch bend (range in semitones), mod wheel, expression, aftertouch, mono / legato with
// glide, and the per-block context every voice reads. An instrument is a `KitVoice` (what one
// note does) plus, when it needs it, a subclass that adds a shared stage after the voices
// (a room, a chorus) or reacts to keyswitches.

/// What every voice reads each block.
struct KitSynthContext {
    var sampleRate: Float = 48_000
    /// Pitch bend in semitones (already × the bend range).
    var bend: Float = 0
    var mod: Float = 0
    var expression: Float = 1
    var pressure: Float = 0
    var tempo: Double = 120
    /// The song position for tempo-synced modulation (`TempoSyncClock`): read `sync.beat(at: i)`
    /// for frame i of the block.
    var sync = TempoSyncClock()
    /// Glide time in seconds (0 = none).
    var glide: Float = 0
    /// The articulation a keyswitch picked (−1 = the face's ARTICULATION).
    var articulation = -1
    /// Work space for a voice's block passes (`KitSynthContext.scratchFrames` frames each):
    /// four-lane sums and two plain buffers. Shared by the voices of one instrument (they render
    /// one after another), never kept between calls.
    var scratch4: UnsafeMutablePointer<SIMD4<Float>>? = nil
    var scratchA: UnsafeMutablePointer<Float>? = nil
    var scratchB: UnsafeMutablePointer<Float>? = nil
    /// The most frames a voice's `render` is ever asked for at once.
    static let scratchFrames = 512
}

protocol KitVoice {
    init()
    /// Still making sound (attack, sustain or release).
    var active: Bool { get }
    /// A new note (or a legato change when `legato` is true: keep the envelopes, glide the pitch).
    mutating func start(note: Int, velocity: Float, legato: Bool, _ c: KitSynthContext, _ v: KitValues)
    mutating func release(_ c: KitSynthContext, _ v: KitValues)
    /// ADD frames `from ..< to` into the buffers.
    mutating func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int,
                         _ c: KitSynthContext, _ v: KitValues)
    /// Silence at once.
    mutating func kill()
}

/// The common parameters every kit instrument has, by index (each instrument lists them).
struct KitCommon {
    let voices: Int
    let bend: Int
    let glide: Int
    let mono: Int
    let volume: Int

    init(_ ix: KitIndex, prefix: String) {
        voices = ix["\(prefix).voices"]
        bend = ix["\(prefix).bend"]
        glide = ix["\(prefix).glide"]
        mono = ix["\(prefix).mono"]
        volume = ix["\(prefix).volume"]
    }

    /// `bends` / `glides` false: the instrument's sound ignores the pitch wheel / glide (drum kits;
    /// a piano's strings cannot glide). The parameters stay (saved states keep their slots) but
    /// no card, list or automation lane offers them.
    static func params(_ prefix: String, voices: Int = 16, maxVoices: Int = 32, bend: Double = 2, mono: Bool = false,
                       bends: Bool = true, glides: Bool = true) -> [KitParam] {
        [.count("\(prefix).voices", "VOICES", 1, maxVoices, voices),
         .knob("\(prefix).bend", "BEND RANGE", 0, 24, bend, auto: bends),
         .knob("\(prefix).glide", "GLIDE", 0, 2000, 0, .milliseconds, auto: glides),
         .toggle("\(prefix).mono", "LEGATO", on: mono),
         .knob("\(prefix).volume", "VOLUME", -40, 12, 0, .decibels)]
    }
}

class KitPolySynth<Voice: KitVoice>: KitSynthDSP {
    let voices: KitStore<Voice>
    var alloc: KitVoiceAllocator
    var context = KitSynthContext()
    let common: KitCommon
    var rate: Double = 48_000
    weak var clock: HostClockBox?
    private var released: [Int] = []
    private var bendRaw: Float = 0
    private var noteBend: [Float]
    private var notePitchAttribute: [Float]
    private var notePressure: [Float?]
    /// The note sounding on the mono voice (legato).
    private var monoNote = -1
    /// Output level for the face (peak of the last block).
    var level: Float = 0
    private var volumeRamp = GainRamp()
    /// Notes started (keyswitches not counted), the newest one and its velocity: faces see a
    /// new note when the count moves (meters 61 – 63, see `meter`).
    private(set) var notesStarted = 0
    private(set) var lastNote = -1
    private(set) var lastVelocity: Float = 0

    init(maxVoices: Int, common: KitCommon) {
        voices = KitStore({ Voice() }, count: maxVoices)
        alloc = KitVoiceAllocator(voices: maxVoices)
        noteBend = [Float](repeating: 0, count: maxVoices)
        notePitchAttribute = [Float](repeating: 0, count: maxVoices)
        notePressure = [Float?](repeating: nil, count: maxVoices)
        self.common = common
        released.reserveCapacity(maxVoices)
        let n = KitSynthContext.scratchFrames
        context.scratch4 = .allocate(capacity: n); context.scratch4!.initialize(repeating: .zero, count: n)
        context.scratchA = .allocate(capacity: n); context.scratchA!.initialize(repeating: 0, count: n)
        context.scratchB = .allocate(capacity: n); context.scratchB!.initialize(repeating: 0, count: n)
    }

    deinit {
        context.scratch4?.deallocate(); context.scratchA?.deallocate(); context.scratchB?.deallocate()
        voices.free()
    }

    func prepare(sampleRate: Double, maximumFrames: Int, clock: HostClockBox) {
        rate = sampleRate
        self.clock = clock
        context.sampleRate = Float(sampleRate)
        prepareShared(sampleRate: sampleRate, maximumFrames: maximumFrames)
        allNotesOff()
    }

    /// Subclasses: an object the instance prepared (a sample, a zone map).
    func take(_ object: AnyObject) {}

    /// Subclasses: allocate shared stages (main thread).
    func prepareShared(sampleRate: Double, maximumFrames: Int) {}
    /// Subclasses: a note that is not played (keyswitches). Return true to swallow it.
    func keyswitch(_ note: Int, _ v: KitValues) -> Bool { false }
    /// Subclasses: after the voices, on the summed buffers (frames `from ..< to`).
    func post(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, _ v: KitValues) {}
    /// Subclasses: once per render call, before the voices.
    func blockSetup(_ v: KitValues) {}

    func midi(_ m: KitMIDI, _ v: KitValues) {
        updateContext(v)
        switch m {
        case .noteOn(let key, let velocity, let pitchOffset):
            let note = key & 127
            if keyswitch(note, v) { return }
            let vel = velocity / 127
            notesStarted = (notesStarted + 1) % 1_000_000
            lastNote = note
            lastVelocity = vel
            if v.on(common.mono) {
                let legato = monoNote >= 0 && voices[0].active
                _ = alloc.allocate(key, voiceLimit: 1)
                monoNote = key
                noteBend[0] = 0; notePressure[0] = nil; notePitchAttribute[0] = pitchOffset
                voices[0].start(note: note, velocity: vel, legato: legato, context, v)
            } else {
                let i = alloc.allocate(key, voiceLimit: v.int(common.voices))
                noteBend[i] = 0; notePressure[i] = nil; notePitchAttribute[i] = pitchOffset
                voices[i].start(note: note, velocity: vel, legato: false, context, v)
            }
        case .noteOff(let note):
            if v.on(common.mono) {
                alloc.release(note, into: &released)
                if note == monoNote {
                    // Back to the newest key still held, else release.
                    if let back = alloc.stack.last {
                        monoNote = back
                        _ = alloc.allocate(back, voiceLimit: 1)
                        noteBend[0] = 0; notePressure[0] = nil; notePitchAttribute[0] = 0
                        voices[0].start(note: back & 127, velocity: 0.7, legato: true, context, v)
                    } else if !alloc.sustainPedal {
                        voices[0].release(context, v)
                        monoNote = -1
                    }
                }
            } else {
                alloc.release(note, into: &released)
                for i in released { voices[i].release(context, v) }
            }
        case .controller(let cc, let value):
            switch cc {
            case 1: alloc.setMod(Float(value) / 127)
            case 11: alloc.setExpression(Float(value) / 127)
            case 64:
                alloc.pedal(value >= 64, into: &released)
                for i in released { voices[i].release(context, v) }
            case 120, 123: allNotesOff()
            default: break
            }
        case .bend(let b):
            bendRaw = b
        case .pressure(let p):
            context.pressure = p
        case .perNoteBend(let note, let amount):
            for i in alloc.slots.indices where alloc.slots[i].active && alloc.slots[i].note == note { noteBend[i] = amount }
        case .perNotePressure(let note, let amount):
            for i in alloc.slots.indices where alloc.slots[i].active && alloc.slots[i].note == note { notePressure[i] = amount }
        case .channelOff(let address, let hard):
            if hard {
                alloc.killChannel(address, into: &released)
                for j in released { voices[j].kill() }
                if monoNote >= 0 && monoNote >> 7 == address { monoNote = -1 }
                break
            }
            for i in alloc.slots.indices where alloc.slots[i].active && alloc.slots[i].note >> 7 == address {
                let note = alloc.slots[i].note
                alloc.release(note, into: &released)
                for j in released { voices[j].release(context, v) }
            }
        case .other:
            break
        }
        updateContext(v)
    }

    private func updateContext(_ v: KitValues) {
        context.bend = bendRaw * v.f(common.bend)
        context.mod = alloc.modWheel
        context.expression = alloc.expression
        context.glide = v.f(common.glide) / 1000
        context.tempo = clock?.tempo ?? 120
    }

    func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, _ v: KitValues) {
        guard to > from else { return }
        updateContext(v)
        if from == 0 {
            context.sync.startBlock(tempo: context.tempo, playing: clock?.playing ?? false, songBeat: clock?.beat ?? 0, sampleRate: rate)
            blockSetup(v)
        }
        // Voices render at most `scratchFrames` at a time (their work space).
        var start = from
        while start < to {
            let end = min(to, start + KitSynthContext.scratchFrames)
            for i in voices.indices where voices[i].active {
                var local = context
                local.bend += noteBend[i] * v.f(common.bend) + notePitchAttribute[i]
                if let pressure = notePressure[i] { local.pressure = pressure }
                voices[i].render(l, r, from: start, to: end, local, v)
                if !voices[i].active { alloc.free(i) }
            }
            start = end
        }
        context.sync.rendered(to: to)
        post(l, r, from: from, to: to, v)
        // VOLUME per sample, so a knob that moves never steps the level.
        volumeRamp.set(KitMath.dbGain(v.f(common.volume))); volumeRamp.begin(frames: to - from)
        var peak: Float = 0
        for i in from..<to {
            let g = volumeRamp.next()
            l[i] *= g; r[i] *= g
            peak = max(peak, abs(l[i]), abs(r[i]))
        }
        level = max(peak, level * 0.97)
    }

    func allNotesOff() {
        for i in voices.indices { voices[i].kill() }
        alloc.clear()
        monoNote = -1
    }

    /// Number of voices sounding (faces).
    var sounding: Int {
        var n = 0
        for i in voices.indices where voices[i].active { n += 1 }
        return n
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[0] = level
        out[1] = Float(sounding)
        var held = 0
        for slot in alloc.slots where slot.active && (slot.held || slot.sustained) { held += 1 }
        out[KitFaceMeters.held] = Float(held)
        out[KitFaceMeters.notes] = Float(notesStarted)
        out[KitFaceMeters.lastNote] = Float(lastNote)
        out[KitFaceMeters.lastVelocity] = lastVelocity
    }
}

/// The meters every kit instrument writes for its face (after the plug-in's own, which start at 2).
enum KitFaceMeters {
    static let level = 0
    static let voices = 1
    /// Keys down (or held by the sustain pedal): envelope pictures move to RELEASE at 0.
    static let held = 60
    /// Notes started so far (wraps at a million): a face sees a new note when it moves.
    static let notes = 61
    static let lastNote = 62
    static let lastVelocity = 63
}

// MARK: Shared voice pieces

/// Pitch with glide: the note glides from the last pitch over `glide` seconds.
struct KitGlide {
    private(set) var note: Float = 60
    private var target: Float = 60
    private var step: Float = 0

    mutating func start(_ n: Int, legato: Bool, glide: Float, sampleRate: Float, always: Bool = false) {
        target = Float(n)
        if (legato || always) && glide > 0.001 {
            step = (target - note) / max(glide * sampleRate, 1)
        } else {
            note = target
            step = 0
        }
    }

    @inline(__always) mutating func next() -> Float {
        if step != 0 {
            note += step
            if (step > 0 && note >= target) || (step < 0 && note <= target) { note = target; step = 0 }
        }
        return note
    }
}

/// A light stereo room shared by the acoustic instruments (four lines, Householder mixed).
final class KitRoom {
    // Four lines in one buffer (integer lengths), one-pole damping per line.
    private var buf: UnsafeMutablePointer<Float>? = nil
    private var cap = 0
    private var w = 0
    private var len: (Int, Int, Int, Int) = (1, 1, 1, 1)
    private var lp: SIMD4<Float> = .zero
    private var lpA: Float = 0.5
    private var g: Float = 0.7
    private var key: Float = -1
    /// Frames since the last input louder than −120 dB (the tail sleeps after 2 s).
    private var quiet = Int.max / 2

    deinit { buf?.deallocate() }

    func prepare(sampleRate: Double) {
        let ms: (Double, Double, Double, Double) = (19.3, 23.9, 29.7, 34.1)
        let n = Int(0.06 * sampleRate) + 1
        buf?.deallocate()
        buf = .allocate(capacity: n * 4)
        buf!.initialize(repeating: 0, count: n * 4)
        cap = n
        w = 0
        len = (Int(ms.0 * 0.001 * sampleRate), Int(ms.1 * 0.001 * sampleRate), Int(ms.2 * 0.001 * sampleRate), Int(ms.3 * 0.001 * sampleRate))
        lpA = Float(1 - exp(-2 * Double.pi * 5500 / sampleRate))
        lp = .zero
    }

    func reset() {
        if let buf { buf.update(repeating: 0, count: cap * 4) }
        lp = .zero
        quiet = Int.max / 2
    }

    /// `amount` 0…1 wet, `size` 0…1 (decay).
    func process(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, amount: Float, size: Float) {
        guard amount > 0.001, let buf else { return }
        if key != size { key = size; g = 0.55 + size * 0.4 }
        // Asleep: nothing in, the tail long gone.
        var loud = false
        for i in from..<to where abs(l[i]) + abs(r[i]) > 1e-6 { loud = true; break }
        if loud { quiet = 0 } else {
            quiet += to - from
            if quiet > 96_000 { return }
        }
        let cap = self.cap
        let b0 = buf, b1 = buf + cap, b2 = buf + 2 * cap, b3 = buf + 3 * cap
        var lp = self.lp
        let lpA = self.lpA, g = self.g
        var w = self.w
        @inline(__always) func at(_ d: Int) -> Int { let j = w - d; return j < 0 ? j + cap : j }
        for i in from..<to {
            let a = b0[at(len.0)], b = b1[at(len.1)], c = b2[at(len.2)], d = b3[at(len.3)]
            let h = (a + b + c + d) * 0.5
            let x = (l[i] + r[i]) * 0.5
            lp += lpA * (SIMD4(a - h, b - h, c - h, d - h) - lp)
            let fb = lp * g
            b0[w] = fb[0] + x; b1[w] = fb[1] - x; b2[w] = fb[2] + x * 0.7; b3[w] = fb[3] - x * 0.7
            w += 1
            if w >= cap { w = 0 }
            l[i] += (a + c) * amount * 0.5
            r[i] += (b + d) * amount * 0.5
        }
        self.lp = lp
        self.w = w
    }
}

/// Velocity → gain (0…1) with a sensitivity (0 = always full, 1 = full range).
@inline(__always) func kitVelocity(_ vel: Float, _ sens: Float) -> Float {
    let s = max(0, min(1, sens))
    return (1 - s) + s * vel * vel
}
