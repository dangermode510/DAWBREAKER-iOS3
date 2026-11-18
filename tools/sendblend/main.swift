import Foundation
// The checks tools/sendblend/check.sh runs against GraphSnapshot.render (Engine/AudioGraph.swift):
// any number of sends from one channel, each into its own aux, all blend; none replaces another.
let rate = 48_000.0, frames = 256, blocks = 120
setbuf(stdout, nil)
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL:", msg) } else { print("ok  ", msg) } }

// A steady noise clip (0.3 peak, left and right different), long enough for every run.
let clipFrames = frames * blocks + frames
let cl = UnsafeMutablePointer<Float>.allocate(capacity: clipFrames), cr = UnsafeMutablePointer<Float>.allocate(capacity: clipFrames)
var seed: UInt32 = 11
for i in 0..<clipFrames {
    seed = seed &* 1_664_525 &+ 1_013_904_223
    let x = Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.3
    cl[i] = x; cr[i] = x * 0.7 + 0.05 * sinf(Float(i) * 0.01)
}
let clip = ClipBuffer(frames: clipFrames, left: cl, right: cr)

func node(_ kind: TrackKind) -> ChannelNode {
    let c = ChannelNode(id: UUID(), kind: kind, maximumFrames: AudioEngine.maximumFrames); c.configureSmoothing(sampleRate: rate); return c
}
func slot(_ name: String) -> SlotNode {
    let d = EffectCatalog.loadable.first { $0.displayName == name }!
    let p = d.make(); p.prepare(sampleRate: rate, maximumFrames: AudioEngine.maximumFrames)
    let s = SlotNode(instanceID: UUID(), processor: p, correlated: d.dryWetIsCorrelated, maximumFrames: AudioEngine.maximumFrames)
    s.configureSmoothing(sampleRate: rate); return s
}
func entry(_ c: ChannelNode, slots: [SlotNode?] = [], playing: Bool) -> ChannelEntry {
    ChannelEntry(node: c, slots: slots, midiStages: [], instrument: nil, stockInstrument: nil, inputMonitor: false, automation: nil,
                 player: nil, plan: nil, preview: nil,
                 regions: playing ? [RegionPlay(startFrames: 0, endFrames: Int64(clipFrames), offsetFrames: 0, looped: false, gain: 1, buffer: clip,
                                                contentFrames: Int64(clipFrames), startBeats: 0, offsetBeats: 0, lengthBeats: 0)] : [])
}

/// Every channel's post-fader output and the master, block after block.
struct Capture {
    var track: [Float] = []
    var aux: [[Float]]
    var master: [Float] = []
    init(auxes: Int) { aux = Array(repeating: [], count: auxes) }
}

/// Plays the graph `snaps(block)` returns for each block (so a test can swap in a rebuilt
/// snapshot mid-play, as AudioEngine.apply does) and captures every channel, left side.
func play(_ track: ChannelNode, _ auxes: [ChannelNode], blocks: Int = blocks, before: (Int) -> Void = { _ in },
          snap: (Int) -> GraphSnapshot) -> Capture {
    var cap = Capture(auxes: auxes.count)
    let outL = UnsafeMutablePointer<Float>.allocate(capacity: frames), outR = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    let silent = UnsafeMutablePointer<Float>.allocate(capacity: frames); silent.initialize(repeating: 0, count: frames)
    let midi = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1); midi.initialize(to: AUv3Unit.MIDIEventBytes())
    var monitor = SmoothedValue(1)
    var pos: Int64 = 0
    for b in 0..<blocks {
        before(b)
        var h = HostTiming(); h.tempo = 120; h.beat = Double(pos) / rate * 2; h.playing = true; h.sampleRate = rate; h.valid = true; h.frame = pos
        snap(b).render(frames: frames, playing: true, host: h, positionFrames: pos, monitorLevel: &monitor, midi: midi, midiCount: 0, midiTarget: nil,
                       inputL: silent, inputR: silent, outL: outL, outR: outR)
        for i in 0..<frames {
            cap.track.append(track.left.pointer[i])
            for k in auxes.indices { cap.aux[k].append(auxes[k].left.pointer[i]) }
            cap.master.append(outL[i])
        }
        pos += Int64(frames)
    }
    return cap
}
func maxDiff(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).reduce(0) { max($0, abs($1.0 - $1.1)) } }
func rms(_ a: [Float]) -> Float { sqrtf(a.reduce(0) { $0 + $1 * $1 } / Float(max(1, a.count))) }

