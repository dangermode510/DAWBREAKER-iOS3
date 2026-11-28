// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - KARATE SAMPLER: the voices
//
// Plain sample playback, so a pad costs what a sampler voice costs: the heavy work (the stem
// split, KEY SHIFT and SYNC) is done before, in the background, into the buffers `ChopSource`
// holds. Per voice: the pad's region of the sound (forwards or REVERSE), its PITCH (+ the key
// played in KEYS mode, + the pitch wheel) by linear interpolation (no interpolation at all while
// a pad plays at its own pitch), an attack / release envelope, a short fade at the region's
// edges so no chop clicks, the pad's bipolar FILTER (low-pass below 0, high-pass above), LEVEL ×
// velocity, then MAIN or one of the four extra outputs (OUT 2 … OUT 5, which the engine adds into
// the auxes they are routed to).
//
// Stems: with STEMS on and the split done, each sample is the four stems weighted by their
// switches and levels (gains glide over ~5 ms, so switching a stem off mid-note never clicks);
// while all four sit at 100 % the original sound is read instead (one read, not four). A pad in a
// bank whose SOURCE is a stem reads that stem alone (× its switch and level while STEMS is on),
// and the whole sound until the split is there. Controls run per 16-frame chunk. No allocation
// on the audio thread.
//
// PLAY (the face's key): one more voice, outside the pads' voices and their limit, reads the shown
// bank's source (the whole sound with the stems as switched, or the bank's stem) from where the
// face asks to the end, at its own pitch and VOLUME, its place in `ChopMeters.preview`. It follows
// the shown bank while it plays. Asked for through `preview(from:)` (main thread, under a lock the
// audio thread only ever tries) and a face-only message that wakes a sleeping instrument.
//
// Safety: every read is kept inside the sound, whatever the pitch, bend, loop length or a new
// render's length (a voice is moved into a new render and clamped there), so no setting can read
// past a buffer.

/// The sound the voices read: the sample (or its KEY SHIFT / SYNC render) and, once split, its
/// four stems (VOCALS, MELODY, BASS, DRUMS), all cut to one length. Never changed once made.
final class ChopSource {
    let frames: Int
    let mixL: UnsafePointer<Float>
    let mixR: UnsafePointer<Float>
    /// Four stems or none.
    let stemL: [UnsafePointer<Float>]
    let stemR: [UnsafePointer<Float>]
    /// Keeps the buffers alive.
    private let owners: [AnyObject]
    var hasStems: Bool { stemL.count == 4 }

    init?(mix: KitSampleData?, stems: [KitSampleData]) {
        guard let mix, mix.frames > 1 else { return nil }
        let useStems = stems.count == 4 && stems.allSatisfy { $0.frames > 1 }
        frames = useStems ? stems.reduce(mix.frames) { min($0, $1.frames) } : mix.frames
        mixL = mix.left
        mixR = mix.right
        stemL = useStems ? stems.map(\.left) : []
        stemR = useStems ? stems.map(\.right) : []
        owners = [mix] + (useStems ? stems : [])
    }
}

/// The face's numbers in the mailbox's meters.
enum ChopMeters {
    static let level = 0
    static let voices = 1
    /// The shown bank's 16 pads: how loud each sounds now (0 … 1).
    static let pads = 2
    /// Up to 8 playheads of the shown bank's pads (fraction of the sound, newest first, −1 = none).
    static let heads = 18
    static let headCount = 8
    /// 1 while the voices play the stems, 0 the original.
    static let stemsPlaying = 26
    /// PLAY's place in the sound (0 … 1), −1 = not playing.
    static let preview = 27
}

struct ChopVoice {
    var active = false
    var note = 0
    var pad = 0
    var age: UInt64 = 0
    var held = false
    /// GATE / LOOP: the key's release ends the voice; TRIGGER plays the region through.
    var gated = false
    var loop = false
    var pos = 0.0
    var dir = 1.0
    var lo = 0
    var hi = 0
    var pitchRatio = 1.0
    // Hold the last sample across a discontinuous loop seam and blend into the new edge.
    var seamL: Float = 0
    var seamR: Float = 0
    var seamRemaining = 0
    var seamLength = 1
    /// The stem this voice reads (0 … 3), −1 = the whole sound (or the stems' mix).
    var stem = -1
    /// PLAY's voice: no pad, the sound's own pitch (no bend), the shown bank's source.
    var preview = false
    // Envelope: 1 attack, 2 hold, 3 release; `kill` > 0 = a fast fade (stolen / choked).
    var stage = 0
    var env: Float = 0
    var attackStep: Float = 1
    var releaseCoef: Float = 0.99
    var kill = 0
    var killLength = 1
    var gain: Float = 1
    var filterMode = 0
    var filterL = KitSVF()
    var filterR = KitSVF()
    var out = 0
}

