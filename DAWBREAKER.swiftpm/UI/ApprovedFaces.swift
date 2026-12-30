// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Approved faceplates, locked 1:1
//
// The sixteen modules with approved art draw their printed panel (Resources/FXFaces, cut from
// the four approved sheets; meter needles inpainted out so live ones can move) and put live
// controls exactly where the printed ones are:
//   knob     — the printed cap is cut out in a circle and rotated by the value change, so the
//              cap, its pointer and its knurling are the original art; the scale stays fixed
//   button   — lit / unlit is a glow or a shade over the printed key
//   slider   — the printed cap is cut out and moved along its slot
//   toggle   — the printed bat lever and its nut are cut out in a circle and swung to the
//              side of the printed label for the value (GLOW's COMP / LIMIT)
//   needle   — a live needle swings from the meter's pivot (printed needle removed)
//   pointer  — a live marker on a printed scale (decay time)
//   leds/lcd — drawn into the printed windows from telemetry
// Every control binds to the module's ParameterID through the session, like every other knob.

struct FaceKnob {
    let id: ParameterID; let x: CGFloat; let y: CGFloat; let r: CGFloat; var printed: Double = 0.5
    /// Measured angle of the printed pointer (degrees, 0 = up, clockwise). When set, the cap
    /// turns to (value angle − printed angle): continuous knobs sweep −135…+135, selectors
    /// land on `stops` (their printed choices) or spread evenly over the same sweep.
    var angle: Double? = nil
    var stops: [Double]? = nil
    /// A tempo SYNC key beside the knob (ECHO / TAPE ECHO TIME, MOTION RATE, FLANGE RATE). While
    /// the key is lit the knob keeps working, as on hardware delays: it picks the note value.
    var sync: FaceSync? = nil
    /// Hardware detents (in the parameter's own units): the knob clicks between these values
    /// only, like the stepped switches on a console bus compressor.
    var detents: [Double]? = nil
}

enum FaceSync {
    /// The SYNC key holds a stepped note value (0 = FREE): while synced, turning the knob
    /// walks that parameter's note values (1 … last).
    case steps(ParameterID)
    /// The SYNC key is an on / off toggle: the knob keeps its own value, and the module reads
    /// a note value from where it sits (`names`, evenly over the travel).
    case toggle(ParameterID, names: [String])

    var id: ParameterID { switch self { case .steps(let id): return id; case .toggle(let id, _): return id } }
}
struct FaceButton {
    let id: ParameterID; let x: CGFloat; let y: CGFloat; let w: CGFloat; let h: CGFloat; var value: Double = 1; var printedLit = false
    /// The light colour, when the art doesn't print the key lit (a red BYPASS cap glows red).
    var tint: LampTint? = nil
    /// A sync switch on a stepped parameter: lit when the value isn't 0 (FREE); a tap goes
    /// between 0 and this step.
    var onStep: Int? = nil
    /// Lit while the parameter is OFF (a lit power key on a BYPASS parameter).
    var invert = false
    /// A key that steps a stepped parameter by this much each press (wrapping), never lit.
    var stepBy: Int? = nil
    /// A momentary TAP key: each press flips the parameter (the module times the presses); it
    /// only travels, never stays lit.
    var tap = false
    /// A key that opens the Files picker for an impulse response (CONVEROOM's IR LOAD); lit
    /// while the slot plays one. The other keys on the same parameter go back to the built-in
    /// rooms when pressed with one loaded.
    var opensImpulse = false
}
/// A printed bat-lever toggle on a stepped parameter. The circle (nut, bat and ball) is cut
/// out of the art and turned about its centre; `angles` is the turn for each step from the
/// printed position (degrees, clockwise). A tap goes to the next step; a sideways drag picks
/// the side it is pushed toward (left = first step).
struct FaceToggle {
    let id: ParameterID; let x: CGFloat; let y: CGFloat; let r: CGFloat
    var angles: [Double] = []
    /// Soft edge of the cut-out, as a fraction of `r`, so the turned circle blends into the panel.
    var feather: CGFloat = 0.12
    /// Instead of turning: where the lever sits for each step, along the line it throws on
    /// (`axis`). A printed lever is flipped over its nut to the other end of the throw, and a
    /// 3-position centre is the lever pointing straight out (FaceToggleLeverView).
    var poses: [FaceTogglePose]? = nil
    var axis: FaceAxis = .vertical
    /// Which end of the line the printed lever points to: −1 up / left, +1 down / right.
    var printedToward: Double = -1
    /// One of a row of levers on the same stepped parameter (a radio row: SLOW / FAST / STOP):
    /// this lever is thrown (its second pose) while the parameter is on this step, and a tap
    /// selects it.
    var radio: Int? = nil
}
enum FaceAxis { case vertical, horizontal }
enum FaceTogglePose: Equatable {
    /// As printed.
    case printed
    /// Thrown to the other end of its line (the printed lever mirrored over the nut).
    case flipped
    /// Centre of a 3-position switch: the lever points straight out of the panel.
    case centre
    /// A lever drawn over a printed straight-out one, leaning this way (degrees, 0 = up, clockwise).
    case lean(Double)
}
struct FaceSlider { let id: ParameterID; let x: CGFloat; let y0: CGFloat; let y1: CGFloat; let capW: CGFloat; let capH: CGFloat; let printedY: CGFloat
    /// While this stepped parameter is on this step the cap shows the module's readout (0…1)
    /// instead (WAH in AUTO: the pedal is rocked by the envelope) and can't be dragged.
    var follow: (id: ParameterID, step: Int)? = nil
}
struct FaceNeedle {
    enum Source { case gainReduction(maxDB: Double), outputVU, outputLevel(minDB: Double, maxDB: Double), pitch, pitchCents
        /// The module's own readout in dB on a VU law (OVER's DRIVE meter: how hard the stage is driven).
        case readoutVU
        /// Output in VU (0 VU = -18 dBFS sine, `VUBallistics`) on a scale whose top mark is
        /// `top` VU (−20 … +3, … +6, … +10 scales).
        case vu(top: Double)
        /// The module's readout as a linear peak, in VU like `vu` (a PRE AMP's INPUT VU).
        case readoutPeakVU(top: Double)
        /// One channel's output (AUTO PAN's LEFT and RIGHT meters).
        case channel(right: Bool, minDB: Double, maxDB: Double)
        /// Gain reduction on a printed 20 · 10 · 7 · 5 · 3 · 1 · 0 scale (low = 0 dB end).
        case gainReductionVU
        /// Gain reduction on an ordinary VU scale whose top mark is `top` dB, as an optical leveller shows it
        /// with METER at GR: 0 VU with no reduction, falling 1 dB on the scale per dB of reduction.
        case gainReductionOnVU(top: Double)
        /// The module's readout, linear from `lo` (low end) to `hi` (an LFO's phase, an envelope).
        case readout(lo: Double, hi: Double) }
    let pivot: CGPoint; let low: CGPoint; let high: CGPoint; let source: Source; var color: Color = Color(red: 0.12, green: 0.1, blue: 0.08)
    /// The meter window (normalized): the needle is only drawn inside it.
    var clip: CGRect? = nil
    /// Shown only while this stepped parameter is on this step (BLACK 76's METER GR / OUT keys).
    var showWhen: (id: ParameterID, step: Int)? = nil
    /// The printed scale, measured off the art: each labelled mark's value (in the source's
    /// units, see `FaceNeedleView.reading`) and the needle angle that points at it (degrees,
    /// clockwise from straight up, about `pivot`). Filled in by `NeedleScales`; when empty the
    /// needle sweeps `low` … `high` by the source's law.
    var marks: [(value: Double, degrees: Double)] = []
}
struct FacePointer { let y0: CGFloat; let y1: CGFloat; let x0: CGFloat; let x1: CGFloat; let lo: Double; let hi: Double }

/// A printed mechanism that turns: tape-echo spools and rollers, REEL's two reels.
struct FaceRotor {
    enum Kind { case tapeEchoSpool, tapeEchoRoller, reelSupply, reelTakeUp
        /// PHONOGRAPH's record at its RPM; TAPE CASSETTE's two hubs.
        case phonoRecord, cassetteSupply, cassetteTakeUp
        /// Spools and pinch roller whose speed is the module's readout (TAPE ECHO: tape speed,
        /// 1 = the 375 ms speed); ROTARY SPEAKER's drum turning at the readout's horn Hz.
        case readoutSpool, readoutRoller, rotaryDrum }
    let center: CGPoint; let r: CGFloat; let kind: Kind
}

