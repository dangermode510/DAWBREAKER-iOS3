import Foundation

var passed = 0
func check(_ okay: Bool, _ message: String) {
    if !okay { fatalError(message) }
    passed += 1
}

func clickBlock(_ click: MetronomeClick, delay: VariableDelay, config: MetronomeConfig,
                position: Int64, frames: Int, framesPerBeat: Double,
                left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
    AudioEngine.forEachMetronomeStep(position: position, frames: frames,
                                     framesPerStep: framesPerBeat / Double(config.divisionsPerBeat)) { at, step in
        if let kind = config.event(atStep: step, beatsPerBar: 4) {
            let sound = config.sound(kind)
            click.schedule(frame: at, hz: sound.hz, level: sound.level)
        }
    }
    let active = click.isBusy
    if active { click.render(frames: frames, tone: config.tone, volume: config.volume, left: left, right: right) }
    else { left.update(repeating: 0, count: frames); right.update(repeating: 0, count: frames) }
    if delay.delay > 0 {
        _ = delay.process(left, right, silent: !active, frames: frames)
    }
}

// Real imported-clip mixer, direct-delay and master-delay lines, and click voice on the
// same grid. Exact frame at bar 1, at a fractional-frame later downbeat, and in a block
// where the downbeat is at its last sample. Different callback sizes and PDC.
for sr in [44100.0, 48000.0, 96000.0] {
    for bpm in [71.3, 93.0, 120.0, 134.7, 193.0] {
        let fpb = sr * 60 / bpm
        for block in [64, 128, 256, 511, 1024] {
            for pdc in [0, 27, 2304] {
                let masterLatency = pdc / 3
                let rackLatency = pdc - masterLatency
                let plan = DelayCompensation.plan(rack: [0, rackLatency], targets: [-1, -1], order: [0, 1],
                                                  sends: [[], []], trackCount: 2, summing: [false, false],
                                                  live: [false, false], masterRack: masterLatency, sendSlots: 0)
                check(plan.output[0] == rackLatency && plan.total == pdc, "project PDC path")
                for beat in [0.0, 4.0, 12.0] {
                    let start = AudioEngine.frame(atBeat: beat, framesPerBeat: fpb)
                    let positions = beat == 0 ? [start] : [start, start - Int64(block - 1)]
                    for origin in positions {
                        let click = MetronomeClick()
                        click.prepare(sampleRate: sr)
                        let config = MetronomeConfig.make(MetronomeSettings(), beatsPerBar: 4)
                        let delay = VariableDelay()
                        delay.setDelay(plan.total)
                        let clipDelay = CompensationDelay(delay: plan.output[0])
                        let master = CompensationDelay(delay: masterLatency)
                        let sourceL = UnsafeMutablePointer<Float>.allocate(capacity: 4)
                        let sourceR = UnsafeMutablePointer<Float>.allocate(capacity: 4)
                        sourceL.initialize(repeating: 0, count: 4)
                        sourceR.initialize(repeating: 0, count: 4)
                        sourceL[0] = 1; sourceR[0] = 1
                        let buffer = ClipBuffer(frames: 4, left: sourceL, right: sourceR)
                        let region = RegionPlay(startFrames: start, endFrames: start + 4, offsetFrames: 0, looped: false,
                                                gain: 1, buffer: buffer, contentFrames: 4,
                                                startBeats: beat, offsetBeats: 0, lengthBeats: 4 / fpb)
                        let cl = SampleBuffer(capacity: block), cr = SampleBuffer(capacity: block)
                        let al = SampleBuffer(capacity: block), ar = SampleBuffer(capacity: block)
                        var frame = origin, clickAt: Int64?, audioAt: Int64?
                        repeat {
                            clickBlock(click, delay: delay, config: config, position: frame, frames: block,
                                       framesPerBeat: fpb, left: cl.pointer, right: cr.pointer)
                            al.clear(block); ar.clear(block)
                            if region.endFrames > frame && region.startFrames < frame + Int64(block) {
                                ChannelNode.mixRegion(region, buffer: buffer, from: max(region.startFrames, frame),
                                                      to: min(region.endFrames, frame + Int64(block)), blockStart: frame,
                                                      left: al.pointer, right: ar.pointer)
                            }
                            _ = clipDelay.process(al.pointer, ar.pointer, silent: false, into: al.pointer, ar.pointer, frames: block)
                            _ = master.process(al.pointer, ar.pointer, silent: false, into: al.pointer, ar.pointer, frames: block)
                            for i in 0..<block {
                                if clickAt == nil && cl.pointer[i] != 0 { clickAt = frame + Int64(i) }
                                if audioAt == nil && al.pointer[i] != 0 { audioAt = frame + Int64(i) }
                            }
                            frame += Int64(block)
                        } while frame <= start + Int64(pdc)
                        check(clickAt == start + Int64(pdc) && audioAt == clickAt,
                              "first audible click and imported impulse align exactly: sr=\(sr) bpm=\(bpm) bf=\(block) pdc=\(pdc) beat=\(beat); got \(String(describing: audioAt)), \(String(describing: clickAt))")
                    }
                }
            }
            // Count-in: first click after preroll, next downbeat immediately at take start,
            // independent of buffer boundaries. Render a complete count, not a fixed 4/4 tempo.
            let takeStart = AudioEngine.frame(atBeat: 0, framesPerBeat: fpb)
            let preroll = Int64(AudioEngine.countInPreRollSeconds * sr)
            let countOrigin = AudioEngine.takeStartFrame(recordFrom: takeStart, countInBeats: 4, framesPerBeat: fpb, preRollFrames: preroll)
            var at = countOrigin, count: [Int64] = []
            while at < takeStart + Int64(block) {
                AudioEngine.forEachCountInClick(position: at, frames: block, recordFrom: takeStart, beats: 4, framesPerBeat: fpb) { frame, _ in
                    count.append(at + Int64(frame))
                }
                at += Int64(block)
            }
            check(count.count == 4 && count.first == countOrigin + preroll && count.last == takeStart - AudioEngine.frame(atBeat: 1, framesPerBeat: fpb),
                  "count-in stays on grid through its last beat")
            // A cycle split lands back on the first frame (not a truncated/advanced frame).
            let loopFrom = AudioEngine.frame(atBeat: 4, framesPerBeat: fpb)
            let loopTo = AudioEngine.frame(atBeat: 8, framesPerBeat: fpb)
            let split = AudioEngine.framesToCycleEnd(block, position: loopTo - 3, playing: true,
                                                    cycleOn: true, cycleStart: loopFrom, cycleEnd: loopTo)
            var first: [Int64] = []
            AudioEngine.forEachMetronomeStep(position: loopFrom, frames: block - split, framesPerStep: fpb / 4) { offset, step in
                if offset == 0 { first.append(step) }
            }
            check(split == 3 && first == [16], "exact downbeat remains at cycle start after a split")
        }
    }
}