final class ChopSynth: KitSynthDSP, KitAuxOutputs {
    static let maxVoices = 32
    private static let spare = 8
    private static let chunk = 16
    /// Frames of fade at a region's edge (and a stolen voice's fade, ×3).
    private static let edge = 48.0

    private let voices: UnsafeMutablePointer<ChopVoice>
    /// The pads' voices; PLAY's voice sits after them (`voices[voiceCount]`).
    private let voiceCount = ChopSynth.maxVoices + ChopSynth.spare
    private var slots: Int { voiceCount + 1 }
    // PLAY, asked for on the main thread: a serial and where to start (−1 = stop).
    private let previewLock = RealtimeLock()
    private var previewSerial = 0
    private var previewFrom = -1.0
    /// Audio side: the last request taken, and one waiting for the lock.
    private var previewSeen = 0
    private var previewWaiting = false
    private var source: ChopSource?
    private var rate = 48_000.0
    /// The DAW's clock (SYNC reads the song's tempo from it on the main thread).
    private(set) weak var clock: HostClockBox?
    private var ageCounter: UInt64 = 0
    private var bend: Double = 0
    private var sustain = false
    private var stemGain: (Float, Float, Float, Float) = (1, 1, 1, 1)
    private var volumeGain: Float = 1
    private var heldNotes = 0
    private var notesStarted = 0
    private var lastNote = -1
    private var lastVelocity = 0
    private var peak: Float = 0
    private var playingStems = false
    /// The bank the face shows (its pads light, its playheads draw).
    private var shownBank = 0
    // Parameter indices, copied once (the audio thread never touches a static array).
    private let stemOn: [Int] = Chop.stemOn
    private let stemLevel: [Int] = Chop.stemLevel
    private let bankSource: [Int] = Chop.bankSource
    // OUT 2 … OUT 5.
    private var auxCapacity = 4096
    private var aux: UnsafeMutablePointer<Float>

    init() {
        voices = .allocate(capacity: ChopSynth.maxVoices + ChopSynth.spare + 1)
        voices.initialize(repeating: ChopVoice(), count: ChopSynth.maxVoices + ChopSynth.spare + 1)
        aux = .allocate(capacity: 4096 * 2 * Chop.auxOutputs)
        aux.initialize(repeating: 0, count: 4096 * 2 * Chop.auxOutputs)
    }

    deinit {
        voices.deinitialize(count: slots)
        voices.deallocate()
        aux.deallocate()
    }

    // MARK: KitAuxOutputs

    var auxCount: Int { Chop.auxOutputs }
    @inline(__always) func auxLeft(_ i: Int) -> UnsafeMutablePointer<Float> { aux + (i * 2) * auxCapacity }
    @inline(__always) func auxRight(_ i: Int) -> UnsafeMutablePointer<Float> { aux + (i * 2 + 1) * auxCapacity }

    // MARK: KitSynthDSP

    func prepare(sampleRate: Double, maximumFrames: Int, clock: HostClockBox) {
        rate = max(sampleRate, 8000)
        self.clock = clock
        if maximumFrames > auxCapacity {
            // Main thread, before the first render at this size.
            aux.deallocate()
            auxCapacity = maximumFrames
            aux = .allocate(capacity: auxCapacity * 2 * Chop.auxOutputs)
            aux.initialize(repeating: 0, count: auxCapacity * 2 * Chop.auxOutputs)
        }
    }

    func take(_ object: AnyObject) {
        guard let s = object as? ChopSource else {
            if object is ChopEmpty { source = nil; allNotesOff() }
            return
        }
        // A new render of the same sound (KEY SHIFT, SYNC, the stems arriving cut to one length)
        // keeps the voices at the same place in it, every one clamped inside the new buffers.
        let scale = source.map { $0.frames > 0 ? Double(s.frames) / Double($0.frames) : 1 } ?? 1
        for i in 0..<slots where voices[i].active {
            var x = voices[i]
            if s.frames < 4 { x.active = false; voices[i] = x; continue }
            let lo = min(max(Int(Double(x.lo) * scale), 0), s.frames - 3)
            let hi = min(max(Int(Double(x.hi) * scale), lo + 2), s.frames)
            x.lo = lo
            x.hi = hi
            x.pos = min(max(x.pos * scale, Double(lo)), Double(hi - 1))
            voices[i] = x
        }
        source = s
    }

