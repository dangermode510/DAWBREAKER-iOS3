// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - REVERB modules of the new lineup
//
// The panels have no mix knob, so each reverb adds its wet signal to the dry one (an insert
// reverb on a channel); the rack's Dry/Wet still scales the whole effect, and at 0 % it is the
// clean input. None adds latency: the dry path is never delayed. All share `ReverbBase`: early
// reflections plus the eight-line FDN tail, a high cut and low cut on the wet signal, WIDTH
// (mid / side on the wet), and the OUTPUT level. Each module sets these from its own controls.

class ReverbBase: FXModule, SidechainReceiver {
    override var silentTailSeconds: Double { ReverbTiming.maxSeconds + 1.5 + 0.25 }
    let fdn = FDNReverb(), er = EarlyReflections()
    var erLevel = Glide(0.5), tailLevel = Glide(1), width = Glide(1), outG = Glide(1), wetGain = Glide(0.6)
    var stereo = Glide(1)
    private var hc = DAWStereoBiquad(), lc = DAWStereoBiquad()
    private var hcHz: Float = 0, lcHz: Float = 0
    private var wetPeak: Float = 0
    private var legacyPreDelay: Float = 0
    final func setPreDelay(_ samples: Float) { legacyPreDelay = samples; fdn.preDelay.target = samples }
    /// The rooms' output for the current stretch of the block: early left, right, tail left, right.
    private static let stretch = 256
    private let room = UnsafeMutablePointer<Float>.allocate(capacity: 4 * ReverbBase.stretch)
    deinit { room.deallocate() }
    /// Wet level in dB (for REVERB LEVEL meters); set each block.
    private(set) var wetDB: Float = -90
    /// Sizes allowed (× the FDN's base lengths).
    var maxSize: Double { 3 }
    final override func prepareFX() {
        fdn.prepare(sampleRate: sampleRate, maxSize: maxSize); er.prepare(sampleRate: sampleRate)
        hcHz = 0; lcHz = 0
        setHighCut(16000); setLowCut(20)
        prepareReverb()
    }
    func prepareReverb() {}
    override func reset() { super.reset(); fdn.reset(); er.reset(); hc.reset(); lc.reset(); resetReverb() }
    func resetReverb() {}
    final func setHighCut(_ hz: Float) {
        guard hz != hcHz else { return }
        hcHz = hz; hc.set(.lowpass, frequency: Double(min(hz, Float(sampleRate) * 0.45)), q: 0.6, sampleRate: sampleRate)
    }
    final func setLowCut(_ hz: Float) {
        guard hz != lcHz else { return }
        lcHz = hz; lc.set(.highpass, frequency: Double(hz), q: 0.6, sampleRate: sampleRate)
    }
    /// Set by `reconfigure()`: the render loop runs update() right after the current `shape`.
    private var reconfigurePending = false
    /// For `shape`: re-run update() at this sample (the render loop does it once `shape` returns).
    final func reconfigure() { reconfigurePending = true }
    /// True while `shape` may call `reconfigure()` (whose update() can retune the rooms mid-block):
    /// the rooms then run one sample ahead of `shape` instead of a stretch. Default: never.
    var mayReconfigure: Bool { false }
    /// Per-sample hook on the wet signal before the filters (gates, reverse windows). `dry` is the
    /// mono input. Default: nothing. Call `reconfigure()`, not update(), from here.
    @inline(__always) func shape(_ l: inout Float, _ r: inout Float, dry: Float) {}
    /// Per-block hook after rendering.
    func afterBlock() {}
    /// A wet signal made outside the rooms for this block (CONVEROOM's loaded impulse response),
    /// faded in by `externalAmount` in place of the early reflections and tail. Default none.
    func externalWet(_ b: StereoBlock) -> (left: UnsafePointer<Float>, right: UnsafePointer<Float>)? { nil }
    /// 0 = the rooms, 1 = `externalWet` (glides at the switch rate, about 5 ms).
    var externalAmount = Glide(0)

    final override func renderFX(_ b: StereoBlock) {
        fdn.preDelay.target = reverbReturn!.division == 0 ? legacyPreDelay : 0
        fdn.blockUpdate()
        var pk: Float = 0
        // The glides and filters are locals for the block (written back after), so the loop
        // never goes through this object's stored state.
        var erLevel = self.erLevel, tailLevel = self.tailLevel, width = self.width, stereo = self.stereo
        var wetGain = self.wetGain, outG = self.outG, hc = self.hc, lc = self.lc
        let fdn = self.fdn, er = self.er
        let outside = externalWet(b)
        var amount = externalAmount
        let earlyL = room, earlyR = room + Self.stretch, tailL = room + 2 * Self.stretch, tailR = room + 3 * Self.stretch
        var done = 0
        while done < b.frames {
            // The early reflections and the tail over the stretch in the native core (they hear
            // only the dry input), then the wet mix sample by sample.
            let len = min(mayReconfigure ? 1 : Self.stretch, b.frames - done)
            daw_room_run(&er.state, &fdn.state, b.left + done, b.right + done, earlyL, earlyR, tailL, tailR, len)
            for j in 0..<len {
                let i = done + j
                let xl = b.left[i], xr = b.right[i], m = (xl + xr) * 0.5
                let el = earlyL[j], eR = earlyR[j], tl = tailL[j], tr = tailR[j]
                let e = erLevel.next(), t = tailLevel.next()
                var wl = el * e + tl * t, wr = eR * e + tr * t
                if let outside {
                    let a = amount.next(Glide.switchRate)
                    wl += (outside.left[i] - wl) * a; wr += (outside.right[i] - wr) * a
                }
                shape(&wl, &wr, dry: m)
                if reconfigurePending {
                    // `shape` asked for update() here: run it on this object's state, then carry on.
                    reconfigurePending = false
                    self.erLevel = erLevel; self.tailLevel = tailLevel; self.width = width; self.stereo = stereo
                    self.wetGain = wetGain; self.outG = outG; self.hc = hc; self.lc = lc
                    update()
                    erLevel = self.erLevel; tailLevel = self.tailLevel; width = self.width; stereo = self.stereo
                    wetGain = self.wetGain; outG = self.outG; hc = self.hc; lc = self.lc
                }
                wl = hc.l.process(lc.l.process(wl)); wr = hc.r.process(lc.r.process(wr))
                // WIDTH on the wet: 0 = mono, 1 = as is, 2 = extra wide. STEREO off folds to mono.
                let w = width.next() * stereo.next(Glide.switchRate)
                let mid = (wl + wr) * 0.5, side = (wl - wr) * 0.5 * w
                wl = mid + side; wr = mid - side
                (wl, wr) = reverbWet(wl, wr, dryL: xl, dryR: xr, frame: i)
                let g = wetGain.next(), o = outG.next()
                pk = max(pk, abs(wl), abs(wr))
                b.left[i] = (xl + wl * g) * o
                b.right[i] = (xr + wr * g) * o
            }
            done += len
        }
        self.erLevel = erLevel; self.tailLevel = tailLevel; self.width = width; self.stereo = stereo
        self.wetGain = wetGain; self.outG = outG; self.hc = hc; self.lc = lc
        if outside != nil { externalAmount = amount }
        wetPeak = max(pk, wetPeak * 0.8)
        wetDB = linToDb(wetPeak)
        afterBlock()
    }
}

/// RT60 seconds from a 0…1 knob on a log scale.
@inline(__always) private func logScale(_ t: Float, _ lo: Float, _ hi: Float) -> Float { lo * powf(hi / lo, clampF(t, 0, 1)) }