/// Live displays drawn into the 500-series art.
enum FaceExtra {
    case gateLamp(CGPoint, r: CGFloat)                                 // SILENCE
    case steps([CGPoint], lit: CGPoint, unlit: CGPoint, size: CGFloat)  // PULSE FX: 16 keys
    case noteWindow(CGRect, dark: Bool)                                 // TUNE (dark glass) / TUNER (cream window)
    case scope(CGRect)                                                  // SCOPE graticule
    case rotors([FaceRotor])
    case vinyl(image: String, center: CGPoint, r: CGFloat)              // REEL in VINYL mode
    case modScope(CGRect)                                               // AM MODULATION's carrier screen
    case lcdText(CGRect, tint: LampTint)                                // a readout over printed ghost digits
    // The new lineup, part two (FaceExtras2.swift).
    case lcdFormat(CGRect, tint: LampTint, format: String)              // the readout, formatted (DIGITAL DELAY's ms)
    case algoLCD(CGRect, tint: LampTint, id: ParameterID)               // DIGITAL REVERB: algorithm name and decay
    case paramText(CGRect, tint: LampTint, id: ParameterID)             // a stepped parameter's name (CONVEROOM's room)
    case vowelLetter(CGRect, tint: LampTint)                            // FILTER FORMANT: the vowel sounding
    case readoutKeys([CGRect], tint: LampTint)                          // keys lit by the readout (A E I O U)
    case stepLEDs([CGPoint], d: CGFloat)                                // SLICER: the step playing
    case fmScope(CGRect)                                                // FM MODULATION's screen
    case reverseScope(CGRect)                                           // REVERSE: the play head running backwards
    case reflectionScope(CGRect)                                        // DIRECT: the two reflections
    case correlationBar(CGRect)                                         // STEREO IMAGER
    case rotaryHorn(CGRect)                                             // ROTARY SPEAKER: the horn turning in its window
    case shake(CGRect, amount: CGFloat)                                 // SPRING REVERB: the springs shaking
}

struct FaceLayout {
    let image: String
    let size: CGSize
    var knobs: [FaceKnob] = []
    var buttons: [FaceButton] = []
    var sliders: [FaceSlider] = []
    var toggles: [FaceToggle] = []
    var needles: [FaceNeedle] = []
    var pointer: FacePointer? = nil
    var ledColumn: CGRect? = nil            // gain reduction LEDs (normalized rect)
    var lcd: CGRect? = nil                   // numeric readout window
    var lamps: [(CGPoint, ParameterID?)] = []  // small LEDs: lit by a toggle, or by activity when nil
    /// Rate LEDs that blink with the module's LFO (its readout, −1 … 1), e.g. SWEEP.
    var lfoLamps: [CGPoint] = []
    var extras: [FaceExtra] = []
    /// The new lineup: the same panel with everything lit (lit LED segments are cut from it).
    var litImage: String? = nil
    var ledArts: [FaceLEDArt] = []
    var lampSpecs: [FaceLampSpec] = []

    static func n(_ px: CGFloat, _ py: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGPoint { CGPoint(x: px / w, y: py / h) }
}

enum ApprovedFaces {
    static func layout(for typeID: String) -> FaceLayout? { (Series500Skin.enabled ? packFaces[typeID] : nil) ?? newLineup[typeID] ?? newLineup2[typeID] ?? all[typeID] ?? series500[typeID] }

