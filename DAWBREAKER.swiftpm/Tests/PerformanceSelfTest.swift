// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation

// MARK: - Self-test: the 100-track performance pass (2026-11-05)
//
// Every shortcut the engine and the display clock now take must give the same result as the
// long way it replaced: region playback in vector runs (loops, offsets, fades, clip ends), the
// fader / pan / meter block maths, silent channels skipped, fully wet inserts, the graph's ID
// lookups, cached MIDI plans, meters that publish once per tick, and the clock's small boxes.

@MainActor extension SelfTest {
    static func performanceRegressions(_ check: (Bool, String) -> Void) {
        regionRunRegressions(check)
        faderBlockRegressions(check)
        graphLookupRegressions(check)
        displayPublishRegressions(check)
        gesturePublishRegressions(check)
        scrollGlideRegressions(check)
        let r = EngineStressTest.run(tracks: 8, withPlugins: true, seconds: 0.25)
        check(r.audioSeconds > 0.2 && r.cpuSeconds >= 0 && r.load.isFinite, "R PERF: the stress test must render and time a mix")
        // The 1,000-track session, scaled down: one track in ten plays, the rest are silent and
        // their plug-ins must be asleep (skipped) while the playing ones keep working.
        var peak: Float = 0
        let big = EngineStressTest.run(tracks: 40, seconds: 0.3, thousand: true) { l, _, n in
            for i in 0..<n { peak = max(peak, abs(l[i])) }
        }
        check(big.asleep == 36 && peak > 0.001, "R PERF: silent tracks' plug-ins sleep and the playing ones sound (\(big.asleep) of 36 asleep)")
        // The same with frozen tracks: they play their renders (no plug-in) next to the live ones.
        var frozenPeak: Float = 0
        let cold = EngineStressTest.run(tracks: 40, seconds: 0.3, thousand: true, frozen: true) { l, _, n in
            for i in 0..<n { frozenPeak = max(frozenPeak, abs(l[i])) }
        }
        check(cold.frozen == 4 && cold.asleep == 32 && frozenPeak > 0.001,
              "R FREEZE: the 1,000-track test's frozen tracks play without plug-ins (\(cold.frozen) frozen, \(cold.asleep) of 32 asleep)")
        multiCoreRegressions(check)
    }

    /// Multi-core rendering (Engine/RenderWorkers.swift): the same mix on every core must be the
    /// same sound, sample for sample, as on one; and the pool must run each task exactly once.
    static func multiCoreRegressions(_ check: (Bool, String) -> Void) {
        for (plugins, mixed) in [(false, false), (true, false), (false, true)] {
            var one: [Float] = [], all: [Float] = []
            _ = EngineStressTest.run(tracks: 24, withPlugins: plugins, seconds: 0.3, mixed: mixed) { l, r, n in
                one.append(contentsOf: UnsafeBufferPointer(start: l, count: n)); one.append(contentsOf: UnsafeBufferPointer(start: r, count: n))
            }
            let multi = EngineStressTest.run(tracks: 24, withPlugins: plugins, seconds: 0.3, allCores: true, mixed: mixed) { l, r, n in
                all.append(contentsOf: UnsafeBufferPointer(start: l, count: n)); all.append(contentsOf: UnsafeBufferPointer(start: r, count: n))
            }
            let loud = one.reduce(Float(0)) { max($0, abs($1)) }
            check(!one.isEmpty && one == all && loud > 0.001,
                  "R PERF: all cores (\(multi.cores)) must sound exactly like one core\(plugins ? " with plug-ins" : "")\(mixed ? " (MIDI and audio tracks)" : "")")
        }
        // The multi-core switch (Engine/DSPClock.swift) decides on the one-core work: one slow
        // buffer in a light mix never turns the cores on, a heavy mix does, light again turns them off.
        var sw = SpreadSwitch()
        var average: Float = 0
        func feed(_ work: Float, _ blocks: Int) { for _ in 0..<blocks { average += (work - average) * 0.02; sw.update(work: work, average: average, holdBlocks: 375) } }
        feed(0.06, 400); feed(1.2, 1); feed(0.06, 2000)
        let lightStays = !sw.on
        feed(0.5, 300)
        let heavySpreads = sw.on
        feed(0.1, 1000)
        check(lightStays && heavySpreads && !sw.on, "R PERF: the multi-core switch must follow the mix's work, not one slow buffer")
        // Audio-thread random numbers: white (mean near 0, every bucket used) and seeded apart.
        var rng = AudioRandom(seed: 12345), other = AudioRandom(seed: 54321)
        var buckets = [Int](repeating: 0, count: 10)
        var sum = 0.0
        for _ in 0..<100_000 { let x = Float.random(in: -1...1, using: &rng); sum += Double(x); buckets[min(9, Int((x + 1) * 5))] += 1 }
        check(abs(sum / 100_000) < 0.02 && buckets.allSatisfy { $0 > 8_000 && $0 < 12_000 } && rng.next() != other.next(),
              "R PERF: the audio-thread random generator must give even white noise")
    }

