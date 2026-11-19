// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The new lineup's faces, part two (modulation, delay, filters, reverb, imaging)
//
// Generated from Tyrone's panel art like part one: each face is the lit panel with the printed
// needles taken out. Coordinates are in the art's own pixels (418 × 1254); each knob's `angle`
// is where its printed pointer points (measured, then checked on an overlay).

extension ApprovedFaces {
    static let newLineup2: [String: FaceLayout] = {
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x / 418, y: y / 1254) }
        func R(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect { CGRect(x: x0 / 418, y: y0 / 1254, width: (x1 - x0) / 418, height: (y1 - y0) / 1254) }
        let size = CGSize(width: 418, height: 1254)
        var m: [String: FaceLayout] = [:]

        m["danger.flanger"] = FaceLayout(image: "fxface_n_flanger",
            size: size,
            knobs: [
                FaceKnob(id: "fl.rate", x: 0.2823, y: 0.1802, r: 0.1196, angle: 26),
                FaceKnob(id: "fl.depth", x: 0.7297, y: 0.1786, r: 0.1184, angle: 34),
                FaceKnob(id: "fl.delay", x: 0.2775, y: 0.3405, r: 0.0748, angle: 30),
                FaceKnob(id: "fl.feedback", x: 0.7321, y: 0.3405, r: 0.0736, angle: 30),
                FaceKnob(id: "fl.output", x: 0.5072, y: 0.8381, r: 0.1346, angle: 33)],
            toggles: [
                FaceToggle(id: "fl.polarity", x: 0.2799, y: 0.6499, r: 0.0718, angles: [60, -60]),
                FaceToggle(id: "fl.sync", x: 0.7177, y: 0.6419, r: 0.0718, feather: 0.14, poses: [.flipped, .printed], axis: .horizontal, printedToward: 1)],
            needles: [
                FaceNeedle(pivot: P(208, 690), low: P(100, 628), high: P(325, 628), source: .readout(lo: -1, hi: 1), clip: R(72, 594, 353, 694))],
            lampSpecs: [
                FaceLampSpec(point: P(117, 900), d: 0.0718, source: .readoutPositive),
                FaceLampSpec(point: P(290, 900), d: 0.0718, source: .readoutNegative)])

        m["danger.optotremolo"] = FaceLayout(image: "fxface_n_optotrem",
            size: size,
            knobs: [
                FaceKnob(id: "ot.rate", x: 0.2703, y: 0.2026, r: 0.0921, angle: -8),
                FaceKnob(id: "ot.depth", x: 0.7536, y: 0.2113, r: 0.1136, angle: -8),
                FaceKnob(id: "ot.shape", x: 0.2679, y: 0.5742, r: 0.1238, angle: 0),
                FaceKnob(id: "ot.bias", x: 0.7392, y: 0.5758, r: 0.0873, angle: 1),
                FaceKnob(id: "ot.output", x: 0.5024, y: 0.8828, r: 0.1699, angle: -3)],
            toggles: [
                FaceToggle(id: "ot.sync", x: 0.2679, y: 0.7018, r: 0.0766, feather: 0.14, poses: [.printed, .flipped], axis: .horizontal)],
            needles: [
                FaceNeedle(pivot: P(210, 612), low: P(92, 505), high: P(332, 505), source: .vu(top: 3), clip: R(64, 471, 360, 616))],
            lampSpecs: [
                FaceLampSpec(point: P(300, 870), d: 0.1077, source: .readoutLevel(lo: -1, hi: 1))])

        m["danger.phazer90"] = FaceLayout(image: "fxface_n_phazer90",
            size: size,
            knobs: [
                FaceKnob(id: "p90.speed", x: 0.5024, y: 0.2847, r: 0.2811, angle: 0),
                FaceKnob(id: "p90.output", x: 0.5, y: 0.8373, r: 0.1633, angle: 0)],
            buttons: [
                FaceButton(id: "p90.in", x: 0.7033, y: 0.5502, w: 0.2632, h: 0.0877, printedLit: true)],
            toggles: [
                FaceToggle(id: "p90.script", x: 0.2488, y: 0.5502, r: 0.0957, feather: 0.14, poses: [.printed, .flipped], axis: .vertical)],
            lampSpecs: [
                FaceLampSpec(point: P(204, 845), d: 0.1256, source: .param("p90.in"))])

        m["danger.fmmod"] = FaceLayout(image: "fxface_n_fmmod",
            size: size,
            knobs: [
                FaceKnob(id: "fm.carrier", x: 0.2608, y: 0.177, r: 0.1358, angle: 29),
                FaceKnob(id: "fm.modrate", x: 0.7536, y: 0.177, r: 0.1322, angle: 29),
                FaceKnob(id: "fm.index", x: 0.2536, y: 0.3445, r: 0.0909, angle: 36),
                FaceKnob(id: "fm.feedback", x: 0.7368, y: 0.3453, r: 0.0897, angle: 36),
                FaceKnob(id: "fm.spread", x: 0.2488, y: 0.4912, r: 0.1196, angle: 30),
                FaceKnob(id: "fm.output", x: 0.744, y: 0.4912, r: 0.1196, angle: 34)],
            toggles: [
                FaceToggle(id: "fm.wave", x: 0.3349, y: 0.7616, r: 0.0957, angles: [110, 92, 67, 43]),
                FaceToggle(id: "fm.sync", x: 0.7416, y: 0.7536, r: 0.0813, feather: 0.14, poses: [.printed, .flipped], axis: .vertical)],
            extras: [
                .fmScope(R(45, 735, 375, 820))],
            lampSpecs: [
                FaceLampSpec(point: P(100, 1095), d: 0.1346, source: .active("fm.bypass")),
                FaceLampSpec(point: P(300, 1095), d: 0.1346, source: .readoutPositive)])

        m["danger.rotary"] = FaceLayout(image: "fxface_n_rotary",
            size: size,
            knobs: [
                FaceKnob(id: "rot.slow", x: 0.2967, y: 0.2759, r: 0.1328, angle: -30),
                FaceKnob(id: "rot.fast", x: 0.7177, y: 0.2767, r: 0.1316, angle: 45),
                FaceKnob(id: "rot.accel", x: 0.2919, y: 0.4226, r: 0.0939, angle: -1),
                FaceKnob(id: "rot.balance", x: 0.6962, y: 0.4226, r: 0.0951, angle: 1)],
            buttons: [
                FaceButton(id: "rot.drive", x: 0.299, y: 0.6459, w: 0.1675, h: 0.0558)],
            toggles: [
                FaceToggle(id: "rot.speed", x: 0.2679, y: 0.7456, r: 0.0718, feather: 0.14, poses: [.printed, .flipped], axis: .vertical, radio: 0),
                FaceToggle(id: "rot.speed", x: 0.5, y: 0.7456, r: 0.0718, feather: 0.14, poses: [.printed, .flipped], axis: .vertical, radio: 1),
                FaceToggle(id: "rot.speed", x: 0.7273, y: 0.7456, r: 0.0718, feather: 0.14, poses: [.flipped, .printed], axis: .vertical, radio: 2)],
            needles: [
                FaceNeedle(pivot: P(127, 712), low: P(72, 665), high: P(182, 665), source: .outputLevel(minDB: -30, maxDB: 0), clip: R(44, 631, 210, 716)),
                FaceNeedle(pivot: P(295, 712), low: P(222, 665), high: P(352, 665), source: .readout(lo: 0, hi: 8), clip: R(194, 631, 380, 716))],
            extras: [
                .rotaryHorn(R(66, 135, 352, 240)),
                .rotors([FaceRotor(center: P(212, 1110), r: 95 / 418, kind: .rotaryDrum)])],
            lampSpecs: [
                FaceLampSpec(point: P(287, 810), d: 0.1256, source: .active("rot.bypass"))])

        m["danger.multichorus"] = FaceLayout(image: "fxface_n_multichorus",
            size: size,
            knobs: [
                FaceKnob(id: "mc.voices", x: 0.2871, y: 0.4171, r: 0.116, angle: 56),
                FaceKnob(id: "mc.rate", x: 0.7177, y: 0.4179, r: 0.0999, angle: 60),
                FaceKnob(id: "mc.depth", x: 0.2799, y: 0.5407, r: 0.0885, angle: 59),
                FaceKnob(id: "mc.delay", x: 0.7201, y: 0.5407, r: 0.0897, angle: 59),
                FaceKnob(id: "mc.detune", x: 0.2823, y: 0.6571, r: 0.0897, angle: 57),
                FaceKnob(id: "mc.width", x: 0.7201, y: 0.6579, r: 0.0897, angle: 56),
                FaceKnob(id: "mc.output", x: 0.4976, y: 0.8581, r: 0.128, angle: 52)],
            toggles: [
                FaceToggle(id: "mc.sync", x: 0.4952, y: 0.7656, r: 0.0718, feather: 0.14, poses: [.flipped, .printed], axis: .horizontal, printedToward: 1)],
            needles: [
                FaceNeedle(pivot: P(194, 290), low: P(108, 205), high: P(300, 205), source: .vu(top: 3), clip: R(80, 171, 328, 294))],
            lampSpecs: [
                FaceLampSpec(point: P(122, 355), d: 0.0807, source: .paramAtLeast("mc.voices", 1)),
                FaceLampSpec(point: P(207, 355), d: 0.0807, source: .paramAtLeast("mc.voices", 6)),
                FaceLampSpec(point: P(292, 355), d: 0.0807, source: .paramAtLeast("mc.voices", 11))])

        m["danger.phazer10"] = FaceLayout(image: "fxface_n_phazer10",
            size: size,
            knobs: [
                FaceKnob(id: "p10.speed", x: 0.5072, y: 0.2153, r: 0.1836, angle: -1),
                FaceKnob(id: "p10.intensity", x: 0.5048, y: 0.4059, r: 0.1836, angle: 0),
                FaceKnob(id: "p10.stages", x: 0.5024, y: 0.5558, r: 0.1148, angle: 0),
                FaceKnob(id: "p10.mode", x: 0.5048, y: 0.6675, r: 0.0981, angle: -3, stops: [-125, -40, 40, 125]),
                FaceKnob(id: "p10.output", x: 0.5024, y: 0.8565, r: 0.134, angle: -1)],
            toggles: [
                FaceToggle(id: "p10.in", x: 0.5024, y: 0.933, r: 0.0813, angles: [45, -45])],
            lampSpecs: [
                FaceLampSpec(point: P(210, 930), d: 0.1256, source: .param("p10.in"))])

        m["danger.tremolo"] = FaceLayout(image: "fxface_n_tremolo",
            size: size,
            knobs: [
                FaceKnob(id: "tr.rate", x: 0.5, y: 0.3349, r: 0.0897, angle: -1),
                FaceKnob(id: "tr.depth", x: 0.5096, y: 0.4833, r: 0.0999, angle: -10),
                FaceKnob(id: "tr.shape", x: 0.3158, y: 0.5853, r: 0.055, angle: -4),
                FaceKnob(id: "tr.phase", x: 0.6866, y: 0.5853, r: 0.055, angle: -1),
                FaceKnob(id: "tr.output", x: 0.5, y: 0.9067, r: 0.0987, angle: -2)],
            buttons: [
                FaceButton(id: "tr.sync", x: 0.3206, y: 0.6699, w: 0.1435, h: 0.0478)],
            toggles: [
                FaceToggle(id: "tr.sync", x: 0.3206, y: 0.7695, r: 0.067, feather: 0.14, poses: [.flipped, .printed], axis: .vertical, printedToward: 1),
                FaceToggle(id: "tr.stereo", x: 0.6507, y: 0.7656, r: 0.067, feather: 0.14, poses: [.printed, .flipped], axis: .vertical)],
            needles: [
                FaceNeedle(pivot: P(212, 300), low: P(112, 210), high: P(302, 205), source: .readout(lo: -1, hi: 1), clip: R(84, 171, 330, 304))],
            lampSpecs: [
                FaceLampSpec(point: P(272, 845), d: 0.0987, source: .readoutPositive)])

        m["danger.smallphazer"] = FaceLayout(image: "fxface_n_smallphazer",
            size: size,
            knobs: [
                FaceKnob(id: "sp.rate", x: 0.5, y: 0.2959, r: 0.1752, angle: -31),
                FaceKnob(id: "sp.output", x: 0.4952, y: 0.492, r: 0.125, angle: 32)],
            buttons: [
                FaceButton(id: "sp.in", x: 0.4952, y: 0.8094, w: 0.2033, h: 0.0678)],
            toggles: [
                FaceToggle(id: "sp.color", x: 0.4952, y: 0.6858, r: 0.0861, angles: [45, -45])],
            lampSpecs: [
                FaceLampSpec(point: P(207, 1125), d: 0.1615, source: .param("sp.in"))])

        m["danger.slicer"] = FaceLayout(image: "fxface_n_slicer",
            size: size,
            knobs: [
                FaceKnob(id: "sl.pattern", x: 0.5024, y: 0.2416, r: 0.1388, angle: 40, stops: [0, -40, -85, -130, 180, 130, 85, 40]),
                FaceKnob(id: "sl.rate", x: 0.5024, y: 0.4083, r: 0.14, angle: 40, stops: [130, 180, -130, -90, -45, 45, 90]),
                FaceKnob(id: "sl.depth", x: 0.2656, y: 0.5439, r: 0.0807, angle: 37),
                FaceKnob(id: "sl.duty", x: 0.7344, y: 0.5415, r: 0.0867, angle: 47),
                FaceKnob(id: "sl.attack", x: 0.2823, y: 0.8708, r: 0.0748, angle: 36),
                FaceKnob(id: "sl.output", x: 0.7177, y: 0.8708, r: 0.0736, angle: 35)],
            buttons: [
                FaceButton(id: "sl.sync", x: 0.2871, y: 0.6539, w: 0.1675, h: 0.0558, printedLit: true),
                FaceButton(id: "sl.hold", x: 0.7177, y: 0.6539, w: 0.1675, h: 0.0558)],
            toggles: [
                FaceToggle(id: "sl.on", x: 0.5024, y: 0.945, r: 0.0718, angles: [45, -45])],
            needles: [
                FaceNeedle(pivot: P(212, 995), low: P(100, 945), high: P(312, 940), source: .outputLevel(minDB: -40, maxDB: 0), clip: R(72, 906, 340, 999))],
            extras: [
                .stepLEDs([P(87, 137), P(122, 137), P(157, 137), P(192, 137), P(227, 137), P(262, 137), P(297, 137), P(332, 137)], d: 26 / 418)],
            litImage: "fxface_n_slicer_lit")

        m["danger.digidelay"] = FaceLayout(image: "fxface_n_digidelay",
            size: size,
            knobs: [
                FaceKnob(id: "dd.timel", x: 0.2656, y: 0.1858, r: 0.1065, angle: -3),
                FaceKnob(id: "dd.timer", x: 0.744, y: 0.1858, r: 0.1053, angle: -3),
                FaceKnob(id: "dd.feedback", x: 0.2703, y: 0.3357, r: 0.0885, angle: -3),
                FaceKnob(id: "dd.width", x: 0.744, y: 0.3365, r: 0.0885, angle: 8),
                FaceKnob(id: "dd.lowcut", x: 0.2656, y: 0.4681, r: 0.0849, angle: -2),
                FaceKnob(id: "dd.highcut", x: 0.7464, y: 0.4689, r: 0.0861, angle: -4),
                FaceKnob(id: "dd.output", x: 0.2751, y: 0.9147, r: 0.122, angle: -10)],
            buttons: [
                FaceButton(id: "dd.sync", x: 0.177, y: 0.6603, w: 0.1675, h: 0.0478),
                FaceButton(id: "dd.link", x: 0.4282, y: 0.6603, w: 0.1675, h: 0.0478),
                FaceButton(id: "dd.tap", x: 0.6818, y: 0.6603, w: 0.1675, h: 0.0478, tap: true)],
            toggles: [
                FaceToggle(id: "dd.sync", x: 0.6077, y: 0.9091, r: 0.0718, feather: 0.14, poses: [.printed, .flipped], axis: .vertical, printedToward: 1),
                FaceToggle(id: "dd.link", x: 0.8349, y: 0.9011, r: 0.0718, feather: 0.14, poses: [.printed, .flipped], axis: .vertical)],
            needles: [
                FaceNeedle(pivot: P(209, 1036), low: P(102, 940), high: P(322, 940), source: .outputLevel(minDB: -36, maxDB: 0), clip: R(74, 906, 350, 1040))],
            extras: [
                .lcdFormat(R(60, 700, 360, 770), tint: LampTint(r: 1.0, g: 0.3, b: 0.15), format: "%.0f")],
            lampSpecs: [
                FaceLampSpec(point: P(367, 828), d: 0.0538, source: .readoutBlink(scale: 0.001))])

        m["danger.reverse"] = FaceLayout(image: "fxface_n_reverse",
            size: size,
            knobs: [
                FaceKnob(id: "rv.time", x: 0.3014, y: 0.2121, r: 0.1429, angle: -46, stops: [-130, -65, 0, 65, 130]),
                FaceKnob(id: "rv.feedback", x: 0.7201, y: 0.2121, r: 0.1465, angle: 55),
                FaceKnob(id: "rv.window", x: 0.2895, y: 0.3892, r: 0.1089, angle: -42),
                FaceKnob(id: "rv.crossfade", x: 0.7201, y: 0.3892, r: 0.1112, angle: 46),
                FaceKnob(id: "rv.tone", x: 0.2823, y: 0.5455, r: 0.1124, angle: -29),
                FaceKnob(id: "rv.output", x: 0.7153, y: 0.5455, r: 0.1172, angle: 38)],
            buttons: [
                FaceButton(id: "rv.bypass", x: 0.2847, y: 0.8931, w: 0.2033, h: 0.0678, tint: .bypassRed)],
            toggles: [
                FaceToggle(id: "rv.sync", x: 0.2847, y: 0.6699, r: 0.0718, feather: 0.14, poses: [.printed, .flipped], axis: .vertical, printedToward: 1),
                FaceToggle(id: "rv.freeze", x: 0.7153, y: 0.6579, r: 0.0718, feather: 0.14, poses: [.flipped, .printed], axis: .vertical)],
            extras: [
                .reverseScope(R(86, 952, 337, 1043))],
            lampSpecs: [
                FaceLampSpec(point: P(294, 1120), d: 0.1435, source: .active("rv.bypass"))])

        m["danger.tapeechounit"] = FaceLayout(image: "fxface_n_tapeecho",
            size: size,
            knobs: [
                FaceKnob(id: "te.time", x: 0.299, y: 0.3668, r: 0.1214, angle: 59),
                FaceKnob(id: "te.feedback", x: 0.7129, y: 0.366, r: 0.1298, angle: -27),
                FaceKnob(id: "te.record", x: 0.2895, y: 0.504, r: 0.0634, angle: -2),
                FaceKnob(id: "te.tone", x: 0.7153, y: 0.5032, r: 0.061, angle: -3),
                FaceKnob(id: "te.wow", x: 0.299, y: 0.5989, r: 0.0778, angle: -14),
                FaceKnob(id: "te.flutter", x: 0.7249, y: 0.5997, r: 0.0766, angle: -14),
                FaceKnob(id: "te.output", x: 0.5, y: 0.8389, r: 0.0873, angle: 40)],
            buttons: [
                FaceButton(id: "te.echo", x: 0.299, y: 0.925, w: 0.1914, h: 0.0598, printedLit: true),
                FaceButton(id: "te.tap", x: 0.7105, y: 0.925, w: 0.1914, h: 0.0598, tap: true)],
            needles: [
                FaceNeedle(pivot: P(209, 960), low: P(100, 865), high: P(305, 862), source: .vu(top: 6), clip: R(72, 828, 333, 964))],
            extras: [
                .rotors([FaceRotor(center: P(140, 205), r: 50 / 418, kind: .readoutSpool), FaceRotor(center: P(272, 205), r: 50 / 418, kind: .readoutSpool), FaceRotor(center: P(208, 283), r: 20 / 418, kind: .readoutRoller)])])

        m["danger.autowah"] = FaceLayout(image: "fxface_n_autowah",
            size: size,
            knobs: [
                FaceKnob(id: "aw.sens", x: 0.2632, y: 0.4442, r: 0.1364, angle: 18),
                FaceKnob(id: "aw.range", x: 0.7344, y: 0.4442, r: 0.1364, angle: -51),
                FaceKnob(id: "aw.q", x: 0.2656, y: 0.5965, r: 0.1208, angle: 22),
                FaceKnob(id: "aw.decay", x: 0.7344, y: 0.5957, r: 0.122, angle: 77)],
            buttons: [
                FaceButton(id: "aw.attack", x: 0.2679, y: 0.7177, w: 0.2033, h: 0.0678),
                FaceButton(id: "aw.bypass", x: 0.7273, y: 0.7177, w: 0.2033, h: 0.0678, tint: .bypassRed)],
            toggles: [
                FaceToggle(id: "aw.dir", x: 0.5, y: 0.8612, r: 0.0813, feather: 0.14, poses: [.flipped, .printed], axis: .vertical)],
            needles: [
                FaceNeedle(pivot: P(207, 355), low: P(93, 293), high: P(325, 290), source: .readout(lo: 0, hi: 1), clip: R(65, 256, 353, 359))],
            lampSpecs: [
                FaceLampSpec(point: P(205, 437), d: 0.0897, source: .readoutLevel(lo: 0, hi: 0.6)),
                FaceLampSpec(point: P(304, 900), d: 0.1256, source: .active("aw.bypass"))])

        m["danger.envfilter"] = FaceLayout(image: "fxface_n_envfilter",
            size: size,
            knobs: [
                FaceKnob(id: "ef.sens", x: 0.2703, y: 0.3596, r: 0.1364, angle: 26),
                FaceKnob(id: "ef.attack", x: 0.7344, y: 0.3596, r: 0.1352, angle: 21),
                FaceKnob(id: "ef.release", x: 0.2727, y: 0.5279, r: 0.1208, angle: -30),
                FaceKnob(id: "ef.cutoff", x: 0.7464, y: 0.5295, r: 0.1244, angle: 43),
                FaceKnob(id: "ef.res", x: 0.2656, y: 0.6914, r: 0.1208, angle: -29),
                FaceKnob(id: "ef.depth", x: 0.7368, y: 0.6914, r: 0.1208, angle: 41)],
            toggles: [
                FaceToggle(id: "ef.mode", x: 0.2488, y: 0.8732, r: 0.0861, feather: 0.14, poses: [.flipped, .centre, .printed], axis: .vertical, printedToward: 1),
                FaceToggle(id: "ef.dir", x: 0.7632, y: 0.8652, r: 0.0813, feather: 0.14, poses: [.flipped, .printed], axis: .vertical)],
            needles: [
                FaceNeedle(pivot: P(209, 300), low: P(78, 225), high: P(338, 222), source: .readout(lo: 0, hi: 1), clip: R(50, 188, 366, 304))],
            lampSpecs: [
                FaceLampSpec(point: P(209, 1085), d: 0.1077, source: .readoutLevel(lo: 0, hi: 0.5))])

        m["danger.filterc"] = FaceLayout(image: "fxface_n_filterc",
            size: size,
            knobs: [
                FaceKnob(id: "fc.cutoff", x: 0.323, y: 0.3716, r: 0.1274, angle: -12),
                FaceKnob(id: "fc.res", x: 0.7129, y: 0.3676, r: 0.1214, angle: 7),
                FaceKnob(id: "fc.drive", x: 0.2823, y: 0.5319, r: 0.1071, angle: 1),
                FaceKnob(id: "fc.keytrack", x: 0.7081, y: 0.5271, r: 0.0891, angle: 1),
                FaceKnob(id: "fc.env", x: 0.2823, y: 0.6826, r: 0.1244, angle: 2),
                FaceKnob(id: "fc.output", x: 0.7081, y: 0.6826, r: 0.1244, angle: 2)],
            toggles: [
                FaceToggle(id: "fc.slope", x: 0.2273, y: 0.8652, r: 0.0766, feather: 0.14, poses: [.flipped, .printed], axis: .vertical, printedToward: 1, radio: 0),
                FaceToggle(id: "fc.slope", x: 0.4545, y: 0.8652, r: 0.0766, feather: 0.14, poses: [.flipped, .printed], axis: .vertical, printedToward: 1, radio: 1)],
            needles: [
                FaceNeedle(pivot: P(210, 318), low: P(100, 240), high: P(305, 232), source: .vu(top: 3), clip: R(72, 198, 333, 322))],
            lampSpecs: [
                FaceLampSpec(point: P(318, 1080), d: 0.1256, source: .active("fc.bypass"))])

        m["danger.formant"] = FaceLayout(image: "fxface_n_formant",
            size: size,
            knobs: [
                FaceKnob(id: "ff.vowela", x: 0.2727, y: 0.2313, r: 0.1334, angle: 27),
                FaceKnob(id: "ff.vowelb", x: 0.7392, y: 0.2305, r: 0.1334, angle: 29),
                FaceKnob(id: "ff.morph", x: 0.2751, y: 0.3923, r: 0.0915, angle: 23),
                FaceKnob(id: "ff.res", x: 0.7416, y: 0.3923, r: 0.0915, angle: 25),
                FaceKnob(id: "ff.output", x: 0.7512, y: 0.874, r: 0.116, angle: 27)],
            toggles: [
                FaceToggle(id: "ff.bypass", x: 0.1675, y: 0.8573, r: 0.0766, feather: 0.14, poses: [.flipped, .printed], axis: .vertical)],
            needles: [
                FaceNeedle(pivot: P(209, 745), low: P(86, 660), high: P(340, 662), source: .vu(top: 3), clip: R(58, 626, 368, 749))],
            extras: [
                .readoutKeys([R(39, 826, 101, 886), R(111, 826, 173, 886), R(181, 826, 243, 886), R(251, 826, 313, 886), R(321, 826, 383, 886)], tint: LampTint(r: 1.0, g: 0.72, b: 0.35)),
                .vowelLetter(R(166, 917, 254, 963), tint: LampTint(r: 1.0, g: 0.55, b: 0.15))],
            lampSpecs: [
                FaceLampSpec(point: P(172, 1080), d: 0.1256, source: .active("ff.bypass"))])

        m["danger.filterm"] = FaceLayout(image: "fxface_n_filterm",
            size: size,
            knobs: [
                FaceKnob(id: "fm2.cutoff", x: 0.2847, y: 0.2209, r: 0.1118, angle: -35),
                FaceKnob(id: "fm2.emphasis", x: 0.7273, y: 0.2209, r: 0.113, angle: 53),
                FaceKnob(id: "fm2.contour", x: 0.2895, y: 0.4027, r: 0.0867, angle: -134),
                FaceKnob(id: "fm2.drive", x: 0.7249, y: 0.4035, r: 0.0915, angle: 57),
                FaceKnob(id: "fm2.keytrack", x: 0.2943, y: 0.571, r: 0.1083, angle: 72),
                FaceKnob(id: "fm2.output", x: 0.7297, y: 0.5718, r: 0.1083, angle: 52),
                FaceKnob(id: "fm2.poles", x: 0.2871, y: 0.7512, r: 0.0778, angle: 45, stops: [-90, -30, 90, 30])],
            toggles: [
                FaceToggle(id: "fm2.bypass", x: 0.6794, y: 0.8812, r: 0.0813, feather: 0.14, poses: [.printed, .flipped], axis: .horizontal, printedToward: 1)],
            lampSpecs: [
                FaceLampSpec(point: P(304, 935), d: 0.1615, source: .active("fm2.bypass"))])

        m["danger.filterphazer"] = FaceLayout(image: "fxface_n_filterphazer",
            size: size,
            knobs: [
                FaceKnob(id: "fp.cutoff", x: 0.2703, y: 0.1699, r: 0.122, angle: 30),
                FaceKnob(id: "fp.res", x: 0.7249, y: 0.1699, r: 0.1208, angle: -60),
                FaceKnob(id: "fp.rate", x: 0.2775, y: 0.4872, r: 0.1059, angle: -22),
                FaceKnob(id: "fp.feedback", x: 0.7464, y: 0.4872, r: 0.1071, angle: 39),
                FaceKnob(id: "fp.depth", x: 0.2751, y: 0.6372, r: 0.1172, angle: -20),
                FaceKnob(id: "fp.output", x: 0.7321, y: 0.6372, r: 0.1232, angle: -68)],
            buttons: [
                FaceButton(id: "fp.mode", x: 0.299, y: 0.7616, w: 0.1914, h: 0.0638)],
            toggles: [
                FaceToggle(id: "fp.sync", x: 0.5263, y: 0.8931, r: 0.0813, feather: 0.14, poses: [.flipped, .printed], axis: .horizontal, printedToward: 1)],
            needles: [
                FaceNeedle(pivot: P(215, 500), low: P(100, 438), high: P(320, 432), source: .readout(lo: 0, hi: 1), clip: R(72, 398, 348, 504))],
            lampSpecs: [
                FaceLampSpec(point: P(302, 955), d: 0.1435, source: .active("fp.bypass"))])

        m["danger.filterr"] = FaceLayout(image: "fxface_n_filterr",
            size: size,
            knobs: [
                FaceKnob(id: "fr.cutoff", x: 0.5215, y: 0.2073, r: 0.1627, angle: 42),
                FaceKnob(id: "fr.res", x: 0.5335, y: 0.4043, r: 0.1549, angle: 39),
                FaceKnob(id: "fr.env", x: 0.2823, y: 0.5797, r: 0.0981, angle: 35),
                FaceKnob(id: "fr.keytrack", x: 0.7416, y: 0.5797, r: 0.0993, angle: 38),
                FaceKnob(id: "fr.highpass", x: 0.3038, y: 0.7416, r: 0.0999, angle: 28),
                FaceKnob(id: "fr.output", x: 0.7512, y: 0.7424, r: 0.1094, angle: 29)],
            toggles: [
                FaceToggle(id: "fr.slope", x: 0.244, y: 0.8812, r: 0.0766, angles: [45, -45]),
                FaceToggle(id: "fr.polarity", x: 0.7464, y: 0.8772, r: 0.0766, angles: [-45, 45])],
            lampSpecs: [
                FaceLampSpec(point: P(212, 1105), d: 0.0897, source: .paramAtLeast("fr.slope", 1))])

        m["danger.lfofilter"] = FaceLayout(image: "fxface_n_lfofilter",
            size: size,
            knobs: [
                FaceKnob(id: "lf.cutoff", x: 0.2703, y: 0.1659, r: 0.1447, angle: -3),
                FaceKnob(id: "lf.res", x: 0.7703, y: 0.1659, r: 0.1214, angle: 0),
                FaceKnob(id: "lf.rate", x: 0.256, y: 0.3405, r: 0.1089, angle: -1),
                FaceKnob(id: "lf.depth", x: 0.7584, y: 0.3405, r: 0.1089, angle: 1),
                FaceKnob(id: "lf.phase", x: 0.2632, y: 0.4833, r: 0.0706, angle: -1),
                FaceKnob(id: "lf.output", x: 0.7608, y: 0.4833, r: 0.0706, angle: -3)],
            toggles: [
                FaceToggle(id: "lf.wave", x: 0.2727, y: 0.8254, r: 0.0957, angles: [-120, -30, 60, 150]),
                FaceToggle(id: "lf.sync", x: 0.7632, y: 0.8373, r: 0.0766, feather: 0.14, poses: [.flipped, .printed], axis: .vertical, printedToward: 1)],
            needles: [
                FaceNeedle(pivot: P(209, 860), low: P(92, 790), high: P(330, 788), source: .readout(lo: -1, hi: 1), clip: R(64, 754, 358, 864))],
            lampSpecs: [
                FaceLampSpec(point: P(209, 930), d: 0.0897, source: .readoutPositive)])

        m["danger.wah"] = FaceLayout(image: "fxface_n_wah",
            size: size,
            knobs: [
                FaceKnob(id: "wah.range", x: 0.2775, y: 0.2145, r: 0.1555, angle: -36),
                FaceKnob(id: "wah.q", x: 0.7249, y: 0.2145, r: 0.1531, angle: 47),
                FaceKnob(id: "wah.output", x: 0.5024, y: 0.8644, r: 0.1346, angle: 50)],
            buttons: [
                FaceButton(id: "wah.bypass", x: 0.2081, y: 0.638, w: 0.2153, h: 0.0718, tint: .bypassRed)],
            sliders: [
                FaceSlider(id: "wah.position", x: 0.6699, y0: 0.3668, y1: 0.7217, capW: 0.1555, capH: 0.0598, printedY: 0.5303, follow: (id: "wah.auto", step: 1))],
            toggles: [
                FaceToggle(id: "wah.auto", x: 0.2033, y: 0.4266, r: 0.0813, feather: 0.14, poses: [.flipped, .printed], axis: .vertical)],
            lampSpecs: [
                FaceLampSpec(point: P(87, 920), d: 0.0987, source: .active("wah.bypass"))])

        m["danger.ambience"] = FaceLayout(image: "fxface_n_ambience",
            size: size,
            knobs: [
                FaceKnob(id: "am.size", x: 0.2703, y: 0.3293, r: 0.1382, angle: 1),
                FaceKnob(id: "am.decay", x: 0.7392, y: 0.3293, r: 0.1382, angle: 1),
                FaceKnob(id: "am.predelay", x: 0.2799, y: 0.4976, r: 0.0801, angle: -2),
                FaceKnob(id: "am.diffusion", x: 0.7368, y: 0.4976, r: 0.0801, angle: 0),
                FaceKnob(id: "am.damping", x: 0.2775, y: 0.6396, r: 0.0813, angle: -1),
                FaceKnob(id: "am.width", x: 0.7368, y: 0.6404, r: 0.0825, angle: 0),
                FaceKnob(id: "am.output", x: 0.5, y: 0.9011, r: 0.1262, angle: -2)],
            toggles: [
                FaceToggle(id: "am.mode", x: 0.3636, y: 0.7416, r: 0.0766, angles: [45, -45])],
            needles: [
                FaceNeedle(pivot: P(215, 270), low: P(100, 205), high: P(330, 205), source: .outputLevel(minDB: -24, maxDB: 0), clip: R(72, 171, 358, 274))],
            lampSpecs: [
                FaceLampSpec(point: P(322, 928), d: 0.0897, source: .active("am.bypass"))])

        m["danger.converoom"] = FaceLayout(image: "fxface_n_converoom",
            size: size,
            knobs: [
                FaceKnob(id: "cr.size", x: 0.2799, y: 0.2632, r: 0.14, angle: -2),
                FaceKnob(id: "cr.predelay", x: 0.7392, y: 0.2679, r: 0.0969, angle: -3),
                FaceKnob(id: "cr.decay", x: 0.2799, y: 0.4219, r: 0.14, angle: -2),
                FaceKnob(id: "cr.early", x: 0.7416, y: 0.4211, r: 0.1017, angle: -2),
                FaceKnob(id: "cr.lowcut", x: 0.2727, y: 0.5678, r: 0.0873, angle: -4),
                FaceKnob(id: "cr.highcut", x: 0.7297, y: 0.567, r: 0.0873, angle: -1),
                FaceKnob(id: "cr.output", x: 0.3014, y: 0.8509, r: 0.1453, angle: -1)],
            buttons: [
                FaceButton(id: "cr.room", x: 0.1818, y: 0.1555, w: 0.1053, h: 0.0447, stepBy: -1),
                FaceButton(id: "cr.room", x: 0.8158, y: 0.1555, w: 0.1053, h: 0.0447, stepBy: 1),
                FaceButton(id: "cr.room", x: 0.7033, y: 0.8094, w: 0.1388, h: 0.0463, printedLit: true, opensImpulse: true)],
            toggles: [
                FaceToggle(id: "cr.stereo", x: 0.7033, y: 0.8971, r: 0.0718, feather: 0.14, poses: [.flipped, .printed], axis: .vertical)],
            needles: [
                FaceNeedle(pivot: P(230, 965), low: P(105, 890), high: P(322, 885), source: .outputLevel(minDB: -30, maxDB: 0), clip: R(77, 851, 350, 969))],
            extras: [
                .paramText(R(100, 170, 318, 225), tint: LampTint(r: 1.0, g: 0.62, b: 0.18), id: "cr.room")])

        m["danger.digireverb"] = FaceLayout(image: "fxface_n_digireverb",
            size: size,
            knobs: [
                FaceKnob(id: "dr.algorithm", x: 0.2919, y: 0.2791, r: 0.1023, angle: -32, stops: [-123, -100, -74, -51, 54, 76, 99, 121]),
                FaceKnob(id: "dr.decay", x: 0.7608, y: 0.2807, r: 0.0999, angle: 31),
                FaceKnob(id: "dr.predelay", x: 0.2847, y: 0.4266, r: 0.0778, angle: -40),
                FaceKnob(id: "dr.diffusion", x: 0.7632, y: 0.4266, r: 0.0778, angle: 53),
                FaceKnob(id: "dr.modrate", x: 0.2799, y: 0.5558, r: 0.0754, angle: -49),
                FaceKnob(id: "dr.moddepth", x: 0.7656, y: 0.5558, r: 0.0766, angle: 39),
                FaceKnob(id: "dr.highcut", x: 0.2847, y: 0.681, r: 0.0789, angle: 31),
                FaceKnob(id: "dr.output", x: 0.7656, y: 0.681, r: 0.0789, angle: 39)],
            buttons: [
                FaceButton(id: "dr.freeze", x: 0.2225, y: 0.7839, w: 0.1435, h: 0.0359),
                FaceButton(id: "dr.tap", x: 0.6531, y: 0.7839, w: 0.1555, h: 0.0399, tap: true)],
            needles: [
                FaceNeedle(pivot: P(200, 1170), low: P(80, 1100), high: P(340, 1100), source: .vu(top: 3), clip: R(52, 1066, 368, 1174))],
            extras: [
                .algoLCD(R(36, 155, 384, 203), tint: LampTint(r: 1.0, g: 0.6, b: 0.1), id: "dr.algorithm")],
            lampSpecs: [
                FaceLampSpec(point: P(178, 970), d: 0.0718, source: .param("dr.freeze")),
                FaceLampSpec(point: P(358, 970), d: 0.0718, source: .readoutBlink(scale: 1))])

        m["danger.direct"] = FaceLayout(image: "fxface_n_direct",
            size: size,
            knobs: [
                FaceKnob(id: "di.delayl", x: 0.2871, y: 0.2536, r: 0.1118, angle: -133),
                FaceKnob(id: "di.delayr", x: 0.7201, y: 0.2552, r: 0.1035, angle: 28),
                FaceKnob(id: "di.levell", x: 0.2871, y: 0.3979, r: 0.1059, angle: -33),
                FaceKnob(id: "di.levelr", x: 0.7225, y: 0.4003, r: 0.1023, angle: 92),
                FaceKnob(id: "di.diffusion", x: 0.2919, y: 0.5478, r: 0.1071, angle: 57),
                FaceKnob(id: "di.width", x: 0.7225, y: 0.5478, r: 0.1047, angle: -45),
                FaceKnob(id: "di.output", x: 0.5096, y: 0.9019, r: 0.1406, angle: -12)],
            toggles: [
                FaceToggle(id: "di.link", x: 0.1962, y: 0.7656, r: 0.0718, angles: [45, -45]),
                FaceToggle(id: "di.polarity", x: 0.6627, y: 0.764, r: 0.0718, angles: [-45, 45])],
            needles: [
                FaceNeedle(pivot: P(209, 905), low: P(92, 845), high: P(340, 845), source: .vu(top: 6), clip: R(64, 811, 368, 909))],
            extras: [
                .reflectionScope(R(56, 122, 368, 192))],
            lampSpecs: [
                FaceLampSpec(point: P(165, 960), d: 0.0807, source: .param("di.link")),
                FaceLampSpec(point: P(352, 960), d: 0.0807, source: .param("di.polarity"))])

        m["danger.gatedreverb"] = FaceLayout(image: "fxface_n_gatedreverb",
            size: size,
            knobs: [
                FaceKnob(id: "gr.size", x: 0.299, y: 0.1667, r: 0.1262, angle: -8),
                FaceKnob(id: "gr.gatetime", x: 0.7488, y: 0.1699, r: 0.119, angle: -9),
                FaceKnob(id: "gr.predelay", x: 0.2967, y: 0.323, r: 0.0909, angle: -18),
                FaceKnob(id: "gr.threshold", x: 0.7392, y: 0.3238, r: 0.0789, angle: -9),
                FaceKnob(id: "gr.hold", x: 0.2919, y: 0.4553, r: 0.0921, angle: -11),
                FaceKnob(id: "gr.release", x: 0.7464, y: 0.4561, r: 0.0897, angle: -16),
                FaceKnob(id: "gr.diffusion", x: 0.2799, y: 0.5909, r: 0.1124, angle: 1),
                FaceKnob(id: "gr.output", x: 0.7273, y: 0.5917, r: 0.1077, angle: 3)],
            toggles: [
                FaceToggle(id: "gr.trigger", x: 0.2249, y: 0.7376, r: 0.0766, feather: 0.14, poses: [.printed, .flipped], axis: .vertical, printedToward: 1),
                FaceToggle(id: "gr.reverse", x: 0.7751, y: 0.7217, r: 0.0766, feather: 0.14, poses: [.printed, .flipped], axis: .vertical)],
            needles: [
                FaceNeedle(pivot: P(209, 1170), low: P(88, 1090), high: P(340, 1090), source: .outputLevel(minDB: -60, maxDB: 0), clip: R(60, 1056, 368, 1174))],
            lampSpecs: [
                FaceLampSpec(point: P(209, 920), d: 0.1256, source: .readoutPositive)])

        m["danger.hallreverb"] = FaceLayout(image: "fxface_n_hallreverb",
            size: size,
            knobs: [
                FaceKnob(id: "hr.size", x: 0.2584, y: 0.2161, r: 0.1411, angle: 44),
                FaceKnob(id: "hr.decay", x: 0.7225, y: 0.2161, r: 0.1376, angle: -40),
                FaceKnob(id: "hr.predelay", x: 0.2703, y: 0.3573, r: 0.1005, angle: -93),
                FaceKnob(id: "hr.diffusion", x: 0.7273, y: 0.3573, r: 0.1017, angle: 22),
                FaceKnob(id: "hr.lowdecay", x: 0.2703, y: 0.4761, r: 0.1017, angle: -12),
                FaceKnob(id: "hr.highdamp", x: 0.7273, y: 0.4761, r: 0.1017, angle: 60),
                FaceKnob(id: "hr.width", x: 0.2703, y: 0.5933, r: 0.1017, angle: 80),
                FaceKnob(id: "hr.output", x: 0.7273, y: 0.5933, r: 0.1029, angle: 2)],
            buttons: [
                FaceButton(id: "hr.freeze", x: 0.3062, y: 0.6954, w: 0.2751, h: 0.0439)],
            toggles: [
                FaceToggle(id: "hr.bypass", x: 0.4904, y: 0.925, r: 0.0813, angles: [-45, 45])],
            needles: [
                FaceNeedle(pivot: P(209, 1075), low: P(88, 1022), high: P(330, 1020), source: .outputLevel(minDB: -60, maxDB: 0), clip: R(60, 986, 358, 1079))],
            lampSpecs: [
                FaceLampSpec(point: P(300, 872), d: 0.1346, source: .param("hr.freeze"))])

        m["danger.inverse"] = FaceLayout(image: "fxface_n_inverse",
            size: size,
            knobs: [
                FaceKnob(id: "iv.rise", x: 0.2727, y: 0.1563, r: 0.1178, angle: -149),
                FaceKnob(id: "iv.tail", x: 0.7344, y: 0.1587, r: 0.113, angle: 39),
                FaceKnob(id: "iv.predelay", x: 0.2775, y: 0.2974, r: 0.0891, angle: -38),
                FaceKnob(id: "iv.size", x: 0.7344, y: 0.2967, r: 0.0903, angle: 38),
                FaceKnob(id: "iv.diffusion", x: 0.2751, y: 0.4139, r: 0.0951, angle: -31),
                FaceKnob(id: "iv.highcut", x: 0.7344, y: 0.4187, r: 0.0891, angle: 70),
                FaceKnob(id: "iv.width", x: 0.2775, y: 0.5359, r: 0.0891, angle: -55),
                FaceKnob(id: "iv.output", x: 0.7321, y: 0.5359, r: 0.0915, angle: 1),
                FaceKnob(id: "iv.mod", x: 0.2632, y: 0.886, r: 0.0742, angle: -40),
                FaceKnob(id: "iv.damp", x: 0.7201, y: 0.8852, r: 0.0801, angle: 42)],
            buttons: [
                FaceButton(id: "iv.sync", x: 0.2871, y: 0.6156, w: 0.2273, h: 0.0359),
                FaceButton(id: "iv.hold", x: 0.6196, y: 0.6156, w: 0.2273, h: 0.0359, printedLit: true)],
            toggles: [
                FaceToggle(id: "iv.modon", x: 0.2488, y: 0.8054, r: 0.0718, angles: [45, -45]),
                FaceToggle(id: "iv.dampon", x: 0.7225, y: 0.7935, r: 0.0718, angles: [-45, 45])],
            needles: [
                FaceNeedle(pivot: P(225, 965), low: P(95, 890), high: P(330, 888), source: .vu(top: 6), clip: R(67, 854, 358, 969))],
            lampSpecs: [
                FaceLampSpec(point: P(350, 772), d: 0.0718, source: .param("iv.hold"))])

        m["danger.roomreverb"] = FaceLayout(image: "fxface_n_roomreverb",
            size: size,
            knobs: [
                FaceKnob(id: "rr.size", x: 0.2656, y: 0.1539, r: 0.1328, angle: 0),
                FaceKnob(id: "rr.decay", x: 0.7416, y: 0.1555, r: 0.1328, angle: 2),
                FaceKnob(id: "rr.predelay", x: 0.2632, y: 0.3118, r: 0.0718, angle: -1),
                FaceKnob(id: "rr.diffusion", x: 0.7416, y: 0.3118, r: 0.0706, angle: 1),
                FaceKnob(id: "rr.early", x: 0.2632, y: 0.4537, r: 0.073, angle: 0),
                FaceKnob(id: "rr.highdamp", x: 0.7416, y: 0.4537, r: 0.0706, angle: 0),
                FaceKnob(id: "rr.width", x: 0.2632, y: 0.5997, r: 0.073, angle: 0),
                FaceKnob(id: "rr.output", x: 0.744, y: 0.5997, r: 0.073, angle: 0)],
            buttons: [
                FaceButton(id: "rr.bypass", x: 0.1531, y: 0.8971, w: 0.1435, h: 0.0478, printedLit: true, invert: true)],
            toggles: [
                FaceToggle(id: "rr.room", x: 0.5, y: 0.9051, r: 0.0813, angles: [45, 0, -45])],
            needles: [
                FaceNeedle(pivot: P(209, 1000), low: P(88, 935), high: P(334, 935), source: .readout(lo: -24, hi: 24), clip: R(60, 901, 362, 1004))],
            lampSpecs: [
                FaceLampSpec(point: P(349, 1125), d: 0.1077, source: .active("rr.bypass"))])

        m["danger.springreverb"] = FaceLayout(image: "fxface_n_springreverb",
            size: size,
            knobs: [
                FaceKnob(id: "sr.dwell", x: 0.2488, y: 0.3724, r: 0.1328, angle: -43),
                FaceKnob(id: "sr.decay", x: 0.7081, y: 0.3708, r: 0.1292, angle: 51),
                FaceKnob(id: "sr.tone", x: 0.2656, y: 0.5167, r: 0.1136, angle: -38),
                FaceKnob(id: "sr.tension", x: 0.7081, y: 0.5152, r: 0.1112, angle: 41)],
            buttons: [
                FaceButton(id: "sr.drip", x: 0.2632, y: 0.638, w: 0.1794, h: 0.0598),
                FaceButton(id: "sr.bypass", x: 0.7105, y: 0.638, w: 0.1794, h: 0.0598, printedLit: true, invert: true)],
            toggles: [
                FaceToggle(id: "sr.springs", x: 0.4904, y: 0.7815, r: 0.0837, feather: 0.14, poses: [.printed, .centre, .flipped], axis: .horizontal)],
            extras: [
                .shake(R(70, 200, 345, 312), amount: 2.5)])

        m["danger.studio"] = FaceLayout(image: "fxface_n_studio",
            size: size,
            knobs: [
                FaceKnob(id: "st.size", x: 0.2847, y: 0.1619, r: 0.1441, angle: 34),
                FaceKnob(id: "st.decay", x: 0.7177, y: 0.1619, r: 0.1441, angle: 46),
                FaceKnob(id: "st.predelay", x: 0.2823, y: 0.3158, r: 0.0957, angle: 24),
                FaceKnob(id: "st.early", x: 0.2847, y: 0.4522, r: 0.1094, angle: 33),
                FaceKnob(id: "st.damping", x: 0.7129, y: 0.4522, r: 0.1106, angle: 32),
                FaceKnob(id: "st.width", x: 0.2775, y: 0.5941, r: 0.1142, angle: 31),
                FaceKnob(id: "st.output", x: 0.7105, y: 0.5933, r: 0.1118, angle: 22)],
            buttons: [
                FaceButton(id: "st.diffusion", x: 0.7033, y: 0.311, w: 0.1794, h: 0.0598)],
            toggles: [
                FaceToggle(id: "st.space", x: 0.3636, y: 0.9091, r: 0.0813, angles: [45, 0, -45])],
            needles: [
                FaceNeedle(pivot: P(204, 995), low: P(92, 955), high: P(325, 950), source: .vu(top: 3), clip: R(64, 916, 353, 999))],
            lampSpecs: [
                FaceLampSpec(point: P(317, 1135), d: 0.1435, source: .active("st.bypass"))])

        m["danger.imager"] = FaceLayout(image: "fxface_n_imager",
            size: size,
            knobs: [
                FaceKnob(id: "im.width", x: 0.2847, y: 0.2081, r: 0.1388, angle: 44),
                FaceKnob(id: "im.balance", x: 0.7249, y: 0.2089, r: 0.14, angle: 6),
                FaceKnob(id: "im.bassmono", x: 0.2679, y: 0.4131, r: 0.0849, angle: -33, stops: [-140, 140]),
                FaceKnob(id: "im.bassfreq", x: 0.7344, y: 0.4123, r: 0.113, angle: 40),
                FaceKnob(id: "im.delay", x: 0.2823, y: 0.5917, r: 0.1178, angle: 50),
                FaceKnob(id: "im.output", x: 0.7368, y: 0.5917, r: 0.119, angle: 0)],
            toggles: [
                FaceToggle(id: "im.monocheck", x: 0.177, y: 0.8971, r: 0.0718, angles: [45, -45]),
                FaceToggle(id: "im.phase", x: 0.6435, y: 0.8931, r: 0.0718, feather: 0.14, poses: [.lean(-130), .lean(130)], axis: .horizontal)],
            extras: [
                .correlationBar(R(64, 932, 354, 962))],
            lampSpecs: [
                FaceLampSpec(point: P(164, 1120), d: 0.0987, source: .param("im.monocheck")),
                FaceLampSpec(point: P(354, 1120), d: 0.0987, source: .param("im.phase"))])
        return m
    }()
}

