import Foundation
// R RT AUDIT: the audio thread neither allocates nor waits on a lock. Built with the real mixer
// graph (as tools/dspsession builds it); every built-in effect is loaded, one per audio track,
// plus sampler instruments, a sequencer stack, two sends and the master. After a warm-up, every
// render block is counted by an interposed malloc / pthread_mutex_lock (tools/rtaudit/rtcount.c)
// armed only around the render and the audio-thread work the engine does at block boundaries:
// parameter changes, bypass on and off, fader, pan and mute moves, transport stop and start.
let rate = 48_000.0
let frames = Int(ProcessInfo.processInfo.environment["FRAMES"] ?? "256")!
setbuf(stdout, nil)
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL:", msg) } else { print("ok  ", msg) } }

typealias ArmFn = @convention(c) (Int32) -> Void
typealias CountFn = @convention(c) () -> Int
let me = dlopen(nil, RTLD_NOW)
guard let a = dlsym(me, "rtcount_arm"), let c1 = dlsym(me, "rtcount_allocs"), let c2 = dlsym(me, "rtcount_locks") else {
    print("FAIL: the counting allocator isn't loaded (LD_PRELOAD)"); exit(1)
}
let arm = unsafeBitCast(a, to: ArmFn.self), allocs = unsafeBitCast(c1, to: CountFn.self), locks = unsafeBitCast(c2, to: CountFn.self)
// The counter itself works: an allocation while armed is seen.
arm(1); let probe = UnsafeMutablePointer<Float>.allocate(capacity: 64); arm(0); probe.deallocate()
check(allocs() > 0, "the counter sees an allocation made while armed")
let baseAllocs = allocs(), baseLocks = locks()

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
let song = noise(Int(rate) * 4, decay: 0), hit = noise(Int(rate * 0.4), decay: 3000), tone = noise(Int(rate * 2), decay: 0)
func qs(_ buf: ClipBuffer, oneShot: Bool) -> QuickSamplerEngine {
    let q = QuickSamplerEngine()
    q.prepare(sampleRate: rate, maximumFrames: frames, clock: HostClockBox())
    var p = QSPatch(); p.mode = oneShot ? .oneShot : .classic
    if !oneShot { p.loop = .forward; p.filterOn = true }
    q.publish(QSParams(p, frames: buf.frames), runtime: QSRuntime(buffer: buf, sliceFrames: []))
    return q
}
func node(_ kind: TrackKind) -> ChannelNode { let n = ChannelNode(id: UUID(), kind: kind, maximumFrames: AudioEngine.maximumFrames); n.configureSmoothing(sampleRate: rate); return n }
func slot(_ d: ProcessorDescriptor) -> SlotNode {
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
func entry(_ n: ChannelNode, slots: [SlotNode?] = [], inst: StockInstrument? = nil, plan p: MidiPlan? = nil, regions: [RegionPlay] = []) -> ChannelEntry {
    ChannelEntry(node: n, slots: slots, midiStages: [], instrument: nil, stockInstrument: inst, inputMonitor: false, automation: nil,
                 player: p == nil ? nil : MidiTrackPlayer(), plan: p, preview: p == nil ? nil : PreviewSynth(), regions: regions)
}
let envv = ProcessInfo.processInfo.environment
let effects = envv["EFFECTS"] == "0" ? Array(EffectCatalog.loadable.filter { $0.displayName == "SPACE" || $0.displayName == "ECHO" }) : EffectCatalog.loadable
var tracks: [ChannelEntry] = [], targets: [Int] = [], mains: [Bool] = []
// Every built-in effect on its own audio track, eight to a track.
var k = 0
while k < effects.count {
    let group = Array(effects[k..<min(k + 8, effects.count)])
    tracks.append(entry(node(.audio), slots: group.map(slot), regions: [RegionPlay(startFrames: 0, endFrames: Int64(rate * 600), offsetFrames: 0, looped: true, gain: 1, buffer: song, contentFrames: Int64(song.frames), startBeats: 0, offsetBeats: 0, lengthBeats: 0)]))
    targets.append(-1); mains.append(false)
    k += 8
}
for i in 0..<(envv["NOMIDI"] != nil ? 0 : 2) { tracks.append(entry(node(.midi), inst: qs(tone, oneShot: false), plan: plan(pitch: UInt8(48 + i * 12), every: 1, length: 0.9, chord: [UInt8(52 + i * 12), UInt8(55 + i * 12)]))); targets.append(-1); mains.append(false) }
let seqMain = tracks.count
tracks.append(entry(node(.bus))); targets.append(-1); mains.append(true)
for i in 0..<(envv["NOSEQ"] != nil ? 0 : 4) { tracks.append(entry(node(.midi), inst: qs(hit, oneShot: true), plan: plan(pitch: UInt8(NoteName.sampleRoot), every: 0.25 * Double(1 + i % 3), length: 0.1))); targets.append(seqMain); mains.append(false) }
let nt = tracks.count
let space = effects.first { $0.displayName == "SPACE" }!, echo = effects.first { $0.displayName == "ECHO" }!
let buses = [entry(node(.bus), slots: [slot(space)]), entry(node(.bus), slots: [slot(echo)])]
for _ in buses { targets.append(-1); mains.append(false) }
var order: [Int] = []
for i in 0..<nt where !mains[i] && targets[i] < 0 { order.append(i) }
for i in 0..<nt where targets[i] == seqMain { order.append(i) }
order.append(seqMain)
for b in 0..<buses.count { order.append(nt + b) }
tracks[0].node.sends[0].set(0.3); tracks[1].node.sends[1].set(0.2)
let master = entry(node(.master))
let snap = GraphSnapshot(generation: 1, tracks: tracks, buses: buses, master: master, maximumFrames: AudioEngine.maximumFrames,
                         trackTargets: targets, renderOrder: order, stackMains: mains, renderAhead: nil)

let outL = UnsafeMutablePointer<Float>.allocate(capacity: 8192), outR = UnsafeMutablePointer<Float>.allocate(capacity: 8192)
let inL = UnsafeMutablePointer<Float>.allocate(capacity: 8192); inL.initialize(repeating: 0, count: 8192)
let midi = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 16); midi.initialize(repeating: AUv3Unit.MIDIEventBytes(), count: 16)
var monitor = SmoothedValue(0.9)
var pos: Int64 = 0, clockFrames: Int64 = 0, run: UInt32 = 0
var playing = true
func block() {
    var h = HostTiming(); h.tempo = 120; h.beat = Double(pos) / rate * h.tempo / 60; h.playing = playing; h.sampleRate = rate; h.valid = true
    h.frame = pos; h.clock = clockFrames; h.run = run
    snap.render(frames: frames, playing: playing, host: h, positionFrames: pos, monitorLevel: &monitor, midi: midi, midiCount: 0, midiTarget: Optional<UUID>.none,
                inputL: inL, inputR: inL, outL: outL, outR: outR, workers: Optional<RenderWorkers>.none, aheadOn: false)
    if playing { pos += Int64(frames) }
    clockFrames += Int64(frames)
}
let allSlots = (tracks + buses).flatMap { $0.slots.compactMap { $0 } }
let specs = effects.map { $0.parameters }
/// What the engine does on the audio thread at a block boundary, step `n` of the test.
func boundary(_ n: Int) {
    if n % 40 == 10 { for s in allSlots { s.setBypassed(true) } }
    if n % 40 == 30 { for s in allSlots { s.setBypassed(false) } }
    if n % 16 == 0 {
        for (i, s) in allSlots.enumerated() {
            guard let d = effects.first(where: { $0.typeID == s.processor.typeID }) else { continue }
            for p in d.parameters.prefix(4) {
                let x = Double((n / 16 + i) % 5) / 4
                s.processor.setParameter(p.id, value: p.minimum + (p.maximum - p.minimum) * x)
            }
        }
    }
    if n % 24 == 0 { for t in tracks { t.node.fader.set(n % 48 == 0 ? 0.3 : 1); t.node.pan.set(n % 48 == 0 ? -0.5 : 0.4) } }
    if n % 100 == 50 { tracks[0].node.mute = true }
    if n % 100 == 60 { tracks[0].node.mute = false }
    if n % 300 == 200 { playing = false; run &+= 1 }
    if n % 300 == 220 { playing = true; run &+= 1 }
}
// Warm-up: first-use work (Swift metadata, lazy scratch) happens here, outside the count.
for n in 0..<1500 { boundary(n); block() }
let blocks = Int(ProcessInfo.processInfo.environment["BLOCKS"] ?? "3000")!
let a0 = allocs(), l0 = locks()
let t0 = Date()
for n in 1500..<(1500 + blocks) { arm(1); boundary(n); block(); arm(0) }
let seconds = Date().timeIntervalSince(t0)
// Where any allocation happens: the block-boundary work and the render counted apart, then
// one track at a time (TRACE=1).
if ProcessInfo.processInfo.environment["TRACE"] != nil {
    var inB = 0, inR = 0
    for n in 5000..<5300 {
        var x = allocs(); arm(1); boundary(n); arm(0); inB += allocs() - x
        x = allocs(); arm(1); block(); arm(0); inR += allocs() - x
    }
    print("trace: boundary \(inB), render \(inR) allocations in 300 blocks")
    for s in allSlots {
        let x = allocs()
        let blk = StereoBlock(left: outL, right: outR, frames: frames)
        arm(1); s.processor.process(blk); arm(0)
        let d = allocs() - x
        if d > 0 { print("trace: \(s.processor.typeID) allocates \(d) in one process()") }
    }
}
let madeAllocs = allocs() - a0, madeLocks = locks() - l0
_ = baseAllocs; _ = baseLocks
print(String(format: "rt audit: %d effects on %d tracks + 6 sampler voices' tracks + 2 sends, %d blocks of %d frames (%.1f s of audio, rendered in %.1f s): %d allocations, %d waiting locks",
             effects.count, tracks.count, blocks, frames, Double(blocks * frames) / rate, seconds, madeAllocs, madeLocks))
