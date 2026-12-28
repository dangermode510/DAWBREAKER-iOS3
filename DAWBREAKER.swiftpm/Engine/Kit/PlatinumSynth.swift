// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PLATINUM SYNTH: notes, the arpeggiator, the FX racks and the output
//
// Notes start voices (with unison copies), the arpeggiator can stand between the keys and the
// voices, and the voices fill five rack buses. Racks A to D run and feed the Main rack, which
// feeds the output. Global modulation (global LFO, mod wheel, aftertouch, macros, XY pads)
// is computed here once per tick; only it reaches the racks. Audio thread: no allocation,
// no locks; everything is made in `init` / `prepare` (main thread).

final class PlatinumSynth: KitSynthDSP {
    static let poolSize = 32
    static let maxBlock = 4096
    /// Additive partials drawn per block across all voices (the CPU cap): each source's share.
    static let additiveBudget = 512
    /// Racks A … D run first (they feed Main), then Main.
    static let rackOrder = [1, 2, 3, 4, 0]

    let voices: [PlatinumVoice]
    let shared = PlatinumShared()
    private(set) var rate: Double = 48_000
    weak var clock: HostClockBox?
    private var sync = TempoSyncClock()
    private var busL: [UnsafeMutablePointer<Float>]
    private var busR: [UnsafeMutablePointer<Float>]
    private var capacity: Int
    let slots: KitStore<PlatinumFXSlotState>
    private var rackQuiet = [Int](repeating: Int.max / 2, count: 5)
    private(set) var assets: PlatinumAssets?
    // MIDI
    private var bendRaw: Float = 0
    private var modWheel: Float = 0
    private var pressure: Float = 0
    private var pedal = false
    private var nextID = 1
    private var lastPitch: Float?
    /// Keys held in the order played (mono legato, arp As Played).
    private let keyOrder: UnsafeMutablePointer<Int>
    private var keyCount = 0
    private let keyVelocity: UnsafeMutablePointer<Float>
    private var monoID = 0
    // master
    private var masterGain: Float = 0
    private var width: Float = 1
    private var glfo: Float = 0, glfoHeld: Float = 0
    private var gnoise = PlatinumNoise()
    // frames
    private var blockStart: Int64 = 0
    private var total: Int64 = 0
    private var wasPlaying = false
    // meters
    private(set) var level: Float = 0
    private var sourceLevels = SIMD4<Float>.zero
    private var notesStarted = 0
    private var lastNote = -1
    private var lastVelocity: Float = 0
    var arp = PlatinumArp()
    /// Global destination sums for this tick.
    private var gDest = [Float](repeating: 0, count: Platinum.Dest.count)

