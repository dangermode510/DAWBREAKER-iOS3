import Foundation
// A session like a typical small one: an audio track with 6 plug-ins, 2 MIDI tracks with
// instruments, a sequencer stack (8 lanes, Q-Sampler one-shots into the SEQ main), a
// "Drum Buss" stack with 4 tracks, 2 send buses and the master. Times GraphSnapshot.render.
let rate = 48_000.0
let frames = Int(ProcessInfo.processInfo.environment["FRAMES"] ?? "256")!
let env = ProcessInfo.processInfo.environment
setbuf(stdout, nil)
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL:", msg) } else { print("ok  ", msg) } }
func noise(_ n: Int, decay: Float) -> ClipBuffer {
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    var s: UInt32 = 9
    for i in 0..<n {
        s = s &* 1_664_525 &+ 1_013_904_223
        let x = Float(Int32(bitPattern: s)) / Float(Int32.max) * 0.3 * (decay > 0 ? expf(-Float(i) / decay) : 1)
        l[i] = x; r[i] = x * 0.8
    }
    return ClipBuffer(frames: n, left: l, right: r)
}
let song = noise(Int(rate) * 8, decay: 0)
let hit = noise(Int(rate * 0.4), decay: 3000)
let tone = noise(Int(rate * 2), decay: 0)

func qs(_ buf: ClipBuffer, oneShot: Bool) -> QuickSamplerEngine {
    let q = QuickSamplerEngine()
    q.prepare(sampleRate: rate, maximumFrames: frames, clock: HostClockBox())
    var p = QSPatch(); p.mode = oneShot ? .oneShot : .classic
    if !oneShot { p.loop = .forward; p.filterOn = true }
    q.publish(QSParams(p, frames: buf.frames), runtime: QSRuntime(buffer: buf, sliceFrames: []))
    return q
}
func node(_ kind: TrackKind) -> ChannelNode { let n = ChannelNode(id: UUID(), kind: kind, maximumFrames: AudioEngine.maximumFrames); n.configureSmoothing(sampleRate: rate); return n }
func slot(_ name: String) -> SlotNode {
    let d = EffectCatalog.loadable.first { $0.displayName == name }!
    let p = d.make(); p.prepare(sampleRate: rate, maximumFrames: frames)
    let s = SlotNode(instanceID: UUID(), processor: p, correlated: d.dryWetIsCorrelated, maximumFrames: AudioEngine.maximumFrames)
    s.configureSmoothing(sampleRate: rate); return s
}
func plan(pitch: UInt8, every: Double, length: Double, chord: [UInt8] = []) -> MidiPlan {
    var ev: [MidiPlan.Event] = []
    var b = 0.0
    while b < 64 {
        for p in ([pitch] + chord) { ev.append(.init(beat: b, pitch: p, velocity: 100)); ev.append(.init(beat: b + length, pitch: p, velocity: 0)) }
        b += every
    }
    return MidiPlan(events: ev)
}
let plugins = (env["PLUGINS"] ?? "PRESS,SCULPT,GLUE,SPACE,ECHO,GLOW").split(separator: ",").map(String.init).filter { !$0.isEmpty }
let lanes = Int(env["LANES"] ?? "8")!, buss = Int(env["BUSS"] ?? "4")!
let noInst = env["NOINST"] != nil
func entry(_ n: ChannelNode, slots: [SlotNode?] = [], inst: StockInstrument? = nil, plan p: MidiPlan? = nil, regions: [RegionPlay] = []) -> ChannelEntry {
    ChannelEntry(node: n, slots: slots, midiStages: [], instrument: nil, stockInstrument: noInst ? nil : inst, inputMonitor: false, automation: nil,
                 player: p == nil ? nil : MidiTrackPlayer(), plan: p, preview: p == nil ? nil : PreviewSynth(), regions: regions)
}
func makeSession(ahead: AheadRenderer? = nil) -> GraphSnapshot {
    var tracks: [ChannelEntry] = []
    var targets: [Int] = [], mains: [Bool] = []
    // 0 audio
    tracks.append(entry(node(.audio), slots: plugins.map(slot), regions: [RegionPlay(startFrames: 0, endFrames: Int64(rate * 600), offsetFrames: 0, looped: true, gain: 1, buffer: song, contentFrames: Int64(song.frames), startBeats: 0, offsetBeats: 0, lengthBeats: 0)]))
    targets.append(-1); mains.append(false)
    // 1, 2 MIDI with a sampler playing 4-note chords each beat
    for k in 0..<2 { tracks.append(entry(node(.midi), inst: qs(tone, oneShot: false), plan: plan(pitch: UInt8(48 + k * 12), every: 1, length: 0.9, chord: [UInt8(52 + k*12), UInt8(55 + k*12), UInt8(59 + k*12)]))); targets.append(-1); mains.append(false) }
    // SEQ main + lanes
    let seqMain = tracks.count
    tracks.append(entry(node(.bus))); targets.append(-1); mains.append(true)
    for k in 0..<lanes { tracks.append(entry(node(.midi), inst: qs(hit, oneShot: true), plan: plan(pitch: UInt8(NoteName.sampleRoot), every: 0.25 * Double(1 + k % 3), length: 0.1))); targets.append(seqMain); mains.append(false) }
    let bussMain = tracks.count
    tracks.append(entry(node(.bus))); targets.append(-1); mains.append(true)
    for k in 0..<buss { tracks.append(entry(node(.midi), inst: qs(hit, oneShot: true), plan: plan(pitch: UInt8(NoteName.sampleRoot), every: 0.5 * Double(1 + k % 2), length: 0.1))); targets.append(bussMain); mains.append(false) }
    let nt = tracks.count
    let buses = [entry(node(.bus), slots: [slot("SPACE")]), entry(node(.bus), slots: [slot("ECHO")])]
    for _ in buses { targets.append(-1); mains.append(false) }
    // Render order: everything before what it feeds.
    var order: [Int] = []
    for i in 0..<nt where !mains[i] && targets[i] < 0 { order.append(i) }
    for m in [seqMain, bussMain] { for i in 0..<nt where targets[i] == m { order.append(i) }; order.append(m) }
    for k in 0..<buses.count { order.append(nt + k) }
    // sends: audio track to bus 0
    tracks[0].node.sends[0].set(0.3)
    let master = entry(node(.master))
    if ahead != nil { for i in tracks.indices where !mains[i] { tracks[i].ahead = AheadTrack() } }
    return GraphSnapshot(generation: 1, tracks: tracks, buses: buses, master: master, maximumFrames: AudioEngine.maximumFrames,
                         trackTargets: targets, renderOrder: order, stackMains: mains, renderAhead: ahead)
}