// Normal compensated route has independent output/send alignment; actual
// audio input monitoring still uses its existing always-live exception.
let routedPlan = DelayCompensation.plan(rack: [0, 0, 507], targets: [-1, -1, -1], order: [0, 1, 2],
                                        sends: [[0], [], []], trackCount: 2, summing: [false, false, true],
                                        live: [false, true, false], masterRack: 31, sendSlots: 1)
check(routedPlan.output[0] == 507 && routedPlan.sends[0][0] + 507 + routedPlan.output[2] == routedPlan.masterInput &&
      routedPlan.total == 538 && routedPlan.output[1] == 0,
      "MIDI playback direct/send paths align; monitored audio path remains direct")
check(MIDILiveTiming.hasWrittenPlayback(at: 0, ownWritten: [true, false, false], sources: [-1, 0, 1]) &&
      MIDILiveTiming.hasWrittenPlayback(at: 2, ownWritten: [true, false, false], sources: [-1, 0, 1]) &&
      !MIDILiveTiming.hasWrittenPlayback(at: 2, ownWritten: [false, false, false], sources: [-1, 0, 1]) &&
      MIDILiveTiming.hasWrittenPlayback(at: 2, ownWritten: [false, true, false], sources: [-1, 0, 1]) &&
      !MIDILiveTiming.hasWrittenPlayback(at: 0, ownWritten: [false, false], sources: [1, 0]),
      "Internal MIDI destinations retain playback timing for written ancestor notes and bounded cycles")

