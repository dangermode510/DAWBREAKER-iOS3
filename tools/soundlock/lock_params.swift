import Foundation
// R SOUND LOCK: a control's value at a setting (lock.swift), for the programs built with the
// parameter map (Catalog/ParameterMap.swift).

extension SoundLock {
    /// The default, or the value at `travel` of the knob's own law, rounded for switches and steps.
    static func value(_ s: ParameterSpec, _ travel: Double?) -> Double {
        // Keep historical low/high reference fingerprints comparable: the original sweep
        // moved the then-existing controls. Only the appended reverb controls remain neutral
        // here; tools/reverb-controls/check.sh independently exercises those real functions.
        // Restrict the exception to exact reverb prefixes and the new parameter suffixes.
        let parts = s.id.rawValue.split(separator: ".")
        if parts.count == 2 {
            let prefix = String(parts[0]), key = String(parts[1])
            let kit = (prefix == "halo" || prefix == "al") &&
                ["sync","duck","duckThreshold","duckRelease","wetLow","wetHigh"].contains(key)
            let module = ["am","cr","dr","di","gr","hr","iv","rr","sr","st","space","spring","plate","irroom"].contains(prefix) &&
                ["reverbSync","reverbDuck","reverbThreshold","reverbRelease","reverbLow","reverbHigh"].contains(key)
            if kit || module { return s.defaultValue }
        }
        guard let t = travel else { return s.defaultValue }
        return s.clamped(s.denormalized(t))
    }
}