/// Renders `snap` block by block, as the engine does (positions advance, transport playing).
final class Player {
    let snap: GraphSnapshot
    let workers: RenderWorkers?
    let outL = UnsafeMutablePointer<Float>.allocate(capacity: 8192), outR = UnsafeMutablePointer<Float>.allocate(capacity: 8192)
    let inL = UnsafeMutablePointer<Float>.allocate(capacity: 8192)
    let midi = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 16)
    var monitor = SmoothedValue(0.9)
    var pos: Int64 = 0
    /// The engine's running clock and transport run (play / stop / locate bump `run`).
    var clock: Int64 = 0
    var run: UInt32 = 0
    var target: UUID? = nil
    var aheadOn: Bool
    init(_ snap: GraphSnapshot, workers: RenderWorkers?, aheadOn: Bool = false) {
        self.snap = snap; self.workers = workers; self.aheadOn = aheadOn
        inL.initialize(repeating: 0, count: 8192)
        midi.initialize(repeating: AUv3Unit.MIDIEventBytes(), count: 16)
    }
    func block() {
        var h = HostTiming(); h.tempo = 120; h.beat = Double(pos) / rate * h.tempo / 60; h.playing = true; h.sampleRate = rate; h.valid = true
        h.frame = pos; h.clock = clock; h.run = run
        snap.render(frames: frames, playing: true, host: h, positionFrames: pos, monitorLevel: &monitor, midi: midi, midiCount: 0, midiTarget: target,
                    inputL: inL, inputR: inL, outL: outL, outR: outR, workers: workers, aheadOn: aheadOn)
        pos += Int64(frames); clock += Int64(frames)
    }
    /// Percent of the buffer's time per block (best of three runs of `seconds`), and the
    /// one-core work the meter would count (the render time minus waiting, plus the workers' time).
    func time(seconds: Double) -> (load: Double, work: Double) {
        var best = (Double.infinity, Double.infinity)
        for _ in 0..<3 {
            let blocks = Int(seconds * rate) / frames
            var wall: UInt64 = 0, work: UInt64 = 0
            _ = workers?.takeWorkerTicks()
            for _ in 0..<blocks {
                let t0 = DSPClock.now()
                block()
                let dt = DSPClock.now() &- t0
                wall &+= dt
                work &+= (dt &- min(dt, workers?.lastWaitTicks ?? 0)) &+ (workers?.takeWorkerTicks() ?? 0)
            }
            let audio = Double(blocks * frames) / rate
            let l = Double(wall) * DSPClock.secondsPerTick / audio * 100, w = Double(work) * DSPClock.secondsPerTick / audio * 100
            if l < best.0 { best = (l, w) }
        }
        return best
    }
}

