// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Engine stress test (Settings › General › Engine › Stress Test)
//
// Measures what the mixer costs on THIS iPad, so the "100 tracks under 10 % CPU" target can be
// checked on the device rather than guessed. It builds its own graph (it never touches the open
// project or the running engine): N audio tracks, each playing its own looped clip with a
// different pan and fader, every track sending to two aux returns, everything into the master.
// The "with plug-ins" variant also puts SCULPT (EQ) and PRESS (compressor) on every track and
// SPACE (reverb) on the first return, which is closer to a real mix.
//
// It renders `seconds` of audio in 256-frame blocks on a background thread and times it with
// the thread's own CPU clock (so the UI, the live engine and other apps don't skew it). The
// result is the share of ONE core the mixer needs to keep up in real time; the live DSP lamp
// in the top bar measures the same thing while a project plays. The "all cores" variant
// renders the tracks on its own worker pool (Engine/RenderWorkers.swift) and times the wall
// clock instead: the share of each block's time the mix needs when every core helps.

enum EngineStressTest {
    struct Result: Equatable {
        var tracks: Int
        var withPlugins: Bool
        var audioSeconds: Double
        var cpuSeconds: Double
        var sampleRate: Double
        var blockFrames: Int
        /// Cores that rendered (1 = this thread alone; more = timed by the wall clock).
        var cores: Int = 1
        /// The big-session mix: a quarter of the tracks are MIDI (notes through a synth), the
        /// rest audio clips, and one plug-in on every fourth track.
        var mixed = false
        /// The 1,000-track session: every track has a plug-in, one track in ten plays and the
        /// rest are silent (their plug-ins asleep, see `SlotNode.isAsleep`).
        var thousand = false
        /// Plug-ins asleep at the end of the run.
        var asleep = 0
        /// Frozen tracks in the 1,000-track session (Pre Fader, Model/TrackFreeze.swift): each
        /// plays its render with no plug-in, as the engine builds a frozen track.
        var frozen = 0
        var peakBlockSeconds: Double = 0
        var p99BlockSeconds: Double = 0
        var deadlineMisses: Int = 0
        var deadlineSummary: String {
            String(format: " | p99 %.3f ms, peak %.3f ms, %d deadline misses", p99BlockSeconds * 1000, peakBlockSeconds * 1000, deadlineMisses)
        }
        /// One core: CPU seconds per second of audio (0.05 = 5 % of one core). All cores: wall
        /// seconds per second of audio (the share of each block's time the mix needs).
        var load: Double { audioSeconds > 0 ? cpuSeconds / audioSeconds : 0 }
        /// Microseconds of CPU per track per block.
        var microsecondsPerTrackBlock: Double {
            let blocks = audioSeconds * sampleRate / Double(max(blockFrames, 1))
            return blocks > 0 && tracks > 0 ? cpuSeconds * 1e6 / blocks / Double(tracks) : 0
        }
        var summary: String { loadSummary + deadlineSummary }
        private var loadSummary: String {
            if thousand {
                let what = frozen > 0
                    ? String(format: "%d tracks (%d frozen) + %d plug-ins (%d playing, %d asleep)", tracks, frozen, tracks - frozen, tracks / 10, asleep)
                    : String(format: "%d tracks + %d plug-ins (%d playing, %d asleep)", tracks, tracks, tracks / 10, asleep)
                return cores > 1 ? String(format: "%@ on %d cores: %.1f %% of the block's time", what, cores, load * 100)
                                 : String(format: "%@: %.1f %% of one core", what, load * 100)
            }
            let what = mixed ? String(format: "%d tracks (%d MIDI) + %d plug-ins", tracks, tracks / 4, tracks / 4) : nil
            if let what {
                return cores > 1
                    ? String(format: "%@ on %d cores: %.1f %% of the block's time", what, cores, load * 100)
                    : String(format: "%@: %.1f %% of one core", what, load * 100)
            }
            return cores > 1
                ? String(format: "%d tracks%@ on %d cores: %.1f %% of the block's time (%.1f µs per track per block)",
                         tracks, withPlugins ? " + plug-ins" : "", cores, load * 100, microsecondsPerTrackBlock)
                : String(format: "%d tracks%@: %.1f %% of one core (%.1f µs per track per block)",
                         tracks, withPlugins ? " + plug-ins" : "", load * 100, microsecondsPerTrackBlock)
        }
    }

