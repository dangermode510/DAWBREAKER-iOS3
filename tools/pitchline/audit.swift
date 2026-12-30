// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PITCHLINE audit: detection, snapping, latency, artefacts and every knob, measured
//
// Renders sung-style test voices (a glottal source through vowel formants, with jitter, breath,
// vibrato, scoops and glides), off-pitch sines, chords and low male lines through the real
// PitchLineDSP, then measures the result with an independent offline pitch reader (full-rate YIN
// with a 21 ms window, searched near the known sung pitch, so its own octave slips never count
// against PITCHLINE). Prints a table and fails on the limits at the bottom of `run()`.
// tools/pitchline/check.sh compiles it with the kit sources. PL_WAV=<dir> also writes renders.

let rate = 48_000.0
let block = 128
let chromatic = Double(MusicScale.all.firstIndex { $0.id == "chromatic" } ?? 12)
let majorIx = Double(MusicScale.all.firstIndex { $0.id == "major" } ?? 0)

// MARK: Rendering

func runEffect(_ dsp: PitchLineDSP, _ set: [String: Double], _ input: [Float], perDecision: ((PitchLineDSP) -> Void)? = nil, sampleRate: Double = rate) -> [Float] {
    let index = PitchLine.ix
    var values = index.defaults
    for (k, v) in set { values[index[k]] = v }
    let mailbox = KitMailbox(values: values)
    dsp.prepare(sampleRate: sampleRate, maximumFrames: block)
    var out = [Float](repeating: 0, count: input.count)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
    defer { l.deallocate(); r.deallocate() }
    var n = 0
    while n < input.count {
        let frames = min(block, input.count - n)
        for i in 0..<frames { l[i] = input[n + i]; r[i] = input[n + i] }
        let v = mailbox.pull { dsp.take($0) }
        dsp.process(StereoBlock(left: l, right: r, frames: frames), v)
        for i in 0..<frames { out[n + i] = 0.5 * (l[i] + r[i]) }
        n += frames
    }
    return out
}

/// The output moved back by the plug-in's reported delay (what delay compensation does).
func aligned(_ out: [Float], _ latency: Int) -> [Float] {
    Array(out[min(latency, out.count)...]) + [Float](repeating: 0, count: min(latency, out.count))
}

struct Voice {
    var formants: [(f: Double, bw: Double, gain: Double)]
    /// Narrow, peaky formants: one harmonic near F1 towers over the rest (the octave trap).
    var narrow = false
    var peaky: Voice { var v = self; v.narrow = true; return v }
    static let ah = Voice(formants: [(730, 90, 1), (1090, 110, 0.5), (2440, 160, 0.25), (3400, 250, 0.1)])
    static let ee = Voice(formants: [(270, 60, 1), (2290, 100, 0.35), (3010, 150, 0.25), (3700, 250, 0.1)])
    static let oo = Voice(formants: [(300, 70, 1), (870, 90, 0.4), (2240, 150, 0.1), (3300, 250, 0.05)])
    func envelope(_ f: Double) -> Double {
        var g = 0.0
        for fm in formants { let x = (f - fm.f) / (fm.bw / 2); g += fm.gain / (narrow ? 1 + x * x : (1 + x * x).squareRoot()) }
        return g + 0.02
    }
}

/// A sung voice: `midi(t)` the pitch, harmonics from a glottal source (−12 dB/octave) shaped by
/// the vowel, 0.4 % jitter, a little breath, and `amp(t)` for the phrasing.
func sing(_ seconds: Double, vowel: Voice = .ah, weakFundamental: Double = 1, breath: Float = 0.006, seed: UInt64 = 7,
          amp: (Double) -> Double = { _ in 1 }, midi: (Double) -> Double) -> [Float] {
    let n = Int(seconds * rate)
    var out = [Float](repeating: 0, count: n)
    var rng = seed
    func noise() -> Double { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return Double(Int64(bitPattern: rng >> 1) % 1_000_000) / 1_000_000 }
    var phase = 0.0, jit = 0.0
    // Harmonic amplitudes are re-read every 64 samples (the envelope moves with the pitch).
    var amps = [Double](repeating: 0, count: 200)
    var count = 0
    for i in 0..<n {
        let t = Double(i) / rate
        jit += (noise() * 2 - 1 - jit) * 0.002
        let f0 = 440 * pow(2, (midi(t) - 69) / 12) * (1 + 0.004 * jit)
        if i % 64 == 0 {
            count = min(199, Int(7_000 / f0))
            for k in 1...count {
                let src = 1 / pow(Double(k), 1.0) * (k == 1 ? weakFundamental : 1)
                amps[k] = src * Voice.envelope(vowel)(Double(k) * f0)
            }
        }
        phase += 2 * Double.pi * f0 / rate
        if phase > 2 * Double.pi * 1000 { phase -= 2 * Double.pi * 1000 }
        var s = 0.0
        for k in 1...count { s += amps[k] * sin(Double(k) * phase) }
        out[i] = Float(0.12 * s * amp(t)) + breath * Float(noise() * 2 - 1)
    }
    let peak = out.map(abs).max() ?? 1
    return out.map { $0 * 0.5 / max(peak, 1e-6) }
}

extension Voice { static func envelope(_ v: Voice) -> (Double) -> Double { v.envelope } }

// MARK: Measuring

/// Offline YIN at the full rate (21 ms window) on the frame centred at `c`, searched between
/// `lo` and `hi` Hz. Returns MIDI with cents, or nil (unvoiced).
func readPitch(_ x: [Float], _ c: Int, lo: Double, hi: Double, threshold: Float = 0.2) -> Double? {
    let w = 1024
    let minT = max(2, Int(rate / hi)), maxT = Int(rate / lo) + 2
    let s = c - w / 2
    guard s >= 0, s + w + maxT + 1 < x.count else { return nil }
    var d = [Float](repeating: 0, count: maxT + 2)
    var energy: Float = 0
    for j in 0..<w { energy += x[s + j] * x[s + j] }
    guard energy > 1e-4 else { return nil }
    x.withUnsafeBufferPointer { p in
        for tau in 1...(maxT + 1) {
            var acc: Float = 0
            for j in 0..<w { let e = p[s + j] - p[s + j + tau]; acc += e * e }
            d[tau] = acc
        }
    }
    var running: Float = 0
    var cmnd = [Float](repeating: 1, count: maxT + 2)
    for tau in 1...(maxT + 1) { running += d[tau]; cmnd[tau] = running > 0 ? d[tau] * Float(tau) / running : 1 }
    var best = -1
    var tau = minT
    while tau <= maxT {
        if cmnd[tau] < threshold {
            while tau + 1 <= maxT && cmnd[tau + 1] < cmnd[tau] { tau += 1 }
            best = tau; break
        }
        tau += 1
    }
    if best < 0 {
        var bv: Float = 0.5
        for t in minT...maxT where cmnd[t] < bv { bv = cmnd[t]; best = t }
        guard best > 0 else { return nil }
    }
    var lag = Double(best)
    let a = Double(d[best - 1]), b = Double(d[best]), cc = Double(d[best + 1])
    let den = a - 2 * b + cc
    if abs(den) > 1e-12 { lag += max(-0.5, min(0.5, 0.5 * (a - cc) / den)) }
    return 69 + 12 * log2(rate / lag / 440)
}

/// Precise frequency of a steady tone between two times, from interpolated rising zero crossings.
func toneHz(_ x: [Float], from a: Double, to b: Double) -> Double {
    var first = -1.0, last = -1.0, n = 0
    for i in Int(a * rate)..<min(x.count - 1, Int(b * rate)) where x[i] <= 0 && x[i + 1] > 0 {
        let t = Double(i) + Double(-x[i] / (x[i + 1] - x[i]))
        if first < 0 { first = t } else { n += 1 }
        last = t
    }
    return n > 0 ? Double(n) * rate / (last - first) : 0
}

func percentile(_ v: [Double], _ p: Double) -> Double {
    guard !v.isEmpty else { return .nan }
    let s = v.sorted()
    return s[min(s.count - 1, Int(Double(s.count - 1) * p))]
}

/// The spread of a pitch list round its mean, in cents (rms).
func rms(_ ps: [Double]) -> Double {
    guard !ps.isEmpty else { return 0 }
    let mean: Double = ps.reduce(0, +) / Double(ps.count)
    var sum = 0.0
    for p in ps { sum += (p - mean) * (p - mean) }
    return (sum / Double(ps.count)).squareRoot() * 100
}

func nearestNote(_ p: Double, mask: UInt16) -> Int { PitchLineCorrector.nearest(Float(p), mask: mask) }

let cMajor: UInt16 = MusicScale.named("major").mask(root: 0)

func f(_ x: Double, _ d: Int = 1) -> String { String(format: "%.\(d)f", x) }

// MARK: Test material

/// A melody in C major, every note sung off by up to 45 cents, scooped into (80 ms glides),
/// vibrato after 250 ms on the longer notes. Returns the sung pitch and each note's span and note.
struct Phrase {
    var notes: [(start: Double, end: Double, note: Int, off: Double)]
    var vibrato: Double
    func midi(_ t: Double) -> Double {
        guard let k = notes.lastIndex(where: { $0.start <= t }) else { return Double(notes[0].note) + notes[0].off }
        let n = notes[k]
        var p = Double(n.note) + n.off
        if k > 0 {
            let prev = notes[k - 1]
            let g = (t - n.start) / 0.08
            if g < 1 { let s = 0.5 - 0.5 * cos(Double.pi * g); p = (Double(prev.note) + prev.off) * (1 - s) + p * s }
        }
        let held = t - n.start
        if held > 0.25 && vibrato > 0 { p += vibrato / 100 * min(1, (held - 0.25) / 0.2) * sin(2 * Double.pi * 5.5 * held) }
        return p
    }
}

func phrase(_ notes: [Int], offs: [Double], length: Double = 0.42, vibrato: Double) -> Phrase {
    var list: [(Double, Double, Int, Double)] = []
    var t = 0.15
    for (i, n) in notes.enumerated() {
        let len = i % 3 == 2 ? length * 2 : length
        list.append((t, t + len, n, offs[i % offs.count])); t += len
    }
    return Phrase(notes: list.map { (start: $0.0, end: $0.1, note: $0.2, off: $0.3) }, vibrato: vibrato)
}

// MARK: Audit

struct Result { var name: String; var value: String }
var table: [Result] = []
var failures: [String] = []
func report(_ name: String, _ value: String) { table.append(Result(name: name, value: value)); print("  " + name.padding(toLength: 66, withPad: " ", startingAt: 0) + value) }
func require(_ ok: Bool, _ msg: String) { if !ok { failures.append(msg) } }

let wavDir = ProcessInfo.processInfo.environment["PL_WAV"]
func wav(_ name: String, _ x: [Float]) {
    guard let dir = wavDir else { return }
    var d = Data()
    func u32(_ v: UInt32) { var le = v.littleEndian; d.append(Data(bytes: &le, count: 4)) }
    func u16(_ v: UInt16) { var le = v.littleEndian; d.append(Data(bytes: &le, count: 2)) }
    d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + x.count * 2)); d.append("WAVEfmt ".data(using: .ascii)!)
    u32(16); u16(1); u16(1); u32(48_000); u32(96_000); u16(2); u16(16); d.append("data".data(using: .ascii)!); u32(UInt32(x.count * 2))
    for s in x { u16(UInt16(bitPattern: Int16(max(-1, min(1, s)) * 32_000))) }
    try? d.write(to: URL(fileURLWithPath: dir + "/" + name + ".wav"))
}

