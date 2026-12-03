import Foundation
// R SCOPE FEED: real stereo through the real mixer graph into the stereo field the scopes draw.
// Built with the engine the way tools/dspsession builds it. An audio track plays a stereo clip
// whose two sides are different (a tone on the left, another tone on the right, unrelated), with
// STEREO SPREAD on the track and FINISHER on the master, each made the way the app makes it (the
// stock host around the real DSP, with its stereo-field ring), inside real slots. The faces'
// side is played by reading each ring as the scope does every display frame (copyNew), feeding
// the scope's own meters and level shape. Checked: pairs keep arriving for the whole run (not
// only at the start), they are the slot's real output with left and right apart, the scope reads
// them as wide (SIDE up, correlation near 0, the level shape off centre on both sides), a
// hard-left source lands on the left, and FINISHER's own CORRELATION and SIDES meters agree.
let rate = 48_000.0
let frames = 256
setbuf(stdout, nil)
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL:", msg) } else { print("ok  ", msg) } }

func clip(seconds: Double, _ make: (Int) -> (Float, Float)) -> ClipBuffer {
    let n = Int(rate * seconds)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    for i in 0..<n { let s = make(i); l[i] = s.0; r[i] = s.1 }
    return ClipBuffer(frames: n, left: l, right: r)
}
func tone(_ hz: Double, _ i: Int) -> Float { Float(sin(2 * .pi * hz * Double(i) / rate)) }
/// Left: 220 Hz, right: 330 Hz (a fifth apart, unrelated over a block): a wide stereo clip.
let wide = clip(seconds: 4) { i in (0.4 * tone(220, i), 0.4 * tone(331, i)) }
/// Left only.
let left = clip(seconds: 4) { i in (0.4 * tone(220, i), 0) }

func node(_ kind: TrackKind) -> ChannelNode { let n = ChannelNode(id: UUID(), kind: kind, maximumFrames: AudioEngine.maximumFrames); n.configureSmoothing(sampleRate: rate); return n }
/// A stock effect as KitInstance makes it: the host around the DSP, the stereo field on.
func kit(_ dsp: KitEffectDSP, _ index: KitIndex, _ name: String) -> (SlotNode, KitEffectProcessor) {
    let p = KitEffectProcessor(typeID: name, index: index, dsp: dsp, mailbox: KitMailbox(values: index.defaults), stereoField: true)
    p.prepare(sampleRate: rate, maximumFrames: frames)
    let s = SlotNode(instanceID: UUID(), processor: p, correlated: true, maximumFrames: AudioEngine.maximumFrames)
    s.configureSmoothing(sampleRate: rate)
    return (s, p)
}
func region(_ b: ClipBuffer) -> RegionPlay {
    RegionPlay(startFrames: 0, endFrames: Int64(rate * 600), offsetFrames: 0, looped: true, gain: 1, buffer: b,
               contentFrames: Int64(b.frames), startBeats: 0, offsetBeats: 0, lengthBeats: 0)
}
func entry(_ n: ChannelNode, slots: [SlotNode?], regions: [RegionPlay] = []) -> ChannelEntry {
    ChannelEntry(node: n, slots: slots, midiStages: [], instrument: nil, stockInstrument: nil, inputMonitor: false, automation: nil,
                 player: nil, plan: nil, preview: nil, regions: regions)
}

let spreadIndex = KitIndex(StereoImagerModule.descriptor.parameters.map { KitParam(spec: $0) })