    /// The per-sample region loop the vector runs replaced (kept here as the reference).
    private static func referenceMix(_ region: RegionPlay, buffer: ClipBuffer, from: Int64, to: Int64, blockStart: Int64,
                                     l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) {
        let g = region.gain
        var f = from
        while f < to {
            var source = region.offsetFrames + (f - region.startFrames)
            // Before the clip's first sample nothing plays. (The old loop's `%` let a looped region
            // with a negative offset play single stray samples there: a click. Fixed with the runs.)
            guard source >= 0 else { f += 1; continue }
            if region.looped && region.contentFrames > 0 { source %= region.contentFrames }
            guard source >= 0, source < Int64(buffer.frames) else { f += 1; continue }
            let i = Int(f - blockStart), si = Int(source)
            let gf = (region.fadeInFrames | region.fadeOutFrames) == 0 ? g : g * region.fadeGain(at: f)
            l[i] += buffer.left[si] * gf
            r[i] += buffer.right[si] * gf
            f += 1
        }
    }

    static func regionRunRegressions(_ check: (Bool, String) -> Void) {
        let frames = 1000
        let lp = UnsafeMutablePointer<Float>.allocate(capacity: frames), rp = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        for i in 0..<frames { lp[i] = Float(i + 1) * 0.001; rp[i] = -Float(i + 1) * 0.0007 }
        let buffer = ClipBuffer(frames: frames, left: lp, right: rp)
        let block = 256
        let a = SampleBuffer(capacity: block * 2), b = SampleBuffer(capacity: block * 2)
        let c = SampleBuffer(capacity: block * 2), d = SampleBuffer(capacity: block * 2)
        // (start, end, offset, looped, content, fadeIn, fadeOut)
        let cases: [(Int64, Int64, Int64, Bool, Int64, Int64, Int64)] = [
            (0, 4000, 0, false, 1000, 0, 0),        // plain, runs off the clip's end
            (100, 3000, 0, true, 300, 0, 0),        // looped shorter than the clip
            (50, 3000, -120, false, 1000, 0, 0),    // starts before the clip's first sample
            (0, 5000, 700, true, 1000, 0, 0),       // looped from an offset, wraps mid-block
            (10, 900, 0, false, 1000, 90, 200),     // fades in and out
            (0, 6000, 0, true, 1500, 0, 0),         // content longer than the clip: gaps
            (200, 260, 5, false, 1000, 30, 30),     // short region, both fades overlap
            (0, 3000, -2500, true, 1000, 0, 0),     // looped with a negative offset
            (0, 3000, 0, true, 1000, 400, 400),     // looped with fades
        ]
        var worst: Float = 0
        for (k, cs) in cases.enumerated() {
            let region = RegionPlay(startFrames: cs.0, endFrames: cs.1, offsetFrames: cs.2, looped: cs.3, gain: 0.8, buffer: buffer,
                                    contentFrames: cs.4, startBeats: 0, offsetBeats: 0, lengthBeats: 0, fadeInFrames: cs.5, fadeOutFrames: cs.6)
            var blockStart: Int64 = 0
            while blockStart < cs.1 + 300 {
                for buf in [a, b, c, d] { buf.clear(block) }
                let from = max(region.startFrames, blockStart), to = min(region.endFrames, blockStart + Int64(block))
                if to > from {
                    referenceMix(region, buffer: buffer, from: from, to: to, blockStart: blockStart, l: a.pointer, r: b.pointer)
                    ChannelNode.mixRegion(region, buffer: buffer, from: from, to: to, blockStart: blockStart, left: c.pointer, right: d.pointer)
                }
                for i in 0..<block { worst = max(worst, abs(a.pointer[i] - c.pointer[i]), abs(b.pointer[i] - d.pointer[i])) }
                blockStart += Int64(block) + Int64(k)      // odd block starts too
            }
        }
        check(worst < 1e-6, String(format: "R PERF: region playback in vector runs must match the per-sample loop (off by %.2g)", worst))
    }