// MARK: AMBIENCE — short, dense room ambience
//
// SIZE, DECAY (0.1 … 10 s), PRE DELAY, DIFFUSION, DAMPING, WIDTH. EARLY puts the weight on the
// first reflections (the sense of a room without a tail), TAIL on the decay. The meter reads the
// output; the lamp is the power light.

final class AmbienceModule: ReverbBase {
    enum I { static let size = 0, decay = 1, preDelay = 2, diffusion = 3, damping = 4, width = 5, mode = 6, output = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.ambience", displayName: "AMBIENCE", subtitle: "Short room ambience, early or tail",
        category: .reverb, searchTags: ["ambience", "room", "reverb", "early reflections", "short"],
        parameters: [.pct("am.size", "SIZE", 40), .num("am.decay", "DECAY", 0.1, 10, 0.8), .ms("am.predelay", "PRE DELAY", 0, 500, 5, log: false),
                     .pct("am.diffusion", "DIFFUSION", 70), .pct("am.damping", "DAMPING", 40), .pct("am.width", "WIDTH", 80),
                     .steps("am.mode", label: "EARLY / TAIL", names: ["EARLY", "TAIL"], defaultIndex: 1), .db("am.output", "OUTPUT", -24, 24, 0),
                     .bypass("am.bypass")] + ModuleReverbReturn.parameters("am", low: true, high: true),
        dryWetIsCorrelated: true, make: { AmbienceModule(descriptor: AmbienceModule.descriptor) })
    override func update() {
        let s = p(I.size) / 100
        fdn.size.target = 0.2 + s * 0.9; er.size.target = 0.4 + s * 1.6
        fdn.setDecay(rt60: p(I.decay), lowMultiplier: 1)
        setPreDelay(p(I.preDelay) / 1000 * Float(sampleRate))
        fdn.setDiffusion(p(I.diffusion) / 100); fdn.dampCoef = p(I.damping) / 100 * 0.85
        width.target = p(I.width) / 100 * 1.3
        let early = step(I.mode) == 0
        erLevel.target = early ? 0.9 : 0.35; tailLevel.target = early ? 0.35 : 1
        outG.target = dbToLin(p(I.output)); wetGain.target = 0.55
    }
}

// MARK: CONVEROOM — rooms with the character of measured spaces
//
// ROOM picks a space (its size, decay shape, early pattern and colour); SIZE scales it, DECAY sets
// the tail (0.1 … 60 s), EARLY LEVEL the first reflections, LOW CUT / HIGH CUT the wet tone.
// STEREO off folds the wet signal to mono. The window shows the room's name; the meter reads the
// output.
//
// IR LOAD opens the Files picker: the impulse response picked (any audio file; a stereo file plays
// left into left and right into right, a mono one both) is copied into the app (Documents/Impulses,
// so the song finds it again) and named on the slot (`RackSlot.impulseFile` / `impulseName`). The
// wet signal is then that impulse through `ZeroLatencyConvolver` (no delay, as the rooms), after
// PRE DELAY and before LOW CUT, HIGH CUT, STEREO and OUTPUT; SIZE, DECAY and EARLY LEVEL shape
// only the built-in rooms. The window shows the impulse's name; ‹ or › goes back to the rooms. Up
// to 6 s of impulse is played (a longer one fades out over its last 0.2 s); each is scaled so
// noise comes out of it as loud as it went in, then by the rooms' own wet level.
// Building: `useImpulse(file:)` (main thread) reads the file through `ConveroomModule.reader`
// (set on the iPad: Engine/ImpulseFiles.swift), makes the kernels once per file and rate
// (shared by every CONVEROOM), and hands a ready `ConveroomImpulse` over (`ImpulseDrop`); the
// audio thread takes it at the next block and fades from the rooms to it (or back) in 5 ms.

/// An impulse response ready to play: its kernels (shared), its own convolvers and block buffers.
/// Made on the main thread; the audio thread only processes it.
final class ConveroomImpulse {
    let file: String
    let convL = ZeroLatencyConvolver(), convR = ZeroLatencyConvolver()
    let capacity: Int
    let sendL: UnsafeMutablePointer<Float>, sendR: UnsafeMutablePointer<Float>
    let wetL: UnsafeMutablePointer<Float>, wetR: UnsafeMutablePointer<Float>

    init(file: String, left: ZeroLatencyKernel, right: ZeroLatencyKernel, maximumFrames: Int) {
        self.file = file
        let cap = max(maximumFrames, 4096)
        capacity = cap
        func zeros() -> UnsafeMutablePointer<Float> {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: cap); p.initialize(repeating: 0, count: cap); return p
        }
        sendL = zeros(); sendR = zeros(); wetL = zeros(); wetR = zeros()
        convL.prepare(kernels: [left], maximumFrames: 1024); convL.use(left)
        convR.prepare(kernels: [right], maximumFrames: 1024); convR.use(right)
    }
    deinit { sendL.deallocate(); sendR.deallocate(); wetL.deallocate(); wetR.deallocate() }
}

/// Main thread → audio thread: the impulse to play (nil = the rooms). The main side keeps the
/// last few handed over, so the audio thread never lets go of the last reference to one.
final class ImpulseDrop {
    private let lock = RealtimeLock()
    private var pending: ConveroomImpulse?
    private var version = 0, seen = 0
    private var retained: [ConveroomImpulse] = []

    func hand(_ impulse: ConveroomImpulse?) {
        lock.lock(); pending = impulse; version &+= 1; lock.unlock()
        if let impulse { retained.append(impulse) }
        if retained.count > 4 { retained.removeFirst(retained.count - 4) }
    }

    /// Audio thread: `changed` when something new was handed (then `impulse` is it).
    @inline(__always) func take() -> (changed: Bool, impulse: ConveroomImpulse?) {
        guard lock.tryLock() else { return (false, nil) }
        defer { lock.unlock() }
        guard version != seen else { return (false, nil) }
        seen = version
        return (true, pending)
    }
}