let names = ["audio + plug-ins", "MIDI A", "MIDI B", "SEQ main"] + (0..<lanes).map { "SEQ lane \($0 + 1)" } + ["Drum Buss"]
    + (0..<buss).map { "Drum Buss track \($0 + 1)" } + ["Send A", "Send B", "Stereo Out"]

// 1. One core: the session's DSP load, and DSP by Track (every channel that makes sound is timed).
let one = Player(makeSession(), workers: nil)
for _ in 0..<Int(rate * 3) / frames { one.block() }      // past the 2 s sleep wait
for e in one.snap.allEntries { e.node.telemetry.dspTicks = 0 }
let single = one.time(seconds: Double(env["SECONDS"] ?? "4")!)
print(String(format: "Session on one core: %.2f %% of the buffer (%d frames, 48 kHz)", single.load, frames))
var ticksTotal: UInt64 = 0
for (i, e) in one.snap.allEntries.enumerated() {
    ticksTotal &+= e.node.telemetry.dspTicks
    if env["BREAKDOWN"] != nil { print(String(format: "  %-20@ %llu ticks", names[i], e.node.telemetry.dspTicks)) }
}
let timed = one.snap.tracks.indices.filter { !one.snap.stackMains[$0] }.allSatisfy { one.snap.tracks[$0].node.telemetry.dspTicks > 0 }
check(timed && one.snap.master.node.telemetry.dspTicks > 0, "DSP by Track times every track, aux and the Stereo Out")
let limit = Double(env["SESSION_LIMIT"] ?? "12")!
check(single.load < limit, String(format: "the session stays under %.0f %% of one core here (%.2f %%)", limit, single.load))
check(abs(single.work - single.load) < 1e-9, "on one core the work equals the load")

// 2. All cores: the same sound, bit for bit, and the work the meter counts is the one-core work.
let pool = RenderWorkers(workers: 3)
let many = Player(makeSession(), workers: pool)
let ref = Player(makeSession(), workers: nil)
var same = true
for _ in 0..<Int(rate * 3) / frames {
    many.block(); ref.block()
    for i in 0..<frames where many.outL[i].bitPattern != ref.outL[i].bitPattern || many.outR[i].bitPattern != ref.outR[i].bitPattern { same = false }
}
check(same, "multi-core render is bit-identical to one core")
let spread = many.time(seconds: 2)
print(String(format: "Session on 4 cores: %.2f %% of the buffer, one-core work %.2f %%", spread.load, spread.work))
check(spread.work > spread.load * 0.9, "the work counted while spread covers the tracks the other cores rendered")
pool.stop()

