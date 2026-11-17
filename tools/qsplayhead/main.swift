// Quick Sampler playheads + waveform zoom (see check.sh).
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   " : "FAIL ", what); if !ok { failures += 1 } }

let n = 48_000
let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
for i in 0..<n { let v = Float(0.5 * sin(2 * Double.pi * 220 * Double(i) / 48_000)); l[i] = v; r[i] = v }
let sine = ClipBuffer(frames: n, left: l, right: r)

let e = QuickSamplerEngine()
e.prepare(sampleRate: 48_000, maximumFrames: 128, clock: HostClockBox())
var hp = QSPatch(); hp.mode = .oneShot
e.publish(QSParams(hp, frames: sine.frames), runtime: QSRuntime(buffer: sine, sliceFrames: []))
let bl = UnsafeMutablePointer<Float>.allocate(capacity: 128), br = UnsafeMutablePointer<Float>.allocate(capacity: 128)
func run(_ blocks: Int, _ notes: [UInt8] = []) {
    for k in 0..<blocks {
        var ev = k == 0 ? notes.map { AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: $0, b2: 100) } : []
        ev.append(AUv3Unit.MIDIEventBytes())
        ev.withUnsafeBufferPointer { e.render(StereoBlock(left: bl, right: br, frames: 128), midi: $0.baseAddress!, midiCount: ev.count - 1) }
    }
}
check(e.heads.read().isEmpty, "no playhead before a note")
run(10, [48])
let one = e.heads.read()
check(one.count == 1 && abs(one[0].fraction - 1280.0 / 48_000) < 0.001, "root key: playhead where the voice is (\(one.first?.fraction ?? -1))")
check(abs((one.first?.perSecond ?? 0) - 1) < 0.001, "root key: crosses a 1 s sample in 1 s (\(one.first?.perSecond ?? 0))")
run(1, [60])
let two = e.heads.read()
check(two.count == 2 && abs(two[0].perSecond - 2) < 0.01 && two[0].fraction < two[1].fraction, "two voices, newest first, octave up 2× speed")
check(abs(two[1].at(1, limit: 0.01) - (two[1].fraction + 0.01)) < 1e-6 && two[1].at(100, limit: 100) <= two[1].hi, "runs on for at most the limit, never past the end")
var many: [UInt8] = []; for k in 0..<12 { many.append(UInt8(54 + k)) }
run(1, many)
check(e.heads.read().count == QSPlayheads.slots, "at most \(QSPlayheads.slots) playheads")
run(400)
check(e.heads.read().isEmpty, "playheads stop at the sample's end")
var rp = hp; rp.reverse = true
e.publish(QSParams(rp, frames: sine.frames), runtime: QSRuntime(buffer: sine, sliceFrames: []))
run(10, [48])
let rev = e.heads.read()
check(rev.count == 1 && rev[0].perSecond < 0 && rev[0].fraction > 0.9, "reverse: the playhead runs backwards from the end")
e.allNotesOff()
check(e.heads.read().isEmpty, "all notes off clears the playheads")