let effects = ["HALL REVERB", "DIGITAL DELAY", "CHORUS", "PLATE", "TAPE ECHO", "SPACE", "ECHO", "ROOM REVERB"]
let n = effects.count
let modes: [SendMode] = [.postPan, .postFader, .preFader]
let levels: [Double] = [0.9, 0.7, 0.5, 0.8, 0.6, 1.0, 0.4, 0.75]

/// One track (fader −6 dB, panned right a little, also playing to the master) into `n` auxes,
/// each with its own effect; `on` picks which sends are up. Send k uses mode k % 3.
func session(on: Set<Int>, rebuildAt: Int? = nil, sweep: Int? = nil) -> Capture {
    let t = node(.audio)
    t.fader.set(Gain.linear(fromDecibels: -6)); t.fader.snap()
    t.pan.set(0.3); t.pan.snap()
    let auxes = (0..<n).map { _ in node(.bus) }
    let slots = effects.map(slot)
    for k in 0..<n {
        t.sendMode[k] = modes[k % 3]
        if on.contains(k) && rebuildAt == nil { t.sends[k].set(levels[k]); t.sends[k].snap() }
    }
    func build(_ sends: [Int]) -> GraphSnapshot {
        var te = entry(t, playing: true)
        te.sendBank = t.latestBank
        te.sendBuses = sends
        return GraphSnapshot(generation: 1, tracks: [te], buses: (0..<n).map { entry(auxes[$0], slots: [slots[$0]], playing: false) },
                             master: entry(node(.master), playing: false), maximumFrames: AudioEngine.maximumFrames,
                             trackTargets: Array(repeating: -1, count: n + 1), renderOrder: Array(0...n),
                             stackMains: Array(repeating: false, count: n + 1))
    }
    if let rebuildAt {
        // Sends 0 … 3 up from the start; the rest come on at `rebuildAt` with a rebuilt graph,
        // as Session.setSend does for a send turned on from -∞.
        let early = on.filter { $0 < 4 }.sorted(), all = on.sorted()
        for k in early { t.sends[k].set(levels[k]); t.sends[k].snap() }
        let first = build(early), second = build(all)
        return play(t, auxes, before: { b in
            if b == rebuildAt { for k in all where k >= 4 { t.latestBank.levels[k].set(levels[k]) } }
        }, snap: { $0 < rebuildAt ? first : second })
    }
    let graph = build(on.sorted())
    return play(t, auxes, before: { b in
        // Another send moved by hand all through the run (the mailbox sets the bank between blocks).
        if let sweep, b % 6 == 0 { t.latestBank.levels[sweep].set(Double((b / 6) % 5) * 0.25) }
    }, snap: { _ in graph })
}

// 1. Each aux with every send up plays exactly what it plays with only its own send up.
let everything = session(on: Set(0..<n))
var worst: Float = 0
var allAudible = true
for k in 0..<n {
    let alone = session(on: [k])
    worst = max(worst, maxDiff(everything.aux[k], alone.aux[k]))
    if rms(alone.aux[k]) < 1e-3 { allAudible = false }
}
check(allAudible, "every one of \(n) auxes sounds from its send (reverb, delay, chorus, plate, tape echo …)")
check(worst < 1e-6, "with all \(n) sends up, each aux plays exactly what its send alone gives it (worst difference \(worst))")

// 2. The master is the track plus every aux: nothing replaced, nothing lost.
var sum = everything.track
for k in 0..<n { for i in sum.indices { sum[i] += everything.aux[k][i] } }
let masterErr = maxDiff(everything.master, sum)
check(masterErr < 1e-5, "the master is the track plus all \(n) aux returns, summed (difference \(masterErr))")
let none = session(on: [])
check(rms(everything.master) > rms(none.master) * 1.2, "the aux returns add to the dry track at the master (\(rms(none.master)) → \(rms(everything.master)))")

// 3. Turning one send up, down and round leaves every other send's aux untouched.
for moving in [1, 4] {
    let swept = session(on: Set(0..<n), sweep: moving)
    var others: Float = 0
    for k in 0..<n where k != moving { others = max(others, maxDiff(swept.aux[k], everything.aux[k])) }
    check(others < 1e-6, "moving send \(moving + 1) all through the run leaves the other \(n - 1) auxes untouched (difference \(others))")
}

// 4. Sends switched on mid-play (a rebuilt graph, same channels) leave the sends already playing alone.
let rebuilt = session(on: Set(0..<n), rebuildAt: 40)
var early: Float = 0
for k in 0..<4 { early = max(early, maxDiff(rebuilt.aux[k], everything.aux[k])) }
check(early < 1e-6, "turning sends 5–8 on mid-play leaves sends 1–4 exactly as they were (difference \(early))")
let lateStart = 40 * frames
check(rms(Array(rebuilt.aux[6][(lateStart + 4 * frames)...])) > 1e-3, "a send turned on mid-play is heard in its aux")