// Reproduce the *actual* early-note scenario: a take is recorded against the
// compensated click and the same selected track replays using its shared synth.
// Old graph omitted the live MIDI track's route delay even after Stop/Space;
// 2304 frames early = 48ms at 48kHz. Normal-mode capture previously had the
// opposite error (no heard-mix correction). Verify both fail directions and
// render an actual typed note to a region, through the real stock preview synth.
for sr in [44100.0, 48000.0, 96000.0] {
    for bpm in [93.0, 120.0, 134.7, 193.0] {
        let fpb = sr * 60 / bpm
        let downbeat = AudioEngine.frame(atBeat: 4, framesPerBeat: fpb)
        for block in [64, 128, 256, 511, 1024] {
            for rackLatency in [0, 2304] {
                let hardware = Int(RecordLatency.midiFrames(outputLatency: 0.003, ioBuffer: Double(block) / sr, sampleRate: sr))
                let oldLivePlan = DelayCompensation.plan(rack: [0, rackLatency], targets: [-1, -1], order: [0, 1],
                                                         sends: [[], []], trackCount: 2, summing: [false, false],
                                                         live: [true, false], masterRack: 0, sendSlots: 0)
                let plan = DelayCompensation.plan(rack: [0, rackLatency], targets: [-1, -1], order: [0, 1],
                                                  sends: [[], []], trackCount: 2, summing: [false, false],
                                                  live: [false, false], masterRack: 0, sendSlots: 0)
                check(oldLivePlan.total - oldLivePlan.output[0] == rackLatency && plan.total == plan.output[0],
                      "old selected-track playback was early by its missing PDC; new normal route aligns")
                for live in [false, true] {
                    check(MIDILiveTiming.bypassCompensation(livePath: live, playing: false, recording: false, hasWrittenPlayback: true) == live,
                          "stopped keyboard audition retains live path")
                    check(MIDILiveTiming.bypassCompensation(livePath: live, playing: true, recording: true, hasWrittenPlayback: true) == live,
                          "recording retains live path")
                    check(MIDILiveTiming.bypassCompensation(livePath: live, playing: true, recording: false, hasWrittenPlayback: false) == live,
                          "empty instrument retains live path")
                    let bypass = MIDILiveTiming.bypassCompensation(livePath: live, playing: true, recording: false, hasWrittenPlayback: true)
                    check(!bypass, "same selected instrument after Stop/Space must compensate written playback")

                    let player = MidiTrackPlayer()
                    let incoming = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1)
                    let events = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 64)
                    defer { incoming.deallocate(); events.deallocate() }
                    let callback = downbeat + Int64(hardware + plan.total)
                    var record = HostTiming(tempo: bpm, beat: Double(callback) / fpb, playing: true,
                                            recording: true, sampleRate: sr, valid: true, frame: callback, run: 1)
                    record.liveShiftBeats = Double(plan.total) / fpb
                    record.midiInputShiftBeats = Double(hardware) / fpb
                    incoming.initialize(to: .init(sampleOffset: 0, length: 3, b0: 0x90, b1: 60, b2: 100, port: MIDIPortIDs.onScreen))
                    _ = player.process(frames: block, host: record.captureTiming(livePath: live, externalInput: true), plan: .empty,
                                       incoming: incoming, incomingCount: 1, out: events, capacity: 64)
                    // Note ends two beats later; no tempo/quantize changes.
                    let release = callback + Int64((2 * fpb).rounded())
                    record.frame = release; record.beat = Double(release) / fpb
                    incoming[0].b0 = 0x80; incoming[0].b2 = 0
                    _ = player.process(frames: block, host: record.captureTiming(livePath: live, externalInput: true), plan: .empty,
                                       incoming: incoming, incomingCount: 1, out: events, capacity: 64)
                    var captured: [BeatEventRing.Item] = []
                    player.recordRing.drain { captured.append($0) }
                    check(captured.count == 2 && abs(captured[0].beat * fpb - Double(downbeat)) < 1e-5 &&
                          abs((captured[1].beat - captured[0].beat) * fpb - Double(release - callback)) < 1e-5,
                          "actual take captured both onset and duration at the audible beat, no faster or slower tempo")
                    if !live {
                        // The old non-live graph clock zeroed both offsets; this would land
                        // later by exactly route + PDC. The fix is not a guessed constant.
                        let old = record.captureTiming(livePath: false, externalInput: false)
                        let legacy = MidiTrackPlayer()
                        var oldOn = old
                        oldOn.beat = Double(callback) / fpb; oldOn.frame = callback
                        incoming[0].b0 = 0x90; incoming[0].b2 = 100
                        _ = legacy.process(frames: block, host: oldOn, plan: .empty, incoming: incoming,
                                           incomingCount: 1, out: events, capacity: 64)
                        var late: [BeatEventRing.Item] = []
                        legacy.recordRing.drain { late.append($0) }
                        check(late.count == 1 && abs((late[0].beat - captured[0].beat) * fpb - Double(hardware + plan.total)) < 1e-5,
                              "reproduced old default-mode late timing, now eliminated")
                    }

                    // As the recorded notes become a stored region, keep the same selected
                    // target and replay it in a new run; both pitch and timing are preserved.
                    var region = Region(kind: .midi, name: "Timing test", startBeats: 0, lengthBeats: 8)
                    region.notes = [MidiNote(pitch: 60, startBeats: captured[0].beat,
                                             lengthBeats: captured[1].beat - captured[0].beat, velocity: 100)]
                    let midiPlan = MidiPlan.build(regions: [region])
                    // Stop/Space leaves same player (no artificial fresh track to hide bug).
                    var stopped = record
                    stopped.playing = false; stopped.recording = false; stopped.run = 2
                    _ = player.process(frames: block, host: stopped, plan: midiPlan, incoming: incoming,
                                       incomingCount: 0, out: events, capacity: 64)
                    let synth = PreviewSynth(); synth.prepare(sampleRate: sr)
                    let click = MetronomeClick(); click.prepare(sampleRate: sr)
                    let clickLine = VariableDelay(); clickLine.setDelay(plan.total)
                    let audioLine = CompensationDelay(delay: plan.output[0])
                    let al = SampleBuffer(capacity: block), ar = SampleBuffer(capacity: block)
                    let cl = SampleBuffer(capacity: block), cr = SampleBuffer(capacity: block)
                    // Simulate old sound in the compensated ring before the live take.
                    al.pointer[0] = -1; ar.pointer[0] = -1
                    _ = audioLine.process(al.pointer, ar.pointer, silent: false, into: al.pointer, ar.pointer, frames: 1)
                    if live { audioLine.discard() }
                    // For ordinary normal-mode playback use an empty new line; in Low
                    // Latency Mode the same prebuilt line was discarded during the take.
                    let playbackLine = live ? audioLine : CompensationDelay(delay: plan.output[0])
                    let config = MetronomeConfig.make(MetronomeSettings(), beatsPerBar: 4)
                    var frame = downbeat, clickAt: Int64?, noteAt: Int64?
                    repeat {
                        let h = HostTiming(tempo: bpm, beat: Double(frame) / fpb, playing: true,
                                           sampleRate: sr, valid: true, frame: frame, run: 3)
                        let n = player.process(frames: block, host: h, plan: midiPlan, incoming: incoming,
                                               incomingCount: 0, out: events, capacity: 64)
                        synth.render(frames: block, left: al.pointer, right: ar.pointer, midi: events, midiCount: n)
                        if !bypass {
                            _ = playbackLine.process(al.pointer, ar.pointer, silent: false, into: al.pointer, ar.pointer, frames: block)
                        }
                        clickBlock(click, delay: clickLine, config: config, position: frame, frames: block,
                                   framesPerBeat: fpb, left: cl.pointer, right: cr.pointer)
                        for i in 0..<block {
                            if cl.pointer[i] != 0 && clickAt == nil { clickAt = frame + Int64(i) }
                            if al.pointer[i] != 0 && noteAt == nil { noteAt = frame + Int64(i) }
                        }
                        frame += Int64(block)
                    } while frame <= downbeat + Int64(plan.total + 1)
                    // PreviewSynth's oscillator starts at phase 0, so first nonzero is
                    // one sample after its MIDI onset; the click's noise starts at onset.
                    check(clickAt == downbeat + Int64(plan.total) && noteAt == downbeat + Int64(plan.total + 1),
                          "actual recorded MIDI waveform aligns with the click after Stop/Space, live=\(live) sr=\(sr) bpm=\(bpm) block=\(block) pdc=\(rackLatency); note=\(String(describing: noteAt)) click=\(String(describing: clickAt))")
                }
            }
        }
    }
}

