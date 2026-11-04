// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The 500-series faces (DAWBREAKER_500_Series_Complete_PNGs)
//
// Generated from the supplied 793 × 1983 panels. Knob centres and turning radii were measured
// from the art (cap and skirt fitting), as was each printed pointer's angle (`angle`, degrees,
// 0 = up, clockwise); a knob turns by (value angle − printed angle) so the cap's own pointer
// shows the value. Selectors use the printed choice positions (`stops`). Switches are the
// printed keys with a lit / unlit state; the BANDPRESS, BRICK and TUNER needles were removed
// from the art and drawn live from the pivot measured off each printed scale.

extension ApprovedFaces {
    static let series500: [String: FaceLayout] = {
        var m: [String: FaceLayout] = [:]
        m["danger.bandpress"] = FaceLayout(image: "fxface_bandpress", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "bandpress.lowx", x: 0.2900, y: 0.4111, r: 0.0963, angle: 4),
            FaceKnob(id: "bandpress.highx", x: 0.7057, y: 0.4112, r: 0.0959, angle: -2),
            FaceKnob(id: "bandpress.lowt", x: 0.2036, y: 0.5619, r: 0.0902, angle: 2),
            FaceKnob(id: "bandpress.midt", x: 0.5006, y: 0.5619, r: 0.0904, angle: 0),
            FaceKnob(id: "bandpress.hight", x: 0.7970, y: 0.5620, r: 0.0903, angle: 0),
            FaceKnob(id: "bandpress.ratio", x: 0.2935, y: 0.7082, r: 0.0906, angle: 2),
            FaceKnob(id: "bandpress.release", x: 0.7048, y: 0.7080, r: 0.0909, angle: 4),
            FaceKnob(id: "bandpress.output", x: 0.4991, y: 0.8328, r: 0.0943, angle: 4)], needles: [FaceNeedle(pivot: FaceLayout.n(400.0, 944.0, 793, 1983), low: FaceLayout.n(227.5, 502.5, 793, 1983), high: FaceLayout.n(572.5, 502.5, 793, 1983), source: .gainReduction(maxDB: 20), clip: CGRect(x: 0.1892, y: 0.1826, width: 0.6242, height: 0.1200))])
        m["danger.brick"] = FaceLayout(image: "fxface_brick", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "brick.ceiling", x: 0.4990, y: 0.4872, r: 0.1315, angle: 2),
            FaceKnob(id: "brick.gain", x: 0.2652, y: 0.6743, r: 0.1187, angle: 0),
            FaceKnob(id: "brick.release", x: 0.7260, y: 0.6745, r: 0.1191, angle: 2)], needles: [FaceNeedle(pivot: FaceLayout.n(398.0, 1001.0, 793, 1983), low: FaceLayout.n(215.0, 540.0, 793, 1983), high: FaceLayout.n(580.0, 537.5, 793, 1983), source: .gainReduction(maxDB: 20), clip: CGRect(x: 0.1955, y: 0.2052, width: 0.6116, height: 0.1301))])
        m["danger.transient"] = FaceLayout(image: "fxface_transient", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "transient.attack", x: 0.4903, y: 0.3159, r: 0.1595, angle: 4),
            FaceKnob(id: "transient.sustain", x: 0.4970, y: 0.5338, r: 0.1565, angle: 2),
            FaceKnob(id: "transient.output", x: 0.4969, y: 0.7522, r: 0.1565, angle: 2)])
        m["danger.silence"] = FaceLayout(image: "fxface_silence", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "silence.threshold", x: 0.2792, y: 0.3612, r: 0.1155, angle: 0),
            FaceKnob(id: "silence.range", x: 0.7198, y: 0.3612, r: 0.1154, angle: 2),
            FaceKnob(id: "silence.attack", x: 0.2790, y: 0.5583, r: 0.1154, angle: 0),
            FaceKnob(id: "silence.hold", x: 0.7199, y: 0.5583, r: 0.1150, angle: -2),
            FaceKnob(id: "silence.release", x: 0.4991, y: 0.7437, r: 0.1151, angle: -2)], extras: [.gateLamp(FaceLayout.n(396.7, 441.7, 793, 1983), r: 0.0454)])
        m["danger.master"] = FaceLayout(image: "fxface_master", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "master.glue", x: 0.2529, y: 0.3258, r: 0.1016, angle: 2),
            FaceKnob(id: "master.width", x: 0.7457, y: 0.3261, r: 0.1007, angle: 2),
            FaceKnob(id: "master.air", x: 0.2537, y: 0.5486, r: 0.0989, angle: 0),
            FaceKnob(id: "master.ceiling", x: 0.7453, y: 0.5487, r: 0.0990, angle: -2),
            FaceKnob(id: "master.loudness", x: 0.4983, y: 0.7358, r: 0.1058, angle: 2)])
        m["danger.heritage"] = FaceLayout(image: "fxface_heritage", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "heritage.lowf", x: 0.2710, y: 0.2917, r: 0.1029, angle: 2),
            FaceKnob(id: "heritage.lowboost", x: 0.7297, y: 0.2917, r: 0.1026, angle: -2),
            FaceKnob(id: "heritage.lowcut", x: 0.2712, y: 0.4789, r: 0.1029, angle: 2),
            FaceKnob(id: "heritage.highf", x: 0.7287, y: 0.4790, r: 0.1029, angle: 2),
            FaceKnob(id: "heritage.highboost", x: 0.2712, y: 0.6674, r: 0.1033, angle: 2),
            FaceKnob(id: "heritage.bandwidth", x: 0.7284, y: 0.6674, r: 0.1032, angle: 2),
            FaceKnob(id: "heritage.highcut", x: 0.5001, y: 0.8259, r: 0.1034, angle: 2)])
        m["danger.edge"] = FaceLayout(image: "fxface_edge", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "edge.drive", x: 0.4981, y: 0.3096, r: 0.1186, angle: 0),
            FaceKnob(id: "edge.shape", x: 0.4981, y: 0.5275, r: 0.1158, angle: 0),
            FaceKnob(id: "edge.output", x: 0.4981, y: 0.7438, r: 0.1158, angle: 0)])
        m["danger.heat"] = FaceLayout(image: "fxface_heat", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "heat.drive", x: 0.2636, y: 0.3898, r: 0.1102, angle: 0),
            FaceKnob(id: "heat.bias", x: 0.7364, y: 0.3898, r: 0.1102, angle: 0),
            FaceKnob(id: "heat.tone", x: 0.2636, y: 0.6652, r: 0.1102, angle: 0),
            FaceKnob(id: "heat.output", x: 0.7364, y: 0.6652, r: 0.1102, angle: 0)])
        m["danger.amproom"] = FaceLayout(image: "fxface_amproom", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "amp.gain", x: 0.2621, y: 0.2685, r: 0.1401, angle: -2),
            FaceKnob(id: "amp.bass", x: 0.7346, y: 0.2688, r: 0.1401, angle: 2),
            FaceKnob(id: "amp.mid", x: 0.2622, y: 0.4565, r: 0.1404, angle: -2),
            FaceKnob(id: "amp.treble", x: 0.7346, y: 0.4561, r: 0.1404, angle: 2),
            FaceKnob(id: "amp.presence", x: 0.2617, y: 0.6426, r: 0.1403, angle: -2),
            FaceKnob(id: "amp.cab", x: 0.7328, y: 0.6440, r: 0.1120, angle: 18, stops: [-90, -48, 0, 48, 90]),
            FaceKnob(id: "amp.master", x: 0.4971, y: 0.8046, r: 0.1481, angle: 2)])
        m["danger.echo"] = FaceLayout(image: "fxface_echo", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "echo.time", x: 0.2775, y: 0.3385, r: 0.1179, angle: 0, sync: .steps("echo.sync")),
            FaceKnob(id: "echo.feedback", x: 0.2786, y: 0.5522, r: 0.1176, angle: 0),
            FaceKnob(id: "echo.tone", x: 0.7251, y: 0.5522, r: 0.1179, angle: 2),
            FaceKnob(id: "echo.mix", x: 0.7238, y: 0.7467, r: 0.1180, angle: 0)], buttons: [
            FaceButton(id: "echo.sync", x: 0.7364, y: 0.3522, w: 0.1538, h: 0.0237, onStep: 5),
            FaceButton(id: "echo.pingpong", x: 0.2799, y: 0.7539, w: 0.1589, h: 0.0393)])
        m["danger.tapeecho"] = FaceLayout(image: "fxface_tapeecho", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "tape.time", x: 0.2863, y: 0.4700, r: 0.0975, angle: -22, sync: .steps("tape.sync")),
            FaceKnob(id: "tape.feedback", x: 0.2900, y: 0.6304, r: 0.1261, angle: -32),
            FaceKnob(id: "tape.wow", x: 0.7251, y: 0.6364, r: 0.1017, angle: 26),
            FaceKnob(id: "tape.drive", x: 0.2863, y: 0.8043, r: 0.0975, angle: -40),
            FaceKnob(id: "tape.mix", x: 0.7251, y: 0.8043, r: 0.0975, angle: 26)], buttons: [
            FaceButton(id: "tape.sync", x: 0.7276, y: 0.4710, w: 0.1627, h: 0.0439, printedLit: true, onStep: 5)], extras: [.rotors([FaceRotor(center: FaceLayout.n(215.0, 513.0, 793, 1983), r: 0.0832, kind: .tapeEchoSpool), FaceRotor(center: FaceLayout.n(595.0, 514.0, 793, 1983), r: 0.0580, kind: .tapeEchoSpool), FaceRotor(center: FaceLayout.n(384.0, 498.0, 793, 1983), r: 0.0277, kind: .tapeEchoRoller), FaceRotor(center: FaceLayout.n(256.0, 650.0, 793, 1983), r: 0.0277, kind: .tapeEchoRoller), FaceRotor(center: FaceLayout.n(614.0, 650.0, 793, 1983), r: 0.0277, kind: .tapeEchoRoller)])])
        m["danger.irroom"] = FaceLayout(image: "fxface_irroom", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "irroom.space", x: 0.4981, y: 0.3127, r: 0.1356, angle: 2, stops: [-55, 0, 55, 115]),
            FaceKnob(id: "irroom.predelay", x: 0.2829, y: 0.5219, r: 0.1322, angle: 0),
            FaceKnob(id: "irroom.lowcut", x: 0.7173, y: 0.5219, r: 0.1327, angle: 0),
            FaceKnob(id: "irroom.highcut", x: 0.2818, y: 0.7148, r: 0.1339, angle: 0),
            FaceKnob(id: "irroom.mix", x: 0.7167, y: 0.7154, r: 0.1333, angle: 0)])
        m["danger.ensemble"] = FaceLayout(image: "fxface_ensemble", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "ensemble.rate", x: 0.2698, y: 0.3693, r: 0.1408, angle: 0),
            FaceKnob(id: "ensemble.depth", x: 0.7308, y: 0.3689, r: 0.1396, angle: 0),
            FaceKnob(id: "ensemble.voices", x: 0.2671, y: 0.6390, r: 0.1283, angle: -34, stops: [-40, 0, 40]),
            FaceKnob(id: "ensemble.mix", x: 0.7313, y: 0.6403, r: 0.1372, angle: 0)])
        m["danger.motion"] = FaceLayout(image: "fxface_motion", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "motion.rate", x: 0.2554, y: 0.3246, r: 0.1032, angle: -2, sync: .steps("motion.sync")),
            FaceKnob(id: "motion.depth", x: 0.2573, y: 0.5159, r: 0.1052, angle: -2),
            FaceKnob(id: "motion.shape", x: 0.7383, y: 0.5207, r: 0.1110, angle: -38, stops: [-72, 0, 70]),
            FaceKnob(id: "motion.mode", x: 0.4995, y: 0.7132, r: 0.1061, angle: -2, stops: [-38, 38])], buttons: [
            FaceButton(id: "motion.sync", x: 0.7282, y: 0.3490, w: 0.1652, h: 0.0171, onStep: 5)])
        m["danger.pulsefx"] = FaceLayout(image: "fxface_pulsefx", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "pulse.sync", x: 0.2693, y: 0.4926, r: 0.1209, angle: 2),
            FaceKnob(id: "pulse.pattern", x: 0.7244, y: 0.4926, r: 0.1195, angle: 0),
            FaceKnob(id: "pulse.smooth", x: 0.2703, y: 0.6964, r: 0.1202, angle: 0),
            FaceKnob(id: "pulse.depth", x: 0.7242, y: 0.6961, r: 0.1195, angle: 0)], extras: [.steps([FaceLayout.n(138.5, 501.5, 793, 1983), FaceLayout.n(212.5, 501.5, 793, 1983), FaceLayout.n(285.0, 501.5, 793, 1983), FaceLayout.n(358.5, 501.5, 793, 1983), FaceLayout.n(431.5, 501.5, 793, 1983), FaceLayout.n(505.0, 501.5, 793, 1983), FaceLayout.n(578.5, 501.5, 793, 1983), FaceLayout.n(652.5, 501.5, 793, 1983), FaceLayout.n(138.5, 621.5, 793, 1983), FaceLayout.n(212.5, 621.5, 793, 1983), FaceLayout.n(285.0, 621.5, 793, 1983), FaceLayout.n(358.5, 621.5, 793, 1983), FaceLayout.n(431.5, 621.5, 793, 1983), FaceLayout.n(505.0, 621.5, 793, 1983), FaceLayout.n(578.5, 621.5, 793, 1983), FaceLayout.n(652.5, 621.5, 793, 1983)], lit: FaceLayout.n(138.5, 501.5, 793, 1983), unlit: FaceLayout.n(212.5, 501.5, 793, 1983), size: 0.0706)])
        m["danger.tune"] = FaceLayout(image: "fxface_tune", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "tune.root", x: 0.2657, y: 0.4441, r: 0.1034, angle: -2),
            FaceKnob(id: "tune.scale", x: 0.7282, y: 0.4448, r: 0.1036, angle: 0),
            FaceKnob(id: "tune.speed", x: 0.2669, y: 0.6288, r: 0.1029, angle: -2),
            FaceKnob(id: "tune.amount", x: 0.7278, y: 0.6289, r: 0.1031, angle: 2),
            FaceKnob(id: "tune.mix", x: 0.7270, y: 0.8107, r: 0.1037, angle: 4)], buttons: [
            FaceButton(id: "tune.followkey", x: 0.2724, y: 0.8144, w: 0.1967, h: 0.0514, printedLit: true)], extras: [.noteWindow(CGRect(x: 0.2081, y: 0.2068, width: 0.5826, height: 0.1170), dark: true)])
        m["danger.note"] = FaceLayout(image: "fxface_note", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "note.semitones", x: 0.4975, y: 0.3202, r: 0.1420, angle: 2),
            FaceKnob(id: "note.cents", x: 0.4978, y: 0.5475, r: 0.1370, angle: -2),
            FaceKnob(id: "note.mix", x: 0.4975, y: 0.7668, r: 0.1404, angle: 2)])
        m["danger.shift"] = FaceLayout(image: "fxface_shift", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "shift.detune", x: 0.4991, y: 0.3238, r: 0.1297, angle: 2),
            FaceKnob(id: "shift.delay", x: 0.4994, y: 0.5540, r: 0.1302, angle: 2),
            FaceKnob(id: "shift.mix", x: 0.4991, y: 0.7829, r: 0.1299, angle: 2)])
        m["danger.voxform"] = FaceLayout(image: "fxface_voxform", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "voxform.formant", x: 0.4977, y: 0.3600, r: 0.1534, angle: 0),
            FaceKnob(id: "voxform.mix", x: 0.4984, y: 0.6404, r: 0.1524, angle: 2)])
        m["danger.field"] = FaceLayout(image: "fxface_field", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "field.width", x: 0.2586, y: 0.3691, r: 0.1020, angle: 2),
            FaceKnob(id: "field.bassmono", x: 0.7401, y: 0.3691, r: 0.1017, angle: 2),
            FaceKnob(id: "field.balance", x: 0.2609, y: 0.6110, r: 0.1009, angle: 2),
            FaceKnob(id: "field.rotate", x: 0.7393, y: 0.6108, r: 0.1005, angle: 2)])
        m["danger.trim"] = FaceLayout(image: "fxface_trim", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "trim.input", x: 0.2598, y: 0.3226, r: 0.1170, angle: -4),
            FaceKnob(id: "trim.output", x: 0.7410, y: 0.3226, r: 0.1167, angle: 2),
            FaceKnob(id: "trim.pan", x: 0.4987, y: 0.5283, r: 0.1264, angle: 0)], buttons: [
            FaceButton(id: "trim.mono", x: 0.2718, y: 0.6947, w: 0.1400, h: 0.0348),
            FaceButton(id: "trim.swap", x: 0.7289, y: 0.6947, w: 0.1387, h: 0.0348),
            FaceButton(id: "trim.phaseL", x: 0.2705, y: 0.8275, w: 0.1526, h: 0.0363),
            FaceButton(id: "trim.phaseR", x: 0.7282, y: 0.8270, w: 0.1400, h: 0.0353)])
        m["danger.split"] = FaceLayout(image: "fxface_split", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "split.mode", x: 0.4981, y: 0.3762, r: 0.1483, angle: 2),
            FaceKnob(id: "split.mid", x: 0.2749, y: 0.6304, r: 0.1356, angle: -2),
            FaceKnob(id: "split.side", x: 0.7251, y: 0.6304, r: 0.1356, angle: 2)])
        m["danger.test"] = FaceLayout(image: "fxface_test", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "test.shape", x: 0.4977, y: 0.3230, r: 0.1342, angle: 0, stops: [-45, 45, -135, 135]),
            FaceKnob(id: "test.frequency", x: 0.2811, y: 0.5246, r: 0.1407, angle: 2),
            FaceKnob(id: "test.level", x: 0.7062, y: 0.5226, r: 0.1406, angle: 4)], buttons: [
            FaceButton(id: "test.replace", x: 0.4956, y: 0.7171, w: 0.1892, h: 0.0666)])
        m["danger.tuner"] = FaceLayout(image: "fxface_tuner", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "tuner.reference", x: 0.3052, y: 0.6258, r: 0.1441, angle: 0)], buttons: [
            FaceButton(id: "tuner.mute", x: 0.7377, y: 0.6243, w: 0.1892, h: 0.0696, printedLit: true)], needles: [FaceNeedle(pivot: FaceLayout.n(396.0, 778.5, 793, 1983), low: FaceLayout.n(179.0, 632.5, 793, 1983), high: FaceLayout.n(615.0, 632.5, 793, 1983), source: .pitchCents, clip: CGRect(x: 0.1538, y: 0.2446, width: 0.6910, height: 0.1563))], extras: [.noteWindow(CGRect(x: 0.3279, y: 0.4095, width: 0.3468, height: 0.0570), dark: false)])
        m["danger.reel"] = FaceLayout(image: "fxface_reel", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "reel.speed", x: 0.2711, y: 0.5063, r: 0.1059, angle: -2, stops: [-45, 0, 45]),
            FaceKnob(id: "reel.drive", x: 0.7298, y: 0.5009, r: 0.1463, angle: 2),
            FaceKnob(id: "reel.wow", x: 0.2741, y: 0.6595, r: 0.1438, angle: 2),
            FaceKnob(id: "reel.hiss", x: 0.7300, y: 0.6610, r: 0.1431, angle: 2),
            FaceKnob(id: "reel.output", x: 0.2688, y: 0.8180, r: 0.1400, angle: 2),
            FaceKnob(id: "reel.type", x: 0.7270, y: 0.8220, r: 0.1119, angle: -24, stops: [-35, 35])], extras: [.rotors([FaceRotor(center: FaceLayout.n(232.0, 554.0, 793, 1983), r: 0.1765, kind: .reelSupply), FaceRotor(center: FaceLayout.n(562.0, 554.0, 793, 1983), r: 0.1765, kind: .reelTakeUp)]), .vinyl(image: "fxface_reel_vinyl", center: FaceLayout.n(387.5, 588.5, 793, 1983), r: 0.1955)])
        m["danger.scope"] = FaceLayout(image: "fxface_scope", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "scope.mode", x: 0.5010, y: 0.5999, r: 0.1059, angle: 2, stops: [0, 60, -60]),
            FaceKnob(id: "scope.source", x: 0.2768, y: 0.7656, r: 0.0951, angle: -36, stops: [-60, -20, 20, 60]),
            FaceKnob(id: "scope.gain", x: 0.7329, y: 0.7656, r: 0.0968, angle: -2)], extras: [.scope(CGRect(x: 0.1538, y: 0.2431, width: 0.6910, height: 0.2234))])
        m["danger.restore"] = FaceLayout(image: "fxface_restore", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "restore.amount", x: 0.7119, y: 0.3554, r: 0.1174, angle: 2),
            FaceKnob(id: "restore.floor", x: 0.2889, y: 0.6293, r: 0.1171, angle: 0),
            FaceKnob(id: "restore.smooth", x: 0.7112, y: 0.6293, r: 0.1172, angle: 0)], buttons: [
            FaceButton(id: "restore.learn", x: 0.2875, y: 0.3631, w: 0.1690, h: 0.0454)])
        m["danger.arp"] = FaceLayout(image: "fxface_arp", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "arp.rate", x: 0.2681, y: 0.3280, r: 0.1361, angle: -2),
            FaceKnob(id: "arp.mode", x: 0.7291, y: 0.3290, r: 0.1358, angle: 0),
            FaceKnob(id: "arp.octaves", x: 0.2661, y: 0.5478, r: 0.1356, angle: 0),
            FaceKnob(id: "arp.gate", x: 0.7301, y: 0.5476, r: 0.1351, angle: 0)], buttons: [
            FaceButton(id: "arp.latch", x: 0.4994, y: 0.7516, w: 0.1665, h: 0.0348)])
        m["danger.chord"] = FaceLayout(image: "fxface_chord", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "chord.type", x: 0.4985, y: 0.3358, r: 0.1339, angle: 2),
            FaceKnob(id: "chord.voicing", x: 0.4990, y: 0.5671, r: 0.1329, angle: 0)], buttons: [
            FaceButton(id: "chord.scale", x: 0.5000, y: 0.7801, w: 0.1854, h: 0.0474)])
        m["danger.control"] = FaceLayout(image: "fxface_control", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "control.cc", x: 0.2540, y: 0.3259, r: 0.1014, angle: 0),
            FaceKnob(id: "control.rate", x: 0.7437, y: 0.3259, r: 0.1018, angle: 2),
            FaceKnob(id: "control.shape", x: 0.2534, y: 0.5336, r: 0.1029, angle: -2),
            FaceKnob(id: "control.depth", x: 0.7442, y: 0.5336, r: 0.1029, angle: 2),
            FaceKnob(id: "control.offset", x: 0.5008, y: 0.7216, r: 0.1045, angle: 0)])
        m["danger.repeat"] = FaceLayout(image: "fxface_repeat", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "repeat.rate", x: 0.4967, y: 0.3245, r: 0.1387, angle: 0),
            FaceKnob(id: "repeat.count", x: 0.4966, y: 0.5509, r: 0.1400, angle: 2),
            FaceKnob(id: "repeat.decay", x: 0.4968, y: 0.7776, r: 0.1391, angle: 0)])
        m["danger.groove"] = FaceLayout(image: "fxface_groove", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "groove.timing", x: 0.2607, y: 0.3426, r: 0.1248, angle: -4),
            FaceKnob(id: "groove.velocity", x: 0.7403, y: 0.3430, r: 0.1250, angle: 0),
            FaceKnob(id: "groove.chance", x: 0.2522, y: 0.5880, r: 0.1102, angle: -2),
            FaceKnob(id: "groove.pitch", x: 0.7402, y: 0.5880, r: 0.1102, angle: 2)])
        m["danger.keymap"] = FaceLayout(image: "fxface_keymap", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "keymap.semitones", x: 0.2510, y: 0.3263, r: 0.1017, angle: 0),
            FaceKnob(id: "keymap.octave", x: 0.7458, y: 0.3263, r: 0.1016, angle: 2),
            FaceKnob(id: "keymap.root", x: 0.7427, y: 0.5533, r: 0.1013, angle: -2),
            FaceKnob(id: "keymap.scale", x: 0.4979, y: 0.7504, r: 0.1095, angle: -2)], buttons: [
            FaceButton(id: "keymap.snap", x: 0.2629, y: 0.5530, w: 0.1702, h: 0.0257)])
        m["danger.velocity"] = FaceLayout(image: "fxface_velocity", size: CGSize(width: 793, height: 1983), knobs: [
            FaceKnob(id: "velocity.scale", x: 0.2548, y: 0.3259, r: 0.1011, angle: 2),
            FaceKnob(id: "velocity.offset", x: 0.7450, y: 0.3260, r: 0.1013, angle: 2),
            FaceKnob(id: "velocity.curve", x: 0.2531, y: 0.5314, r: 0.1044, angle: 2),
            FaceKnob(id: "velocity.min", x: 0.7444, y: 0.5315, r: 0.1045, angle: 2),
            FaceKnob(id: "velocity.max", x: 0.4986, y: 0.7186, r: 0.1059, angle: 2)])
        return m
    }()
}
