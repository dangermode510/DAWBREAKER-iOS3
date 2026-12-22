import Foundation
// R TRACK ISOLATION: every track keeps its own buffers, DSP instances, parameters and MIDI. Built
// with the real mixer graph (as tools/dspsession builds it) and the native C++ core, and rendered
// deterministically; every comparison is bit for bit unless it says otherwise.
//   1. A gain plug-in on one track never touches another track.
//   2. A gain plug-in changes the mix by exactly its own track's change (linear sum, 1e-6).
//   3. Two tracks with the same plug-in type keep separate instances: sweeping one changes nothing
//      on the other.
//   4. Selecting a track (the live MIDI target) never changes the mix, whichever track it is.
//   5. A live note reaches only the selected track's instrument.
//   6. Note-on / note-off leaves no stuck note: the instrument falls silent after its release.
let rate = 48_000.0
let frames = 256
setbuf(stdout, nil)
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL:", msg) } else { print("ok  ", msg) } }

func buffer(_ n: Int, _ f: (Int) -> Float) -> ClipBuffer {
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    for i in 0..<n { l[i] = f(i); r[i] = f(i) * 0.8 }
    return ClipBuffer(frames: n, left: l, right: r)
}
var seed: UInt32 = 11
let noise = buffer(Int(rate) * 4) { _ in seed = seed &* 1_664_525 &+ 1_013_904_223; return Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.3 }
let sine = buffer(Int(rate) * 4) { 0.4 * sinf(2 * .pi * 220 * Float($0) / Float(rate)) }
let silence = buffer(Int(rate) * 4) { _ in 0 }
let tone = buffer(Int(rate) * 2) { 0.5 * sinf(2 * .pi * 261.6 * Float($0) / Float(rate)) }

let trim = EffectCatalog.loadable.first { $0.typeID == "danger.trim" }!
let heat = EffectCatalog.loadable.first { $0.displayName == "HEAT" }!

func node(_ kind: TrackKind) -> ChannelNode { let n = ChannelNode(id: UUID(), kind: kind, maximumFrames: AudioEngine.maximumFrames); n.configureSmoothing(sampleRate: rate); return n }
func slot(_ d: ProcessorDescriptor, _ values: [(ParameterID, Double)] = []) -> SlotNode {
    let p = d.make(); p.prepare(sampleRate: rate, maximumFrames: frames)
    for (id, v) in values { p.setParameter(id, value: v) }
    let s = SlotNode(instanceID: UUID(), processor: p, correlated: d.dryWetIsCorrelated, maximumFrames: AudioEngine.maximumFrames)
    s.configureSmoothing(sampleRate: rate); return s
}
func region(_ b: ClipBuffer) -> RegionPlay {
    RegionPlay(startFrames: 0, endFrames: Int64(rate * 600), offsetFrames: 0, looped: true, gain: 1, buffer: b, contentFrames: Int64(b.frames), startBeats: 0, offsetBeats: 0, lengthBeats: 0)
}
func sampler() -> QuickSamplerEngine {
    let q = QuickSamplerEngine()
    q.prepare(sampleRate: rate, maximumFrames: frames, clock: HostClockBox())
    var p = QSPatch(); p.mode = .classic; p.loop = .forward
    q.publish(QSParams(p, frames: tone.frames), runtime: QSRuntime(buffer: tone, sliceFrames: []))
    return q
}
func plan() -> MidiPlan {
    var ev: [MidiPlan.Event] = []
    var b = 0.0
    while b < 64 { ev.append(.init(beat: b, pitch: 48, velocity: 100)); ev.append(.init(beat: b + 0.5, pitch: 48, velocity: 0)); b += 1 }
    return MidiPlan(events: ev)
}
func entry(_ n: ChannelNode, slots: [SlotNode?] = [], inst: StockInstrument? = nil, plan p: MidiPlan? = nil, regions: [RegionPlay] = []) -> ChannelEntry {
    ChannelEntry(node: n, slots: slots, midiStages: [], instrument: nil, stockInstrument: inst, inputMonitor: false, automation: nil,
                 player: inst == nil ? nil : MidiTrackPlayer(), plan: p, preview: inst == nil ? nil : PreviewSynth(), regions: regions)
}