    /// The performance target (2026-11-05): 100+ tracks at no more than 10 % CPU.
    static let targetLoad = 0.10

    /// Background thread. Builds the graph, renders, measures. Allocates (it is not the audio
    /// thread); the render loop itself is the engine's own, allocation-free.
    static func run(tracks trackCount: Int = 100, withPlugins: Bool = false, seconds: Double = 10,
                    sampleRate: Double = 48000, blockFrames: Int = 256, allCores: Bool = false, mixed: Bool = false,
                    thousand: Bool = false, frozen: Bool = false,
                    onBlock: ((UnsafePointer<Float>, UnsafePointer<Float>, Int) -> Void)? = nil) -> Result {
        let maxFrames = max(blockFrames, 16)
        let clipFrames = Int(sampleRate * 2)            // a two-second clip per track, looped

        func clip(_ k: Int) -> ClipBuffer {
            let l = UnsafeMutablePointer<Float>.allocate(capacity: clipFrames)
            let r = UnsafeMutablePointer<Float>.allocate(capacity: clipFrames)
            // A decaying tone plus a little noise: never silent, so no fast path hides work.
            let hz = 55.0 * pow(2, Double(k % 36) / 12)
            var seed: UInt32 = 0x9E37_79B9 &+ UInt32(k)
            for i in 0..<clipFrames {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let noise = Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.02
                let env = Float(exp(-Double(i % Int(sampleRate / 2)) / (sampleRate * 0.2)))
                let s = Float(sin(2 * Double.pi * hz * Double(i) / sampleRate)) * 0.25 * env + noise
                l[i] = s
                r[i] = s * 0.9
            }
            return ClipBuffer(frames: clipFrames, left: l, right: r)
        }

        func entry(_ node: ChannelNode, slots: [SlotNode?], regions: [RegionPlay]) -> ChannelEntry {
            ChannelEntry(node: node, slots: slots, midiStages: [], instrument: nil, stockInstrument: nil, inputMonitor: false,
                         automation: nil, player: nil, plan: nil, preview: nil, regions: regions)
        }

        func slot(_ typeID: String) -> SlotNode? {
            guard let d = EffectCatalog.descriptor(for: typeID) else { return nil }
            let p = d.make()
            p.prepare(sampleRate: sampleRate, maximumFrames: maxFrames)
            for spec in d.parameters { p.setParameter(spec.id, value: spec.defaultValue) }
            let s = SlotNode(instanceID: UUID(), processor: p, correlated: d.dryWetIsCorrelated, maximumFrames: maxFrames)
            s.configureSmoothing(sampleRate: sampleRate)
            return s
        }

        let songFrames = Int64(seconds * sampleRate) + Int64(maxFrames)
        var tracks: [ChannelEntry] = []
        var frozenCount = 0
        // The big session's MIDI part: a busy one-bar groove (16ths, chords on the beat), looped
        // over the whole test, played by the built-in preview synth.
        let midiPlan: MidiPlan = {
            var events: [MidiPlan.Event] = []
            let beats = seconds * 2 + 4
            var b = 0.0
            var step = 0
            while b < beats {
                let pitches: [UInt8] = step % 4 == 0 ? [48, 55, 60, 64] : [UInt8(60 + (step * 5) % 12)]
                for p in pitches {
                    events.append(MidiPlan.Event(beat: b, pitch: p, velocity: 96))
                    events.append(MidiPlan.Event(beat: b + 0.2, pitch: p, velocity: 0))
                }
                b += 0.25; step += 1
            }
            return MidiPlan(events: events)
        }()
        for k in 0..<trackCount {
            if mixed && k % 4 == 3 {
                let n = ChannelNode(id: UUID(), kind: .midi, maximumFrames: maxFrames)
                n.configureSmoothing(sampleRate: sampleRate)
                n.fader.set(Gain.linear(fromDecibels: -18 - Double(k % 5))); n.fader.snap()
                n.pan.set(Double(k % 9) / 4 - 1); n.pan.snap()
                let synth = PreviewSynth()
                synth.prepare(sampleRate: sampleRate)
                tracks.append(ChannelEntry(node: n, slots: [SlotNode?](repeating: nil, count: Rack.totalSlots), midiStages: [], instrument: nil,
                                           stockInstrument: nil, inputMonitor: false, automation: nil, player: MidiTrackPlayer(),
                                           plan: midiPlan, preview: synth, regions: []))
                continue
            }
            let n = ChannelNode(id: UUID(), kind: .audio, maximumFrames: maxFrames)
            n.configureSmoothing(sampleRate: sampleRate)
            n.fader.set(Gain.linear(fromDecibels: -12 - Double(k % 7)))
            n.pan.set(Double(k % 9) / 4 - 1)
            n.sends[0].set(0.15)
            n.sends[1].set(0.05)
            n.fader.snap(); n.pan.snap(); n.sends[0].snap(); n.sends[1].snap()
            let buffer = clip(k)
            // The 1,000-track session with frozen tracks: one track in ten (beside the ten playing
            // live) is frozen, Pre Fader: it plays its render from the start and has no plug-in.
            if thousand && frozen && k % 10 == 5 {
                let render = RegionPlay(startFrames: 0, endFrames: songFrames, offsetFrames: Int64(k * 997 % clipFrames), looped: true,
                                        gain: 1, buffer: buffer, contentFrames: Int64(clipFrames),
                                        startBeats: 0, offsetBeats: 0, lengthBeats: 0)
                tracks.append(ChannelEntry(node: n, slots: [SlotNode?](repeating: nil, count: Rack.totalSlots), midiStages: [], instrument: nil,
                                           stockInstrument: nil, inputMonitor: false, automation: nil, player: nil, plan: nil, preview: nil,
                                           regions: [render], frozen: true))
                frozenCount += 1
                continue
            }
            // The 1,000-track session: nine tracks in ten have their clip after the test (silent).
            let quiet = thousand && k % 10 != 0
            let region = RegionPlay(startFrames: quiet ? songFrames * 4 : 0, endFrames: quiet ? songFrames * 5 : songFrames, offsetFrames: Int64(k * 997 % clipFrames), looped: true,
                                    gain: 1, buffer: buffer, contentFrames: Int64(clipFrames),
                                    startBeats: 0, offsetBeats: 0, lengthBeats: 0)
            var slots = [SlotNode?](repeating: nil, count: Rack.totalSlots)
            if thousand {
                // One plug-in on every track: the everyday inserts, in turn.
                let kinds = ["danger.sculpt", "danger.press", "danger.glue", "danger.desk", "danger.heat", "danger.echo", "danger.trim", "danger.field"]
                slots[0] = slot(kinds[k % kinds.count])
            } else if mixed {
                if k % 4 == 1 { slots[0] = slot(k % 8 == 1 ? "danger.sculpt" : "danger.press") }   // 50 plug-ins in 200 tracks
            } else if withPlugins {
                slots[0] = slot("danger.sculpt")
                slots[1] = slot("danger.press")
            }
            tracks.append(entry(n, slots: slots, regions: [region]))
        }
        var buses: [ChannelEntry] = []
        for b in 0..<2 {
            let n = ChannelNode(id: UUID(), kind: .bus, maximumFrames: maxFrames)
            n.configureSmoothing(sampleRate: sampleRate)
            var slots = [SlotNode?](repeating: nil, count: Rack.totalSlots)
            if (withPlugins || mixed) && b == 0 { slots[0] = slot("danger.space") }
            buses.append(entry(n, slots: slots, regions: []))
        }
        let masterNode = ChannelNode(id: UUID(), kind: .master, maximumFrames: maxFrames)
        masterNode.configureSmoothing(sampleRate: sampleRate)
        let snap = GraphSnapshot(generation: 0, tracks: tracks, buses: buses, master: entry(masterNode, slots: [], regions: []),
                                 maximumFrames: maxFrames)

        let outL = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)
        let outR = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)
        let silence = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)
        silence.initialize(repeating: 0, count: maxFrames)
        let midi = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1)
        midi.initialize(to: AUv3Unit.MIDIEventBytes())
        defer { outL.deallocate(); outR.deallocate(); silence.deallocate(); midi.deallocate() }
        var monitor = SmoothedValue(1)
        let workers = allCores ? RenderWorkers() : nil
        defer { workers?.stop() }
        workers?.setBuffer(seconds: Double(blockFrames) / sampleRate)
        let timer: () -> Double = workers == nil ? threadCPUSeconds : wallSeconds

        let totalBlocks = Int(seconds * sampleRate) / blockFrames
        var host = HostTiming(tempo: 120, beat: 0, playing: true, recording: false, sampleRate: sampleRate, valid: true)
        var position: Int64 = 0
        // One untimed second first, so caches and the CPU's clock have settled.
        func renderBlock() {
            host.frame = position
            host.beat = Double(position) / sampleRate * 2
            snap.render(frames: blockFrames, playing: true, host: host, positionFrames: position, monitorLevel: &monitor,
                        midi: UnsafePointer(midi), midiCount: 0, midiTarget: nil,
                        inputL: UnsafePointer(silence), inputR: UnsafePointer(silence), outL: outL, outR: outR, workers: workers)
            position += Int64(blockFrames)
        }
        // The quiet tracks' regions start after the measured section, but they can play during
        // warmup. Wait until their latest end, then the engine's two-second silence wait plus
        // the longest installed effect tail (then the settle below).
        var longestTail = 0.0
        if thousand {
            for entry in tracks {
                for slot in entry.slots {
                    if let slot { longestTail = max(longestTail, slot.processor.silentTailSeconds) }
                }
            }
        }
        let warmupSeconds = thousand ? Double(songFrames * 5) / sampleRate + 2 + longestTail + 0.25 : 1
        for _ in 0..<Int(ceil(warmupSeconds * sampleRate / Double(blockFrames))) { renderBlock() }
        // A slot sleeps after its output has been silent (−120 dB) for the wait, and an echo's
        // repeats ring well past its delay time (ECHO at 35 % feedback: about 7 s), so the quiet
        // tracks may still be ringing here. Keep rendering until they have all gone to sleep, at
        // most 20 s more: a plug-in that never sleeps still shows up as awake.
        if thousand {
            let quietSlots = tracks.filter { t in !t.regions.isEmpty && t.regions.allSatisfy { $0.startFrames >= songFrames * 4 } }
                .flatMap { $0.slots.compactMap { $0 } }
            var extra = 0
            while quietSlots.contains(where: { !$0.isAsleep }) && extra < Int(20 * sampleRate) {
                renderBlock(); extra += blockFrames
            }
        }
        position = 0
        // Measure each render's wall time independently of the optional output observer.
        // This is an offline benchmark, not instrumentation on the live audio callback.
        var durations = [Double](repeating: 0, count: totalBlocks)
        let deadline = Double(blockFrames) / sampleRate
        var misses = 0
        var cpu = 0.0
        for i in 0..<totalBlocks {
            let start = timer()
            let wallStart = wallSeconds()
            renderBlock()
            let elapsed = wallSeconds() - wallStart
            cpu += timer() - start
            durations[i] = elapsed
            if elapsed > deadline { misses += 1 }
            onBlock?(UnsafePointer(outL), UnsafePointer(outR), blockFrames)
        }
        durations.sort()
        let p99 = durations.isEmpty ? 0 : durations[max(0, Int(ceil(Double(durations.count) * 0.99)) - 1)]
        var asleep = 0
        for t in tracks { for case let s? in t.slots where s.isAsleep { asleep += 1 } }
        return Result(tracks: trackCount, withPlugins: withPlugins, audioSeconds: Double(totalBlocks * blockFrames) / sampleRate,
                      cpuSeconds: cpu, sampleRate: sampleRate, blockFrames: blockFrames, cores: 1 + (workers?.workerCount ?? 0), mixed: mixed,
                      thousand: thousand, asleep: asleep, frozen: frozenCount, peakBlockSeconds: durations.last ?? 0,
                      p99BlockSeconds: p99, deadlineMisses: misses)
    }

    /// Wall-clock seconds (monotonic).
    static func wallSeconds() -> Double {
        var ts = timespec()
        clock_gettime(CLOCK_MONOTONIC, &ts)
        return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1e9
    }

    /// CPU time this thread has used, in seconds.
    static func threadCPUSeconds() -> Double {
        var ts = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &ts)
        return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1e9
    }
}
