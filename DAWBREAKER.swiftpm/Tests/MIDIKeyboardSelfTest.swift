// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - External MIDI keyboards self-tests (Model/MIDIInputRouting.swift, Model/MidiControls.swift)
//
// A track's MIDI Input / MIDI In Channel filter (the iPad's own keys always pass), device port
// numbers that survive unplugging, what an unplugged keyboard leaves cleared, and recorded
// controller data: sustain / mod wheel / pitch bend recorded by the player while a take runs,
// placed in regions, played back at the right frame, chased on a locate and put back at stop.
// Pure enough to run on Linux: tools/midikeys/check.sh.

enum MIDIKeyboardSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        routing(check)
        controls(check)
        player(check)
        rapidLiveNoteOrder(check)
        captureAndPlaybackClock(check)
        compensatedCycleRecording(check)
    }

    /// A physical down/up or retrigger can be batched at one sample offset when the
    /// device buffer is large or the main thread is busy. Exercise the real track
    /// player with the MIDI 1 and UMP representations that feed AUv3 schedulers.
    private static func rapidLiveNoteOrder(_ check: (Bool, String) -> Void) {
        let inbox = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 8)
        let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 32)
        defer { inbox.deallocate(); out.deallocate() }
        for rate in [44100.0, 48000.0, 96000.0] {
            for frames in [16, 64, 128, 256, 511, 1024, 2048] {
                for port in [MIDIPortIDs.onScreen, MIDIPortIDs.chordSurface, UInt8(1)] {
                    for native in [false, true] {
                        let player = MidiTrackPlayer()
                        let host = HostTiming(tempo: 120, beat: 0, playing: false, recording: false, sampleRate: rate, valid: true, frame: 0)
                        var allCorrect = true
                        for pitch in 0..<128 {
                            let bytes: [(UInt8, UInt8, UInt8)] = [(0x90, UInt8(pitch), 100), (0x80, UInt8(pitch), 0),
                                                                  (0x90, UInt8(pitch), 92), (0x80, UInt8(pitch), 0)]
                            for (i, message) in bytes.enumerated() {
                                if native, let voice = UMPVoice.fromLegacy(status: message.0, data1: message.1, data2: message.2) {
                                    inbox[i] = AUv3Unit.MIDIEventBytes(ump: voice, port: port)
                                } else {
                                    inbox[i] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: message.0, b1: message.1, b2: message.2, port: port)
                                }
                            }
                            let n = player.process(frames: frames, host: host, plan: .empty, incoming: inbox, incomingCount: 4, out: out, capacity: 32)
                            guard n == 4 else { allCorrect = false; continue }
                            for i in 0..<n {
                                let e = out[i]
                                if e.b0 != bytes[i].0 || e.b1 != bytes[i].1 || e.b2 != bytes[i].2 || e.port != port || e.sampleOffset != 0 || (native && e.nativeVoice?.legacyBytes?.0 != bytes[i].0) {
                                    allCorrect = false
                                }
                            }
                            // A second ordering pass is what the instrument does before scheduling.
                            MIDIEventOrdering.order(out, count: n)
                            if out[0].b0 != 0x90 || out[1].b0 != 0x80 || out[2].b0 != 0x90 || out[3].b0 != 0x80 { allCorrect = false }
                        }
                        check(allCorrect, "R MIDI AUv3: rapid down/up/retrigger FIFO, rate=\(rate), frames=\(frames), port=\(port), native=\(native)")
                    }
                }
            }
        }
        // The region's release still precedes its attack; ordering this mixed block
        // must not invert the live same-pitch down/up, regardless of insertion order.
        let region = MidiTrackPlayer.regionPort
        out[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 64, b2: 90, port: 0)
        out[1] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x80, b1: 64, b2: 0, port: 0)
        out[2] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 60, b2: 100, port: region)
        out[3] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x80, b1: 60, b2: 0, port: region)
        MIDIEventOrdering.order(out, count: 4)
        check((0..<4).map { out[$0].port } == [region, 0, 0, region] &&
              (0..<4).map { out[$0].b0 } == [0x80, 0x90, 0x80, 0x90],
              "R MIDI AUv3: region release and retrigger stay ordered without inverting the live tap")
    }

    /// Through the same per-source graph clock and actual player/record ring used by
    /// the typing keyboard. Normal compensated and low-latency instrument paths must
    /// both record at the heard musical beat, never at a later callback frame.
    private static func captureAndPlaybackClock(_ check: (Bool, String) -> Void) {
        let inbox = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 2)
        let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 64)
        defer { inbox.deallocate(); out.deallocate() }
        for sr in [44100.0, 48000.0, 96000.0] {
            for tempo in [71.3, 93.0, 120.0, 193.0] {
                let fpb = sr * 60 / tempo
                let downbeat = Int64((4 * fpb).rounded())
                for block in [64, 128, 256, 511, 1024] {
                    for pdc in [0, 2304] {
                        let hardware = Int(sr * 0.003) + block
                        let offset = block - 1
                        for live in [false, true] {
                            for port in [MIDIPortIDs.onScreen, UInt8(1)] {
                                let player = MidiTrackPlayer()
                                let callback = downbeat + Int64(hardware + pdc - offset)
                                var h = HostTiming(tempo: tempo, beat: Double(callback) / fpb,
                                                   playing: true, recording: true, sampleRate: sr,
                                                   valid: true, frame: callback)
                                h.liveShiftBeats = Double(pdc) / fpb
                                h.midiInputShiftBeats = Double(hardware) / fpb
                                let clock = h.captureTiming(livePath: live, externalInput: true)
                                inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: Int32(offset), length: 3, b0: 0x90, b1: 60, b2: 100, port: port)
                                let on = player.process(frames: block, host: clock, plan: .empty,
                                                        incoming: inbox, incomingCount: 1, out: out, capacity: 64)
                                check(on == 1 && out[0].sampleOffset == Int32(offset),
                                      "R TIMING: recording clock must not shift audible live input")
                                let releaseFrame = callback + Int64(block * 3)
                                h.frame = releaseFrame
                                h.beat = Double(releaseFrame) / fpb
                                inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: Int32(offset), length: 3, b0: 0x80, b1: 60, b2: 0, port: port)
                                _ = player.process(frames: block, host: h.captureTiming(livePath: live, externalInput: true), plan: .empty,
                                                   incoming: inbox, incomingCount: 1, out: out, capacity: 64)
                                var got: [BeatEventRing.Item] = []
                                player.recordRing.drain { got.append($0) }
                                check(got.count == 2 &&
                                      abs(got[0].beat * fpb - Double(downbeat)) < 1e-5 &&
                                      abs(got[1].beat * fpb - Double(downbeat + Int64(block * 3))) < 1e-5,
                                      "R TIMING: typed/hardware note onset and release at heard beat, sr=\(sr) bpm=\(tempo) block=\(block) pdc=\(pdc) live=\(live)")
                                if got.count == 2 {
                                    let plan = MidiPlan(events: [
                                        .init(beat: got[0].beat, pitch: 60, velocity: 100, noteStartBeat: got[0].beat),
                                        .init(beat: got[1].beat, pitch: 60, velocity: 0, noteStartBeat: got[0].beat)])
                                    let playback = MidiTrackPlayer()
                                    let origin = downbeat - Int64(offset)
                                    h = HostTiming(tempo: tempo, beat: Double(origin) / fpb, playing: true,
                                                   sampleRate: sr, valid: true, frame: origin)
                                    let n = playback.process(frames: block, host: h, plan: plan, incoming: inbox,
                                                             incomingCount: 0, out: out, capacity: 64)
                                    check(n == 1 && out[0].b0 & 0xF0 == 0x90 && out[0].sampleOffset == Int32(offset),
                                          "R TIMING: recorded note replays at exactly its stored sample")
                                }
                            }
                        }
                        // Non-target project source and Internal MIDI in a normal compensated
                        // track stay on the song clock; no accidental hardware correction.
                        let callback = downbeat - Int64(offset)
                        var h = HostTiming(tempo: tempo, beat: Double(callback) / fpb, playing: true,
                                           recording: true, sampleRate: sr, valid: true, frame: callback)
                        h.liveShiftBeats = Double(pdc) / fpb
                        h.midiInputShiftBeats = Double(hardware) / fpb
                        let projectClock = h.captureTiming(livePath: false, externalInput: false)
                        check(projectClock.liveShiftBeats == 0 && projectClock.midiInputShiftBeats == 0,
                              "R TIMING: unrelated project source does not get keyboard shifts")
                        let routed = MidiTrackPlayer()
                        inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: Int32(offset), length: 3, b0: 0x90, b1: 67, b2: 100)
                        _ = routed.process(frames: block, host: projectClock, plan: .empty, incoming: inbox,
                                           incomingCount: 1, out: out, capacity: 64, fromTrack: true)
                        var internalEvents: [BeatEventRing.Item] = []
                        routed.recordRing.drain { internalEvents.append($0) }
                        check(internalEvents.count == 1 && abs(internalEvents[0].beat * fpb - Double(downbeat)) < 1e-5,
                              "R TIMING: internally forwarded event keeps its song frame")

                        // A note right on a fractional-frame downbeat must be scheduled, not
                        // mistaken for an already-played early note at a seek or cycle restart.
                        let hStart = HostTiming(tempo: tempo, beat: Double(downbeat) / fpb, playing: true,
                                                sampleRate: sr, valid: true, frame: downbeat)
                        let silentPlan = MidiPlan(events: [
                            .init(beat: 4, pitch: 60, velocity: 100, chance: 0),
                            .init(beat: 4.5, pitch: 60, velocity: 0)])
                        let skip = MidiTrackPlayer()
                        let skipCount = skip.process(frames: block, host: hStart, plan: silentPlan, incoming: inbox,
                                                     incomingCount: 0, out: out, capacity: 64)
                        check(skipCount == 0, "R TIMING: downbeat Chance 0 remains silent across rounding/seek")
                        let playPlan = MidiPlan(events: [
                            .init(beat: 4, pitch: 60, velocity: 100),
                            .init(beat: 4.5, pitch: 60, velocity: 0)])
                        let play = MidiTrackPlayer()
                        let count = play.process(frames: block, host: hStart, plan: playPlan, incoming: inbox,
                                                 incomingCount: 0, out: out, capacity: 64)
                        check(count == 1 && out[0].sampleOffset == 0 && MidiTrackPlayer.songFrame(4, fpb) == downbeat,
                              "R TIMING: exact downbeat note starts at frame zero, never after the click")
                    }
                }
            }
        }
    }

    /// Live typing and Play Surface events arrive on the render clock, even when the
    /// preceding lap is still audible. The real player/record ring, model pass state,
    /// and recorded plan must preserve the final chord and the next lap's first chord.
    private static func compensatedCycleRecording(_ check: (Bool, String) -> Void) {
        let inbox = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 8)
        let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 128)
        defer { inbox.deallocate(); out.deallocate() }
        for rate in [44100.0, 48000.0, 96000.0] {
            for tempo in [71.3, 120.0, 193.0] {
                let fpb = rate * 60 / tempo
                for block in [64, 256, 511, 1024] {
                    for cycleBars in [1, 4] {
                        let startBeat = cycleBars == 1 ? 8.0 : 0
                        let startFrame = Int64((startBeat * fpb).rounded())
                        let endFrame = Int64(((startBeat + Double(cycleBars * 4)) * fpb).rounded())
                        let span = endFrame - startFrame
                        let actualStart = Double(startFrame) / fpb, actualEnd = Double(endFrame) / fpb
                        for live in [false, true] {
                            for pdc in [0, 2304] {
                                for port in [MIDIPortIDs.onScreen, MIDIPortIDs.chordSurface] {
                                    let hardware = Int64(rate * 0.003) + Int64(block)
                                    let delay = hardware + Int64(pdc)
                                    let baseLap: UInt32 = 19
                                    let player = MidiTrackPlayer()
                                    var lastRendered: Int64 = 0
                                    func send(_ heardTime: Int64, _ notes: [Int], _ on: Bool) {
                                        let renderTime = heardTime + delay
                                        let local = renderTime % span
                                        // Simulate an input arriving within the callback, and never
                                        // let its sub-block straddle the actual render cycle end.
                                        let offset = min(Int64(block - 1), local, max(0, renderTime - lastRendered))
                                        let raw = startFrame + local - offset
                                        var h = HostTiming(tempo: tempo, beat: Double(raw) / fpb,
                                                           playing: true, recording: true, sampleRate: rate,
                                                           valid: true, recordFromBeat: actualStart, frame: raw,
                                                           clock: renderTime - offset, run: 7,
                                                           lap: baseLap + UInt32(renderTime / span),
                                                           liveShiftBeats: Double(pdc) / fpb,
                                                           midiInputShiftBeats: Double(hardware) / fpb,
                                                           captureCycleStartBeat: actualStart, captureCycleEndBeat: actualEnd,
                                                           captureCycleRunLap: baseLap)
                                        h = h.captureTiming(livePath: live, externalInput: true)
                                        for (i, pitch) in notes.enumerated() {
                                            inbox[i] = AUv3Unit.MIDIEventBytes(sampleOffset: Int32(offset), length: 3,
                                                b0: on ? 0x90 : 0x80, b1: UInt8(pitch), b2: on ? 100 : 0, port: port)
                                        }
                                        let n = player.process(frames: Int(offset + 1), host: h, plan: .empty,
                                                               incoming: inbox, incomingCount: notes.count, out: out, capacity: 128)
                                        check(n == notes.count && (0..<n).allSatisfy { out[$0].sampleOffset == Int32(offset) },
                                              "R CYCLE RECORD: audible input never moves or resets at the boundary")
                                        lastRendered = renderTime + 1
                                    }
                                    let chord = [60, 64, 67]
                                    let finalOn = Int64((Double((cycleBars - 1) * 4) * fpb).rounded())
                                    for bar in 0..<(cycleBars - 1) {
                                        let at = Int64((Double(bar * 4) * fpb).rounded())
                                        send(at, chord, true); send(at + Int64(fpb), chord, false)
                                    }
                                    send(finalOn, chord, true)
                                    send(span - Int64(fpb / 2), [64], false)
                                    // This attack is physically played BEFORE the audible cycle ends
                                    // but arrives AFTER the raw render has wrapped.
                                    let late = span - max(1, delay / 2)
                                    send(late, [72, 76], true)
                                    // No MIDI input at the actual audible boundary. The open chord
                                    // must be finalized there even if there is no later event.
                                    send(span, [], false)
                                    send(span + Int64(fpb / 8), [60, 67, 72, 76], false)
                                    // Genuine next-lap attack including a reused pitch.
                                    let nextOn = span + Int64(fpb / 4)
                                    send(nextOn, chord, true)
                                    send(nextOn + Int64(fpb / 2), chord, false)
                                    var items: [BeatEventRing.Item] = []
                                    player.recordRing.drain { items.append($0) }
                                    let attacks = items.filter { !$0.cycleBoundary && $0.status & 0xF0 == 0x90 }
                                    let marker = items.indices.filter { items[$0].cycleBoundary }
                                    check(marker.count == 1 && items[marker[0]].cycleLap == baseLap + 1
                                          && abs(items[marker[0]].beat - actualEnd) < 1e-9,
                                          "R CYCLE RECORD: exactly one quiet audible-lap boundary")
                                    let lateItems = attacks.filter { [72, 76].contains(Int($0.data1)) }
                                    check(lateItems.count == 2 && lateItems.allSatisfy {
                                        $0.cycleLap == baseLap && abs($0.beat * fpb - Double(startFrame + late)) < 1e-5
                                    }, "R CYCLE RECORD: post-render-wrap attack stays in the prior audible lap")
                                    let nextItems = attacks.filter { $0.cycleLap == baseLap + 1 }
                                    check(nextItems.count == 3 && nextItems.allSatisfy {
                                        abs($0.beat * fpb - Double(startFrame + nextOn - span)) < 1e-5
                                    }, "R CYCLE RECORD: genuine post-audible-wrap attack stays in the new pass")

                                    // Use the exact note completion and write-pass helpers called by
                                    // Session+Record, including explicit lap rather than decreasing
                                    // (possibly out-of-order) note onsets.
                                    var pass = MIDICycleRecordPass(), open: [UInt32: MIDIRecordOpen] = [:]
                                    var notes: [(lap: UInt32, note: MidiNote)] = []
                                    var transitions = 0, lastStart = -Double.infinity
                                    func write(_ o: MIDIRecordOpen, _ end: Double, _ lap: UInt32, boundary: Bool = false) {
                                        let bounds = o.completedBounds(quantizedStart: o.beat, rawEnd: end,
                                                                       cycleEnd: actualEnd, forcedBoundary: boundary)
                                        if pass.beginsWritePass(lap: lap, start: bounds.start, lastStart: lastStart, cycling: true) {
                                            transitions += 1; lastStart = bounds.start
                                        } else { lastStart = max(lastStart, bounds.start) }
                                        notes.append((lap, MidiNote(pitch: o.pitch, startBeats: bounds.start, lengthBeats: bounds.end - bounds.start, velocity: o.velocity)))
                                    }
                                    for item in items {
                                        guard let lap = item.cycleLap else { check(false, "R CYCLE RECORD: missing pass"); continue }
                                        if let prior = pass.observe(lap) {
                                            for o in open.values { write(o, actualEnd, prior, boundary: true) }
                                            open.removeAll()
                                        }
                                        if item.cycleBoundary { continue }
                                        if item.status & 0xF0 == 0x90 && item.data2 > 0 {
                                            open[item.noteKey] = MIDIRecordOpen(pitch: Int(item.data1), beat: item.beat, velocity: Int(item.data2), channel: 0, voice: item.voice)
                                        } else if let o = open.removeValue(forKey: item.noteKey) { write(o, item.beat, lap) }
                                    }
                                    let previous = notes.filter { $0.lap == baseLap }.map { $0.note }
                                    let next = notes.filter { $0.lap == baseLap + 1 }.map { $0.note }
                                    check(transitions == 1 && open.isEmpty && previous.count == cycleBars * 3 + 2 && next.count == 3,
                                          "R CYCLE RECORD: previous chord, reused pitch, and next pass stay separate exactly once")
                                    let held = previous.filter { $0.pitch != 64 && $0.startBeats * fpb >= Double(startFrame + finalOn) - 0.01 }
                                    check(held.count == 4 && held.allSatisfy { abs($0.endBeats - actualEnd) < 1e-9 && $0.lengthBeats > 0 },
                                          "R CYCLE RECORD: held final chord clips at the true boundary, not one short tick")
                                    check(previous.filter { [72,76].contains($0.pitch) }.allSatisfy {
                                        abs($0.startBeats * fpb - Double(startFrame + late)) < 1e-5
                                    }, "R CYCLE RECORD: preserve even sub-minimum boundary onset rather than rushing it")

                                    // Actual playback plan of the previous pass: every saved onset
                                    // lands on its recorded sample, including the final late chord.
                                    var region = Region(kind: .midi, name: "CYCLE", startBeats: actualStart, lengthBeats: actualEnd - actualStart)
                                    region.notes = previous.map { var n = $0; n.startBeats -= actualStart; return n }
                                    let plan = MidiPlan.build(regions: [region])
                                    let actual = plan.events.filter { $0.velocity > 0 }.map { MidiTrackPlayer.songFrame($0.beat, fpb) }.sorted()
                                    let expected = previous.map { MidiTrackPlayer.songFrame($0.startBeats, fpb) }.sorted()
                                    check(actual == expected, "R CYCLE RECORD: actual replay plan has all original onset samples")
                                }
                            }
                        }
                    }
                }
            }
        }
        // Overlap modes share pass bookkeeping: release order in one lap must
        // not look like a wrap, and a silent boundary creates no new empty take.
        var pass = MIDICycleRecordPass()
        check(pass.observe(8) == nil && !pass.beginsWritePass(lap: 8, start: 12, lastStart: -.infinity, cycling: true)
              && !pass.beginsWritePass(lap: 8, start: 4, lastStart: 12, cycling: true)
              && pass.observe(9) == 8 && pass.observe(9) == nil
              && pass.beginsWritePass(lap: 9, start: 1, lastStart: 12, cycling: true)
              && !pass.beginsWritePass(lap: 9, start: 0, lastStart: 1, cycling: true),
              "R CYCLE RECORD: out-of-order releases and controller-first new passes do not create duplicate takes")
        // Quiet non-target players must not enqueue boundary or panic events during
        // another track's take. A fresh take's count-in must not wrap into the
        // previous run even if the global lap counter is already nonzero.
        let quiet = MidiTrackPlayer()
        let fpb = 24_000.0
        for lap in UInt32(91)..<UInt32(112) {
            let h = HostTiming(tempo: 120, beat: 0, playing: true, recording: true, sampleRate: 48_000,
                               valid: true, frame: 0, run: 8, lap: lap, captureCycleStartBeat: 0,
                               captureCycleEndBeat: 16, captureCycleRunLap: 91)
            _ = quiet.process(frames: 256, host: h, plan: .empty, incoming: inbox, incomingCount: 0, out: out, capacity: 128)
        }
        var quietEvents = 0
        quiet.recordRing.drain { _ in quietEvents += 1 }
        check(quietEvents == 0, "R CYCLE RECORD: unrelated silent tracks create no markers or takes")
        var countIn = HostTiming(tempo: 120, beat: 7.5, playing: true, recording: true, sampleRate: 48_000,
                                 valid: true, recordFromBeat: 8, frame: 180_000, run: 9, lap: 91,
                                 liveShiftBeats: 0.125, midiInputShiftBeats: 0.125,
                                 captureCycleStartBeat: 8, captureCycleEndBeat: 24, captureCycleRunLap: 91)
        let count = countIn.midiRecordPosition(frame: 0, framesPerBeat: fpb)
        check(count.lap == 91 && count.beat == 7.25, "R CYCLE RECORD: count-in stays before the first lap")
        countIn.beat = 8
        let first = countIn.midiRecordPosition(frame: 0, framesPerBeat: fpb)
        check(first.lap == 91 && first.beat == 7.75, "R CYCLE RECORD: first raw cycle start never wraps a new take")
        // Same completion helper used on Stop. A held note stays at its exact
        // unquantized start; stopping and a boundary use their real end.
        let stopping = MIDIRecordOpen(pitch: 63, beat: 15.5, velocity: 100, channel: 0, voice: nil)
        let stopped = stopping.completedBounds(quantizedStart: 15.5, rawEnd: 15.8, cycleEnd: 16)
        let crossedStop = stopping.completedBounds(quantizedStart: 15.5, rawEnd: 16, cycleEnd: 16, forcedBoundary: true)
        check(stopped.start == 15.5 && abs(stopped.end - 15.8) < 1e-9 && crossedStop.start == 15.5 && crossedStop.end == 16,
              "R CYCLE RECORD: abrupt stop and post-wrap stop preserve the actual final note duration")
        // Quantization must not move a late, already-voiced chord to the next pass.
        let open = MIDIRecordOpen(pitch: 60, beat: 15.98, velocity: 100, channel: 0, voice: nil)
        let clipped = open.completedBounds(quantizedStart: 16, rawEnd: 16, cycleEnd: 16, forcedBoundary: true)
        check(clipped.start == 15.98 && clipped.end == 16, "R CYCLE RECORD: a quantized edge preserves its real in-pass attack")
    }

    // MARK: Routing

    private static func routing(_ check: (Bool, String) -> Void) {
        var ids = MIDIPortIDs()
        let keyA = ids.id(for: "Keys 37"), pads = ids.id(for: "Pad Grid"), again = ids.id(for: "Keys 37")
        check(keyA == 1 && pads == 2 && again == 1, "R MIDI KEYBOARDS: each device keeps one port number (got \(keyA), \(pads), \(again))")
        check(keyA != MIDIPortIDs.onScreen, "R MIDI KEYBOARDS: no device shares the iPad's own port")

        let all = MIDIInputFilter.all
        check(all.accepts(port: keyA, status: 0x90) && all.accepts(port: pads, status: 0x9F), "R MIDI KEYBOARDS: All takes every device and channel")
        let onlyKeys = MIDIInputRouting.filter(device: "Keys 37", channel: nil, portID: { ids.id(for: $0) })
        check(onlyKeys.accepts(port: keyA, status: 0x90) && !onlyKeys.accepts(port: pads, status: 0x90),
              "R MIDI KEYBOARDS: a track set to one device ignores the others")
        check(onlyKeys.accepts(port: MIDIPortIDs.onScreen, status: 0x90), "R MIDI KEYBOARDS: the typing keyboard and Play Surface always play")
        let ch10 = MIDIInputRouting.filter(device: nil, channel: 10, portID: { ids.id(for: $0) })
        check(ch10.accepts(port: pads, status: 0x99) && !ch10.accepts(port: pads, status: 0x90) && !ch10.accepts(port: keyA, status: 0xB0),
              "R MIDI KEYBOARDS: MIDI In Channel 10 takes channel 10 only")
        let both = MIDIInputRouting.filter(device: "Pad Grid", channel: 2, portID: { ids.id(for: $0) })
        check(both.accepts(port: pads, status: 0xE1) && !both.accepts(port: pads, status: 0xE0) && !both.accepts(port: keyA, status: 0xE1),
              "R MIDI KEYBOARDS: device and channel together")
        let later = MIDIInputRouting.filter(device: "Not Plugged In Yet", channel: nil, portID: { ids.id(for: $0) })
        check(later.port == ids.id(for: "Not Plugged In Yet") && later.port != 0,
              "R MIDI KEYBOARDS: a device not plugged in yet has its number ready, so it plays the moment it connects")

        let choices = MIDIInputRouting.deviceChoices(connected: ["Keys 37", "Network Session 1"], current: "Old Keyboard")
        check(choices.map(\.label) == ["Keys 37", "Network Session 1", "Old Keyboard (not connected)"],
              "R MIDI KEYBOARDS: the menu lists connected devices and keeps the track's own (got \(choices.map(\.label)))")
        check(MIDIInputRouting.deviceChoices(connected: ["A", "A"], current: "A").count == 1, "R MIDI KEYBOARDS: no repeats in the menu")

        let release = MIDIInputRouting.releaseMessages()
        check(release.count == 48 && release.contains { $0 == (0xB3, 64, 0) } && release.contains { $0 == (0xEF, 0, 64) } && release.contains { $0 == (0xB0, 123, 0) },
              "R MIDI KEYBOARDS: an unplugged keyboard leaves pedal up, bend centred, notes off on all 16 channels")

        // The Projects page: only messages that let go pass (Engine/MIDIInput.swift › setNotesBlocked).
        let passes: [(UInt8, UInt8, UInt8)] = [(0x80, 60, 0), (0x92, 60, 0), (0xB0, 123, 0), (0xBF, 120, 0)]
        let dropped: [(UInt8, UInt8, UInt8)] = [(0x90, 60, 100), (0x9F, 36, 1), (0xB0, 64, 127), (0xB0, 1, 90), (0xE0, 0, 96), (0xD0, 80, 0), (0xA0, 60, 50), (0xC0, 5, 0)]
        check(passes.allSatisfy { MIDIInputRouting.isRelease(status: $0.0, data1: $0.1, data2: $0.2) }
              && !dropped.contains { MIDIInputRouting.isRelease(status: $0.0, data1: $0.1, data2: $0.2) },
              "R PROJECTS PAGE SILENT: behind the Projects page no key, pedal, wheel or bend plays; only note offs and all-notes-off pass")
        check(release.allSatisfy { $0.0 & 0xF0 != 0x90 },
              "R PROJECTS PAGE SILENT: opening the page only lets go (pedal up, bend centred, all notes off), never plays")
    }

    // MARK: Controller data

    private static func controls(_ check: (Bool, String) -> Void) {
        let pedal = MidiControl.from(status: 0xB0, data1: 64, data2: 127, beat: 1)
        let bend = MidiControl.from(status: 0xE0, data1: 0, data2: 0x60, beat: 2)
        let press = MidiControl.from(status: 0xD0, data1: 50, data2: 0, beat: 3)
        check(pedal == MidiControl(beat: 1, controller: 64, value: 127), "R MIDI CONTROLS: sustain pedal is recorded")
        check(bend?.controller == MidiControl.pitchBend && bend?.value == 0x60 << 7, "R MIDI CONTROLS: pitch bend keeps 14 bits")
        check(press?.controller == MidiControl.pressure && press?.value == 50, "R MIDI CONTROLS: channel pressure is recorded")
        check(MidiControl.from(status: 0xB0, data1: 123, data2: 0, beat: 0) == nil && MidiControl.from(status: 0x90, data1: 60, data2: 1, beat: 0) == nil,
              "R MIDI CONTROLS: All Notes Off and notes are not controller data")
        if let bend {
            let b = bend.bytes
            check(b == (0xE0, 0, 0x60), "R MIDI CONTROLS: a bend plays back as it came in")
        }

        // Window: a pedal left down at a region's end is let up there; mod wheel is left alone.
        var placed: [(Double, MidiControl)] = []
        let cs = [MidiControl(beat: 0.5, controller: 64, value: 127), MidiControl(beat: 1, controller: 1, value: 90),
                  MidiControl(beat: 6, controller: 64, value: 0)]
        MidiControls.window(cs, offset: 0, windowEnd: 4, base: 8) { placed.append(($0, $1)) }
        check(placed.count == 3 && placed[0].0 == 8.5 && placed[2].0 == 12 && placed[2].1.controller == 64 && placed[2].1.value == 0,
              "R MIDI CONTROLS: a trimmed region lets the pedal up at its end (got \(placed.map { ($0.0, $0.1.controller, $0.1.value) }))")

        // A looped region repeats its controls.
        var r = Region(kind: .midi, name: "R", startBeats: 4, lengthBeats: 8)
        r.looped = true; r.loopLengthBeats = 4
        r.controls = [MidiControl(beat: 0, controller: 64, value: 127), MidiControl(beat: 3, controller: 64, value: 0)]
        let played = r.playedControls()
        check(played.map(\.beat) == [4, 7, 8, 11], "R MIDI CONTROLS: a loop plays its pedal every repeat (got \(played.map(\.beat)))")

        // Replace recording and time order.
        let old = [MidiControl(beat: 1, controller: 64, value: 127), MidiControl(beat: 2, controller: 1, value: 3), MidiControl(beat: 3, controller: 64, value: 0)]
        let kept = MidiControls.replacing(old, controller: 64, from: 0, to: 2.5)
        check(kept.count == 2 && kept[0].controller == 1 && kept[1].beat == 3, "R MIDI CONTROLS: Replace clears only that controller's moves it recorded over")
        let ins = MidiControls.inserted(MidiControl(beat: 2, controller: 7, value: 1), into: old)
        check(ins.map(\.beat) == [1, 2, 2, 3] && ins[2].controller == 7, "R MIDI CONTROLS: a move lands in time order")
        let sum = MidiControls.summary(old)
        check(sum == [MidiControls.Summary(controller: 1, count: 1), MidiControls.Summary(controller: 64, count: 2)], "R MIDI CONTROLS: the menu counts each controller")

        // Saved and opened again; stretched with its region.
        if let data = try? JSONEncoder().encode(r), let back = try? JSONDecoder().decode(Region.self, from: data) {
            check(back.controls == r.controls, "R MIDI CONTROLS: controller data is saved with the project")
        } else {
            check(false, "R MIDI CONTROLS: a region with controller data must save and open")
        }
        let wide = r.stretched(toStart: 4, end: 20)
        check(wide.controls.map(\.beat) == [0, 6], "R MIDI CONTROLS: ⌥-stretching a clip stretches its controller data")

        // The plan: controls sorted, a reset added at the window end.
        var plain = Region(kind: .midi, name: "P", startBeats: 0, lengthBeats: 4)
        plain.notes = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1, velocity: 100)]
        plain.controls = [MidiControl(beat: 0, controller: 64, value: 127)]
        let plan = MidiPlan.build(regions: [plain])
        check(plan.controls.count == 2 && plan.controls[0].b0 == 0xB0 && plan.controls[1].beat == 4 && plan.controls[1].b2 == 0,
              "R MIDI CONTROLS: the plan plays the pedal and lets it up at the clip's end")
        check(plan.controlSlots == [64], "R MIDI CONTROLS: the plan knows which controllers to chase")
    }

    // MARK: The player

    private static func player(_ check: (Bool, String) -> Void) {
        check(MIDIEventClock.eventTime(blockStart: 24_000, offset: 240) == 24_240
              && MIDIEventClock.eventTime(blockStart: 24_480, offset: 0) == 24_480,
              "R MIDI AUv3: events use the unit's render sample clock, including offsets")
        let frames = 480                          // 120 BPM, 48 kHz: 24 000 frames a beat
        let inbox = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 8)
        let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 256)
        defer { inbox.deallocate(); out.deallocate() }
        func host(beat: Double, frame: Int64, playing: Bool = true, recording: Bool = false) -> HostTiming {
            HostTiming(tempo: 120, beat: beat, playing: playing, recording: recording, sampleRate: 48000, valid: true, frame: frame)
        }
        func events(_ n: Int) -> [(UInt8, UInt8, UInt8)] { (0..<n).map { (out[$0].b0, out[$0].b1, out[$0].b2) } }
        out[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 100, length: 3, b0: 0x90, b1: 60, b2: 100)
        out[1] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 60, b2: 0)
        out[2] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0xB0, b1: 64, b2: 127)
        out[3] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 62, b2: 100)
        MIDIEventOrdering.order(out, count: 4)
        check((0..<4).map { out[$0].sampleOffset } == [0, 0, 0, 100]
              && events(4).map { $0.0 } == [0x90, 0xB0, 0x90, 0x90]
              && out[0].b2 == 0,
              "R MIDI AUv3: mixed live, controller and clip events reach processors in sample order")

        var overlap = Region(kind: .midi, name: "OVERLAP", startBeats: 0, lengthBeats: 2)
        overlap.notes = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1),
                         MidiNote(pitch: 60, startBeats: 0.5, lengthBeats: 1)]
        let overlapPlan = MidiPlan.build(regions: [overlap])
        let overlapPlayer = MidiTrackPlayer()
        _ = overlapPlayer.process(frames: 12_000, host: host(beat: 0, frame: 0), plan: overlapPlan, incoming: inbox, incomingCount: 0, out: out, capacity: 256)
        var n = overlapPlayer.process(frames: 12_000, host: host(beat: 0.5, frame: 12_000), plan: overlapPlan, incoming: inbox, incomingCount: 0, out: out, capacity: 256)
        check(events(n).map { $0.0 } == [0x80, 0x90], "R MIDI OVERLAP: a same-pitch retrigger releases then sounds")
        n = overlapPlayer.process(frames: 12_000, host: host(beat: 1, frame: 24_000), plan: overlapPlan, incoming: inbox, incomingCount: 0, out: out, capacity: 256)
        check(!events(n).contains { $0.0 == 0x80 }, "R MIDI OVERLAP: the first note's tail cannot silence the second")
        n = overlapPlayer.process(frames: 12_000, host: host(beat: 1.5, frame: 36_000), plan: overlapPlan, incoming: inbox, incomingCount: 0, out: out, capacity: 256)
        check(events(n).contains { $0.0 == 0x80 }, "R MIDI OVERLAP: the second note releases at its own end")

        // The track's input filter drops another device's keys.
        let p = MidiTrackPlayer()
        p.inputFilter = MIDIInputFilter(port: 2, channel: 0)
        inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 60, b2: 100, port: 1)
        inbox[1] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 62, b2: 80, port: 2)
        inbox[2] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 64, b2: 70, port: 0)
        n = p.process(frames: frames, host: host(beat: 0, frame: 0, playing: false), plan: .empty, incoming: inbox, incomingCount: 3, out: out, capacity: 256)
        let got = events(n)
        check(got.count == 2 && got[0] == (0x90, 62, 80) && got[1] == (0x90, 64, 70),
              "R MIDI KEYBOARDS: the track plays its device and the iPad's keys only, velocity kept (got \(got))")

        // Sustain, mod wheel and bend pass through live and are recorded while a take runs.
        let rec = MidiTrackPlayer()
        inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0xB0, b1: 64, b2: 127, port: 1)
        inbox[1] = AUv3Unit.MIDIEventBytes(sampleOffset: 240, length: 3, b0: 0xB0, b1: 1, b2: 90, port: 1)
        inbox[2] = AUv3Unit.MIDIEventBytes(sampleOffset: 240, length: 3, b0: 0xE0, b1: 0, b2: 0x50, port: 1)
        inbox[3] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0xB0, b1: 123, b2: 0, port: 0)
        var h = host(beat: 4, frame: 96_000, recording: true)
        h.recordFromBeat = 4
        n = rec.process(frames: frames, host: h, plan: .empty, incoming: inbox, incomingCount: 3, out: out, capacity: 256)
        check(events(n).count == 3, "R MIDI CONTROLS: pedal, mod wheel and bend reach the instrument")
        var recorded: [BeatEventRing.Item] = []
        rec.recordRing.drain { recorded.append($0) }
        check(recorded.count == 3 && recorded[0].beat == 4 && recorded[0].data1 == 64 && abs(recorded[1].beat - 4.01) < 1e-9 && recorded[2].status == 0xE0,
              "R MIDI CONTROLS: the take records them at their beats (got \(recorded.map { ($0.beat, $0.status, $0.data1) }))")
        let retrigger = MidiTrackPlayer()
        inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 60, b2: 100, port: 1)
        inbox[1] = AUv3Unit.MIDIEventBytes(sampleOffset: 240, length: 3, b0: 0x90, b1: 60, b2: 90, port: 1)
        inbox[2] = AUv3Unit.MIDIEventBytes(sampleOffset: 400, length: 3, b0: 0x80, b1: 60, b2: 0, port: 1)
        _ = retrigger.process(frames: frames, host: h, plan: .empty, incoming: inbox, incomingCount: 3, out: out, capacity: 256)
        var retriggered: [BeatEventRing.Item] = []
        retrigger.recordRing.drain { retriggered.append($0) }
        check(retriggered.map { $0.status & 0xF0 } == [0x90, 0x80, 0x90, 0x80]
              && retriggered[1].beat == retriggered[2].beat,
              "R MIDI RECORD: a repeated pitch closes the first onset before the second")
        // The count-in and no-take checks below play the controllers again (the retrigger check
        // above reused the inbox for its notes).
        inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0xB0, b1: 64, b2: 127, port: 1)
        inbox[1] = AUv3Unit.MIDIEventBytes(sampleOffset: 240, length: 3, b0: 0xB0, b1: 1, b2: 90, port: 1)
        inbox[2] = AUv3Unit.MIDIEventBytes(sampleOffset: 240, length: 3, b0: 0xE0, b1: 0, b2: 0x50, port: 1)
        // During the count-in, moves are kept on the first beat; not recording: nothing kept.
        var countIn = host(beat: 2, frame: 48_000, recording: true)
        countIn.recordFromBeat = 4
        n = rec.process(frames: frames, host: countIn, plan: .empty, incoming: inbox, incomingCount: 1, out: out, capacity: 256)
        recorded = []; rec.recordRing.drain { recorded.append($0) }
        check(recorded.count == 1 && recorded[0].beat == 4, "R MIDI CONTROLS: a pedal pressed in the count-in is down from the first beat (got \(recorded.map { ($0.beat, $0.status, $0.data1, $0.data2) }))")
        n = rec.process(frames: frames, host: host(beat: 6, frame: 144_000 + 480), plan: .empty, incoming: inbox, incomingCount: 3, out: out, capacity: 256)
        recorded = []; rec.recordRing.drain { recorded.append($0) }
        check(recorded.isEmpty, "R MIDI CONTROLS: nothing is recorded without a take")

        // A performer plays against the mix as heard. Output latency and PDC move the saved
        // note earlier together; an Internal MIDI source keeps its song-clock position.
        var timing = host(beat: 4, frame: 96_000, recording: true)
        timing.liveShiftBeats = 0.25
        timing.midiInputShiftBeats = 0.01
        inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 240, length: 3, b0: 0x90, b1: 60, b2: 100, port: 1)
        inbox[1] = AUv3Unit.MIDIEventBytes(sampleOffset: 360, length: 3, b0: 0x80, b1: 60, b2: 0, port: 1)
        let playedKeys = MidiTrackPlayer()
        _ = playedKeys.process(frames: frames, host: timing, plan: .empty, incoming: inbox, incomingCount: 2, out: out, capacity: 256)
        var aligned: [BeatEventRing.Item] = []
        playedKeys.recordRing.drain { aligned.append($0) }
        check(aligned.count == 2 && abs(aligned[0].beat - 3.75) < 1e-9 && abs(aligned[1].beat - 3.755) < 1e-9,
              "R MIDI RECORD LATENCY: live note onset and release land where the heard mix was")
        if aligned.count == 2 {
            var replayRegion = Region(kind: .midi, name: "TIMING", startBeats: 0, lengthBeats: 8)
            replayRegion.notes = [MidiNote(pitch: 60, startBeats: aligned[0].beat,
                                           lengthBeats: max(MidiNote.minimumLengthBeats, aligned[1].beat - aligned[0].beat), velocity: 100)]
            let replay = MidiTrackPlayer()
            let replayHost = host(beat: 3.75, frame: 90_000)
            let count = replay.process(frames: frames, host: replayHost, plan: MidiPlan.build(regions: [replayRegion]),
                                       incoming: inbox, incomingCount: 0, out: out, capacity: 256)
            check(count >= 1 && out[0].b0 & 0xF0 == 0x90 && out[0].sampleOffset == 0,
                  "R MIDI RECORD LATENCY: the saved note replays on the beat heard during recording")
        }
        let forwarded = MidiTrackPlayer()
        _ = forwarded.process(frames: frames, host: timing, plan: .empty, incoming: inbox, incomingCount: 2, out: out, capacity: 256, fromTrack: true)
        aligned = []; forwarded.recordRing.drain { aligned.append($0) }
        check(aligned.count == 2 && abs(aligned[0].beat - 3.76) < 1e-9,
              "R MIDI RECORD LATENCY: Internal MIDI is not shifted by the hardware output route")
        let afterFX = MidiTrackPlayer()
        afterFX.captureTapped(UnsafePointer(inbox), count: 2, frames: frames, host: timing)
        aligned = []; afterFX.recordRing.drain { aligned.append($0) }
        check(aligned.count == 2 && abs(aligned[0].beat - 3.75) < 1e-9,
              "R MIDI RECORD LATENCY: Record MIDI to Track Here uses the same alignment")

        // An instrument's own notes (BreaKing's LOOP hits): recorded on the song's beat with no live
        // shift, the count-in left out, nothing without a take, Flashback untouched; the keys that
        // start the loop are not recorded (process with record: false).
        let own = MidiTrackPlayer()
        var take = host(beat: 4, frame: 96_000, recording: true)
        take.recordFromBeat = 4
        take.liveShiftBeats = 0.25
        inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 48, b2: 100, port: 0)
        _ = own.process(frames: frames, host: take, plan: .empty, incoming: inbox, incomingCount: 1, out: out, capacity: 256, record: false)
        own.captureOwnNote(frame: 240, status: 0x90, pitch: 49, velocity: 64, host: take)
        own.captureOwnNote(frame: 479, status: 0x80, pitch: 49, velocity: 0, host: take)
        own.closeOwnNotes(frames: frames, host: take)
        var ownTake: [BeatEventRing.Item] = []
        own.recordRing.drain { ownTake.append($0) }
        check(ownTake.count == 2 && ownTake[0].status == 0x90 && ownTake[0].data1 == 49 && ownTake[0].data2 == 64
              && abs(ownTake[0].beat - 4.01) < 1e-9 && ownTake[1].status == 0x80 && abs(ownTake[1].beat - (4 + 479.0 / 24_000)) < 1e-9,
              "R BREAKING LOOP NOTES: the instrument's own notes are the take, on their beats, the key that started them is not (got \(ownTake.map { ($0.beat, $0.status, $0.data1) }))")
        var early = host(beat: 2, frame: 48_000, recording: true)
        early.recordFromBeat = 4
        own.captureOwnNote(frame: 0, status: 0x90, pitch: 48, velocity: 100, host: early)
        own.captureOwnNote(frame: 0, status: 0x90, pitch: 48, velocity: 100, host: host(beat: 6, frame: 144_000))
        ownTake = []; own.recordRing.drain { ownTake.append($0) }
        check(ownTake.isEmpty && own.flashback.snapshot().isEmpty, "R BREAKING LOOP NOTES: none from the count-in or without a take, none in Flashback Capture")

        // Playback: the recorded pedal goes down at its frame, before the chord on the same beat.
        var region = Region(kind: .midi, name: "T", startBeats: 0, lengthBeats: 8)
        region.notes = [MidiNote(pitch: 60, startBeats: 1, lengthBeats: 1, velocity: 100)]
        region.controls = [MidiControl(beat: 1, controller: 64, value: 127), MidiControl(beat: 3, controller: 64, value: 0),
                           MidiControl(beat: 5, controller: 64, value: 127)]
        let plan = MidiPlan.build(regions: [region])
        let play = MidiTrackPlayer()
        // Block covering beat 1 (frame 24 000): start just before it.
        n = play.process(frames: frames, host: host(beat: 1 - 0.01, frame: 24_000 - 240), plan: plan, incoming: inbox, incomingCount: 0, out: out, capacity: 256)
        let first = events(n)
        check(first.count == 2 && first[0] == (0xB0, 64, 127) && first[1].0 == 0x90 && out[0].sampleOffset == 240,
              "R MIDI CONTROLS: the pedal plays at its frame, ahead of the note (got \(first), at \(n > 0 ? Int(out[0].sampleOffset) : -1))")
        // Locate into the middle of the second press (beat 6): the pedal is chased down at frame 0.
        let chase = MidiTrackPlayer()
        n = chase.process(frames: frames, host: host(beat: 6, frame: 144_000), plan: plan, incoming: inbox, incomingCount: 0, out: out, capacity: 256)
        let chased = events(n)
        check(chased.contains { $0 == (0xB0, 64, 127) } && out[0].sampleOffset == 0, "R MIDI CONTROLS: starting mid-pedal chases it down (got \(chased))")
        // Locate to beat 4 (between the first release and the second press): chased up.
        n = chase.process(frames: frames, host: host(beat: 4, frame: 96_000), plan: plan, incoming: inbox, incomingCount: 0, out: out, capacity: 256)
        let moved = events(n)
        check(moved.first.map { $0 == (0xB0, 64, 0) } == true && !moved.contains { $0 == (0xB0, 64, 127) },
              "R MIDI CONTROLS: locating past a release lets the pedal up (got \(moved))")
        // Stop while the plan holds the pedal: it is let up.
        _ = chase.process(frames: frames, host: host(beat: 6, frame: 144_000), plan: plan, incoming: inbox, incomingCount: 0, out: out, capacity: 256)
        n = chase.process(frames: frames, host: host(beat: 6.01, frame: 144_480, playing: false), plan: plan, incoming: inbox, incomingCount: 0, out: out, capacity: 256)
        check(events(n).contains { $0 == (0xB0, 64, 0) }, "R MIDI CONTROLS: stop lets a recorded pedal up (got \(events(n)))")
    }
}