    func allNotesOff() {
        for i in 0..<slots { voices[i].active = false }
        heldNotes = 0
        sustain = false
    }

    func midi(_ m: KitMIDI, _ v: KitValues) {
        switch m {
        case .noteOn(let note, let velocity): noteOn(note, velocity: velocity, v)
        case .noteOff(let note): noteOff(note)
        case .bend(let b): bend = Double(b)
        case .controller(let cc, let value):
            if cc == 64 {
                sustain = value >= 64
                if !sustain { for i in 0..<voiceCount where voices[i].active && !voices[i].held && voices[i].gated { release(i) } }
            } else if cc == 120 || cc == 123 {
                for i in 0..<voiceCount where voices[i].active { voices[i].held = false; startKill(i, ChopSynth.edge * 3) }
            }
        case .other: takePreview()
        default: break
        }
    }

    // MARK: PLAY

    /// Main thread: PLAY from `from` (0 … 1 of the sound), or stop (nil). The caller then sends
    /// the face-only wake message (`ChopSynth.wake`) so a sleeping instrument hears it.
    func preview(from: Double?) {
        previewLock.withLock {
            previewSerial &+= 1
            previewFrom = from.map { min(max($0, 0), 1) } ?? -1
        }
    }

    /// The message that wakes the instrument for PLAY (decoded as `.other`, nothing else reads it).
    static let wake: (UInt8, UInt8, UInt8) = (0xF4, 0, 0)

    /// Audio thread: a new PLAY request, when there is one (tried, never waited for).
    private func takePreview() {
        guard previewLock.tryLock() else { previewWaiting = true; return }
        let serial = previewSerial, from = previewFrom
        previewLock.unlock()
        previewWaiting = false
        guard serial != previewSeen else { return }
        previewSeen = serial
        let i = voiceCount
        guard from >= 0, let s = source, s.frames > 4 else {
            if voices[i].active { startKill(i, ChopSynth.edge * 3) }
            return
        }
        var x = ChopVoice()
        x.active = true
        x.preview = true
        x.note = -1
        x.pad = -1
        x.lo = 0
        x.hi = s.frames
        x.pos = min(Double(Int(from * Double(s.frames))), Double(s.frames - 2))
        x.stage = 1
        x.attackStep = Float(1 / max(0.003 * rate, 1))
        x.releaseCoef = 0.999
        voices[i] = x
    }

