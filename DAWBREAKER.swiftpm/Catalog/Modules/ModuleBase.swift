// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Base for the stock 500-series modules
//
// Parameters live in fixed arrays indexed by their position in the descriptor (no dictionary
// on the audio thread). Each value glides at block rate; subclasses read `p(i)` and rebuild
// coefficients in `update()` whenever something moved. Level telemetry is measured here so
// every module's lamp and meters are driven by real output.

class ModuleBase: AudioProcessor {
    let moduleDescriptor: ProcessorDescriptor
    let reverbReturn: ModuleReverbReturn?
    var typeID: String { moduleDescriptor.typeID }
    var latencySamples: Int { 0 }
    /// See `AudioProcessor.silentTailSeconds`; delays override it with their longest time.
    var silentTailSeconds: Double { 0 }
    /// See `AudioProcessor.sleepsWhenSilent`; generators override it with false.
    var sleepsWhenSilent: Bool { true }
    private(set) var sampleRate = 48000.0
    private(set) var maximumFrames = 1024
    private var targets: [Float]
    /// Each parameter's glide, on its knob travel (0 … 1, `ParameterSpec.normalized`): a
    /// frequency glides in octaves and a time in ratios, so 90 % of the way is 90 % of what is
    /// heard, as for a level in dB. `values` holds the glide's value in the parameter's units.
    private var smoothed: [SmoothedValue]
    private var values: [Float]
    /// The specs' ranges and tapers, unpacked for the audio thread (no spec copies there).
    private let travel: [Travel]
    private struct Travel {
        let lo: Double, hi: Double, log: Bool
        init(_ s: ParameterSpec) {
            log = s.taper == .logarithmic
            lo = log ? max(s.minimum, 1e-6) : s.minimum
            hi = log ? max(s.maximum, lo * 1.000001) : s.maximum
        }
        @inline(__always) func value(_ u: Float) -> Float {
            let x = Double(min(max(u, 0), 1))
            return Float(log ? lo * pow(hi / lo, x) : lo + x * (hi - lo))
        }
        @inline(__always) func clamped(_ v: Float) -> Float { Float(min(max(Double(v), min(lo, hi)), max(lo, hi))) }
    }
    private var dirty = true
    /// True while any parameter is still gliding to its target.
    private var moving = false

    // Telemetry (audio thread accumulators)
    /// Subclasses with gain reduction write this (dB, positive = reduction).
    var gainReductionDB: Float = 0

    init(descriptor: ProcessorDescriptor) {
        self.moduleDescriptor = descriptor
        reverbReturn = descriptor.category == .reverb ? ModuleReverbReturn(descriptor: descriptor) : nil
        targets = descriptor.parameters.map { Float($0.defaultValue) }
        smoothed = descriptor.parameters.map { SmoothedValue($0.normalized($0.defaultValue)) }
        values = targets
        travel = descriptor.parameters.map(Travel.init)
    }

