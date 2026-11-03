// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - REEL (tape machine) · SCOPE (oscilloscope / spectrum) · VOXFORM (formant shifter)
//
// REEL's face shows two reels that turn with the transport (ModuleFace500 → ReelFace);
// SCOPE's face draws the waveform or spectrum from a buffer the audio thread fills and the
// UI copies under a try-lock (ScopeFace). VOXFORM moves formants without moving pitch by
// pairing a long-grain shift (pitch + formants) with an opposite short-grain shift (pitch
// only), the classic trick — rough on dense material, convincing on a voice.

final class ReelModule: ModuleBase {
    enum I { static let speed = 0, drive = 1, wow = 2, hiss = 3, output = 4, type = 5 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.reel", displayName: "REEL", subtitle: "Tape machine", category: .utility,
        searchTags: ["tape", "reel", "machine", "ips", "wow", "flutter", "hiss", "saturation"],
        parameters: [.steps("reel.speed", label: "IPS", names: ["7.5", "15", "30"], defaultIndex: 1),
                     .db("reel.drive", "DRIVE", -12, 18, 0), .pct("reel.wow", "WOW", 20), .pct("reel.hiss", "HISS", 10), .db("reel.output", "OUTPUT", -12, 12, 0),
                     // Appended last so saved index order never shifts. TAPE: open-reel machine
                     // (head bump, gap loss, hiss). VINYL: disc playback (rumble, narrower top,
                     // crackle in place of hiss; SPEED reads 33 / 45 / 78 RPM).
                     .steps("reel.type", label: "TYPE", names: ["TAPE", "VINYL"], defaultIndex: 0)],
        dryWetIsCorrelated: true, make: { ReelModule(descriptor: ReelModule.descriptor) })
    private let dl = DelayLine(), dr = DelayLine()
    private var lfo = LFO(), flutter = LFO()
    private var head = DAWStereoBiquad(), bump = DAWStereoBiquad(), hp = DAWStereoBiquad()
    private var dc = DCBlocker(), dc2 = DCBlocker()
    private var hissLP = DAWOnePole()
    override var latencySamples: Int { 256 }
    override func setup() {
        dl.prepare(maxSeconds: 0.02, sampleRate: sampleRate); dr.prepare(maxSeconds: 0.02, sampleRate: sampleRate)
        lfo.set(rateHz: 0.55, sampleRate: sampleRate); flutter.set(rateHz: 7.3, sampleRate: sampleRate)
        hissLP.setLowpass(frequency: 9000, sampleRate: sampleRate)
    }
    private var vinyl = false
    private var crackleHold: Float = 0
    override func update() {
        let ips = max(0, min(2, step(I.speed)))
        vinyl = step(I.type) == 1
        if vinyl {
            // Disc: 33 / 45 / 78 RPM. Slower discs lose more top; 78s are narrow and mid-forward.
            head.set(.lowpass, frequency: [11000, 13500, 7500][ips], q: 0.6, sampleRate: sampleRate)
            bump.set(.peak, frequency: [35, 40, 1800][ips], q: 0.8, gainDB: [2.0, 1.5, 3.0][ips], sampleRate: sampleRate)
            hp.set(.highpass, frequency: [30, 30, 90][ips], q: 0.7, sampleRate: sampleRate)
        } else {
            head.set(.lowpass, frequency: [9000, 15000, 20000][ips], q: 0.55, sampleRate: sampleRate)
            bump.set(.peak, frequency: [45, 60, 110][ips], q: 1.1, gainDB: [3.5, 2.5, 1.5][ips], sampleRate: sampleRate)
            hp.set(.highpass, frequency: 22, q: 0.7, sampleRate: sampleRate)
        }
        // Wow follows the rotation: a disc wobbles once per revolution, tape at the capstan rate.
        lfo.set(rateHz: vinyl ? [0.555, 0.75, 1.3][ips] : 0.55, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); dl.reset(); dr.reset(); head.reset(); bump.reset(); hp.reset(); dc.reset(); dc2.reset() }
    override func render(_ b: StereoBlock) {
        let drive = dbToLin(p(I.drive)), out = dbToLin(p(I.output)), wow = p(I.wow) / 100, hiss = p(I.hiss) / 100 * 0.004
        let depth = Float(sampleRate) * 0.0012 * wow
        for i in 0..<b.frames {
            let mod = 256 + lfo.next() * depth + flutter.next() * depth * 0.2
            dl.push(b.left[i]); dr.push(b.right[i])
            var l = dl.read(mod) * drive, r = dr.read(mod) * drive
            l = bump.l.process(l); r = bump.r.process(r)
            l = dc.process(Shaper.tape(l)); r = dc2.process(Shaper.tape(r))
            l = head.l.process(hp.l.process(l)) / max(drive, 1); r = head.r.process(hp.r.process(r)) / max(drive, 1)
            var n = hissLP.process(Float.random(in: -1...1)) * hiss
            if vinyl {
                // Crackle: sparse decaying ticks, density and level from the HISS control.
                if Float.random(in: 0...1) < hiss * 0.12 { crackleHold = Float.random(in: -1...1) * hiss * 40 }
                n = n * 0.3 + crackleHold
                crackleHold *= 0.82
            }
            b.left[i] = (l + n) * out; b.right[i] = (r + n) * out
        }
    }
}