// Re-enable a fixed PDC line previously bypassed for a live take. No stale
// audio may arrive at the later transport run's start (or after the new click).
for d in [1, 127, 2304] {
    let line = CompensationDelay(delay: d)
    let l = SampleBuffer(capacity: 256), r = SampleBuffer(capacity: 256)
    l.pointer[0] = -9; r.pointer[0] = -9
    _ = line.process(l.pointer, r.pointer, silent: false, into: l.pointer, r.pointer, frames: 1)
    line.discard()
    var at = 0, detected: [Int] = []
    while at <= d {
        l.clear(256); r.clear(256)
        if at == 0 { l.pointer[0] = 1; r.pointer[0] = 2 }
        _ = line.process(l.pointer, r.pointer, silent: at > 0, into: l.pointer, r.pointer, frames: 256)
        for i in 0..<256 where l.pointer[i] != 0 || r.pointer[i] != 0 {
            detected.append(at + i)
            check(l.pointer[i] == 1 && r.pointer[i] == 2, "fixed line discards the old take entirely")
        }
        at += 256
    }
    check(detected == [d], "normal PDC resumes exactly after the bypassed take")
}

// Project the *visual* transport onto the heard clock using measured route and PDC
// (not a guessed correction, not the user's record offset). A four-bar 134.7 BPM
// cycle is the same grid as the report. The original telemetry remains unchanged.
for sr in [44100.0, 48000.0, 96000.0] {
    for bpm in [93.0, 120.0, 134.7, 193.0] {
        let fpb = sr * 60 / bpm
        for block in [64, 256, 1024] {
            for pdc in [0, 2304, 5500] {
                let route = RecordLatency.midiFrames(outputLatency: 0.003, ioBuffer: Double(block) / sr, sampleRate: sr)
                let delay = route + Int64(pdc)
                let start = AudioEngine.frame(atBeat: 0, framesPerBeat: fpb)
                let end = AudioEngine.frame(atBeat: 16, framesPerBeat: fpb)
                let pre = AudioEngine.takeStartFrame(recordFrom: start, countInBeats: 4, framesPerBeat: fpb,
                                                    preRollFrames: Int64(AudioEngine.countInPreRollSeconds * sr))
                for origin in [start, pre] {
                    let span = end - start
                    let firstLapLength = end - origin
                    let baseClock: Int64 = 123456
                    let baseLap: UInt32 = 9
                    var t = TransportTelemetry()
                    t.sampleRate = sr; t.tempo = bpm; t.playing = true; t.loopEnabled = true
                    t.audibleDelayFrames = delay; t.audibleRunStart = origin; t.audibleRunClock = baseClock
                    t.audibleRunLap = baseLap; t.audibleCycleStart = start; t.audibleCycleEnd = end
                    func song(_ elapsed: Int64) -> (Int64, UInt32) {
                        if elapsed < firstLapLength { return (origin + elapsed, baseLap) }
                        let after = elapsed - firstLapLength
                        return (start + after % span, baseLap + UInt32(1 + after / span))
                    }
                    let samples: [Int64] = [0, min(1, delay), delay / 2, delay, delay + 1,
                                            firstLapLength - 1, firstLapLength, firstLapLength + delay / 2,
                                            firstLapLength + delay, firstLapLength + delay + 1,
                                            firstLapLength + span + delay / 2]
                    for elapsed in samples {
                        let raw = song(elapsed)
                        t.positionFrames = raw.0; t.lap = raw.1; t.clockFrames = baseClock + elapsed
                        let shown = t.alignedForDisplay()
                        let heard = song(max(0, elapsed - delay))
                        check(shown.positionFrames == heard.0 && shown.lap == heard.1 &&
                              t.positionFrames == raw.0 && t.lap == raw.1 && shown.clockFrames == t.clockFrames,
                              "visual playhead follows heard beat through start/count-in/repeated cycle")
                    }
                    t.playing = false
                    let stopped = t.alignedForDisplay()
                    check(stopped.positionFrames == t.positionFrames && stopped.lap == t.lap, "stopped locate remains immediate")
                }
            }
        }
    }
}

