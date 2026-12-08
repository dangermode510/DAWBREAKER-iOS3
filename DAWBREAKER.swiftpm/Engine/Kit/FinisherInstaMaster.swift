// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Insta-Master: the whole song heard at once, FINISHER set from it
//
// The Master track's Insta-Master key (Model/Session+InstaMaster.swift) renders the song from bar 1
// to the Song End marker, faster than real time, with the master's FINISHER and everything after
// it left out, so what is measured is exactly what FINISHER receives. From that render:
//   TONE         the six ASSIST bands toward a balanced tilt for the CHARACTER (Finisher.settings),
//                or toward the loaded reference's tone when LOUDNESS TARGET is REFERENCE;
//   LOUDNESS     the LOUDNESS GAIN that lands on the target: FINISHER itself, with every page as
//                set, is run over the render and the gain moved until the song's integrated
//                loudness is on the target (a few passes, off the main thread), and the
//                MAXIMIZER's TARGET LUFS;
//   GLUE         kept as set, except with a reference, where it is chosen so the song moves like
//                the reference (Finisher.match).
// Every setting stays editable on the ASSIST and MAXIMIZER pages; one undo puts them all back.

extension Finisher {
    /// What a render of the song measures.
    struct Heard {
        var spectrum: [Double]
        var envelope: Envelope
        var dynamics: Dynamics
    }

    /// Measures a decoded render (any thread but the audio thread).
    static func hear(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, sampleRate: Double) -> Heard {
        let spectrum = MirrorEQ.spectrum(left: left, right: right, frames: frames, sampleRate: sampleRate)
        let envelope = Finisher.envelope(left: left, right: right, frames: frames, sampleRate: sampleRate)
        return Heard(spectrum: spectrum, envelope: envelope, dynamics: dynamics(of: envelope))
    }

    /// FINISHER's settings for a heard song.
    struct InstaMaster: Equatable {
        var eq: [Double]
        var gain: Double
        /// INPUT: raised only for a song too quiet for LOUDNESS GAIN's 24 dB alone.
        var input: Double
        /// Set only when a reference picked it; otherwise GLUE stays where it is.
        var glue: Double?
        /// The integrated loudness FINISHER gives the song with these settings (measured by
        /// running FINISHER over the render, not estimated).
        var landsLUFS: Double
        /// The loudness it aims at.
        var aimLUFS: Double
        /// True when the settings follow a loaded reference.
        var matched: Bool
    }

    /// The settings for a song (`left`/`right`: the render FINISHER receives; `heard`: its
    /// measurements). `values`: FINISHER's settings as they are now, every page, so the loudness
    /// is landed through the DYNAMICS, EXCITER, IMAGER and MAXIMIZER as the user has set them.
    /// REFERENCE without a reference aims at −14 LUFS. Nil when the song is silent or too short.
    /// Any thread but the audio thread; runs FINISHER over the song a few times.
    static func instaMaster(_ heard: Heard, values: [Double], left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int,
                            sampleRate: Double, referenceSpectrum: [Double]? = nil, reference: Dynamics? = nil) -> InstaMaster? {
        guard heard.dynamics.lufs > -70, heard.envelope.count >= 40, values.count == params.count else { return nil }
        let character = Int(values[self.character].rounded()), target = Int(values[self.target].rounded())
        let ceiling = values[self.ceiling], amount = values[eqAmount] / 100
        var eq: [Double], glue: Double?, guess: Double, aim: Double
        if target == referenceTarget, let referenceSpectrum, let reference,
           let m = match(heardSpectrum: heard.spectrum, heard: heard.envelope, referenceSpectrum: referenceSpectrum, reference: reference,
                         ceilingDB: ceiling, eqAmount: amount) {
            eq = m.eq; glue = m.glue; guess = m.gain; aim = reference.lufs
        } else {
            eq = settings(spectrum: heard.spectrum, integratedLUFS: heard.dynamics.lufs, character: character, target: target).eq
            glue = nil
            aim = target >= 0 && target < targetLUFS.count ? targetLUFS[target] : -14
            guess = gainLanding(heard.envelope, on: aim, glue: values[self.glue], ceilingDB: ceiling,
                                eqLoudnessDB: eqLoudnessDB(spectrum: heard.spectrum, eq: eq.map { $0 * amount })).gain
        }
        var v = values
        for i in 0..<6 { v[eq1 + i] = eq[i] }
        if let glue { v[self.glue] = glue }
        v[FinisherSuite.targetLUFS] = min(max(aim, -24), -5)
        v[FinisherSuite.assistOn] = 1; v[FinisherSuite.maxOn] = 1; v[power] = 1
        // What the master plays, not LISTEN or the bypass comparison.
        v[analyze] = 0; v[FinisherSuite.gainMatch] = 0
        let settled = v, input = values[FinisherSuite.input]
        // Past LOUDNESS GAIN's 24 dB the rest goes on INPUT (a very quiet mix).
        func split(_ g: Double) -> (gain: Double, input: Double) { (min(g, 24), min(input + max(0, g - 24), 24)) }
        func lands(_ g: Double) -> Double {
            var w = settled
            (w[gain], w[FinisherSuite.input]) = split(g)
            return loudness(through: w, left: left, right: right, frames: frames, sampleRate: sampleRate)
        }
        let land = landGain(from: guess, on: aim, top: 24 + max(0, 24 - input), lands)
        let set = split(land.gain)
        return InstaMaster(eq: eq, gain: set.gain, input: set.input, glue: glue, landsLUFS: land.lufs, aimLUFS: aim,
                           matched: glue != nil)
    }