    private func noteOn(_ note: Int, velocity: Int, _ v: KitValues) {
        guard let s = source else { return }
        let keys = v.int(Chop.mode) == 1
        let pad = keys ? min(max(v.int(Chop.keysPad) - 1, 0), Chop.padCount - 1) : note - Chop.rootNote
        guard pad >= 0, pad < Chop.padCount else { return }
        let start = v[Chop.padIndex(pad, .start)], end = v[Chop.padIndex(pad, .end)]
        guard end > start else { return }
        let lo = min(max(Int(start * Double(s.frames)), 0), s.frames - 1)
        let hi = min(max(Int(end * Double(s.frames)), lo + 2), s.frames)
        guard hi - lo > 2 else { return }

        // CHOKE (and any retrigger of the same key): the old voice fades out fast.
        let choke = v.on(Chop.choke) && !keys
        for i in 0..<voiceCount where voices[i].active && voices[i].kill == 0 {
            if voices[i].note == note || (choke && voices[i].pad != pad) { startKill(i, ChopSynth.edge * 3) }
        }
        // The voice limit: the oldest sounding voices make room.
        var sounding = 0
        for i in 0..<voiceCount where voices[i].active && voices[i].kill == 0 { sounding += 1 }
        let limit = max(1, min(v.int(Chop.voices), ChopSynth.maxVoices))
        while sounding >= limit {
            var oldest = -1, age = UInt64.max
            for i in 0..<voiceCount where voices[i].active && voices[i].kill == 0 && voices[i].age < age { oldest = i; age = voices[i].age }
            guard oldest >= 0 else { break }
            startKill(oldest, ChopSynth.edge * 3)
            sounding -= 1
        }
        var slot = -1
        for i in 0..<voiceCount where !voices[i].active { slot = i; break }
        if slot < 0 {
            var age = UInt64.max
            for i in 0..<voiceCount where voices[i].age < age { slot = i; age = voices[i].age }
        }
        guard slot >= 0 else { return }

        ageCounter &+= 1
        var x = ChopVoice()
        x.active = true
        x.note = note
        x.pad = pad
        x.age = ageCounter
        x.held = true
        let play = v.int(Chop.play)
        x.gated = play >= 1
        x.loop = play == 2
        x.lo = lo
        x.hi = hi
        let reverse = v.on(Chop.padIndex(pad, .reverse))
        x.dir = reverse ? -1 : 1
        x.pos = reverse ? Double(hi - 1) : Double(lo)
        let semis = v[Chop.padIndex(pad, .pitch)].rounded() + (keys ? Double(note - Chop.rootNote) : 0)
        x.pitchRatio = semis == 0 ? 1 : pow(2, semis / 12)
        let source = v.int(bankSource[Chop.bank(ofPad: pad)])
        x.stem = source >= 1 && source <= 4 ? source - 1 : -1
        x.stage = 1
        x.env = 0
        x.attackStep = Float(1 / max(v[Chop.padIndex(pad, .attack)] * 0.001 * rate, 1))
        x.releaseCoef = Float(exp(-4.6 / max(v[Chop.padIndex(pad, .release)] * 0.001 * rate, 1)))
        let sens = min(max(v[Chop.velocity] / 100, 0), 1)
        let vel = Double(min(max(velocity, 1), 127)) / 127
        x.gain = Float(pow(10, v[Chop.padIndex(pad, .level)] / 20) * ((1 - sens) + sens * vel))
        let f = Chop.filter(v[Chop.padIndex(pad, .filter)])
        x.filterMode = f.mode
        if f.mode != 0 {
            x.filterL.set(cutoff: Float(f.cutoff), resonance: Chop.filterResonance, sampleRate: Float(rate))
            x.filterR.set(cutoff: Float(f.cutoff), resonance: Chop.filterResonance, sampleRate: Float(rate))
        }
        x.out = min(max(v.int(Chop.padIndex(pad, .output)), 0), Chop.auxOutputs)
        voices[slot] = x
        heldNotes += 1
        notesStarted = (notesStarted + 1) % 1_000_000
        lastNote = note
        lastVelocity = velocity
    }

    private func noteOff(_ note: Int) {
        for i in 0..<voiceCount where voices[i].active && voices[i].note == note && voices[i].held {
            voices[i].held = false
            heldNotes = max(0, heldNotes - 1)
            if voices[i].gated && !sustain { release(i) }
        }
    }

    @inline(__always) private func release(_ i: Int) {
        if voices[i].stage < 3 { voices[i].stage = 3 }
    }

    @inline(__always) private func startKill(_ i: Int, _ frames: Double) {
        let n = max(Int(frames), 1)
        voices[i].kill = n
        voices[i].killLength = n
    }

    // MARK: Render