/// Detection: the tracker's readings against the sung pitch. Gross = over 50 cents out,
/// octave = over 600 cents out.
/// How far behind the voice the tracker's readings are: the delay (ms) that best lines its
/// readings up with the sung pitch.
func trackerDelay(_ x: [Float], voice: Int, truth: (Double) -> Double?) -> Double {
    var c = PitchLineCorrector()
    c.prepare(sampleRate: rate)
    c.setRange(low: PitchLine.voiceHz[voice].low, high: PitchLine.voiceHz[voice].high)
    var readings: [(t: Double, p: Double)] = []
    for i in 0..<x.count where c.push(x[i]) { if c.tracker.hz > 0 { readings.append((Double(i) / rate, 69 + 12 * log2(Double(c.tracker.hz) / 440))) } }
    var best = 0.0, bestErr = Double.greatestFiniteMagnitude
    for ms in stride(from: 0.0, through: 40, by: 0.5) {
        var e = 0.0, n = 0
        for r in readings { if let m = truth(r.t - ms / 1000), abs(m - r.p) < 0.5 { e += abs(m - r.p); n += 1 } }
        if n > readings.count / 2, e / Double(n) < bestErr { bestErr = e / Double(n); best = ms }
    }
    return best
}

func detection(_ name: String, _ x: [Float], voice: Int, truth: (Double) -> Double?, voicedSpans: Double) -> (median: Double, p95: Double, gross: Double, octave: Double, voiced: Double) {
    var c = PitchLineCorrector()
    c.prepare(sampleRate: rate)
    c.setRange(low: PitchLine.voiceHz[voice].low, high: PitchLine.voiceHz[voice].high)
    var errs: [Double] = [], gross = 0, octave = 0, voicedReadings = 0, truthVoiced = 0
    // Compared with the pitch sung as long ago as the tracker hears (its delay is measured and
    // reported on its own).
    let delay = trackerDelay(x, voice: voice, truth: truth) / 1000
    for i in 0..<x.count where c.push(x[i]) {
        let t = Double(i) / rate
        guard let m = truth(t - delay) else { continue }
        let sum = m, k = 1
        truthVoiced += 1
        guard c.sung > 0 else { continue }
        voicedReadings += 1
        let e = abs(Double(c.sung) - sum / Double(k)) * 100
        errs.append(e)
        if e > 50 { gross += 1 }
        if e > 600 { octave += 1 }
    }
    let n = Double(max(1, errs.count))
    return (percentile(errs, 0.5), percentile(errs, 0.95), 100 * Double(gross) / n, 100 * Double(octave) / n,
            100 * Double(voicedReadings) / Double(max(1, truthVoiced)))
}

/// Snapping: the corrected output's pitch on the steady part of every note (from 120 ms after the
/// note starts), against the scale note nearest what was sung. Returns the median and 95th
/// percentile distance in cents, the share of frames on the right note (within 15 cents), and the
/// median time from a note's start until the output stays within 15 cents of it.
func snapping(_ out: [Float], _ ph: Phrase, mask: UInt16, steadyFrom: Double = 0.12) -> (median: Double, p95: Double, onNote: Double, settle: Double, wrong: Double) {
    var dist: [Double] = [], on = 0, wrong = 0, total = 0, settles: [Double] = []
    for n in ph.notes {
        let target = nearestNote(Double(n.note) + n.off, mask: mask)
        let hz = 440 * pow(2, (Double(target) - 69) / 12)
        var settledAt = -1.0
        var t = n.start
        while t < n.end - 0.03 {
            if let p = readPitch(out, Int(t * rate), lo: hz / 1.6, hi: hz * 1.6) {
                let d = abs(p - Double(target)) * 100
                if d > 15 { settledAt = -1 } else if settledAt < 0 { settledAt = t - n.start }
                if t - n.start >= steadyFrom {
                    dist.append(d); total += 1
                    if d <= 15 { on += 1 }
                    if d > 50 { wrong += 1 }
                }
            }
            t += 0.005
        }
        if settledAt >= 0 { settles.append(settledAt * 1000) }
    }
    let tt = Double(max(1, total))
    return (percentile(dist, 0.5), percentile(dist, 0.95), 100 * Double(on) / tt, percentile(settles, 0.5), 100 * Double(wrong) / tt)
}

/// Harmonics-to-noise ratio (dB) of a steady stretch: the normalised autocorrelation at the
/// period found near `hz`.
func hnr(_ x: [Float], from a: Double, to b: Double, hz: Double) -> Double {
    let s = Int(a * rate), e = Int(b * rate)
    var best = 0.0
    let p0 = rate / hz
    for lag in Int(p0 * 0.97)...Int(p0 * 1.03) + 1 {
        var xy = 0.0, xx = 0.0, yy = 0.0
        for i in s..<(e - lag) { let u = Double(x[i]), v = Double(x[i + lag]); xy += u * v; xx += u * u; yy += v * v }
        best = max(best, xy / max(1e-12, (xx * yy).squareRoot()))
    }
    let r = min(best, 0.999_999)
    return 10 * log10(r / (1 - r))
}