/// The test session: A (audio, its own plug-ins), B (audio, HEAT on a sine), C (MIDI, a sampler
/// playing a pattern) and D (MIDI, a sampler with no pattern: it plays only live notes).
struct IsoSetup {
    var aSource = noise, aSlots: [SlotNode?] = [], bSource = sine, bSlots: [SlotNode?]? = nil
    var cPlays = true, dMuted = false, onlyD = false, aMuted = false
}
final class IsoSession {
    let snap: GraphSnapshot
    let ids: [UUID]
    let slotsA: [SlotNode?]
    init(_ s: IsoSetup) {
        let a = entry(node(.audio), slots: s.aSlots, regions: [region(s.onlyD ? silence : s.aSource)])
        let b = entry(node(.audio), slots: s.bSlots ?? [slot(heat)], regions: [region(s.onlyD ? silence : s.bSource)])
        let c = entry(node(.midi), inst: sampler(), plan: (s.cPlays && !s.onlyD) ? plan() : nil)
        let d = entry(node(.midi), inst: sampler())
        d.node.mute = s.dMuted
        a.node.mute = s.aMuted
        let tracks = [a, b, c, d]
        ids = tracks.map { $0.node.id }
        slotsA = s.aSlots
        snap = GraphSnapshot(generation: 1, tracks: tracks, buses: [], master: entry(node(.master)), maximumFrames: AudioEngine.maximumFrames,
                             trackTargets: [-1, -1, -1, -1], renderOrder: [0, 1, 2, 3], stackMains: [false, false, false, false], renderAhead: nil)
    }
    /// `blocks` blocks; `target` is the selected track (live MIDI target); `notes` gives the live
    /// MIDI for a block; `each` runs before every block (control changes on the audio thread).
    func render(_ blocks: Int, target: UUID? = nil, notes: (Int) -> [AUv3Unit.MIDIEventBytes] = { _ in [] }, each: (Int) -> Void = { _ in }) -> [Float] {
        let outL = UnsafeMutablePointer<Float>.allocate(capacity: frames), outR = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        let inL = UnsafeMutablePointer<Float>.allocate(capacity: frames); inL.initialize(repeating: 0, count: frames)
        let midi = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 16); midi.initialize(repeating: AUv3Unit.MIDIEventBytes(), count: 16)
        defer { outL.deallocate(); outR.deallocate(); inL.deallocate(); midi.deallocate() }
        var monitor = SmoothedValue(0.9)
        var out: [Float] = []
        out.reserveCapacity(blocks * frames * 2)
        for n in 0..<blocks {
            each(n)
            let ev = notes(n)
            for (i, e) in ev.enumerated() { midi[i] = e }
            let pos = Int64(n * frames)
            var h = HostTiming(); h.tempo = 120; h.beat = Double(pos) / rate * 2; h.playing = true; h.sampleRate = rate; h.valid = true
            h.frame = pos; h.clock = pos; h.run = 1
            snap.render(frames: frames, playing: true, host: h, positionFrames: pos, monitorLevel: &monitor, midi: midi, midiCount: ev.count, midiTarget: target,
                        inputL: inL, inputR: inL, outL: outL, outR: outR, workers: Optional<RenderWorkers>.none, aheadOn: false)
            for i in 0..<frames { out.append(outL[i]); out.append(outR[i]) }
        }
        return out
    }
}
func same(_ a: [Float], _ b: [Float]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { $0.bitPattern == $1.bitPattern } }
func peak(_ a: ArraySlice<Float>) -> Float { a.reduce(0) { max($0, abs($1)) } }
let blocks = 750   // 4 s
let loud: [(ParameterID, Double)] = [("trim.input", 24), ("trim.output", 24)]

// 1. A gain plug-in on a silent track A: the mix is exactly the mix without it.
let withGain = IsoSession(IsoSetup(aSource: silence, aSlots: [slot(trim, loud)])).render(blocks)
let noGain = IsoSession(IsoSetup(aSource: silence)).render(blocks)
check(peak(noGain[...]) > 0.05, "the other tracks are playing (peak \(peak(noGain[...])))")
check(same(withGain, noGain), "R TRACK ISOLATION: +48 dB of gain on one track leaves every other track bit-identical")