/// Where each part-two knob's value tag sits (knob radii below the centre), measured from the art.
enum NewFaceTags2 {
    static let top: [String: CGFloat] = [
        "am.damping": 1.824,
        "am.decay": 1.489,
        "am.diffusion": 1.701,
        "am.output": 1.289,
        "am.predelay": 1.672,
        "am.size": 1.472,
        "am.width": 1.768,
        "aw.decay": 1.333,
        "aw.q": 1.822,
        "aw.range": 1.368,
        "aw.sens": 1.772,
        "cr.decay": 1.077,
        "cr.early": 1.106,
        "cr.output": 1.07,
        "cr.predelay": 1.111,
        "cr.size": 1.077,
        "dd.highcut": 1.778,
        "dd.lowcut": 1.127,
        "dd.timel": 1.73,
        "dd.timer": 1.75,
        "di.delayl": 1.604,
        "di.delayr": 1.688,
        "di.diffusion": 1.43,
        "di.levell": 1.853,
        "di.levelr": 1.825,
        "di.output": 1.123,
        "di.width": 1.463,
        "dr.decay": 1.102,
        "dr.diffusion": 1.908,
        "dr.highcut": 1.788,
        "dr.moddepth": 1.844,
        "dr.modrate": 1.81,
        "dr.output": 1.818,
        "dr.predelay": 1.877,
        "ef.attack": 1.717,
        "ef.depth": 1.386,
        "ef.release": 1.386,
        "ef.res": 1.406,
        "ef.sens": 1.702,
        "fc.cutoff": 1.465,
        "fc.drive": 1.877,
        "fc.env": 1.423,
        "fc.keytrack": 1.664,
        "fc.output": 1.423,
        "fc.res": 1.478,
        "fl.delay": 1.184,
        "fl.depth": 1.091,
        "fl.feedback": 1.171,
        "fl.output": 1.084,
        "fl.rate": 1.82,
        "fm.carrier": 1.269,
        "fm.feedback": 1.2,
        "fm.index": 2.079,
        "fm.modrate": 1.267,
        "fm.output": 1.16,
        "fm.spread": 1.78,
        "fm2.cutoff": 1.112,
        "fm2.drive": 1.124,
        "fm2.emphasis": 1.101,
        "fm2.keytrack": 1.127,
        "fm2.output": 1.127,
        "fm2.poles": 1.415,
        "fp.depth": 1.776,
        "fp.feedback": 2.19,
        "fp.output": 1.689,
        "fr.cutoff": 1.632,
        "fr.highpass": 1.868,
        "gr.diffusion": 1.426,
        "gr.gatetime": 1.849,
        "gr.hold": 1.792,
        "gr.output": 1.444,
        "gr.predelay": 1.789,
        "gr.release": 1.813,
        "gr.size": 1.517,
        "gr.threshold": 2.03,
        "hr.decay": 1.687,
        "hr.diffusion": 1.576,
        "hr.highdamp": 1.506,
        "hr.lowdecay": 1.506,
        "hr.output": 1.535,
        "hr.predelay": 1.595,
        "hr.size": 1.644,
        "hr.width": 1.553,
        "im.balance": 1.624,
        "im.bassfreq": 1.693,
        "im.bassmono": 1.915,
        "im.delay": 1.868,
        "im.output": 1.889,
        "im.width": 1.466,
        "iv.damp": 2.269,
        "iv.diffusion": 1.132,
        "iv.mod": 2.419,
        "iv.size": 1.113,
        "iv.tail": 1.101,
        "iv.width": 1.128,
        "lf.cutoff": 1.107,
        "lf.depth": 1.099,
        "lf.output": 1.424,
        "lf.phase": 2.373,
        "lf.rate": 1.099,
        "lf.res": 1.103,
        "mc.delay": 1.12,
        "mc.depth": 1.135,
        "mc.detune": 1.12,
        "mc.output": 1.084,
        "mc.rate": 1.102,
        "mc.voices": 1.835,
        "mc.width": 2.107,
        "ot.bias": 1.644,
        "ot.depth": 1.6,
        "ot.output": 2.014,
        "ot.shape": 1.391,
        "p10.intensity": 1.199,
        "p10.mode": 2.171,
        "p10.speed": 1.225,
        "p10.stages": 1.75,
        "p90.output": 1.758,
        "p90.speed": 1.557,
        "rot.accel": 1.248,
        "rot.balance": 2.314,
        "rr.decay": 1.225,
        "rr.diffusion": 1.525,
        "rr.early": 1.377,
        "rr.highdamp": 1.559,
        "rr.output": 1.41,
        "rr.predelay": 1.5,
        "rr.size": 1.279,
        "rr.width": 1.41,
        "rv.crossfade": 1.677,
        "rv.feedback": 1.78,
        "rv.output": 1.224,
        "rv.time": 1.824,
        "rv.tone": 1.702,
        "rv.window": 1.714,
        "sl.pattern": 1.655,
        "sl.rate": 1.077,
        "sp.output": 1.722,
        "sp.rate": 1.57,
        "sr.dwell": 1.73,
        "sr.tension": 1.892,
        "sr.tone": 1.789,
        "st.damping": 1.686,
        "st.decay": 1.577,
        "st.early": 1.705,
        "st.output": 1.754,
        "st.predelay": 1.85,
        "st.size": 1.577,
        "st.width": 1.236,
        "te.feedback": 1.493,
        "te.flutter": 1.469,
        "te.record": 1.774,
        "te.time": 1.103,
        "te.tone": 1.882,
        "te.wow": 1.477,
        "tr.output": 1.115,
        "tr.rate": 2.16
    ]
}
