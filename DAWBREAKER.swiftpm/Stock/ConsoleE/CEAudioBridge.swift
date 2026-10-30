// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from ConsoleE.
import Foundation
import os.lock

/// UI may wait briefly; render callbacks only try the lock and retain prior
/// settings if the UI is writing. All render-side storage is preallocated.
final class CEParameterMailbox {
    private let mutex: UnsafeMutablePointer<os_unfair_lock_s>
    private let values: UnsafeMutablePointer<Float>
    private var dirty: UInt64 = (1 << StripParameter.allCases.count) - 1
    init() {
        mutex = .allocate(capacity: 1); mutex.initialize(to: os_unfair_lock_s())
        values = .allocate(capacity: StripParameter.allCases.count)
        for p in StripParameter.allCases { values.advanced(by: p.rawValue).initialize(to: p.spec.defaultValue) }
    }
    deinit {
        values.deinitialize(count: StripParameter.allCases.count); values.deallocate()
        mutex.deinitialize(count: 1); mutex.deallocate()
    }
    func publish(parameter: StripParameter, value: Float) {
        os_unfair_lock_lock(mutex)
        values[parameter.rawValue] = parameter.spec.clamp(value)
        dirty |= 1 << parameter.rawValue
        os_unfair_lock_unlock(mutex)
    }
    @discardableResult func apply(to dsp: ChannelStripDSP) -> Bool {
        guard os_unfair_lock_trylock(mutex) else { return false }
        let changed = dirty
        if changed != 0 {
            for index in 0..<StripParameter.specs.count where changed & (1 << index) != 0 {
                if let p = StripParameter(rawValue: index) { dsp.setParameter(p, value: values[index]) }
            }
            dirty = 0
        }
        os_unfair_lock_unlock(mutex)
        return true
    }
}

struct StripMeterSnapshot {
    var inputL: Float = -90
    var inputR: Float = -90
    var outputL: Float = -90
    var outputR: Float = -90
    var comp: Float = 0
    var gate: Float = 0
    var headroom = false
}

final class MeterMailbox {
    private let mutex: UnsafeMutablePointer<os_unfair_lock_s>
    private var snapshot = StripMeterSnapshot()
    init() { mutex = .allocate(capacity: 1); mutex.initialize(to: os_unfair_lock_s()) }
    deinit { mutex.deinitialize(count: 1); mutex.deallocate() }
    func write(dsp: ChannelStripDSP) {
        guard os_unfair_lock_trylock(mutex) else { return }
        snapshot.inputL = max(snapshot.inputL, Self.db(dsp.inputPeakLeft))
        snapshot.inputR = max(snapshot.inputR, Self.db(dsp.inputPeakRight))
        snapshot.outputL = max(snapshot.outputL, Self.db(dsp.outputPeakLeft))
        snapshot.outputR = max(snapshot.outputR, Self.db(dsp.outputPeakRight))
        snapshot.comp = max(snapshot.comp, dsp.compressorReductionDB)
        snapshot.gate = max(snapshot.gate, dsp.gateReductionDB)
        snapshot.headroom = snapshot.headroom || dsp.eqHeadroom
        os_unfair_lock_unlock(mutex)
    }
    func read() -> StripMeterSnapshot? {
        guard os_unfair_lock_trylock(mutex) else { return nil }
        let result = snapshot
        snapshot = StripMeterSnapshot()
        os_unfair_lock_unlock(mutex)
        return result
    }
    private static func db(_ peak: Float) -> Float { max(-90, 20 * log10(max(peak, 0.0000316228))) }
}