    /// Parameter value (smoothed), by descriptor index.
    @inline(__always) final func p(_ i: Int) -> Float { values[i] }
    @inline(__always) final func on(_ i: Int) -> Bool { targets[i] >= 0.5 }
    @inline(__always) final func step(_ i: Int) -> Int { Int(targets[i].rounded()) }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = sampleRate
        self.maximumFrames = maximumFrames
        // Per-sample glide; `process` moves it on by each sub-block's frames.
        for i in smoothed.indices {
            smoothed[i].configure(smoothingSeconds: moduleDescriptor.parameters[i].smoothingSeconds, sampleRate: sampleRate)
        }
        reverbReturn?.prepare(sampleRate: sampleRate)
        setup()
        dirty = true
    }

    /// Allocate buffers, size delay lines. Called from `prepare` (main thread).
    func setup() {}
    func reset() { skipGlide(); reverbReturn?.reset() }

    final func setParameter(_ id: ParameterID, value: Double) {
        for i in moduleDescriptor.parameters.indices where moduleDescriptor.parameters[i].id == id {
            let spec = moduleDescriptor.parameters[i]
            targets[i] = Float(value)
            smoothed[i].set(spec.normalized(value))
            if smoothed[i].isSettled { values[i] = travel[i].clamped(Float(value)) } else { moving = true }
            dirty = true
            return
        }
    }

    /// Every gliding parameter jumps to its target at the next block (no glide). The knob audit
    /// (tools/knobtaper) renders this as the instant reference a glide is timed against.
    final func skipGlide() {
        for i in smoothed.indices where !smoothed[i].isSettled {
            smoothed[i].snap()
            values[i] = travel[i].clamped(targets[i])
        }
        moving = false; dirty = true
    }

    /// Rebuild coefficients from `p(_)`. Called before each slice while a parameter glides.
    func update() {}
    /// Audio thread. In place.
    func render(_ block: StereoBlock) {}

    /// Frames a moving parameter waits at most before `update()` hears it (0.7 ms at 48 kHz):
    /// while anything glides the block is rendered in slices this long, so a knob is heard
    /// within the glide time (`ControlGlide`) at any buffer size, not one buffer later.
    static let sliceFrames = 16
    /// Frames of the host's block already rendered before the current `render` call (0 unless a
    /// glide split the block): what a module that reads the song position adds to it.
    private(set) final var sliceOffset = 0

    final func process(_ block: StereoBlock) {
        sliceOffset = 0
        if !dirty && !moving { reverbReturn?.configure(self); render(block); return }
        var done = 0
        while done < block.frames {
            let n = moving ? min(ModuleBase.sliceFrames, block.frames - done) : block.frames - done
            let glided = moving
            var still = false
            for i in smoothed.indices where !smoothed[i].isSettled {
                smoothed[i].advance(frames: n)
                if smoothed[i].isSettled {
                    values[i] = travel[i].clamped(targets[i])
                } else {
                    values[i] = travel[i].value(smoothed[i].current); still = true
                }
            }
            moving = still
            reverbReturn?.configure(self)
            if dirty || glided { update() }
            dirty = false
            sliceOffset = done
            render(StereoBlock(left: block.left + done, right: block.right + done, frames: n))
            done += n
        }
        sliceOffset = 0
    }

    /// The output level is metered by the rack slot itself (after Dry/Wet, `SlotNode.process`);
    /// a module reports only what it alone knows.
    func publishTelemetry(into slot: inout ModuleTelemetry) {
        slot.gainReductionDecibels = gainReductionDB
    }
}

extension ParameterSpec {
    static func db(_ id: ParameterID, _ label: String, _ lo: Double, _ hi: Double, _ def: Double) -> ParameterSpec {
        ParameterSpec(id: id, label: label, minimum: lo, maximum: hi, defaultValue: def, unit: .decibels)
    }
    static func hz(_ id: ParameterID, _ label: String, _ lo: Double, _ hi: Double, _ def: Double) -> ParameterSpec {
        ParameterSpec(id: id, label: label, minimum: lo, maximum: hi, defaultValue: def, unit: .hertz, taper: .logarithmic)
    }
    static func ms(_ id: ParameterID, _ label: String, _ lo: Double, _ hi: Double, _ def: Double, log: Bool = true) -> ParameterSpec {
        ParameterSpec(id: id, label: label, minimum: lo, maximum: hi, defaultValue: def, unit: .milliseconds, taper: log ? .logarithmic : .linear)
    }
    static func pct(_ id: ParameterID, _ label: String, _ def: Double, _ lo: Double = 0, _ hi: Double = 100) -> ParameterSpec {
        ParameterSpec(id: id, label: label, minimum: lo, maximum: hi, defaultValue: def, unit: .percent)
    }
    static func num(_ id: ParameterID, _ label: String, _ lo: Double, _ hi: Double, _ def: Double) -> ParameterSpec {
        ParameterSpec(id: id, label: label, minimum: lo, maximum: hi, defaultValue: def, unit: .none)
    }
}


/// Shared user controls for physical reverb modules. Every value has its own stable parameter
/// ID; the original descriptor prefix and indices stay untouched. Existing wet EQ is reused.
/// Direct/spring and room modules without a single complete input pre-delay sync the entire wet
/// return, never their dry signal. The four original modules with a dedicated pre-delay instead
/// update their existing delay's musical reading point.
final class ModuleReverbReturn {
    private let syncIndex: Int, duckIndex: Int, thresholdIndex: Int, releaseIndex: Int
    private let lowIndex: Int?, highIndex: Int?
    private let delayWet: Bool
    private var duck = ReverbDucking()
    private var hp = DAWStereoBiquad(), lp = DAWStereoBiquad()
    private var hzLow: Double = 20, hzHigh: Double = 20_000, lastLow: Double = 0, lastHigh: Double = 0
    private var depth: Float = 0
    private let l = DelayLine(), r = DelayLine()
    private var tapL = CrossfadeTap(), tapR = CrossfadeTap()
    private var rate: Double = 48_000
    private weak var clock: HostClockBox?
    private(set) var division = 0
    private(set) var seconds: Double = 0

