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
    private var smoothed: [SmoothedValue]
    private var dirty = true

    // Telemetry (audio thread accumulators)
    private var peakL: Float = 0, peakR: Float = 0, sumSquares: Float = 0, sumCount = 0
    /// Subclasses with gain reduction write this (dB, positive = reduction).
    var gainReductionDB: Float = 0

    init(descriptor: ProcessorDescriptor) {
        self.moduleDescriptor = descriptor
        targets = descriptor.parameters.map { Float($0.defaultValue) }
        smoothed = descriptor.parameters.map { SmoothedValue($0.defaultValue) }
    }

    /// Parameter value (smoothed), by descriptor index.
    @inline(__always) final func p(_ i: Int) -> Float { smoothed[i].current }
    @inline(__always) final func on(_ i: Int) -> Bool { targets[i] >= 0.5 }
    @inline(__always) final func step(_ i: Int) -> Int { Int(targets[i].rounded()) }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = sampleRate
        self.maximumFrames = maximumFrames
        // Block-rate glide: smoothing time against ~64-sample updates.
        for i in smoothed.indices {
            smoothed[i].configure(smoothingSeconds: moduleDescriptor.parameters[i].smoothingSeconds, sampleRate: sampleRate / 64)
        }
        setup()
        dirty = true
    }

    /// Allocate buffers, size delay lines. Called from `prepare` (main thread).
    func setup() {}
    func reset() { for i in smoothed.indices { smoothed[i].snap() }; dirty = true }

    final func setParameter(_ id: ParameterID, value: Double) {
        for i in moduleDescriptor.parameters.indices where moduleDescriptor.parameters[i].id == id {
            targets[i] = Float(value)
            smoothed[i].set(value)
            dirty = true
            return
        }
    }

    /// Rebuild coefficients from `p(_)`. Called at block start whenever a parameter is gliding.
    func update() {}
    /// Audio thread. In place.
    func render(_ block: StereoBlock) {}

    final func process(_ block: StereoBlock) {
        var moving = false
        for i in smoothed.indices { _ = smoothed[i].step(); if !smoothed[i].isSettled { moving = true } }
        if dirty || moving { update(); dirty = moving }
        render(block)
        let l = block.left, r = block.right
        var pl = peakL, pr = peakR, ss = sumSquares
        for i in 0..<block.frames {
            let a = abs(l[i]), b = abs(r[i])
            if a > pl { pl = a }
            if b > pr { pr = b }
            ss += l[i] * l[i] + r[i] * r[i]
        }
        peakL = pl; peakR = pr; sumSquares = ss; sumCount += block.frames * 2
    }

    func publishTelemetry(into slot: inout ModuleTelemetry) {
        slot.peakLeft = peakL; slot.peakRight = peakR
        slot.sumSquares = sumSquares; slot.sampleCount = sumCount
        slot.gainReductionDecibels = gainReductionDB
        peakL = 0; peakR = 0; sumSquares = 0; sumCount = 0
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
