import Foundation
// tools/rackorder/check.sh: Route Effects Rack before Audio FX, with the real engine (built as
// tools/dspsession builds it). Proves the rack order flips the sound, and that the live swap
// dips (old order fades out, new order fades in) instead of jumping.
setbuf(stdout, nil)
let rate = 48_000.0, frames = 256
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL:", msg) } else { print("ok  ", msg) } }

/// Two tiny inserts whose order is easy to hear: ×2, and a hard clip at ±0.5.
final class Doubler: AudioProcessor {
    let typeID = "test.double"
    func prepare(sampleRate: Double, maximumFrames: Int) {}
    func reset() {}
    func setParameter(_ id: ParameterID, value: Double) {}
    var latencySamples: Int { 0 }
    func process(_ b: StereoBlock) { for i in 0..<b.frames { b.left[i] *= 2; b.right[i] *= 2 } }
    func publishTelemetry(into slot: inout ModuleTelemetry) {}
}
final class Clipper: AudioProcessor {
    let typeID = "test.clip"
    func prepare(sampleRate: Double, maximumFrames: Int) {}
    func reset() {}
    func setParameter(_ id: ParameterID, value: Double) {}
    var latencySamples: Int { 0 }
    func process(_ b: StereoBlock) { for i in 0..<b.frames { b.left[i] = max(-0.5, min(0.5, b.left[i])); b.right[i] = max(-0.5, min(0.5, b.right[i])) } }
    func publishTelemetry(into slot: inout ModuleTelemetry) {}
}

func slot(_ p: AudioProcessor) -> SlotNode {
    p.prepare(sampleRate: rate, maximumFrames: 4096)
    let s = SlotNode(instanceID: UUID(), processor: p, correlated: true, maximumFrames: 4096)
    s.configureSmoothing(sampleRate: rate)
    return s
}
func entry(_ n: ChannelNode, _ slots: [SlotNode?], flip: Int = 0, from: [SlotNode?] = []) -> ChannelEntry {
    var e = ChannelEntry(node: n, slots: slots, midiStages: [], instrument: nil, stockInstrument: nil, inputMonitor: false,
                         automation: nil, player: nil, plan: nil, preview: nil, regions: [])
    e.orderFlip = flip
    e.fadeFromSlots = from
    return e
}
let scratch = RenderScratch(maximumFrames: 4096)
/// Plays `blocks` blocks of a cosine (amplitude 0.4, 187.5 Hz: one period a block, so every block
/// starts on a peak, the worst place for a swap) through the node, continuing at `start`.
func play(_ n: ChannelNode, _ e: ChannelEntry, blocks: Int, start: Int, into out: inout [Float]) {
    for k in 0..<blocks {
        let l = n.left.pointer, r = n.right.pointer
        for i in 0..<frames {
            let v = Float(0.4 * cos(2 * Double.pi * 187.5 * Double(start + k * frames + i) / rate))
            l[i] = v; r[i] = v
        }
        n.renderRack(entry: e, frames: frames, scratch: scratch, strip: false)
        out.append(contentsOf: UnsafeBufferPointer(start: l, count: frames))
    }
}
func maxStep(_ x: ArraySlice<Float>) -> Float { zip(x.dropFirst(), x).map { abs($0 - $1) }.max() ?? 0 }
func node() -> ChannelNode { let n = ChannelNode(id: UUID(), kind: .audio, maximumFrames: 4096); n.configureSmoothing(sampleRate: rate); return n }

// 1. The order is the sound: Audio FX (×2) then Efx Rack (clip) vs the Efx Rack first.
let audioFX = slot(Doubler()), efx = slot(Clipper())
let afterOrder: [SlotNode?] = [audioFX, nil, efx]          // default: Audio FX, then the Efx Rack
let beforeOrder: [SlotNode?] = [efx, nil, audioFX]         // Route Effects Rack before Audio FX
var a: [Float] = [], b: [Float] = []
let n1 = node(), n2 = node()
play(n1, entry(n1, afterOrder), blocks: 20, start: 0, into: &a)
play(n2, entry(n2, beforeOrder), blocks: 20, start: 0, into: &b)
let peakA = a.map(abs).max() ?? 0, peakB = b.map(abs).max() ?? 0
check(abs(peakA - 0.5) < 1e-4, "default order: doubled then clipped, peaks at 0.5 (\(peakA))")
check(abs(peakB - 0.8) < 1e-3, "Efx Rack first: clipped (nothing over 0.5) then doubled, peaks at 0.8 (\(peakB))")