// Trigger flash: every note-on is recorded with where it began, its stretch and velocity.
do {
    let q = QuickSamplerEngine()
    q.prepare(sampleRate: 48_000, maximumFrames: 128, clock: HostClockBox())
    var tp = QSPatch(); tp.mode = .oneShot; tp.start = 0.25; tp.end = 0.75
    q.publish(QSParams(tp, frames: sine.frames), runtime: QSRuntime(buffer: sine, sliceFrames: []))
    let qe = q
    func hit(_ notes: [UInt8], vel: UInt8 = 100) {
        var ev = notes.map { AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: $0, b2: vel) }
        ev.append(AUv3Unit.MIDIEventBytes())
        ev.withUnsafeBufferPointer { qe.render(StereoBlock(left: bl, right: br, frames: 128), midi: $0.baseAddress!, midiCount: ev.count - 1) }
    }
    check(q.triggers.recent(within: 1, now: QSPlayheads.now()).isEmpty, "R QS TRIGGER: no flash before a note")
    hit([48], vel: 127)
    let f1 = q.triggers.recent(within: 1, now: QSPlayheads.now())
    check(f1.count == 1 && abs(f1[0].start - 0.25) < 1e-3 && abs(f1[0].lo - 0.25) < 1e-3 && abs(f1[0].hi - 0.75) < 1e-3 && f1[0].velocity == 1,
          "R QS TRIGGER: a note flashes its start and its trimmed stretch")
    hit([48], vel: 40)
    let f2 = q.triggers.recent(within: 1, now: QSPlayheads.now())
    check(f2.count == 2 && f2[0].stamp >= f2[1].stamp && abs(f2[0].velocity - 40.0 / 127) < 1e-9, "R QS TRIGGER: the same key again flashes again, newest first")
    for _ in 0..<3 { hit([48, 52, 55, 60]) }
    check(q.triggers.recent(within: 1, now: QSPlayheads.now()).count == QSTriggers.slots && q.triggers.total == 14,
          "R QS TRIGGER: every note counts, the newest \(QSTriggers.slots) flash")
    q.allNotesOff()
    check(q.triggers.recent(within: 1, now: QSPlayheads.now()).count == QSTriggers.slots, "R QS TRIGGER: a flash outlives a voice that already stopped")
    check(q.triggers.recent(within: 0.35, now: QSPlayheads.now() + 1).isEmpty, "R QS TRIGGER: flashes are gone after their time")
    check(QSTriggers.flash(age: 0, seconds: 0.35, velocity: 1) == 1 && QSTriggers.flash(age: 0.35, seconds: 0.35, velocity: 1) == 0
          && QSTriggers.flash(age: 0, seconds: 0.35, velocity: 0) > 0.3 && QSTriggers.flash(age: 0.1, seconds: 0.35, velocity: 1) < 1,
          "R QS TRIGGER: the flash starts full, fades out, and soft notes still show")
    let t0 = Date()
    for _ in 0..<100_000 { _ = q.triggers.recent(within: 10, now: QSPlayheads.now()) }
    let tus = Date().timeIntervalSince(t0) / 100_000 * 1e6
    check(tus < 20, String(format: "reading the flashes costs %.2f µs a frame", tus))
}

let t0 = Date()
for _ in 0..<100_000 { _ = e.heads.read() }
let us = Date().timeIntervalSince(t0) / 100_000 * 1e6
check(us < 20, String(format: "reading the heads costs %.2f µs a frame", us))

var w = QSWaveWindow()
w.zoom(by: 4, around: 0.25, frames: n)
check(abs(w.span - 0.25) < 1e-9 && abs((w.lo + 0.25 * w.span) - 0.25) < 1e-9, "pinch keeps the point under the fingers")
w.zoom(by: 1e9, around: 0.5, frames: n)
check(abs(w.span * Double(n) - QSWaveWindow.fewestFrames) < 1e-6, "closest zoom shows single samples")
let segs = w.segments(width: 400, frames: n)
check(segs.count == 1 && WaveLayout.mode(framesPerPoint: segs[0].framesPerPoint, scale: 2) == .dots, "zoomed in: a dot on every sample")
w.pan(byViewFraction: 1e9)
check(abs(w.hi - 1) < 1e-9 && w.lo >= 0, "panning stops at the end")
w.zoom(by: 1e-9, around: 0.5, frames: n)
check(w == QSWaveWindow() && !w.isZoomed, "zoom all the way out shows the whole sample")
check(abs(Double(w.x(0.5, width: 200)) - 100) < 1e-9 && abs(w.fraction(50, width: 200) - 0.25) < 1e-9, "markers and touches map through the window")

check(QSWaveWindow.clampedGain(0.2) == 1 && QSWaveWindow.clampedGain(40) == 16 && QSWaveWindow.clampedGain(.nan) == 1, "waveform height zoom stays 1×…16×")

// CPU: an 8-note chord held for 4 s on a looping 1 s sample through the filter (256-frame blocks, best of three).
do {
    var best = Double.infinity
    let frames = 256
    let cl = UnsafeMutablePointer<Float>.allocate(capacity: frames), cr = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    for _ in 0..<3 {
        let q = QuickSamplerEngine()
        q.prepare(sampleRate: 48_000, maximumFrames: frames, clock: HostClockBox())
        var lp = QSPatch(); lp.mode = .classic; lp.loop = .forward; lp.loopCrossfade = 0.1; lp.filterOn = true; lp.filterEnvDepth = 0.3
        q.publish(QSParams(lp, frames: sine.frames), runtime: QSRuntime(buffer: sine, sliceFrames: []))
        let chord: [UInt8] = [48, 52, 55, 59, 60, 64, 67, 71]
        var spent: UInt64 = 0
        let blocks = 4 * 48_000 / frames
        for k in 0..<blocks {
            var ev = k == 0 ? chord.map { AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: $0, b2: 100) } : []
            ev.append(AUv3Unit.MIDIEventBytes())
            let t0 = DispatchTime.now().uptimeNanoseconds
            ev.withUnsafeBufferPointer { q.render(StereoBlock(left: cl, right: cr, frames: frames), midi: $0.baseAddress!, midiCount: ev.count - 1) }
            spent += DispatchTime.now().uptimeNanoseconds - t0
        }
        best = min(best, Double(spent) / 1e9 / 4 * 100)
    }
    check(best < 2, String(format: "CPU: Quick Sampler 8-note chord %.3f %% of one core (limit 2 %%)", best))
}