func run() {
    let modes = [0, 1, 2]
    let modeNames = ["LIVE", "LOW LAT", "HQ"]

    print("PITCHLINE audit (48 kHz)")
    print("1. Detection: the tracker against the sung pitch")
    // Steady sung notes, no vibrato: accuracy.
    let steady = phrase([60, 62, 64, 65, 67, 69, 71, 72, 69, 65, 62, 60], offs: [0.3, -0.25, 0.4, -0.35, 0.1, -0.15, 0.2, -0.35, 0.35, -0.3, 0.05, -0.2], vibrato: 0)
    let steadyVoice = sing(steady.notes.last!.end + 0.2, vowel: .ah) { steady.midi($0) }
    func inNote(_ ph: Phrase) -> (Double) -> Double? { { t in ph.notes.contains { t >= $0.start && t < $0.end } ? ph.midi(t) : nil } }
    let det1 = detection("steady", steadyVoice, voice: 1, truth: inNote(steady), voicedSpans: 0)
    report("Sung vowel (C4–C5, ALTO/TENOR): median / 95th error", "\(f(det1.median)) / \(f(det1.p95)) cents")
    report("   gross (>50 c) / octave errors / voiced found", "\(f(det1.gross))% / \(f(det1.octave))% / \(f(det1.voiced))%")
    // Same melody with vibrato and an 'ee' vowel.
    let vib = phrase([60, 62, 64, 65, 67, 69, 71, 72], offs: [0.3, -0.25, 0.4, -0.35, 0.1, -0.15, 0.2, -0.35], length: 0.5, vibrato: 45)
    let vibVoice = sing(vib.notes.last!.end + 0.2, vowel: .ee, seed: 11) { vib.midi($0) }
    let det2 = detection("vibrato", vibVoice, voice: 1, truth: inNote(vib), voicedSpans: 0)
    report("Vibrato ±45 c, 'ee' vowel: median / 95th error", "\(f(det2.median)) / \(f(det2.p95)) cents")
    report("   gross / octave / voiced", "\(f(det2.gross))% / \(f(det2.octave))% / \(f(det2.voiced))%")
    for (v, name) in [(0, "SOPRANO"), (1, "ALTO/TENOR"), (2, "LOW MALE"), (3, "INSTRUMENT")] {
        report("Tracker reads the pitch of … ms ago (vibrato voice), \(name)", "\(f(trackerDelay(vibVoice, voice: v, truth: inNote(vib)))) ms")
    }
    // Low male: E2–A3, weak fundamental (the octave trap).
    let low = phrase([40, 43, 45, 47, 48, 52, 55, 57, 52, 45], offs: [0.3, -0.3, 0.2, -0.4, 0.15, -0.2, 0.35, -0.1, 0.25, -0.35], vibrato: 25)
    let lowVoice = sing(low.notes.last!.end + 0.2, vowel: .ah, weakFundamental: 0.15, seed: 3) { low.midi($0) }
    for (v, name) in [(2, "LOW MALE"), (3, "INSTRUMENT"), (1, "ALTO/TENOR")] {
        let d = detection("low", lowVoice, voice: v, truth: inNote(low), voicedSpans: 0)
        report("Low male E2–A3, weak fundamental, VOICE \(name): median / 95th", "\(f(d.median)) / \(f(d.p95)) cents")
        report("   gross / octave / voiced", "\(f(d.gross))% / \(f(d.octave))% / \(f(d.voiced))%")
        if v == 2 { require(d.octave < 1 && d.gross < 3 && d.voiced > 95, "low male on LOW MALE: octave \(d.octave)%, gross \(d.gross)%, voiced \(d.voiced)%") }
        if v == 3 { require(d.octave < 2 && d.gross < 5, "low male on INSTRUMENT: octave \(d.octave)%, gross \(d.gross)%") }
    }
    // Narrow formants: one harmonic near the first formant towers over the others.
    for (vowel, vname, ph, v, wf) in [(Voice.ah.peaky, "'ah'", low, 2, 0.15), (Voice.ee.peaky, "'ee'", vib, 1, 1.0), (Voice.oo.peaky, "'oo'", phrase([72, 74, 76, 77, 79, 81, 83, 84], offs: [0.3, -0.25, 0.4, -0.35, 0.1, -0.15, 0.2, -0.45], vibrato: 35), 0, 1.0)] {
        let x = sing(ph.notes.last!.end + 0.2, vowel: vowel, weakFundamental: wf, seed: 9) { ph.midi($0) }
        let d = detection("peaky", x, voice: v, truth: inNote(ph), voicedSpans: 0)
        report("Narrow-formant \(vname) (\(PitchLine.voices[v])): median / gross / octave", "\(f(d.median)) c / \(f(d.gross))% / \(f(d.octave))%")
        require(d.octave < 1 && d.gross < 4, "narrow-formant \(vname): gross \(d.gross)%, octave \(d.octave)%")
    }
    // Soprano range with 'oo' (a strong fundamental, weak upper harmonics).
    let high = phrase([72, 74, 76, 77, 79, 81, 83, 84], offs: [0.3, -0.25, 0.4, -0.35, 0.1, -0.15, 0.2, -0.45], vibrato: 35)
    let highVoice = sing(high.notes.last!.end + 0.2, vowel: .oo, seed: 5) { high.midi($0) }
    let det3 = detection("high", highVoice, voice: 0, truth: inNote(high), voicedSpans: 0)
    report("Soprano C5–C6, 'oo', SOPRANO: median / 95th", "\(f(det3.median)) / \(f(det3.p95)) cents")
    report("   gross / octave / voiced", "\(f(det3.gross))% / \(f(det3.octave))% / \(f(det3.voiced))%")
    require(det1.median < 3 && det1.gross < 2 && det1.voiced > 97, "steady vowel detection: median \(det1.median) c, gross \(det1.gross)%, voiced \(det1.voiced)%")
    require(det2.gross < 3 && det2.octave < 0.5 && det2.voiced > 97, "vibrato detection: gross \(det2.gross)%, voiced \(det2.voiced)%")
    require(det3.gross < 3 && det3.octave < 0.5 && det3.voiced > 97, "soprano detection: gross \(det3.gross)%, voiced \(det3.voiced)%")
    // A note change heard: time until the tracker reads the new note (within 20 cents).
    for (v, name) in [(1, "ALTO/TENOR"), (2, "LOW MALE"), (3, "INSTRUMENT")] {
        var c = PitchLineCorrector()
        c.prepare(sampleRate: rate)
        c.setRange(low: PitchLine.voiceHz[v].low, high: PitchLine.voiceHz[v].high)
        let a = v == 1 ? 57 : 45, b = a + 5
        let jump = sing(1, vowel: .ah, weakFundamental: v == 1 ? 1 : 0.3) { $0 < 0.5 ? Double(a) : Double(b) }
        var heard = -1.0
        for i in 0..<jump.count where c.push(jump[i]) {
            if i > Int(0.5 * rate), heard < 0, c.sung > 0, abs(Double(c.sung) - Double(b)) < 0.2 { heard = (Double(i) / rate - 0.5) * 1000 }
        }
        report("Hears a new note (\(name), a fourth up)", "\(f(heard)) ms")
        require(heard >= 0 && heard < (v == 1 ? 20 : 32), "\(name) hears a new note in \(heard) ms")
    }

    print("2a. Fast acquisition and independently measured wet output")
    // A cold plug-in must start correcting a strongly periodic low/mid vocal without waiting
    // for the full 53 ms ring; at 44.1 k the controller must use the same hop as the detector.
    for sr in [44_100.0, 48_000.0, 96_000.0] {
        var c = PitchLineCorrector()
        c.prepare(sampleRate: sr); c.setRange(low: 90, high: 800); c.setSpeed(milliseconds: 0)
        var landed = -1
        for i in 0..<Int(sr * 0.12) {
            let x = Float(0.35 * sin(2 * Double.pi * 215 * Double(i) / sr))
            if c.push(x), c.target == 57 && abs(c.correction) > 0.25 && landed < 0 { landed = i }
        }
        let ms = 1000 * Double(landed) / sr
        report("Cold 215 Hz vocal, \(Int(sr)) Hz: first correction", "\(f(ms)) ms")
        require(landed >= 0 && ms < 45 && c.hopSize == c.tracker.inputHopSize,
                "fast pitch acquisition / hop sync at \(sr): \(ms) ms")
    }
    // A compressed note step is less than the normal 0.6-semitone centre reset;
    // hard tune should still lock it promptly, without confusing vibrato for a new note.
    do {
        var c = PitchLineCorrector()
        c.prepare(sampleRate: rate); c.setRange(low: 90, high: 800); c.setSpeed(milliseconds: 0)
        var phase = 0.0, landed = -1
        let start = Int(rate * 0.4)
        for i in 0..<Int(rate * 0.65) {
            let note = i < start ? 69.40 : 69.95
            phase += 2 * Double.pi * 440 * pow(2, (note - 69) / 12) / rate
            if c.push(Float(0.35 * sin(phase))), i >= start, c.target == 70, landed < 0 { landed = i }
        }
        let ms = 1000 * Double(landed - start) / rate
        report("Hard tune, compressed semitone transition", "\(f(ms)) ms")
        require(landed >= start && ms < 80, "hard tune held previous note for \(ms) ms")
    }
    do {
        let sample = (0..<Int(rate * 0.8)).map { Float(0.35 * sin(2 * Double.pi * 215 * Double($0) / rate)) }
        let d = PitchLineDSP()
        let processed = runEffect(d, ["pitchline.scale": chromatic, "pitchline.songkey": 0, "pitchline.range": 1,
                                      "pitchline.speed": 0, "pitchline.amount": 100, "pitchline.mix": 100], sample)
        let meters = UnsafeMutablePointer<Float>.allocate(capacity: KitMailbox.meterCount)
        meters.initialize(repeating: 0, count: KitMailbox.meterCount)
        defer { meters.deallocate() }
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        // First feed the final corrected signal, then an entirely dry signal (simulating a
        // rack mix/bypass). The output meter must follow the actual waveform in both cases.
        func measure(_ x: [Float]) -> Float {
            var i = 0
            while i < x.count {
                let n = min(block, x.count - i)
                for j in 0..<n { l[j] = x[i+j]; r[j] = x[i+j] }
                d.observeOutput(StereoBlock(left: l, right: r, frames: n), meters: meters)
                i += n
            }
            return meters[PitchLine.Meter.outputPitch]
        }
        let wetPitch = measure(processed), dryPitch = measure(sample)
        report("Actual output meter: wet vs dry A3", "\(f(Double(wetPitch), 3)) / \(f(Double(dryPitch), 3)) MIDI")
        require(abs(wetPitch - 57) < 0.1 && abs(dryPitch - 57.0) > 0.25,
                "output meter must read audio, not the target: wet \(wetPitch), dry \(dryPitch)")
        require(abs(toneHz(processed, from: 0.4, to: 0.78) - 220) < 1,
                "hard tune final waveform did not reach 220 Hz")
    }

    print("2. Snapping: the corrected voice against the scale (C major), SPEED 0 / 20 ms")
    for mode in modes {
        for speed in [0.0, 20.0] {
            let set: [String: Double] = ["pitchline.scale": majorIx, "pitchline.root": 0, "pitchline.songkey": 0, "pitchline.range": 1,
                                         "pitchline.speed": speed, "pitchline.mode": Double(mode)]
            let dsp = PitchLineDSP.inMode(mode)
            let out = aligned(runEffect(dsp, set, steadyVoice), dsp.latencySamples)
            let s = snapping(out, steady, mask: cMajor)
            report("\(modeNames[mode]) SPEED \(Int(speed)): median / 95th from the note", "\(f(s.median)) / \(f(s.p95)) cents, \(f(s.onNote))% on note")
            report("   settles on the note in / wrong-note frames", "\(f(s.settle)) ms / \(f(s.wrong))%")
            if speed == 0 { require(s.median < 4 && s.onNote > 95 && s.wrong < 1, "\(modeNames[mode]) hard tune: median \(s.median), on note \(s.onNote)%") }
            if mode == 0 && speed == 0 { wav("steady-in", steadyVoice); wav("steady-live-hard", out) }
            if mode == 2 && speed == 20 { wav("steady-hq-20ms", out) }
        }
    }
    // RETUNE SPEED: how much of the distance to the note is taken out at each speed (over each
    // note from 100 ms in), and how soon the note lands. SPEED sets how fast the note lands, never
    // whether it does.
    var speedLine = "", landLine = ""
    var speedPull: [Double] = []
    for speed in [0.0, 5, 10, 20, 50, 100, 200, 400] {
        let set: [String: Double] = ["pitchline.scale": majorIx, "pitchline.root": 0, "pitchline.songkey": 0, "pitchline.range": 1,
                                     "pitchline.speed": speed]
        let dsp = PitchLineDSP.inMode(0)
        let out = aligned(runEffect(dsp, set, steadyVoice), dsp.latencySamples)
        var before = 0.0, after = 0.0, frames = 0.0
        for n in steady.notes {
            let target = Double(nearestNote(Double(n.note) + n.off, mask: cMajor))
            let hz = 440 * pow(2, (target - 69) / 12)
            var t = n.start + 0.1
            while t < n.end - 0.03 {
                if let a = readPitch(steadyVoice, Int(t * rate), lo: hz / 1.6, hi: hz * 1.6),
                   let b = readPitch(out, Int(t * rate), lo: hz / 1.6, hi: hz * 1.6) {
                    before += abs(a - target); after += abs(b - target); frames += 1
                }
                t += 0.005
            }
        }
        let pulled = 100 * (1 - after / max(before, 1e-9))
        speedPull.append(pulled)
        let s = snapping(out, steady, mask: cMajor, steadyFrom: 0.1)
        speedLine += "\(Int(speed)): \(f(pulled, 0))% (\(f(100 * before / max(frames, 1), 0))→\(f(100 * after / max(frames, 1), 1)) c)  "
        landLine += "\(Int(speed)): \(f(s.settle, 0))  "
        if speed == 50 { wav("steady-live-speed50", out) }
        if speed == 200 { wav("steady-live-speed200", out) }
    }
    report("RETUNE SPEED (ms): share of the distance to the note taken out", speedLine)
    report("RETUNE SPEED (ms): lands within 15 c of the note after (ms)", landLine)
    require(speedPull[0] > 95 && speedPull[3] > 92 && speedPull[4] > 88 && speedPull[5] > 80 && speedPull[6] > 65 && speedPull[7] > 45,
            "RETUNE SPEED dies off: \(speedPull.map { f($0, 0) })")
    // Vibrato voice, hard tune: should come out flat on the notes.
    for mode in modes {
        let set: [String: Double] = ["pitchline.scale": majorIx, "pitchline.root": 0, "pitchline.songkey": 0, "pitchline.range": 1,
                                     "pitchline.speed": 0, "pitchline.mode": Double(mode)]
        let dsp = PitchLineDSP.inMode(mode)
        let out = aligned(runEffect(dsp, set, vibVoice), dsp.latencySamples)
        let s = snapping(out, vib, mask: cMajor)
        report("Vibrato voice, \(modeNames[mode]) hard: median / 95th", "\(f(s.median)) / \(f(s.p95)) cents, \(f(s.onNote))% on note, wrong \(f(s.wrong))%")
        // (A note sung 35 cents flat straight after one 20 cents sharp, only 45 cents of
        // movement inside a vibrato, can be recognised late: the few wrong-note frames.)
        require(s.median < 4 && s.wrong < 3 && s.onNote > 95, "\(modeNames[mode]) vibrato hard tune: median \(s.median), wrong \(s.wrong)%")
        if mode == 0 { wav("vibrato-in", vibVoice); wav("vibrato-live-hard", out) }
    }
    // Low male through LOW MALE.
    for mode in modes {
        let set: [String: Double] = ["pitchline.scale": majorIx, "pitchline.root": 0, "pitchline.songkey": 0, "pitchline.range": 2,
                                     "pitchline.speed": 0, "pitchline.mode": Double(mode)]
        let dsp = PitchLineDSP.inMode(mode)
        let out = aligned(runEffect(dsp, set, lowVoice), dsp.latencySamples)
        let s = snapping(out, low, mask: cMajor)
        report("Low male, \(modeNames[mode]) hard: median / 95th", "\(f(s.median)) / \(f(s.p95)) cents, \(f(s.onNote))% on note, wrong \(f(s.wrong))%")
        require(s.median < 6 && s.wrong < 2, "\(modeNames[mode]) low male: median \(s.median), wrong \(s.wrong)%")
        if mode == 0 { wav("lowmale-in", lowVoice); wav("lowmale-live-hard", out) }
    }
    // Song key followed: the same voice with the song set to A minor (same notes as C major),
    // then to D major (F and C move to F# and C#).
    do {
        let dMajor = MusicScale.named("major").mask(root: 2)
        let dsp = PitchLineDSP()
        dsp.songMask = dMajor
        let out = aligned(runEffect(dsp, ["pitchline.songkey": 1, "pitchline.range": 1, "pitchline.speed": 0], steadyVoice), dsp.latencySamples)
        let s = snapping(out, steady, mask: dMajor)
        report("SONG KEY D major followed: median / on note", "\(f(s.median)) cents, \(f(s.onNote))%")
        require(s.median < 4 && s.onNote > 95, "song key D major: median \(s.median), on note \(s.onNote)%")
    }

    print("3. Chords and noise are left alone")
    do {
        // C, E and G sung together, each 20 cents sharp. Not one voice: it must not warble. In
        // the low ranges the three notes read as one low C (their common bass, a steady and
        // honest reading of the waveform) and move together as a block; in the voice ranges the
        // tracker must keep quiet or hold one steady shift, never flip between notes.
        let a = sing(2, vowel: .ah, seed: 21) { _ in 60.2 }, b = sing(2, vowel: .ee, seed: 22) { _ in 64.2 }, c = sing(2, vowel: .oo, seed: 23) { _ in 67.2 }
        var chord = [Float](repeating: 0, count: a.count)
        for i in 0..<a.count { let sum: Float = a[i] + b[i] + c[i]; chord[i] = sum / 3 }
        for v in 0..<4 {
            let dsp = PitchLineDSP()
            let set: [String: Double] = ["pitchline.scale": chromatic, "pitchline.songkey": 0, "pitchline.range": Double(v), "pitchline.speed": 0]
            let out = aligned(runEffect(dsp, set, chord), dsp.latencySamples)
            // The shift it plays, decision by decision (the same corrector, the same settings).
            var c = PitchLineCorrector()
            c.prepare(sampleRate: rate)
            c.setRange(low: PitchLine.voiceHz[v].low, high: PitchLine.voiceHz[v].high)
            c.setSpeed(milliseconds: 0)
            var shifts: [Double] = [], targets = Set<Int>()
            for i in 0..<chord.count where c.push(chord[i]) {
                guard i > Int(0.1 * rate) else { continue }
                shifts.append(Double(c.shift) * 100)
                if c.target >= 0 { targets.insert(c.target) }
            }
            var steps = 0
            for k in 1..<shifts.count where abs(shifts[k] - shifts[k - 1]) > 8 { steps += 1 }
            report("Chord C-E-G (+20 c), \(PitchLine.voices[v]): notes / shift jumps over 8 c", "\(targets.sorted()) / \(steps)")
            require(targets.count <= 1 && steps <= 2, "chord on \(PitchLine.voices[v]): notes \(targets.sorted()), \(steps) jumps")
            if v == 1 { wav("chord-in", chord); wav("chord-out-alto", out) }
        }
        // Breath noise alone.
        var rng: UInt64 = 99
        let noise = (0..<Int(rate)).map { _ -> Float in rng = rng &* 6364136223846793005 &+ 1; return Float(Int64(bitPattern: rng) % 1000) / 10_000 }
        let n2 = PitchLineDSP()
        let nOut = aligned(runEffect(n2, ["pitchline.scale": chromatic, "pitchline.songkey": 0, "pitchline.range": 3, "pitchline.speed": 0], noise), n2.latencySamples)
        var nd = 0.0, nr = 0.0
        for i in 2_000..<(noise.count - 2_000) { let e = Double(nOut[i] - noise[i]); nd += e * e; nr += Double(noise[i] * noise[i]) }
        let nres = 10 * log10(max(nd, 1e-20) / nr)
        report("Breath noise: change", "\(f(nres)) dB")
        require(nres < -30, "noise changed \(nres) dB")
    }

    print("4. Off-pitch sines and sound quality")
    for (hz, want) in [(445.0, 440.0), (452.0, 440.0), (101.0, 103.83), (261.0, 261.63), (1_010.0, 987.77)] {
        var line = ""
        for mode in modes {
            let dsp = PitchLineDSP.inMode(mode)
            let s = (0..<Int(1.5 * rate)).map { Float(0.4 * sin(2 * Double.pi * hz * Double($0) / rate)) }
            let out = runEffect(dsp, ["pitchline.scale": chromatic, "pitchline.songkey": 0, "pitchline.range": 3, "pitchline.speed": 0], s)
            let got = toneHz(out, from: 0.5, to: 1.45)
            let c = 1200 * log2(got / want)
            line += "\(modeNames[mode]) \(f(c, 2)) c  "
            require(abs(c) < 3, "\(hz) Hz sine in \(modeNames[mode]): \(c) cents from \(want)")
        }
        report("Sine \(Int(hz)) Hz → \(want) Hz, cents off", line)
    }
    for mode in modes {
        let set: [String: Double] = ["pitchline.scale": majorIx, "pitchline.root": 0, "pitchline.songkey": 0, "pitchline.range": 1,
                                     "pitchline.speed": 0, "pitchline.mode": Double(mode)]
        let held = sing(1.5, vowel: .ah, breath: 0, seed: 31) { _ in 57.35 }
        let dsp = PitchLineDSP.inMode(mode)
        let out = aligned(runEffect(dsp, set, held), dsp.latencySamples)
        let hIn = hnr(held, from: 0.5, to: 1.3, hz: 220 * pow(2, 0.35 / 12)), hOut = hnr(out, from: 0.5, to: 1.3, hz: 220)
        report("Held vowel 35 c sharp, \(modeNames[mode]): clean-ness in / out", "\(f(hIn)) / \(f(hOut)) dB")
        require(hOut > 18, "\(modeNames[mode]) held vowel comes out rough: \(hOut) dB")
    }
    for semis in [7.0, -7.0] {
        var line = ""
        for mode in modes {
            let set: [String: Double] = ["pitchline.scale": chromatic, "pitchline.songkey": 0, "pitchline.range": 1,
                                         "pitchline.speed": 0, "pitchline.transpose": semis]
            let held = sing(1.5, vowel: .ah, breath: 0, seed: 33) { _ in 57 }
            let dsp = PitchLineDSP.inMode(mode)
            let out = aligned(runEffect(dsp, set, held), dsp.latencySamples)
            let h = hnr(out, from: 0.5, to: 1.3, hz: 220 * pow(2, semis / 12))
            line += "\(modeNames[mode]) \(f(h)) dB  "
            if mode == 0 { wav("transpose\(Int(semis))-live", out) }
            if mode == 2 { wav("transpose\(Int(semis))-hq", out) }
        }
        report("TRANSPOSE \(Int(semis)) on a held vowel: clean-ness", line)
    }
    for mode in modes {
        let dsp = PitchLineDSP.inMode(mode)
        report("Delay compensation reported, \(modeNames[mode])", "\(f(Double(dsp.latencySamples) / rate * 1000, 2)) ms")
    }

    print("5. Knobs across their range (a held note 40 cents sharp unless said)")
    let sharp = (0..<Int(1.6 * rate)).map { Float(0.4 * sin(2 * Double.pi * 440 * pow(2, 40.0 / 1200) * Double($0) / rate)) }
    func pulled(_ set: [String: Double], _ x: [Float] = sharp) -> Double {
        var all: [String: Double] = ["pitchline.scale": chromatic, "pitchline.songkey": 0, "pitchline.speed": 0, "pitchline.range": 1]
        for (k, v) in set { all[k] = v }
        return 40 - 1200 * log2(toneHz(runEffect(PitchLineDSP(), all, x), from: 0.6, to: 1.55) / 440)
    }
    var amountCurve: [Double] = []
    for a in 0...100 { amountCurve.append(pulled(["pitchline.amount": Double(a)])) }
    report("AMOUNT pull (cents of 40) at 1 / 5 / 10 / 25 / 50 / 75 / 100",
           [1, 5, 10, 25, 50, 75, 100].map { f(amountCurve[$0], 2) }.joined(separator: " / "))
    let amountSteps = (1...100).filter { amountCurve[$0] > amountCurve[$0 - 1] + 0.01 }.count
    report("AMOUNT steps 1…100 that pull further than the step before", "\(amountSteps) of 100")
    require(amountSteps == 100 && amountCurve[0] < 0.05, "AMOUNT: \(amountSteps) of 100 steps move, 0 pulls \(amountCurve[0])")
    // MIX: how much of PITCHLINE's move is heard, as one voice. Measured as the pull at every
    // step, and as "two voices": how much the level of a steady tone beats (a voice blended with
    // a moved copy of itself beats at the gap between them; one voice does not).
    func beating(_ set: [String: Double]) -> Double {
        var all: [String: Double] = ["pitchline.scale": chromatic, "pitchline.songkey": 0, "pitchline.speed": 0, "pitchline.range": 1]
        for (k, v) in set { all[k] = v }
        let d = PitchLineDSP()
        let o = runEffect(d, all, sharp)
        let w = Int(0.004 * rate)
        var levels: [Double] = []
        var i = Int(0.6 * rate)
        while i + w < Int(1.5 * rate) {
            var e = 0.0
            for j in i..<(i + w) { e += Double(o[j] * o[j]) }
            levels.append((e / Double(w)).squareRoot()); i += w
        }
        let mean = levels.reduce(0, +) / Double(levels.count)
        return 20 * log10((levels.max()! + 1e-9) / (levels.min()! + 1e-9)) * (mean > 0 ? 1 : 0)
    }
    var mixCurve: [Double] = []
    for m in 0...100 { mixCurve.append(pulled(["pitchline.mix": Double(m)])) }
    report("MIX pull (cents of 40) at 1 / 5 / 10 / 25 / 50 / 75 / 100",
           [1, 5, 10, 25, 50, 75, 100].map { f(mixCurve[$0], 2) }.joined(separator: " / "))
    let mixSteps = (1...100).filter { mixCurve[$0] > mixCurve[$0 - 1] + 0.01 }.count
    report("MIX steps 1…100 that pull further than the step before", "\(mixSteps) of 100")
    require(mixSteps == 100 && abs(mixCurve[0]) < 0.05 && mixCurve[1] > 0.3, "MIX: \(mixSteps) of 100 steps move, 0 pulls \(mixCurve[0]), 1 % \(mixCurve[1])")
    let beats = [0, 25, 50, 75, 100].map { beating(["pitchline.mix": Double($0)]) }
    report("MIX two-voice beating (level swing dB) at 0 / 25 / 50 / 75 / 100", beats.map { f($0, 2) }.joined(separator: " / "))
    require(beats.allSatisfy { $0 < 1 }, "MIX beats like two voices: \(beats)")
    // HUMANIZE: a held note (2.5 s) 30 cents sharp with a slow natural drift (±12 cents) and a light
    // vibrato (±15). Measured: how much of the singer's movement is left on the held part.
    let drift = sing(2.6, vowel: .ah, breath: 0, seed: 41) { t in 69.3 + 0.12 * sin(2 * Double.pi * 0.9 * t) + 0.15 * sin(2 * Double.pi * 5.2 * t) }
    func movement(_ set: [String: Double]) -> Double {
        var all: [String: Double] = ["pitchline.scale": chromatic, "pitchline.songkey": 0, "pitchline.speed": 20, "pitchline.range": 1]
        for (k, v) in set { all[k] = v }
        let d = PitchLineDSP()
        let o = aligned(runEffect(d, all, drift), d.latencySamples)
        var ps: [Double] = []
        var t = 1.0
        while t < 2.4 { if let p = readPitch(o, Int(t * rate), lo: 300, hi: 700) { ps.append(p) }; t += 0.005 }
        return rms(ps)
    }
    var sung: [Double] = []
    do { var t = 1.0; while t < 2.4 { if let p = readPitch(drift, Int(t * rate), lo: 300, hi: 700) { sung.append(p) }; t += 0.005 } }
    let sungMove = rms(sung)
    let humanCurve = [0, 1, 5, 10, 25, 50, 75, 100].map { movement(["pitchline.humanize": Double($0)]) }
    report("HUMANIZE movement kept (rms cents of \(f(sungMove))) 0/1/5/10/25/50/75/100", humanCurve.map { f($0) }.joined(separator: " / "))
    require(zip(humanCurve, humanCurve.dropFirst()).allSatisfy { $1 > $0 } && humanCurve[1] > humanCurve[0] + 0.1 && humanCurve.last! > sungMove * 0.6,
            "HUMANIZE: \(humanCurve)")
    // KEEP VIBRATO: a ±45 cent vibrato on a held note, hard tune.
    let vibHeld = sing(2.6, vowel: .ah, breath: 0, seed: 43) { t in 69.25 + 0.45 * sin(2 * Double.pi * 5.5 * t) }
    func depth(_ set: [String: Double], mode: Int) -> Double {
        var all: [String: Double] = ["pitchline.scale": chromatic, "pitchline.songkey": 0, "pitchline.speed": 0, "pitchline.range": 1]
        for (k, v) in set { all[k] = v }
        let d = PitchLineDSP.inMode(mode)
        let o = aligned(runEffect(d, all, vibHeld), d.latencySamples)
        var ps: [Double] = []
        var t = 1.0
        while t < 2.4 { if let p = readPitch(o, Int(t * rate), lo: 300, hi: 700) { ps.append(p) }; t += 0.0025 }
        return (percentile(ps, 0.97) - percentile(ps, 0.03)) / 2 * 100
    }
    let vibSteps = [0, 1, 5, 10, 25, 50, 75, 100]
    for mode in [2, 0] {
        let curve = vibSteps.map { depth(["pitchline.vibrato": Double($0)], mode: mode) }
        report("KEEP VIBRATO depth kept (of ±45 c), \(modeNames[mode]), " + vibSteps.map(String.init).joined(separator: "/"), curve.map { f($0) }.joined(separator: " / "))
        // HIGH QUALITY flattens the vibrato (corrections on time), so every step is heard. LIVE
        // corrects 9 ms behind the voice and leaves about ±9 cents of a fast vibrato at 0: the
        // knob is heard over that from 10 %.
        let from = mode == 2 ? 0 : 3
        require(zip(curve[from...], curve[from...].dropFirst()).allSatisfy { $1 > $0 } && curve.last! > 38 && (mode != 2 || curve[1] > curve[0]),
                "KEEP VIBRATO \(modeNames[mode]): \(curve)")
    }
    // FLEX TUNE: the note always lands (a held note 40 cents sharp is pulled all the way at every
    // setting), and the knob leaves more and more of a wide move (the ±45 c vibrato) as sung.
    let flexSteps = [0, 1, 10, 25, 50, 75, 100]
    let flexPull = flexSteps.map { pulled(["pitchline.flex": Double($0)]) }
    report("FLEX TUNE pull on a held note (cents of 40) " + flexSteps.map(String.init).joined(separator: "/"), flexPull.map { f($0, 1) }.joined(separator: " / "))
    require(flexPull.allSatisfy { $0 > 38 }, "FLEX TUNE stops correcting a held note: \(flexPull)")
    let flexDepth = flexSteps.map { depth(["pitchline.flex": Double($0)], mode: 2) }
    report("FLEX TUNE vibrato kept (of ±45 c), HQ, " + flexSteps.map(String.init).joined(separator: "/"), flexDepth.map { f($0) }.joined(separator: " / "))
    // Each step keeps more of the vibrato, until all of it is kept (from about 50 %): there the
    // reading may only wobble by the pitch reader's own few thousandths of a cent.
    let flexRises = zip(flexDepth[2...], flexDepth[2...].dropFirst()).allSatisfy { (a: Double, b: Double) -> Bool in
        b > a || (a > 40 && b > a - 0.05)
    }
    require(flexRises && flexDepth.last! > 35,
            "FLEX TUNE does not leave wide moves: \(flexDepth)")
    // Every knob keeps the note on pitch. The vibrato melody (notes sung up to 40 c off, scooped,
    // ±45 c vibrato) through HIGH QUALITY hard tune: each held note's centre (the median of its
    // pitch past the scoop) against its note. And the held note with a slow drift (±12 c at
    // 0.9 Hz): its pitch averaged over 200 ms (no vibrato left) against the note, the most it is off.
    func noteCentres(_ set: [String: Double]) -> Double {
        var all: [String: Double] = ["pitchline.scale": 0, "pitchline.root": 0, "pitchline.songkey": 0, "pitchline.speed": 0, "pitchline.range": 1]
        for (k, v) in set { all[k] = v }
        let d = PitchLineDSP.inMode(2)
        let o = aligned(runEffect(d, all, vibVoice), d.latencySamples)
        var worst = 0.0
        for n in vib.notes {
            var ps: [Double] = []
            var t = n.start + 0.12
            while t < n.end - 0.03 { if let p = readPitch(o, Int(t * rate), lo: 200, hi: 600) { ps.append(p) }; t += 0.0025 }
            if !ps.isEmpty { worst = max(worst, abs(percentile(ps, 0.5) - Double(n.note)) * 100) }
        }
        return worst
    }
    func driftOff(_ set: [String: Double]) -> Double {
        var all: [String: Double] = ["pitchline.scale": chromatic, "pitchline.songkey": 0, "pitchline.speed": 20, "pitchline.range": 1]
        for (k, v) in set { all[k] = v }
        let d = PitchLineDSP()
        let o = aligned(runEffect(d, all, drift), d.latencySamples)
        var ps: [Double] = []
        var t = 0.6
        while t < 2.4 { ps.append(readPitch(o, Int(t * rate), lo: 300, hi: 700) ?? .nan); t += 0.005 }
        var worst = 0.0
        for i in 0..<(ps.count - 40) {
            let w = ps[i..<(i + 40)].filter { !$0.isNaN }
            if w.count > 30 { worst = max(worst, abs(w.reduce(0, +) / Double(w.count) - 69) * 100) }
        }
        return worst
    }
    // A voice without vibrato (the steady melody, notes up to 40 c off, scooped) is still pulled
    // onto its notes with each knob all the way up: the share of its held readings within 10 c.
    func steadyOnNote(_ set: [String: Double]) -> Double {
        var all: [String: Double] = ["pitchline.scale": 0, "pitchline.root": 0, "pitchline.songkey": 0, "pitchline.speed": 0, "pitchline.range": 1]
        for (k, v) in set { all[k] = v }
        let d = PitchLineDSP.inMode(2)
        let o = aligned(runEffect(d, all, steadyVoice), d.latencySamples)
        var near = 0, count = 0
        for n in steady.notes {
            var t = n.start + 0.12
            while t < n.end - 0.03 {
                if let p = readPitch(o, Int(t * rate), lo: 200, hi: 600) { count += 1; if abs(p - Double(n.note)) < 0.1 { near += 1 } }
                t += 0.005
            }
        }
        return Double(near) / Double(max(1, count)) * 100
    }
    for (knob, name) in [("pitchline.flex", "FLEX TUNE"), ("pitchline.vibrato", "KEEP VIBRATO"), ("pitchline.humanize", "HUMANIZE")] {
        let steps = [0, 25, 50, 100]
        let centres = steps.map { noteCentres([knob: Double($0)]) }
        let drifts = steps.map { driftOff([knob: Double($0)]) }
        let onNote = steadyOnNote([knob: 100])
        report("\(name) 0/25/50/100: worst note centre off (c), vibrato melody", centres.map { f($0) }.joined(separator: " / "))
        report("\(name) 0/25/50/100: worst 200 ms average off (c), drifting note", drifts.map { f($0) }.joined(separator: " / "))
        report("\(name) 100: voice without vibrato, held readings within 10 c", "\(f(onNote))%")
        require(centres.allSatisfy { $0 < 8 } && drifts.allSatisfy { $0 < 6 } && onNote > 95, "\(name) lets the note off pitch: centres \(centres), drift \(drifts), steady on note \(onNote)%")
    }
}

