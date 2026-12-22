import Foundation
// R SOUND LOCK: a control's value at a setting (lock.swift), for the programs built with the
// parameter map (Catalog/ParameterMap.swift).

extension SoundLock {
    /// The default, or the value at `travel` of the knob's own law, rounded for switches and steps.
    static func value(_ s: ParameterSpec, _ travel: Double?) -> Double {
        guard let t = travel else { return s.defaultValue }
        return s.clamped(s.denormalized(t))
    }
}