/// Audio-thread writer / UI reader for SCOPE: a fixed ring plus a copy under try-lock.
final class ScopeBuffer {
    static let size = 2048
    private var ring = [Float](repeating: 0, count: ScopeBuffer.size)
    private var pos = 0
    private let lock = RealtimeLock()
    @inline(__always) func push(_ x: Float) {
        guard lock.tryLock() else { return }
        ring[pos] = x; pos += 1; if pos >= ScopeBuffer.size { pos = 0 }
        lock.unlock()
    }
    /// Lissajous: L and R written together (L at even, R at odd), so a pair can never be
    /// split by a skipped write and the UI always reads matching samples.
    @inline(__always) func pushPair(_ l: Float, _ r: Float) {
        guard lock.tryLock() else { return }
        if pos & 1 == 1 { pos += 1; if pos >= ScopeBuffer.size { pos = 0 } }
        ring[pos] = l; ring[pos + 1] = r
        pos += 2; if pos >= ScopeBuffer.size { pos = 0 }
        lock.unlock()
    }
    /// Main thread: oldest → newest into `out` (must hold `size` floats).
    func copy(into out: inout [Float]) {
        lock.lock()
        for i in 0..<ScopeBuffer.size { var k = pos + i; if k >= ScopeBuffer.size { k -= ScopeBuffer.size }; out[i] = ring[k] }
        lock.unlock()
    }
}

final class ScopeModule: ModuleBase {
    enum I { static let mode = 0, source = 1, gain = 2 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.scope", displayName: "SCOPE", subtitle: "Oscilloscope / spectrum analyser", category: .utility,
        searchTags: ["scope", "oscilloscope", "spectrum", "analyser", "analyzer", "meter", "visual"],
        parameters: [.steps("scope.mode", label: "VIEW", names: ["WAVE", "SPECTRUM", "LISSAJOUS"], defaultIndex: 0),
                     .steps("scope.source", label: "SOURCE", names: ["L+R", "LEFT", "RIGHT", "SIDE"], defaultIndex: 0),
                     .db("scope.gain", "GAIN", -24, 24, 0)],
        dryWetIsCorrelated: true, make: { ScopeModule(descriptor: ScopeModule.descriptor) })
    /// WAVE / SPECTRUM: the chosen source, one sample after another. LISSAJOUS: L, R pairs.
    let bufferA = ScopeBuffer()
    override func render(_ b: StereoBlock) {
        let g = dbToLin(p(I.gain)), src = step(I.source), liss = step(I.mode) == 2
        for i in 0..<b.frames {
            let l = b.left[i], r = b.right[i]
            if liss { bufferA.pushPair(l * g, r * g); continue }
            let x: Float
            switch src { case 1: x = l; case 2: x = r; case 3: x = (l - r) * 0.5; default: x = (l + r) * 0.5 }
            bufferA.push(x * g)
        }
    }
}

final class VoxformModule: ModuleBase {
    enum I { static let formant = 0, mix = 1 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.voxform", displayName: "VOXFORM", subtitle: "Formant shifter (gender / size)", category: .pitch,
        searchTags: ["formant", "gender", "vocal", "character", "size", "voice"],
        parameters: [.num("voxform.formant", "FORMANT", -12, 12, 0), .pct("voxform.mix", "MIX", 100)],
        dryWetIsCorrelated: false, make: { VoxformModule(descriptor: VoxformModule.descriptor) })
    private var longL = GrainShifter(), longR = GrainShifter()
    private var shortL = GrainShifter(grainSeconds: 0.006), shortR = GrainShifter(grainSeconds: 0.006)
    override var latencySamples: Int { Int(sampleRate * 0.023) }
    override func setup() { longL.prepare(sampleRate: sampleRate); longR.prepare(sampleRate: sampleRate); shortL.prepare(sampleRate: sampleRate); shortR.prepare(sampleRate: sampleRate) }
    override func update() {
        let f = p(I.formant)
        // Long grains carry formants with the pitch; short grains move pitch alone. Net: formants only.
        longL.set(semitones: f); longR.set(semitones: f)
        shortL.set(semitones: -f); shortR.set(semitones: -f)
    }
    override func reset() { super.reset(); longL.reset(); longR.reset(); shortL.reset(); shortR.reset() }
    override func render(_ b: StereoBlock) {
        let mix = p(I.mix) / 100
        for i in 0..<b.frames {
            b.left[i] = lerp(b.left[i], shortL.process(longL.process(b.left[i])), mix)
            b.right[i] = lerp(b.right[i], shortR.process(longR.process(b.right[i])), mix)
        }
    }
}
