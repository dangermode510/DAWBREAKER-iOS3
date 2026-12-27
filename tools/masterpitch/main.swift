import Foundation

var failures = 0, passed = 0
func check(_ yes: @autoclosure () -> Bool, _ label: String) {
    let result = yes()
    print("\(result ? "OK" : "FAIL")  \(label)")
    if result { passed += 1 } else { failures += 1 }
}

func source(_ n: Int, rate: Double, f: (Double) -> (Float, Float)) -> ClipBuffer {
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    for i in 0..<n { let s = f(Double(i) / rate); (l + i).initialize(to: s.0); (r + i).initialize(to: s.1) }
    return ClipBuffer(frames: n, left: l, right: r)
}

func hz(_ p: UnsafePointer<Float>, _ range: Range<Int>, rate: Double) -> Double {
    var first: Double? = nil, last = 0.0, crossings = 0
    for i in range.dropFirst() where p[i - 1] < 0 && p[i] >= 0 {
        let crossing = Double(i - 1) + Double(-p[i - 1] / max(p[i] - p[i - 1], 1e-12))
        if first == nil { first = crossing }
        last = crossing; crossings += 1
    }
    guard let first, last > first, crossings > 1 else { return 0 }
    return Double(crossings - 1) * rate / (last - first)
}
func closeHz(_ measured: Double, _ wanted: Double, cents: Double = 25) -> Bool {
    measured > 0 && abs(1200 * log2(measured / wanted)) <= cents
}
func rms(_ p: UnsafePointer<Float>, _ range: Range<Int>) -> Double {
    var e = 0.0
    for i in range { e += Double(p[i] * p[i]) }
    return sqrt(e / Double(max(range.count, 1)))
}
func band(_ p: UnsafePointer<Float>, _ range: Range<Int>, rate: Double, f: Double) -> Double {
    var re = 0.0, im = 0.0
    for i in range {
        let phase = 2 * Double.pi * f * Double(i) / rate
        let w = 0.5 - 0.5 * cos(2 * Double.pi * Double(i - range.lowerBound) / Double(range.count))
        re += Double(p[i]) * cos(phase) * w
        im += Double(p[i]) * sin(phase) * w
    }
    return sqrt(re * re + im * im) / Double(range.count)
}
let rate = 48_000.0
let sine = source(48_013, rate: rate) { t in
    let s = Float(0.6 * sin(2 * Double.pi * 220 * t)); return (s, Float(-0.8) * s)
}
let original = sine.left[111]
check(MasterPitchRender.render(source: sine, semitones: 0, sampleRate: rate) === sine, "zero preserves the exact immutable source")
check(MasterPitchRender.render(source: sine, semitones: 5, sampleRate: rate, cancelled: { true }) == nil, "cancelled render publishes nothing")
for (pitch, wanted) in [(-12, 110.0), (-7, 220 * pow(2, -7.0/12)), (5, 220 * pow(2, 5.0/12)), (12, 440.0)] {
    guard let shifted = MasterPitchRender.render(source: sine, semitones: pitch, sampleRate: rate) else {
        check(false, "pitch \(pitch) renders"); continue
    }
    check(shifted.frames == sine.frames, "pitch \(pitch) preserves odd frame count")
    let mid = 8_000..<40_000
    let measured = hz(UnsafePointer(shifted.left), mid, rate: rate)
    print("pitch \(pitch): \(measured) Hz, expected \(wanted)")
    check(closeHz(measured, wanted), "pitch \(pitch) reaches target in opposed stereo")
    check(rms(UnsafePointer(shifted.left), mid) > 0.15 && rms(UnsafePointer(shifted.right), mid) > 0.1, "pitch \(pitch) retains both sides")
    var error = 0.0
    for i in mid { error += abs(Double(shifted.right[i] + 0.8 * shifted.left[i])) }
    check(error / Double(mid.count) < 0.015, "pitch \(pitch) retains stereo polarity")
}
check(sine.left[111] == original, "render never edits source")
for otherRate in [44_100.0, 96_000.0] {
    let take = source(Int(otherRate / 2) + 3, rate: otherRate) { t in
        let s = Float(0.5 * sin(2 * Double.pi * 293.665 * t)); return (s, s)
    }
    if let print = MasterPitchRender.render(source: take, semitones: 7, sampleRate: otherRate) {
        check(print.frames == take.frames && closeHz(hz(UnsafePointer(print.left), Int(otherRate*0.1)..<Int(otherRate*0.4), rate: otherRate), 293.665 * pow(2, 7.0/12)), "rate \(Int(otherRate)): length and pitch")
    } else { check(false, "rate \(Int(otherRate)) render") }
}
let chord = source(48_000, rate: rate) { t in
    let s = Float(0.3 * sin(2 * Double.pi * 220 * t) + 0.3 * sin(2 * Double.pi * 337 * t))
    return (s, s)
}
if let printed = MasterPitchRender.render(source: chord, semitones: 7, sampleRate: rate) {
    let span = 8_000..<40_000, ratio = pow(2, 7.0/12)
    let x = UnsafePointer(printed.left)
    let firstComponent = band(x, span, rate: rate, f: 220*ratio)
    let secondComponent = band(x, span, rate: rate, f: 337*ratio)
    let chordMode = MasterPitchRender.pitchStretchMode(left: UnsafePointer(chord.left), right: UnsafePointer(chord.right),
                                                      frames: chord.frames, rate: rate, transients: [])
    print("Chord mode \(chordMode), target amplitudes \(firstComponent), \(secondComponent)")
    check(chordMode == .polyphonic, "nonharmonic chord rejects virtual fundamental")
    check(printed.frames == chord.frames && firstComponent > 0.018 && secondComponent > 0.018,
          "polyphonic signal retains both shifted frequency components")
} else { check(false, "polyphonic source renders") }

