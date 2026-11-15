import Foundation

var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String) {
    if ok { passed += 1 } else { failed += 1; print("FAIL \(what)") }
}
let app = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "DAWBREAKER.swiftpm"

// A signal with detail at every scale, left and right different.
let n = 48_000 * 30 + 41
let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
var seed: UInt32 = 777
for i in 0..<n {
    seed = seed &* 1_664_525 &+ 1_013_904_223
    let noise = Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.02
    var s = Float(sin(Double(i) * 2 * .pi * 98 / 48000)) * 0.6 + Float(sin(Double(i) * 2 * .pi * 5000 / 48000)) * 0.1 + noise
    if i % 9_001 == 0 { s = 0.99 }
    if i % 9_001 == 1 { s = -0.98 }
    if (i / 48_000) % 7 == 6 { s = noise * 0.01 }
    l[i] = s
    r[i] = s * 0.6 - (i % 5 == 0 ? 0.04 : 0)
}

func brute(_ ch: Int, _ a: Int, _ b: Int) -> (Float, Float) {
    var lo = Float.greatestFiniteMagnitude, hi = -Float.greatestFiniteMagnitude
    for k in max(0, a)..<min(n, b) {
        if ch != 1 { lo = min(lo, l[k]); hi = max(hi, l[k]) }
        if ch != 0 { lo = min(lo, r[k]); hi = max(hi, r[k]) }
    }
    return (lo, hi)
}
let q: Float = 1.0 / WavePeaks.unit + 1e-6
let B = LiveTakeWave.baseBlock

// Fed the way the record loop feeds it: uneven chunks (a 30 Hz drain of an 8,192-frame reader).
let w = LiveTakeWave()
check(!w.active && w.span(channel: 0, from: 0, to: 100).isEmpty, "nothing drawn before a take begins")
w.begin(startFrame: 96_000, sampleRate: 48_000)
check(w.active && w.frames == 0, "a begun take is active and empty")
var at = 0, chunkSeed: UInt32 = 5
let tIn = Date()
while at < n {
    chunkSeed = chunkSeed &* 1_103_515_245 &+ 12_345
    let c = min(n - at, 1 + Int(chunkSeed % 3_000))
    w.append(l + at, r + at, count: c)
    at += c
}
let inSec = Date().timeIntervalSince(tIn)
check(w.frames == n, "every frame taken in (\(w.frames) of \(n))")
check(w.stereo, "left and right differ: stereo")

// Block-aligned ranges: exact (to the Int16 step).
var worst: Float = 0
for (a, b) in [(0, B), (B * 3, B * 40), (0, 1024), (1024 * 5, 1024 * 77), (16_384, 16_384 * 9), (0, n / B * B), (B * 7, n / B * B)] {
    for ch in [-1, 0, 1] {
        let s = w.span(channel: ch, from: a, to: b), t = brute(ch, a, b)
        worst = max(worst, abs(s.lo - t.0), abs(s.hi - t.1))
    }
}
check(worst <= q, "block-aligned spans exact to the Int16 step (worst \(worst))")

// Any range: never misses a peak (lo ≤ true lo, hi ≥ true hi), and never reaches past the
// 64-frame blocks the range touches.
var misses = 0, overreach = 0
var rs: UInt32 = 99
for _ in 0..<4_000 {
    rs = rs &* 1_664_525 &+ 1_013_904_223
    let a = Int(rs % UInt32(n))
    rs = rs &* 1_664_525 &+ 1_013_904_223
    let len = 1 + Int(rs % 200_000)
    let b = min(n, a + len)
    for ch in [-1, 0, 1] {
        let s = w.span(channel: ch, from: a, to: b), t = brute(ch, a, b)
        if s.lo > t.0 + q || s.hi < t.1 - q { misses += 1 }
        let wide = brute(ch, a / B * B, min(n, (b + B - 1) / B * B))
        if s.lo < wide.0 - q || s.hi > wide.1 + q { overreach += 1 }
    }
}
check(misses == 0, "no peak missed in 12,000 random spans (\(misses))")
check(overreach == 0, "no span reaches past the blocks it touches (\(overreach))")

// The block still filling shows at once.
let w2 = LiveTakeWave()
w2.begin(startFrame: 0, sampleRate: 48_000)
var one: [Float] = [0, 0.5, -0.25], zero: [Float] = [0, 0.5, -0.25]
w2.append(&one, &zero, count: 3)
let s3 = w2.span(channel: 0, from: 0, to: 3)
check(abs(s3.hi - 0.5) <= q && abs(s3.lo + 0.25) <= q && !w2.stereo, "a part-filled block is drawn, mono stays mono")
check(w2.span(channel: 0, from: 3, to: 100).isEmpty, "nothing past what came in")