    static func parameters(_ prefix: String, low: Bool = true, high: Bool = true) -> [ParameterSpec] {
        var p: [ParameterSpec] = [
            .steps(ParameterID(prefix + ".reverbSync"), label: "PRE-DELAY SYNC", names: ReverbTiming.names),
            .db(ParameterID(prefix + ".reverbDuck"), "DUCK", 0, 24, 0),
            .db(ParameterID(prefix + ".reverbThreshold"), "DUCK THRESHOLD", -60, 0, -24),
            .ms(ParameterID(prefix + ".reverbRelease"), "DUCK RELEASE", 30, 1500, 250)
        ]
        if low { p.append(.hz(ParameterID(prefix + ".reverbLow"), "LOW CUT", 20, 1000, 20)) }
        if high { p.append(.hz(ParameterID(prefix + ".reverbHigh"), "HIGH CUT", 1000, 20000, 20000)) }
        return p
    }

    static func isExtra(_ spec: ParameterSpec) -> Bool {
        ["reverbSync", "reverbDuck", "reverbThreshold", "reverbRelease", "reverbLow", "reverbHigh"].contains { spec.id.rawValue.hasSuffix("." + $0) }
    }

    init(descriptor: ProcessorDescriptor) {
        func index(_ suffix: String) -> Int? { descriptor.parameters.firstIndex { $0.id.rawValue.hasSuffix("." + suffix) } }
        syncIndex = index("reverbSync")!; duckIndex = index("reverbDuck")!
        thresholdIndex = index("reverbThreshold")!; releaseIndex = index("reverbRelease")!
        lowIndex = index("reverbLow"); highIndex = index("reverbHigh")
        delayWet = !["danger.space", "danger.plate", "danger.spring", "danger.irroom"].contains(descriptor.typeID)
    }
    func prepare(sampleRate: Double) {
        rate = sampleRate; clock = ModuleClock.host; _ = ReverbTiming.beats.count
        if delayWet { l.prepare(maxSeconds: ReverbTiming.maxSeconds + 0.01, sampleRate: rate); r.prepare(maxSeconds: ReverbTiming.maxSeconds + 0.01, sampleRate: rate) }
        reset()
    }
    func reset() {
        duck.reset(); hp.reset(); lp.reset(); lastLow = 0; lastHigh = 0
        if delayWet { l.reset(); r.reset(); tapL = CrossfadeTap(); tapR = CrossfadeTap() }
    }
    func configure(_ module: ModuleBase) {
        division = module.step(syncIndex)
        seconds = ReverbTiming.seconds(division, tempo: clock?.tempo ?? ModuleClock.tempo)
        if delayWet { tapL.set(Float(seconds * rate) + 1, sampleRate: rate); tapR.set(Float(seconds * rate) + 1, sampleRate: rate) }
        depth = module.p(duckIndex)
        duck.configure(depthDB: depth, thresholdDB: module.p(thresholdIndex), releaseMS: module.p(releaseIndex), sampleRate: rate)
        hzLow = lowIndex.map { Double(module.p($0)) } ?? 20
        hzHigh = highIndex.map { Double(module.p($0)) } ?? 20_000
        if hzLow != lastLow { hp.set(.highpass, frequency: hzLow, q: 0.71, sampleRate: rate); lastLow = hzLow }
        if hzHigh != lastHigh { lp.set(.lowpass, frequency: min(hzHigh, rate * 0.45), q: 0.71, sampleRate: rate); lastHigh = hzHigh }
    }
    @inline(__always) func preDelaySamples(free: Float) -> Float { division == 0 ? free : Float(seconds * rate) }
    @inline(__always) func wet(_ wl: Float, _ wr: Float, dryL: Float, dryR: Float) -> (Float, Float) {
        var a = wl, b = wr
        if delayWet {
            l.push(a); r.push(b)
            if division > 0 || tapL.mix < 1 || tapL.delay > 1 {
                a = tapL.read(l, sampleRate: rate); b = tapR.read(r, sampleRate: rate)
            }
        }
        // Neutral defaults intentionally skip the filters and multiplication: legacy bit parity.
        if hzLow > 20 { a = hp.l.process(a); b = hp.r.process(b) }
        if hzHigh < 20_000 { a = lp.l.process(a); b = lp.r.process(b) }
        let g = duck.gain(dryL, dryR)
        if depth > 0 { a *= g; b *= g }
        return (a, b)
    }
}
