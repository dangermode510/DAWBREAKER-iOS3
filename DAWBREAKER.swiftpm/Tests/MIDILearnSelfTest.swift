// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Learn MIDI (⌘L) and controller assignments (R MIDI LEARN)
//
// The pure rules (Model/MIDILearn.swift), the stock state writers, and a session: Learn a CC
// onto a fader and a key onto Mute, then drive them as a controller would.

enum MIDILearnSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // Messages.
        let cc = MIDILearnRules.event(status: 0xB2, data1: 21, data2: 127)
        check(cc?.key == MIDIControlKey(channel: 2, control: .cc(21)) && cc?.value == 1, "R MIDI LEARN: CC 21 on channel 3 reads as that control at full")
        let bend = MIDILearnRules.event(status: 0xE0, data1: 0x7F, data2: 0x7F)
        check(bend?.key.control == .pitchBend && bend?.raw == 16383, "R MIDI LEARN: pitch bend reads 14 bits")
        let on = MIDILearnRules.event(status: 0x90, data1: 36, data2: 100), off = MIDILearnRules.event(status: 0x90, data1: 36, data2: 0)
        check(on?.isNoteOn == true && off?.isNoteOff == true && on?.key == off?.key, "R MIDI LEARN: a pad's note on and off (velocity 0) are one control")
        check(MIDILearnRules.event(status: 0xC0, data1: 3, data2: 0) == nil, "R MIDI LEARN: program change is not learned")

        // Travel.
        check(abs(MIDILearnRules.travel(absolute: 0.5, minimum: 0.2, maximum: 0.6) - 0.4) < 1e-9, "R MIDI LEARN: absolute covers From – To")
        check(abs(MIDILearnRules.travel(absolute: 1, minimum: 1, maximum: 0)) < 1e-9, "R MIDI LEARN: From above To turns the control around")
        check(MIDILearnRules.relativeSteps(raw: 1) == 1 && MIDILearnRules.relativeSteps(raw: 127) == -1
              && MIDILearnRules.relativeSteps(raw: 64) == 0 && MIDILearnRules.relativeSteps(raw: 65) == -63, "R MIDI LEARN: relative encoder ticks (two's complement)")
        check(MIDILearnRules.travel(relative: 500, current: 0.5, minimum: 0, maximum: 1) == 1, "R MIDI LEARN: relative stops at the end")
        check(abs(MIDILearnRules.travel(relative: 2, current: 0.5, minimum: 0, maximum: 1) - (0.5 + 2.0 / 127)) < 1e-9, "R MIDI LEARN: one tick is 1/127 of the span")

        // Buttons.
        let up = MIDIControlEvent(key: MIDIControlKey(channel: 0, control: .cc(64)), value: 1, raw: 127, isNoteOn: false, isNoteOff: false)
        check(MIDILearnRules.isPress(up, previous: 0) && !MIDILearnRules.isPress(up, previous: 1), "R MIDI LEARN: a CC button presses once going up")
        check(MIDILearnRules.toggled(current: 0, minimum: 0, maximum: 1, isTwoState: true) == 1
              && MIDILearnRules.toggled(current: 1, minimum: 0, maximum: 1, isTwoState: true) == 0, "R MIDI LEARN: a toggle flips a switch")
        check(MIDILearnRules.toggled(current: 2, minimum: 0, maximum: 2, isTwoState: false) == 0, "R MIDI LEARN: a toggle steps round a choice")

        // Learning replaces the control's old job and the target's old control.
        let k1 = MIDIControlKey(channel: 0, control: .cc(1)), k2 = MIDIControlKey(channel: 0, control: .cc(2))
        let t = UUID()
        var list = MIDILearnRules.learn([], key: k1, target: .mute(t), mode: .toggle)
        list = MIDILearnRules.learn(list, key: k2, target: .mute(t), mode: .toggle)
        check(list.count == 1 && list[0].key == k2, "R MIDI LEARN: re-learning a target moves it to the new control")
        list = MIDILearnRules.learn(list, key: k2, target: .solo(t), mode: .toggle)
        check(list.count == 1 && list[0].target == .solo(t), "R MIDI LEARN: a control drives one thing")

        // Coalescing: an absolute knob keeps its last value; presses are all kept.
        let a = MIDIControlEvent(key: k1, value: 0.1, raw: 13, isNoteOn: false, isNoteOff: false)
        var b = a; b.value = 0.9
        check(MIDILearnRules.coalesce([a, b], modes: [k1: .absolute]) == [b], "R MIDI LEARN: a fast knob applies only its last value per turn")
        check(MIDILearnRules.coalesce([a, b], modes: [k1: .relative]).count == 2, "R MIDI LEARN: relative ticks all count")

        // A Hot Cue learn session ignores input until an onscreen target is selected.
        var cueLearn = HotCueMIDILearn(instance: UUID())
        if let first = MIDILearnRules.event(status: 0x99, data1: 36, data2: 96) {
            check(cueLearn.capture(first) == nil, "R MIDI LEARN: Hot Cue ignores controller input before choosing a target")
            let router = MIDIControlRouter()
            router.configure(learning: false, assigned: [first.key])
            check(!router.take(status: 0x99, data1: 36, data2: 96, beforeSurfaceOnly: true),
                  "R MIDI LEARN: an assigned control still reaches its surface before learn is on")
            router.configure(learning: true, assigned: [first.key])
            check(router.take(status: 0x99, data1: 36, data2: 96, beforeSurfaceOnly: true),
                  "R MIDI LEARN: the selected target receives its controller before a surface consumes it")
            router.configure(learning: false, assigned: [first.key], beforeSurface: [first.key])
            check(router.take(status: 0x99, data1: 36, data2: 96, beforeSurfaceOnly: true),
                  "R MIDI LEARN: a saved Hot Cue pad still takes priority over its control surface")
        }
        var cueAssignments: [MIDIAssignment] = []
        for n in 36..<48 {
            guard let press = MIDILearnRules.event(status: 0x99, data1: UInt8(n), data2: 96),
                  let release = MIDILearnRules.event(status: 0x89, data1: UInt8(n), data2: 0) else {
                check(false, "R MIDI LEARN: controller note events decode")
                break
            }
            let pad = n - 36
            cueLearn.targetPad = pad
            check(cueLearn.capture(press) == press.key, "R MIDI LEARN: selected Hot Cue accepts its controller pad")
            check(cueLearn.capture(release) == nil, "R MIDI LEARN: Hot Cue ignores note-off")
            cueAssignments = MIDILearnRules.learn(cueAssignments, key: press.key,
                                                 target: .hotCue(cueLearn.instance, pad), mode: .toggle)
            cueLearn.targetPad = nil
            check(cueLearn.capture(press) == nil, "R MIDI LEARN: another pad must be selected before another capture")
        }
        if let ccPad = MIDILearnRules.event(status: 0xB9, data1: 20, data2: 127),
           let ccUp = MIDILearnRules.event(status: 0xB9, data1: 20, data2: 0) {
            let ccLearn = HotCueMIDILearn(instance: UUID(), targetPad: 5)
            check(ccLearn.capture(ccPad) == ccPad.key && ccLearn.capture(ccUp) == nil,
                  "R MIDI LEARN: a CC pad learns on press and ignores release")
        }
        check(cueAssignments.count == 12, "R MIDI LEARN: any twelve chosen pads can be mapped")
        if let single = MIDILearnRules.event(status: 0x99, data1: 50, data2: 96) {
            let onePad = HotCueMIDILearn(instance: UUID(), targetPad: 5)
            check(onePad.capture(single) == single.key && onePad.targetPad == 5,
                  "R MIDI LEARN: one Hot Cue can be relearned without relearning all pads")
        }
        let encoded = try? JSONEncoder().encode(cueAssignments)
        let decoded = encoded.flatMap { try? JSONDecoder().decode([MIDIAssignment].self, from: $0) }
        check(decoded == cueAssignments && cueAssignments.count == 12,
              "R MIDI LEARN: twelve Hot Cue mappings persist with instance, pad and MIDI channel")

        // Stock state writers: a PRISM EQ band gain and a Q-Sampler knob land in the state.
        let prism = StockStateWriter.write(typeID: PrismEQStock.descriptor.typeID, PrismParam.id(band: 0, .gain), 6, into: nil)
        check(PrismEQStock.patch(from: prism).bands[0].gain == 6, "R MIDI LEARN: PRISM EQ band 1 gain written into its state")
        let qs = StockStateWriter.write(typeID: QuickSamplerStock.typeID, ParameterID(QSAuto.cutoff.id), 800, into: nil)
        check(QuickSamplerStock.patch(from: qs).cutoff == 800, "R MIDI LEARN: Q-Sampler cutoff written into its state")
        check(QSAuto.allCases.allSatisfy { a in var p = QSPatch(); a.set(0.25, in: &p); return a == .filterOn || a.value(in: p) == 0.25 },
              "R MIDI LEARN: every Q-Sampler knob's setter matches its reader")
    }
}