// One chunk or many: the same peaks.
let w3 = LiveTakeWave()
w3.begin(startFrame: 0, sampleRate: 48_000)
w3.append(l, r, count: n)
var same = true
for (a, b) in [(0, n), (100, 5_000), (12_345, 900_001), (n - 70, n)] {
    for ch in [-1, 0, 1] where w3.span(channel: ch, from: a, to: b) != w.span(channel: ch, from: a, to: b) { same = false }
}
check(same, "chunk sizes don't change the peaks")

// Where it sits.
check(abs(w.startBeat(tempo: 120) - 4) < 1e-9, "start frame 96,000 at 48 kHz, 120 BPM = beat 4")
check(abs(w.lengthBeats(tempo: 120) - Double(n) / 48_000 * 2) < 1e-9, "length in beats follows the frames")
let memory = w.bytes
check(Double(memory) < Double(n) * 0.125 * 1.4, "memory ≈ 11 bytes per 64 frames (\(memory) bytes for \(n) frames)")

// A new take starts clean; ending lets the memory go.
let take = w.take
w.begin(startFrame: 0, sampleRate: 44_100)
check(w.frames == 0 && w.take == take &+ 1 && !w.stereo && w.span(channel: -1, from: 0, to: 1_000).isEmpty, "a new take starts empty")
w.end()
check(!w.active && w.bytes == 0, "ended: inactive, memory gone")

// Cost: taking the audio in (main thread), per second of audio.
let inPerSecond = inSec / (Double(n) / 48_000)
check(inPerSecond < 0.002, String(format: "taking in 1 s of stereo audio costs %.3f ms (under 2 ms = 0.2 %% of a core)", inPerSecond * 1000))

// Cost: a full redraw of a 30 s take across a 1,366-point lane at 2× (one column per device pixel, 2,732), two lanes (stereo), and the
// same zoomed in on the newest 2 s; at 30 redraws a second it must stay under 2 % of a core
// for the span reads (≤ 0.66 ms a redraw).
func redraw(_ wave: LiveTakeWave, from a0: Int, frames f: Int, cols: Int) -> Double {
    let t = Date()
    var sink: Float = 0
    for _ in 0..<20 {
        for ch in [0, 1] {
            for c in 0..<cols {
                let a = a0 + f * c / cols, b = max(a + 1, a0 + f * (c + 1) / cols)
                let s = wave.column(channel: ch, from: a, to: b)
                sink += s.hi - s.lo
            }
        }
    }
    if sink.isNaN { print(sink) }
    return Date().timeIntervalSince(t) / 20
}
let wDraw = LiveTakeWave()
wDraw.begin(startFrame: 0, sampleRate: 48_000)
wDraw.append(l, r, count: n)
let full = redraw(wDraw, from: 0, frames: n, cols: 2_732)
let near = redraw(wDraw, from: n - 96_000, frames: 96_000, cols: 2_732)
check(full * 30 < 0.02, String(format: "whole-take redraw %.3f ms (×30/s = %.2f %% of a core)", full * 1000, full * 30 * 100))
check(near * 30 < 0.02, String(format: "zoomed-in redraw %.3f ms (×30/s = %.2f %% of a core)", near * 1000, near * 30 * 100))
// A 10-minute take costs the same per redraw (coarse levels): never grows with the take.
let long = LiveTakeWave()
long.begin(startFrame: 0, sampleRate: 48_000)
for _ in 0..<20 { long.append(l, r, count: n) }
let longCost = redraw(long, from: 0, frames: long.frames, cols: 2_732)
print(String(format: "  cost: take-in %.3f ms per second of audio; redraw whole %.3f ms, zoomed %.3f ms, 10-min %.3f ms", inPerSecond * 1000, full * 1000, near * 1000, longCost * 1000))
check(longCost * 30 < 0.02, String(format: "10-minute take redraw %.3f ms (×30/s = %.2f %% of a core)", longCost * 1000, longCost * 30 * 100))

// Drawing columns: neighbours meet, every peak lands in some column (none fall between).
var colMiss = 0
for cols in [300, 2_732] {
    for ch in [0, 1] {
        var lo = Float.greatestFiniteMagnitude, hi = -Float.greatestFiniteMagnitude
        for c in 0..<cols {
            let a = n * c / cols, b = max(a + 1, n * (c + 1) / cols)
            let s = wDraw.column(channel: ch, from: a, to: b)
            lo = min(lo, s.lo); hi = max(hi, s.hi)
        }
        let t = brute(ch, 0, n)
        if abs(lo - t.0) > q || abs(hi - t.1) > q { colMiss += 1 }
    }
}
check(colMiss == 0, "columns across the take hold its true loudest and quietest points")

