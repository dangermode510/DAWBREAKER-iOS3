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
    /// The tape path is a delay line whose read point WOW / FLUTTER swing either side of a
    /// centre. The centre only has to clear the widest swing (1.2 × 1.2 ms at full WOW), so
    /// REEL delays by about 1.5 ms (it was a fixed 256 samples, 5.3 ms at 48 kHz).
    override var latencySamples: Int { Int((sampleRate * ReelModule.maxSwingSeconds).rounded(.up)) + 2 }
    private static let maxSwingSeconds = 0.0012 * 1.2
    /// Hiss and crackle noise: a xorshift generator (the system random generator is slow and
    /// not meant for the audio thread). Same white noise.
    private var noiseState: UInt32 = 0x2545_F491
    @inline(__always) private func noise() -> Float {
        noiseState ^= noiseState << 13; noiseState ^= noiseState >> 17; noiseState ^= noiseState << 5
        return Float(Int32(bitPattern: noiseState)) * (1 / 2_147_483_648)
    }
    override func setup() {
        dl.prepare(maxSeconds: 0.02, sampleRate: sampleRate); dr.prepare(maxSeconds: 0.02, sampleRate: sampleRate)
        lfo.set(rateHz: 0.55, sampleRate: sampleRate); flutter.set(rateHz: 7.3, sampleRate: sampleRate)
        hissLP.setLowpass(frequency: 9000, sampleRate: sampleRate)
    }
    private var vinyl = false
    private var crackleHold: Float = 0
    private var driveRamp = GainRamp(), outRamp = GainRamp(), wowRamp = GainRamp(), hissRamp = GainRamp()
    /// Tape's transfer curve, aligned so −18 dBFS is the operating level: mostly third harmonic,
    /// about 0.25 % at the operating level and 3 % (the tape's maximum output level) about 11 dB
    /// above it, then a gradual squeeze toward full scale with no hard ceiling.
    @inline(__always) static func tape(_ x: Float) -> Float { x / (1 + 1.2 * x * x).squareRoot() }
    override func update() {
        let ips = max(0, min(2, step(I.speed)))
        vinyl = step(I.type) == 1
        driveRamp.set(dbToLin(p(I.drive))); outRamp.set(dbToLin(p(I.output)))
        wowRamp.set(Float(sampleRate) * 0.0012 * p(I.wow) / 100); hissRamp.set(p(I.hiss) / 100 * 0.004)
        dc.set(cornerHz: DCBlocker.lineHz, sampleRate: sampleRate); dc2.set(cornerHz: DCBlocker.lineHz, sampleRate: sampleRate)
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
    override func reset() {
        super.reset(); dl.reset(); dr.reset(); head.reset(); bump.reset(); hp.reset(); dc.reset(); dc2.reset()
        driveRamp.snap(); outRamp.snap(); wowRamp.snap(); hissRamp.snap()
    }
    override func render(_ b: StereoBlock) {
        // `read(d)` after `push` is d − 1 samples back: centre + 1 keeps the delay at `latencySamples`.
        let centre = Float(latencySamples + 1)
        driveRamp.begin(frames: b.frames); outRamp.begin(frames: b.frames); wowRamp.begin(frames: b.frames); hissRamp.begin(frames: b.frames)
        for i in 0..<b.frames {
            let drive = driveRamp.next(), out = outRamp.next(), depth = wowRamp.next(), hiss = hissRamp.next()
            // Flutter is a small share of the swing: a pro transport's few hundredths of a percent.
            let mod = centre + lfo.next() * depth + flutter.next() * depth * 0.06
            dl.push(b.left[i]); dr.push(b.right[i])
            var l = dl.read(mod) * drive, r = dr.read(mod) * drive
            l = bump.l.process(l); r = bump.r.process(r)
            l = dc.process(ReelModule.tape(l)); r = dc2.process(ReelModule.tape(r))
            l = head.l.process(hp.l.process(l)) / max(drive, 1); r = head.r.process(hp.r.process(r)) / max(drive, 1)
            var n = hissLP.process(noise()) * hiss
            if vinyl {
                // Crackle: sparse decaying ticks, density and level from the HISS control.
                if noise() * 0.5 + 0.5 < hiss * 0.12 { crackleHold = noise() * hiss * 40 }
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
        typeID: "danger.scope", displayName: "SCOPE", subtitle: "Oscilloscope / spectrum analyser", category: .metering,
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
        dryWetIsCorrelated: true, make: { VoxformModule(descriptor: VoxformModule.descriptor) })
    private var longL = GrainShifter(), longR = GrainShifter()
    private var shortL = GrainShifter(grainSeconds: 0.006), shortR = GrainShifter(grainSeconds: 0.006)
    /// Both shifters in series: the exact sum of their delays (it was rounded to 23 ms).
    override var latencySamples: Int { longL.latency + shortL.latency }
    // MIX blends the input back in, delayed to line up with the shifted signal (no comb).
    private let dryL = DelayLine(), dryR = DelayLine()
    override func setup() {
        longL.prepare(sampleRate: sampleRate); longR.prepare(sampleRate: sampleRate); shortL.prepare(sampleRate: sampleRate); shortR.prepare(sampleRate: sampleRate)
        dryL.prepare(maxSeconds: 0.05, sampleRate: sampleRate); dryR.prepare(maxSeconds: 0.05, sampleRate: sampleRate)
    }
    override func update() {
        let f = p(I.formant)
        // Long grains carry formants with the pitch; short grains move pitch alone. Net: formants only.
        longL.set(semitones: f); longR.set(semitones: f)
        shortL.set(semitones: -f); shortR.set(semitones: -f)
    }
    override func reset() { super.reset(); longL.reset(); longR.reset(); shortL.reset(); shortR.reset(); dryL.reset(); dryR.reset() }
    override func render(_ b: StereoBlock) {
        let mix = MixLaw.wet(p(I.mix) / 100)
        let dryDelay = latencySamples + 1       // read(d) after push is d − 1 back
        for i in 0..<b.frames {
            dryL.push(b.left[i]); dryR.push(b.right[i])
            b.left[i] = lerp(dryL.readInt(dryDelay), shortL.process(longL.process(b.left[i])), mix)
            b.right[i] = lerp(dryR.readInt(dryDelay), shortR.process(longR.process(b.right[i])), mix)
        }
    }
}