    init() {
        voices = (0..<PlatinumSynth.poolSize).map { PlatinumVoice(seed: UInt32($0 &* 7919 &+ 17)) }
        capacity = PlatinumSynth.maxBlock
        busL = (0..<5).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: PlatinumSynth.maxBlock) }
        busR = (0..<5).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: PlatinumSynth.maxBlock) }
        for k in 0..<5 { busL[k].initialize(repeating: 0, count: capacity); busR[k].initialize(repeating: 0, count: capacity) }
        slots = KitStore({ PlatinumFXSlotState() }, count: Platinum.slots.count)
        keyOrder = .allocate(capacity: 128); keyOrder.initialize(repeating: 0, count: 128)
        keyVelocity = .allocate(capacity: 128); keyVelocity.initialize(repeating: 0, count: 128)
        shared.busL = busL; shared.busR = busR
        gnoise.s = 0xC0FF_EE11
        _ = Platinum.ix
        _ = PlatinumTables.shared
    }

    deinit {
        for p in busL + busR { p.deallocate() }
        slots.free()
        keyOrder.deallocate(); keyVelocity.deallocate()
    }

    func prepare(sampleRate: Double, maximumFrames: Int, clock: HostClockBox) {
        rate = sampleRate
        self.clock = clock
        shared.rate = Float(sampleRate)
        if maximumFrames > capacity {
            for p in busL + busR { p.deallocate() }
            capacity = maximumFrames
            busL = (0..<5).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: maximumFrames) }
            busR = (0..<5).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: maximumFrames) }
            for k in 0..<5 { busL[k].initialize(repeating: 0, count: capacity); busR[k].initialize(repeating: 0, count: capacity) }
            shared.busL = busL; shared.busR = busR
        }
        for v in voices { v.kill() }
        for i in slots.indices { slots[i].clear() }
        keyCount = 0
        arp.reset()
    }

    /// The main side's sources and FX memory.
    func take(_ object: AnyObject) {
        guard let a = object as? PlatinumAssets else { return }
        let old = assets
        // A source whose sound changed: its voices start that source again from the top.
        for s in 0..<4 where old?.sources[s] !== a.sources[s] {
            for v in voices where v.active { v.sources[s].pos = 0; v.sources[s].sampleDone = false; v.sources[s].aTime = 0 }
        }
        for k in 0..<Platinum.slots.count {
            let m = k < a.fxMemory.count ? a.fxMemory[k] : nil
            let was = old.flatMap { k < $0.fxMemory.count ? $0.fxMemory[k] : nil }
            if m !== was { slots[k].adopt(m, sampleRate: rate) }
        }
        assets = a
        shared.assets = a
    }

    // MARK: MIDI

    func midi(_ m: KitMIDI, _ v: KitValues) {
        switch m {
        case .noteOn(let key, let velocity, let pitchOffset):
            let vel = velocity / 127
            if v.on(Platinum.arpOn) { arp.keyDown(key & 127, vel, latch: v.on(Platinum.arpLatch)); return }
            press(key, vel)
            play(key, vel, v, pitchOffset: pitchOffset)
        case .noteOff(let note):
            if v.on(Platinum.arpOn) { arp.keyUp(note & 127, latch: v.on(Platinum.arpLatch)); return }
            lift(note)
            stopNote(note, v)
        case .controller(let cc, let value):
            switch cc {
            case 1: modWheel = Float(value) / 127
            case 64:
                pedal = value >= 64
                if !pedal { for x in voices where x.active && x.sustained { x.release(v, shared) } }
            case 120, 123: panic()
            default: break
            }
        case .bend(let b): bendRaw = b
        case .pressure(let p): pressure = p
        case .perNoteBend(let key, let amount):
            for voice in voices where voice.active && voice.midiKey == key { voice.perNoteBend = amount }
        case .perNotePressure(let key, let amount):
            for voice in voices where voice.active && voice.midiKey == key { voice.perNotePressure = amount }
        case .channelOff(let address, let hard):
            for voice in voices where voice.active && voice.midiKey >> 7 == address { if hard { voice.stop() } else { voice.release(v, shared) } }
            var kept = 0
            for i in 0..<keyCount where keyOrder[i] >> 7 != address { keyOrder[kept] = keyOrder[i]; keyVelocity[kept] = keyVelocity[i]; kept += 1 }
            keyCount = kept
        case .other: break
        }
    }

    private func press(_ note: Int, _ vel: Float) {
        lift(note)
        guard keyCount < 128 else { return }
        keyOrder[keyCount] = note; keyVelocity[keyCount] = vel; keyCount += 1
    }
    private func lift(_ note: Int) {
        var j = 0
        for i in 0..<keyCount where keyOrder[i] != note { keyOrder[j] = keyOrder[i]; keyVelocity[j] = keyVelocity[i]; j += 1 }
        keyCount = j
    }

    /// Start a note (keys, or the arpeggiator).
    func play(_ key: Int, _ vel: Float, _ v: KitValues, pitchOffset: Float = 0) {
        let note = key & 127
        notesStarted = (notesStarted + 1) % 1_000_000
        lastNote = note; lastVelocity = vel
        let unison = max(1, min(4, v.int(Platinum.unison)))
        if v.on(Platinum.mono) {
            // Legato: a held voice moves to the new key.
            let legato = voices.contains { $0.active && $0.noteID == monoID && !$0.releasing && !$0.stopping }
            if legato {
                for x in voices where x.active && x.noteID == monoID && !x.stopping { x.midiKey = key; x.perNoteBend = 0; x.perNotePressure = nil; x.pitchAttribute = pitchOffset; x.retarget(note: note, v, shared) }
                lastPitch = Float(note)
                return
            }
            for x in voices where x.active && !x.stopping { x.stop() }
        } else {
            // Same key again: the old one lets go.
            for x in voices where x.active && x.midiKey == key && !x.releasing && !x.stopping { x.release(v, shared) }
            // Polyphony: the oldest notes (released first) make room.
            let limit = max(1, min(16, v.int(Platinum.voices)))
            while distinctNotes() >= limit {
                guard let victim = oldestNote() else { break }
                for x in voices where x.active && x.noteID == victim { x.stop() }
            }
        }
        let id = nextID
        nextID = nextID &+ 1
        if nextID <= 0 { nextID = 1 }
        monoID = id
        let detune = Float(v[Platinum.detune]), spread = Float(v[Platinum.spread]) / 100 * (v.on(Platinum.wide) ? 1 : 0.5)
        let from = lastPitch
        for u in 0..<unison {
            let p: Float = unison == 1 ? 0 : Float(u) / Float(unison - 1) * 2 - 1
            let voice = freeVoice()
            voice.midiKey = key; voice.perNoteBend = 0; voice.perNotePressure = nil; voice.pitchAttribute = pitchOffset
            voice.start(note: note, velocity: vel, id: id, cents: p * detune * 0.5, pan: p * spread, from: from, v, shared,
                        beat: sync.beat(at: 0))
        }
        lastPitch = Float(note)
    }

    func stopNote(_ note: Int, _ v: KitValues) {
        if v.on(Platinum.mono) {
            if keyCount > 0 {
                let back = keyOrder[keyCount - 1]
                if voices.contains(where: { $0.active && $0.noteID == monoID && !$0.releasing && !$0.stopping }) {
                    for x in voices where x.active && x.noteID == monoID && !x.stopping { x.midiKey = back; x.perNoteBend = 0; x.perNotePressure = nil; x.pitchAttribute = 0; x.retarget(note: back & 127, v, shared) }
                    lastPitch = Float(back & 127)
                    return
                }
            }
        }
        for x in voices where x.active && x.midiKey == note && x.held {
            if pedal { x.held = false; x.sustained = true } else { x.release(v, shared) }
        }
    }

    private func distinctNotes() -> Int {
        var count = 0
        for (i, x) in voices.enumerated() where x.active && !x.stopping {
            var seen = false
            for j in 0..<i where voices[j].active && !voices[j].stopping && voices[j].noteID == x.noteID { seen = true; break }
            if !seen { count += 1 }
        }
        return count
    }

    private func oldestNote() -> Int? {
        var best: PlatinumVoice?
        for x in voices where x.active && !x.stopping {
            guard let b = best else { best = x; continue }
            let xr = x.releasing ? 1 : 0, br = b.releasing ? 1 : 0
            if xr > br || (xr == br && x.age > b.age) { best = x }
        }
        return best?.noteID
    }

    private func freeVoice() -> PlatinumVoice {
        if let free = voices.first(where: { !$0.active }) { return free }
        // A fading voice (nearly silent), else the quietest released one, else the oldest.
        var best = voices[0]
        var bestScore = Float.greatestFiniteMagnitude
        for x in voices {
            let score = x.stopping ? x.stopGain - 10 : (x.releasing ? x.level : x.level + 5)
            if score < bestScore { bestScore = score; best = x }
        }
        best.kill()
        return best
    }

    /// Every voice fades out (about 4 ms) and the arpeggiator lets go: panic, CC 120 / 123.
    func panic() {
        for x in voices where x.active { x.stop() }
        keyCount = 0
        pedal = false
        arp.reset()
    }

    func allNotesOff() { panic() }

    // MARK: Render

    func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, _ v: KitValues) {
        guard to > from else { return }
        if from == 0 {
            blockStart = total
            shared.seconds = Double(total) / Double(rate)
            let playing = clock?.playing ?? false
            sync.startBlock(tempo: clock?.tempo ?? 120, playing: playing, songBeat: clock?.beat ?? 0, sampleRate: rate)
            shared.perFrame = sync.perFrame
            if wasPlaying && !playing {
                // Transport stopped: the arpeggiator's notes end, latched keys are let go.
                arp.transportStopped()
                releaseArpNotes(v)
            }
            if !wasPlaying && playing { arp.transportStarted() }
            wasPlaying = playing
            budget(v)
        }
        shared.bend = bendRaw * Float(v[Platinum.bend])
        var pos = from
        let arpOn = v.on(Platinum.arpOn)
        if !arpOn && arp.running { arp.reset(); releaseArpNotes(v) }
        while pos < to {
            var end = min(to, pos + PlatinumShared.tick)
            if arpOn {
                arpEvents(at: pos, v)
                if let next = arpNext(v), next > pos { end = min(end, next) }
            }
            tick(l, r, at: pos, n: end - pos, v)
            pos = end
        }
        total = blockStart + Int64(to)
        sync.rendered(to: to)
    }

    /// How many partials each additive element may draw this block.
    private func budget(_ v: KitValues) {
        var count = 0
        for x in voices where x.active {
            for s in 0..<4 where v.on(Platinum.src[s].on) && v.on(Platinum.src[s].addOn) { count += 1 }
        }
        shared.additiveCap = max(8, min(PlatinumTables.partials, PlatinumSynth.additiveBudget / max(1, count)))
    }

    private func tick(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, at o: Int, n: Int, _ v: KitValues) {
        let rateF = Float(rate)
        shared.beat = sync.beat(at: o)
        // global sources
        let s = shared.sources
        let gl = Platinum.glfo
        var hz = Float(v[gl.rate])
        if v.on(gl.sync) {
            let beats = Platinum.divisionBeats[max(0, min(7, v.int(gl.div)))]
            hz = Float(1 / (beats / max(sync.perFrame * rate, 1e-9)))
        }
        s[10] = PlatinumVoice.lfo(&glfo, &glfoHeld, shape: v.int(gl.shape), hz: hz, n: n, rate: rateF, noise: &gnoise)
        s[11] = modWheel
        s[12] = pressure
        for k in 0..<Platinum.macroCount { s[Platinum.firstMacroSource + k] = Float(v[Platinum.macro[k]]) / 100 }
        // XY pads are bipolar: the centre is no modulation, the edges ±1.
        for k in 0..<4 { s[Platinum.firstXYSource + k] = Float(v[Platinum.xy[k]]) / 50 - 1 }
        // Matrix: global rows summed here; rows into the voices listed once for every voice.
        for d in 0..<Platinum.Dest.count { gDest[d] = 0 }
        var rows = 0
        var reads: UInt32 = 0
        for k in 0..<Platinum.matrixSlots {
            let src = v.int(Platinum.mxSrc[k]), dst = v.int(Platinum.mxDst[k])
            guard src > 0, src < Platinum.modSources.count, dst > 0, dst < Platinum.Dest.count else { continue }
            let amt = Float(v[Platinum.mxAmt[k]]) / 100
            if dst <= Platinum.lastVoiceDest {
                shared.rowSrc[rows] = src; shared.rowDst[rows] = dst; shared.rowAmt[rows] = amt
                rows += 1
                reads |= 1 << UInt32(src)
            } else if src > Platinum.lastVoiceSource {
                gDest[dst] += s[src] * amt
            }
        }
        shared.rowCount = rows
        shared.readsSource = reads
        // voices into the buses
        for k in 0..<5 {
            let bl = busL[k] + o, br = busR[k] + o
            for i in 0..<n { bl[i] = 0; br[i] = 0 }
            shared.busL[k] = bl; shared.busR[k] = br
        }
        var levels = SIMD4<Float>.zero
        for x in voices where x.active {
            x.render(v, shared, n: n)
            levels = pointwiseMax(levels, x.sourceLevel)
        }
        sourceLevels = pointwiseMax(levels, sourceLevels * 0.95)
        // racks A … D, then Main
        for rack in PlatinumSynth.rackOrder {
            let bl = busL[rack] + o, br = busR[rack] + o
            let silent = VectorOps.isSilent(bl, br, count: n, floor: 1e-7)
            rackQuiet[rack] = silent ? min(rackQuiet[rack] + n, Int.max / 2) : 0
            if rackQuiet[rack] < Int(rate * 12) {
                for k in 0..<Platinum.slotsPerRack {
                    let si = rack * Platinum.slotsPerRack + k
                    let x = Platinum.slots[si]
                    guard v.on(x.on) else { continue }
                    let type = v.int(x.type)
                    if slots[si].type != type { slots[si].type = type; slots[si].clear() }
                    var mixMod = gDest[Platinum.Dest.rackMixMain + rack]
                    switch type {
                    case 1: mixMod += gDest[Platinum.Dest.chorusMix]
                    case 2: mixMod += gDest[Platinum.Dest.delayMix]
                    case 3: mixMod += gDest[Platinum.Dest.reverbMix]
                    default: break
                    }
                    slots[si].process(bl, br, n: n, p1: Float(v[x.p1]) / 100, p2: Float(v[x.p2]) / 100, p3: Float(v[x.p3]) / 100,
                                      mixMod: mixMod, driveMod: gDest[Platinum.Dest.driveAmount], rate: rateF)
                }
            }
            if rack != 0 {
                let ml = busL[0] + o, mr = busR[0] + o
                for i in 0..<n { ml[i] += bl[i]; mr[i] += br[i] }
            }
        }
        // master (glides per sample)
        let target = KitMath.dbGain(Float(v[Platinum.master])) * max(0, 1 + gDest[Platinum.Dest.master])
        let ml = busL[0] + o, mr = busR[0] + o
        var peak: Float = 0
        let c: Float = 1 - expf(-1 / (0.005 * rateF))
        let widthTarget = max(0, min(2, 1 + gDest[Platinum.Dest.width]))
        for i in 0..<n {
            masterGain += (target - masterGain) * c
            width += (widthTarget - width) * c
            let mid = (ml[i] + mr[i]) * 0.5, side = (ml[i] - mr[i]) * 0.5 * width
            let a = (mid + side) * masterGain, b = (mid - side) * masterGain
            l[o + i] += a; r[o + i] += b
            peak = max(peak, abs(a), abs(b))
        }
        level = max(peak, level * 0.97)
    }

    // MARK: Arpeggiator

    private func stepFrames(_ v: KitValues) -> Double {
        if v.on(Platinum.arpSync) {
            let beats = Platinum.divisionBeats[max(0, min(7, v.int(Platinum.arpDiv)))]
            return beats / max(sync.perFrame, 1e-12)
        }
        return rate / max(0.1, v[Platinum.arpRate])
    }

    /// The absolute frame of arp step `k` (song grid while the song plays and SYNC is on, else
    /// from when the first key went down).
    private func stepAbs(_ k: Int, _ v: KitValues) -> Int64 {
        let len = stepFrames(v)
        let swing = k % 2 == 1 ? v[Platinum.arpSwing] / 100 * 0.5 * len : 0
        if v.on(Platinum.arpSync) && (clock?.playing ?? false) {
            let beats = Platinum.divisionBeats[max(0, min(7, v.int(Platinum.arpDiv)))]
            let beatK = Double(k) * beats
            let frames = (beatK - sync.beat) / max(sync.perFrame, 1e-12) + swing
            return blockStart + Int64(frames.rounded())
        }
        return arp.anchor + Int64((Double(k) * len + swing).rounded())
    }

    /// Fires what is due at block frame `pos`.
    private func arpEvents(at pos: Int, _ v: KitValues) {
        let now = blockStart + Int64(pos)
        if arp.soundingCount > 0 && now >= arp.offAt { releaseArpNotes(v) }
        guard arp.count > 0 else { return }
        if !arp.running {
            arp.running = true
            arp.anchor = now
            let synced = v.on(Platinum.arpSync) && (clock?.playing ?? false)
            if synced {
                let beats = Platinum.divisionBeats[max(0, min(7, v.int(Platinum.arpDiv)))]
                arp.stepK = Int((sync.beat(at: pos) / beats).rounded(.up))
                if stepAbs(arp.stepK - 1, v) >= now - 1 { arp.stepK -= 1 }
            } else {
                arp.stepK = 0
            }
        }
        var guardCount = 0
        while stepAbs(arp.stepK, v) <= now && guardCount < 4 {
            guardCount += 1
            fireStep(now, v)
            arp.stepK += 1
        }
    }

    private func arpNext(_ v: KitValues) -> Int? {
        var next = Int64.max
        if arp.soundingCount > 0 { next = min(next, arp.offAt) }
        if arp.running && arp.count > 0 { next = min(next, stepAbs(arp.stepK, v)) }
        guard next != Int64.max else { return nil }
        return Int(max(0, min(Int64(Int.max / 4), next - blockStart)))
    }

    private func fireStep(_ now: Int64, _ v: KitValues) {
        releaseArpNotes(v)
        let steps = max(1, v.int(Platinum.arpSteps))
        let stepIndex = arp.counter % steps
        arp.currentStep = stepIndex
        let stepVel = Float(v[Platinum.arpVel[stepIndex]]) / 100
        arp.counter += 1
        guard stepVel > 0.001 else { return }
        let len = stepFrames(v)
        arp.offAt = now + Int64(max(1, (len * v[Platinum.arpGate] / 100).rounded()))
        let octaves = max(1, min(4, v.int(Platinum.arpOctaves)))
        let mode = v.int(Platinum.arpMode)
        if mode == 5 {
            // Chord: every held key at once, moving up an octave each step across the range.
            let o = (arp.counter - 1) % octaves
            for i in 0..<arp.count {
                let n = arp.notes[i] + 12 * o
                guard n <= 127 else { continue }
                play(n, min(1, arp.vels[i] * stepVel), v)
                arp.addSounding(n)
            }
            return
        }
        guard let n = arp.pick(mode: mode, octaves: octaves, noise: &gnoise) else { return }
        play(n.note, min(1, n.vel * stepVel), v)
        arp.addSounding(n.note)
    }

    private func releaseArpNotes(_ v: KitValues) {
        for i in 0..<arp.soundingCount {
            let n = arp.sounding[i]
            for x in voices where x.active && x.note == n && x.held { x.release(v, shared) }
        }
        arp.soundingCount = 0
        arp.offAt = Int64.max
    }

    // MARK: Face meters

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[0] = level
        var count = 0
        for x in voices where x.active { count += 1 }
        out[1] = Float(count)
        for s in 0..<4 { out[2 + s] = sourceLevels[s] }
        out[6] = arp.running ? Float(arp.currentStep) : -1
        out[7] = Float(shared.additiveCap)
        var held = 0
        for x in voices where x.active && (x.held || x.sustained) { held += 1 }
        out[KitFaceMeters.held] = Float(held)
        out[KitFaceMeters.notes] = Float(notesStarted)
        out[KitFaceMeters.lastNote] = Float(lastNote)
        out[KitFaceMeters.lastVelocity] = lastVelocity
    }

    /// Voices sounding (tests).
    var sounding: Int { voices.filter(\.active).count }
}