// 2. The live swap: 20 blocks in the default order, then the box is checked (a new snapshot with
//    the flip counted and the old order to fade out), 40 more blocks.
let steady = maxStep(b[...])
func swapRun(flip: Int, fadeFrom: [SlotNode?]) -> (out: [Float], swapAt: Int, node: ChannelNode) {
    let n = node()
    var out: [Float] = []
    play(n, entry(n, afterOrder), blocks: 20, start: 0, into: &out)
    let at = out.count
    play(n, entry(n, beforeOrder, flip: flip, from: fadeFrom), blocks: 40, start: at, into: &out)
    return (out, at, n)
}
let dipped = swapRun(flip: 1, fadeFrom: afterOrder)
let hard = swapRun(flip: 0, fadeFrom: [])                    // what a plain snapshot swap would do
let dipStep = maxStep(dipped.out[...]), hardStep = maxStep(hard.out[hard.swapAt - 1 ..< hard.swapAt + 1])
check(hardStep > 0.2, "without the dip the order swap jumps (\(hardStep) in one sample: a click)")
check(dipStep < steady * 1.3, "with the dip no sample moves more than the steady tone does (\(dipStep) vs \(steady))")
let fade = ChannelNode.reorderFadeSeconds * rate
let back = dipped.swapAt + Int(2 * fade) + 2 * frames
// After the dip the output is exactly the new order's.
var reference: [Float] = []
let n3 = node()
play(n3, entry(n3, beforeOrder), blocks: 60, start: 0, into: &reference)
check(Array(dipped.out[back...]) == Array(reference[back...]), "after \(Int(2 * fade)) samples + a block, the track plays exactly the new order")
check(dipped.node.reorderPhase == 0 && dipped.node.reorderGain == 1, "the dip ends at full level")
let low = dipped.out[dipped.swapAt..<back].map(abs).min() ?? 1
check(low == 0, "the swap happens at silence (the old order is fully out first)")

// 3. Unchecked again half-way through the fade-in: the dip turns round from where it is, no jump.
do {
    let n = node()
    var out: [Float] = []
    play(n, entry(n, afterOrder), blocks: 10, start: 0, into: &out)
    n.reorderFadeFrames = frames * 3                        // about 3 blocks out, then 3 in: block 5 is mid fade-in
    play(n, entry(n, beforeOrder, flip: 1, from: afterOrder), blocks: 5, start: out.count, into: &out)
    let mid = n.reorderGain
    play(n, entry(n, afterOrder, flip: 2, from: beforeOrder), blocks: 20, start: out.count, into: &out)
    check(mid > 0 && mid < 1, "second swap lands mid fade-in (gain \(mid))")
    check(maxStep(out[...]) < steady * 1.3, "checked and unchecked in quick succession: still no jump (\(maxStep(out[...])))")
    check(n.reorderPhase == 0 && n.reorderGain == 1, "and it settles back at full level")
}

// 4. A rebuild that arrives without the old order mid fade-out fades in from silence, no jump.
do {
    let n = node()
    var out: [Float] = []
    play(n, entry(n, afterOrder), blocks: 10, start: 0, into: &out)
    n.reorderFadeFrames = frames * 3                        // a long fade so the rebuild lands inside it
    play(n, entry(n, beforeOrder, flip: 1, from: afterOrder), blocks: 1, start: out.count, into: &out)
    play(n, entry(n, beforeOrder, flip: 1), blocks: 12, start: out.count, into: &out)
    check(n.reorderPhase == 0, "a rebuild mid-dip still finishes the dip")
}

// 5. A real pair of modules: the order changes the sound.
if EffectCatalog.all.count >= 2 {
    let d1 = EffectCatalog.all[0], d2 = EffectCatalog.all[1]
    func real(_ d: ProcessorDescriptor) -> SlotNode {
        let s = slot(d.make())
        for (k, v) in d.defaults { s.processor.setParameter(k, value: v) }
        return s
    }
    var x: [Float] = [], y: [Float] = []
    let p = node(), q = node()
    play(p, entry(p, [real(d1), real(d2)]), blocks: 40, start: 0, into: &x)
    play(q, entry(q, [real(d2), real(d1)]), blocks: 40, start: 0, into: &y)
    let diff = zip(x, y).map { abs($0 - $1) }.max() ?? 0
    print("     \(d1.displayName) → \(d2.displayName) vs reversed: largest difference \(diff)")
}

// 6. Cost: the order swap adds nothing once the dip is over (same work as the plain rack).
do {
    let n = node()
    let e = entry(n, beforeOrder)
    var sink: [Float] = []; sink.reserveCapacity(frames * 4000)
    let t0 = DispatchTime.now().uptimeNanoseconds
    play(n, e, blocks: 4000, start: 0, into: &sink)
    let secs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
    let audio = Double(4000 * frames) / rate
    print("     two inserts, renderRack(entry:): \(String(format: "%.3f", 100 * secs / audio)) % of one core (with the test's sine and copy)")
}

print(failures == 0 ? "rack order: all passed" : "rack order: \(failures) failed")
exit(failures == 0 ? 0 : 1)