// 3. The multi-core switch: a single slow buffer in a light mix does not keep the cores on.
do {
    var s = SpreadSwitch()
    var avg: Float = 0
    func feed(_ w: Float, _ blocks: Int) { for _ in 0..<blocks { avg += (w - avg) * 0.02; s.update(work: w, average: avg, holdBlocks: 375) } }
    feed(0.06, 400)
    check(!s.on, "a light mix (6 %) renders on one core")
    feed(1.2, 1); feed(0.06, 1)
    check(!s.on, "one slow buffer (a plug-in loading) does not turn the cores on")
    feed(0.06, 2000)
    check(!s.on, "a light mix stays on one core")
    feed(0.5, 200)
    check(s.on, "a heavy mix (50 %) spreads across the cores")
    feed(0.3, 2000)
    check(s.on, "it stays spread while the work is over 25 %")
    feed(0.1, 1000)
    check(!s.on, "and goes back to one core once the work is light again")
    feed(0.95, 1)
    check(!s.on, "a burst with a light average stays on one core")
    feed(0.25, 400); feed(0.95, 1)
    check(s.on, "a buffer near its deadline while the average is over 20 % spreads at once")
    var t = SpreadSwitch(); avg = 0.5
    t.update(work: 0.5, average: 0.5, holdBlocks: 10)
    check(t.on, "on")
    for _ in 0..<5 { t.update(work: 0.01, average: 0.01, holdBlocks: 10) }
    check(t.on, "a change holds for its hold time (no flapping)")
    for _ in 0..<6 { t.update(work: 0.01, average: 0.01, holdBlocks: 10) }
    check(!t.on, "then follows the work")
    t.reset()
    check(!t.on, "Use All CPU Cores off: one core")
}

// 4. An AUv3 instrument with nothing to play rests (its render is skipped) only while the song is
//    stopped, and wakes at once. While the song plays it renders every block, silent or not.
do {
    let unit = AUv3Unit(); unit.ready = true
    let n = node(.midi)
    let e = ChannelEntry(node: n, slots: [], midiStages: [], instrument: unit, stockInstrument: nil, inputMonitor: false, automation: nil,
                         player: nil, plan: nil, preview: nil, regions: [])
    let snap = GraphSnapshot(generation: 1, tracks: [e], buses: [], master: entry(node(.master)), maximumFrames: AudioEngine.maximumFrames,
                             trackTargets: [-1], renderOrder: [0], stackMains: [false])
    let ev = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 4)
    let oL = UnsafeMutablePointer<Float>.allocate(capacity: 8192), oR = UnsafeMutablePointer<Float>.allocate(capacity: 8192)
    let silentIn = UnsafeMutablePointer<Float>.allocate(capacity: 8192); silentIn.initialize(repeating: 0, count: 8192)
    var mon = SmoothedValue(1)
    var pos: Int64 = 0
    var run: UInt32 = 1
    func play(seconds: Double, note: (UInt8, UInt8)? = nil, playing: Bool = false) {
        for b in 0..<Int(seconds * rate) / frames {
            var h = HostTiming(); h.tempo = 120; h.playing = playing; h.sampleRate = rate; h.valid = true; h.frame = pos; h.run = run
            var count = 0
            if b == 0, let (status, vel) = note { var m = AUv3Unit.MIDIEventBytes(); m.length = 3; m.b0 = status; m.b1 = 60; m.b2 = vel; ev[0] = m; count = 1 }
            snap.render(frames: frames, playing: playing, host: h, positionFrames: pos, monitorLevel: &mon, midi: ev, midiCount: count,
                        midiTarget: count > 0 ? n.id : nil, inputL: silentIn, inputR: silentIn, outL: oL, outR: oR)
            pos += Int64(frames)
        }
    }
    let blocksPerSecond = Double(rate) / Double(frames)
    unit.sounding = true; play(seconds: 3)
    check(unit.renders == Int(3 * rate) / frames, "a sounding AUv3 instrument renders every block")
    unit.sounding = false; unit.renders = 0; play(seconds: 12)
    let restAt = Double(unit.renders) / blocksPerSecond
    check(restAt > 6.9 && restAt < 7.2, String(format: "stopped, silent with nothing held, it rests after two seconds plus its tail (%.2f s)", restAt))
    unit.renders = 0; play(seconds: 12, playing: true)
    check(unit.renders == Int(12 * rate) / frames, "while the song plays a silent AUv3 instrument still renders every block (never misses a beat it plays by itself)")
    unit.renders = 0; play(seconds: 1, note: (0x90, 100))
    check(unit.renders == Int(rate) / frames, "a note wakes it on that block")
    unit.renders = 0; play(seconds: 12)
    check(unit.renders == Int(12 * rate) / frames, "a held note keeps it awake even while its output is silent")
    play(seconds: 0.1, note: (0x80, 0)); unit.renders = 0; play(seconds: 12)
    let wait = unit.renders
    unit.renders = 0; run = 2; play(seconds: 1, playing: true)
    check(wait < Int(12 * rate) / frames && unit.renders == Int(rate) / frames, "after the note off it rests again, and play wakes it")
}