/// The arpeggiator's keys and what it is playing.
struct PlatinumArp {
    var notes = [Int](repeating: 0, count: 32)
    var vels = [Float](repeating: 0, count: 32)
    var order = [Int](repeating: 0, count: 32)   // As Played order
    var count = 0
    var down = 0
    var sounding = [Int](repeating: 0, count: 32)
    var soundingCount = 0
    var offAt = Int64.max
    var running = false
    var anchor: Int64 = 0
    var stepK = 0
    var counter = 0
    var currentStep = 0
    var position = 0

    init() {
        notes.reserveCapacity(32); vels.reserveCapacity(32); order.reserveCapacity(32); sounding.reserveCapacity(32)
    }

    mutating func reset() {
        count = 0; down = 0; soundingCount = 0; offAt = Int64.max; running = false; counter = 0; position = 0; currentStep = 0
    }

    mutating func keyDown(_ note: Int, _ vel: Float, latch: Bool) {
        // Latch: a fresh press after every key was let go starts a new chord.
        if latch && down == 0 { count = 0; position = 0 }
        down += 1
        for i in 0..<count where notes[i] == note { vels[i] = vel; return }
        guard count < 32 else { return }
        // keep `notes` sorted, `order` as played
        var at = count
        while at > 0 && notes[at - 1] > note { notes[at] = notes[at - 1]; vels[at] = vels[at - 1]; at -= 1 }
        notes[at] = note; vels[at] = vel
        order[count] = note
        count += 1
    }