/// PL_VOICE=<48 kHz mono 16-bit wav>: a recorded voice through HIGH QUALITY instead of the audit
/// (key and settings from PL_KEY=root,scale-id, default A phrygian). Writes voice-mix50 / -mix100 to
/// PL_WAV and prints how far the result sits from the key's notes. Not part of the limits.
func voiceRun(_ path: String) {
    guard let d = FileManager.default.contents(atPath: path), d.count > 44 else { print("PL_VOICE: cannot read \(path)"); exit(1) }
    var at = 12, x: [Float] = []
    while at + 8 <= d.count {
        let id = String(decoding: d[at..<(at + 4)], as: UTF8.self)
        let n = Int(d[at + 4]) | Int(d[at + 5]) << 8 | Int(d[at + 6]) << 16 | Int(d[at + 7]) << 24
        if id == "data" {
            var i = at + 8
            while i + 1 < min(d.count, at + 8 + n) { x.append(Float(Int16(bitPattern: UInt16(d[i]) | UInt16(d[i + 1]) << 8)) / 32768); i += 2 }
            break
        }
        at += 8 + n + (n & 1)
    }
    let key = (ProcessInfo.processInfo.environment["PL_KEY"] ?? "9,phrygian").split(separator: ",")
    let root = Double(key[0]) ?? 9
    let scale = Double(MusicScale.all.firstIndex { $0.id == String(key.count > 1 ? key[1] : "phrygian") } ?? 0)
    var mask: UInt16 = 0
    for deg in MusicScale.all[Int(scale)].degrees { mask |= 1 << UInt16((Int(root) + deg) % 12) }
    func share(_ o: [Float]) -> (median: Double, within: Double, count: Int) {
        var cents: [Double] = []
        var i = Int(0.05 * rate)
        while i < o.count - 4096 {
            if let p = readPitch(o, i, lo: 70, hi: 900) {
                let n = nearestNote(p, mask: mask)
                cents.append(abs(p - Double(n)) * 100)
            }
            i += Int(0.005 * rate)
        }
        let within = Double(cents.filter { $0 < 15 }.count) / Double(max(1, cents.count)) * 100
        return (percentile(cents, 0.5), within, cents.count)
    }
    let sung = share(x)
    print("voice: \(f(Double(x.count) / rate)) s, \(sung.count) pitched readings, as sung: median \(f(sung.median)) c from the key, \(f(sung.within))% within 15 c")
    for mix in [50.0, 100.0] {
        let set: [String: Double] = ["pitchline.scale": scale, "pitchline.root": root, "pitchline.songkey": 0, "pitchline.range": 1,
                                     "pitchline.speed": 0, "pitchline.mode": 2, "pitchline.mix": mix]
        let dsp = PitchLineDSP.inMode(2)
        let o = aligned(runEffect(dsp, set, x), dsp.latencySamples)
        let r = share(o)
        print("HQ hard tune, MIX \(Int(mix)): median \(f(r.median)) c from the key, \(f(r.within))% within 15 c")
        wav("voice-mix\(Int(mix))", o)
    }
}

