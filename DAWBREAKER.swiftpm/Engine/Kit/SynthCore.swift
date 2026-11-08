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
    /// Glide time in seconds (0 = none).
    var glide: Float = 0
    /// The articulation a keyswitch picked (−1 = the face's ARTICULATION).
    var articulation = -1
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

    static func params(_ prefix: String, voices: Int = 16, maxVoices: Int = 32, bend: Double = 2, mono: Bool = false) -> [KitParam] {
        [.count("\(prefix).voices", "VOICES", 1, maxVoices, voices),
         .knob("\(prefix).bend", "BEND RANGE", 0, 24, bend),
         .knob("\(prefix).glide", "GLIDE", 0, 2000, 0, .milliseconds),
         .toggle("\(prefix).mono", "LEGATO", on: mono),
         .knob("\(prefix).volume", "VOLUME", -40, 12, 0, .decibels)]
    }
}

class KitPolySynth<Voice: KitVoice>: KitSynthDSP {
    var voices: [Voice]
    var alloc: KitVoiceAllocator
    var context = KitSynthContext()
    let common: KitCommon
    var rate: Double = 48_000
    weak var clock: HostClockBox?
    private var released: [Int] = []
    private var bendRaw: Float = 0
    /// The note sounding on the mono voice (legato).
    private var monoNote = -1
    /// Output level for the face (peak of the last block).
    var level: Float = 0

    init(maxVoices: Int, common: KitCommon) {
        voices = (0..<maxVoices).map { _ in Voice() }
        alloc = KitVoiceAllocator(voices: maxVoices)
        self.common = common
        released.reserveCapacity(maxVoices)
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
        case .noteOn(let note, let velocity):
            if keyswitch(note, v) { return }
            let vel = Float(velocity) / 127
            if v.on(common.mono) {
                let legato = monoNote >= 0 && voices[0].active
                _ = alloc.allocate(note, voiceLimit: 1)
                monoNote = note
                voices[0].start(note: note, velocity: vel, legato: legato, context, v)
            } else {
                let i = alloc.allocate(note, voiceLimit: v.int(common.voices))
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
                        voices[0].start(note: back, velocity: 0.7, legato: true, context, v)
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
        if from == 0 { blockSetup(v) }
        for i in voices.indices where voices[i].active {
            voices[i].render(l, r, from: from, to: to, context, v)
            if !voices[i].active { alloc.free(i) }
        }
        post(l, r, from: from, to: to, v)
        let g = KitMath.dbGain(v.f(common.volume))
        var peak: Float = 0
        for i in from..<to {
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
    var sounding: Int { voices.reduce(0) { $0 + ($1.active ? 1 : 0) } }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[0] = level
        out[1] = Float(sounding)
    }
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
    private var lines: [KitDelay] = []
    private var len: [Float] = [1, 1, 1, 1]
    private var damp = [DAWOnePole](repeating: DAWOnePole(), count: 4)
    private var g: Float = 0.7
    private var key: Float = -1

    func prepare(sampleRate: Double) {
        let ms: [Double] = [19.3, 23.9, 29.7, 34.1]
        lines = ms.map { _ in KitDelay(capacity: Int(0.06 * sampleRate)) }
        len = ms.map { Float($0 * 0.001 * sampleRate) }
        for i in 0..<4 { damp[i].setLowpass(frequency: 5500, sampleRate: sampleRate) }
    }

    func reset() { for l in lines { l.reset() }; for i in 0..<4 { damp[i].reset() } }

    /// `amount` 0…1 wet, `size` 0…1 (decay).
    func process(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, amount: Float, size: Float) {
        guard amount > 0.001, lines.count == 4 else { return }
        if key != size { key = size; g = 0.55 + size * 0.4 }
        for i in from..<to {
            let a = lines[0].read(len[0]), b = lines[1].read(len[1]), c = lines[2].read(len[2]), d = lines[3].read(len[3])
            let h = (a + b + c + d) * 0.5
            let x = (l[i] + r[i]) * 0.5
            lines[0].push(damp[0].process(a - h) * g + x)
            lines[1].push(damp[1].process(b - h) * g - x)
            lines[2].push(damp[2].process(c - h) * g + x * 0.7)
            lines[3].push(damp[3].process(d - h) * g - x * 0.7)
            l[i] += (a + c) * amount * 0.5
            r[i] += (b + d) * amount * 0.5
        }
    }
}

/// A gentle stereo chorus (two modulated taps), shared by the synths.
final class KitChorus {
    private var dl = KitDelay(capacity: 8), dr = KitDelay(capacity: 8)
    private var phase: Float = 0
    private var rate: Float = 48_000

    func prepare(sampleRate: Double) {
        rate = Float(sampleRate)
        dl = KitDelay(capacity: Int(0.04 * sampleRate))
        dr = KitDelay(capacity: Int(0.04 * sampleRate))
    }

    func process(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, amount: Float) {
        guard amount > 0.001 else { return }
        let inc = 0.6 / rate
        for i in from..<to {
            phase += inc
            if phase >= 1 { phase -= 1 }
            let m1 = (0.012 + 0.004 * sinf(phase * 2 * .pi)) * rate
            let m2 = (0.012 + 0.004 * sinf((phase + 0.33) * 2 * .pi)) * rate
            dl.push(l[i]); dr.push(r[i])
            let a = dl.read(m1), b = dr.read(m2)
            l[i] = l[i] * (1 - amount * 0.3) + b * amount * 0.6
            r[i] = r[i] * (1 - amount * 0.3) + a * amount * 0.6
        }
    }
}

/// Velocity → gain (0…1) with a sensitivity (0 = always full, 1 = full range).
@inline(__always) func kitVelocity(_ vel: Float, _ sens: Float) -> Float {
    let s = max(0, min(1, sens))
    return (1 - s) + s * vel * vel
}