let long = source(MasterPitchRender.sectionFrames + 16_000, rate: rate) { t in
    let s = Float(0.5 * sin(2 * Double.pi * 247 * t)); return (s, s)
}
if let print = MasterPitchRender.render(source: long, semitones: 5, sampleRate: rate) {
    let seam = MasterPitchRender.sectionFrames - MasterPitchRender.overlapFrames
    let floor = stride(from: seam - 4000, to: min(print.frames - 960, seam + 16_000), by: 960)
        .map { rms(UnsafePointer(print.left), $0..<($0+960)) }.min() ?? 0
    print.frames == long.frames ? check(true, "long mapped file preserves duration") : check(false, "long mapped file duration")
    check(print.isFileBacked && floor > 0.075, "long section seam has no 20 ms dropout")
} else { check(false, "long mapped clip renders") }

// Real sampler voice: the pitched print replaces only the sample, not slice or Hot Cue
// addresses. Both slices retain their identity and the same frame positions.
let sample = source(96_000, rate: rate) { t in
    let f = t < 1 ? 220.0 : 330.0
    let s = Float(0.5 * sin(2 * Double.pi * f * t))
    return (s, s)
}
func sampleVoice(_ source: ClipBuffer, note: Int) -> [Float] {
    var patch = QSPatch()
    patch.mode = .slice; patch.slices = [0, 0.5]; patch.sliceStartKey = 24
    patch.voices = 1
    let params = QSParams(patch, frames: source.frames)
    let rt = QSRuntime(buffer: source, sliceFrames: [0, source.frames / 2])
    let e = QuickSamplerEngine()
    let clock = HostClockBox()
    e.prepare(sampleRate: rate, maximumFrames: 256, clock: clock)
    e.publish(params, runtime: rt); e.skipGlide()
    let l = UnsafeMutablePointer<Float>.allocate(capacity: 256), r = UnsafeMutablePointer<Float>.allocate(capacity: 256)
    defer { l.deallocate(); r.deallocate() }
    var events = [AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: UInt8(note), b2: 100)]
    var result: [Float] = []
    for block in 0..<120 {
        events.withUnsafeBufferPointer { e.render(StereoBlock(left: l, right: r, frames: 256), midi: $0.baseAddress!, midiCount: block == 0 ? 1 : 0) }
        result.append(contentsOf: UnsafeBufferPointer(start: l, count: 256))
    }
    return result
}
if let shifted = MasterPitchRender.render(source: sample, semitones: 7, sampleRate: rate) {
    for (note, root) in [(24,220.0),(25,330.0)] {
        let originalVoice = sampleVoice(sample, note: note), pitchedVoice = sampleVoice(shifted, note: note)
        let f0 = originalVoice.withUnsafeBufferPointer { hz($0.baseAddress!, 6000..<26000, rate: rate) }
        let f1 = pitchedVoice.withUnsafeBufferPointer { hz($0.baseAddress!, 6000..<26000, rate: rate) }
        check(closeHz(f0, root) && closeHz(f1, root * pow(2, 7.0/12), cents: 35), "sampler trigger \(note) still chooses its own slice, with shifted pitch")
    }
} else { check(false, "sampler source render") }

check(MasterPitchRules.drumSound("hard_kick_01.wav") && MasterPitchRules.drumSound("HH closed.wav"), "source drum classification")
check(!MasterPitchRules.drumSound("808 bass.wav") && !MasterPitchRules.drumSound("RnB beat.wav") && !MasterPitchRules.drumSound("Vocal A.wav"), "pitched bass and ambiguous names are not classified as drums")
check(MasterPitchRules.delta(master: 7, baked: 7, exempt: false) == 0 && MasterPitchRules.delta(master: -12, baked: 12, exempt: false) == -24, "printed freeze/bounce interval is not doubled")
check(MasterPitchRules.delta(master: 12, baked: nil, exempt: true) == 0, "explicit/known drums ignore master pitch")
check(MasterPitchRules.shiftedMask(1 << 11, by: 1) == 1 && MasterPitchRules.shiftedMask(1, by: -1) == 1 << 11, "song-key follower wraps pitch classes both directions")

