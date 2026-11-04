// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import SwiftUI

// MARK: - Self-test: 500-series hardware behaviour, lamps and control motion (2026-11-04)
//
// Signals through the real modules in 128-frame blocks at 48 kHz, as the engine runs them.
// One check per behaviour that was fixed: the pitch modules' grain clicks, TUNE never
// correcting at the engine's block size, BRICK's ceiling, PRESS's RMS detector, the gates'
// hysteresis, GLUE's program-dependent AUTO release, GLUE's stepped knobs, and lamp colours
// taken from the art.

@MainActor extension SelfTest {
    /// Runs a module on a generated signal; returns the output and the gain reduction after
    /// each block.
    static func run500(_ m: ModuleBase, seconds: Double, _ signal: (Int) -> Float) -> (out: [Float], gr: [Float]) {
        let rate = 48_000.0, block = 128
        m.prepare(sampleRate: rate, maximumFrames: block)
        m.reset()
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        let total = Int(seconds * rate)
        var out: [Float] = [], gr: [Float] = []
        out.reserveCapacity(total)
        var n = 0
        while n < total {
            let k = min(block, total - n)
            for i in 0..<k { let x = signal(n + i); l[i] = x; r[i] = x }
            m.process(StereoBlock(left: l, right: r, frames: k))
            for i in 0..<k { out.append(l[i]) }
            gr.append(m.gainReductionDB)
            n += k
        }
        return (out, gr)
    }

