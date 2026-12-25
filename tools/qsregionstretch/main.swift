import Foundation

let rate = 48_000.0
var failures = 0
func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    let pass = condition()
    print("\(pass ? "OK" : "FAIL")  \(label)")
    if !pass { failures += 1 }
}

func source(_ count: Int, _ f: (Int) -> (Float, Float)) -> ClipBuffer {
    let l = UnsafeMutablePointer<Float>.allocate(capacity: count)
    let r = UnsafeMutablePointer<Float>.allocate(capacity: count)
    for i in 0..<count { (l[i], r[i]) = f(i) }
    return ClipBuffer(frames: count, left: l, right: r)
}

let tone = source(96_000) { i in
    let f = i < 48_000 ? 220.0 : 330.0
    let s = Float(0.6 * sin(2 * Double.pi * f * Double(i) / rate))
    return (s, s * 0.5)
}

func patch(pitch: Double, speed: Double, mode: QSTimeMode, fine: Double = 0) -> QSPatch {
    var p = QSPatch()
    p.mode = .slice
    p.slices = [0, 0.5]
    p.sliceStartKey = 24
    var s = QSSlicePadSettings(start: 0)
    s.pitch = pitch; s.fine = fine; s.time.speed = speed; s.time.mode = mode
    p.slicePads = [s]
    return p
}

func runtime(_ p: QSPatch, buffer: ClipBuffer, ready: Bool = true,
             reverse: [Bool] = [], order: [Int] = []) -> QSRuntime {
    let params = QSParams(p, frames: buffer.frames)
    let slices = p.sliceStarts.map { Int(($0 * Double(buffer.frames)).rounded()) }
    let settings = p.sliceStarts.map { p.slicePad(at: $0) }
    let pads = QSHotCues.plays(p, frames: buffer.frames)
    let keys = QSRegionStretch.requests(patch: p, params: params, slices: slices, slicePads: settings,
                                       pads: pads, frames: buffer.frames)
    var prepared: [QSRegionStretchKey: ClipBuffer] = [:]
    if ready {
        for key in keys {
            if let b = QSRegionStretch.render(key, source: buffer, sampleRate: rate) { prepared[key] = b }
            else { check(false, "Render prepared slice") }
        }
    }
    return QSRuntime(buffer: buffer, sliceFrames: slices, sliceReversed: reverse, slicePads: settings,
                     sliceOrder: order, pads: pads, prepared: prepared)
}

func render(_ p: QSPatch, runtime rt: QSRuntime, note: Int, frames: Int, direct: Bool = false) -> (left: [Float], right: [Float], heads: [QSPlayheads.Head]) {
    let e = QuickSamplerEngine()
    e.prepare(sampleRate: rate, maximumFrames: 128, clock: HostClockBox())
    e.publish(QSParams(p, frames: rt.buffer!.frames), runtime: rt)
    e.skipGlide()
    if direct { e.direct(QSDirect.noteEvent(note, velocity: 100, on: true)) }
    let l = UnsafeMutablePointer<Float>.allocate(capacity: 128), r = UnsafeMutablePointer<Float>.allocate(capacity: 128)
    defer { l.deallocate(); r.deallocate() }
    var a = [Float](), b = [Float]()
    let events = [AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: UInt8(note), b2: 100)]
    var t = 0
    while t < frames {
        let n = min(128, frames - t)
        events.withUnsafeBufferPointer { e.render(StereoBlock(left: l, right: r, frames: n), midi: $0.baseAddress!, midiCount: (direct || t > 0) ? 0 : 1) }
        a.append(contentsOf: UnsafeBufferPointer(start: l, count: n))
        b.append(contentsOf: UnsafeBufferPointer(start: r, count: n))
        t += n
    }
    return (a, b, e.heads.read())
}

func rms(_ a: ArraySlice<Float>) -> Double {
    sqrt(a.reduce(0) { $0 + Double($1 * $1) } / Double(max(a.count, 1)))
}

func hz(_ a: ArraySlice<Float>) -> Double {
    var crossing = 0
    var prev: Float = a.first ?? 0
    for x in a { if prev <= 0 && x > 0 { crossing += 1 }; prev = x }
    return Double(crossing) * rate / Double(a.count)
}

// Share of energy in a single sinusoid: the former unaligned two-grain read causes beating
// and sidebands (the same slice sounds like two copies even though only one voice is playing).
func coherentEnergy(_ a: ArraySlice<Float>, at frequency: Double) -> Double {
    var c = 0.0, s = 0.0
    for (i, x) in a.enumerated() {
        let phi = 2 * Double.pi * frequency * Double(i) / rate
        c += Double(x) * cos(phi); s += Double(x) * sin(phi)
    }
    let n = Double(a.count)
    let peak = 2 * sqrt(c*c + s*s) / n
    return (peak * peak / 2) / max(1e-12, pow(rms(a), 2))
}