    static let all: [String: FaceLayout] = {
        var m: [String: FaceLayout] = [:]
        let B: CGFloat = 0.11   // common small-button size helpers are given per face below

        m["danger.desk"] = FaceLayout(image: "fxface_desk", size: CGSize(width: 353, height: 915),
            knobs: [FaceKnob(id: "desk.trim", x: 0.136, y: 0.162, r: 0.074),
                    FaceKnob(id: "desk.hpf", x: 0.487, y: 0.169, r: 0.052, printed: 0.35), FaceKnob(id: "desk.lpf", x: 0.82, y: 0.169, r: 0.052, printed: 0.6),
                    FaceKnob(id: "desk.hf.gain", x: 0.272, y: 0.277, r: 0.052), FaceKnob(id: "desk.hf.freq", x: 0.584, y: 0.28, r: 0.052, printed: 0.55),
                    FaceKnob(id: "desk.hmf.gain", x: 0.272, y: 0.374, r: 0.052), FaceKnob(id: "desk.hmf.freq", x: 0.584, y: 0.378, r: 0.052, printed: 0.6),
                    FaceKnob(id: "desk.lmf.gain", x: 0.272, y: 0.472, r: 0.052), FaceKnob(id: "desk.lmf.freq", x: 0.584, y: 0.477, r: 0.052, printed: 0.6),
                    FaceKnob(id: "desk.lf.gain", x: 0.272, y: 0.568, r: 0.052), FaceKnob(id: "desk.lf.freq", x: 0.584, y: 0.574, r: 0.052, printed: 0.6),
                    FaceKnob(id: "desk.gate.thresh", x: 0.292, y: 0.681, r: 0.052, printed: 0.45), FaceKnob(id: "desk.gate.range", x: 0.516, y: 0.681, r: 0.052, printed: 0.45),
                    FaceKnob(id: "desk.comp.thresh", x: 0.136, y: 0.82, r: 0.052, printed: 0.4), FaceKnob(id: "desk.comp.ratio", x: 0.331, y: 0.828, r: 0.04),
                    FaceKnob(id: "desk.comp.attack", x: 0.518, y: 0.822, r: 0.046), FaceKnob(id: "desk.comp.release", x: 0.717, y: 0.822, r: 0.046),
                    FaceKnob(id: "desk.output", x: 0.317, y: 0.931, r: 0.064)],
            buttons: [FaceButton(id: "desk.hf.q", x: 0.90, y: 0.286, w: 0.062, h: 0.024), FaceButton(id: "desk.hmf.q", x: 0.90, y: 0.385, w: 0.062, h: 0.024),
                      FaceButton(id: "desk.lmf.q", x: 0.90, y: 0.482, w: 0.062, h: 0.024), FaceButton(id: "desk.lf.q", x: 0.90, y: 0.579, w: 0.062, h: 0.024),
                      FaceButton(id: "desk.gate.in", x: 0.788, y: 0.683, w: 0.085, h: 0.033), FaceButton(id: "desk.comp.in", x: 0.895, y: 0.817, w: 0.085, h: 0.033)],
            sliders: [FaceSlider(id: "desk.level", x: 0.75, y0: 0.898, y1: 0.966, capW: 0.11, capH: 0.042, printedY: 0.931)],
            lamps: [(FaceLayout.n(15, 588, 353, 915), "desk.gate.in"), (FaceLayout.n(15, 690, 353, 915), "desk.comp.in")])

        m["danger.glue"] = FaceLayout(image: "fxface_glue", size: CGSize(width: 281, height: 915),
            knobs: [FaceKnob(id: "glue.threshold", x: 0.256, y: 0.402, r: 0.093), FaceKnob(id: "glue.ratio", x: 0.73, y: 0.402, r: 0.093, printed: 0.55, detents: [1.5, 2, 4, 10]),
                    // Stepped like the console bus compressor's rotary switches.
                    FaceKnob(id: "glue.attack", x: 0.256, y: 0.574, r: 0.093, detents: [0.1, 0.3, 1, 3, 10, 30]),
                    FaceKnob(id: "glue.release", x: 0.73, y: 0.574, r: 0.093, detents: [0.1, 0.3, 0.6, 1.2, 3]),
                    FaceKnob(id: "glue.schpf", x: 0.256, y: 0.745, r: 0.093, printed: 0.4), FaceKnob(id: "glue.makeup", x: 0.73, y: 0.745, r: 0.093, printed: 0.35),
                    FaceKnob(id: "glue.mix", x: 0.292, y: 0.903, r: 0.093)],
            buttons: [FaceButton(id: "glue.in", x: 0.744, y: 0.87, w: 0.164, h: 0.039, printedLit: true), FaceButton(id: "glue.auto", x: 0.744, y: 0.934, w: 0.164, h: 0.039)],
            needles: [FaceNeedle(pivot: FaceLayout.n(183, 262, 281, 915), low: FaceLayout.n(68, 178, 281, 915), high: FaceLayout.n(219, 181, 281, 915), source: .gainReduction(maxDB: 20))])

        m["danger.fast"] = FaceLayout(image: "fxface_fast", size: CGSize(width: 308, height: 915),
            knobs: [FaceKnob(id: "fast.input", x: 0.26, y: 0.421, r: 0.123), FaceKnob(id: "fast.output", x: 0.74, y: 0.421, r: 0.123),
                    FaceKnob(id: "fast.attack", x: 0.244, y: 0.615, r: 0.078), FaceKnob(id: "fast.release", x: 0.74, y: 0.615, r: 0.078),
                    FaceKnob(id: "fast.hpf", x: 0.455, y: 0.914, r: 0.072), FaceKnob(id: "fast.mix", x: 0.77, y: 0.914, r: 0.072)],
            buttons: [FaceButton(id: "fast.ratio", x: 0.195, y: 0.752, w: 0.15, h: 0.044, value: 0, printedLit: true), FaceButton(id: "fast.ratio", x: 0.403, y: 0.752, w: 0.15, h: 0.044, value: 1),
                      FaceButton(id: "fast.ratio", x: 0.61, y: 0.752, w: 0.15, h: 0.044, value: 2), FaceButton(id: "fast.ratio", x: 0.812, y: 0.752, w: 0.15, h: 0.044, value: 3),
                      FaceButton(id: "fast.in", x: 0.162, y: 0.877, w: 0.15, h: 0.044, printedLit: true)],
            needles: [FaceNeedle(pivot: FaceLayout.n(195, 266, 308, 915), low: FaceLayout.n(76, 182, 308, 915), high: FaceLayout.n(231, 184, 308, 915), source: .gainReduction(maxDB: 20))])

        m["danger.glow"] = FaceLayout(image: "fxface_glow", size: CGSize(width: 307, height: 915),
            knobs: [FaceKnob(id: "glow.peak", x: 0.27, y: 0.508, r: 0.15, printed: 0.62), FaceKnob(id: "glow.gain", x: 0.743, y: 0.508, r: 0.15, printed: 0.62),
                    FaceKnob(id: "glow.mix", x: 0.319, y: 0.891, r: 0.11)],
            buttons: [FaceButton(id: "glow.in", x: 0.743, y: 0.878, w: 0.163, h: 0.048, printedLit: true)],
            // MODE: the printed bat leans toward LIMIT, so LIMIT is the art as printed and COMP
            // swings it 50° to lean the same amount toward COMP (centre 150.5, 645 of 307 × 915).
            toggles: [FaceToggle(id: "glow.mode", x: 150.5 / 307, y: 645.0 / 915, r: 32.0 / 307, angles: [50, 0])],
            needles: [FaceNeedle(pivot: FaceLayout.n(191, 287, 307, 915), low: FaceLayout.n(77, 200, 307, 915), high: FaceLayout.n(233, 200, 307, 915), source: .gainReduction(maxDB: 20))])

        m["danger.sculpt"] = FaceLayout(image: "fxface_sculpt", size: CGSize(width: 330, height: 862),
            knobs: [FaceKnob(id: "sculpt.input", x: 0.227, y: 0.191, r: 0.127), FaceKnob(id: "sculpt.output", x: 0.758, y: 0.186, r: 0.127),
                    FaceKnob(id: "sculpt.hf.freq", x: 0.409, y: 0.4, r: 0.103), FaceKnob(id: "sculpt.hf.gain", x: 0.782, y: 0.4, r: 0.097),
                    FaceKnob(id: "sculpt.hm.freq", x: 0.409, y: 0.566, r: 0.103), FaceKnob(id: "sculpt.hm.gain", x: 0.782, y: 0.566, r: 0.097),
                    FaceKnob(id: "sculpt.lm.freq", x: 0.409, y: 0.731, r: 0.103), FaceKnob(id: "sculpt.lm.gain", x: 0.782, y: 0.731, r: 0.097),
                    FaceKnob(id: "sculpt.lf.freq", x: 0.409, y: 0.899, r: 0.103), FaceKnob(id: "sculpt.lf.gain", x: 0.782, y: 0.899, r: 0.097)],
            buttons: [FaceButton(id: "sculpt.hf.shelf", x: 0.115, y: 0.427, w: 0.121, h: 0.039), FaceButton(id: "sculpt.hm.bell", x: 0.115, y: 0.592, w: 0.121, h: 0.039),
                      FaceButton(id: "sculpt.lm.bell", x: 0.115, y: 0.756, w: 0.121, h: 0.039), FaceButton(id: "sculpt.lf.shelf", x: 0.115, y: 0.922, w: 0.121, h: 0.039)])

        m["danger.press"] = FaceLayout(image: "fxface_press", size: CGSize(width: 300, height: 862),
            knobs: [FaceKnob(id: "press.input", x: 0.493, y: 0.354, r: 0.167), FaceKnob(id: "press.output", x: 0.493, y: 0.545, r: 0.167),
                    FaceKnob(id: "press.attack", x: 0.267, y: 0.713, r: 0.073, printed: 0.62), FaceKnob(id: "press.release", x: 0.707, y: 0.713, r: 0.073),
                    FaceKnob(id: "press.mix", x: 0.493, y: 0.922, r: 0.087)],
            buttons: [FaceButton(id: "press.ratio", x: 0.193, y: 0.827, w: 0.133, h: 0.037, value: 0), FaceButton(id: "press.ratio", x: 0.383, y: 0.827, w: 0.133, h: 0.037, value: 1),
                      FaceButton(id: "press.ratio", x: 0.593, y: 0.827, w: 0.133, h: 0.037, value: 2), FaceButton(id: "press.ratio", x: 0.793, y: 0.827, w: 0.133, h: 0.037, value: 3)],
            needles: [FaceNeedle(pivot: FaceLayout.n(166, 222, 300, 862), low: FaceLayout.n(190, 129, 300, 862), high: FaceLayout.n(61, 161, 300, 862), source: .gainReductionVU)])

        m["danger.sibil"] = FaceLayout(image: "fxface_sibil", size: CGSize(width: 278, height: 862),
            knobs: [FaceKnob(id: "sibil.frequency", x: 0.665, y: 0.223, r: 0.158, printed: 0.38), FaceKnob(id: "sibil.threshold", x: 0.665, y: 0.47, r: 0.158, printed: 0.38),
                    FaceKnob(id: "sibil.range", x: 0.522, y: 0.696, r: 0.158)],
            buttons: [FaceButton(id: "sibil.listen", x: 0.317, y: 0.862, w: 0.187, h: 0.06, printedLit: true), FaceButton(id: "sibil.split", x: 0.70, y: 0.862, w: 0.187, h: 0.06)],
            ledColumn: CGRect(x: 0.13, y: 0.165, width: 0.06, height: 0.235))

        m["danger.space"] = FaceLayout(image: "fxface_space", size: CGSize(width: 308, height: 862),
            knobs: [FaceKnob(id: "space.size", x: 0.227, y: 0.325, r: 0.13, printed: 0.4), FaceKnob(id: "space.decay", x: 0.714, y: 0.325, r: 0.13, printed: 0.4),
                    FaceKnob(id: "space.predelay", x: 0.227, y: 0.51, r: 0.13, printed: 0.4), FaceKnob(id: "space.damp", x: 0.714, y: 0.51, r: 0.13, printed: 0.4),
                    FaceKnob(id: "space.width", x: 0.227, y: 0.70, r: 0.13, printed: 0.4), FaceKnob(id: "space.mix", x: 0.714, y: 0.70, r: 0.13, printed: 0.4)],
            buttons: [FaceButton(id: "space.type", x: 0.20, y: 0.899, w: 0.175, h: 0.058, value: 0, printedLit: true), FaceButton(id: "space.type", x: 0.48, y: 0.899, w: 0.175, h: 0.058, value: 1),
                      FaceButton(id: "space.type", x: 0.747, y: 0.899, w: 0.175, h: 0.058, value: 2)],
            pointer: FacePointer(y0: 0.148, y1: 0.188, x0: 0.162, x1: 0.82, lo: 0.2, hi: 10))

        m["danger.follow"] = FaceLayout(image: "fxface_follow", size: CGSize(width: 322, height: 876),
            knobs: [FaceKnob(id: "follow.cutoff", x: 0.273, y: 0.234, r: 0.143), FaceKnob(id: "follow.resonance", x: 0.739, y: 0.234, r: 0.143),
                    FaceKnob(id: "follow.depth", x: 0.264, y: 0.432, r: 0.13), FaceKnob(id: "follow.attack", x: 0.739, y: 0.432, r: 0.13),
                    FaceKnob(id: "follow.release", x: 0.273, y: 0.619, r: 0.13), FaceKnob(id: "follow.input", x: 0.273, y: 0.842, r: 0.13),
                    FaceKnob(id: "follow.output", x: 0.73, y: 0.842, r: 0.13)],
            buttons: [FaceButton(id: "follow.type", x: 0.584, y: 0.63, w: 0.112, h: 0.041, value: 0), FaceButton(id: "follow.type", x: 0.733, y: 0.63, w: 0.112, h: 0.041, value: 1, printedLit: true),
                      FaceButton(id: "follow.type", x: 0.882, y: 0.63, w: 0.112, h: 0.041, value: 2)])

        m["danger.vowel"] = FaceLayout(image: "fxface_vowel", size: CGSize(width: 303, height: 876),
            knobs: [FaceKnob(id: "vowel.morph", x: 0.502, y: 0.26, r: 0.218), FaceKnob(id: "vowel.resonance", x: 0.251, y: 0.47, r: 0.119),
                    FaceKnob(id: "vowel.shift", x: 0.72, y: 0.47, r: 0.119), FaceKnob(id: "vowel.env", x: 0.251, y: 0.66, r: 0.119, printed: 0.5),
                    FaceKnob(id: "vowel.attack", x: 0.72, y: 0.66, r: 0.119), FaceKnob(id: "vowel.mix", x: 0.218, y: 0.85, r: 0.106),
                    FaceKnob(id: "vowel.input", x: 0.548, y: 0.854, r: 0.079), FaceKnob(id: "vowel.output", x: 0.812, y: 0.854, r: 0.079)])

        m["danger.crush"] = FaceLayout(image: "fxface_crush", size: CGSize(width: 302, height: 876),
            knobs: [FaceKnob(id: "crush.bits", x: 0.258, y: 0.234, r: 0.146), FaceKnob(id: "crush.rate", x: 0.755, y: 0.234, r: 0.146),
                    FaceKnob(id: "crush.drive", x: 0.252, y: 0.447, r: 0.146), FaceKnob(id: "crush.mix", x: 0.748, y: 0.447, r: 0.146),
                    FaceKnob(id: "crush.lowpass", x: 0.265, y: 0.668, r: 0.146)],
            buttons: [FaceButton(id: "crush.mode", x: 0.159, y: 0.868, w: 0.132, h: 0.041, value: 0), FaceButton(id: "crush.mode", x: 0.358, y: 0.868, w: 0.132, h: 0.041, value: 1, printedLit: true),
                      FaceButton(id: "crush.antialias", x: 0.649, y: 0.868, w: 0.132, h: 0.041, value: 0), FaceButton(id: "crush.antialias", x: 0.828, y: 0.868, w: 0.132, h: 0.041, value: 1, printedLit: true)],
            lcd: CGRect(x: 0.596, y: 0.648, width: 0.272, height: 0.046))

        m["danger.over"] = FaceLayout(image: "fxface_over", size: CGSize(width: 309, height: 876),
            knobs: [FaceKnob(id: "over.drive", x: 0.495, y: 0.226, r: 0.2), FaceKnob(id: "over.tone", x: 0.269, y: 0.42, r: 0.13),
                    FaceKnob(id: "over.level", x: 0.731, y: 0.42, r: 0.13), FaceKnob(id: "over.mix", x: 0.495, y: 0.877, r: 0.123)],
            buttons: [FaceButton(id: "over.circuit", x: 0.311, y: 0.571, w: 0.175, h: 0.034, value: 0, printedLit: true), FaceButton(id: "over.circuit", x: 0.705, y: 0.571, w: 0.175, h: 0.034, value: 1)],
            needles: [FaceNeedle(pivot: FaceLayout.n(195, 700, 309, 876), low: FaceLayout.n(71, 630, 309, 876), high: FaceLayout.n(236, 627, 309, 876), source: .readoutVU)])

        m["danger.spring"] = FaceLayout(image: "fxface_spring", size: CGSize(width: 306, height: 877),
            knobs: [FaceKnob(id: "spring.tension", x: 0.261, y: 0.41, r: 0.131), FaceKnob(id: "spring.decay", x: 0.735, y: 0.41, r: 0.131),
                    FaceKnob(id: "spring.tone", x: 0.261, y: 0.602, r: 0.131), FaceKnob(id: "spring.mix", x: 0.735, y: 0.602, r: 0.131),
                    FaceKnob(id: "spring.predelay", x: 0.255, y: 0.787, r: 0.098), FaceKnob(id: "spring.input", x: 0.725, y: 0.784, r: 0.092)],
            buttons: [FaceButton(id: "spring.tank", x: 0.497, y: 0.91, w: 0.15, h: 0.041)],
            lamps: [(FaceLayout.n(88, 800, 306, 877), nil)])

        m["danger.plate"] = FaceLayout(image: "fxface_plate", size: CGSize(width: 291, height: 877),
            knobs: [FaceKnob(id: "plate.decay", x: 0.254, y: 0.393, r: 0.137, printed: 0.6), FaceKnob(id: "plate.predelay", x: 0.729, y: 0.393, r: 0.137),
                    FaceKnob(id: "plate.damp", x: 0.254, y: 0.553, r: 0.137, printed: 0.6), FaceKnob(id: "plate.width", x: 0.729, y: 0.553, r: 0.137),
                    FaceKnob(id: "plate.mix", x: 0.488, y: 0.713, r: 0.151), FaceKnob(id: "plate.input", x: 0.254, y: 0.884, r: 0.11),
                    FaceKnob(id: "plate.output", x: 0.729, y: 0.884, r: 0.11)],
            pointer: FacePointer(y0: 0.182, y1: 0.229, x0: 0.22, x1: 0.77, lo: 0.5, hi: 8))

        m["danger.sweep"] = FaceLayout(image: "fxface_sweep", size: CGSize(width: 288, height: 877),
            knobs: [FaceKnob(id: "sweep.rate", x: 0.365, y: 0.245, r: 0.18, printed: 0.65), FaceKnob(id: "sweep.depth", x: 0.365, y: 0.462, r: 0.174, printed: 0.65),
                    FaceKnob(id: "sweep.feedback", x: 0.365, y: 0.673, r: 0.174, printed: 0.65), FaceKnob(id: "sweep.mix", x: 0.493, y: 0.876, r: 0.174, printed: 0.65)],
            buttons: [FaceButton(id: "sweep.stages", x: 0.82, y: 0.494, w: 0.09, h: 0.03, value: 0), FaceButton(id: "sweep.stages", x: 0.82, y: 0.555, w: 0.09, h: 0.03, value: 1, printedLit: true),
                      FaceButton(id: "sweep.stages", x: 0.82, y: 0.616, w: 0.09, h: 0.03, value: 2)],
            lfoLamps: [FaceLayout.n(236, 143, 288, 877)])

        m["danger.flange"] = FaceLayout(image: "fxface_flange", size: CGSize(width: 310, height: 877),
            knobs: [FaceKnob(id: "flange.rate", x: 0.268, y: 0.242, r: 0.142, printed: 0.4, sync: .toggle("flange.sync", names: FlangeSync.names)), FaceKnob(id: "flange.depth", x: 0.742, y: 0.242, r: 0.142, printed: 0.65),
                    FaceKnob(id: "flange.delay", x: 0.268, y: 0.465, r: 0.142, printed: 0.4), FaceKnob(id: "flange.feedback", x: 0.742, y: 0.465, r: 0.142, printed: 0.4),
                    FaceKnob(id: "flange.mix", x: 0.268, y: 0.686, r: 0.142, printed: 0.4)],
            buttons: [FaceButton(id: "flange.polarity", x: 0.703, y: 0.659, w: 0.077, h: 0.027, value: 0, printedLit: true), FaceButton(id: "flange.polarity", x: 0.703, y: 0.699, w: 0.077, h: 0.027, value: 1),
                      FaceButton(id: "flange.sync", x: 0.181, y: 0.892, w: 0.142, h: 0.046, printedLit: true)],
            needles: [FaceNeedle(pivot: FaceLayout.n(208, 830, 310, 877), low: FaceLayout.n(139, 790, 310, 877), high: FaceLayout.n(258, 793, 310, 877), source: .outputLevel(minDB: -20, maxDB: 10))])
        _ = B
        return m
    }()