final class ConveroomModule: ReverbBase {
    override var silentTailSeconds: Double { super.silentTailSeconds + Self.maxImpulseSeconds }
    enum I { static let room = 0, size = 1, preDelay = 2, decay = 3, early = 4, lowCut = 5, highCut = 6, output = 7, stereo = 8, bypass = 9 }
    override var bypassIndex: Int? { I.bypass }
    static let rooms = ["Small Room", "Large Hall", "Chamber", "Plate", "Church", "Studio A", "Arena", "Vocal Booth"]
    // (size, decay ×, damping, diffusion, early)
    static let voice: [(Float, Float, Float, Float, Float)] = [
        (0.45, 0.5, 0.35, 0.7, 0.8), (1.6, 1.4, 0.3, 0.8, 0.4), (0.9, 1.0, 0.5, 0.75, 0.6), (0.7, 1.1, 0.1, 0.95, 0.15),
        (2.2, 2.0, 0.4, 0.8, 0.35), (0.6, 0.7, 0.45, 0.6, 0.7), (2.8, 1.6, 0.5, 0.7, 0.5), (0.25, 0.3, 0.6, 0.5, 0.9)]
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.converoom", displayName: "CONVEROOM", subtitle: "Rooms with the character of measured spaces",
        category: .reverb, searchTags: ["convolution", "room", "hall", "ir", "reverb", "space"],
        parameters: [.steps("cr.room", label: "ROOM", names: ConveroomModule.rooms, defaultIndex: 1), .num("cr.size", "SIZE", 0.1, 10, 1),
                     .ms("cr.predelay", "PRE DELAY", 0, 300, 10, log: false), .num("cr.decay", "DECAY", 0.1, 60, 2.5),
                     .db("cr.early", "EARLY LEVEL", -24, 6, 0), .hz("cr.lowcut", "LOW CUT", 20, 1000, 40), .hz("cr.highcut", "HIGH CUT", 5000, 20000, 14000),
                     .db("cr.output", "OUTPUT", -24, 12, 0), .toggle("cr.stereo", label: "STEREO", defaultOn: true), .bypass("cr.bypass")] + ModuleReverbReturn.parameters("cr", low: false, high: false),
        dryWetIsCorrelated: true, make: { ConveroomModule(descriptor: ConveroomModule.descriptor) })
    /// The longest impulse played, seconds, and the fade over its end when one is cut.
    static let maxImpulseSeconds = 6.0, cutFadeSeconds = 0.2
    /// Reads an impulse file (a name in the app's Impulses folder) as left and right at a rate.
    /// Set on the iPad (Engine/ImpulseFiles.swift); nil in the Linux checks, which hand kernels in.
    static var reader: ((String, Double) -> (left: [Float], right: [Float])?)?
    private static let kernelLock = NSLock()
    private static var kernelCache: [String: (left: ZeroLatencyKernel, right: ZeroLatencyKernel)] = [:]

    /// The impulse as played: at most `maxImpulseSeconds` (faded over its last `cutFadeSeconds`
    /// when cut), scaled so white noise comes out as loud as it goes in (energy 1 per side).
    static func shaped(_ left: [Float], _ right: [Float], sampleRate: Double) -> (left: [Float], right: [Float]) {
        let limit = Int(maxImpulseSeconds * sampleRate)
        func cut(_ x: [Float]) -> [Float] {
            guard x.count > limit else { return x }
            var y = Array(x[0..<limit])
            let fade = Int(cutFadeSeconds * sampleRate)
            for i in 0..<fade { y[limit - fade + i] *= Float(fade - i) / Float(fade) }
            return y
        }
        let l = cut(left), r = cut(right.isEmpty ? left : right)
        var energy: Float = 0
        for v in l { energy += v * v }
        for v in r { energy += v * v }
        let g = energy > 1e-12 ? 1 / sqrtf(energy / 2) : 0
        return (l.map { $0 * g }, r.map { $0 * g })
    }

    /// Kernels for an impulse at a rate, made once and shared by every CONVEROOM.
    static func kernels(file: String, sampleRate: Double, read: () -> (left: [Float], right: [Float])?) -> (left: ZeroLatencyKernel, right: ZeroLatencyKernel)? {
        let key = "\(file)@\(Int(sampleRate))"
        kernelLock.lock(); defer { kernelLock.unlock() }
        if let k = kernelCache[key] { return k }
        guard let raw = read(), !raw.left.isEmpty else { return nil }
        let ir = shaped(raw.left, raw.right, sampleRate: sampleRate)
        let left = ZeroLatencyKernel(impulse: ir.left)
        let right = ir.left == ir.right ? left : ZeroLatencyKernel(impulse: ir.right)
        kernelCache[key] = (left, right)
        return (left, right)
    }

    private let drop = ImpulseDrop()
    /// Main side: the file handed over (nil = the rooms) and the rate it was built for.
    private(set) var impulseFile: String?
    private var builtRate = 0.0
    /// Audio side: the impulse playing (kept while fading back to the rooms).
    private var impulse: ConveroomImpulse?
    private let pre = DelayLine(), preR = DelayLine()
    private var tapL = CrossfadeTap(), tapR = CrossfadeTap()

    /// Main thread: play the impulse in `file` (a name in the Impulses folder), or the rooms
    /// (nil). Builds only when the file or the rate changed; a file that can't be read plays
    /// the rooms.
    func useImpulse(file: String?) {
        guard file != impulseFile || (file != nil && builtRate != sampleRate) else { return }
        impulseFile = file
        builtRate = sampleRate
        guard let file, sampleRate > 0, let reader = Self.reader,
              let k = Self.kernels(file: file, sampleRate: sampleRate, read: { reader(file, sampleRate) }) else {
            drop.hand(nil); return
        }
        drop.hand(ConveroomImpulse(file: file, left: k.left, right: k.right, maximumFrames: maximumFrames))
    }

    /// Main thread: play these kernels (the checks; the app goes through `useImpulse`).
    func useKernels(_ k: (left: ZeroLatencyKernel, right: ZeroLatencyKernel), name: String) {
        impulseFile = name; builtRate = sampleRate
        drop.hand(ConveroomImpulse(file: name, left: k.left, right: k.right, maximumFrames: maximumFrames))
    }

    override func prepareReverb() {
        pre.prepare(maxSeconds: 0.32, sampleRate: sampleRate); preR.prepare(maxSeconds: 0.32, sampleRate: sampleRate)
        tapL.snap(); tapR.snap()
        // A new rate (or block size): build the impulse again for it.
        if let file = impulseFile, builtRate != sampleRate || (impulse?.capacity ?? Int.max) < maximumFrames {
            impulseFile = nil
            useImpulse(file: file)
        }
    }

    override func resetReverb() {
        pre.reset(); preR.reset(); tapL.snap(); tapR.snap()
        impulse?.convL.reset(); impulse?.convR.reset()
    }

    override func externalWet(_ b: StereoBlock) -> (left: UnsafePointer<Float>, right: UnsafePointer<Float>)? {
        let handed = drop.take()
        if handed.changed {
            if let next = handed.impulse {
                // A new impulse starts from silence (the old one's tail stops).
                next.convL.reset(); next.convR.reset()
                impulse = next
                externalAmount.target = 1
            } else {
                externalAmount.target = 0
            }
        }
        guard let imp = impulse, b.frames <= imp.capacity else { return nil }
        if externalAmount.target == 0 && externalAmount.value < 1e-4 {
            impulse = nil; externalAmount.value = 0
            return nil
        }
        // PRE DELAY before the impulse (`read(d)` after `push` is d − 1 back: +1 makes it exact).
        let pd = (reverbReturn!.division == 0 ? p(I.preDelay) / 1000 * Float(sampleRate) : 0) + 1
        tapL.set(pd, sampleRate: sampleRate); tapR.set(pd, sampleRate: sampleRate)
        for i in 0..<b.frames {
            pre.push(b.left[i]); preR.push(b.right[i])
            imp.sendL[i] = tapL.read(pre, sampleRate: sampleRate); imp.sendR[i] = tapR.read(preR, sampleRate: sampleRate)
        }
        imp.convL.process(imp.sendL, imp.wetL, count: b.frames)
        imp.convR.process(imp.sendR, imp.wetR, count: b.frames)
        return (UnsafePointer(imp.wetL), UnsafePointer(imp.wetR))
    }

    override func update() {
        let v = Self.voice[min(Self.voice.count - 1, max(0, step(I.room)))]
        let sz = min(3, v.0 * powf(p(I.size), 0.5))
        fdn.size.target = max(0.15, sz); er.size.target = 0.5 + sz * 1.3
        fdn.setDecay(rt60: min(60, p(I.decay) * v.1), lowMultiplier: 1.1)
        fdn.dampCoef = v.2; fdn.setDiffusion(v.3)
        setPreDelay(p(I.preDelay) / 1000 * Float(sampleRate))
        erLevel.target = v.4 * dbToLin(p(I.early)); tailLevel.target = 1
        setLowCut(p(I.lowCut)); setHighCut(p(I.highCut))
        stereo.target = on(I.stereo) ? 1 : 0; width.target = 1
        outG.target = dbToLin(p(I.output)); wetGain.target = 0.5
    }
}