    static func faderBlockRegressions(_ check: (Bool, String) -> Void) {
        let n = ChannelNode(id: UUID(), kind: .audio, maximumFrames: 512)
        n.configureSmoothing(sampleRate: 48000)
        n.fader.set(Gain.linear(fromDecibels: -6.0)); n.fader.snap()
        n.pan.set(0.3); n.pan.snap()
        let frames = 256
        // Settle the mute / solo fade first (it starts at "audible").
        n.left.clear(frames); n.right.clear(frames)
        n.renderFaderAndPan(frames: frames, soloActive: false)
        n.telemetry.clearForNextPeriod()
        for i in 0..<frames { n.left.pointer[i] = sinf(Float(i) * 0.05) * 0.9; n.right.pointer[i] = cosf(Float(i) * 0.03) * 0.7 }
        var expL = [Float](repeating: 0, count: frames), expR = expL
        let g = Float(Gain.linear(fromDecibels: -6.0))
        let (bL, bR) = ChannelNode.balanceGains(0.3)
        var peakL: Float = 0, peakR: Float = 0, prePeakL: Float = 0, sum: Float = 0
        for i in 0..<frames {
            prePeakL = max(prePeakL, abs(n.left.pointer[i]))
            expL[i] = n.left.pointer[i] * g * bL
            expR[i] = n.right.pointer[i] * g * bR
            peakL = max(peakL, abs(expL[i])); peakR = max(peakR, abs(expR[i]))
            sum += expL[i] * expL[i] + expR[i] * expR[i]
        }
        n.renderFaderAndPan(frames: frames, soloActive: false)
        var worst: Float = 0
        for i in 0..<frames { worst = max(worst, abs(n.left.pointer[i] - expL[i]), abs(n.right.pointer[i] - expR[i])) }
        check(worst < 1e-5, String(format: "R PERF: the settled fader / pan block must match the per-sample law (off by %.2g)", worst))
        let t = n.telemetry
        check(abs(t.peakLeft - peakL) < 1e-5 && abs(t.peakRight - peakR) < 1e-5 && abs(t.prePeakLeft - prePeakL) < 1e-5,
              "R PERF: the settled fader block must still measure pre and post peaks")
        check(abs(t.sumSquares - sum) < 1e-3 * max(1, sum) && t.sampleCount == 2 * frames, "R PERF: the settled fader block must still measure RMS")
        check(!n.postFaderSilent, "R PERF: a channel with signal must not count as silent")

        // Silence in: silence out, nothing mixed into the bus, meters stay at zero.
        let bus = ChannelNode(id: UUID(), kind: .bus, maximumFrames: 512)
        for i in 0..<frames { bus.left.pointer[i] = 0.25; bus.right.pointer[i] = 0.25 }
        n.left.clear(frames); n.right.clear(frames)
        n.telemetry.clearForNextPeriod()
        n.renderFaderAndPan(frames: frames, soloActive: false)
        n.mix(into: bus, frames: frames)
        check(n.postFaderSilent && bus.left.pointer[17] == 0.25 && n.telemetry.peakLeft == 0, "R PERF: a silent channel must be skipped and add nothing")

        // Muted (after its fade): silence out even with signal in.
        n.mute = true
        for _ in 0..<100 {
            for i in 0..<frames { n.left.pointer[i] = 0.5; n.right.pointer[i] = 0.5 }
            n.renderFaderAndPan(frames: frames, soloActive: false)
        }
        check(n.postFaderSilent && n.left.pointer[100] == 0, "R PERF: a muted channel must come out silent once its fade ends")
        n.mute = false

        // A Pre Fader send at rest is one multiply-add. The mute check above left the
        // post-fader silence flag set; these manually supplied samples are a new pre-fader
        // input block, not a rendered post-pan block.
        n.sendMode[0] = .preFader
        n.sends[0].set(0.5); n.sends[0].snap()
        for i in 0..<frames { n.left.pointer[i] = 0.4; n.right.pointer[i] = -0.4; bus.left.pointer[i] = 0.1; bus.right.pointer[i] = 0.1 }
        n.send(into: bus, index: 0, frames: frames)
        check(abs(bus.left.pointer[5] - 0.3) < 1e-6 && abs(bus.right.pointer[5] - -0.1) < 1e-6, "R PERF: a settled send must add level × signal")
    }