// New run while the old click is still pending in a long delay: no ghost click before
// the new run's aligned downbeat. O(1) invalidation is also used when PDC length changes.
for d in [1, 127, 2304, VariableDelay.capacity - 1] {
    let click = MetronomeClick(); click.prepare(sampleRate: 48000)
    let line = VariableDelay(); line.setDelay(d)
    let cl = SampleBuffer(capacity: 256), cr = SampleBuffer(capacity: 256)
    click.schedule(frame: 0, hz: 784, level: 1)
    click.render(frames: 1, tone: 0.33, volume: 1, left: cl.pointer, right: cr.pointer)
    _ = line.process(cl.pointer, cr.pointer, silent: false, frames: 1)
    click.schedule(frame: 0, hz: 400, level: 1) // an old queued click too
    click.reset(); line.reset()
    check(!click.isBusy && !line.isBusy && line.delay == d, "new run invalidates old click and delay")
    // An impulse into the actual line must not read any stale samples.
    var at = 0, detected: [Int] = []
    while at <= d {
        cl.clear(256); cr.clear(256)
        if at == 0 { cl.pointer[0] = 1; cr.pointer[0] = 2 }
        _ = line.process(cl.pointer, cr.pointer, silent: at > 0, frames: 256)
        for i in 0..<256 where cl.pointer[i] != 0 || cr.pointer[i] != 0 {
            detected.append(at + i)
            check(cl.pointer[i] == 1 && cr.pointer[i] == 2, "only new stereo impulse survives")
        }
        at += 256
    }
    check(detected == [d], "delay after transport reset starts exactly at its new arrival")
    line.setDelay(d == 1 ? 3 : 1)
    check(!line.isBusy, "delay length change invalidates old history")
}

print("transport timing: \(passed) passed")