// 5. Render-ahead: tracks not played live are rendered ahead in bigger chunks on worker threads
//    (Engine/RenderAhead.swift). What is heard is the same sound, bit for bit, as rendering live:
//    through the hand-over, and while a track that became the live MIDI target plays out what
//    it has ahead and comes back. After a locate the ahead audio is dropped and the track plays
//    on live from where its instrument and plug-ins had got to, so it matches again once the
//    notes rendered ahead have died away, and is handed over again.
do {
    let renderer = AheadRenderer(clock: HostClockBox(), workers: 3)
    renderer.setBuffer(frames: frames, seconds: Double(frames) / rate)
    renderer.setTransport(AheadTransport(sampleRate: rate, tempo: 120))
    let aheadSnap = makeSession(ahead: renderer)
    renderer.publish(aheadSnap)
    let ahead = Player(aheadSnap, workers: nil, aheadOn: true)
    let live = Player(makeSession(), workers: nil)
    var identical = true
    // Blocks come at the pace of a real audio buffer, as on the iPad (rendering them back to back
    // would run faster than any worker could stay ahead).
    var deadline = Date()
    func paced() { deadline += Double(frames) / rate; let wait = deadline.timeIntervalSinceNow; if wait > 0 { usleep(UInt32(wait * 1e6)) } }
    func play(_ seconds: Double, _ each: () -> Void = {}) {
        for _ in 0..<Int(seconds * rate) / frames {
            ahead.block(); live.block(); each(); paced()
            for i in 0..<frames where ahead.outL[i].bitPattern != live.outL[i].bitPattern || ahead.outR[i].bitPattern != live.outR[i].bitPattern {
                identical = false
            }
        }
    }
    func renderedAhead() -> Int { aheadSnap.tracks.filter { $0.ahead?.isAhead == true }.count }
    var mostAhead = 0
    play(3) { mostAhead = max(mostAhead, renderedAhead()) }
    let candidates = aheadSnap.aheadTracks.count
    check(candidates > 0 && mostAhead == candidates, "every track not played live renders ahead (\(mostAhead) of \(candidates))")
    check(identical, "render-ahead output is bit-identical to rendering live")

    let midiTrack = aheadSnap.tracks[1].node.id
    ahead.target = midiTrack; live.target = midiTrack
    play(0.1)
    check(identical && aheadSnap.tracks[1].ahead?.isAhead == false && aheadSnap.tracks[2].ahead?.isAhead == true,
          "the live MIDI target plays out what it has ahead and comes back to live seamlessly; the rest stay ahead")
    play(1)
    check(identical && aheadSnap.tracks[1].ahead?.isAhead == false, "while it is the target it stays live (still identical)")
    ahead.target = nil; live.target = nil

    for p in [ahead, live] { p.pos = Int64(rate * 7.3); p.run += 1 }       // locate
    play(Double(frames) / rate)
    let afterLocate = renderedAhead()
    play(2)
    var residual: Float = 0
    for _ in 0..<Int(2 * rate) / frames {
        ahead.block(); live.block(); paced()
        for i in 0..<frames { residual = max(residual, abs(ahead.outL[i] - live.outL[i]), abs(ahead.outR[i] - live.outR[i])) }
    }
    let residualDB = residual > 0 ? 20 * log10(Double(residual)) : -Double.infinity
    check(afterLocate < candidates && renderedAhead() == candidates && residualDB < -60,
          String(format: "a locate drops the ahead audio and renders live, then hands back; two seconds on it matches live (difference %.0f dBFS, only tails of notes rendered ahead)", residualDB))

    // A knob on a track rendering ahead is heard in the very next block, never ~40 ms late: the
    // change takes the track back to live (crossfading from what was rendered ahead), it stays
    // live while its controls move, and goes ahead again a second after they stop.
    let movedIndices = aheadSnap.tracks.indices.filter { aheadSnap.tracks[$0].ahead?.isAhead == true }
    check(!movedIndices.isEmpty, "tracks are rendering ahead before the knob moves")
    func power(_ p: Player) -> Double { (0..<frames).reduce(0) { $0 + Double(p.outL[$1] * p.outL[$1] + p.outR[$1] * p.outR[$1]) } }
    let span = max(1, Int(0.04 * rate) / frames)        // 40 ms: what render-ahead holds
    var stepBefore: Float = 0, ePlain = 0.0
    for _ in 0..<span {
        ahead.block(); live.block(); paced()
        ePlain += power(live)
        for i in 1..<frames { stepBefore = max(stepBefore, abs(ahead.outL[i] - ahead.outL[i - 1])) }
    }
    let lastBefore = ahead.outL[frames - 1]
    for i in movedIndices {
        _ = aheadSnap.tracks[i].node.frontChanges.push(.trim(0))
        _ = live.snap.tracks[i].node.frontChanges.push(.trim(0))
    }
    ahead.block(); live.block(); paced()
    let liveNow = movedIndices.allSatisfy { aheadSnap.tracks[$0].ahead?.isAhead == false }
    var handStep = abs(ahead.outL[0] - lastBefore)
    for i in 1..<frames { handStep = max(handStep, abs(ahead.outL[i] - ahead.outL[i - 1])) }
    // The next 40 ms (what was rendered ahead before the move): the level follows the move at
    // once, as live does. The waveform is not bit-identical to live: the instruments and plug-ins
    // had already run those 40 ms ahead, so they carry on from there (the same as after a locate).
    var eAhead = 0.0, eLive = 0.0
    for _ in 0..<span {
        ahead.block(); live.block(); paced()
        eAhead += power(ahead); eLive += power(live)
    }
    func dB(_ e: Double, _ ref: Double) -> Double { e > 0 && ref > 0 ? 10 * log10(e / ref) : -Double.infinity }
    print(String(format: "     40 ms after the move, against the 40 ms before it: ahead %.1f dB, live %.1f dB",
                 dB(eAhead, ePlain), dB(eLive, ePlain)))
    check(liveNow, "a knob move takes its track back to live in the block it arrives")
    // (Before, the 40 ms already rendered played on unchanged: about 0 dB here.)
    check(dB(eLive, ePlain) < -2 && abs(dB(eAhead, ePlain) - dB(eLive, ePlain)) < 1.5,
          String(format: "the move is heard at once: in the 40 ms after it the level drops with live (%.1f vs %.1f dB)", dB(eAhead, ePlain), dB(eLive, ePlain)))
    check(handStep <= max(stepBefore * 2, 0.05),
          String(format: "the hand-back crossfades: largest step %.4f vs %.4f in the block before", handStep, stepBefore))
    let stillLive = movedIndices.allSatisfy { aheadSnap.tracks[$0].ahead?.isAhead == false }
    play(1.5)
    check(stillLive && renderedAhead() == candidates, "it stays live while its controls move, and renders ahead again a second after they stop")
    renderer.stop()
}