/// A compressed step still represents a new note when a singer's pitch jitters around it.
/// Tests actual emitted waveform, and uses exact sine projections to measure dry fundamental
/// when a forced pitch move and an independent formant move are active together.
func wetAndTuneRegression() {
    let begin = Int(rate * 0.40)
    let n = Int(rate * 0.85)
    var pitch = PitchLineCorrector(); pitch.prepare(sampleRate: rate)
    pitch.setRange(low: 90, high: 800); pitch.setSpeed(milliseconds: 0)
    var phase = 0.0, first = -1, switches = 0, last = -1
    var contour = [Float](); contour.reserveCapacity(n)
    for i in 0..<n {
        let t = Double(i) / rate
        let midi = i < begin ? 69.37 : 69.92 + 0.052 * sin(2 * Double.pi * 17 * t)
        phase += 2 * Double.pi * 440 * pow(2, (midi - 69) / 12) / rate
        let x = Float(0.35 * sin(phase)); contour.append(x)
        if pitch.push(x), i >= begin, pitch.target >= 0 {
            if pitch.target == 70 && first < 0 { first = i }
            if last >= 0 && pitch.target != last { switches += 1 }; last = pitch.target
        }
    }
    let ms = 1000 * Double(first - begin) / rate
    report("Noisy compressed hard-tune note, first new target", "\(f(ms)) ms, \(switches) switches")
    require(first >= begin && ms < 85 && switches <= 1, "compressed pitch with jitter failed to land promptly: \(ms) ms, \(switches) switches")
    let set: [String: Double] = ["pitchline.scale": chromatic, "pitchline.songkey": 0, "pitchline.range": 1,
                                 "pitchline.speed": 0, "pitchline.amount": 100, "pitchline.mix": 100]
    let hard = PitchLineDSP()
    let out = aligned(runEffect(hard, set, contour), hard.latencySamples)
    let settled = toneHz(out, from: 0.55, to: 0.84), expected = 440 * pow(2,1.0/12)
    report("Noisy compressed note, measured settled F0", "\(f(settled,2)) Hz / \(f(expected,2)) Hz")
    require(abs(1200*log2(settled/expected)) < 9, "hard note actual output incorrect")
    // Distinguish controller selection from the emitted waveform actually landing.
    var actualLand = -1, consecutive = 0
    for i in stride(from: begin, to: n - Int(rate*0.05), by: Int(rate*0.005)) {
        if let p = readPitch(out, i, lo: 400, hi: 520), abs(p - 70) < 0.15 {
            consecutive += 1
            if consecutive == 3 { actualLand = i - 2*Int(rate*0.005); break }
        } else { consecutive = 0 }
    }
    let waveformMS = 1000 * Double(actualLand - begin) / rate
    report("Noisy compressed transition, measured waveform landing", "\(f(waveformMS)) ms, 3 consecutive frames within 15 c")
    require(actualLand >= begin && waveformMS < 100, "actual hard note settled late: \(waveformMS) ms")
    // LOW LATENCY used to toggle its aperture every hop when the last short/full estimate
    // lay on opposite sides of its fixed 7.5 ms look-ahead. Exercise a moving but clearly
    // periodic vocal, where window choice should remain stable while pitch varies.
    var lowLatency = PitchLineCorrector(); lowLatency.prepare(sampleRate: rate)
    lowLatency.setRange(low: 90, high: 800); lowLatency.setSpeed(milliseconds: 0)
    lowLatency.aheadSamples = PitchLine.lookAhead(mode: 1, sampleRate: rate)
    var lowPhase = 0.0, shortDelays: [Int] = []
    var vibratoTone: [Float] = []
    for i in 0..<Int(rate*0.9) {
        let t = Double(i) / rate
        let hz = 440 * pow(2,(0.23+0.20*sin(2 * Double.pi * 5.5 * t))/12)
        lowPhase += 2 * Double.pi * hz / rate
        let x = Float(0.3*sin(lowPhase)); vibratoTone.append(x)
        if lowLatency.push(x), i >= Int(rate*0.25), lowLatency.tracker.hz > 0 {
            shortDelays.append(lowLatency.heardSamplesAgo)
        }
    }
    let span = (shortDelays.max() ?? 0) - (shortDelays.min() ?? 10000)
    report("LOW LAT moving voice, analysis-delay span", "\(span) samples / \(shortDelays.count) readings")
    require(shortDelays.count > 100 && span < 48, "LOW LAT toggled its pitch-analysis aperture: \(span)")
    var lowKnobs = set; lowKnobs["pitchline.mode"] = 1
    let lowDSP = PitchLineDSP.inMode(1)
    let lowOut = aligned(runEffect(lowDSP, lowKnobs, vibratoTone), lowDSP.latencySamples)
    let errors: [Double] = stride(from: Int(rate*0.25), to: Int(rate*0.85), by: Int(rate*0.005)).compactMap {
        readPitch(lowOut, $0, lo: 400, hi: 520).map { abs($0-69)*100 }
    }
    report("LOW LAT moving voice, actual output 95th pitch error", "\(f(percentile(errors,0.95),2)) c")
    require(errors.count > 100 && percentile(errors,0.95) < 15, "LOW LAT moving voice failed to maintain the target")
    let tone = (0..<Int(rate * 1.25)).map { Float(0.3 * sin(2 * Double.pi * 220 * Double($0) / rate)) }
    func projected(_ x: [Float], _ hz: Double) -> Double {
        let a = Int(rate * 0.55), b = Int(rate * 1.2)
        var re = 0.0, im = 0.0, total = 0.0
        for i in a..<b {
            let w = 0.5 - 0.5*cos(2*Double.pi*Double(i-a)/Double(b-a))
            let theta = 2 * Double.pi * hz * Double(i) / rate
            re += Double(x[i]) * w * cos(theta); im += Double(x[i]) * w * sin(theta); total += w
        }
        return 2 * hypot(re,im) / total
    }
    for mode in [0,2] {
        for shift in [-5.0, 5.0] {
            var knobs = set; knobs["pitchline.mode"] = Double(mode); knobs["pitchline.transpose"] = 7
            knobs["pitchline.formanton"] = 1; knobs["pitchline.formant"] = shift
            let dsp = PitchLineDSP.inMode(mode)
            let y = aligned(runEffect(dsp, knobs, tone), dsp.latencySamples)
            let shifted = 220 * pow(2,7.0/12)
            let wet = projected(y,shifted), dry = projected(y,220)
            let bleed = 20*log10(max(dry,1e-12)/max(wet,1e-12))
            report("Full wet mode \(mode), formant \(Int(shift)): original F0 relative to wet", "\(f(bleed,2)) dB; wet \(f(wet,3))")
            require(y.allSatisfy(\.isFinite) && wet > 0.08 && bleed < -35, "full wet unshifted fundamental leak or lost signal: \(bleed) dB, \(wet)")
            knobs["pitchline.mix"] = 0
            let z = aligned(runEffect(PitchLineDSP.inMode(mode), knobs, tone), dsp.latencySamples)
            require(abs(projected(z,220)-0.3) < 0.001 && projected(z,shifted) < 0.001, "explicit zero MIX did not return aligned dry audio")
        }
    }
    // A periodic synthetic vowel with a pronounced envelope peak near 880 Hz,
    // not a plain sine. Formant must move the envelope without moving its F0,
    // and the resulting signal must remain a single continuous, finite voice.
    let vocalF0 = 110.0
    let harmonics = (1...45).map { k -> Double in
        let f = Double(k) * vocalF0
        let resonant = 1 / (1 + pow((f - 880) / 100,2)) + 0.3 / (1 + pow((f - 2200) / 200,2))
        return (0.025 + resonant) / sqrt(Double(k))
    }
    let rawVowel: [Float] = (0..<Int(rate * 1.25)).map { i in
        let phase = Double(i) / rate * 2 * Double.pi * vocalF0
        var sample = 0.0
        for k in harmonics.indices { sample += harmonics[k] * sin(Double(k+1) * phase) }
        return Float(sample * 0.3)
    }
    func brightness(_ x: [Float]) -> Double {
        let low = (5...7).map { pow(projected(x,Double($0)*vocalF0),2) }.reduce(0,+)
        let high = (10...13).map { pow(projected(x,Double($0)*vocalF0),2) }.reduce(0,+)
        return 10*log10(max(1e-12,high)/max(1e-12,low))
    }
    var ratioDB: [Double] = []
    for shift in [-5.0, 0.0, 5.0] {
        var knobs = set; knobs["pitchline.amount"] = 0; knobs["pitchline.formant"] = shift
        let dsp = PitchLineDSP()
        let out = aligned(runEffect(dsp, knobs, rawVowel), dsp.latencySamples)
        let f0 = readPitch(out, Int(rate * 0.96), lo: 80, hi: 155) ?? 0
        let medianF0 = 440 * pow(2,(f0-69)/12)
        ratioDB.append(brightness(out))
        report("Vowel formant \(Int(shift)): high/low band energy, F0", "\(f(ratioDB.last!,2)) dB, \(f(medianF0,2)) Hz")
        require(abs(1200*log2(medianF0/vocalF0)) < 5 && out.allSatisfy(\.isFinite), "formant-only move changed sung pitch")
        let x = rawVowel[24000..<57600], y = out[24000..<57600]
        let powerIn = x.reduce(0) { $0 + Double($1)*Double($1) }, powerOut = y.reduce(0) { $0 + Double($1)*Double($1) }
        require(abs(10*log10(powerOut/powerIn)) < 3, "formant lost or excessively boosted vocal level")
    }
    require(ratioDB[2] > ratioDB[1] + 1 && ratioDB[1] > ratioDB[0] + 1, "formant envelope did not move in the commanded direction: \(ratioDB)")
    // Two synthetic vowels with the same fundamental and different envelope peaks.
    // An abrupt 5 ms transition reveals temporal smearing: after the change, the
    // recoloured sound should converge on the second vowel's own steady spectrum.
    let count = Int(rate*1.2), boundary = Int(rate*0.55), morph = Int(rate*0.005)
    func vowelWeights(_ center: Double) -> [Double] {
        let values = (1...45).map { k -> Double in
            let hz = Double(k) * vocalF0
            let g = 0.02 + 1/(1+pow((hz-center)/100,2)) + 0.2/(1+pow((hz-2800)/200,2))
            return g/sqrt(Double(k))
        }
        let norm = sqrt(values.reduce(0) { $0 + $1*$1 })
        return values.map { $0/norm }
    }
    let vowelA = vowelWeights(550), vowelB = vowelWeights(990)
    let sequence = (0..<count).map { i -> Float in
        let mix = min(1.0,max(0.0,Double(i-boundary)/Double(morph)))
        let phase = Double(i)/rate * 2 * Double.pi * vocalF0
        var x = 0.0
        for k in vowelA.indices { x += (vowelA[k]*(1-mix)+vowelB[k]*mix)*sin(Double(k+1)*phase) }
        return Float(0.22*x)
    }
    func localProjection(_ x: [Float], center: Int, hz: Double, frames: Int) -> Double {
        let start = center-frames/2
        var re = 0.0, im = 0.0, weight = 0.0
        for j in 0..<frames {
            let w = 0.5-0.5*cos(2*Double.pi*Double(j)/Double(frames))
            let phase = 2*Double.pi*hz*Double(start+j)/rate
            re += Double(x[start+j])*w*cos(phase); im += Double(x[start+j])*w*sin(phase); weight += w
        }
        return 2*hypot(re,im)/weight
    }
    func localColor(_ x: [Float], _ center: Int, harmonics: Double) -> Double {
        let frames = Int(rate*0.018)
        func band(_ centerHz: Double) -> Double {
            let k = Int((centerHz/harmonics).rounded())
            return (k-1...k+1).map { pow(localProjection(x, center: center, hz: Double($0)*harmonics, frames: frames),2) }.reduce(0,+)
        }
        return 10*log10(max(1e-12,band(1980))/max(1e-12,band(1100)))
    }
    for mode in [0,1,2] {
        for transposition in [0.0,7.0] {
            var knobs = set; knobs["pitchline.mode"] = Double(mode); knobs["pitchline.amount"] = 0
            knobs["pitchline.transpose"] = transposition; knobs["pitchline.formant"] = 12
            let dsp = PitchLineDSP.inMode(mode)
            let y = aligned(runEffect(dsp,knobs,sequence),dsp.latencySamples)
            let pitchHz = vocalF0*pow(2,transposition/12)
            let a = localColor(y,Int(rate*0.4),harmonics:pitchHz)
            let b = localColor(y,Int(rate*0.95),harmonics:pitchHz)
            var firstB = -1, stable = 0, worstLevelChange = 0.0
            for center in stride(from: boundary, to:boundary+Int(rate*0.12), by:Int(rate*0.005)) {
                let c = localColor(y,center,harmonics:pitchHz)
                let span = (center-720)..<(center+720)
                let ip = sequence[span].reduce(0) { $0 + Double($1)*Double($1) }
                let op = y[span].reduce(0) { $0 + Double($1)*Double($1) }
                worstLevelChange = max(worstLevelChange,abs(10*log10(max(1e-12,op)/max(1e-12,ip))))
                if abs(c-b) < 3 { stable += 1; if stable == 3 && firstB < 0 { firstB = center-2*Int(rate*0.005) } }
                else { stable = 0 }
            }
            let settleMS = 1000*Double(firstB-boundary)/rate
            report("Vowel A→B, mode \(mode), pitch \(Int(transposition)): spectrum settles", "\(f(settleMS)) ms; contrast \(f(b-a,2)) dB; RMS error \(f(worstLevelChange,2)) dB")
            require(b-a > 5 && firstB >= boundary && settleMS < 100 && worstLevelChange < 8 && y.allSatisfy(\.isFinite), "changing vocal envelope failed to settle cleanly")
            let p = readPitch(y,Int(rate*0.95),lo:pitchHz*0.8,hi:pitchHz*1.2) ?? 0
            require(abs((69+12*log2(pitchHz/440)-p)*100)<10, "combined formant and pitch transition lost intended F0")
        }
    }
    var tailKnobs = set; tailKnobs["pitchline.formant"] = 5; tailKnobs["pitchline.transpose"] = 7
    let silent: [Float] = [Float](repeating: 0, count: Int(rate*0.3))
    let tailOut = runEffect(PitchLineDSP(), tailKnobs, silent + rawVowel + silent)
    let headPeak = tailOut.prefix(silent.count).map(abs).max() ?? 1
    let endPeak = tailOut.suffix(Int(rate*0.05)).map(abs).max() ?? 1
    report("Wet-only combined pitch/formant silence, input and tail", "\(f(Double(headPeak),7)) / \(f(Double(endPeak),7)) peak")
    require(headPeak < 1e-6 && endPeak < 1e-5 && tailOut.allSatisfy(\.isFinite), "non-finite or audible output during silence")

}