    func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, _ v: KitValues) {
        guard to > from else { return }
        if previewWaiting { takePreview() }
        guard let s = source else {
            for i in 0..<slots { voices[i].active = false }
            return
        }
        // Stem gains: their targets now (1 = the original's share).
        let stemsActive = v.on(Chop.stems) && s.hasStems
        var t0: Float = 1, t1: Float = 1, t2: Float = 1, t3: Float = 1
        if stemsActive {
            t0 = v.on(stemOn[0]) ? v.f(stemLevel[0]) / 100 : 0
            t1 = v.on(stemOn[1]) ? v.f(stemLevel[1]) / 100 : 0
            t2 = v.on(stemOn[2]) ? v.f(stemLevel[2]) / 100 : 0
            t3 = v.on(stemOn[3]) ? v.f(stemLevel[3]) / 100 : 0
        }
        let volumeTarget = Float(pow(10, v[Chop.volume] / 20))
        let bendSemis = bend * v[Chop.bend]
        let bendRatio = bendSemis == 0 ? 1 : pow(2, bendSemis / 12)
        let frames = s.frames
        let edge = ChopSynth.edge
        // The stems' samples, read straight (no array access per sample).
        let mL = s.mixL, mR = s.mixR
        let l0 = s.hasStems ? s.stemL[0] : mL, l1 = s.hasStems ? s.stemL[1] : mL, l2 = s.hasStems ? s.stemL[2] : mL, l3 = s.hasStems ? s.stemL[3] : mL
        let r0 = s.hasStems ? s.stemR[0] : mR, r1 = s.hasStems ? s.stemR[1] : mR, r2 = s.hasStems ? s.stemR[2] : mR, r3 = s.hasStems ? s.stemR[3] : mR
        shownBank = min(max(v.int(Chop.bankIndex) - 1, 0), Chop.bankCount - 1)
        // PLAY reads the shown bank's source, whichever bank is shown now.
        if voices[voiceCount].active {
            let src = v.int(bankSource[shownBank])
            voices[voiceCount].stem = src >= 1 && src <= 4 ? src - 1 : -1
        }
        var f = from
        while f < to {
            let end = min(to, f + ChopSynth.chunk)
            // Glide the stem gains and the volume one chunk on (~5 ms).
            let k: Float = 0.06
            var g = stemGain
            g.0 += (t0 - g.0) * k; g.1 += (t1 - g.1) * k; g.2 += (t2 - g.2) * k; g.3 += (t3 - g.3) * k
            if abs(g.0 - t0) < 1e-4 { g.0 = t0 }
            if abs(g.1 - t1) < 1e-4 { g.1 = t1 }
            if abs(g.2 - t2) < 1e-4 { g.2 = t2 }
            if abs(g.3 - t3) < 1e-4 { g.3 = t3 }
            stemGain = g
            volumeGain += (volumeTarget - volumeGain) * k
            if abs(volumeGain - volumeTarget) < 1e-5 { volumeGain = volumeTarget }
            let readMix = !stemsActive || (g.0 == 1 && g.1 == 1 && g.2 == 1 && g.3 == 1)
            playingStems = !readMix
            let vol = volumeGain

            for vi in 0..<slots where voices[vi].active {
                var x = voices[vi]
                let inc = x.preview ? 1.0 : x.pitchRatio * bendRatio
                let whole = inc == 1 && x.pos == x.pos.rounded()
                let outL = x.out == 0 ? l : auxLeft(x.out - 1)
                let outR = x.out == 0 ? r : auxRight(x.out - 1)
                let lo = Double(x.lo), hiLast = Double(x.hi - 1), span = Double(x.hi - x.lo)
                // A stem bank's pad: that stem alone, at its switch and level while STEMS is on.
                let solo = s.hasStems && x.stem >= 0
                let soloL = solo ? s.stemL[x.stem] : mL, soloR = solo ? s.stemR[x.stem] : mR
                let soloGain: Float = !solo || !stemsActive ? 1 : (x.stem == 0 ? g.0 : x.stem == 1 ? g.1 : x.stem == 2 ? g.2 : g.3)
                let filtering = x.filterMode != 0
                let fmode: KitSVF.Mode = x.filterMode == 2 ? .highpass : .lowpass
                var i = f
                while i < end {
                    // Envelope.
                    switch x.stage {
                    case 1:
                        x.env += x.attackStep
                        if x.env >= 1 { x.env = 1; x.stage = 2 }
                    case 3:
                        x.env *= x.releaseCoef
                        if x.env < 1e-4 { x.active = false }
                    default: break
                    }
                    var amp = x.env * x.gain * vol
                    if x.kill > 0 {
                        amp *= Float(x.kill) / Float(x.killLength)
                        x.kill -= 1
                        if x.kill == 0 { x.active = false }
                    }
                    if !x.loop {
                        // Fade at the region's far edge.
                        let left = x.dir > 0 ? (hiLast - x.pos) : (x.pos - lo)
                        let remain = left / inc
                        if remain < edge { amp *= Float(max(remain, 0) / edge) }
                    }
                    if !x.active { break }
                    // Read.
                    var sl: Float, sr: Float
                    let ip = min(max(Int(x.pos), 0), frames - 1)
                    if solo {
                        let j = min(ip + 1, x.hi - 1)
                        let fr = whole ? 0 : Float(x.pos - Double(ip))
                        sl = (soloL[ip] + (soloL[j] - soloL[ip]) * fr) * soloGain
                        sr = (soloR[ip] + (soloR[j] - soloR[ip]) * fr) * soloGain
                    } else if whole {
                        if readMix {
                            sl = mL[ip]; sr = mR[ip]
                        } else {
                            sl = g.0 * l0[ip] + g.1 * l1[ip] + g.2 * l2[ip] + g.3 * l3[ip]
                            sr = g.0 * r0[ip] + g.1 * r1[ip] + g.2 * r2[ip] + g.3 * r3[ip]
                        }
                    } else {
                        let j = min(ip + 1, x.hi - 1)
                        let fr = Float(x.pos - Double(ip))
                        if readMix {
                            sl = mL[ip] + (mL[j] - mL[ip]) * fr
                            sr = mR[ip] + (mR[j] - mR[ip]) * fr
                        } else {
                            let a = g.0 * l0[ip] + g.1 * l1[ip] + g.2 * l2[ip] + g.3 * l3[ip]
                            let b = g.0 * l0[j] + g.1 * l1[j] + g.2 * l2[j] + g.3 * l3[j]
                            let c = g.0 * r0[ip] + g.1 * r1[ip] + g.2 * r2[ip] + g.3 * r3[ip]
                            let d = g.0 * r0[j] + g.1 * r1[j] + g.2 * r2[j] + g.3 * r3[j]
                            sl = a + (b - a) * fr
                            sr = c + (d - c) * fr
                        }
                    }
                    if x.seamRemaining > 0 {
                        let held = Float(x.seamRemaining) / Float(x.seamLength)
                        sl += (x.seamL - sl) * held
                        sr += (x.seamR - sr) * held
                        x.seamRemaining -= 1
                    }
                    let seamL = sl, seamR = sr
                    if filtering {
                        sl = x.filterL.processFast(sl, fmode)
                        sr = x.filterR.processFast(sr, fmode)
                    }
                    outL[i] += sl * amp
                    outR[i] += sr * amp
                    // Move on.
                    x.pos += inc * x.dir
                    // LOOP wraps by the loop's length however far one step went (a short chop
                    // played high), so the next read is always inside the chop.
                    if x.pos >= Double(x.hi) || x.pos < lo {
                        if x.loop {
                            let phase = (x.pos - lo).truncatingRemainder(dividingBy: span)
                            x.pos = lo + (phase < 0 ? phase + span : phase)
                            x.seamL = seamL
                            x.seamR = seamR
                            x.seamLength = max(1, Int(min(edge, span / inc / 4)))
                            // A sub-four-sample oscillator has no room for a seam blend.
                            x.seamRemaining = span >= 4 * inc ? x.seamLength : 0
                        } else {
                            x.active = false
                        }
                    }
                    i += 1
                }
                if filtering { x.filterL.settle(); x.filterR.settle() }
                if !x.active && x.held { heldNotes = max(0, heldNotes - 1) }
                voices[vi] = x
            }
            f = end
        }
        var p: Float = 0
        for i in from..<to { p = max(p, abs(l[i]), abs(r[i])) }
        peak = max(peak, p)
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        var count = 0
        let first = shownBank * Chop.bankSize
        for p in 0..<Chop.bankSize { out[ChopMeters.pads + p] = 0 }
        for i in 0..<voiceCount where voices[i].active {
            count += 1
            let p = voices[i].pad - first
            guard p >= 0, p < Chop.bankSize else { continue }
            let level = voices[i].env * (voices[i].kill > 0 ? Float(voices[i].kill) / Float(voices[i].killLength) : 1)
            out[ChopMeters.pads + p] = max(out[ChopMeters.pads + p], level)
        }
        // Playheads of the shown bank's pads, newest first.
        var below = UInt64.max
        let frames = Double(max(source?.frames ?? 1, 1))
        let bank = first..<(first + Chop.bankSize)
        for h in 0..<ChopMeters.headCount {
            var pick = -1, best: UInt64 = 0
            for i in 0..<voiceCount where voices[i].active && bank.contains(voices[i].pad) && voices[i].age < below && (pick < 0 || voices[i].age > best) {
                pick = i; best = voices[i].age
            }
            if pick >= 0 {
                below = best
                out[ChopMeters.heads + h] = Float(voices[pick].pos / frames)
            } else {
                out[ChopMeters.heads + h] = -1
            }
        }
        out[ChopMeters.level] = peak
        out[ChopMeters.voices] = Float(count)
        out[ChopMeters.stemsPlaying] = playingStems ? 1 : 0
        let play = voices[voiceCount]
        out[ChopMeters.preview] = play.active && play.kill == 0 ? Float(play.pos / frames) : -1
        out[KitFaceMeters.held] = Float(heldNotes)
        out[KitFaceMeters.notes] = Float(notesStarted)
        out[KitFaceMeters.lastNote] = Float(lastNote)
        out[KitFaceMeters.lastVelocity] = Float(lastVelocity)
        peak = 0
    }
}

/// Handed to the DSP when the sample is removed: every voice stops, nothing plays.
final class ChopEmpty {}