// MARK: DIGITAL REVERB — digital studio reverbs
//
// Eight algorithms: CHAMBER, ROOM, PLATE, HALL, AMBIENCE, NON-LIN (a dense burst that stops
// dead), GATED (the tail follows the input and shuts), REVERSE (each burst swells in backwards).
// DECAY 0.2 … 16 s (or tapped: TAP sets it to the time between two presses), PRE DELAY,
// DIFFUSION, MOD RATE / DEPTH (chorus in the tail), HIGH CUT. FREEZE holds the tail forever.
// The display shows the algorithm and the decay; a new algorithm fades in (no clicks).

final class DigitalReverbModule: ReverbBase {
    override var silentTailSeconds: Double { super.silentTailSeconds + 4 }
    enum I { static let algorithm = 0, decay = 1, preDelay = 2, diffusion = 3, modRate = 4, modDepth = 5, highCut = 6, output = 7, freeze = 8, tap = 9, bypass = 10 }
    override var bypassIndex: Int? { I.bypass }
    static let algorithms = ["CHAMBER", "ROOM", "PLATE", "HALL", "AMBIENCE", "NON-LIN", "GATED", "REVERSE"]
    // (size, damping, diffusion, early)
    private static let voice: [(Float, Float, Float, Float)] = [
        (0.9, 0.45, 0.75, 0.5), (0.55, 0.4, 0.65, 0.7), (0.7, 0.08, 0.95, 0.1), (1.7, 0.3, 0.8, 0.35),
        (0.3, 0.5, 0.6, 0.9), (0.8, 0.2, 0.9, 0.3), (0.8, 0.25, 0.9, 0.3), (1.0, 0.25, 0.85, 0)]
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.digireverb", displayName: "DIGITAL REVERB", subtitle: "Digital studio reverbs",
        category: .reverb, searchTags: ["reverb", "hall", "plate", "gated", "non-lin", "reverse", "digital"],
        parameters: [.steps("dr.algorithm", label: "ALGORITHM", names: DigitalReverbModule.algorithms, defaultIndex: 3),
                     .num("dr.decay", "DECAY", 0.2, 16, 2.4), .ms("dr.predelay", "PRE DELAY", 0, 320, 20, log: false),
                     .pct("dr.diffusion", "DIFFUSION", 75), .hz("dr.modrate", "MOD RATE", 0.1, 10, 0.8), .pct("dr.moddepth", "MOD DEPTH", 30),
                     .hz("dr.highcut", "HIGH CUT", 2500, 20000, 9000), .db("dr.output", "OUTPUT", -24, 6, 0),
                     .toggle("dr.freeze", label: "FREEZE"), .toggle("dr.tap", label: "TAP"), .bypass("dr.bypass")] + ModuleReverbReturn.parameters("dr", low: true, high: false),
        dryWetIsCorrelated: true, make: { DigitalReverbModule(descriptor: DigitalReverbModule.descriptor) })
    private var rev = ReverseReader()
    deinit { rev.free() }
    private var gateEnv = DAWEnvelopeFollower()
    private var algo = 3, shown = 3, swap = Glide(1)
    private var tap = TapTempo(), tapDecay: Float = 0, knobAtTap: Float = 0
    private var burst: Float = 0, burstLeft = 0, decaySec: Float = 2.4, gate = Glide(0)
    override func prepareReverb() { rev.prepare(maxSeconds: 2, sampleRate: sampleRate); gateEnv.set(attack: 0.001, release: 0.08, sampleRate: sampleRate) }
    override func resetReverb() { rev.reset(); gateEnv.reset() }
    override func update() {
        if tap.check(p(I.tap) >= 0.5 ? 1 : 0, sampleRate: sampleRate) { tapDecay = Float(min(16, max(0.2, tap.seconds))); knobAtTap = p(I.decay) }
        if tapDecay > 0 && abs(p(I.decay) - knobAtTap) > 0.05 { tapDecay = 0 }
        decaySec = tapDecay > 0 ? tapDecay : p(I.decay)
        algo = min(7, max(0, step(I.algorithm)))
        // A new algorithm: fade the wet out, switch while silent, fade back in.
        swap.target = algo == shown ? 1 : 0
        let v = Self.voice[shown]
        fdn.size.target = v.0; er.size.target = 0.5 + v.0
        let shortAlgo = shown >= 5
        fdn.setDecay(rt60: shortAlgo ? max(1.5, decaySec * 2) : decaySec, lowMultiplier: 1)
        fdn.dampCoef = v.1; fdn.setDiffusion(v.2 * (0.5 + p(I.diffusion) / 200))
        setPreDelay(p(I.preDelay) / 1000 * Float(sampleRate))
        fdn.modRate = p(I.modRate); fdn.modDepth = p(I.modDepth) / 100 * 12
        fdn.freeze = on(I.freeze)
        rev.lengthTarget = min(2, decaySec * 0.5) * Float(sampleRate); rev.fade = 0.15
        erLevel.target = v.3; tailLevel.target = 1
        setHighCut(p(I.highCut)); width.target = 1
        outG.target = dbToLin(p(I.output)); wetGain.target = 0.55
    }
    /// An algorithm change switches the rooms from `shape` once the wet has faded out.
    override var mayReconfigure: Bool { algo != shown }
    @inline(__always) override func shape(_ l: inout Float, _ r: inout Float, dry: Float) {
        let s = swap.next(0.004)
        if s < 0.0005 && algo != shown { shown = algo; burstLeft = 0; reconfigure() }   // silent now: switch
        switch shown {
        case 5:     // NON-LIN: an onset opens a flat-topped burst for the decay time, then it stops dead.
            let e = gateEnv.process(dry)
            if e > 0.05 && burstLeft <= 0 { burstLeft = Int(decaySec * 0.35 * Float(sampleRate)) }
            if burstLeft > 0 { burstLeft -= 1 }
            let g = gate.next(burstLeft > 0 ? 0.01 : 0.004)
            gate.target = burstLeft > 0 ? 1 : 0
            l *= g * 1.4; r *= g * 1.4
        case 6:     // GATED: the tail is open while the input is.
            let e = gateEnv.process(dry)
            gate.target = e > 0.03 ? 1 : 0
            let g = gate.next(0.003)
            l *= g * 1.4; r *= g * 1.4
        case 7:     // REVERSE: the reverb played backwards in windows.
            let m = rev.process((l + r) * 0.5, frozen: fdn.freeze)
            l = m; r = m
        default: break
        }
        l *= s; r *= s
    }
    override func afterBlock() { readoutValue = decaySec }   // the display's seconds
}

// MARK: DIRECT — early reflections
//
// The first reflections only, no tail: DELAY L / R (0 … 100 ms) and LEVEL L / R for the two
// walls, DIFFUSION (how smeared each reflection is), WIDTH. LINK makes the right follow the left;
// POLARITY flips the right reflection. Each lamp lights with its switch; the meter reads OUTPUT.

