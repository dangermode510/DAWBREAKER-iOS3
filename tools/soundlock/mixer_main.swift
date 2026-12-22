// R SOUND LOCK, mixer part: the channel strip and the summing in the real mixer graph
// (GraphSnapshot, Engine/AudioGraph.swift, built by the tools/dspsession recipe with the native
// core). Six audio tracks play the lock's six sounding signals into two auxes and the master;
// each scenario moves the strip's controls on a fixed schedule at block boundaries (where the
// engine's command queue applies them) and the master output and every channel's meter sums are
// hashed. Covers: input trim, fader, Balance and Stereo Pan (at rest and gliding), width, mute,
// solo, the VCA gain, sends in all three modes (at rest, gliding, following a moving fader),
// aux returns and the sum into the master, in the uneven block pattern.

private let rate = 48_000.0
private let seconds = 1.0

private func clip(_ s: SoundLock.Signal) -> ClipBuffer {
    let n = s.left.count
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    for i in 0..<n { l[i] = s.left[i]; r[i] = s.right[i] }
    return ClipBuffer(frames: n, left: l, right: r)
}

private func node(_ kind: TrackKind) -> ChannelNode {
    let n = ChannelNode(id: UUID(), kind: kind, maximumFrames: AudioEngine.maximumFrames)
    n.configureSmoothing(sampleRate: rate)
    return n
}

private func entry(_ n: ChannelNode, regions: [RegionPlay] = []) -> ChannelEntry {
    ChannelEntry(node: n, slots: [], midiStages: [], instrument: nil, stockInstrument: nil, inputMonitor: false, automation: nil,
                 player: nil, plan: nil, preview: nil, regions: regions)
}

/// What a scenario does before block `b` (frame `at`) to tracks `t`, auxes `x` and the master `m`.
private typealias Moves = (_ b: Int, _ at: Int, _ t: [ChannelNode], _ x: [ChannelNode], _ m: ChannelNode) -> Void

private func dB(_ d: Double) -> Double { pow(10, d / 20) }

private let scenarios: [(String, Moves)] = [
    // Everything set once: the first blocks glide, then the whole-block paths.
    ("rest", { b, _, t, x, _ in
        guard b == 0 else { return }
        for (i, n) in t.enumerated() {
            n.fader.set(dB([-6, 0, -12, 3, -3, -20][i])); n.pan.set([0, -0.5, 0.7, -1, 1, 0.25][i])
            n.sends[0].set(0.5); n.sends[1].set(i % 2 == 0 ? 0.3 : 0)
            n.sendMode[1] = [.preFader, .postFader, .postPan][i % 3]
        }
        x[0].fader.set(dB(-3)); x[1].pan.set(-0.3)
    }),
    // A hand on every control: new targets every few blocks, glides landing mid-block.
    ("moving", { b, _, t, x, m in
        for (i, n) in t.enumerated() {
            if (b + i) % 3 == 0 { n.fader.set(dB(Double((b * 7 + i * 5) % 30) - 24)) }
            if (b + i) % 5 == 0 { n.pan.set([-1, -0.6, -0.1, 0, 0.02, 0.4, 0.9, 1, -1.3][(b / 5 + i) % 9]) }
            if (b + i) % 6 == 0 { n.trim.set(dB(Double((b + i * 3) % 13) - 6)) }
            if (b + i) % 4 == 0 { n.sends[0].set(Double((b + i) % 9) / 8); n.sends[1].set(Double((b * 3 + i) % 7) / 6) }
            if b == 0 { n.sendMode[0] = [.postFader, .preFader, .postPan][i % 3]; n.sendMode[1] = [.postPan, .postFader, .preFader][i % 3] }
            if (b + i) % 41 == 0 { n.mute.toggle() }
        }
        if b % 9 == 0 { x[0].fader.set(dB(Double(b % 12) - 9)); x[1].pan.set(b % 18 == 0 ? 0.6 : -0.6) }
        if b % 23 == 0 { m.fader.set(dB(Double(b % 6) - 4)) }
    }),
    // Stereo Pan on every track, pan and width moving.
    ("stereo pan", { b, _, t, _, _ in
        for (i, n) in t.enumerated() {
            if b == 0 { n.stereoPan = true; n.sends[0].set(0.4); n.sendMode[0] = i % 2 == 0 ? .postPan : .postFader }
            if (b + i) % 4 == 0 { n.pan.set(Double((b + i * 2) % 11) / 5 - 1) }
            if (b + i) % 7 == 0 { n.stereoWidth.set(Double((b + i) % 9) / 4 - 1) }
            if (b + i) % 10 == 0 { n.fader.set(dB(Double((b + i) % 8) - 6)) }
        }
    }),
    // Solo in and out (the solo-muted tracks fade and send nothing), and the VCA gain.
    ("solo and vca", { b, _, t, x, _ in
        if b == 0 { for n in t { n.sends[0].set(0.6); n.sendMode[0] = .preFader } }
        if b == 40 { t[2].solo = true; x[0].solo = true }
        if b == 120 { t[2].solo = false; x[0].solo = false; t[4].solo = true }
        if b == 200 { t[4].solo = false }
        for (i, n) in t.enumerated() where (b + i) % 15 == 0 { n.vcaGain = Float(dB(Double((b + i) % 5) * -3)) }
    }),
]