    /// Parameters whose value the panel already shows in its own window, so their knobs get no
    /// second value tag: DIGITAL REVERB's algorithm and decay, CONVEROOM's room, DIGITAL DELAY's
    /// TIME and DIGITAL DISTORTION's DRIVE (their LCDs).
    static func shownOnPanel(_ layout: FaceLayout) -> Set<String> {
        var ids = Set<String>()
        for e in layout.extras {
            switch e {
            case .algoLCD(_, _, let id): ids.insert(id.rawValue); ids.insert("dr.decay")
            case .paramText(_, _, let id): ids.insert(id.rawValue)
            case .lcdFormat: ids.insert("dd.timel")
            case .lcdText: ids.insert("dd.drive")
            default: break
            }
        }
        return ids
    }

    /// Loads a face image from whichever bundle the build put it in.
    static func image(_ name: String) -> UIImage? {
        if let cached = cache[name] { return cached }
        var found: UIImage? = UIImage(named: name)
        if found == nil {
            for bundle in [Bundle.main] + Bundle.allBundles {
                if let url = bundle.url(forResource: name, withExtension: "png") ?? bundle.url(forResource: name, withExtension: "png", subdirectory: "FXFaces")
                    ?? bundle.url(forResource: name, withExtension: "jpg") ?? bundle.url(forResource: name, withExtension: "jpg", subdirectory: "FXFaces"),
                   let img = UIImage(contentsOfFile: url.path) { found = img; break }
            }
        }
        if let found { cache[name] = found }
        return found
    }
    /// Theme illustration is a separate cache; never change image() for
    /// geometry/calibration lookups or original artwork crops.
    static func illustratedImage(_ name: String) -> UIImage? {
        image(name).map { CrayonFaceArt.part($0, name: name) }
    }
    private static var cache: [String: UIImage] = [:]
}

/// Draws an approved faceplate at a uniform scale with its live controls.
struct ApprovedFaceView: View {
    @PaletteWatch() private var crayonPalette: ColorPalette
    let instanceID: UUID
    let layout: FaceLayout
    let parameters: [ParameterSpec]
    var height: CGFloat = 520
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    init(instanceID: UUID, layout: FaceLayout, descriptor: ProcessorDescriptor, height: CGFloat = 520) {
        self.instanceID = instanceID; self.layout = layout; self.parameters = descriptor.parameters; self.height = height
    }
    init(instanceID: UUID, layout: FaceLayout, parameters: [ParameterSpec], height: CGFloat = 520) {
        self.instanceID = instanceID; self.layout = layout; self.parameters = parameters; self.height = height
    }

    private func spec(_ id: ParameterID) -> ParameterSpec? { parameters.first { $0.id == id } }

    /// CONVEROOM's IR LOAD: the picker, and the impulse the slot plays (nil = the rooms).
    @State private var pickingImpulse = false
    private var hasImpulseKey: Bool { layout.buttons.contains { $0.opensImpulse } }
    private var impulse: String? { hasImpulseKey ? session.impulseName(instance: instanceID) : nil }