final class DirectModule: FXModule, SidechainReceiver {
    override var silentTailSeconds: Double { ReverbTiming.maxSeconds + 1.5 + 0.25 }
    enum I { static let delayL = 0, delayR = 1, levelL = 2, levelR = 3, diffusion = 4, width = 5, link = 6, polarity = 7, output = 8, bypass = 9 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.direct", displayName: "DIRECT", subtitle: "Early reflections, two walls",
        category: .reverb, searchTags: ["early reflections", "room", "haas", "space", "short"],
        parameters: [.ms("di.delayl", "DELAY L", 0, 100, 12, log: false), .ms("di.delayr", "DELAY R", 0, 100, 17, log: false),
                     .db("di.levell", "LEVEL L", -60, 6, -6), .db("di.levelr", "LEVEL R", -60, 6, -6),
                     .pct("di.diffusion", "DIFFUSION", 40), .pct("di.width", "WIDTH", 60),
                     .toggle("di.link", label: "LINK"), .toggle("di.polarity", label: "POLARITY"), .db("di.output", "OUTPUT", -60, 6, 0),
                     .bypass("di.bypass")] + ModuleReverbReturn.parameters("di", low: true, high: true),
        dryWetIsCorrelated: true, make: { DirectModule(descriptor: DirectModule.descriptor) })
    private let dl = DelayLine(), dr = DelayLine()
    private let apL = AllpassFilter(), apR = AllpassFilter(), apL2 = AllpassFilter(), apR2 = AllpassFilter()
    private var tL = Glide(500), tR = Glide(800), gL = Glide(0.5), gR = Glide(0.5), diff = Glide(0.4), width = Glide(0.6), pol = Glide(1), outG = Glide(1)
    override func prepareFX() {
        dl.prepare(maxSeconds: 0.11, sampleRate: sampleRate); dr.prepare(maxSeconds: 0.11, sampleRate: sampleRate)
        apL.prepare(length: Int(0.0031 * sampleRate)); apR.prepare(length: Int(0.0037 * sampleRate))
        apL2.prepare(length: Int(0.0013 * sampleRate)); apR2.prepare(length: Int(0.0017 * sampleRate))
    }
    override func reset() { super.reset(); dl.reset(); dr.reset(); apL.reset(); apR.reset(); apL2.reset(); apR2.reset() }
    override func update() {
        let fs = Float(sampleRate), link = on(I.link)
        tL.target = max(1, p(I.delayL) / 1000 * fs)
        tR.target = max(1, (link ? p(I.delayL) : p(I.delayR)) / 1000 * fs)
        gL.target = p(I.levelL) <= -59.5 ? 0 : dbToLin(p(I.levelL))
        let lr = link ? p(I.levelL) : p(I.levelR)
        gR.target = lr <= -59.5 ? 0 : dbToLin(lr)
        diff.target = p(I.diffusion) / 100; width.target = p(I.width) / 100
        pol.target = on(I.polarity) ? -1 : 1
        outG.target = p(I.output) <= -59.5 ? 0 : dbToLin(p(I.output))
    }
    override func renderFX(_ b: StereoBlock) {
        for i in 0..<b.frames {
            let xl = b.left[i], xr = b.right[i]
            dl.push(xl); dr.push(xr)
            let d = diff.next(), w = width.next()
            apL.feedback = d * 0.6; apR.feedback = d * 0.6; apL2.feedback = d * 0.5; apR2.feedback = d * 0.5
            // Each wall reflects the far side more as WIDTH grows (the sound crosses the room).
            let rl = dl.read(tL.next(0.002)), rr = dr.read(tR.next(0.002))
            var el = rl * (1 - w * 0.5) + rr * w * 0.5, er = rr * (1 - w * 0.5) + rl * w * 0.5
            el += (apL2.process(apL.process(el)) - el) * d
            er += (apR2.process(apR.process(er)) - er) * d
            let g = outG.next()
            let (wl, wr) = reverbWet(el * gL.next(), er * gR.next() * pol.next(Glide.switchRate), dryL: xl, dryR: xr, frame: i)
            b.left[i] = (xl + wl) * g
            b.right[i] = (xr + wr) * g
        }
    }
}

// MARK: GATED REVERB — the classic gated drum reverb
//
// A dense reverb (SIZE, PRE DELAY, DIFFUSION) cut by a gate: THRESHOLD opens it from the input,
// HOLD keeps it open, RELEASE closes it. TRIGGER on: each hit opens the gate for GATE TIME (plus
// HOLD) however long the sound is. REVERSE: the gated burst swells up instead of starting full.
// The GATE lamp lights while the gate is open; the meter reads the reverb.

final class GatedReverbModule: ReverbBase {
    enum I { static let size = 0, gateTime = 1, preDelay = 2, threshold = 3, hold = 4, release = 5, diffusion = 6, output = 7, trigger = 8, reverse = 9, bypass = 10 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.gatedreverb", displayName: "GATED REVERB", subtitle: "The classic gated drum reverb",
        category: .reverb, searchTags: ["gated", "reverb", "drums", "80s", "snare", "nonlinear"],
        parameters: [.num("gr.size", "SIZE", 0.2, 5, 1), .ms("gr.gatetime", "GATE TIME", 5, 200, 50), .ms("gr.predelay", "PRE DELAY", 0, 160, 10, log: false),
                     .db("gr.threshold", "THRESHOLD", -60, -10, -30), .ms("gr.hold", "HOLD", 10, 500, 120), .ms("gr.release", "RELEASE", 20, 1000, 80),
                     .num("gr.diffusion", "DIFFUSION", 0, 1, 0.8), .db("gr.output", "OUTPUT", -24, 12, 0),
                     .toggle("gr.trigger", label: "TRIGGER"), .toggle("gr.reverse", label: "REVERSE"), .bypass("gr.bypass")] + ModuleReverbReturn.parameters("gr", low: true, high: true),
        dryWetIsCorrelated: true, make: { GatedReverbModule(descriptor: GatedReverbModule.descriptor) })
    private var det = DAWEnvelopeFollower()
    private var thr: Float = 0.03, holdS = 0, gateS = 0, left = 0, relK: Float = 0.001, trig = false, rev = false
    private var g: Float = 0, ramp: Float = 0, wasOver = false
    override func prepareReverb() { det.set(attack: 0.0005, release: 0.03, sampleRate: sampleRate) }
    override func resetReverb() { det.reset(); g = 0; left = 0 }
    override func update() {
        let fs = Float(sampleRate)
        fdn.size.target = min(3, max(0.15, p(I.size) * 0.6)); er.size.target = 0.6 + p(I.size) * 0.4
        fdn.setDecay(rt60: 3, lowMultiplier: 1); fdn.dampCoef = 0.2
        fdn.setDiffusion(p(I.diffusion)); setPreDelay(p(I.preDelay) / 1000 * fs)
        thr = dbToLin(p(I.threshold))
        holdS = Int(p(I.hold) / 1000 * fs); gateS = Int(p(I.gateTime) / 1000 * fs)
        relK = 1 - expf(-1 / (max(0.02, p(I.release) / 1000) * fs / 4))
        trig = on(I.trigger); rev = on(I.reverse)
        erLevel.target = 0.4; tailLevel.target = 1; width.target = 1
        outG.target = dbToLin(p(I.output)); wetGain.target = 0.3
    }
    @inline(__always) override func shape(_ l: inout Float, _ r: inout Float, dry: Float) {
        let e = det.process(dry)
        let over = e > thr
        if trig {
            if over && !wasOver { left = gateS + holdS; ramp = 0 }      // a new hit
        } else if over { left = max(left, holdS); if g < 0.01 { ramp = 0 } }
        wasOver = over
        let open = left > 0
        if left > 0 { left -= 1 }
        // Opening takes about 1 ms (no click); closing follows RELEASE.
        g += ((open ? 1 : 0) - g) * (open ? 0.02 : relK)
        // REVERSE: the open gate rises across the gate time instead of starting full.
        var shapeG = g
        if rev { ramp = min(1, ramp + 1 / Float(max(1, gateS + holdS))); shapeG *= ramp * ramp }
        l *= shapeG; r *= shapeG
    }
    override func afterBlock() { readoutValue = g - 0.5 }     // > 0 while the gate is open: the GATE lamp
}