// 5. Aux into aux: aux 2 hears the track's send and aux 1's send, summed.
do {
    func run(trackToAux2: Bool, aux1ToAux2: Bool) -> Capture {
        let t = node(.audio), a1 = node(.bus), a2 = node(.bus)
        t.sends[0].set(0.8); t.sends[0].snap()
        if trackToAux2 { t.sends[1].set(0.6); t.sends[1].snap() }
        if aux1ToAux2 { a1.sends[1].set(0.5); a1.sends[1].snap() }
        var te = entry(t, playing: true); te.sendBuses = [0, 1]
        var e1 = entry(a1, slots: [slot("DIGITAL DELAY")], playing: false); e1.sendBuses = [1]
        let e2 = entry(a2, playing: false)       // no plug-in: what arrives is what plays
        let g = GraphSnapshot(generation: 1, tracks: [te], buses: [e1, e2], master: entry(node(.master), playing: false),
                              maximumFrames: AudioEngine.maximumFrames, trackTargets: [-1, -1, -1], renderOrder: [0, 1, 2],
                              stackMains: [false, false, false])
        return play(t, [a1, a2], snap: { _ in g })
    }
    let both = run(trackToAux2: true, aux1ToAux2: true)
    let fromTrack = run(trackToAux2: true, aux1ToAux2: false), fromAux = run(trackToAux2: false, aux1ToAux2: true)
    var expect = fromTrack.aux[1]
    for i in expect.indices { expect[i] += fromAux.aux[1][i] }
    let err = maxDiff(both.aux[1], expect)
    check(rms(fromAux.aux[1]) > 1e-3 && err < 1e-5, "aux into aux: an aux fed by a track and by another aux plays both, summed (difference \(err))")
}

// 6. Delay compensation: a delaying plug-in on one aux; the master is still every path, summed and lined up.
do {
    let fx = ["HALL REVERB", "TUNE", "DIGITAL DELAY"]
    let t = node(.audio)
    let auxes = fx.map { _ in node(.bus) }
    let slots = fx.map(slot)
    for k in fx.indices { t.sends[k].set(0.7); t.sends[k].snap() }
    let latency = slots.map { $0.processor.latencySamples }
    let plan = DelayCompensation.plan(rack: [0] + latency, targets: Array(repeating: -1, count: fx.count + 1), order: Array(0...fx.count),
                                      sends: [Array(fx.indices)] + fx.map { _ in [] }, trackCount: 1,
                                      summing: [false] + fx.map { _ in true }, live: Array(repeating: false, count: fx.count + 1),
                                      masterRack: 0, sendSlots: fx.count)
    func line(_ d: Int) -> CompensationDelay? { d > 0 ? CompensationDelay(delay: d) : nil }
    var te = entry(t, playing: true)
    te.sendBuses = Array(fx.indices)
    te.compOutput = line(plan.output[0])
    if plan.sends[0].contains(where: { $0 > 0 }) { te.compSends = plan.sends[0].map(line) }
    var buses: [ChannelEntry] = []
    for k in fx.indices { var e = entry(auxes[k], slots: [slots[k]], playing: false); e.compOutput = line(plan.output[k + 1]); buses.append(e) }
    let g = GraphSnapshot(generation: 1, tracks: [te], buses: buses, master: entry(node(.master), playing: false),
                          maximumFrames: AudioEngine.maximumFrames, trackTargets: Array(repeating: -1, count: fx.count + 1),
                          renderOrder: Array(0...fx.count), stackMains: Array(repeating: false, count: fx.count + 1))
    let cap = play(t, auxes, snap: { _ in g })
    // Expected master: each channel's output moved later by its own compensation delay.
    var expect = Array(repeating: Float(0), count: cap.master.count)
    let outs = [cap.track] + cap.aux
    for c in outs.indices { let d = plan.output[c]; for i in d..<expect.count { expect[i] += outs[c][i - d] } }
    let err = maxDiff(cap.master, expect)
    check(latency[1] > 0 && plan.output[1] == latency[1] && plan.output[3] == latency[1],
          "a \(latency[1])-sample plug-in on aux 2 delays the other auxes and the dry track by the same amount")
    check(err < 1e-5 && rms(cap.aux[0]) > 1e-3 && rms(cap.aux[2]) > 1e-3,
          "with compensation, the master is the track and all three auxes summed and lined up (difference \(err))")
}

print(failures == 0 ? "send blend: all passed" : "send blend: \(failures) failed")
if failures > 0 { exit(1) }