// A different tag in every source frame, including samples deliberately hidden
// outside the chosen span. Exercise the actual mixer across asynchronous blocks,
// Export Clip, prefetch and per-viewport waveform mapping against an independent oracle.
let beforeLoops = passed
for rate in [44100.0, 48000.0, 96000.0] {
    for tempo in [71.3, 120, 134.7, 193] {
        let fpb = rate * 60 / tempo
        for (anchor, offset, period, looping) in [(3, 3, 7, true), (3, 6, 7, true),
                                                  (25, 25, 9, true), (-3, -1, 7, true),
                                                  (3, 3, 7, false), (25, 25, 9, false)] {
            let n = 29, length = 43, start: Int64 = 125
            let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
            let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
            for i in 0..<n { l[i] = Float(i + 1) / 32; r[i] = -Float(i + 1) / 64 }
            let buffer = ClipBuffer(frames: n, left: l, right: r)
            for (fi, fo, db) in [(0, 0, 0.0), (4, 9, -3.0), (43, 0, -12.0)] {
                let g = Float(pow(10, db / 20))
                let region = RegionPlay(startFrames: start, endFrames: start + Int64(length),
                                        offsetFrames: Int64(offset), looped: looping, gain: g, buffer: buffer,
                                        contentFrames: Int64(period), startBeats: 0, offsetBeats: Double(offset) / fpb,
                                        lengthBeats: Double(length) / fpb, fadeInFrames: Int64(fi), fadeOutFrames: Int64(fo),
                                        loopAnchorFrames: Int64(anchor))
                let exported = AudioClipEdits.rendered(left: l, right: r, frames: n, offset: offset, count: length,
                                                       loopFrames: looping ? period : nil, gainDecibels: db,
                                                       fadeIn: fi, fadeOut: fo, loopAnchor: anchor)
                var expectedL: [Float] = [], expectedR: [Float] = []
                var indexes: [Int] = []
                for k in 0..<length {
                    let i = looping ? anchor + ((offset + k - anchor) % period + period) % period : offset + k
                    indexes.append(i)
                    let gain = g * (fi > 0 && k < fi ? sinf(Float(k) / Float(fi) * .pi / 2) : 1)
                                 * (fo > 0 && k >= length - fo ? sinf(Float(length - k) / Float(fo) * .pi / 2) : 1)
                    expectedL.append(i >= 0 && i < n ? l[i] * gain : 0)
                    expectedR.append(i >= 0 && i < n ? r[i] * gain : 0)
                }
                check(exported.left == expectedL && exported.right == expectedR, "export repeats selected source only")
                for block in [1, 5, 16, 64] {
                    var gotL: [Float] = [], gotR: [Float] = []
                    for k in stride(from: 0, to: length, by: block) {
                        let count = min(block, length - k)
                        let ol = SampleBuffer(capacity: block), or = SampleBuffer(capacity: block)
                        ol.clear(block); or.clear(block)
                        let from = start + Int64(k)
                        ChannelNode.mixRegion(region, buffer: buffer, from: from, to: from + Int64(count), blockStart: from,
                                              left: ol.pointer, right: or.pointer)
                        gotL += Array(UnsafeBufferPointer(start: ol.pointer, count: count))
                        gotR += Array(UnsafeBufferPointer(start: or.pointer, count: count))
                    }
                    check(zip(gotL, expectedL).allSatisfy { abs($0 - $1) < 1e-6 } &&
                          zip(gotR, expectedR).allSatisfy { abs($0 - $1) < 1e-6 }, "live and export samples/fades are identical")
                }
                let runs = region.sourceRuns(from: start, to: start + Int64(length))
                check(runs.flatMap { Array($0.0..<$0.1) } == indexes.filter { $0 >= 0 && $0 < n }, "prefetch visits same source runs")
            }
            // Keep exact integer frame values in this fixture at every sample rate.
            let offBeat = (Double(offset) + (offset >= 0 ? 0.001 : -0.001)) / fpb
            let anchBeat = (Double(anchor) + (anchor >= 0 ? 0.001 : -0.001)) / fpb
            for viewport in [0, 5, 19] {
                let segments = WaveLayout.region(width: 23, from: Double(viewport), fullWidth: Double(length),
                                                 offsetBeats: offBeat, lengthBeats: Double(length) / fpb, looped: looping,
                                                 contentFrames: n, framesPerBeat: fpb,
                                                 loopLengthBeats: Double(period) / fpb, loopAnchorBeats: anchBeat)
                for x in 0..<min(23, length - viewport) {
                    let k = viewport + x
                    let i = looping ? anchor + ((offset + k - anchor) % period + period) % period : offset + k
                    let segment = segments.first { $0.x0 <= Double(x) + 0.5 && $0.x1 > Double(x) + 0.5 }
                    check((i < 0 || i >= n) ? segment == nil :
                          segment.map { Int($0.frame(atX: Double(x) + 0.5).rounded(.down)) == i } == true,
                          "waveform viewport shows the same source frame or silence")
                }
            }
        }
    }
}
// Looping a left-trimmed region must not reintroduce hidden source. Subsequent
// scissors/trim-to-cycle moves phase, not the saved repeat's start and length.
var loopRegion = Region(kind: .audio, name: "Tagged", startBeats: 4, lengthBeats: 2)
loopRegion.offsetBeats = 1.5
loopRegion.setLooping(true)
loopRegion.lengthBeats = 9
let cutLoop = AudioClipEdits.trimmed(loopRegion, toStart: 8.75, end: 12)!
check(cutLoop.audioLoopAnchor == 1.5 && cutLoop.audioLoopPeriod == 2 && cutLoop.offsetBeats == 2.25, "trim retains loop anchor and phase")
for k in 0..<50 {
    let d = Double(k) / 32
    check(cutLoop.audioSourceBeat(local: d) == loopRegion.audioSourceBeat(local: d + 4.75), "phase continues after left trim")
}
let data = try! JSONEncoder().encode(cutLoop)
let decoded = try! JSONDecoder().decode(Region.self, from: data)
check(decoded == cutLoop && decoded.audioLoopAnchor == 1.5, "loop anchor survives project recall")
var legacy = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
legacy.removeValue(forKey: "audioLoopAnchorBeats")
let old = try! JSONDecoder().decode(Region.self, from: JSONSerialization.data(withJSONObject: legacy))
check(old.audioLoopAnchor == old.offsetBeats, "legacy clip starts repeat at its saved offset")
var unlooped = cutLoop
unlooped.setLooping(false)
check(unlooped.audioLoopAnchorBeats == nil && unlooped.audioSourceBeat(local: 3) == 5.25, "loop off reads contiguous source")
let reversedAnchor = 10 - cutLoop.audioLoopAnchor - cutLoop.audioLoopPeriod
var reversed = cutLoop
reversed.offsetBeats = AudioClipEdits.reversedOffset(cutLoop, contentBeats: 10)
reversed.audioLoopAnchorBeats = reversedAnchor
for k in 0..<26 {
    let d = (Double(k) + 0.5) / 8
    check(abs(reversed.audioSourceBeat(local: d) + cutLoop.audioSourceBeat(local: cutLoop.lengthBeats - d) - 10) < 1e-8, "reverse mirrors partial loop phase")
}
// Preserve legacy leading silence at a nonnegative anchor without changing the
// explicit negative source window of a reversed, partial-file repeat.
let preFileLoop = AudioLoopWindow(offset: -2500, anchor: 0, period: 1000, frames: 1000)
let firstSilentRun = preFileLoop.run(at: 0, remaining: 3000)
check(firstSilentRun.source == nil && firstSilentRun.count == 2500, "loop before frame zero stays silent until actual source")
let firstAudibleRun = preFileLoop.run(at: 2500, remaining: 1200)
check(firstAudibleRun.source == 0 && firstAudibleRun.count == 1000, "loop becomes audible at frame zero, then wraps normally")
let extremeSilentRun = AudioLoopWindow(offset: Int64.min, anchor: 0, period: 1000, frames: 1000).run(at: 0, remaining: 128)
check(extremeSilentRun.source == nil && extremeSilentRun.count == 128, "negative offset cannot overflow the silence run")
let reverseWindow = AudioLoopWindow(offset: 3, anchor: -2, period: 6, frames: 1000)
let reverseLast = reverseWindow.run(at: 0, remaining: 4)
let reverseSilent = reverseWindow.run(at: 1, remaining: 3)
let reverseAudible = reverseWindow.run(at: 3, remaining: 2)
check(reverseLast.source == 3 && reverseLast.count == 1 && reverseSilent.source == nil && reverseSilent.count == 2 && reverseAudible.source == 0 && reverseAudible.count == 2,
      "explicit negative reverse anchor wraps and preserves silence only inside its own source window")