// MARK: HALL REVERB — a large concert hall
//
// SIZE, DECAY, PRE DELAY, DIFFUSION, LOW DECAY (the bass rings longer or shorter than the mids),
// HIGH DAMP, WIDTH, OUTPUT. FREEZE holds the hall's sound forever (the lamp lights). The meter
// reads the output; OFF / ON puts the reverb in.

final class HallReverbModule: ReverbBase {
    enum I { static let size = 0, decay = 1, preDelay = 2, diffusion = 3, lowDecay = 4, highDamp = 5, width = 6, output = 7, freeze = 8, bypass = 9 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.hallreverb", displayName: "HALL REVERB", subtitle: "Large concert hall with freeze",
        category: .reverb, searchTags: ["hall", "reverb", "concert", "large", "freeze", "orchestral"],
        parameters: [.pct("hr.size", "SIZE", 60), .pct("hr.decay", "DECAY", 50), .pct("hr.predelay", "PRE DELAY", 20), .pct("hr.diffusion", "DIFFUSION", 80),
                     .pct("hr.lowdecay", "LOW DECAY", 50), .pct("hr.highdamp", "HIGH DAMP", 40), .pct("hr.width", "WIDTH", 80),
                     .pct("hr.output", "OUTPUT", 70), .toggle("hr.freeze", label: "FREEZE"), .bypass("hr.bypass")] + ModuleReverbReturn.parameters("hr", low: true, high: true),
        dryWetIsCorrelated: true, make: { HallReverbModule(descriptor: HallReverbModule.descriptor) })
    override func update() {
        let s = p(I.size) / 100
        fdn.size.target = 1 + s * 2; er.size.target = 1.5 + s * 2.5
        fdn.setDecay(rt60: logScale(p(I.decay) / 100, 0.8, 12), lowMultiplier: 0.5 + p(I.lowDecay) / 100 * 1.5)
        setPreDelay(p(I.preDelay) / 100 * 0.2 * Float(sampleRate))
        fdn.setDiffusion(p(I.diffusion) / 100); fdn.dampCoef = p(I.highDamp) / 100 * 0.85
        fdn.modDepth = 6; fdn.modRate = 0.4
        fdn.freeze = on(I.freeze)
        width.target = p(I.width) / 100 * 1.4; erLevel.target = 0.25; tailLevel.target = 1
        outG.target = p(I.output) / 70; wetGain.target = 0.55
    }
}

// MARK: INVERSE — reverse reverb
//
// The input's reverb, played backwards: each sound swells up out of nothing over RISE TIME
// (1 ms … 5 s; SYNC snaps it to a note value) from a reverb of TAIL length, SIZE and PRE DELAY.
// DIFFUSION, HIGH CUT, WIDTH, OUTPUT. HOLD freezes what is playing. The two levers switch MOD
// (chorus in the tail, amount on the knob below) and DAMP (darker tail, amount below) in.

final class InverseModule: ReverbBase {
    enum I { static let rise = 0, tail = 1, preDelay = 2, size = 3, diffusion = 4, highCut = 5, width = 6, output = 7,
                    sync = 8, hold = 9, modOn = 10, mod = 11, dampOn = 12, damp = 13, bypass = 14 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.inverse", displayName: "INVERSE", subtitle: "Reverse reverb: sounds swell in backwards",
        category: .reverb, searchTags: ["reverse", "inverse", "reverb", "swell", "backwards"],
        parameters: [.ms("iv.rise", "RISE TIME", 1, 5000, 400), .num("iv.tail", "TAIL", 0.05, 30, 2), .ms("iv.predelay", "PRE DELAY", 0, 500, 0, log: false),
                     .pct("iv.size", "SIZE", 100, 10, 200), .pct("iv.diffusion", "DIFFUSION", 70), .hz("iv.highcut", "HIGH CUT", 1000, 20000, 10000),
                     .pct("iv.width", "WIDTH", 100, 0, 200), .db("iv.output", "OUTPUT", -24, 24, 0),
                     .toggle("iv.sync", label: "SYNC"), .toggle("iv.hold", label: "HOLD"),
                     .toggle("iv.modon", label: "MOD"), .pct("iv.mod", "MOD", 30), .toggle("iv.dampon", label: "DAMP"), .pct("iv.damp", "DAMP", 40),
                     .bypass("iv.bypass")] + ModuleReverbReturn.parameters("iv", low: true, high: false),
        dryWetIsCorrelated: true, make: { InverseModule(descriptor: InverseModule.descriptor) })
    private var rl = ReverseReader(), rr = ReverseReader()
    deinit { rl.free(); rr.free() }
    private var hold = false
    /// The longest rise: the rack keeps it awake this long after the input stops.
    override var silentTailSeconds: Double { 10.2 + ReverbTiming.maxSeconds + 1.5 }
    override func prepareReverb() { rl.prepare(maxSeconds: 5.1, sampleRate: sampleRate); rr.prepare(maxSeconds: 5.1, sampleRate: sampleRate) }
    override func resetReverb() { rl.reset(); rr.reset() }
    override func update() {
        var rise = Double(p(I.rise)) / 1000
        if on(I.sync) {
            // The nearest note value (1/64 … 1/1) at the host tempo.
            var best = 0, err = Double.infinity
            for i in 0..<NoteValues.beats.count { let e = abs(log(NoteValues.seconds(i) / rise)); if e < err { err = e; best = i } }
            rise = NoteValues.seconds(best)
        }
        let len = Float(min(5, max(0.01, rise)) * sampleRate)
        rl.lengthTarget = len; rr.lengthTarget = len; rl.fade = 0.12; rr.fade = 0.12
        fdn.size.target = min(3, p(I.size) / 100 * 1.3); er.size.target = 1
        fdn.setDecay(rt60: p(I.tail), lowMultiplier: 1)
        setPreDelay(p(I.preDelay) / 1000 * Float(sampleRate))
        fdn.setDiffusion(p(I.diffusion) / 100)
        fdn.modDepth = on(I.modOn) ? p(I.mod) / 100 * 16 : 0; fdn.modRate = 0.7
        fdn.dampCoef = on(I.dampOn) ? p(I.damp) / 100 * 0.85 : 0.05
        hold = on(I.hold); fdn.freeze = hold
        setHighCut(p(I.highCut)); width.target = p(I.width) / 100
        erLevel.target = 0; tailLevel.target = 1
        outG.target = dbToLin(p(I.output)); wetGain.target = 0.8
    }
    @inline(__always) override func shape(_ l: inout Float, _ r: inout Float, dry: Float) {
        l = rl.process(l, frozen: hold); r = rr.process(r, frozen: hold)
    }
    override func afterBlock() { readoutValue = rl.progress }
}