/// PSOLA places integer-sample pitch marks; allow sub-hertz rounding of the spectral peak,
/// not a second broad beating peak. A 440 Hz tone must concentrate energy within ±1 Hz.
func nearbyCoherence(_ a: ArraySlice<Float>, at frequency: Double) -> Double {
    (-10...10).map { coherentEnergy(a, at: frequency + Double($0) / 10) }.max() ?? 0
}

check(QSTimeMode.allCases.map(QSRegionStretch.algorithm) == StretchMode.allCases,
      "All five Arrangement modes select the actual corresponding algorithm")
check(QSTimeMode.allCases.map(\.title) == StretchMode.allCases.map(\.label), "Menu labels equal Arrangement")
let p = patch(pitch: 12, speed: 1, mode: .tonal)
let rt = runtime(p, buffer: tone)
check(rt.prepared.count == 1 && rt.prepared.values.first?.frames == 48_000, "Octave print has exact original slice length")
let quality = render(p, runtime: rt, note: 24, frames: 51_200)
let preview = render(p, runtime: runtime(p, buffer: tone, ready: false), note: 24, frames: 51_200)
let middle = 12_000..<36_000
let newCoherence = nearbyCoherence(quality.left[middle], at: 440)
let previewCoherence = coherentEnergy(preview.left[4000..<20_000], at: 440)
print(String(format: "octave-up pure-tone coherence: HQ %.4f, pending preview %.4f", newCoherence, previewCoherence))
check(abs(hz(quality.left[middle]) - 440) < 4, "Actual voice pitches up one octave")
check(newCoherence > 0.93, "HQ voice has one coherent tone rather than beating grain copies")
check(previewCoherence > 0.98 && rms(preview.left[26_000..<30_000]) < 0.0001,
      "Pending preview uses one clean linked stream, not the old doubled grains")
check(rms(quality.left[40_000..<47_000]) > 0.1 && rms(quality.left[49_000..<51_000]) < 0.0001,
      "Pitch-up preserves duration and stops at the original slice boundary")
check(abs(rms(quality.left[middle]) / rms(quality.right[middle]) - 2) < 0.05, "Left/right image preserved")

let fine = patch(pitch: -5, speed: 0.5, mode: .texture, fine: 25)
let fineRT = runtime(fine, buffer: tone)
check(fineRT.prepared.values.first?.frames == 96_000, "Half-speed polyphonic print doubles only duration")
let fineOut = render(fine, runtime: fineRT, note: 24, frames: 100_000, direct: true)
let f = 220 * pow(2, -4.75 / 12)
check(abs(hz(fineOut.left[20_000..<68_000]) - f) < 5, "Direct audition honors fine cents and polyphonic timing")
check(rms(fineOut.left[64_000..<84_000]) > 0.05 && rms(fineOut.left[98_000..<100_000]) < 0.0001,
      "Half-speed plays through the correct endpoint without spilling into the next slice")

var global = patch(pitch: 0, speed: 1, mode: .tonal)
global.coarse = 12
let globalRT = runtime(global, buffer: tone)
let globalOut = render(global, runtime: globalRT, note: 24, frames: 51_200)
check(globalRT.prepared.values.first?.frames == 48_000 && abs(hz(globalOut.left[middle]) - 440) < 4
      && nearbyCoherence(globalOut.left[middle], at: 440) > 0.93,
      "Static global tuning is printed too, leaving live modulation independent")

let tape = patch(pitch: 12, speed: 1, mode: .tape)
let tapeRT = runtime(tape, buffer: tone)
check(tapeRT.prepared.isEmpty, "Varispeed bypasses HQ print by design")
let tapeOut = render(tape, runtime: tapeRT, note: 24, frames: 30_000)
check(abs(hz(tapeOut.left[4000..<20_000]) - 440) < 5 && rms(tapeOut.left[25_000..<30_000]) < 0.0001,
      "Tape's octave-up plays twice as fast")

let neutral = patch(pitch: 0, speed: 1, mode: .auto)
let neutralRT = runtime(neutral, buffer: tone)
check(neutralRT.prepared.isEmpty, "Identity uses original buffer; no redundant print")
let neutralA = render(neutral, runtime: neutralRT, note: 24, frames: 51_200)
let neutralB = render(neutral, runtime: runtime(neutral, buffer: tone, ready: false), note: 24, frames: 51_200)
check(neutralA.left == neutralB.left && neutralA.right == neutralB.right, "Neutral note is bit-identical without print")

let reordered = render(p, runtime: runtime(p, buffer: tone, order: [1, 0]), note: 25, frames: 20_000)
check(abs(hz(reordered.left[4000..<16_000]) - 440) < 5, "Reordered key uses prepared audio belonging to the slice, not key index")
let reverse = render(p, runtime: runtime(p, buffer: tone, reverse: [true, false]), note: 24, frames: 12_000)
check(abs(hz(reverse.left[3000..<11_000]) - 440) < 8 && reverse.heads.count == 1
      && abs(reverse.heads[0].fraction - 0.375) < 0.003 && reverse.heads[0].perSecond < 0,
      "Reverse print plays backward; head maps to original waveform")