    /// REEL shows its record face in VINYL mode.
    private var imageName: String {
        for e in layout.extras {
            if case .vinyl(let image, _, _) = e, session.live(instance: instanceID, parameter: "reel.type").value >= 0.5 { return image }
        }
        return layout.image
    }

    var body: some View {
        let scale = height / layout.size.height
        let W = layout.size.width * scale, H = height
        let size = CGSize(width: W, height: H)
        let meter = clock.meter(module: instanceID)
        let name = imageName
        // Series500 faces draw their clean plate (the same art, no printed knob or lit lens under
        // the rendered ones); every lookup below still uses the face's own name.
        let art = Series500Skin.plate(for: name) ?? name
        let _ = crayonPalette.crayon
        ZStack(alignment: .topLeading) {
            if let ui = ApprovedFaces.illustratedImage(art) ?? ApprovedFaces.illustratedImage(name) {
                Image(uiImage: ui).resizable().frame(width: W, height: H)
                // Moving mechanisms first, so knobs and keys sit above them.
                ForEach(Array(layout.extras.enumerated()), id: \.offset) { _, e in
                    FaceExtraView(extra: e, instanceID: instanceID, image: ui, size: size, meter: meter, vinylMode: name != layout.image)
                }
                ForEach(Array(layout.knobs.enumerated()), id: \.offset) { _, k in
                    if let spec = spec(k.id) {
                        FaceKnobView(knob: k, spec: spec, live: session.live(instance: instanceID, parameter: k.id), image: ui, size: size,
                                     cap: FaceKnobCaps.cap(face: layout.image, knob: k.id),
                                     s5: Series500Skin.knob(face: layout.image, id: k.id),
                                     showsTag: !ApprovedFaces.shownOnPanel(layout).contains(k.id.rawValue),
                                     syncSpec: k.sync.flatMap { self.spec($0.id) },
                                     syncLive: session.live(instance: instanceID, parameter: k.sync?.id ?? k.id),
                                     contextLive: session.live(instance: instanceID, parameter: ParameterDisplay.context(of: k.id) ?? k.id),
                                     set: { session.setParameter(instance: instanceID, k.id, value: $0) },
                                     setSync: { if let sid = k.sync?.id { session.setParameter(instance: instanceID, sid, value: $0) } },
                                     begin: { session.beginGesture() }, end: { session.endGesture(label: spec.label) },
                                     modulation: session.faceModulation(instance: instanceID, parameter: k.id))
                    }
                }
                ForEach(Array(layout.toggles.enumerated()), id: \.offset) { _, t in
                    if let spec = spec(t.id), t.poses != nil {
                        FaceToggleLeverView(toggle: t, spec: spec, live: session.live(instance: instanceID, parameter: t.id), image: ui, size: size) { v in
                            session.beginGesture(); session.setParameter(instance: instanceID, t.id, value: v); session.endGesture(label: spec.label)
                        }
                    } else if let spec = spec(t.id) {
                        FaceToggleView(toggle: t, spec: spec, live: session.live(instance: instanceID, parameter: t.id), image: ui, size: size) { v in
                            session.beginGesture(); session.setParameter(instance: instanceID, t.id, value: v); session.endGesture(label: spec.label)
                        }
                    }
                }
                ForEach(Array(layout.sliders.enumerated()), id: \.offset) { _, s in
                    if let spec = spec(s.id) {
                        FaceSliderView(slider: s, spec: spec, live: session.live(instance: instanceID, parameter: s.id),
                                       followLive: session.live(instance: instanceID, parameter: s.follow?.id ?? s.id), meter: meter, image: ui, size: size,
                                       set: { session.setParameter(instance: instanceID, s.id, value: $0) },
                                       begin: { session.beginGesture() }, end: { session.endGesture(label: spec.label) })
                    }
                }
            } else {
                Rectangle().fill(Hardware.Art.panel).frame(width: W, height: H)
                    .overlay(Text("FACE ART MISSING: \(name)").font(Hardware.label(9)).foregroundStyle(Hardware.amber))
            }
            ForEach(Array(layout.buttons.enumerated()), id: \.offset) { _, b in
                FaceButtonView(button: b, spec: spec(b.id), live: session.live(instance: instanceID, parameter: b.id),
                               image: ApprovedFaces.illustratedImage(art) ?? ApprovedFaces.illustratedImage(name), imageName: name, size: size,
                               impulseLoaded: hasImpulseKey ? impulse != nil : nil) { v in
                    if b.opensImpulse { pickingImpulse = true; return }
                    // With an impulse loaded, the room keys go back to the built-in rooms first.
                    if hasImpulseKey, impulse != nil, layout.buttons.contains(where: { $0.opensImpulse && $0.id == b.id }) {
                        session.clearImpulse(instance: instanceID); return
                    }
                    session.beginGesture(); session.setParameter(instance: instanceID, b.id, value: v); session.endGesture(label: b.id.rawValue)
                }
            }
            ForEach(Array(NeedleScales.calibrated(layout.needles, face: layout.image).enumerated()), id: \.offset) { _, n in
                if let gate = n.showWhen {
                    FaceNeedleGate(needle: n, live: session.live(instance: instanceID, parameter: gate.id), meter: meter, size: size)
                } else {
                    FaceNeedleView(needle: n, meter: meter, size: size)
                }
            }
            ForEach(Array(layout.ledArts.enumerated()), id: \.offset) { _, art in
                FaceLEDArtView(art: art, instanceID: instanceID, lit: layout.litImage.flatMap { ApprovedFaces.illustratedImage($0) }, meter: meter, size: size)
            }
            ForEach(Array(layout.lampSpecs.enumerated()), id: \.offset) { _, lamp in
                FaceLampSpecView(lamp: lamp, instanceID: instanceID, meter: meter, size: size, image: ApprovedFaces.illustratedImage(name), imageName: name,
                                 s5: Series500Skin.lamp(face: layout.image, point: lamp.point))
            }
            if let p = layout.pointer { FacePointerView(pointer: p, meter: meter, size: size) }
            if let r = layout.ledColumn { FaceLEDColumn(rect: r, meter: meter, size: size) }
            if let r = layout.lcd { FaceLCD(rect: r, meter: meter, size: size) }
            ForEach(Array(layout.lamps.enumerated()), id: \.offset) { _, lamp in
                FaceLamp(point: lamp.0, toggle: lamp.1.map { session.live(instance: instanceID, parameter: $0) }, meter: meter, size: size,
                         image: ApprovedFaces.illustratedImage(name), imageName: name)
            }
            ForEach(Array(layout.lfoLamps.enumerated()), id: \.offset) { _, point in
                FaceLamp(point: point, toggle: nil, meter: meter, size: size, image: ApprovedFaces.illustratedImage(name), imageName: name, followsLFO: true)
            }
        }
        .frame(width: W, height: H)
        .fileImporter(isPresented: $pickingImpulse, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                FileLoading.whenLocal([url], bookmark: nil) { ready in
                    if let u = ready.first { session.loadImpulse(instance: instanceID, url: u) }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .shadow(color: .black.opacity(0.6), radius: 3, x: 2, y: 2)
    }
}

/// The printed cap, cut out and rotated by the change from the printed position.
private struct FaceKnobView: View {
    let knob: FaceKnob
    let spec: ParameterSpec
    @ObservedObject var live: ParameterLive
    let image: UIImage
    let size: CGSize
    /// The knob's own photographed cap (FaceKnobCaps), drawn over the panel and turned; nil = the
    /// printed cap is cut from the art and turned instead.
    let cap: FaceKnobCap?
    /// The Series500 3D knob registered on this printed knob (drawn instead of the cap).
    let s5: Series500Knob?
    /// False when the panel already shows this knob's value in its own window (an LCD or
    /// a name display): one value on screen, never two.
    let showsTag: Bool
    /// The SYNC key's parameter (FaceKnob.sync), watched so the knob switches role with it.
    let syncSpec: ParameterSpec?
    @ObservedObject var syncLive: ParameterLive
    /// The control the readout depends on (ParameterDisplay.context: a SYNC key, a ROOM switch);
    /// the knob's own parameter when there is none. Watched so the tag follows it.
    @ObservedObject var contextLive: ParameterLive
    let set: (Double) -> Void
    let setSync: (Double) -> Void
    let begin: () -> Void
    let end: () -> Void
    /// The knob on a channel: its modulation ring, Modulate menu and drops (the art is unchanged;
    /// the ring shows only while the knob is modulated).
    var modulation: FaceModulation? = nil
    @State private var turning = false
    @State private var hovering = false

    /// SYNC lit and the key holds the note value: the knob walks the note values 1 … last.
    private var stepSyncCount: Int? {
        guard case .steps? = knob.sync, let s = syncSpec, s.stepNames.count > 2, Int(syncLive.value.rounded()) != 0 else { return nil }
        return s.stepNames.count - 1
    }
    /// The tag: the note value while SYNC holds the knob, else the real value (ParameterDisplay).
    private var valueText: String {
        if let syncText { return syncText }
        return spec.formatted(live.value, context: ParameterDisplay.context(of: spec.id) != nil ? contextLive.value : nil)
    }
    /// The note value shown on the knob while SYNC is lit.
    private var syncText: String? {
        guard let sync = knob.sync else { return nil }
        switch sync {
        case .steps:
            guard stepSyncCount != nil, let s = syncSpec else { return nil }
            return s.formatted(syncLive.value)
        case .toggle(_, let names):
            guard syncLive.value >= 0.5, !names.isEmpty else { return nil }
            let i = min(names.count - 1, max(0, Int((spec.normalized(live.value) * Double(names.count)).rounded(.down))))
            return names[i]
        }
    }

    var body: some View {
        let c = CGPoint(x: knob.x * size.width, y: knob.y * size.height)
        let r = knob.r * size.width
        let delta: Double = {
            if stepSyncCount != nil {
                // Synced: the cap points at the note value's place on the travel.
                return knob.angle.map { (-135 + turnValue * 270) - $0 } ?? (turnValue - knob.printed) * 270
            }
            guard let printedAngle = knob.angle else { return (spec.normalized(live.value) - knob.printed) * 270 }
            if spec.unit == .steps {
                let count = max(1, spec.stepNames.count)
                let i = min(count - 1, max(0, Int(live.value.rounded())))
                if let stops = knob.stops, stops.indices.contains(i) { return stops[i] - printedAngle }
                return (count == 1 ? 0 : -135 + Double(i) / Double(count - 1) * 270) - printedAngle
            }
            return (-135 + spec.normalized(live.value) * 270) - printedAngle
        }()
        if let s5, let asset = Series500Registration.assets[s5.asset] {
            // The rendered 3D knob: the frame for the pointer angle (never the image rotated),
            // moved by the same springs as every face control.
            let printedAngle = knob.angle ?? (-135 + knob.printed * 270)
            let side = s5.s * size.width
            Series500Sprite(asset: asset, side: side,
                            position: Series500Sprite.knobPosition(angle: printedAngle + delta, frames: asset.frames))
                .animation(capMotion, value: delta)
                .shadow(color: .black.opacity(0.45), radius: side * 0.035, x: 0, y: side * 0.03)
                .position(x: s5.x * size.width, y: s5.y * size.height)
                .allowsHitTesting(false)
        } else if let cap, LitKnobCap.exists(cap.image) {
            // The real knob: its photographed cap (pointer straight up in the file) sits on the
            // panel where the printed one was, turned to the value. The shadow stays put while
            // the cap turns, as under a studio light.
            let printedAngle = knob.angle ?? (-135 + knob.printed * 270)
            let cr = cap.r * size.width
            // The light on it stays put while the cap turns (LitKnobCap).
            LitKnobCap(name: cap.image, diameter: cr * 2, restAngle: printedAngle, angle: printedAngle + delta,
                       animation: capMotion, animationValue: delta)
                .shadow(color: .black.opacity(0.55), radius: cr * 0.12, x: 0, y: cr * 0.10)
                .position(x: cap.x * size.width, y: cap.y * size.height)
                .allowsHitTesting(false)
        } else {
            Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
                .mask(Circle().frame(width: r * 2, height: r * 2).position(c))
                .rotationEffect(.degrees(delta), anchor: UnitPoint(x: knob.x, y: knob.y))
                // Motion: a stepped knob clicks into each detent with a little settle, always (finger,
                // preset, undo, automation). A smooth knob follows the finger exactly, and glides with
                // weight when something else moves it (double-tap to default, preset, undo, automation).
                .animation(capMotion, value: delta)
                .allowsHitTesting(false)
        }
        // The value: a small tag under the knob, a big one above it while it turns. At rest the tag
        // sits just below the name the face prints under the knob (FaceTagPlacement, measured from
        // the art), never on top of it.
        let tagFont = max(8, min(13, r * 0.42))
        let restY: CGFloat = {
            guard let top = FaceTagPlacement.top[knob.id.rawValue] ?? NewFaceTags.top[knob.id.rawValue] ?? NewFaceTags2.top[knob.id.rawValue] else { return c.y + r + max(7, r * 0.3) }
            return c.y + r * top + 2 + tagFont * 0.72
        }()
        if showsTag {
            KnobValueTag(text: valueText, active: turning, fontSize: tagFont, hovered: hovering)
                .position(x: c.x, y: turning ? c.y - r - max(12, r * 0.5) : restY)
        }
        if let m = modulation {
            ModulationRing(session: m.session, channel: m.channel, target: m.target, diameter: r * 2, tint: ColorPalette.face.accent)
                .position(c)
        }
        // A virtual knob: vertical or circular drag round the printed knob, slow for fine,
        // double-tap for the default (KnobTurn). The art itself is unchanged.
        Circle().fill(Color.white.opacity(0.001)).frame(width: max(44, r * 2.3), height: max(44, r * 2.3)).position(c)
            .modifier(KnobModulation(modulation: modulation))
            .knobHover($hovering)
            .knobTurn(value: turnValue, travel: 220, center: c,
                      onBegin: { turning = true; begin() },
                      onChange: { n in
                          if let count = stepSyncCount {
                              setSync(Double(1 + KnobTurn.step(n, count: count)))
                          } else if let detents = knob.detents, !detents.isEmpty {
                              set(FaceKnob.nearestDetent(detents, to: n, spec: spec))
                          } else if let order = stopOrder {
                              // A selector whose choices are printed out of value order (SCOPE's VIEW:
                              // LISSAJOUS · WAVE · SPECTRUM, left to right): the turn walks the
                              // printed positions, so turning toward a label always reaches it.
                              set(Double(order[KnobTurn.step(n, count: order.count)]))
                          } else {
                              set(spec.denormalized(n))
                          }
                      },
                      onEnd: { turning = false; end() },
                      onDoubleTap: { begin(); set(spec.defaultValue); end() })
            .accessibilityElement().accessibilityLabel(spec.label).accessibilityValue(valueText)
    }

    /// The knob's 0…1 position on its arc (a printed-order selector: its place in that order).
    private var turnValue: Double {
        if let count = stepSyncCount {
            let i = min(count, max(1, Int(syncLive.value.rounded())))
            return count > 1 ? Double(i - 1) / Double(count - 1) : 0
        }
        if let order = stopOrder {
            let i = min(order.count - 1, max(0, Int(live.value.rounded())))
            return Double(order.firstIndex(of: i) ?? 0) / Double(max(1, order.count - 1))
        }
        return spec.normalized(live.value)
    }

    /// Step indices in printed order (most anticlockwise first), when the stops say where each
    /// choice is printed and that isn't value order; nil otherwise.
    private var stopOrder: [Int]? { FaceKnob.printedOrder(knob, steps: spec.stepNames.count) }

    /// Stepped knobs always click into place; smooth ones glide unless the finger is on them.
    private var capMotion: Animation? { isStepped ? FaceMotion.detent : (turning ? FaceMotion.heavy : FaceMotion.glide) }
    /// A selector, a synced note value or a detented knob: it moves in clicks.
    private var isStepped: Bool { spec.unit == .steps || stepSyncCount != nil || knob.detents != nil }
}

/// The motion every face control shares.
enum FaceMotion {
    /// A detent: quick, with a small overshoot and settle, like a rotary switch's click.
    static let detent = Animation.interpolatingSpring(stiffness: 520, damping: 19)
    /// A smooth knob or fader moved by something other than the finger: a weighted glide.
    static let glide = Animation.interpolatingSpring(stiffness: 170, damping: 22)
    /// A heavy cap under the finger: it trails the drag by a few milliseconds and settles, so
    /// the knob reads as having mass rather than being painted on.
    static let heavy = Animation.interactiveSpring(response: 0.12, dampingFraction: 0.88)
    /// A toggle lever snapping over centre.
    static let lever = Animation.interpolatingSpring(stiffness: 900, damping: 24)
}

extension FaceKnob {
    /// The detent closest to a 0…1 knob position (compared on the knob's own travel).
    static func nearestDetent(_ detents: [Double], to n: Double, spec: ParameterSpec) -> Double {
        detents.min { abs(spec.normalized($0) - n) < abs(spec.normalized($1) - n) } ?? spec.denormalized(n)
    }
    static func printedOrder(_ knob: FaceKnob, steps: Int) -> [Int]? {
        guard let stops = knob.stops, steps > 1, stops.count >= steps else { return nil }
        let order = (0..<steps).sorted { stops[$0] < stops[$1] }
        return order == Array(0..<steps) ? nil : order
    }
}

/// The printed toggle, cut out and swung to the side of its value. The art is unchanged: the
/// same pixels turn, the way the knob caps do.
private struct FaceToggleView: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    let toggle: FaceToggle
    let spec: ParameterSpec
    @ObservedObject var live: ParameterLive
    let image: UIImage
    let size: CGSize
    let set: (Double) -> Void

    private var count: Int { max(1, min(toggle.angles.count, max(1, spec.stepNames.count))) }
    private var index: Int { min(count - 1, max(0, Int(live.value.rounded()))) }

    var body: some View {
        let c = CGPoint(x: toggle.x * size.width, y: toggle.y * size.height)
        let r = toggle.r * size.width
        let solid = max(0, min(1, 1 - toggle.feather))
        Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
            .mask(Circle()
                .fill(RadialGradient(gradient: Gradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: solid),
                                                                .init(color: .clear, location: 1)]),
                                     center: .center, startRadius: 0, endRadius: r))
                .frame(width: r * 2, height: r * 2).position(c))
            .rotationEffect(.degrees(toggle.angles[index]), anchor: UnitPoint(x: toggle.x, y: toggle.y))
            .animation(FaceMotion.lever, value: index)
            .allowsHitTesting(false)
        // Touch: the circle itself (at least 44 pt), never past it.
        Circle().fill(Color.white.opacity(0.001)).frame(width: max(44, r * 2), height: max(44, r * 2)).position(c)
            .onTapGesture { set(Double((index + 1) % count)) }
            .gesture(DragGesture(minimumDistance: 6).onChanged { g in _ = pressGate.admit(g.startLocation) }.onEnded { g in
                guard pressGate.end(g.startLocation) else { return }
                guard abs(g.translation.width) > abs(g.translation.height) else { return }
                let want = g.translation.width < 0 ? 0 : count - 1
                if want != index { set(Double(want)) }
            })
            .accessibilityElement().accessibilityLabel(spec.label).accessibilityValue(spec.formatted(live.value))
            .accessibilityAddTraits(.isButton)
    }
}