/// The actual stock rack wrapper and host SlotNode. At 100% the slot must output the
/// exact direct effect signal, not a second dry voice. Zero/bypass deliberately return the
/// delay-aligned source and 50% rack mix deliberately combines the two signals.
func wetRackRegression() {
    let length = 72_000
    let input = (0..<length).map { Float(0.3*sin(2*Double.pi*220*Double($0)/rate)) }
    func render(mode: Int, rack: Double?, bypass: Bool = false, monitor: Bool = false,
                detuned: Bool = false) -> ([Float], [Float], Int) {
        let source = detuned ? (0..<length).map { Float(0.3*sin(2*Double.pi*220*pow(2,40.0/1200)*Double($0)/rate)) } : input
        var v = PitchLine.ix.defaults
        let settings: [String:Double] = ["pitchline.scale":chromatic,"pitchline.songkey":0,"pitchline.range":1,
              "pitchline.speed":0,"pitchline.transpose":detuned ? 0 : 7,"pitchline.formant":detuned ? 0 : 5,"pitchline.mix":100,
              "pitchline.amount":100,"pitchline.mode":Double(mode)]
        for (k,x) in settings { v[PitchLine.ix[k]] = x }
        let effect = KitEffectProcessor(typeID:"danger.pitchline", index:PitchLine.ix, dsp:PitchLineDSP.inMode(mode), mailbox:KitMailbox(values:v))
        effect.prepare(sampleRate:rate, maximumFrames:block); effect.reset()
        let slot: SlotNode? = rack.map { wet in
            let s = SlotNode(instanceID:UUID(),processor:effect,correlated:true,maximumFrames:block,
                             pitchLineConfiguration: PitchLineDSP.Configuration(mode: mode, liveMonitoring: monitor))
            s.configureSmoothing(sampleRate:rate); s.dryWet.set(wet); s.dryWet.snap()
            if bypass { s.setBypassed(true); s.inCircuit.snap() }; return s
        }
        let l = UnsafeMutablePointer<Float>.allocate(capacity:block), r = UnsafeMutablePointer<Float>.allocate(capacity:block)
        defer { l.deallocate(); r.deallocate() }
        var outL: [Float] = [], outR: [Float] = []
        var i = 0
        while i < length {
            let n = min(block,length-i)
            for j in 0..<n { l[j] = source[i+j]; r[j] = source[i+j]*0.8 }
            let b = StereoBlock(left:l,right:r,frames:n)
            if let slot { slot.process(b) } else { effect.process(b); effect.observeSlotOutput(b) }
            for j in 0..<n { outL.append(l[j]); outR.append(r[j]) }
            i += n
        }
        return (outL,outR,effect.latencySamples)
    }
    func project(_ x: [Float], _ hz: Double) -> Double {
        var re = 0.0, im = 0.0, w = 0.0
        let begin = 32_000, end = 70_000
        for i in begin..<end {
            let weight = 0.5-0.5*cos(2*Double.pi*Double(i-begin)/Double(end-begin))
            let phase = 2*Double.pi*hz*Double(i)/rate
            re += weight*Double(x[i])*cos(phase); im += weight*Double(x[i])*sin(phase); w += weight
        }
        return 2*hypot(re,im)/w
    }
    let shifted = 220*pow(2,7.0/12)
    for mode in [0,1,2] {
        let raw = render(mode:mode,rack:nil), wet = render(mode:mode,rack:1)
        let partial = render(mode:mode,rack:0.5), dry = render(mode:mode,rack:0), bypass = render(mode:mode,rack:1,bypass:true)
        let expected = [Float](repeating:0,count:wet.2)+Array(input.prefix(length-wet.2))
        let maxDryError = zip(dry.0,expected).map { abs($0-$1) }.max() ?? 999
        let maxBypassError = zip(bypass.0,expected).map { abs($0-$1) }.max() ?? 999
        let bitExact = raw.0 == wet.0 && raw.1 == wet.1
        let bleed = 20*log10(max(1e-12,project(wet.0,220))/max(1e-12,project(wet.0,shifted)))
        let partialDry = project(partial.0,220), partialWet = project(partial.0,shifted)
        report("Actual mixer slot mode \(mode): wet identical / dry F0 bleed", "\(bitExact) / \(f(bleed,2)) dB")
        require(bitExact && bleed < -35 && partialDry > 0.05 && partialWet > 0.05 && maxDryError == 0 && maxBypassError == 0,
                "rack wet, partial, dry or bypass routing mismatch for mode \(mode)")
    }
    let live = render(mode:0,rack:1)
    for mode in [1,2] {
        let monitored = render(mode:mode,rack:1,monitor:true)
        let dry = render(mode:mode,rack:0,monitor:true)
        let bypass = render(mode:mode,rack:1,bypass:true,monitor:true)
        let expected = [Float](repeating:0,count:live.2)+Array(input.prefix(length-live.2))
        require(monitored.2 == live.2 && monitored.0 == live.0 && monitored.1 == live.1,
                "monitoring MODE \(mode) must sound exactly like LIVE")
        require(dry.0 == expected && bypass.0 == expected,
                "monitoring MODE \(mode) must align the original signal only when wet/bypass requests it")
        report("Monitoring MODE \(mode): actual host latency samples", "\(monitored.2)")
        // No manual transpose or formant offset: prove that automatic tuning itself
        // remains audible on the low-latency monitor, not just the manual shifter.
        let tuned = render(mode:mode,rack:1,monitor:true,detuned:true)
        let hz = toneHz(tuned.0, from: 0.8, to: 1.3)
        let cents = 1200*log2(hz/220)
        report("Monitoring MODE \(mode): +40c input corrected to", "\(f(cents,2)) cents")
        require(abs(cents) < 12, "monitoring lost audible automatic correction in MODE \(mode): \(cents) cents")
    }
}

