// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - DUST: the work behind the face (Engine/Kit/DustDSP.swift)
//
// Main thread, on every change of the plug-in's state (KitDefinition.onChange):
//   • MOTION leaving RECORD: the loop the DSP recorded is saved in the song (one undo step);
//   • the imported sound (decoded off the main thread at the engine's rate) and the saved loop
//     are handed to the DSP together, only when either changed.

enum DustWork {
    static func update(_ inst: KitInstance) {
        saveRecordedMotion(inst)
        handSource(inst)
    }

    /// RECORD just ended: keep what was recorded.
    private static func saveRecordedMotion(_ inst: KitInstance) {
        let mode = Int(inst.model.value("dust.motion").rounded())
        let was = inst.cache["dustMotionMode"] as? Int ?? mode
        inst.cache["dustMotionMode"] = mode
        guard was == 1, mode != 1, let dsp = inst.processor?.dsp as? DustDSP, let loop = dsp.recordedMotion() else { return }
        // Not inside this change (the save is a change of its own).
        DispatchQueue.main.async { [weak inst] in
            inst?.model.setMany("Record Motion") { _, x in x.numbers["motion"] = loop.map(Double.init) }
        }
    }

    private static func savedMotion(_ inst: KitInstance) -> [Float]? {
        guard let m = inst.model.extras.numbers["motion"], m.count == Dust.motionPoints else { return nil }
        return m.map(Float.init)
    }

    private static func handSource(_ inst: KitInstance) {
        let file = inst.model.extras.strings["file"] ?? ""
        let name = inst.model.extras.strings["name"] ?? ""
        let rate = inst.sampleRate
        let motion = savedMotion(inst)
        let soundKey = file.isEmpty ? "" : "\(file)@\(rate)"
        let motionKey = motion.map { "\($0.hashValue)" } ?? "none"
        if inst.cache["dustSound"] as? String == soundKey {
            // Same sound: only the loop changed (or nothing did).
            guard inst.cache["dustMotionKey"] as? String != motionKey, inst.cache["dustLoading"] == nil else { return }
            inst.cache["dustMotionKey"] = motionKey
            inst.hand(DustSource(inst.cache["dustSample"] as? KitSampleData, motion: motion))
            return
        }
        inst.cache["dustSound"] = soundKey
        inst.cache["dustMotionKey"] = motionKey
        guard !file.isEmpty else {
            inst.cache["dustSample"] = nil
            inst.cache["overview"] = [Float]()
            inst.model.status = nil
            inst.hand(DustSource(nil, motion: motion))
            return
        }
        inst.model.status = "Loading \(name)…"
        inst.cache["dustLoading"] = true
        inst.design("dust:\(soundKey)", {
            let s = KitSampleFiles.load(file, name: name, rate: rate)
            return DustSource(s, motion: motion, overview: s.map { DustSource.overview($0) } ?? [])
        }, done: { object in
            inst.cache["dustLoading"] = nil
            guard let src = object as? DustSource else { return }
            inst.cache["dustSample"] = src.sample
            inst.cache["overview"] = src.overview
            inst.model.status = src.sample == nil ? SampleReferences.shared.missingNote(fileName: file, name: name, missing: "Missing: \(name)") : name
            // The loop changed while the sound loaded: hand the newest one with it.
            let now = savedMotion(inst)
            if now != src.motion {
                inst.cache["dustMotionKey"] = now.map { "\($0.hashValue)" } ?? "none"
                inst.hand(DustSource(src.sample, motion: now))
            }
        })
    }
}
