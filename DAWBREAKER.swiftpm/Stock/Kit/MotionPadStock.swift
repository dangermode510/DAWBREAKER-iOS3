// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - MOTION PAD: the work behind the face (Engine/Kit/MotionPadDSP.swift)
//
// Main thread, on every change of the plug-in's state (KitDefinition.onChange):
//   • GESTURE leaving RECORD: the loop the DSP recorded is saved in the song (one undo step);
//   • the saved loop is handed to the DSP whenever it changes (undo, a song opening).

enum MotionPadWork {
    static func update(_ inst: KitInstance) {
        let mode = Int(inst.model.value("mp.gesture").rounded())
        let was = inst.cache["motionPadGestureMode"] as? Int ?? mode
        inst.cache["motionPadGestureMode"] = mode
        if was == 1, mode != 1, let dsp = inst.processor?.dsp as? MotionPadDSP, let loop = dsp.recordedGesture() {
            // Not inside this change (the save is a change of its own).
            DispatchQueue.main.async { [weak inst] in
                inst?.model.setMany("Record Gesture") { _, x in x.numbers["gesture"] = loop.map(Double.init) }
            }
        }
        let saved = inst.model.extras.numbers["gesture"]
        let key = saved.map { "\($0.hashValue)" } ?? "none"
        guard inst.cache["motionPadGestureKey"] as? String != key else { return }
        inst.cache["motionPadGestureKey"] = key
        inst.hand(MotionPadGesture(saved?.map(Float.init)))
    }
}