// 6. Hand-backs never play a note twice or drop one. A note list per instrument, in the
//    instrument's own time (the frames it has rendered when the note arrives), must be the
//    same with render-ahead as live, through knob moves on tracks rendering ahead, the
//    multi-core switch turning off and on again, a track becoming the live target and back.
final class NoteLog: StockInstrument {
    var rendered: Int64 = 0
    var notes: [String] = []
    var phase: Float = 0
    var level: Float = 0
    func prepare(sampleRate: Double, maximumFrames: Int, clock: HostClockBox) {}
    func render(_ block: StereoBlock, midi: UnsafePointer<AUv3Unit.MIDIEventBytes>, midiCount: Int) {
        for i in 0..<midiCount {
            let e = midi[i]
            if e.b0 & 0xF0 == 0x90 && e.b2 > 0 { notes.append("\(rendered + Int64(e.sampleOffset)):\(e.b1)"); level = 0.2 }
        }
        for i in 0..<block.frames {
            phase += 0.05; if phase > 6.283 { phase -= 6.283 }
            level *= 0.9995
            block.left[i] = sinf(phase) * level; block.right[i] = block.left[i]
        }
        rendered += Int64(block.frames)
    }
    func allNotesOff() {}
}
do {
    func session(ahead: AheadRenderer?) -> (GraphSnapshot, [NoteLog]) {
        var tracks: [ChannelEntry] = [], logs: [NoteLog] = []
        for k in 0..<4 {
            let log = NoteLog(); logs.append(log)
            let n = node(.midi)
            var e = ChannelEntry(node: n, slots: [slot("PRESS")], midiStages: [], instrument: nil, stockInstrument: log, inputMonitor: false,
                                 automation: nil, player: MidiTrackPlayer(), plan: plan(pitch: UInt8(40 + k), every: 0.25 * Double(1 + k % 2), length: 0.2),
                                 preview: PreviewSynth(), regions: [])
            if ahead != nil { e.ahead = AheadTrack() }
            tracks.append(e)
        }
        let snap = GraphSnapshot(generation: 1, tracks: tracks, buses: [], master: entry(node(.master)), maximumFrames: AudioEngine.maximumFrames,
                                 trackTargets: [-1, -1, -1, -1], renderOrder: [0, 1, 2, 3], stackMains: [false, false, false, false], renderAhead: ahead)
        return (snap, logs)
    }
    let renderer = AheadRenderer(clock: HostClockBox(), workers: 3)
    renderer.setBuffer(frames: frames, seconds: Double(frames) / rate)
    renderer.setTransport(AheadTransport(sampleRate: rate, tempo: 120))
    let (aSnap, aLogs) = session(ahead: renderer)
    renderer.publish(aSnap)
    let (lSnap, lLogs) = session(ahead: nil)
    let a = Player(aSnap, workers: nil, aheadOn: true), l = Player(lSnap, workers: nil)
    var deadline = Date()
    var blocks = 0, mostAhead = 0
    func play(_ seconds: Double, _ each: (Int) -> Void = { _ in }) {
        for b in 0..<Int(seconds * rate) / frames {
            each(b)
            a.block(); l.block(); blocks += 1
            mostAhead = max(mostAhead, aSnap.tracks.filter { $0.ahead?.isAhead == true }.count)
            deadline += Double(frames) / rate
            let wait = deadline.timeIntervalSinceNow; if wait > 0 { usleep(UInt32(wait * 1e6)) }
        }
    }
    play(2)
    let wentAhead = mostAhead
    // Knob moves on every track now and then (a trim, as a fader-side knob would).
    play(3) { b in
        if b % 40 == 7 { for i in 0..<4 { _ = aSnap.tracks[i].node.frontChanges.push(.trim(1)); _ = lSnap.tracks[i].node.frontChanges.push(.trim(1)) } }
    }
    play(2)
    // The multi-core switch goes off for a second, then on again.
    a.aheadOn = false; play(1); a.aheadOn = true; play(2)
    // A track becomes the one played live, then not.
    a.target = aSnap.tracks[1].node.id; l.target = lSnap.tracks[1].node.id; play(1)
    a.target = nil; l.target = nil; play(2)
    renderer.stop()
    var same = true
    for k in 0..<4 {
        // What the ahead instrument rendered past the playhead isn't heard yet: compare up to it.
        let heard = aLogs[k].notes.filter { Int64($0.split(separator: ":")[0])! < lLogs[k].rendered }
        guard heard != lLogs[k].notes else { continue }
        same = false
        let extra = heard.count - lLogs[k].notes.count
        print("     track \(k + 1): \(heard.count) notes ahead vs \(lLogs[k].notes.count) live (\(extra >= 0 ? "+" : "")\(extra))")
    }
    check(wentAhead == 4, "every track went ahead (\(wentAhead) of 4)")
    check(same, "every note plays once, on its frame, through knob moves, the switch going off and on, and live targets (\(lLogs.map { $0.notes.count }.reduce(0, +)) notes)")
}

print(failures == 0 ? "dsp session: all checks passed" : "dsp session: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