check(madeAllocs == 0, "R RT AUDIT: no heap allocation on the audio thread (render, parameter changes, bypass, fader / pan / mute, stop / start)")
check(madeLocks == 0, "R RT AUDIT: no lock the audio thread waits on")
var peak: Float = 0
for i in 0..<frames { peak = max(peak, abs(outL[i]), abs(outR[i])) }
check(peak.isFinite, "the mix stays finite through every transition")

// R BYPASS CLICKS: bypass in and out never clicks. Each built-in effect gets a 220 Hz sine at
// -12 dBFS; the largest sample-to-sample step while bypass fades out and back in must stay
// within the larger of the steady wet and dry signals' own steps (plus 0.005, about -46 dBFS).
// The same effects switched hard (the fade skipped) show how many would click without it.
let sineStep: Float = 0.25 * 2 * .pi * 220 / Float(rate)
let bufL = UnsafeMutablePointer<Float>.allocate(capacity: 8192), bufR = UnsafeMutablePointer<Float>.allocate(capacity: 8192)
var phase = 0.0
func sineBlock() -> StereoBlock {
    for i in 0..<frames { let x = Float(0.25 * sin(phase)); bufL[i] = x; bufR[i] = x; phase += 2 * .pi * 220 / rate }
    return StereoBlock(left: bufL, right: bufR, frames: frames)
}
/// Largest step over `count` blocks, carrying the previous sample across blocks.
func maxStep(_ s: SlotNode, blocks count: Int, last: inout Float) -> Float {
    var m: Float = 0
    for _ in 0..<count {
        let b = sineBlock(); s.process(b)
        for i in 0..<frames { m = max(m, abs(b.left[i] - last)); last = b.left[i] }
    }
    return m
}
let perSecond = Int(rate) / frames
var clicky: [String] = [], worstMargin: Float = -1, worstName = ""
var hardClicks = 0
for d in effects {
    let s = slot(d)
    var last: Float = 0
    _ = maxStep(s, blocks: perSecond, last: &last)                        // settle
    let wet = maxStep(s, blocks: perSecond, last: &last)                  // steady, in circuit
    s.setBypassed(true)
    let out = maxStep(s, blocks: perSecond / 4, last: &last)              // fading out, then dry
    s.setBypassed(false)
    let back = maxStep(s, blocks: perSecond / 4, last: &last)             // fading back in
    let bound = max(wet, sineStep) + 0.005
    let worst = max(out, back)
    if !(worst <= bound) { clicky.append(String(format: "%@ (%.4f > %.4f)", d.displayName, worst, bound)) }
    if worst - bound > worstMargin || worstName.isEmpty { worstMargin = worst - bound; worstName = d.displayName }
    // The same effect switched hard: a step well past the bound is a click.
    let h = slot(d)
    var lh: Float = 0
    _ = maxStep(h, blocks: perSecond, last: &lh)
    let wetH = maxStep(h, blocks: perSecond / 2, last: &lh)
    h.setBypassed(true); h.inCircuit.snap()
    let hard = maxStep(h, blocks: 1, last: &lh)
    if hard > max(wetH, sineStep) + 0.05 { hardClicks += 1 }
}
print(String(format: "bypass clicks: %d effects faded, %d clicking (closest to the bound: %@, %.4f from it); switched hard, %d would click",
             effects.count, clicky.count, worstName, worstMargin, hardClicks))
check(hardClicks > 0, "R BYPASS CLICKS: the test can see a click (a hard switch clicks on \(hardClicks) effects)")
check(clicky.isEmpty, "R BYPASS CLICKS: no effect clicks when bypassed and brought back (\(clicky.prefix(8).joined(separator: ", ")))")
exit(failures == 0 ? 0 : 1)
