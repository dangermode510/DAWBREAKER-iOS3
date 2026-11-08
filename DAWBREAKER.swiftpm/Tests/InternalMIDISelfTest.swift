// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Internal MIDI In and MIDI Out Channel self-tests (Model/InternalMIDI.swift)
//
// The pure rules (sources, loops, chain order, the Inspector's choices, rechannelling) and a
// real graph block: a receiver listed BEFORE its source still hears the source's notes in the
// same block, on the source's MIDI Out Channel, and keys aimed at the receiver start at the
// source.

enum InternalMIDISelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // Sources, loops and choices.
        var a = Track(name: "A", kind: .midi)
        var b = Track(name: "B", kind: .midi)
        var c = Track(name: "C", kind: .midi)
        let audio = Track(name: "AUD", kind: .audio)
        b.internalMidiIn = a.id
        c.internalMidiIn = b.id
        check(InternalMIDI.sources([a, b, c, audio]) == [-1, 0, 1, -1], "R INTERNAL MIDI: B takes A, C takes B")
        check(InternalMIDI.roots(InternalMIDI.sources([a, b, c])) == [0, 0, 0], "R INTERNAL MIDI: every chain starts at A")
        check(InternalMIDI.chainOrder(InternalMIDI.sources([c, b, a])) == [1, 0], "R INTERNAL MIDI: B renders before C whatever the track order")
        a.internalMidiIn = c.id                              // A ← C ← B ← A: a loop
        let looped = InternalMIDI.sources([a, b, c])
        check(looped.filter { $0 >= 0 }.count == 2, "R INTERNAL MIDI: a loop is broken (got \(looped))")
        a.internalMidiIn = nil
        var self1 = Track(name: "S", kind: .midi); self1.internalMidiIn = self1.id
        var fromAudio = Track(name: "X", kind: .midi); fromAudio.internalMidiIn = audio.id
        check(InternalMIDI.sources([self1, fromAudio, audio]) == [-1, -1, -1], "R INTERNAL MIDI: no source from itself or an audio track")
        let choicesA = InternalMIDI.choices(for: a.id, in: [a, b, c, audio]).map(\.name)
        check(choicesA.isEmpty, "R INTERNAL MIDI: A can't take B or C (they take A's MIDI) or an audio track (got \(choicesA))")
        let choicesC = InternalMIDI.choices(for: c.id, in: [a, b, c, audio]).map(\.name)
        check(choicesC == ["A", "B"], "R INTERNAL MIDI: C may take A or B (got \(choicesC))")
        check(InternalMIDI.choices(for: audio.id, in: [a, audio]).isEmpty, "R INTERNAL MIDI: audio tracks take no MIDI")

        // Rechannelling.
        check(InternalMIDI.rechannel(0x90, to: 3) == 0x92 && InternalMIDI.rechannel(0xB5, to: 16) == 0xBF,
              "R MIDI OUT CHANNEL: channel messages move to the chosen channel")
        check(InternalMIDI.rechannel(0x93, to: 0) == 0x93 && InternalMIDI.rechannel(0xF8, to: 2) == 0xF8,
              "R MIDI OUT CHANNEL: All and system messages are left alone")

        // Saved and opened again.
        var saved = Track(name: "R", kind: .midi)
        saved.internalMidiIn = a.id; saved.midiOutChannel = 9
        if let data = try? JSONEncoder().encode(saved), let back = try? JSONDecoder().decode(Track.self, from: data) {
            check(back.internalMidiIn == a.id && back.midiOutChannel == 9, "R INTERNAL MIDI: the settings are saved with the project")
        } else {
            check(false, "R INTERNAL MIDI: a track with the settings must save and open")
        }

        // MIDI Input / MIDI In Channel (Model/MIDIInputRouting.swift) are saved too.
        var keyed = Track(name: "K", kind: .midi)
        keyed.midiInputDevice = "KeyStep 37"; keyed.midiInputChannel = 10
        if let data = try? JSONEncoder().encode(keyed), let back = try? JSONDecoder().decode(Track.self, from: data) {
            check(back.midiInputDevice == "KeyStep 37" && back.midiInputChannel == 10, "R MIDI KEYBOARDS: a track's MIDI Input and MIDI In Channel are saved")
        } else {
            check(false, "R MIDI KEYBOARDS: a track with an input device must save and open")
        }

        // Map to Whites is not applied to another track's MIDI (its notes are real pitches).
        let player = MidiTrackPlayer()
        let dMin = MusicScale.named("minor").mask(root: 2)
        player.scaleMask = dMin; player.scaleRoot = 2; player.mapToWhites = true
        let inbox = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 4)
        let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 64)
        defer { inbox.deallocate(); out.deallocate() }
        inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 65, b2: 100)    // F: in D minor
        let stopped = HostTiming(tempo: 120, beat: 0, playing: false, recording: false, sampleRate: 48000, valid: true)
        let n = player.process(frames: 256, host: stopped, plan: .empty, incoming: inbox, incomingCount: 1, out: out, capacity: 64, fromTrack: true)
        check(n == 1 && out[0].b1 == 65, "R INTERNAL MIDI: a source's in-key note plays as it is, not mapped to whites (got \(n > 0 ? Int(out[0].b1) : -1))")

        graphBlock(check)
    }

    /// Two MIDI tracks in a real snapshot: B (listed first) takes A's MIDI; A plays a C4 from
    /// its clip on MIDI Out Channel 3; keys aimed at B reach A first.
    private static func graphBlock(_ check: (Bool, String) -> Void) {
        let sr = 48000.0, frames = 256
        func node(_ kind: TrackKind) -> ChannelNode {
            let n = ChannelNode(id: UUID(), kind: kind, maximumFrames: frames)
            n.configureSmoothing(sampleRate: sr)
            return n
        }
        func entry(_ n: ChannelNode, player: MidiTrackPlayer?, plan: MidiPlan?) -> ChannelEntry {
            ChannelEntry(node: n, slots: [SlotNode?](repeating: nil, count: Rack.totalSlots), midiStages: [], instrument: nil,
                         stockInstrument: nil, inputMonitor: false, automation: nil, player: player, plan: plan, preview: nil, regions: [])
        }
        let aNode = node(.midi), bNode = node(.midi)
        let plan = MidiPlan(events: [MidiPlan.Event(beat: 0, pitch: 60, velocity: 100), MidiPlan.Event(beat: 1, pitch: 60, velocity: 0)])
        var bEntry = entry(bNode, player: MidiTrackPlayer(), plan: .empty)
        bEntry.midiSource = 1
        var aEntry = entry(aNode, player: MidiTrackPlayer(), plan: plan)
        aEntry.midiOutChannel = 3
        aEntry.keyboardAliases = [bNode.id]
        let snap = GraphSnapshot(generation: 0, tracks: [bEntry, aEntry], buses: [], master: entry(node(.master), player: nil, plan: nil),
                                 maximumFrames: frames)
        check(snap.midiChain == [0], "R INTERNAL MIDI: the receiver renders after its source")

        let outL = UnsafeMutablePointer<Float>.allocate(capacity: frames), outR = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        let silence = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        silence.initialize(repeating: 0, count: frames)
        let keys = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 2)
        defer { outL.deallocate(); outR.deallocate(); silence.deallocate(); keys.deallocate() }
        keys[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 10, length: 3, b0: 0x90, b1: 64, b2: 90)
        var monitor = SmoothedValue(1)
        let host = HostTiming(tempo: 120, beat: 0, playing: true, recording: false, sampleRate: sr, valid: true, frame: 0)
        snap.render(frames: frames, playing: true, host: host, positionFrames: 0, monitorLevel: &monitor,
                    midi: UnsafePointer(keys), midiCount: 1, midiTarget: bNode.id,
                    inputL: UnsafePointer(silence), inputR: UnsafePointer(silence), outL: outL, outR: outR)

        let aOut = (0..<aNode.midiOutCount).map { (aNode.midiOut[$0].b0, aNode.midiOut[$0].b1) }
        let bOut = (0..<bNode.midiOutCount).map { (bNode.midiOut[$0].b0, bNode.midiOut[$0].b1) }
        check(aOut.contains { $0 == (0x92, 60) }, "R MIDI OUT CHANNEL: A's clip note leaves on channel 3 (got \(aOut))")
        check(aOut.contains { $0 == (0x92, 64) }, "R INTERNAL MIDI: a key aimed at B is played at A, the head of its chain (got \(aOut))")
        check(bOut.contains { $0 == (0x92, 60) } && bOut.contains { $0 == (0x92, 64) },
              "R INTERNAL MIDI: B plays A's MIDI out in the same block (got \(bOut))")
    }
}