/// One run: `source` on a track with STEREO SPREAD, FINISHER on the master.
struct Run {
    var pairs = 0, emptyFrames = 0, longestGap = 0
    var spread = StereoFieldMeters(), finisher = StereoFieldMeters()
    var shape = StereoFieldLevelShape()
    var ll = 0.0, rr = 0.0, lr = 0.0, outL = 0.0, outR = 0.0
    var finisherMeters = [Float](repeating: 0, count: KitMailbox.meterCount)
}
func play(_ source: ClipBuffer, seconds: Double, finisherValues: [String: Double] = [:]) -> Run {
    let (spreadSlot, spread) = kit(StudioFXBridge(source: StereoImagerModule.descriptor), spreadIndex, "STEREO SPREAD")
    var fv = Finisher.ix.defaults
    for (id, v) in finisherValues { fv[Finisher.ix[id]] = v }
    let fdsp = FinisherDSP()
    let fp = KitEffectProcessor(typeID: "FINISHER", index: Finisher.ix, dsp: fdsp, mailbox: KitMailbox(values: fv), stereoField: true)
    fp.prepare(sampleRate: rate, maximumFrames: frames)
    let finisherSlot = SlotNode(instanceID: UUID(), processor: fp, correlated: true, maximumFrames: AudioEngine.maximumFrames)
    finisherSlot.configureSmoothing(sampleRate: rate)
    let track = entry(node(.audio), slots: [spreadSlot], regions: [region(source)])
    let master = entry(node(.master), slots: [finisherSlot])
    let snap = GraphSnapshot(generation: 1, tracks: [track], buses: [], master: master, maximumFrames: AudioEngine.maximumFrames,
                             trackTargets: [-1], renderOrder: [0], stackMains: [false], renderAhead: nil)
    let outL = UnsafeMutablePointer<Float>.allocate(capacity: 8192), outR = UnsafeMutablePointer<Float>.allocate(capacity: 8192)
    let inL = UnsafeMutablePointer<Float>.allocate(capacity: 8192); inL.initialize(repeating: 0, count: 8192)
    let midi = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 4); midi.initialize(repeating: AUv3Unit.MIDIEventBytes(), count: 4)
    let copy = UnsafeMutablePointer<Float>.allocate(capacity: 2 * StereoFieldRing.capacity)
    var monitor = SmoothedValue(0.9)
    var pos: Int64 = 0
    var run = Run()
    // The faces open: each scope watches its ring and starts at its cursor.
    let rings = [spread.stereoField!, fp.stereoField!]
    var marks = [-1, -1]
    for (i, r) in rings.enumerated() { r.startWatching(); marks[i] = r.written }
    let blocks = Int(rate * seconds) / frames
    // A display frame every three blocks (about 62 Hz at 256 frames).
    var gap = 0
    for b in 0..<blocks {
        var h = HostTiming(); h.tempo = 120; h.beat = Double(pos) / rate * 2; h.playing = true; h.sampleRate = rate; h.valid = true
        h.frame = pos; h.clock = pos; h.run = 1
        snap.render(frames: frames, playing: true, host: h, positionFrames: pos, monitorLevel: &monitor, midi: midi, midiCount: 0,
                    midiTarget: Optional<UUID>.none, inputL: inL, inputR: inL, outL: outL, outR: outR,
                    workers: Optional<RenderWorkers>.none, aheadOn: false)
        pos += Int64(frames)
        if b > blocks / 2 { for i in 0..<frames { run.outL += Double(outL[i] * outL[i]); run.outR += Double(outR[i] * outR[i]) } }
        guard b % 3 == 2 else { continue }
        let dt = Float(3 * frames) / Float(rate)
        let n = rings[0].copyNew(since: &marks[0], into: copy, maxPairs: StereoFieldRing.capacity)
        run.pairs += n
        if n == 0 { gap += 1; run.longestGap = max(run.longestGap, gap) } else { gap = 0 }
        run.spread.take(copy, count: n, seconds: dt)
        run.shape.take(copy, count: n, seconds: dt)
        if b > blocks / 2 {
            for k in 0..<n {
                let l = Double(copy[2 * k]), r = Double(copy[2 * k + 1])
                run.ll += l * l; run.rr += r * r; run.lr += l * r
            }
        }
        let m = rings[1].copyNew(since: &marks[1], into: copy, maxPairs: StereoFieldRing.capacity)
        if m == 0 { run.emptyFrames += 1 }
        run.finisher.take(copy, count: m, seconds: dt)
    }
    for i in 0..<KitMailbox.meterCount { run.finisherMeters[i] = fp.mailbox.meters[i] }
    for r in rings { r.stopWatching() }
    return run
}

func corr(_ r: Run) -> Double { r.lr / max((r.ll * r.rr).squareRoot(), 1e-12) }
typealias FM = FinisherSuite.Meter

// MARK: A wide stereo clip.
let seconds = 6.0
let w = play(wide, seconds: seconds)
let expected = Int(rate * seconds) / frames / 3 * 3 * frames
check(w.pairs >= expected - 3 * frames, "STEREO SPREAD's scope receives every rendered pair (\(w.pairs) of about \(expected))")
check(w.longestGap == 0, "no display frame goes without new pairs while the song plays (longest gap \(w.longestGap))")
check(w.emptyFrames == 0, "FINISHER's scope receives pairs every display frame too (\(w.emptyFrames) empty)")
check(w.ll > 0 && w.rr > 0 && abs(corr(w)) < 0.2, String(format: "the pairs are the real stereo: both sides sound, unrelated (correlation %+.2f)", corr(w)))
print(String(format: "     STEREO SPREAD scope: L %.1f  R %.1f  MID %.1f  SIDE %.1f dB, correlation %+.2f",
             w.spread.level[0], w.spread.level[1], w.spread.level[2], w.spread.level[3], w.spread.correlation))