// A sustained real vibrato need not happen at exactly 5.5 Hz. Test both gentle and
// wide excursions that cross a scale boundary, without substituting a mocked detector.
// All signals below are generated from mathematical tones / vocal resonators, not songs.
func expressionAccuracyRegression() {
    var cases = 0, wrongTotal = 0
    var worstCentre = 0.0
    for fs in [44_100.0, 48_000, 96_000] {
        for vibratoHz in [4.0, 5.5, 7.5, 9.0] {
            for depth in [0.25, 0.65] {
                var c = PitchLineCorrector(); c.prepare(sampleRate: fs)
                c.setRange(low: 90, high: 800); c.setSpeed(milliseconds: 0); c.keepVibrato = 1
                var phase = 0.0, sum = 0.0, squares = 0.0, count = 0, wrong = 0
                for i in 0..<Int(fs * 1.6) {
                    let t = Double(i) / fs
                    let midi = 69.25 + (t > 0.2 ? depth * sin(2 * Double.pi * vibratoHz * t) : 0)
                    phase += 2 * Double.pi * 440 * pow(2, (midi - 69) / 12) / fs
                    if c.push(Float(0.3 * sin(phase))), t > 0.75, c.sung > 0 {
                        let error = Double(c.sung + c.correction) - 69
                        sum += error; squares += error * error; count += 1
                        if c.target != 69 { wrong += 1 }
                    }
                }
                let mean = sum / Double(max(count, 1))
                let movement = sqrt(max(0, squares / Double(max(count, 1)) - mean * mean))
                cases += 1; wrongTotal += wrong; worstCentre = max(worstCentre, abs(mean) * 100)
                require(count > 100 && wrong == 0 && abs(mean) < 0.08 && movement > depth * 0.55 && movement < depth * 0.85,
                        "natural \(vibratoHz) Hz +/-\(depth*100)c, \(fs) Hz: wrong \(wrong), mean \(mean), movement \(movement)")
            }
        }
    }
    report("Adaptive natural vibrato: \(cases) cases, wrong target decisions", "\(wrongTotal); worst centre \(f(worstCentre,2))c")
    // Humanize is for sustained material, never a reason to disable fast retuning
    // of a short pitch step.
    for fs in [44_100.0, 48_000, 96_000] {
        var normal = PitchLineCorrector(), human = PitchLineCorrector()
        normal.prepare(sampleRate: fs); human.prepare(sampleRate: fs)
        normal.setRange(low: 90, high: 800); human.setRange(low: 90, high: 800)
        normal.setSpeed(milliseconds: 0); human.setSpeed(milliseconds: 0); human.humanize = 1
        var phase = 0.0, firstNormal = -1, firstHuman = -1
        let change = Int(fs * 0.6), last = Int(fs * 0.85)
        for i in 0..<last {
            let midi = i < change ? 68.20 : 69.15
            phase += 2 * Double.pi * 440 * pow(2, (midi - 69) / 12) / fs
            let input = Float(0.3 * sin(phase))
            if normal.push(input), i >= change, normal.target == 69, firstNormal < 0 { firstNormal = i }
            if human.push(input), i >= change, human.target == 69, firstHuman < 0 { firstHuman = i }
        }
        let normalMS = 1000 * Double(firstNormal - change) / fs, humanMS = 1000 * Double(firstHuman - change) / fs
        report("Humanize fast note attack at \(Int(fs)) Hz, 0 / 100", "\(f(normalMS,1)) / \(f(humanMS,1)) ms")
        require(firstNormal >= change && firstHuman >= change && humanMS <= normalMS + 6 && humanMS < 100,
                "humanize slowed a new note's attack: \(normalMS)/\(humanMS) ms")
    }
    // A new note can be inside the previous vibrato's wide excursion. Require
    // the new centre to release in real time instead of waiting a whole old cycle.
    var worstTransition = 0.0
    for at in [0.70, 0.74, 0.78, 0.82, 0.86, 0.90] {
        for pitch in [69.75, 70.05, 70.25] {
            var c = PitchLineCorrector(); c.prepare(sampleRate: rate)
            c.setRange(low: 90, high: 800); c.setSpeed(milliseconds: 0); c.keepVibrato = 1
            var phase = 0.0, first = -1
            for i in 0..<Int(rate * 1.2) {
                let t = Double(i) / rate
                let midi = t < at ? 69.25 + (t > 0.2 ? 0.65 * sin(2 * Double.pi * 4 * t) : 0) : pitch
                phase += 2 * Double.pi * 440 * pow(2, (midi - 69) / 12) / rate
                if c.push(Float(0.3 * sin(phase))), t >= at, c.target == Int(pitch.rounded()), first < 0 { first = i }
            }
            let time = 1000 * (Double(first) / rate - at)
            worstTransition = max(worstTransition, time)
            require(first >= Int(at*rate) && time < 75, "previous vibrato held the next note for \(time) ms")
        }
    }
    report("18 transitions out of broad vibrato, worst detected attack", "\(f(worstTransition,2)) ms")
    // Waveform proof through the actual PITCHLINE FX, rather than only its decisions.
    // Read sustained pitch independently; verify that a preserved wide vibrato does
    // not drift toward an adjacent note, and that hard tune still flattens movement.
    let voice = sing(1.9, vowel: .ah, breath: 0, seed: 81) { t in
        69.25 + (t > 0.2 ? 0.65 * sin(2 * Double.pi * 7.5 * t) : 0)
    }
    var preserveKnobs: [String: Double] = ["pitchline.scale": chromatic, "pitchline.songkey": 0, "pitchline.speed": 0,
                                           "pitchline.range": 1, "pitchline.vibrato": 100]
    let d = PitchLineDSP.inMode(2)
    let preserved = aligned(runEffect(d, preserveKnobs, voice), d.latencySamples)
    var pitches: [Double] = []
    for at in stride(from: Int(rate), to: Int(rate * 1.8), by: 240) {
        if let value = readPitch(preserved, at, lo: 300, hi: 700) { pitches.append(value) }
    }
    let mean = pitches.reduce(0, +) / Double(max(1, pitches.count))
    report("Actual HQ wide vocal vibrato preserved: centre / spread", "\(f(100*(mean-69),2))c / \(f(rms(pitches),2))c RMS")
    require(pitches.count > 100 && abs(mean - 69) < 0.1 && rms(pitches) > 35 && rms(pitches) < 55,
            "actual vibrato wasn't preserved about the corrected centre")
    // Unvoiced material stays unpitched in expressive as well as hard mode.
    var rng: UInt64 = 91
    let breath = (0..<Int(rate * 0.5)).map { _ -> Float in rng = rng &* 6364136223846793005 &+ 1; return Float(Int64(bitPattern: rng) % 1000) / 10_000 }
    preserveKnobs["pitchline.humanize"] = 100
    let noiseDSP = PitchLineDSP()
    let output = aligned(runEffect(noiseDSP, preserveKnobs, breath), noiseDSP.latencySamples)
    var error = 0.0, power = 0.0
    for i in 2_000..<(breath.count - 2_000) {
        error += pow(Double(output[i] - breath[i]), 2); power += pow(Double(breath[i]), 2)
    }
    let residual = 10 * log10(max(1e-20, error) / power)
    report("Humanize / Keep Vibrato: unvoiced residual", "\(f(residual,2)) dB")
    require(residual < -30, "expressive detection altered unvoiced material")
}