// Lanes per Input.
check(LiveTakeLanes.channels(input: .left, stereo: true, height: 100, splitHeight: 56) == [0], "Input 1 draws the left side")
check(LiveTakeLanes.channels(input: .right, stereo: true, height: 100, splitHeight: 56) == [1], "Input 2 draws the right side")
check(LiveTakeLanes.channels(input: .stereo, stereo: true, height: 100, splitHeight: 56) == [0, 1], "Input 1-2 stereo, tall: two lanes")
check(LiveTakeLanes.channels(input: .stereo, stereo: true, height: 40, splitHeight: 56) == [-1], "Input 1-2, short lane: one lane")
check(LiveTakeLanes.channels(input: .stereo, stereo: false, height: 100, splitHeight: 56) == [-1], "Input 1-2 mono source: one lane")

// MIDI.
check(LiveMidiTake.bandStart(punch: false, punchIn: 0, cycling: false, cycleStart: 0, takeStart: 9.5, beatsPerBar: 4) == 8, "MIDI clip starts on the take's bar")
check(LiveMidiTake.bandStart(punch: false, punchIn: 0, cycling: true, cycleStart: 16, takeStart: 9.5, beatsPerBar: 4) == 16, "Cycle: from the cycle start")
check(LiveMidiTake.bandStart(punch: true, punchIn: 22, cycling: true, cycleStart: 16, takeStart: 9.5, beatsPerBar: 4) == 20, "Label Punch: from punch in's bar")
check(LiveMidiTake.bandStart(punch: false, punchIn: 0, cycling: false, cycleStart: 0, takeStart: -3, beatsPerBar: 4) == 0, "never before the song start")
let held = LiveMidiTake.held([64: (5.0, 90), 60: (4.5, 100)])
check(held == [LiveHeldNote(pitch: 60, startBeat: 4.5, velocity: 100), LiveHeldNote(pitch: 64, startBeat: 5, velocity: 90)], "held keys, lowest first")
check(LiveMidiTake.pitchRange([]) == nil, "no notes: no rows")
let pr = LiveMidiTake.pitchRange([60, 64, 67])
check(pr?.lo == 60 && pr?.hi == 72, "rows at least an octave (60…72)")
let pr2 = LiveMidiTake.pitchRange([40, 80])
check(pr2?.lo == 40 && pr2?.hi == 81, "rows span lowest to highest + 1")
check(LiveMidiTake.heldEnd(start: 4, head: 6.25) == 6.25 && LiveMidiTake.heldEnd(start: 4, head: 1) == 4, "held note grows to the playhead, never backwards")

// Source rules.
func read(_ p: String) -> String { (try? String(contentsOfFile: app + "/" + p, encoding: .utf8)) ?? "" }
let engineFiles = (try? FileManager.default.contentsOfDirectory(atPath: app + "/Engine")) ?? []
let audioThreadTouches = engineFiles.filter { read("Engine/" + $0).contains("liveTake") || read("Engine/" + $0).contains("LiveTake") }
check(audioThreadTouches.isEmpty, "nothing in Engine/ (audio thread) touches the live take: \(audioThreadTouches)")
let record = read("Model/Session+Record.swift")
check(record.components(separatedBy: "liveTake.wave.append(l, r, count: n)").count - 1 == 2, "both drains feed the live peaks with the frames the file gets")
check(record.contains("liveTake.beginAudio(") && record.contains("liveTake.endAudio()"), "take start / end begin and end the drawing")
check(record.contains("self?.refreshLiveTake()"), "the record loop refreshes the live take")
let lane = read("UI/TracksLane.swift"), regionView = read("UI/TracksRegionView.swift")
check(lane.contains("LiveTakeLane(") && lane.contains(".allowsHitTesting(false)"), "Tracks area lanes draw the growing clip, touch-free")
check(regionView.contains("heldPitches:"), "the clip recorded into shares rows with the held keys")
check(read("Editors/RollNoteGrid.swift").contains("LiveRollNotes("), "piano roll draws held keys")
check(read("UI/MixerStripParts.swift").contains("LiveTakeTile(") && read("UI/ConsoleStrip.swift").contains("armedAudio:") && read("UI/AltMixer.swift").contains("armedAudio:"), "mixer clip tiles (both themes) show the take")
let views = read("UI/LiveTakeViews.swift")
check(!views.contains("TimelineView") && !views.contains(".shadow"), "no per-frame timelines or shadows")
check(views.contains("Watching(session.liveTake)"), "views watch only the live box")

print("livetake: \(passed) passed, \(failed) failed")
if failed > 0 { exit(1) }