print(String(format: "     FINISHER scope:      L %.1f  R %.1f  MID %.1f  SIDE %.1f dB, correlation %+.2f",
             w.finisher.level[0], w.finisher.level[1], w.finisher.level[2], w.finisher.level[3], w.finisher.correlation))
check(w.spread.level[3] > -20 && w.spread.correlationValid && abs(w.spread.correlation) < 0.3, "STEREO SPREAD's scope reads it as wide (SIDE up, correlation near 0)")
check(w.finisher.level[3] > -20 && w.finisher.correlationValid && abs(w.finisher.correlation) < 0.3, "FINISHER's scope reads it as wide (SIDE up, correlation near 0)")
check(w.outL > 0 && w.outR > 0 && abs(w.outL - w.outR) / max(w.outL, w.outR) < 0.5, "the master output keeps both sides")
// The level shape: sound on both sides of centre, not only the middle.
let bins = StereoFieldLevelShape.bins, mid = bins / 2
let leftSide = w.shape.peak[0..<(mid - 4)].max() ?? 0, rightSide = w.shape.peak[(mid + 5)...].max() ?? 0
check(leftSide > 0.3 && rightSide > 0.3, String(format: "POLAR LEVEL spreads to both sides (left %.2f, right %.2f of full reach)", leftSide, rightSide))
let fc = w.finisherMeters[FM.correlation]
print(String(format: "     FINISHER CORRELATION meter %+.2f, SIDES %.1f / %.1f / %.1f / %.1f dB", fc,
             w.finisherMeters[FM.sideLevel], w.finisherMeters[FM.sideLevel + 1], w.finisherMeters[FM.sideLevel + 2], w.finisherMeters[FM.sideLevel + 3]))
check(abs(fc) < 0.3, "FINISHER's CORRELATION meter reads the stereo clip as unrelated, not mono")
check((0..<4).contains { w.finisherMeters[FM.sideLevel + $0] > -60 }, "FINISHER's SIDES meter shows the side signal with IMAGER at its defaults")

// MARK: Hard left.
let h = play(left, seconds: 3)
check(h.spread.level[0] > h.spread.level[1] + 40, "hard left: the L bar is up, R stays down")
let leftBins = h.shape.peak[0..<mid].reduce(0, +), rightBins = h.shape.peak[(mid + 1)...].reduce(0, +)
check(leftBins > 4 * max(rightBins, 1e-6), String(format: "hard left: POLAR LEVEL leans left (%.2f vs %.2f)", leftBins, rightBins))

// MARK: The plug-in made again while its face is open (a sample-rate change, its track's plug-ins
// unloaded and loaded): the engine hands the new instance the slot's ring, so the open scope
// keeps receiving sound. Without that the scope watched a ring nothing wrote any more.
do {
    let (_, first) = kit(StudioFXBridge(source: StereoImagerModule.descriptor), spreadIndex, "STEREO SPREAD")
    let ring = first.stereoField!
    ring.startWatching()
    var mark = ring.written
    let (slot2, second) = kit(StudioFXBridge(source: StereoImagerModule.descriptor), spreadIndex, "STEREO SPREAD")
    let own = second.stereoField!
    second.shareStereoField(ring)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    let copy = UnsafeMutablePointer<Float>.allocate(capacity: 2 * StereoFieldRing.capacity)
    var got = 0
    for b in 0..<40 {
        for i in 0..<frames { l[i] = 0.4 * tone(220, b * frames + i); r[i] = 0.4 * tone(331, b * frames + i) }
        slot2.process(StereoBlock(left: l, right: r, frames: frames))
        got += ring.copyNew(since: &mark, into: copy, maxPairs: StereoFieldRing.capacity)
    }
    check(second.stereoField === ring && own !== ring, "a remade instance writes the slot's ring, not a new one")
    check(got == 40 * frames, "the scope left open across the remake keeps receiving every pair (\(got) of \(40 * frames))")
    let plain = KitEffectProcessor(typeID: "X", index: spreadIndex, dsp: StudioFXBridge(source: StereoImagerModule.descriptor),
                                   mailbox: KitMailbox(values: spreadIndex.defaults))
    plain.shareStereoField(ring)
    check(plain.stereoField == nil, "an effect without a stereo field never takes one")
    ring.stopWatching()
}

print(failures == 0 ? "R SCOPE FEED: all checks passed" : "R SCOPE FEED: \(failures) failed")
exit(failures == 0 ? 0 : 1)