// MARK: ROOM REVERB — rooms A, B and C
//
// ROOM A (small, bright), B (medium, wood) or C (large, live). SIZE, DECAY, PRE DELAY, DIFFUSION,
// EARLY LEVEL, HIGH DAMP, WIDTH, OUTPUT. The meter reads the reverb's own level.

final class RoomReverbModule: ReverbBase {
    enum I { static let size = 0, decay = 1, preDelay = 2, diffusion = 3, early = 4, highDamp = 5, width = 6, output = 7, room = 8, bypass = 9 }
    override var bypassIndex: Int? { I.bypass }
    static let voice: [(Float, Float, Float)] = [(0.4, 0.15, 0.7), (0.7, 0.35, 0.8), (1.1, 0.25, 0.9)]   // size, damping, decay ×
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.roomreverb", displayName: "ROOM REVERB", subtitle: "Three rooms: small, medium and large",
        category: .reverb, searchTags: ["room", "reverb", "drums", "small", "live room"],
        parameters: [.pct("rr.size", "SIZE", 50), .pct("rr.decay", "DECAY", 50), .ms("rr.predelay", "PRE DELAY", 0, 100, 10, log: false),
                     .pct("rr.diffusion", "DIFFUSION", 70), .db("rr.early", "EARLY LEVEL", -24, 24, 0), .pct("rr.highdamp", "HIGH DAMP", 40),
                     .pct("rr.width", "WIDTH", 80), .db("rr.output", "OUTPUT", -24, 24, 0),
                     .steps("rr.room", label: "ROOM", names: ["A", "B", "C"], defaultIndex: 1), .bypass("rr.bypass")] + ModuleReverbReturn.parameters("rr", low: true, high: true),
        dryWetIsCorrelated: true, make: { RoomReverbModule(descriptor: RoomReverbModule.descriptor) })
    override func update() {
        let v = Self.voice[min(2, max(0, step(I.room)))], s = p(I.size) / 100
        fdn.size.target = v.0 * (0.5 + s); er.size.target = 0.5 + v.0 * (1 + s * 2)
        fdn.setDecay(rt60: logScale(p(I.decay) / 100, 0.2, 4) * v.2, lowMultiplier: 1)
        setPreDelay(p(I.preDelay) / 1000 * Float(sampleRate))
        fdn.setDiffusion(p(I.diffusion) / 100); fdn.dampCoef = min(0.9, v.1 + p(I.highDamp) / 100 * 0.6)
        erLevel.target = 0.6 * dbToLin(p(I.early)); tailLevel.target = 1
        width.target = p(I.width) / 100 * 1.3
        outG.target = dbToLin(p(I.output)); wetGain.target = 0.55
    }
    override func afterBlock() { readoutValue = wetDB }      // the REVERB LEVEL meter
}

// MARK: SPRING REVERB — spring tanks
//
// One, two or three springs (SPRINGS), DWELL (how hard the tank is driven, and its splash),
// DECAY, TONE, TENSION (tighter springs: shorter, brighter "boing"). DRIP adds the sharp drip of
// a surf tank. OUTPUT puts it in. The springs in the window shake with the sound in the tank.

final class SpringReverbModule: FXModule, SidechainReceiver {
    override var silentTailSeconds: Double { ReverbTiming.maxSeconds + 1.5 + 0.25 }
    enum I { static let dwell = 0, decay = 1, tone = 2, tension = 3, drip = 4, springs = 5, bypass = 6 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.springreverb", displayName: "SPRING REVERB", subtitle: "Spring tanks",
        category: .reverb, searchTags: ["spring", "reverb", "surf", "guitar", "drip", "tank"],
        parameters: [.dial("sr.dwell", "DWELL", 5), .dial("sr.decay", "DECAY", 5), .dial("sr.tone", "TONE", 5), .dial("sr.tension", "TENSION", 5),
                     .toggle("sr.drip", label: "DRIP"), .steps("sr.springs", label: "SPRINGS", names: ["1", "2", "3"], defaultIndex: 2),
                     .bypass("sr.bypass")] + ModuleReverbReturn.parameters("sr", low: true, high: true),
        dryWetIsCorrelated: true, make: { SpringReverbModule(descriptor: SpringReverbModule.descriptor) })
    /// The tanks, TONE, the drip filter and the glides: the sample loop runs in the native core
    /// (Native/AmpRoom.cpp).
    private var tank = DAWSpringReverb(t1: SpringTank(), t2: SpringTank(), t3: SpringTank(), tone: daw_stereo_biquad(), dripHP: daw_biquad(),
                                       dwell: DAWRamp(1), g1: DAWRamp(1), g2: DAWRamp(1), g3: DAWRamp(1), drip: DAWRamp(0), len: DAWRamp(1),
                                       lenK: 1, sampleRate: 48_000)
    deinit { tank.t1.free(); tank.t2.free(); tank.t3.free() }
    private var fb: Float = 0.7, lastTone: Float = -1
    private var shake: Float = 0
    private let reverbWork = ReverbWork()
    override func prepareFX() {
        tank.t1.prepare(sampleRate: sampleRate); tank.t2.prepare(sampleRate: sampleRate); tank.t3.prepare(sampleRate: sampleRate)
        tank.dripHP.set(.highpass, frequency: 1800, q: 0.7, sampleRate: sampleRate)
        let fs = Float(sampleRate)
        tank.sampleRate = fs
        // TENSION: the spring lengths glide per sample (about 1 ms), so a turn never steps the taps.
        tank.lenK = min(1, 1 / (0.001 * fs))
        lastTone = -1
    }
    override func reset() {
        super.reset(); tank.t1.reset(); tank.t2.reset(); tank.t3.reset(); tank.tone.reset(); tank.dripHP.reset(); tank.len.snap()
    }
    override func update() {
        tank.dwell.target = 0.3 + tenths(p(I.dwell)) * 2.5
        fb = 0.6 + tenths(p(I.decay)) * 0.37
        tank.len.target = 1.3 - tenths(p(I.tension)) * 0.6        // tighter: shorter springs
        let n = step(I.springs)
        tank.g1.target = 1; tank.g2.target = n >= 1 ? 1 : 0; tank.g3.target = n >= 2 ? 1 : 0
        tank.drip.target = on(I.drip) ? 1 : 0
        if p(I.tone) != lastTone {
            lastTone = p(I.tone)
            tank.tone.set(.highShelf, frequency: 2500, q: 0.7, gainDB: Double((tenths(lastTone) - 0.5) * 18), sampleRate: sampleRate)
        }
    }
    override func renderFX(_ b: StereoBlock) {
        tank.t1.fbA = fb; tank.t1.fbB = fb * 0.95; tank.t2.fbA = fb * 0.97; tank.t2.fbB = fb * 0.93; tank.t3.fbA = fb * 0.96; tank.t3.fbB = fb * 0.94
        var pk: Float = 0
        var done = 0
        while done < b.frames {
            let n = min(ReverbTank.blockLimit, b.frames - done)
            let l = b.left + done, r = b.right + done
            reverbWork.inL.update(from: l, count: n); reverbWork.inR.update(from: r, count: n)
            pk = max(pk, daw_spring_reverb_wet_run(&tank, reverbWork.inL, reverbWork.inR, n))
            for i in 0..<n {
                let (wl, wr) = reverbWet(reverbWork.inL[i], reverbWork.inR[i], dryL: l[i], dryR: r[i], frame: i)
                l[i] += wl * 0.8; r[i] += wr * 0.8
            }
            done += n
        }
        shake = max(pk, shake * 0.85)
        readoutValue = shake        // how hard the springs move (the window's springs shake with it)
    }
}

