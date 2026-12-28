// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Native UMP rather than byte-only projections, through the actual recorder, clip plan,
/// playback player, and the preview instrument renderer. No hardware/device assumption.
enum MIDI2SelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        typealias E = AUv3Unit.MIDIEventBytes
        check(MemoryLayout<E>.stride == 24, "native realtime MIDI event stays 24 bytes")
        check(E(b0: 0x93, b1: 60, b2: 100, port: 5).stockKey == 60, "legacy stock pitch identity and retune compatibility")
        for value in 0...127 {
            let v = UInt8(value)
            check(UMPVoice.velocity(v) >> 9 == v, "MIDI2 7→16→7 \(value)")
            check(UMPVoice.control(v) >> 25 == v, "MIDI2 7→32→7 \(value)")
        }
        for value in 0...16383 { check(UMPVoice.bend(UInt16(value)) >> 18 == UInt32(value), "MIDI2 bend \(value)") }
        check(UMPVoice.velocity(64) == 0x8000 && UMPVoice.velocity(127) == 0xffff && UMPVoice.velocity(66) == 0x8410, "MIDI2 standard midpoint and bit replication")
        check(UMPVoice.fromLegacy(status: 0x90, data1: 60, data2: 0)?.isNoteOff == true, "MIDI1 zero note-on releases")
        let zero = UMPVoice(word0: 0x40903c00, word1: 0)!
        check(zero.isNoteOn && zero.legacyBytes?.2 == 1, "MIDI2 zero velocity remains note-on")
        check(UMPVoice(word0: 0x20703c00, word1: 0) == nil && UMPVoice(word0: 0x40703c00, word1: 0) == nil, "MIDI2 reject malformed and wrong type")
        let on = UMPVoice(word0: 0x41933c01, word1: 0x8123abcd)!
        let off = UMPVoice(word0: 0x41833c01, word1: 0x4321dcba)!
        let other = on.withGroup(2)
        let bend = UMPVoice(word0: 0x41633c00, word1: 0x81234567)!
        check(bend.legacyBytes == nil && bend.withPitch(65).index == 65, "native-only per-note bend retained, never fabricated MIDI1")
        let registered = UMPVoice(word0: 0x41230102, word1: 0xFEDCBA98)!
        let assignable = UMPVoice(word0: 0x41330102, word1: 0xFEDCBA98)!
        var bytes: [UInt8] = []
        check(registered.legacyParameter { bytes += [$0,$1,$2] } && bytes == [0xB3,101,1,0xB3,100,2,0xB3,6,127,0xB3,38,55], "absolute RPN translates as ordered four legacy CCs")
        bytes.removeAll()
        check(assignable.legacyParameter { bytes += [$0,$1,$2] } && bytes == [0xB3,99,1,0xB3,98,2,0xB3,6,127,0xB3,38,55], "absolute NRPN translates as ordered four legacy CCs")
        check(!bend.legacyParameter { _,_,_ in } && !(UMPVoice(word0:0x41430102,word1:1)!.legacyParameter { _,_,_ in }), "no fabricated default MIDI1 relative or per-note translation")

        let input = UnsafeMutablePointer<E>.allocate(capacity: 8), out = UnsafeMutablePointer<E>.allocate(capacity: 128)
        defer { input.deallocate(); out.deallocate() }
        input[0] = E(ump: on, sampleOffset: 13, port: 1)
        input[1] = E(ump: other, sampleOffset: 17, port: 1)
        input[2] = E(ump: on, sampleOffset: 19, port: 2)
        input[3] = E(ump: bend, sampleOffset: 23, port: 1)
        input[4] = E(ump: off, sampleOffset: 31, port: 1)
        let live = MidiTrackPlayer()
        let host = HostTiming(tempo: 120, beat: 0, playing: true, recording: true, sampleRate: 48000, valid: true, frame: 0)
        let count = live.process(frames: 64, host: host, plan: .empty, incoming: input, incomingCount: 5, out: out, capacity: 128)
        check(count == 5, "native interleaved sources all reach actual player")
        if count == 5 {
            for i in 0..<5 { check(out[i].nativeVoice == input[i].nativeVoice && out[i].sampleOffset == input[i].sampleOffset, "native player retains message and sample \(i)") }
        }
        var captures: [BeatEventRing.Item] = []
        live.recordRing.drain { captures.append($0) }
        check(captures.count == 5, "native recorder captures notes plus per-note control")
        if captures.count == 5 {
            check(Set(captures[0..<3].map(\.noteKey)).count == 3 && captures[0].noteKey == captures[4].noteKey, "independent group and device note pairing")
            check(captures[0].voice == on && captures[3].voice == bend && captures[4].voice == off, "raw native recorder payload")
            check(abs(captures[0].beat * 24000 - 13) < 1e-9, "native recording sample clock")
        }
        var note = MidiNote(pitch: 60, startBeats: 0, lengthBeats: 0.25, velocity: Int(on.projection.2))
        note.setRecordedVoice(on: on, off: off)
        var region = Region(kind: .midi, name: "Native", startBeats: 0, lengthBeats: 1)
        region.notes = [note]
        region.controls = [MidiControl.from(voice: bend, beat: 0.125)!]
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let recalled = try? decoder.decode(Region.self, from: encoder.encode(region))
        check(recalled?.notes[0].recordedVoice == on && recalled?.notes[0].recordedRelease == off && recalled?.controls[0].voice == bend, "saved region retains full native payload")
        let plan = MidiPlan.build(regions: [recalled ?? region])
        check(plan.events.count == 2 && plan.events[0].midi.ump == on && plan.events[1].midi.ump == off && plan.controls.contains(where: { $0.midi.ump == bend }), "native region plan preserves note attacks, release and expression")
        let follow = ChordFollowMap(mode: .roots, chords: [(0,0,[0]), (0.1,6,[0])])!
        let followed = MidiPlan.build(regions: [region], follow: follow)
        check(followed.events[0].pitch == 60 && followed.controls.first?.midi.ump?.index == 60 && follow.pitch(60, at: 0.125) != 60,
              "native per-note expression stays on actual note-on pitch across mid-note chord change")
        var editedRegion = region; editedRegion.notes[0].pitch = 62; editedRegion.notes[0].channel = 5
        let editedPlan = MidiPlan.build(regions: [editedRegion])
        check(editedPlan.events[0].pitch == 62 && editedPlan.events[0].midi.ump?.channel == 4 && editedPlan.controls.first?.midi.ump?.index == 62 && editedPlan.controls.first?.midi.ump?.channel == 4,
              "native expression follows edited note pitch/channel rather than original controller address")

        let synth = PreviewSynth(), frames = 512
        let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        defer { l.deallocate(); r.deallocate() }
        func energy(_ v: UInt16) -> Double {
            let synth = PreviewSynth(); synth.prepare(sampleRate: 48000)
            input[0] = E(ump: zero.withVelocity(v)); synth.render(frames: frames, left: l, right: r, midi: input, midiCount: 1)
            return (0..<frames).reduce(0) { $0 + Double(l[$1] * l[$1]) }
        }
        let a = energy(0x8001), b = energy(0x81ff)
        check(b > a * 1.02 && a > 0 && energy(0) == 0, "actual stock preview DSP distinguishes 16-bit velocities in same 7-bit bucket")
        synth.prepare(sampleRate: 48000)
        input[0] = E(ump: on); input[1] = E(ump: other)
        synth.render(frames: frames, left: l, right: r, midi: input, midiCount: 2)
        let both = (0..<frames).reduce(0.0) { $0 + Double(l[$1] * l[$1]) }
        let one = energy(on.velocity16)
        check(both > one * 3.99 && both < one * 4.01, "actual preview keeps separate voices for same pitch in two groups")
        input[0] = E(ump: UMPVoice(word0: 0x41B37800, word1: 0)!)
        synth.render(frames: frames, left: l, right: r, midi: input, midiCount: 1)
        let remaining = (0..<frames).reduce(0.0) { $0 + Double(l[$1] * l[$1]) }
        check(remaining > 0 && remaining < both * 0.6, "native All Sound Off removes only its addressed group")
        let transposer = MasterPitchMIDI()
        let translated = UnsafeMutablePointer<E>.allocate(capacity: MasterPitchMIDI.transitionCapacity + 128)
        defer { translated.deallocate() }
        input[0] = E(ump: on, port: 1); input[1] = E(ump: other, port: 1)
        _ = transposer.events(UnsafePointer(input), count: 2, semitones: 0, frames: 64, output: translated, capacity: MasterPitchMIDI.transitionCapacity + 128)
        let (retuned, n) = transposer.events(UnsafePointer(input), count: 0, semitones: 5, frames: 64, output: translated, capacity: MasterPitchMIDI.transitionCapacity + 128)
        let events = (0..<n).map { retuned[$0] }
        let attacks = events.filter { $0.ump?.isNoteOn == true }
        let releases = events.filter { $0.ump?.isNoteOff == true }
        check(attacks.count == 2 && releases.count == 2, "native Master Pitch retune reconstructs independent voices")
        check(Set(attacks.compactMap(\.ump)) == Set([on.withPitch(65), other.withPitch(65)]), "native Master Pitch preserves exact velocity, group and attribute on retrigger")
        check(!MIDIEventOrdering.needsOrdering(retuned, count: n), "native retune respects operation sample order")
        check(UMPVoice(word0: 0x4090bc00, word1: 0) == nil, "reserved note number MSB rejected")
        for i in 0...255 {
            let u = UMPVoice(word0: 0x40123c00 | UInt32(i), word1: 0x81234567)
            check(u?.auxiliary == UInt8(i) && u?.legacyBytes == nil, "full 8-bit native per-note controller index \(i)")
        }
        check(UMPVoice(word0: 0x40c00000, word1: 0x80000000) == nil && UMPVoice(word0: 0x40c00001, word1: 0x00008000) == nil, "malformed 7-bit program/bank values rejected")

        let malformed = Data("{\"word0\":\(UInt32(0x4090bc00)),\"word1\":0}".utf8)
        check((try? decoder.decode(UMPVoice.self, from: malformed)) == nil, "UMP decoder rejects malformed note MSB")
        let shared = MIDIActiveTable()
        let aPlayer = MidiTrackPlayer(usesSharedChase: true), bPlayer = MidiTrackPlayer(usesSharedChase: true)
        var seek = host; seek.frame = 1500; seek.beat = 1500.0 / 24000
        let nativeA = aPlayer.process(frames: 64, host: seek, plan: plan, incoming: input, incomingCount: 0, out: out, capacity: 128, sharedChase: shared)
        check(nativeA > 0 && shared.active == 0 && (0..<nativeA).contains { out[$0].ump?.isNoteOn == true }, "shared render-thread chase reconstructs native clip")
        let nativeB = bPlayer.process(frames: 64, host: seek, plan: .empty, incoming: input, incomingCount: 0, out: out, capacity: 128, sharedChase: shared)
        check(nativeB == 0 && shared.active == 0, "shared chase scratch never leaks notes across tracks")
        check(aPlayer.noteStateBytes < 200 * 1024, "production player note state below 200KiB with shared chase")
        var edited = MidiNote(pitch: 60, startBeats: 0, lengthBeats: 0.25, velocity: 100)
        edited.useNativeDefault()
        check(edited.recordedVoice?.velocity16 == UMPVoice.velocity(100) && edited.recordedRelease?.isNoteOff == true, "new native editor note materialized")
        let table = MIDIActiveTable(capacity: MIDIActiveTable.liveCapacity)
        let held = table.acquire(1)!
        table.entries[held].event = E(ump: on)
        var heldSlots: [UInt32: Int] = [1: held]
        for i in 2...96 { heldSlots[UInt32(i) * 131073] = table.acquire(UInt32(i) * 131073)! }
        var latencies: [UInt64] = []; latencies.reserveCapacity(1000)
        var valid = true
        for block in 0..<1000 {
            let before = DispatchTime.now().uptimeNanoseconds
            for j in 0..<256 {
                let key = UInt32(100_000 + block * 256 + j) &* 131071
                guard let slot = table.acquire(key), table.find(key) == slot else { valid = false; continue }
                table.remove(slot)
            }
            latencies.append(DispatchTime.now().uptimeNanoseconds - before)
        }
        check(valid && table.active == heldSlots.count && heldSlots.allSatisfy { table.find($0.key) == $0.value } && table.entries[held].event.ump == on, "256k endpoint/group churn with sustained notes retains all stable slots")
        latencies.sort(); let p99 = Double(latencies[989]) / 1e6
        print(String(format: "MIDI2 stable table churn p99 %.4f ms per 256 insert/find/remove; reserved %d bytes", p99, table.reservedBytes))
        check(p99 < 1, "bounded high-churn p99 under 1 ms Linux sanity gate")
        check(table.reservedBytes < 24 * 1024, "bounded live MIDI table storage under 24KB")

    }
}