// A new sound: an un-edited One Shot on C3 whatever the sampler was set to (Slice stays Slice).
do {
    var p = QSPatch()
    p.mode = .classic; p.start = 0.3; p.end = 0.6; p.fadeIn = 0.2; p.fadeOut = 0.1; p.reverse = true; p.followTempo = true
    p.loop = .forward; p.loopStart = 0.4; p.loopCrossfade = 0.2; p.rootKey = 60
    p.takeSample(fileName: "hit.wav", name: "Hit")
    check(p.mode == .oneShot && p.start == 0 && p.end == 1 && p.fadeIn == 0 && p.fadeOut == 0 && !p.reverse && !p.followTempo
          && p.loop == .off && p.loopStart == 0 && p.loopEnd == 1 && p.loopCrossfade == 0 && p.rootKey == NoteName.sampleRoot,
          "R QS ONE SHOT: a sound loaded into a Quick Sampler lands as an un-edited One Shot on C3")
    var s = QSPatch(); s.mode = .slice
    s.takeSample(fileName: "loop.wav", name: "Loop")
    check(s.mode == .slice, "R QS ONE SHOT: a sound loaded in Slice mode stays in Slice mode")
    var r = QSPatch(); r.mode = .recorder
    r.takeSample(fileName: "take.wav", name: "Recording 1")
    check(r.mode == .oneShot, "R QS ONE SHOT: a recording lands as a One Shot")
    check(QSPatch().velocitySensitivity == 1 && QSAuto.velocitySensitivity.spec.defaultValue == 1,
          "R QS ONE SHOT: VELOCITY starts at 100 %")
    // MONO in One Shot (2026-11-17): a loaded sound, a sequencer lane and a switch to One Shot.
    check(p.voices == 1 && r.voices == 1 && s.voices == QSPatch().voices, "R QS MONO: a sound loaded as a One Shot plays MONO (Slice keeps its voices)")
    // (Step Sequencer lanes are made by QuickSamplerHost.patch, which is takeSample: checked in the app, R QS MONO.)
    var c = QSPatch(); c.voices = 12
    c.choose(.classic); let classicVoices = c.voices
    c.choose(.oneShot)
    check(classicVoices == 12 && c.voices == 1, "R QS MONO: switching to One Shot sets Voices to Mono, other modes keep theirs")
}

// LOOP X-FADE spans the longest crossfade the loop allows (half the loop, or the audio before it),
// so every per cent lengthens it; VELOCITY hands its share of the level back in a straight line.
do {
    let roomy = (0...100).map { QSParams.crossfadeFrames(share: Double($0) / 100, loopStart: 20_000, loopEnd: 30_000) }
    check(roomy[100] == 5_000 && roomy[10] == 500 && roomy[50] == 2_500 && zip(roomy, roomy.dropFirst()).allSatisfy { $0 < $1 },
          "R QS X-FADE: 100 % is half the loop, 10 % a tenth of it, every per cent longer (\(roomy[10]), \(roomy[100]))")
    let early = (0...100).map { QSParams.crossfadeFrames(share: Double($0) / 100, loopStart: 1_000, loopEnd: 30_000) }
    check(early[100] == 1_000 && early[10] == 100 && zip(early, early.dropFirst()).allSatisfy { $0 < $1 },
          "R QS X-FADE: a loop that starts early: 100 % is all the audio before it, no dead top (\(early[100]))")
    check(QSPatch.velocityLevel(0, sensitivity: 0.25) == 0.75 && QSPatch.velocityLevel(1, sensitivity: 0.25) == 1
          && abs(QSPatch.velocityLevel(0.5, sensitivity: 1) - 0.5) < 1e-12 && QSPatch.velocityLevel(0.3, sensitivity: 0) == 1,
          "R QS VELOCITY: 25 % plays a velocity-0 note at 75 %, full at 127, half way at 64 with 100 %")
}

print(failures == 0 ? "ALL OK" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
