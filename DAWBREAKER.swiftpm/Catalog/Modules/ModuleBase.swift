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
        setup()
        dirty = true
    }

    /// Allocate buffers, size delay lines. Called from `prepare` (main thread).
    func setup() {}
    func reset() { skipGlide() }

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
        if !dirty && !moving { render(block); return }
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