// MARK: STUDIO — the live room, the booth and the scoring stage
//
// LIVE (a lively tracking room), BOOTH (tight and dry) or SCORE (a big scoring stage). ROOM SIZE,
// DECAY, PRE DELAY, EARLY LEVEL, DAMPING, WIDTH, OUTPUT; DIFFUSION (the key) thickens the tail.
// The meter reads the output; the lamp is the power light.

final class StudioReverbModule: ReverbBase {
    enum I { static let size = 0, decay = 1, preDelay = 2, diffusion = 3, early = 4, damping = 5, width = 6, output = 7, space = 8, bypass = 9 }
    override var bypassIndex: Int? { I.bypass }
    static let voice: [(Float, Float, Float, Float)] = [(0.8, 1.0, 0.3, 0.6), (0.3, 0.35, 0.55, 0.8), (1.8, 1.8, 0.3, 0.35)]  // size, decay ×, damping, early
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.studio", displayName: "STUDIO", subtitle: "Live room, booth or scoring stage",
        category: .reverb, searchTags: ["studio", "room", "booth", "scoring stage", "reverb"],
        parameters: [.dial("st.size", "ROOM SIZE", 5), .dial("st.decay", "DECAY", 5), .ms("st.predelay", "PRE DELAY", 10, 320, 20),
                     .toggle("st.diffusion", label: "DIFFUSION", defaultOn: true), .db("st.early", "EARLY LEVEL", -12, 12, 0),
                     .dial("st.damping", "DAMPING", 4), .pct("st.width", "WIDTH", 70), .db("st.output", "OUTPUT", -12, 12, 0),
                     .steps("st.space", label: "SPACE", names: ["LIVE", "BOOTH", "SCORE"], defaultIndex: 0), .bypass("st.bypass")] + ModuleReverbReturn.parameters("st", low: true, high: true),
        dryWetIsCorrelated: true, make: { StudioReverbModule(descriptor: StudioReverbModule.descriptor) })
    override func update() {
        let v = Self.voice[min(2, max(0, step(I.space)))], s = tenths(p(I.size))
        fdn.size.target = min(3, v.0 * (0.5 + s)); er.size.target = 0.5 + v.0 * (0.8 + s * 1.5)
        fdn.setDecay(rt60: logScale(tenths(p(I.decay)), 0.2, 5) * v.1, lowMultiplier: 1)
        setPreDelay(p(I.preDelay) / 1000 * Float(sampleRate))
        fdn.setDiffusion(on(I.diffusion) ? 0.85 : 0.35); fdn.dampCoef = min(0.9, v.2 + tenths(p(I.damping)) * 0.5)
        erLevel.target = v.3 * dbToLin(p(I.early)); tailLevel.target = 1
        width.target = p(I.width) / 100 * 1.3
        outG.target = dbToLin(p(I.output)); wetGain.target = 0.4
    }
}

// MARK: - IMAGING

// MARK: STEREO IMAGER — width, balance, bass mono and the Haas effect
//
// WIDTH (0 % mono … 100 % as is … 200 % wide, mid / side), BALANCE, BASS MONO folds everything
// below BASS FREQ to mono (tight low end), DELAY puts the right side up to 10 ms late (the Haas
// effect: wider without louder). MONO CHECK folds the output to mono to check it; PHASE flips
// the right side. The CORRELATION bar shows how alike the two sides are (+1 mono … −1 opposed).

final class StereoImagerModule: FXModule {
    enum I { static let width = 0, balance = 1, bassMono = 2, bassFreq = 3, delay = 4, output = 5, monoCheck = 6, phase = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.imager", displayName: "STEREO IMAGER", subtitle: "Width, balance, bass mono and Haas delay",
        category: .imaging, searchTags: ["stereo", "imager", "width", "mid side", "mono", "haas", "correlation"],
        parameters: [.pct("im.width", "WIDTH", 100, 0, 200), .num("im.balance", "BALANCE", -100, 100, 0),
                     .steps("im.bassmono", label: "BASS MONO", names: ["OFF", "ON"], defaultIndex: 0), .hz("im.bassfreq", "BASS FREQ", 20, 250, 120),
                     .ms("im.delay", "DELAY", 0, 10, 0, log: false), .db("im.output", "OUTPUT", -12, 12, 0),
                     .toggle("im.monocheck", label: "MONO CHECK"), .toggle("im.phase", label: "PHASE"), .bypass("im.bypass")],
        dryWetIsCorrelated: true, make: { StereoImagerModule(descriptor: StereoImagerModule.descriptor) })
    private var xl = LR4(), xr = LR4()
    private let haas = DelayLine()
    private var width = Glide(1), balL = Glide(1), balR = Glide(1), bassMono = Glide(0), delay = Glide(0), outG = Glide(1)
    private var mono = Glide(0), phase = Glide(1)
    private var lastFreq: Float = 0
    private var corr: Float = 1
    override func prepareFX() { haas.prepare(maxSeconds: 0.011, sampleRate: sampleRate); lastFreq = 0 }
    override func reset() { super.reset(); xl.reset(); xr.reset(); haas.reset() }
    override func update() {
        width.target = p(I.width) / 100
        let bal = p(I.balance) / 100
        // BALANCE turns the far side down; both at unity in the centre.
        balL.target = min(1, 1 - bal) ; balR.target = min(1, 1 + bal)
        bassMono.target = step(I.bassMono) == 1 ? 1 : 0
        if p(I.bassFreq) != lastFreq { lastFreq = p(I.bassFreq); xl.set(frequency: Double(lastFreq), sampleRate: sampleRate); xr.set(frequency: Double(lastFreq), sampleRate: sampleRate) }
        delay.target = p(I.delay) / 1000 * Float(sampleRate)
        outG.target = dbToLin(p(I.output))
        mono.target = on(I.monoCheck) ? 1 : 0; phase.target = on(I.phase) ? -1 : 1
    }
    override func renderFX(_ b: StereoBlock) {
        var sLR: Float = 0, sLL: Float = 0, sRR: Float = 0
        for i in 0..<b.frames {
            var l = b.left[i], r = b.right[i]
            // BASS MONO: the lows of both sides summed (the crossover is flat when summed, so off is clean).
            let (ll, lh) = xl.split(l), (rl, rh) = xr.split(r)
            let bm = bassMono.next(Glide.switchRate)
            let lowM = (ll + rl) * 0.5
            l = lh + ll + (lowM - ll) * bm; r = rh + rl + (lowM - rl) * bm
            // WIDTH: mid / side.
            let mid = (l + r) * 0.5, side = (l - r) * 0.5 * width.next()
            l = mid + side; r = mid - side
            // DELAY: the right side late (Haas).
            haas.push(r)
            let d = delay.next(0.002)
            r = haas.read(1 + d)                 // read(1) is the sample just pushed
            r *= phase.next(Glide.switchRate)
            l *= balL.next(); r *= balR.next()
            let m = mono.next(Glide.switchRate), sum = (l + r) * 0.5
            l += (sum - l) * m; r += (sum - r) * m
            let g = outG.next()
            l *= g; r *= g
            sLR += l * r; sLL += l * l; sRR += r * r
            b.left[i] = l; b.right[i] = r
        }
        let den = sqrtf(sLL * sRR)
        let c = den > 1e-9 ? sLR / den : corr
        corr += (c - corr) * 0.2
        readoutValue = corr       // −1 … 1: the CORRELATION bar
    }
}