private struct FaceSliderView: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    let slider: FaceSlider
    let spec: ParameterSpec
    @ObservedObject var live: ParameterLive
    /// The parameter `slider.follow` watches (the slider's own when it has none).
    @ObservedObject var followLive: ParameterLive
    @ObservedObject var meter: ModuleMeter
    let image: UIImage
    let size: CGSize
    let set: (Double) -> Void
    let begin: () -> Void
    let end: () -> Void
    @State private var start: Double? = nil

    var body: some View {
        let following = slider.follow.map { Int(followLive.value.rounded()) == $0.step } ?? false
        let n = following ? min(1, max(0, meter.readout)) : spec.normalized(live.value)
        let yNow = (slider.y1 - CGFloat(n) * (slider.y1 - slider.y0)) * size.height
        let printed = slider.printedY * size.height
        let capRect = CGRect(x: (slider.x - slider.capW / 2) * size.width, y: printed - slider.capH * size.height / 2, width: slider.capW * size.width, height: slider.capH * size.height)
        // Cover the printed cap with the slot colour, then draw the cap where the value is.
        Rectangle().fill(Color(red: 0.08, green: 0.1, blue: 0.14)).frame(width: capRect.width, height: capRect.height).position(x: capRect.midX, y: capRect.midY).allowsHitTesting(false)
        Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
            .mask(Rectangle().frame(width: capRect.width, height: capRect.height).position(x: capRect.midX, y: capRect.midY))
            .offset(y: yNow - printed)
            .animation(start == nil ? Optional(FaceMotion.glide) : nil, value: yNow)
            .allowsHitTesting(false)
        Rectangle().fill(Color.white.opacity(0.001)).frame(width: max(44, capRect.width * 1.6), height: (slider.y1 - slider.y0) * size.height + capRect.height)
            .position(x: capRect.midX, y: (slider.y0 + slider.y1) / 2 * size.height)
            .allowsHitTesting(!following)
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    guard pressGate.admit(g.startLocation) else { return }
                    if start == nil { start = spec.normalized(live.value); begin() }
                    let nn = min(1, max(0, (start ?? 0) - Double(g.translation.height / ((slider.y1 - slider.y0) * size.height))))
                    set(spec.denormalized(nn))
                }
                .onEnded { pressStep in guard pressGate.end(pressStep.startLocation) else { return }; start = nil; end() })
    }
}