// A high-register, sparse harmonic series makes formant estimation particularly
// sensitive to the difference between the sung fundamental and the vocal-tract
// envelope. Confirm actual spectral motion and unchanged fundamental at all rates.
func vocalFormantRegression() {
    for fs in [44_100.0, 48_000, 96_000] {
        for f0 in [110.0, 440.0] {
            let harmonics = (1...Int(6500/f0)).map { k -> Double in
                let hz = Double(k) * f0
                return (0.025 + 1/(1+pow((hz-880)/100, 2)) + 0.3/(1+pow((hz-2200)/200, 2))) / sqrt(Double(k))
            }
            let n = Int(fs * 0.7)
            let input = (0..<n).map { i -> Float in
                let phase = 2 * Double.pi * f0 * Double(i) / fs
                return Float(harmonics.enumerated().reduce(0.0) { $0 + $1.element * sin(Double($1.offset+1) * phase) } * 0.3)
            }
            var colours: [Double] = []
            for shift in [-5.0, 0, 5] {
                let dsp = PitchLineDSP.inMode(0)
                let settings: [String: Double] = ["pitchline.scale": chromatic, "pitchline.songkey": 0, "pitchline.amount": 0,
                                                   "pitchline.formant": shift, "pitchline.range": 3]
                let y = aligned(runEffect(dsp, settings, input, sampleRate: fs), dsp.latencySamples)
                let a = Int(fs*0.35), b = Int(fs*0.65)
                func energy(_ hz: Double) -> Double {
                    var re = 0.0, im = 0.0
                    for i in a..<b {
                        let w = 0.5 - 0.5*cos(2*Double.pi*Double(i-a)/Double(b-a))
                        let phase = 2*Double.pi*hz*Double(i)/fs
                        re += w*Double(y[i])*cos(phase); im += w*Double(y[i])*sin(phase)
                    }
                    return re*re+im*im
                }
                let high = (1...harmonics.count).filter { 1000 < Double($0)*f0 && Double($0)*f0 < 1800 }.reduce(0.0) { $0+energy(Double($1)*f0) }
                let low = (1...harmonics.count).filter { Double($0)*f0 < 800 }.reduce(0.0) { $0+energy(Double($1)*f0) }
                colours.append(10*log10(high/max(1e-12,low)))
                // A formant-only shift must not change the period of the voice.
                let lag = Int((fs/f0).rounded()), end = b-lag
                var diff = 0.0, signal = 0.0
                for i in a..<end {
                    let x = Double(y[i]), z = Double(y[i+lag]); diff += (x-z)*(x-z); signal += x*x+z*z
                }
                let level = 10*log10(y[a..<b].reduce(0.0) { $0+Double($1)*Double($1) } / input[a..<b].reduce(0.0) { $0+Double($1)*Double($1) })
                require(y.allSatisfy(\.isFinite) && diff/max(signal,1e-12) < 0.03 && abs(level) < 3,
                        "formant shift \(shift), \(f0) Hz at \(fs): pitch mismatch \(diff/signal), level \(level)dB")
            }
            report("Formant \(Int(f0)) Hz @ \(Int(fs)): -5 / 0 / +5 high/low bands", colours.map { f($0,2) }.joined(separator: " / "))
            require(colours[0] + 1 < colours[1] && colours[1] + 1 < colours[2], "vocal formant moved incorrectly: \(colours)")
        }
    }
}

/// Re-enabling the formant stage after silence must not revive its old vowel.
/// Measured on the previous implementation: a stale filter produced peaks of
/// 0.595–0.623 despite the input remaining exactly zero.
func formantReenableRegression() {
    for mode in [0, 1, 2] {
        var values = PitchLine.ix.defaults
        values[PitchLine.amount] = 0; values[PitchLine.formant] = 12
        let dsp = PitchLineDSP.inMode(mode)
        dsp.prepare(sampleRate: rate, maximumFrames: block)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        var peak: Float = 0
        for part in 0..<300 {
            values[PitchLine.formantOn] = part < 100 || part >= 200 ? 1 : 0
            for j in 0..<block {
                let phase = 2 * Double.pi * 110 * Double(part * block + j) / rate
                l[j] = part < 100 ? Float(0.2*sin(8*phase) + 0.1*sin(phase) + 0.08*sin(20*phase)) : 0
                r[j] = l[j]
            }
            values.withUnsafeBufferPointer { p in
                dsp.process(StereoBlock(left: l, right: r, frames: block), KitValues(base: p.baseAddress!))
            }
            if part >= 200 { for j in 0..<block { peak = max(peak, abs(l[j]), abs(r[j])) } }
        }
        report("FORMANT re-enable on silence, mode \(mode) peak", "\(f(Double(peak),7))")
        require(peak == 0, "Re-enabled formant revived an old vowel on a silent input")
    }
}

let started = Date()
if let voice = ProcessInfo.processInfo.environment["PL_VOICE"] { voiceRun(voice); exit(0) }
if ProcessInfo.processInfo.environment["PL_FOCUSED"] == nil { run() }
wetAndTuneRegression()
wetRackRegression()
expressionAccuracyRegression()
vocalFormantRegression()
formantReenableRegression()
print(String(format: "audit took %.0f s", Date().timeIntervalSince(started)))
if failures.isEmpty { print("pitchline: all limits met") } else {
    print("pitchline: \(failures.count) limits missed")
    for m in failures { print("  FAIL " + m) }
}
exit(failures.isEmpty ? 0 : 1)