// The same corrected window feeds the actual live mixer, offline export and waveform.
let preL = UnsafeMutablePointer<Float>.allocate(capacity: 1000)
let preR = UnsafeMutablePointer<Float>.allocate(capacity: 1000)
preL.initialize(repeating: 0.25, count: 1000); preR.initialize(repeating: -0.25, count: 1000)
let preBuffer = ClipBuffer(frames: 1000, left: preL, right: preR)
let prePlay = RegionPlay(startFrames: 0, endFrames: 3000, offsetFrames: -2500, looped: true,
                         gain: 1, buffer: preBuffer, contentFrames: 1000, startBeats: 0, offsetBeats: -2.5,
                         lengthBeats: 3, loopAnchorFrames: 0)
let preLiveL = SampleBuffer(capacity: 3000), preLiveR = SampleBuffer(capacity: 3000)
preLiveL.clear(3000); preLiveR.clear(3000)
ChannelNode.mixRegion(prePlay, buffer: preBuffer, from: 0, to: 3000, blockStart: 0,
                      left: preLiveL.pointer, right: preLiveR.pointer)
let preExport = AudioClipEdits.rendered(left: preBuffer.left, right: preBuffer.right, frames: 1000,
                                       offset: -2500, count: 3000, loopFrames: 1000,
                                       gainDecibels: 0, fadeIn: 0, fadeOut: 0, loopAnchor: 0)