// Actual bounded MIDI transform at the instrument boundary.
let midi = MasterPitchMIDI()
let scratch = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 4096 + MasterPitchMIDI.transitionCapacity)
func event(_ status: UInt8, _ note: UInt8, _ velocity: UInt8, at offset: Int32 = 0) -> AUv3Unit.MIDIEventBytes {
    var e = AUv3Unit.MIDIEventBytes()
    e.length = 3; e.b0 = status; e.b1 = note; e.b2 = velocity; e.sampleOffset = offset
    return e
}
func transform(_ input: [AUv3Unit.MIDIEventBytes], shift: Int) -> [(UInt8,UInt8,UInt8)] {
    let entries = input.isEmpty ? [event(0,0,0)] : input
    return entries.withUnsafeBufferPointer {
        let (out, count) = midi.events($0.baseAddress!, count: input.count, semitones: shift, frames: 256, output: scratch, capacity: 4096 + MasterPitchMIDI.transitionCapacity)
        return (0..<count).map { (out[$0].b0, out[$0].b1, out[$0].b2) }
    }
}
let on = transform([event(0x92,60,101),event(0xB2,1,80)], shift: 7)
check(on.count == 2 && on.contains { $0 == (0x92,67,101) } && on.contains { $0 == (0xB2,1,80) }, "actual channel/pitch shift, CC unchanged")
let change = transform([], shift: -2)
check(change.contains { $0 == (0x82,67,0) } && change.contains { $0 == (0x92,58,101) }, "held note retunes without stuck original note")
let off = transform([event(0x82,60,0)], shift: -2)
check(off.count == 1 && off[0].1 == 58, "release follows the retuned note")
_ = transform([event(0x91,61,99)], shift: 4)
let releasedAtChange = transform([event(0x81,61,0)], shift: 7)
check(!releasedAtChange.contains { $0.0 == 0x91 && $0.2 > 0 }, "frame-zero release at setting change never restarts note")
midi.reset()
let zero = transform([event(0x90,60,90),event(0xE0,0,64)], shift: 0)
check(zero.count == 2 && zero[0].1 == 60 && zero[1].0 == 0xE0, "zero sends unaltered MIDI")
let outside = transform([event(0x93,126,80)], shift: 12)
check(!outside.contains { $0.0 == 0x93 && $0.2 > 0 }, "out-of-range MIDI note is silent")
midi.reset()
_ = transform([event(0xB0,64,127),event(0x90,60,90),event(0x90,60,92)], shift: 0)
let duplicateChange = transform([], shift: 5)
check(duplicateChange.filter { $0.0 == 0x90 && $0.1 == 65 }.count == 1 && duplicateChange.contains { $0 == (0xB0,120,0) }, "overlap is cleared then rebuilt exactly once")
check(transform([event(0x80,60,0)], shift: 5).isEmpty, "first overlapping release preserves rebuilt held voice")
check(transform([event(0x80,60,0)], shift: 5).contains { $0 == (0x80,65,0) }, "final overlapping release follows pitch")
let sustainRetune = transform([], shift: -4)
check(sustainRetune.contains { $0 == (0xB0,64,127) } && sustainRetune.contains { $0 == (0x90,56,92) } && sustainRetune.contains { $0 == (0x80,56,0) }, "released pedal-held note rebuilt and released under sustain")
_ = transform([event(0xB0,64,0)], shift: -4)
check(!transform([], shift: 0).contains { $0.0 == 0x90 }, "pedal lift removes all sustain-only state")
midi.reset()
let dense = (0..<2048).map { event(0x90 | UInt8($0 / 128),UInt8($0 % 128),100) }
_ = transform(dense, shift: 0)
let start = Date()
for n in 1...50 {
    let shift = n.isMultiple(of: 2) ? -1 : 1
    let (_, count) = dense.withUnsafeBufferPointer { midi.events($0.baseAddress!, count: 0, semitones: shift, frames: 256, output: scratch, capacity: 4096 + MasterPitchMIDI.transitionCapacity) }
    check(count <= MasterPitchMIDI.transitionCapacity && !MIDIEventOrdering.needsOrdering(UnsafePointer(scratch), count: count), "dense transition bounded and already ordered")
}
let millis = Date().timeIntervalSince(start) * 1000 / 50
check(millis < 10, "dense transition mean below 10ms Linux sanity bound")
print("Dense 2048-key transition mean: \(millis) ms")
scratch.deallocate()

let cache = MasterPitchCache()
cache.beginApply()
check(cache.buffer(source: sine, semitones: 7, sampleRate: rate) == nil, "cache starts worker, no synchronous heavy render")
cache.endApply()
cache.beginApply()
check(cache.buffer(source: sine, semitones: 0, sampleRate: rate) === sine, "zero is original during pending render")
cache.endApply()
check(!cache.isRendering, "superseded pitch job cancelled")
cache.beginApply()
_ = cache.buffer(source: sine, semitones: 3, sampleRate: rate)
cache.endApply()
let until = Date().addingTimeInterval(45)
while cache.isRendering && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
cache.beginApply()
let a = cache.buffer(source: sine, semitones: 3, sampleRate: rate)
let b = cache.buffer(source: sine, semitones: 3, sampleRate: rate)
cache.endApply()
check(a != nil && a === b && a?.frames == sine.frames && !cache.hasFailure, "ready print cached by source and desired interval")
print("Master Pitch: \(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