    static func graphLookupRegressions(_ check: (Bool, String) -> Void) {
        let engine = AudioEngine()
        var p = Project.new(name: "Lookups")
        p.tracks = (0..<40).map { Track(name: "L\($0)", kind: $0 % 2 == 0 ? .audio : .midi) }
        for i in p.tracks.indices { _ = try? p.tracks[i].rack.add(typeID: TrimProcessor.descriptor.typeID) }
        engine.apply(p)
        guard let snap = engine.uiSnapshot else { check(false, "R PERF: the engine must build a snapshot"); return }
        check(snap.allEntries.count == p.tracks.count + p.buses.count + 1, "R PERF: the snapshot must list every track, bus and the master once")
        check(p.tracks.allSatisfy { snap.channel($0.id)?.id == $0.id } && snap.channel(p.master.id)?.kind == .master,
              "R PERF: the snapshot must find every channel by ID")
        check(p.tracks.allSatisfy { t in t.rack.loaded.allSatisfy { snap.slot($0.instanceID)?.instanceID == $0.instanceID } },
              "R PERF: the snapshot must find every plug-in by ID")
        // A second apply reuses every node and slot, and unchanged MIDI tracks keep their plan.
        let midiID = p.tracks[1].id
        let planBefore = snap.tracks.first { $0.node.id == midiID }?.plan
        p.tracks[0].faderDecibels = -3
        engine.apply(p)
        guard let snap2 = engine.uiSnapshot else { return }
        check(p.tracks.allSatisfy { snap2.channel($0.id) === snap.channel($0.id) }, "R PERF: a rebuild must reuse every channel node")
        let planAfter = snap2.tracks.first { $0.node.id == midiID }?.plan
        check(planBefore != nil && planBefore === planAfter, "R PERF: an unchanged MIDI track must keep its plan")
        let playerBefore = snap2.tracks.first { $0.node.id == midiID }?.player
        engine.setLiveMIDITarget(midiID)
        engine.apply(p)
        let focused = engine.uiSnapshot?.tracks.first { $0.node.id == midiID }
        check(playerBefore != nil && focused?.player === playerBefore && focused?.plan === planAfter,
              "R MIDI CONTINUITY: changing keyboard focus keeps the playing track's MIDI voice and event cursor")
        p.tracks[1].regions = [Region(kind: .midi, name: "N", startBeats: 0, lengthBeats: 4)]
        p.tracks[1].regions[0].notes = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1, velocity: 100)]
        engine.apply(p)
        let planEdited = engine.uiSnapshot?.tracks.first { $0.node.id == midiID }?.plan
        check(planEdited !== planAfter && planEdited?.events.count == 2, "R PERF: an edited MIDI track must get a new plan")
    }

    static func displayPublishRegressions(_ check: (Bool, String) -> Void) {
        // A meter publishes at most once per tick, and not at all while it rests.
        let meter = ChannelMeter()
        var sends = 0
        let sub = meter.objectWillChange.sink { _ in sends += 1 }
        var t = ChannelTelemetry()
        t.peakLeft = 0.5; t.peakRight = 0.4; t.prePeakLeft = 0.5; t.prePeakRight = 0.4
        t.sumSquares = 10; t.sumSquaresLeft = 6; t.sumSquaresRight = 4; t.sampleCount = 512; t.active = true
        meter.apply(t, dt: 1.0 / 60, fresh: true)
        check(sends == 1 && meter.leftDecibels > -7 && meter.isActive, "R PERF: a meter tick must publish once, with every reading")
        sends = 0
        for _ in 0..<600 { meter.apply(ChannelTelemetry(), dt: 1.0 / 60, fresh: true) }
        let settledSends = sends
        sends = 0
        for _ in 0..<60 { meter.apply(ChannelTelemetry(), dt: 1.0 / 60, fresh: true) }
        check(meter.leftDecibels <= -90 && meter.vuDecibels <= -90 && sends == 0 && settledSends > 0 && !meter.isActive,
              "R PERF: a meter must fall to the floor and then stop publishing")
        sub.cancel()

        // The clock's boxes: the position box only on change, the state box only on play / tempo.
        let position = TransportPositionBox(), state = PlayStateBox()
        var positionSends = 0, stateSends = 0
        let s1 = position.objectWillChange.sink { _ in positionSends += 1 }
        let s2 = state.objectWillChange.sink { _ in stateSends += 1 }
        var tt = TransportTelemetry()
        tt.playing = true
        for f in 0..<10 {
            tt.positionFrames = Int64(f * 256)
            position.update(tt); state.update(PlayState(tt))
            position.update(tt); state.update(PlayState(tt))      // the same again: no publish
        }
        check(positionSends == 10 && stateSends == 1, "R PERF: the position box must publish per move and the state box once per change")
        s1.cancel(); s2.cancel()
    }

    /// Drag steps redraw only the editors: a live edit, a drag-select box, a group drag or a
    /// marquee step publishes from the gesture box, never from the session (which every view
    /// watches); the drag's last step publishes from the session once.
    static func gesturePublishRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-GESTURE-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        var t = Track(name: "G", kind: .midi)
        let r = Region(kind: .midi, name: "G", startBeats: 0, lengthBeats: 4)
        t.regions = [r]
        s.edit("Gesture setup") { $0.tracks.append(t) }
        var sessionSends = 0, gestureSends = 0
        let a = s.objectWillChange.sink { _ in sessionSends += 1 }
        let b = s.gesture.objectWillChange.sink { _ in gestureSends += 1 }
        for k in 1...8 { s.moveRegion(r.id, trackID: t.id, toBeat: Double(k) * 0.5, commit: false) }
        s.updateNotes(regionID: r.id, trackID: t.id, commit: false) { $0 = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1)] }
        s.tracksMarquee = MarqueeRange(tracks: [t.id], start: 0, end: 2)
        s.tracksMarquee = MarqueeRange(tracks: [t.id], start: 0, end: 2)       // the same again: no publish
        s.rollMarquee = MarqueeRange(tracks: [], start: 1, end: 2)
        s.regionGroupDrag = RegionGroupDrag(ids: [r.id], dx: 4, dy: 0, copy: false)
        check(sessionSends == 0 && gestureSends == 12,
              "R GESTURE: drag steps must publish from the gesture box only (session \(sessionSends), box \(gestureSends))")
        check(s.project.track(t.id)?.region(r.id)?.startBeats == 4 && s.tracksMarquee?.end == 2,
              "R GESTURE: a live step must still change what the editors draw")
        s.moveRegion(r.id, trackID: t.id, toBeat: 4, commit: true)
        check(sessionSends > 0 && s.history.undoLabel.hasPrefix("Move"), "R GESTURE: the drag's last step must publish from the session once, as one undo step")
        s.tracksMarquee = nil; s.rollMarquee = nil; s.regionGroupDrag = nil
        a.cancel(); b.cancel()
    }

    /// Two-finger flicks glide on like a system scroll view and stop on their own.
    static func scrollGlideRegressions(_ check: (Bool, String) -> Void) {
        var v = CGPoint(x: 1000, y: 0), travelled = 0.0, frames = 0
        while Double(hypot(v.x, v.y)) >= ScrollGlide.stopSpeed && frames < 10_000 {
            let s = ScrollGlide.step(velocity: v, dt: 1.0 / 120)
            travelled += Double(s.move.x); v = s.velocity; frames += 1
        }
        // A 1000 pt/s flick runs about 500 pt (UIScrollView's normal rate) in a few seconds.
        check(abs(travelled - 494) < 15 && frames > 120 && frames < 600 && v.y == 0,
              "R SCROLL GLIDE: a flick must slow like a system scroll view and stop (went \(Int(travelled)) pt in \(frames) frames)")
        let a = ScrollGlide.step(velocity: CGPoint(x: 0, y: -800), dt: 1.0 / 60)
        var b = (move: CGPoint.zero, velocity: CGPoint(x: 0, y: -800))
        var twoHalves = 0.0
        for _ in 0..<2 { b = ScrollGlide.step(velocity: b.velocity, dt: 1.0 / 120); twoHalves += Double(b.move.y) }
        check(abs(Double(a.move.y) - twoHalves) < 1e-6 && abs(Double(a.velocity.y) - Double(b.velocity.y)) < 1e-6,
              "R SCROLL GLIDE: the glide must be the same at 60 and 120 Hz")
        check(ScrollGlide.launch(velocity: CGPoint(x: 50, y: 0), sinceLastMove: 0.01) == nil
              && ScrollGlide.launch(velocity: CGPoint(x: 2000, y: 0), sinceLastMove: 0.2) == nil
              && ScrollGlide.launch(velocity: CGPoint(x: 2000, y: 0), sinceLastMove: 0.01) == CGPoint(x: 2000, y: 0)
              && ScrollGlide.launch(velocity: CGPoint(x: 0, y: 50_000), sinceLastMove: 0.01) == CGPoint(x: 0, y: ScrollGlide.maxSpeed),
              "R SCROLL GLIDE: slow moves and a finger held still must not glide; a wild flick is capped")
    }
}