var cue = QSPatch()
cue.hotCuesOn = true; cue.hotCues[0] = 0; cue.hotCues[1] = 0.5
cue.cuePads[0].pitch = 12
cue.cuePads[0].time.mode = .tonal
let cueRT = runtime(cue, buffer: tone)
check(cueRT.prepared.values.first?.frames == 48_000, "Hot cue shares the region print path")
let cueOut = render(cue, runtime: cueRT, note: cue.cueStartKey, frames: 51_200, direct: true)
check(abs(hz(cueOut.left[12_000..<36_000]) - 440) < 4 && rms(cueOut.left[49_000..<51_000]) < 0.0001,
      "Direct Hot Cue sounds one octave up without duration drift")

// Slice mode performs the rhythmic algorithm on the source excerpt; compare output length
// and actual non-silent playback of a short drum-like hit.
let drums = source(48_000) { i in
    let t = Double(i) / rate
    let x = Float(sin(2 * Double.pi * 100 * t) * exp(-t * 9))
    return (x, x)
}
let rhythmic = patch(pitch: -12, speed: 2, mode: .drums)
let drt = runtime(rhythmic, buffer: drums)
check(drt.prepared.values.first?.frames == 12_000, "Slice (Rhythmic) renders exact half duration")
let dout = render(rhythmic, runtime: drt, note: 24, frames: 15_000)
check(rms(dout.left[2000..<7000]) > 0.02 && rms(dout.left[13_000..<15_000]) < 0.0001,
      "Rhythmic print plays a transient excerpt and stops independently of pitch")

// Publish an unrelated newly ready region while a prepared voice is sounding. Existing
// voices must keep their own buffer, then never index an invalidated print after its edit.
do {
    let e = QuickSamplerEngine()
    e.prepare(sampleRate: rate, maximumFrames: 128, clock: HostClockBox())
    let l = UnsafeMutablePointer<Float>.allocate(capacity: 128)
    let r = UnsafeMutablePointer<Float>.allocate(capacity: 128)
    defer { l.deallocate(); r.deallocate() }
    func block(_ noteOn: Bool = false) {
        let ev = [AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 24, b2: 100)]
        ev.withUnsafeBufferPointer { e.render(StereoBlock(left: l, right: r, frames: 128), midi: $0.baseAddress!, midiCount: noteOn ? 1 : 0) }
    }
    let params = QSParams(p, frames: tone.frames)
    e.publish(params, runtime: rt); block(true)
    let first = e.heads.read().first?.fraction ?? -1
    let next = QSRuntime(buffer: tone, sliceFrames: rt.sliceFrames, slicePads: rt.slicePads, prepared: rt.prepared)
    e.publish(params, runtime: next)
    check(e.retainedRuntimeIDs().contains(ObjectIdentifier(rt)) &&
          e.retainedRuntimeIDs().contains(ObjectIdentifier(next)), "Runtime ownership holds both old/current and pending owners")
    block()
    check(e.heads.read().first?.fraction ?? -1 > first && !e.retainedRuntimeIDs().contains(ObjectIdentifier(rt)),
          "Publishing a ready unrelated region keeps the sounding print and releases the old owner safely")
    let previousL = l[127], previousR = r[127]
    let change = patch(pitch: -5, speed: 0.75, mode: .texture)
    let changed = runtime(change, buffer: tone)
    e.publish(QSParams(change, frames: tone.frames), runtime: changed); block()
    check(e.heads.read().isEmpty, "An invalidated sounding print is never mistaken for new audio")
    check(abs(previousL) > 0.01 && abs(l[0] - previousL) < 1e-6 && abs(r[0] - previousR) < 1e-6
          && abs(l[127]) < abs(previousL) * 0.4, "Invalidated print declick starts at the previous stereo sample and fades")
    block()
    check((64..<128).allSatisfy { l[$0] == 0 && r[$0] == 0 }, "Four-millisecond declick ends silently, without reading the retired buffer")
    block(true)
    check(e.heads.read().count == 1, "Retrigger reads the new print once, without a second voice")
}

for m in QSTimeMode.allCases {
    let data = Data("\"\(m.rawValue)\"".utf8)
    check((try? JSONDecoder().decode(QSTimeMode.self, from: data)) == m, "Old serialized mode \(m.rawValue) still decodes")
}
let cancelled = rt.prepared.keys.first.flatMap { QSRegionStretch.render($0, source: tone, sampleRate: rate, cancelled: { true }) }
check(cancelled == nil, "Cancelled worker does not publish a print")

print(failures == 0 ? "QS REGION STRETCH: all checks passed" : "QS REGION STRETCH: \(failures) failed")
exit(failures == 0 ? 0 : 1)