    mutating func keyUp(_ note: Int, latch: Bool) {
        down = max(0, down - 1)
        guard !latch else { return }
        remove(note)
        if count == 0 { running = false; counter = 0; position = 0 }
    }

    private mutating func remove(_ note: Int) {
        var j = 0
        for i in 0..<count where notes[i] != note { notes[j] = notes[i]; vels[j] = vels[i]; j += 1 }
        var k = 0
        for i in 0..<count where order[i] != note { order[k] = order[i]; k += 1 }
        count = j
    }

    mutating func transportStopped() { count = 0; down = 0; running = false; counter = 0; position = 0 }
    mutating func transportStarted() { running = false; counter = 0; position = 0 }

    mutating func addSounding(_ n: Int) {
        guard soundingCount < 32 else { return }
        sounding[soundingCount] = n
        soundingCount += 1
    }

    /// The next note for a single-note mode.
    mutating func pick(mode: Int, octaves: Int, noise: inout PlatinumNoise) -> (note: Int, vel: Float)? {
        guard count > 0 else { return nil }
        let span = count * octaves
        var i: Int
        switch mode {
        case 1: i = span - 1 - position % span
        case 2:
            let cycle = max(1, span * 2 - 2)
            let p = position % cycle
            i = span == 1 ? 0 : (p < span ? p : cycle - p)
        case 4: i = Int(abs(noise.next()) * Float(span)) % span
        default: i = position % span
        }
        position += 1
        let o = i / count, k = i % count
        let note = (mode == 3 ? order[k] : notes[k]) + 12 * o
        let vel = vels[mode == 3 ? (0..<count).first { notes[$0] == order[k] } ?? k : k]
        return note <= 127 ? (note, vel) : nil
    }
}