/// A key on the face: the printed key travels in while it's held (cut out of the art and
/// pushed in a little, as a real cap moves inside its bezel), and its lamp lights like a real
/// one (FaceGlow) in the key's own printed colour.
private struct FaceButtonView: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    let button: FaceButton
    let spec: ParameterSpec?
    @ObservedObject var live: ParameterLive
    let image: UIImage?
    let imageName: String
    let size: CGSize
    /// IR LOAD's lamp: the slot plays an impulse (nil = not an IR LOAD face).
    var impulseLoaded: Bool? = nil
    let set: (Double) -> Void
    @State private var pressed = false

    var body: some View {
        let isStep = spec?.unit == .steps && button.onStep == nil
        let lit = button.onStep != nil ? Int(live.value.rounded()) != 0 : (isStep ? Int(live.value.rounded()) == Int(button.value) : live.value >= 0.5)
        let momentary = button.tap || button.stepBy != nil
        let on = button.opensImpulse ? (impulseLoaded ?? false) : (momentary ? false : (button.invert ? !lit : lit))
        let rect = CGRect(x: (button.x - button.w / 2) * size.width, y: (button.y - button.h / 2) * size.height, width: button.w * size.width, height: button.h * size.height)
        let corner = min(rect.width, rect.height) * 0.14
        // Key travel: the printed cap, pushed in while the finger is down.
        if let image {
            Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
                .mask(RoundedRectangle(cornerRadius: corner, style: .continuous).frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY))
                .scaleEffect(pressed ? 0.93 : 1, anchor: UnitPoint(x: button.x, y: button.y))
                .brightness(pressed ? -0.1 : 0)
                .opacity(pressed ? 1 : 0)
                .animation(pressed ? Animation.easeOut(duration: 0.05) : Animation.spring(response: 0.16, dampingFraction: 0.55), value: pressed)
                .allowsHitTesting(false)
        }
        FaceGlow(on: on, tint: tint, size: rect.size, cornerRadius: corner, printedLit: button.printedLit)
            .scaleEffect(pressed ? 0.93 : 1)
            .animation(Animation.spring(response: 0.16, dampingFraction: 0.55), value: pressed)
            .position(x: rect.midX, y: rect.midY)
        Rectangle().fill(Color.white.opacity(0.001))
            .frame(width: max(44, rect.width), height: max(44, rect.height))
            .position(x: rect.midX, y: rect.midY)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { pressStep in guard pressGate.admit(pressStep.startLocation) else { return }; if !pressed { pressed = true } }
                .onEnded { g in
                    guard pressGate.end(g.startLocation) else { return }
                    pressed = false
                    // A press that ends on the key switches it (slide off to cancel, like a real key).
                    let slack = max(44, max(rect.width, rect.height))
                    guard abs(g.translation.width) < slack, abs(g.translation.height) < slack else { return }
                    press(lit: lit, isStep: isStep)
                })
            .accessibilityElement().accessibilityLabel(button.opensImpulse ? "IR LOAD" : (spec?.label ?? button.id.rawValue)).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { press(lit: lit, isStep: isStep) }
    }

    private func press(lit: Bool, isStep: Bool) {
        if button.opensImpulse {
            set(live.value)
        } else if let by = button.stepBy {
            let n = max(1, spec?.stepNames.count ?? 1)
            set(Double(((Int(live.value.rounded()) + by) % n + n) % n))
        } else if button.tap {
            set(live.value >= 0.5 ? 0 : 1)
        } else if let step = button.onStep {
            set(lit ? 0 : Double(step))
        } else {
            set(isStep ? button.value : (lit ? 0 : 1))
        }
    }

    /// The key's lamp colour: what the art prints lit there, else incandescent amber.
    private var tint: LampTint {
        if let t = button.tint { return t }
        guard button.printedLit, let image else { return .amber }
        let r = CGRect(x: button.x - button.w / 2, y: button.y - button.h / 2, width: button.w, height: button.h)
        return ApprovedFaces.lampTint(image: image, key: "\(imageName)#\(button.id.rawValue)#\(button.x)#\(button.y)", rect: r) ?? .amber
    }
}

/// A live needle. VU sources move like a real VU movement (`ModuleMeter`'s needles); the
/// angle comes from the face's own printed scale (`FaceNeedle.marks`), so the needle points at
/// the mark it reads.
struct FaceNeedleView: View {
    let needle: FaceNeedle
    @ObservedObject var meter: ModuleMeter
    let size: CGSize

    private func angle(_ p: CGPoint) -> Double {
        Double(atan2((p.x - needle.pivot.x) * size.width, -(p.y - needle.pivot.y) * size.height))
    }

    /// How a printed scale spaces its marks: VU-law scales move with amplitude (voltage), a GR
    /// scale on a VU movement with the gain, plain dB / linear scales evenly.
    enum Law { case amplitude, gainAmplitude, linear }

    /// What the needle reads, in the units of its printed scale, and how that scale is spaced.
    /// Nil for needles that aren't level meters (pitch, LFO readouts).
    var reading: (value: Double, law: Law)? {
        switch needle.source {
        case .vu, .outputVU: return (meter.vu, .amplitude)
        case .readoutVU: return (meter.readoutDBNeedle, .amplitude)
        case .readoutPeakVU: return (meter.readoutPeakVU, .amplitude)
        case .gainReductionVU: return (meter.grNeedle, .gainAmplitude)
        case .gainReductionOnVU: return (-meter.grNeedle, .amplitude)
        case .gainReduction: return (meter.grNeedle, .linear)
        case .outputLevel: return (meter.outputDecibels, .linear)
        case .channel(let right, _, _): return ((right ? meter.rightDecibels : meter.leftDecibels), .linear)
        case .readout, .pitch, .pitchCents: return nil
        }
    }