private func run(_ moves: Moves, _ signals: [SoundLock.Signal]) -> [String] {
    let tracks = signals.map { s in
        entry(node(.audio), regions: [RegionPlay(startFrames: 0, endFrames: Int64(rate * 600), offsetFrames: 0, looped: true, gain: 1,
                                                 buffer: clip(s), contentFrames: Int64(s.left.count), startBeats: 0, offsetBeats: 0, lengthBeats: 0)])
    }
    let buses = [entry(node(.bus)), entry(node(.bus))]
    let master = entry(node(.master))
    let n = tracks.count + buses.count
    let snap = GraphSnapshot(generation: 1, tracks: tracks, buses: buses, master: master, maximumFrames: AudioEngine.maximumFrames,
                             trackTargets: Array(repeating: -1, count: n), renderOrder: Array(0..<n), stackMains: Array(repeating: false, count: n),
                             renderAhead: nil)
    let mb = SoundLock.maxBlock
    let outL = UnsafeMutablePointer<Float>.allocate(capacity: mb), outR = UnsafeMutablePointer<Float>.allocate(capacity: mb)
    let inL = UnsafeMutablePointer<Float>.allocate(capacity: mb); inL.initialize(repeating: 0, count: mb)
    let midi = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1); midi.initialize(to: AUv3Unit.MIDIEventBytes())
    defer { outL.deallocate(); outR.deallocate(); inL.deallocate(); midi.deallocate() }
    var monitor = SmoothedValue(1)
    var out = SoundLock.Hash()
    let total = Int(rate * seconds)
    var at = 0, b = 0
    let t = tracks.map(\.node), x = buses.map(\.node)
    while at < total {
        let f = min(SoundLock.blocks[b % SoundLock.blocks.count], total - at)
        moves(b, at, t, x, master.node)
        let pos = Int64(at)
        var h = HostTiming(); h.tempo = 120; h.beat = Double(pos) / rate * 2; h.playing = true; h.sampleRate = rate; h.valid = true
        h.frame = pos; h.clock = pos; h.run = 1
        snap.render(frames: f, playing: true, host: h, positionFrames: pos, monitorLevel: &monitor, midi: midi, midiCount: 0, midiTarget: nil,
                    inputL: inL, inputR: inL, outL: outL, outR: outR, workers: Optional<RenderWorkers>.none, aheadOn: false)
        for k in 0..<f { out.add(outL[k]); out.add(outR[k]) }
        at += f; b += 1
    }
    // Every channel's meter sums over the whole run (the order they were added in is part of them).
    var meters = SoundLock.Hash()
    for e in tracks + buses + [master] {
        let m = e.node.telemetry
        for v in [m.prePeakLeft, m.prePeakRight, m.peakLeft, m.peakRight, m.sumSquares, m.sumSquaresLeft, m.sumSquaresRight] { meters.add(v) }
        meters.add(Float(m.sampleCount))
    }
    return [out.entry, meters.entry]
}

let t0 = Date()
let sounding = SoundLock.signals.filter { $0.name != "silence" }
for (name, moves) in scenarios {
    SoundLock.line("mixer/\(name)", "default", run(moves, sounding))
}
SoundLock.done("mixer", scenarios.count, scenarios.count, since: t0)