// 2. With A playing, the gain changes the mix by exactly A's own change.
let mixLoud = IsoSession(IsoSetup(aSlots: [slot(trim, loud)])).render(blocks)
let mixFlat = IsoSession(IsoSetup(aSlots: [slot(trim)])).render(blocks)
let aLoud = IsoSession(IsoSetup(aSlots: [slot(trim, loud)], bSource: silence, cPlays: false)).render(blocks)
let aFlat = IsoSession(IsoSetup(aSlots: [slot(trim)], bSource: silence, cPlays: false)).render(blocks)
var worst: Float = 0, scale: Float = 0
for i in 0..<mixLoud.count { worst = max(worst, abs((mixLoud[i] - mixFlat[i]) - (aLoud[i] - aFlat[i]))); scale = max(scale, abs(aLoud[i])) }
check(scale > 0.1 && worst / scale < 1e-6, "R TRACK ISOLATION: the gain changes the mix by its own track's change only (worst \(worst / max(scale, 1e-9)) of full scale)")

// 3. Same plug-in type on A and B: sweeping A's HEAT changes nothing on B. A is muted (after
// its plug-ins, which still run), so once its mute fade has run (compared from 0.32 s on)
// the mix holds only the other tracks.
let heatA = slot(heat)
let swept = IsoSession(IsoSetup(aSlots: [heatA], aMuted: true))
let sweptOut = swept.render(blocks, each: { n in
    for p in heat.parameters.prefix(4) { heatA.processor.setParameter(p.id, value: p.minimum + (p.maximum - p.minimum) * Double(n % 10) / 9) }
})
let still = IsoSession(IsoSetup(aSlots: [slot(heat)], aMuted: true)).render(blocks)
let settled = 60 * frames * 2
check(same(Array(sweptOut[settled...]), Array(still[settled...])), "R TRACK ISOLATION: two \(heat.displayName) instances are independent (sweeping one leaves the other bit-identical)")

// 4. Selecting any track changes nothing in the mix.
let base = IsoSession(IsoSetup(aSlots: [slot(trim, loud)])).render(blocks)
var selection = true
for k in 0..<4 {
    let s = IsoSession(IsoSetup(aSlots: [slot(trim, loud)]))
    if !same(s.render(blocks, target: s.ids[k]), base) { selection = false; print("  selecting track \(k) changed the mix") }
}
check(selection, "R TRACK ISOLATION: selecting A, B, C or D leaves the mix bit-identical")

// 5. A live note on the selected track D sounds on D only.
let on = AUv3Unit.MIDIEventBytes(sampleOffset: 17, length: 3, b0: 0x90, b1: 60, b2: 110)
let off = AUv3Unit.MIDIEventBytes(sampleOffset: 5, length: 3, b0: 0x80, b1: 60, b2: 0)
let liveNotes: (Int) -> [AUv3Unit.MIDIEventBytes] = { n in n == 40 ? [on] : n == 200 ? [off] : [] }
let dMuted = IsoSession(IsoSetup(dMuted: true))
let noNote = IsoSession(IsoSetup(dMuted: true)).render(blocks)
check(same(dMuted.render(blocks, target: dMuted.ids[3], notes: liveNotes), noNote), "R TRACK ISOLATION: a live note for D reaches no other track (D muted = no note at all)")
let dHeard = IsoSession(IsoSetup())
check(!same(dHeard.render(blocks, target: dHeard.ids[3], notes: liveNotes), IsoSession(IsoSetup()).render(blocks)), "the test hears D's live note when D is not muted")
let aSel = IsoSession(IsoSetup())
check(same(aSel.render(blocks, target: aSel.ids[0], notes: liveNotes), IsoSession(IsoSetup()).render(blocks)), "R TRACK ISOLATION: a live note while audio track A is selected plays nothing")

// 6. No stuck note: D alone, note on then off, silent once the release has run (−100 dBFS).
let alone = IsoSession(IsoSetup(onlyD: true))
let dOut = alone.render(blocks * 2, target: alone.ids[3], notes: liveNotes)
let held = peak(dOut[(100 * frames * 2)..<(150 * frames * 2)])
let tail = peak(dOut[(dOut.count - 94 * frames * 2)...])
check(held > 0.01 && tail < 1e-5, "R TRACK ISOLATION: note-off ends the note (held \(held), last 0.5 s \(tail))")
let stuck = IsoSession(IsoSetup(onlyD: true))
let sOut = stuck.render(blocks * 2, target: stuck.ids[3], notes: { $0 == 40 ? [on] : [] })
check(peak(sOut[(sOut.count - 94 * frames * 2)...]) > 1e-3, "the test sees a note left held as still sounding")

print(failures == 0 ? "R TRACK ISOLATION: all pass" : "R TRACK ISOLATION: \(failures) failed")
exit(failures == 0 ? 0 : 1)