    static func position(_ v: Double, law: Law) -> Double {
        switch law {
        case .amplitude: return pow(10, v / 20)
        case .gainAmplitude: return pow(10, -v / 20)
        case .linear: return v
        }
    }

    /// The needle angle (radians) on a measured scale: between the two marks either side of
    /// the reading, in the scale's own spacing; pinned at the end marks.
    static func angle(reading v: Double, law: Law, marks: [(value: Double, degrees: Double)]) -> Double {
        guard let first = marks.first, let last = marks.last else { return 0 }
        let p = position(v, law: law)
        var deg = first.degrees
        let rising = position(last.value, law: law) > position(first.value, law: law)
        for i in 0..<(marks.count - 1) {
            let a = position(marks[i].value, law: law), b = position(marks[i + 1].value, law: law)
            let lo = min(a, b), hi = max(a, b)
            if p >= lo && p <= hi && hi > lo {
                deg = marks[i].degrees + (marks[i + 1].degrees - marks[i].degrees) * (p - a) / (b - a)
                return deg * Double.pi / 180
            }
        }
        // Outside the printed scale: rest on the nearer end mark.
        let below = rising ? p < position(first.value, law: law) : p > position(first.value, law: law)
        deg = below ? first.degrees : last.degrees
        return deg * Double.pi / 180
    }

    /// 0 … 1 along `low` … `high` for needles without a measured scale.
    private var fraction: Double {
        switch needle.source {
        case .gainReduction(let maxDB): return min(1, max(0, meter.grNeedle / maxDB))
        case .outputVU: return FaceNeedleView.vuFraction(meter.vu, top: 3)
        case .vu(let top): return FaceNeedleView.vuFraction(meter.vu, top: top)
        case .readoutVU: return FaceNeedleView.vuFraction(meter.readoutDBNeedle, top: 3)
        case .readoutPeakVU(let top): return FaceNeedleView.vuFraction(meter.readoutPeakVU, top: top)
        case .outputLevel(let lo, let hi): return min(1, max(0, (meter.outputDecibels - lo) / (hi - lo)))
        case .channel(let right, let lo, let hi):
            return min(1, max(0, ((right ? meter.rightDecibels : meter.leftDecibels) - lo) / (hi - lo)))
        case .readout(let lo, let hi):
            return min(1, max(0, (meter.readout - lo) / (hi - lo)))
        case .gainReductionVU:
            // A VU law turned round: 0 dB at `low`, 20 dB at `high`.
            return 1 - FaceNeedleView.vuFraction(-meter.grNeedle, top: 0)
        case .gainReductionOnVU(let top): return FaceNeedleView.vuFraction(-meter.grNeedle, top: top)
        case .pitch: return 0.5
        case .pitchCents:
            // Cents from the nearest note, −50…+50, against the module's A reference.
            let hz = meter.detectedHz, ref = meter.referenceHz > 0 ? meter.referenceHz : 440
            guard hz > 0 else { return 0.5 }
            let midi = 69 + 12 * log2(hz / ref)
            let cents = (midi - midi.rounded()) * 100
            return min(1, max(0, (cents + 50) / 100))
        }
    }

    /// A VU scale from its −20 mark (`low`) to its `top` mark (`high`), linear in amplitude.
    static func vuFraction(_ vu: Double, top: Double) -> Double {
        let f = (pow(10, vu / 20) - 0.1) / (pow(10, top / 20) - 0.1)
        return min(1, max(0, f))
    }

    var body: some View {
        let a: Double = {
            if !needle.marks.isEmpty, let r = reading {
                return FaceNeedleView.angle(reading: r.value, law: r.law, marks: needle.marks)
            }
            let a0 = angle(needle.low), a1 = angle(needle.high)
            return a0 + (a1 - a0) * fraction
        }()
        let pivot = CGPoint(x: needle.pivot.x * size.width, y: needle.pivot.y * size.height)
        let tipDist = hypot((needle.high.x - needle.pivot.x) * size.width, (needle.high.y - needle.pivot.y) * size.height) * 1.02
        Path { p in
            p.move(to: pivot)
            p.addLine(to: CGPoint(x: pivot.x + CGFloat(sin(a)) * tipDist, y: pivot.y - CGFloat(cos(a)) * tipDist))
        }
        .stroke(needle.color, style: StrokeStyle(lineWidth: max(1.2, size.width * 0.006), lineCap: .round))
        .shadow(color: .black.opacity(0.35), radius: 1, x: 1, y: 1)
        .mask(needleMask)
        .allowsHitTesting(false)
    }
}

extension FaceNeedleView {
    /// Inside the meter window only (the pivot can sit below the glass).
    @ViewBuilder var needleMask: some View {
        if let c = needle.clip {
            Rectangle().frame(width: c.width * size.width, height: c.height * size.height)
                .position(x: c.midX * size.width, y: c.midY * size.height)
        } else {
            Rectangle()
        }
    }
}

/// A live marker on a printed log scale (decay time).
private struct FacePointerView: View {
    let pointer: FacePointer
    @ObservedObject var meter: ModuleMeter
    let size: CGSize
    var body: some View {
        let v = max(pointer.lo, min(pointer.hi, meter.readout > 0 ? meter.readout : pointer.lo))
        let t = log(v / pointer.lo) / log(pointer.hi / pointer.lo)
        let x = (pointer.x0 + CGFloat(t) * (pointer.x1 - pointer.x0)) * size.width
        Rectangle().fill(Hardware.amber).frame(width: 2.5, height: (pointer.y1 - pointer.y0) * size.height)
            .shadow(color: Hardware.amber, radius: 3)
            .position(x: x, y: (pointer.y0 + pointer.y1) / 2 * size.height)
            .allowsHitTesting(false)
    }
}

/// Gain-reduction LEDs drawn into the printed LED window: 12 lamps, top = 0; lamp i lights at
/// 0.5 + 1.5 i dB of reduction (0.5, 2, 3.5 … 17 dB).
private struct FaceLEDColumn: View {
    let rect: CGRect
    @ObservedObject var meter: ModuleMeter
    let size: CGSize
    var body: some View {
        let count = 12
        let r = CGRect(x: rect.minX * size.width, y: rect.minY * size.height, width: rect.width * size.width, height: rect.height * size.height)
        VStack(spacing: 1.5) {
            ForEach(0..<count, id: \.self) { i in
                let lit = meter.gainReductionDecibels >= Double(i) * 1.5 + 0.5
                Rectangle().fill(lit ? Hardware.ledYellow : Color(red: 0.18, green: 0.15, blue: 0.08))
                    .shadow(color: lit ? Hardware.ledYellow.opacity(0.8) : .clear, radius: 2)
            }
        }
        .frame(width: r.width, height: r.height)
        .position(x: r.midX, y: r.midY)
        .allowsHitTesting(false)
    }
}

/// Seven-segment-style numeric window (CRUSH's sample rate in kHz).
private struct FaceLCD: View {
    let rect: CGRect
    @ObservedObject var meter: ModuleMeter
    let size: CGSize
    var body: some View {
        let r = CGRect(x: rect.minX * size.width, y: rect.minY * size.height, width: rect.width * size.width, height: rect.height * size.height)
        ZStack {
            Rectangle().fill(Color(red: 0.06, green: 0.03, blue: 0.02))
            Text(String(format: meter.readout >= 10 ? "%.1f" : "%.2f", meter.readout))
                .font(.system(size: r.height * 0.72, weight: .bold, design: .monospaced))
                .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.12))
                .shadow(color: Color(red: 1.0, green: 0.4, blue: 0.1).opacity(0.8), radius: 3)
        }
        .frame(width: r.width, height: r.height)
        .position(x: r.midX, y: r.midY)
        .allowsHitTesting(false)
    }
}

/// A small LED: follows a toggle, or lights with signal when there is no toggle. It is the
/// printed LED, lit like a real one in its printed colour (FaceGlow), dark when off.
private struct FaceLamp: View {
    let point: CGPoint
    let toggle: ParameterLive?
    @ObservedObject var meter: ModuleMeter
    let size: CGSize
    var image: UIImage? = nil
    var imageName = ""
    /// Blinks with the module's LFO (readout > 0) instead of following signal.
    var followsLFO = false
    var body: some View {
        let lit = followsLFO ? meter.readout > 0 : (toggle.map { $0.value >= 0.5 } ?? (meter.outputDecibels > -50))
        let d = size.width * 0.035
        FaceGlow(on: lit, tint: tint, size: CGSize(width: d, height: d), cornerRadius: d / 2, printedLit: true)
            .position(x: point.x * size.width, y: point.y * size.height)
    }
    private var tint: LampTint {
        guard let image else { return .amber }
        let rw = 0.03, rh = 0.03 * Double(size.width / max(1, size.height))
        let r = CGRect(x: point.x - rw / 2, y: point.y - rh / 2, width: rw, height: rh)
        return ApprovedFaces.lampTint(image: image, key: "\(imageName)#lamp#\(point.x)#\(point.y)", rect: r) ?? .amber
    }
}