    /// The gain (0…`top` dB, 0.1 dB steps) whose `lands` is nearest `aim`, from `guess`, by
    /// secant steps (loudness rises with gain, less than 1:1 once the limiter works). Never turns a
    /// song down: one that already lands at or over `aim` with no gain gets none.
    static func landGain(from guess: Double, on aim: Double, top: Double = 24, _ lands: (Double) -> Double) -> (gain: Double, lufs: Double) {
        func clamp(_ g: Double) -> Double { (min(max(g, 0), top) * 10).rounded() / 10 }
        var tried: [(gain: Double, lufs: Double)] = []
        func at(_ g: Double) -> (gain: Double, lufs: Double) {
            if let t = tried.first(where: { $0.gain == g }) { return t }
            let t = (g, lands(g)); tried.append(t); return t
        }
        var a = at(clamp(guess))
        if abs(a.lufs - aim) > 0.2 {
            var b = at(clamp(a.gain + aim - a.lufs))
            for _ in 0..<5 where abs(b.lufs - aim) > 0.2 && b.gain != a.gain {
                let slope = (b.lufs - a.lufs) / (b.gain - a.gain)
                guard slope > 0.02 else { break }
                let next = at(clamp(b.gain + (aim - b.lufs) / slope))
                if next.gain == b.gain { break }
                a = b; b = next
            }
        }
        let zero = tried.contains { $0.gain == 0 } ? at(0) : nil
        if let zero, zero.lufs >= aim { return zero }
        return tried.min { abs($0.lufs - aim) < abs($1.lufs - aim) }!
    }

    /// The integrated loudness (BS.1770 gated) of a song run through a fresh FINISHER with
    /// `values`. Streams in 512-frame blocks: memory stays flat whatever the song's length.
    static func loudness(through values: [Double], left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, sampleRate: Double) -> Double {
        let block = 512
        let dsp = FinisherDSP()
        dsp.prepare(sampleRate: sampleRate, maximumFrames: block)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        var kl = KitKWeight(), kr = KitKWeight()
        kl.set(sampleRate: sampleRate); kr.set(sampleRate: sampleRate)
        var steps = KitLoudnessBlocks()
        steps.subFrames = max(1, Int((sampleRate * 0.1).rounded()))
        var blocks: [Double] = []
        blocks.reserveCapacity(frames / steps.subFrames + 1)
        // FINISHER's look-ahead: the last of the song is flushed out with silence.
        let total = frames + dsp.latencySamples
        var at = 0
        values.withUnsafeBufferPointer { vp in
            let kv = KitValues(base: vp.baseAddress!)
            while at < total {
                let n = min(block, total - at)
                for i in 0..<n {
                    let j = at + i
                    l[i] = j < frames ? left[j] : 0; r[i] = j < frames ? right[j] : 0
                }
                dsp.process(StereoBlock(left: l, right: r, frames: n), kv)
                for i in 0..<n {
                    let a = Double(kl.process(l[i])), b = Double(kr.process(r[i]))
                    if let m = steps.add(a * a + b * b), steps.filled == 4 { blocks.append(m) }
                }
                at += n
            }
        }
        return integrated(blocks)
    }

    /// The LOUDNESS GAIN FINISHER's step model says lands on `aim` (a first guess for `landGain`),
    /// through GLUE and the limiter at CEILING, by halving. 0 for a song already that loud.
    static func gainLanding(_ e: Envelope, on aim: Double, glue: Double, ceilingDB: Double, eqLoudnessDB: Double) -> (gain: Double, dynamics: Dynamics) {
        func at(_ g: Double) -> Dynamics { measure(e, glue: glue, gainDB: g, ceilingDB: ceilingDB, eqLoudnessDB: eqLoudnessDB) }
        if at(0).lufs >= aim { return (0, at(0)) }
        var lo = 0.0, hi = 24.0
        for _ in 0..<14 {
            let mid = (lo + hi) / 2
            if at(mid).lufs < aim { lo = mid } else { hi = mid }
        }
        let g = min(24, ((lo + hi) / 2 * 2).rounded() / 2)
        return (g, at(g))
    }
}