@MainActor extension SelfTest {
    static func midiLearnRegressions(_ check: (Bool, String) -> Void) {
        MIDILearnSelfTest.run(check)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-MIDILEARN-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let track = Track(name: "LEARN", kind: .audio)
        s.edit("Self-test learn") { $0.tracks.append(track) }
        let fader = MIDIControlKey(channel: 0, control: .cc(7)), pad = MIDIControlKey(channel: 9, control: .note(36))

        // Learn: touch the fader, move CC 7; touch Mute, hit the pad.
        s.toggleMIDILearn()
        s.setFader(track.id, decibels: -6)
        check(s.learnTarget == .channel(track.id, .volume), "R MIDI LEARN: moving a fader with Learn on makes it the target")
        s.midiControlEvents([MIDIControlEvent(key: fader, value: 0.3, raw: 38, isNoteOn: false, isNoteOff: false)])
        s.learnTouched(.mute(track.id))
        s.midiControlEvents([MIDIControlEvent(key: pad, value: 0.8, raw: 100, isNoteOn: true, isNoteOff: false)])
        check(s.project.midiAssignments.count == 2, "R MIDI LEARN: two controls learned (got \(s.project.midiAssignments.count))")
        check(s.project.midiAssignments.first { $0.key == pad }?.mode == .toggle, "R MIDI LEARN: a pad learns as Toggle")
        check(s.project.track(track.id)?.faderDecibels == -6, "R MIDI LEARN: learning does not move the target")
        s.toggleMIDILearn()

        // Drive them.
        s.midiControlEvents([MIDIControlEvent(key: fader, value: 0.75, raw: 95, isNoteOn: false, isNoteOff: false)])
        check(abs((s.project.track(track.id)?.faderDecibels ?? -99) - LongFader.decibels(forPosition: 0.75)) < 0.01,
              "R MIDI LEARN: CC 7 at three quarters puts the fader at 0 dB")
        s.endMIDIGesture()
        s.midiControlEvents([MIDIControlEvent(key: pad, value: 0.8, raw: 100, isNoteOn: true, isNoteOff: false)])
        check(s.project.track(track.id)?.mute == true, "R MIDI LEARN: the pad mutes")
        s.midiControlEvents([MIDIControlEvent(key: pad, value: 0, raw: 0, isNoteOn: false, isNoteOff: true),
                             MIDIControlEvent(key: pad, value: 0.8, raw: 100, isNoteOn: true, isNoteOff: false)])
        check(s.project.track(track.id)?.mute == false, "R MIDI LEARN: the next press unmutes")
        s.undo()
        check(s.project.track(track.id)?.mute == true, "R MIDI LEARN: a pad press is one undo step")

        // Saved with the project.
        let data = try? JSONEncoder().encode(s.project)
        let back = data.flatMap { try? JSONDecoder().decode(Project.self, from: $0) }
        check(back?.midiAssignments.count == 2, "R MIDI LEARN: assignments save with the project")
    }
}