check((0..<3000).allSatisfy { i in
    let expected: Float = i < 2500 ? 0 : 0.25
    return preLiveL.pointer[i] == expected && preLiveR.pointer[i] == -expected
        && preExport.left[i] == expected && preExport.right[i] == -expected
}, "pre-file repeat silence is identical in live mix and offline export")
let preWave = WaveLayout.region(width: 3000, from: 0, fullWidth: 3000, offsetBeats: -2.5, lengthBeats: 3,
                                looped: true, contentFrames: 1000, framesPerBeat: 1000,
                                loopLengthBeats: 1, loopAnchorBeats: 0)
check(preWave.count == 1 && preWave.first?.x0 == 2500 && preWave.first?.frame0 == 0 && preWave.first?.x1 == 3000,
      "pre-file repeat waveform retains leading silence instead of showing wrapped samples")
// Verify the window is in the *rendered* Flex buffer's beat domain, not
// in the original file's stale duration. Use actual warp renderer and engine
// beat-to-frame conversion with noninteger tempo and a partially repeated span.
for tempo in [85.7, 134.7, 193.0] {
    let rate = 44100.0, fpb = rate * 60 / tempo
    let n = 44100
    let original = (0..<n).map { Float($0 % 997 + 1) / 1000 }
    let map = FlexTimeMap(sourceTempo: 120, markers: [.init(sourceSeconds: 0.25, beat: 0.6)])
    let stretch = map.timeline(sourceFrames: n, sampleRate: rate, projectTempo: tempo)
    let left = UnsafeMutablePointer<Float>.allocate(capacity: stretch.targetLength)
    let right = UnsafeMutablePointer<Float>.allocate(capacity: stretch.targetLength)
    let ok = original.withUnsafeBufferPointer { p in
        StretchEngine.render(left: p.baseAddress!, right: p.baseAddress!, frames: n, sampleRate: rate,
                             timeline: stretch, mode: .varispeed, transients: [], outLeft: left, outRight: right)
    }
    check(ok, "Flex source rendered")
    let b = ClipBuffer(frames: stretch.targetLength, left: left, right: right)
    let anchor = Int(0.25 * fpb), period = Int(AudioLoopWindow.periodFrames(beats: 0.5, framesPerBeat: fpb))
    let offset = Int(0.4 * fpb), start = AudioEngine.frame(atBeat: 1.234, framesPerBeat: fpb)
    let end = AudioEngine.frame(atBeat: 3.011, framesPerBeat: fpb)
    let count = Int(end - start)
    let region = RegionPlay(startFrames: start, endFrames: end, offsetFrames: Int64(offset), looped: true,
                            gain: 1, buffer: b, contentFrames: Int64(period), startBeats: 1.234, offsetBeats: 0.4,
                            lengthBeats: 1.777, loopAnchorFrames: Int64(anchor))
    let out = AudioClipEdits.rendered(left: b.left, right: b.right, frames: b.frames, offset: offset, count: count,
                                     loopFrames: period, gainDecibels: 0, fadeIn: 0, fadeOut: 0, loopAnchor: anchor)
    for local in stride(from: 0, to: count, by: 511) {
        let length = min(count-local, 511)
        let l = SampleBuffer(capacity: length), r = SampleBuffer(capacity: length)
        l.clear(length); r.clear(length)
        ChannelNode.mixRegion(region, buffer: b, from: start + Int64(local), to: start + Int64(local+length),
                              blockStart: start + Int64(local), left: l.pointer, right: r.pointer)
        check((0..<length).allSatisfy { k in
            let i = anchor + (offset-anchor+local+k) % period
            return l.pointer[k] == b.left[i] && r.pointer[k] == b.right[i]
                && l.pointer[k] == out.left[local+k] && r.pointer[k] == out.right[local+k]
        }, "warped Flex buffer loop is identical in live and exported audio")
    }
}
print("audio loop window: \(passed - beforeLoops) passed")