    static func module500Regressions(_ check: (Bool, String) -> Void) {
        func sine(_ hz: Double, _ amp: Float) -> (Int) -> Float { { n in amp * Float(sin(2 * Double.pi * hz * Double(n) / 48_000)) } }
        /// Largest second difference: a click shows up as a spike far above a sine's own curvature.
        func roughness(_ x: [Float], from: Int) -> Float {
            var worst: Float = 0
            if x.count > from + 2 { for i in (from + 1)..<(x.count - 1) { worst = max(worst, abs(x[i + 1] - 2 * x[i] + x[i - 1])) } }
            return worst
        }
        /// Frequency from upward zero crossings over the last `seconds`.
        func frequency(_ x: [Float], lastSeconds: Double) -> Double {
            let start = max(1, x.count - Int(lastSeconds * 48_000))
            var first = -1, last = -1, count = 0
            for i in start..<x.count where x[i - 1] < 0 && x[i] >= 0 { if first < 0 { first = i }; last = i; count += 1 }
            guard count > 2, last > first else { return 0 }
            return Double(count - 1) * 48_000 / Double(last - first)
        }

        // NOTE / SHIFT / TUNE / VOXFORM: the grain crossfade silences each tap where it wraps.
        let note = NoteModule(descriptor: NoteModule.descriptor)
        note.setParameter("note.semitones", value: 5)
        let shifted = run500(note, seconds: 1, sine(220, 0.5)).out
        let rough = roughness(shifted, from: 4800)
        check(rough < 0.05, "R 500 PITCH: NOTE +5 st on a sine must be click-free (largest jump \(rough))")

        // TUNE corrects in the engine's 128-frame blocks (A4 + 39 cents → A4), hard tune at SPEED 0.
        let tune = TuneModule(descriptor: TuneModule.descriptor)
        tune.setParameter("tune.speed", value: 0)
        let tuned = run500(tune, seconds: 1.5, sine(450, 0.5)).out
        let f = frequency(tuned, lastSeconds: 0.5)
        check(f > 434 && f < 446, "R 500 TUNE: a 450 Hz note in C major must be pulled to A 440 (measured \(f) Hz)")

        // BRICK: nothing over the ceiling, and below it a straight wire.
        let brick = BrickModule(descriptor: BrickModule.descriptor)
        brick.setParameter("brick.ceiling", value: -1)
        let hot = run500(brick, seconds: 0.5, { n in n < 6000 ? sine(997, 0.1)(n) : sine(997, 2)(n) }).out
        let ceiling = Float(pow(10, -1.0 / 20))
        check((hot.map { abs($0) }.max() ?? 9) <= ceiling + 1e-4, "R 500 BRICK: output must never pass the ceiling")
        let quiet = run500(BrickModule(descriptor: BrickModule.descriptor), seconds: 0.3, sine(997, 0.25)).gr.last ?? 9
        check(quiet < 0.01, "R 500 BRICK: a signal under the ceiling must pass untouched (GR \(quiet) dB)")

        // PRESS reacts to loudness (RMS): a square wave is compressed more than a sine of the same peak.
        func pressGR(_ signal: @escaping (Int) -> Float) -> Float {
            let m = PressModule(descriptor: PressModule.descriptor)
            m.setParameter("press.input", value: 12)
            return run500(m, seconds: 0.6, signal).gr.last ?? 0
        }
        let sineGR = pressGR(sine(200, 0.5)), squareGR = pressGR { n in sin(2 * Double.pi * 200 * Double(n) / 48_000) >= 0 ? 0.5 : -0.5 }
        check(squareGR > sineGR + 1, "R 500 PRESS: RMS detection must squeeze a square harder than a sine of equal peak (\(squareGR) vs \(sineGR) dB)")

        // SILENCE: opens at THRESH, stays open 2 dB under it, closes well under it.
        func level(_ db: Double) -> Float { Float(pow(10, db / 20)) }
        let gate = SilenceModule(descriptor: SilenceModule.descriptor)
        let gated = run500(gate, seconds: 1.0) { n in
            let t = Double(n) / 48_000
            return sine(300, t < 0.3 ? level(-37) : (t < 0.6 ? level(-42) : level(-55)))(n)
        }.gr
        let blocksPerSecond = 48_000.0 / 128
        let atHover = gated[Int(0.55 * blocksPerSecond)], atEnd = gated[gated.count - 1]
        check(atHover < 1, "R 500 SILENCE: a note 2 dB under THRESH must keep the gate open (hysteresis; GR \(atHover) dB)")
        check(atEnd > 20, "R 500 SILENCE: well under THRESH the gate must close (GR \(atEnd) dB)")

        // GLUE AUTO: release stretches after a long hold.
        func glueRelease(hold: Double) -> Float {
            let m = GlueModule(descriptor: GlueModule.descriptor)
            m.setParameter("glue.threshold", value: -20)
            let gr = run500(m, seconds: hold + 0.5) { n in Double(n) < hold * 48_000 ? sine(1000, 0.5)(n) : 0 }.gr
            let end = Int(hold * blocksPerSecond) - 1
            return gr[end + Int(0.3 * blocksPerSecond)] / max(0.001, gr[end])
        }
        let shortHold = glueRelease(hold: 0.3), longHold = glueRelease(hold: 3)
        check(longHold > shortHold + 0.08, "R 500 GLUE: AUTO must release slower after a long hold (\(longHold) vs \(shortHold) left after 0.3 s)")

        // GLUE's ratio, attack and release knobs click between the hardware's positions.
        let glue = ApprovedFaces.layout(for: "danger.glue")
        let ratioKnob = glue?.knobs.first { $0.id == "glue.ratio" }
        check(ratioKnob?.detents == [1.5, 2, 4, 10], "R 500 GLUE: RATIO must have the 1.5 / 2 / 4 / 10 detents")
        if let spec = GlueModule.descriptor.parameters.first(where: { $0.id == "glue.ratio" }), let d = ratioKnob?.detents {
            check(FaceKnob.nearestDetent(d, to: 0.97, spec: spec) == 10 && FaceKnob.nearestDetent(d, to: 0, spec: spec) == 1.5,
                  "R 500 GLUE: turning RATIO must land on the nearest detent")
        }

        // Lamps light in the colour printed in the art.
        func tint(_ face: String, _ id: ParameterID) -> LampTint? {
            guard let layout = ApprovedFaces.layout(for: face), let b = layout.buttons.first(where: { $0.id == id }),
                  let img = ApprovedFaces.image(layout.image) else { return nil }
            return ApprovedFaces.sampleTint(image: img, rect: CGRect(x: b.x - b.w / 2, y: b.y - b.h / 2, width: b.w, height: b.h))
        }
        if let t = tint("danger.glow", "glow.in") { check(t.r >= t.g && t.g >= t.b, "R 500 LAMPS: GLOW's IN key must glow amber") }
        else { check(false, "R 500 LAMPS: GLOW's IN key colour must be read from the art") }
        if let t = tint("danger.tune", "tune.followkey") { check(t.b > t.r, "R 500 LAMPS: TUNE's SONG KEY LED must glow blue") }
        if let t = tint("danger.tuner", "tuner.mute") { check(t.r > t.b && t.r > t.g, "R 500 LAMPS: TUNER's MUTE lamp must glow red") }
        check(LampTint.amber.saturation > 0.5, "R 500 LAMPS: the default key lamp must be a saturated amber")
    }
}
