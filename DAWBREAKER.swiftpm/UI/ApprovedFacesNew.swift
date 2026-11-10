// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The new lineup's faces (generated from Tyrone's panel art; tools in the thread notes)
//
// Each face is Tyrone's lit panel (Resources/FXFaces/fxface_n_*.jpg) with the printed needles
// taken out so live ones can swing. Coordinates are in the art's own pixels (418 × 1254).

extension ApprovedFaces {
    static let newLineup: [String: FaceLayout] = {
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x / 418, y: y / 1254) }
        func R(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect { CGRect(x: x0 / 418, y: y0 / 1254, width: (x1 - x0) / 418, height: (y1 - y0) / 1254) }
        let size = CGSize(width: 418, height: 1254)
        var m: [String: FaceLayout] = [:]

        m["danger.ammod"] = FaceLayout(image: "fxface_n_ammod",
            size: size,
            knobs: [
                FaceKnob(id: "am.rate", x: 0.244, y: 0.4027, r: 0.1196, angle: 0),
                FaceKnob(id: "am.depth", x: 0.7464, y: 0.4059, r: 0.1196, angle: 0),
                FaceKnob(id: "am.carrier", x: 0.2488, y: 0.5455, r: 0.1196, angle: 0),
                FaceKnob(id: "am.bias", x: 0.7368, y: 0.5439, r: 0.1196, angle: 0),
                FaceKnob(id: "am.spread", x: 0.2775, y: 0.6986, r: 0.1196, angle: 0),
                FaceKnob(id: "am.output", x: 0.7488, y: 0.6922, r: 0.1196, angle: 0)],
            buttons: [
                FaceButton(id: "am.mode", x: 0.2823, y: 0.8134, w: 0.299, h: 0.0494, onStep: 1),
                FaceButton(id: "am.sync", x: 0.7177, y: 0.8134, w: 0.299, h: 0.0494),
                FaceButton(id: "am.bypass", x: 0.4306, y: 0.9059, w: 0.323, h: 0.0415, tint: .bypassRed)],
            extras: [.modScope(R(55, 240, 360, 390))],
            lampSpecs: [
                FaceLampSpec(point: P(300, 1136), d: 0.0589, source: .active("am.bypass"))])

        m["danger.autopan"] = FaceLayout(image: "fxface_n_autopan",
            size: size,
            knobs: [
                FaceKnob(id: "ap.rate", x: 0.2751, y: 0.4625, r: 0.1364, angle: 0),
                FaceKnob(id: "ap.depth", x: 0.7273, y: 0.4625, r: 0.134, angle: 0),
                FaceKnob(id: "ap.phase", x: 0.2751, y: 0.61, r: 0.134, angle: 0),
                FaceKnob(id: "ap.shape", x: 0.7273, y: 0.61, r: 0.134, angle: 0),
                FaceKnob(id: "ap.offset", x: 0.2751, y: 0.7552, r: 0.1364, angle: 0),
                FaceKnob(id: "ap.output", x: 0.7321, y: 0.7568, r: 0.1364, angle: 0)],
            buttons: [
                FaceButton(id: "ap.sync", x: 0.2871, y: 0.3509, w: 0.2392, h: 0.0439),
                FaceButton(id: "ap.mono", x: 0.7225, y: 0.3509, w: 0.2392, h: 0.0439),
                FaceButton(id: "ap.bypass", x: 0.3445, y: 0.8947, w: 0.299, h: 0.0439, tint: .bypassRed)],
            needles: [
                FaceNeedle(pivot: P(115, 340), low: P(60, 285), high: P(170, 285), source: .channel(right: false, minDB: -32, maxDB: 8), clip: R(32, 251, 198, 344)),
                FaceNeedle(pivot: P(304, 340), low: P(249, 285), high: P(359, 285), source: .channel(right: true, minDB: -32, maxDB: 8), clip: R(221, 251, 387, 344))],
            lampSpecs: [
                FaceLampSpec(point: P(291, 1122), d: 0.1148, source: .active("ap.bypass"))])

        m["danger.black76"] = FaceLayout(image: "fxface_n_black76",
            size: size,
            knobs: [
                FaceKnob(id: "b76.input", x: 0.2799, y: 0.4091, r: 0.1244, angle: 0),
                FaceKnob(id: "b76.output", x: 0.7249, y: 0.4107, r: 0.1244, angle: 0),
                FaceKnob(id: "b76.attack", x: 0.2823, y: 0.5622, r: 0.1244, angle: 0),
                FaceKnob(id: "b76.release", x: 0.7249, y: 0.5622, r: 0.1244, angle: 0)],
            buttons: [
                FaceButton(id: "b76.ratio", x: 0.2273, y: 0.7217, w: 0.1316, h: 0.0399, value: 0),
                FaceButton(id: "b76.ratio", x: 0.4115, y: 0.7217, w: 0.1316, h: 0.0399, value: 1),
                FaceButton(id: "b76.ratio", x: 0.5933, y: 0.7217, w: 0.1316, h: 0.0399, value: 2),
                FaceButton(id: "b76.ratio", x: 0.7775, y: 0.7217, w: 0.1316, h: 0.0399, value: 3),
                FaceButton(id: "b76.meter", x: 0.3708, y: 0.8397, w: 0.1722, h: 0.0383, value: 0, printedLit: true),
                FaceButton(id: "b76.meter", x: 0.6292, y: 0.8397, w: 0.1722, h: 0.0383, value: 1),
                FaceButton(id: "b76.bypass", x: 0.4067, y: 0.9171, w: 0.311, h: 0.0399, tint: .bypassRed)],
            needles: [
                FaceNeedle(pivot: P(210, 355), low: P(322, 265), high: P(95, 262), source: .gainReductionVU, clip: R(67, 228, 350, 359), showWhen: ("b76.meter", 0)),
                FaceNeedle(pivot: P(210, 355), low: P(95, 262), high: P(322, 265), source: .vu(top: 3), clip: R(67, 228, 350, 359), showWhen: ("b76.meter", 1))],
            lampSpecs: [
                FaceLampSpec(point: P(288, 1150), d: 0.0754, source: .active("b76.bypass"))])

        m["danger.britishlead"] = FaceLayout(image: "fxface_n_britishtube",
            size: size,
            knobs: [
                FaceKnob(id: "btl.gain", x: 0.2775, y: 0.5152, r: 0.0885, angle: 0),
                FaceKnob(id: "btl.treble", x: 0.7321, y: 0.5167, r: 0.0861, angle: 0),
                FaceKnob(id: "btl.middle", x: 0.2775, y: 0.6531, r: 0.0885, angle: 0),
                FaceKnob(id: "btl.bass", x: 0.7321, y: 0.6547, r: 0.0861, angle: 0),
                FaceKnob(id: "btl.presence", x: 0.2775, y: 0.7855, r: 0.0885, angle: 0),
                FaceKnob(id: "btl.master", x: 0.7321, y: 0.7887, r: 0.0861, angle: 0)],
            buttons: [
                FaceButton(id: "btl.bypass", x: 0.4115, y: 0.9075, w: 0.2273, h: 0.0478, tint: .bypassRed)],
            toggles: [
                FaceToggle(id: "btl.input", x: 0.244, y: 0.4027, r: 0.0813, feather: 0.14, poses: [.printed, .flipped], axis: .horizontal),
                FaceToggle(id: "btl.standby", x: 0.7584, y: 0.3947, r: 0.0957, feather: 0.14, poses: [.printed, .flipped], axis: .vertical)],
            needles: [
                FaceNeedle(pivot: P(209, 412), low: P(95, 335), high: P(322, 335), source: .vu(top: 0), clip: R(67, 301, 350, 416))],
            lampSpecs: [
                FaceLampSpec(point: P(207, 115), d: 0.0815, source: .always),
                FaceLampSpec(point: P(289, 1138), d: 0.0731, source: .active("btl.bypass"))])

        m["danger.cabinet"] = FaceLayout(image: "fxface_n_cabinet",
            size: size,
            knobs: [
                FaceKnob(id: "cab.cab", x: 0.2871, y: 0.3349, r: 0.0933, angle: 0, stops: [-90, -35, 35, 90]),
                FaceKnob(id: "cab.mic", x: 0.7129, y: 0.3373, r: 0.0861, angle: 0, stops: [-40, 40, 90]),
                FaceKnob(id: "cab.position", x: 0.2823, y: 0.4657, r: 0.0885, angle: 0),
                FaceKnob(id: "cab.distance", x: 0.7177, y: 0.4673, r: 0.0909, angle: 0),
                FaceKnob(id: "cab.lowcut", x: 0.2823, y: 0.5957, r: 0.0885, angle: 0),
                FaceKnob(id: "cab.highcut", x: 0.7225, y: 0.5957, r: 0.0909, angle: 0),
                FaceKnob(id: "cab.room", x: 0.2823, y: 0.7177, r: 0.0909, angle: 0),
                FaceKnob(id: "cab.level", x: 0.7225, y: 0.7177, r: 0.0909, angle: 0)],
            buttons: [
                FaceButton(id: "cab.phase", x: 0.2871, y: 0.8118, w: 0.2632, h: 0.0439),
                FaceButton(id: "cab.stereo", x: 0.7177, y: 0.8118, w: 0.2632, h: 0.0439),
                FaceButton(id: "cab.bypass", x: 0.3708, y: 0.8995, w: 0.299, h: 0.0439, printedLit: true)],
            lampSpecs: [
                FaceLampSpec(point: P(296, 1128), d: 0.0731, source: .active("cab.bypass"))])

        m["danger.channelstrip"] = FaceLayout(image: "fxface_n_channelstrip",
            size: size,
            knobs: [
                FaceKnob(id: "cs.input", x: 0.2775, y: 0.4083, r: 0.0718, angle: 0),
                FaceKnob(id: "cs.hpf", x: 0.7225, y: 0.4091, r: 0.067, angle: 0),
                FaceKnob(id: "cs.high", x: 0.2727, y: 0.5199, r: 0.0694, angle: 0),
                FaceKnob(id: "cs.mid", x: 0.7273, y: 0.5199, r: 0.0694, angle: 0),
                FaceKnob(id: "cs.midfreq", x: 0.2679, y: 0.622, r: 0.0622, angle: 0),
                FaceKnob(id: "cs.low", x: 0.7273, y: 0.6252, r: 0.067, angle: 0),
                FaceKnob(id: "cs.thresh", x: 0.2727, y: 0.7233, r: 0.067, angle: 0),
                FaceKnob(id: "cs.ratio", x: 0.7225, y: 0.7233, r: 0.067, angle: 0),
                FaceKnob(id: "cs.output", x: 0.5, y: 0.8341, r: 0.0813, angle: 0)],
            buttons: [
                FaceButton(id: "cs.gate", x: 0.3158, y: 0.3214, w: 0.1914, h: 0.0359),
                FaceButton(id: "cs.eqin", x: 0.6746, y: 0.3214, w: 0.1914, h: 0.0359, printedLit: true),
                FaceButton(id: "cs.bypass", x: 0.3756, y: 0.9211, w: 0.2751, h: 0.0439, tint: .bypassRed)],
            litImage: "fxface_n_channelstrip_lit",
            ledArts: [FaceLEDArt(rect: R(152, 192, 172, 340), segments: 8, vertical: true, fromTop: false, source: .output(minDB: -45, maxDB: 3)), FaceLEDArt(rect: R(257, 205, 277, 340), segments: 6, vertical: true, fromTop: true, source: .gainReduction(maxDB: 18))],
            lampSpecs: [
                FaceLampSpec(point: P(282, 1155), d: 0.0643, source: .active("cs.bypass"))])

        m["danger.chorus"] = FaceLayout(image: "fxface_n_chorus",
            size: size,
            knobs: [
                FaceKnob(id: "ch.rate", x: 0.2679, y: 0.3995, r: 0.1148, angle: 0),
                FaceKnob(id: "ch.depth", x: 0.7344, y: 0.4011, r: 0.1148, angle: 0),
                FaceKnob(id: "ch.delay", x: 0.2679, y: 0.5415, r: 0.1148, angle: 0),
                FaceKnob(id: "ch.feedback", x: 0.7344, y: 0.5415, r: 0.1148, angle: 0),
                FaceKnob(id: "ch.width", x: 0.2679, y: 0.681, r: 0.1148, angle: 0),
                FaceKnob(id: "ch.output", x: 0.7344, y: 0.681, r: 0.1148, angle: 0)],
            buttons: [
                FaceButton(id: "ch.sync", x: 0.2823, y: 0.7951, w: 0.2871, h: 0.0439),
                FaceButton(id: "ch.stereo", x: 0.7249, y: 0.7951, w: 0.2871, h: 0.0439),
                FaceButton(id: "ch.bypass", x: 0.311, y: 0.8907, w: 0.2871, h: 0.0399, tint: .bypassRed)],
            needles: [
                FaceNeedle(pivot: P(208, 350), low: P(100, 272), high: P(318, 272), source: .vu(top: 10), clip: R(72, 238, 346, 354))],
            lampSpecs: [
                FaceLampSpec(point: P(300, 1117), d: 0.1148, source: .active("ch.bypass"))])

        m["danger.chorus1"] = FaceLayout(image: "fxface_n_chorus1",
            size: size,
            knobs: [
                FaceKnob(id: "c1.input", x: 0.2703, y: 0.4522, r: 0.1507, angle: 0),
                FaceKnob(id: "c1.intensity", x: 0.7273, y: 0.4522, r: 0.1507, angle: 0),
                FaceKnob(id: "c1.vibrate", x: 0.2703, y: 0.6108, r: 0.1531, angle: 0),
                FaceKnob(id: "c1.vibdepth", x: 0.7273, y: 0.6093, r: 0.1507, angle: 0)],
            buttons: [
                FaceButton(id: "c1.bypass", x: 0.3038, y: 0.8987, w: 0.2512, h: 0.0478, tint: .bypassRed)],
            toggles: [
                FaceToggle(id: "c1.mode", x: 0.2703, y: 0.7735, r: 0.1005, feather: 0.14, poses: [.printed, .flipped], axis: .vertical),
                FaceToggle(id: "c1.level", x: 0.7153, y: 0.7695, r: 0.1005, feather: 0.14, poses: [.printed, .flipped], axis: .vertical)],
            needles: [
                FaceNeedle(pivot: P(233, 352), low: P(102, 268), high: P(304, 270), source: .vu(top: 3), clip: R(74, 234, 332, 356))],
            lampSpecs: [
                FaceLampSpec(point: P(149, 445), d: 0.0735, source: .readoutPositive),
                FaceLampSpec(point: P(293, 1130), d: 0.1148, source: .active("c1.bypass"))])

        m["danger.crusher"] = FaceLayout(image: "fxface_n_crusher",
            size: size,
            knobs: [
                FaceKnob(id: "crush.bits", x: 0.2703, y: 0.453, r: 0.1196, angle: 0),
                FaceKnob(id: "crush.rate", x: 0.7225, y: 0.453, r: 0.1196, angle: 0),
                FaceKnob(id: "crush.drive", x: 0.2703, y: 0.5901, r: 0.1196, angle: 0),
                FaceKnob(id: "crush.jitter", x: 0.7225, y: 0.5901, r: 0.1196, angle: 0),
                FaceKnob(id: "crush.tone", x: 0.2703, y: 0.7273, r: 0.1196, angle: 0),
                FaceKnob(id: "crush.output", x: 0.7225, y: 0.7273, r: 0.1196, angle: 0)],
            buttons: [
                FaceButton(id: "crush.hold", x: 0.2584, y: 0.8293, w: 0.2033, h: 0.0598),
                FaceButton(id: "crush.bypass", x: 0.3349, y: 0.9234, w: 0.2512, h: 0.0439, printedLit: true)],
            toggles: [
                FaceToggle(id: "crush.prepost", x: 0.6459, y: 0.8373, r: 0.0766, feather: 0.14, poses: [.printed, .flipped], axis: .horizontal)],
            needles: [
                FaceNeedle(pivot: P(210, 335), low: P(98, 282), high: P(318, 282), source: .outputLevel(minDB: -32, maxDB: 8), color: .white.opacity(0.92), clip: R(70, 248, 346, 339))],
            litImage: "fxface_n_crusher_lit",
            ledArts: [FaceLEDArt(rect: R(95, 395, 320, 440), segments: 0, vertical: false, fromTop: false, source: .output(minDB: -40, maxDB: 0))],
            lampSpecs: [
                FaceLampSpec(point: P(292, 1158), d: 0.0907, source: .active("crush.bypass"))])

        m["danger.digitaldist"] = FaceLayout(image: "fxface_n_digitaldist",
            size: size,
            knobs: [
                FaceKnob(id: "dd.drive", x: 0.2536, y: 0.4641, r: 0.1124, angle: 0),
                FaceKnob(id: "dd.clip", x: 0.744, y: 0.4657, r: 0.1124, angle: 0),
                FaceKnob(id: "dd.bits", x: 0.2536, y: 0.5957, r: 0.0646, angle: 0),
                FaceKnob(id: "dd.rate", x: 0.7488, y: 0.5941, r: 0.067, angle: 0),
                FaceKnob(id: "dd.tone", x: 0.2536, y: 0.7241, r: 0.1124, angle: 0),
                FaceKnob(id: "dd.output", x: 0.7488, y: 0.7289, r: 0.1124, angle: 0)],
            buttons: [
                FaceButton(id: "dd.mode", x: 0.2751, y: 0.8214, w: 0.2512, h: 0.0439, value: 0),
                FaceButton(id: "dd.mode", x: 0.7297, y: 0.8214, w: 0.2512, h: 0.0439, value: 1, printedLit: true),
                FaceButton(id: "dd.bypass", x: 0.3804, y: 0.9075, w: 0.299, h: 0.0439, tint: .bypassRed)],
            needles: [
                FaceNeedle(pivot: P(212, 345), low: P(92, 262), high: P(324, 262), source: .vu(top: 6), clip: R(64, 228, 352, 349))],
            extras: [.lcdText(R(127, 395, 294, 445), tint: LampTint(r: 0.78, g: 0.45, b: 1.0))],
            lampSpecs: [
                FaceLampSpec(point: P(297, 1138), d: 0.0968, source: .active("dd.bypass"))])

        m["danger.distortion"] = FaceLayout(image: "fxface_n_distortion",
            size: size,
            knobs: [
                FaceKnob(id: "dist.drive", x: 0.2751, y: 0.3939, r: 0.134, angle: 0),
                FaceKnob(id: "dist.tone", x: 0.7225, y: 0.3939, r: 0.1316, angle: 0),
                FaceKnob(id: "dist.lowcut", x: 0.2703, y: 0.5279, r: 0.122, angle: 0),
                FaceKnob(id: "dist.highcut", x: 0.7225, y: 0.5311, r: 0.1292, angle: 0),
                FaceKnob(id: "dist.bias", x: 0.2703, y: 0.6587, r: 0.1268, angle: 0),
                FaceKnob(id: "dist.output", x: 0.7225, y: 0.6587, r: 0.1316, angle: 0)],
            buttons: [
                FaceButton(id: "dist.in", x: 0.7177, y: 0.7895, w: 0.1794, h: 0.0598, printedLit: true),
                FaceButton(id: "dist.bypass", x: 0.3541, y: 0.8971, w: 0.311, h: 0.0439, tint: .bypassRed)],
            toggles: [
                FaceToggle(id: "dist.mode", x: 0.3301, y: 0.7775, r: 0.0861, feather: 0.14, poses: [.flipped, .printed], axis: .vertical)],
            needles: [
                FaceNeedle(pivot: P(210, 360), low: P(95, 268), high: P(325, 268), source: .vu(top: 3), clip: R(67, 234, 353, 364))],
            lampSpecs: [
                FaceLampSpec(point: P(303, 1125), d: 0.1148, source: .active("dist.bypass"))])

        m["danger.stringensemble"] = FaceLayout(image: "fxface_n_ensemble",
            size: size,
            knobs: [
                FaceKnob(id: "ens.rate", x: 0.2823, y: 0.453, r: 0.134, angle: 0),
                FaceKnob(id: "ens.depth", x: 0.7033, y: 0.4561, r: 0.134, angle: 0),
                FaceKnob(id: "ens.voice", x: 0.2823, y: 0.5917, r: 0.134, angle: 0),
                FaceKnob(id: "ens.drive", x: 0.6986, y: 0.5917, r: 0.134, angle: 0),
                FaceKnob(id: "ens.presence", x: 0.2823, y: 0.7321, r: 0.134, angle: 0),
                FaceKnob(id: "ens.output", x: 0.6986, y: 0.7321, r: 0.134, angle: 0)],
            buttons: [
                FaceButton(id: "ens.bypass", x: 0.3804, y: 0.8732, w: 0.2751, h: 0.0439, tint: .bypassRed)],
            toggles: [
                FaceToggle(id: "ens.mode", x: 0.5, y: 0.3549, r: 0.0622, angles: [-30, 30])],
            needles: [
                FaceNeedle(pivot: P(209, 325), low: P(92, 258), high: P(320, 255), source: .vu(top: 0), clip: R(64, 221, 348, 329))],
            lampSpecs: [
                FaceLampSpec(point: P(302, 1097), d: 0.0766, source: .active("ens.bypass"))])

        m["danger.eqcomp"] = FaceLayout(image: "fxface_n_eqcomp",
            size: size,
            knobs: [
                FaceKnob(id: "eqc.low", x: 0.2679, y: 0.4067, r: 0.1124, angle: 0),
                FaceKnob(id: "eqc.high", x: 0.7344, y: 0.4067, r: 0.1124, angle: 0),
                FaceKnob(id: "eqc.midfreq", x: 0.2679, y: 0.5478, r: 0.0861, angle: 0),
                FaceKnob(id: "eqc.midgain", x: 0.7344, y: 0.5486, r: 0.0909, angle: 0),
                FaceKnob(id: "eqc.threshold", x: 0.2727, y: 0.685, r: 0.11, angle: 0),
                FaceKnob(id: "eqc.ratio", x: 0.7392, y: 0.6818, r: 0.0909, angle: 0),
                FaceKnob(id: "eqc.release", x: 0.2679, y: 0.8214, r: 0.0957, angle: 0),
                FaceKnob(id: "eqc.output", x: 0.7392, y: 0.823, r: 0.1029, angle: 0)],
            buttons: [
                FaceButton(id: "eqc.eqin", x: 0.2105, y: 0.9211, w: 0.2033, h: 0.0439),
                FaceButton(id: "eqc.compin", x: 0.6507, y: 0.9211, w: 0.2153, h: 0.0439)],
            needles: [
                FaceNeedle(pivot: P(210, 340), low: P(262, 208), high: P(85, 240), source: .gainReductionVU, clip: R(57, 174, 290, 344))],
            lampSpecs: [
                FaceLampSpec(point: P(168, 1155), d: 0.0632, source: .param("eqc.eqin")),
                FaceLampSpec(point: P(355, 1155), d: 0.0704, source: .param("eqc.compin"))])

        m["danger.flexiamp"] = FaceLayout(image: "fxface_n_flexiamp",
            size: size,
            knobs: [
                FaceKnob(id: "flexi.gain", x: 0.2799, y: 0.508, r: 0.1148, angle: 0),
                FaceKnob(id: "flexi.bass", x: 0.7225, y: 0.508, r: 0.1148, angle: 0),
                FaceKnob(id: "flexi.mid", x: 0.2799, y: 0.6411, r: 0.1148, angle: 0),
                FaceKnob(id: "flexi.treble", x: 0.7273, y: 0.6411, r: 0.1148, angle: 0),
                FaceKnob(id: "flexi.presence", x: 0.2799, y: 0.7751, r: 0.1148, angle: 0),
                FaceKnob(id: "flexi.master", x: 0.7225, y: 0.7751, r: 0.1148, angle: 0)],
            buttons: [
                FaceButton(id: "flexi.voice", x: 0.3756, y: 0.1491, w: 0.1914, h: 0.0359, value: 0, printedLit: true),
                FaceButton(id: "flexi.voice", x: 0.6029, y: 0.1491, w: 0.1914, h: 0.0359, value: 1),
                FaceButton(id: "flexi.voice", x: 0.8349, y: 0.1491, w: 0.1914, h: 0.0359, value: 2),
                FaceButton(id: "flexi.bypass", x: 0.3206, y: 0.9051, w: 0.2751, h: 0.0478, tint: .bypassRed)],
            needles: [
                FaceNeedle(pivot: P(209, 395), low: P(107, 315), high: P(317, 312), source: .vu(top: 3), clip: R(79, 278, 345, 399))],
            lampSpecs: [
                FaceLampSpec(point: P(292, 1135), d: 0.1148, source: .active("flexi.bypass"))])

        m["danger.jazzamp"] = FaceLayout(image: "fxface_n_jazzamp",
            size: size,
            knobs: [
                FaceKnob(id: "jazz.volume", x: 0.2751, y: 0.4083, r: 0.055, angle: 0),
                FaceKnob(id: "jazz.treble", x: 0.7273, y: 0.4099, r: 0.055, angle: 0),
                FaceKnob(id: "jazz.middle", x: 0.2751, y: 0.5439, r: 0.055, angle: 0),
                FaceKnob(id: "jazz.bass", x: 0.7273, y: 0.5455, r: 0.055, angle: 0),
                FaceKnob(id: "jazz.rate", x: 0.2751, y: 0.689, r: 0.055, angle: 0),
                FaceKnob(id: "jazz.depth", x: 0.7321, y: 0.689, r: 0.055, angle: 0),
                FaceKnob(id: "jazz.reverb", x: 0.2751, y: 0.8142, r: 0.055, angle: 0)],
            buttons: [
                FaceButton(id: "jazz.bypass", x: 0.3828, y: 0.8995, w: 0.2512, h: 0.0399, tint: .bypassRed)],
            toggles: [
                FaceToggle(id: "jazz.bright", x: 0.5622, y: 0.8134, r: 0.0861, feather: 0.14, poses: [.printed, .flipped], axis: .vertical, printedToward: 1),
                FaceToggle(id: "jazz.mode", x: 0.7775, y: 0.8134, r: 0.0861, feather: 0.14, poses: [.printed, .flipped], axis: .vertical, printedToward: 1)],
            needles: [
                FaceNeedle(pivot: P(213, 345), low: P(90, 265), high: P(330, 265), source: .vu(top: 6), clip: R(62, 231, 358, 349))],
            lampSpecs: [
                FaceLampSpec(point: P(280, 1128), d: 0.0823, source: .active("jazz.bypass"))])

        m["danger.lofi"] = FaceLayout(image: "fxface_n_lofi",
            size: size,
            knobs: [
                FaceKnob(id: "lofi.bits", x: 0.2847, y: 0.4147, r: 0.1124, angle: 0),
                FaceKnob(id: "lofi.rate", x: 0.7273, y: 0.4147, r: 0.1148, angle: 0),
                FaceKnob(id: "lofi.wow", x: 0.2847, y: 0.5359, r: 0.1148, angle: 0),
                FaceKnob(id: "lofi.flutter", x: 0.7225, y: 0.5391, r: 0.122, angle: 0),
                FaceKnob(id: "lofi.noise", x: 0.2847, y: 0.6595, r: 0.1172, angle: 0),
                FaceKnob(id: "lofi.tone", x: 0.7225, y: 0.6595, r: 0.1196, angle: 0),
                FaceKnob(id: "lofi.drive", x: 0.2847, y: 0.7831, r: 0.122, angle: 0),
                FaceKnob(id: "lofi.output", x: 0.7225, y: 0.7831, r: 0.1244, angle: 0)],
            buttons: [
                FaceButton(id: "lofi.mono", x: 0.2847, y: 0.8636, w: 0.2751, h: 0.0399),
                FaceButton(id: "lofi.in", x: 0.7225, y: 0.8636, w: 0.2871, h: 0.0399, printedLit: true),
                FaceButton(id: "lofi.bypass", x: 0.5072, y: 0.9274, w: 0.1316, h: 0.0319, printedLit: true)],
            needles: [
                FaceNeedle(pivot: P(209, 360), low: P(87, 265), high: P(332, 268), source: .vu(top: 3), clip: R(59, 231, 360, 364))],
            lampSpecs: [
                FaceLampSpec(point: P(289, 1163), d: 0.0536, source: .active("lofi.bypass"))])

        m["danger.modernlead"] = FaceLayout(image: "fxface_n_moderntube",
            size: size,
            knobs: [
                FaceKnob(id: "mtl.gain", x: 0.2751, y: 0.5215, r: 0.1005, angle: 0),
                FaceKnob(id: "mtl.treble", x: 0.6866, y: 0.5215, r: 0.1005, angle: 0),
                FaceKnob(id: "mtl.middle", x: 0.2751, y: 0.6491, r: 0.1005, angle: 0),
                FaceKnob(id: "mtl.bass", x: 0.6866, y: 0.6475, r: 0.1005, angle: 0),
                FaceKnob(id: "mtl.presence", x: 0.2751, y: 0.7751, r: 0.1005, angle: 0),
                FaceKnob(id: "mtl.master", x: 0.6866, y: 0.7751, r: 0.1005, angle: 0)],
            buttons: [
                FaceButton(id: "mtl.bypass", x: 0.3301, y: 0.8907, w: 0.2871, h: 0.0439, tint: .bypassRed)],
            toggles: [
                FaceToggle(id: "mtl.mode", x: 0.2799, y: 0.3987, r: 0.0861, feather: 0.14, poses: [.printed, .flipped], axis: .vertical, printedToward: 1),
                FaceToggle(id: "mtl.rectifier", x: 0.7177, y: 0.3987, r: 0.0718, feather: 0.14, poses: [.lean(180), .lean(0)], axis: .vertical)],
            needles: [
                FaceNeedle(pivot: P(205, 385), low: P(85, 315), high: P(322, 315), source: .vu(top: 3), clip: R(57, 281, 350, 389))],
            lampSpecs: [
                FaceLampSpec(point: P(285, 1117), d: 0.0942, source: .active("mtl.bypass"))])

        m["danger.overscream"] = FaceLayout(image: "fxface_n_overscream",
            size: size,
            knobs: [
                FaceKnob(id: "os.drive", x: 0.5, y: 0.3963, r: 0.1555, angle: 0),
                FaceKnob(id: "os.tone", x: 0.5, y: 0.5638, r: 0.1507, angle: 0),
                FaceKnob(id: "os.level", x: 0.5, y: 0.7289, r: 0.1507, angle: 0)],
            toggles: [
                FaceToggle(id: "os.in", x: 0.512, y: 0.8772, r: 0.11, feather: 0.14, poses: [.flipped, .printed], axis: .vertical)],
            needles: [
                FaceNeedle(pivot: P(212, 330), low: P(88, 240), high: P(330, 238), source: .vu(top: 3), clip: R(60, 204, 358, 334))],
            lampSpecs: [
                FaceLampSpec(point: P(332, 1100), d: 0.1087, source: .param("os.in"))])

        m["danger.phonograph"] = FaceLayout(image: "fxface_n_phonograph",
            size: size,
            knobs: [
                FaceKnob(id: "phono.age", x: 0.3062, y: 0.4809, r: 0.1196, angle: 0),
                FaceKnob(id: "phono.crackle", x: 0.7225, y: 0.4793, r: 0.1196, angle: 0),
                FaceKnob(id: "phono.noise", x: 0.2919, y: 0.6061, r: 0.0837, angle: 0),
                FaceKnob(id: "phono.wobble", x: 0.7129, y: 0.6061, r: 0.0837, angle: 0),
                FaceKnob(id: "phono.tone", x: 0.2919, y: 0.7145, r: 0.1172, angle: 0),
                FaceKnob(id: "phono.output", x: 0.7129, y: 0.7145, r: 0.1172, angle: 0)],
            buttons: [
                FaceButton(id: "phono.bypass", x: 0.3469, y: 0.9234, w: 0.2871, h: 0.0439, tint: .bypassRed)],
            toggles: [
                FaceToggle(id: "phono.rpm", x: 0.5024, y: 0.8573, r: 0.0766, feather: 0.14, poses: [.lean(-70), .printed, .lean(70)], axis: .horizontal)],
            needles: [
                FaceNeedle(pivot: P(210, 525), low: P(100, 465), high: P(318, 462), source: .vu(top: 3), clip: R(72, 428, 346, 529))],
            extras: [.rotors([FaceRotor(center: P(205, 275), r: 105 / 418, kind: .phonoRecord)])],
            lampSpecs: [
                FaceLampSpec(point: P(300, 1158), d: 0.0903, source: .active("phono.bypass"))])

        m["danger.preamp"] = FaceLayout(image: "fxface_n_preamp",
            size: size,
            knobs: [
                FaceKnob(id: "pre.gain", x: 0.2608, y: 0.429, r: 0.1172, angle: 0),
                FaceKnob(id: "pre.output", x: 0.7321, y: 0.429, r: 0.1244, angle: 0),
                FaceKnob(id: "pre.hpf", x: 0.256, y: 0.5837, r: 0.0837, angle: 0, stops: [-135, -80, 0, 80, 135]),
                FaceKnob(id: "pre.impedance", x: 0.7368, y: 0.5821, r: 0.0789, angle: 0, stops: [-135, -80, 0, 80, 135]),
                FaceKnob(id: "pre.drive", x: 0.2656, y: 0.7185, r: 0.0909, angle: 0)],
            buttons: [
                FaceButton(id: "pre.pad", x: 0.2727, y: 0.8293, w: 0.1675, h: 0.0558),
                FaceButton(id: "pre.phase", x: 0.7153, y: 0.8293, w: 0.1675, h: 0.0558),
                FaceButton(id: "pre.bypass", x: 0.3756, y: 0.9131, w: 0.2871, h: 0.0439, tint: .bypassRed)],
            toggles: [
                FaceToggle(id: "pre.source", x: 0.7153, y: 0.7217, r: 0.0861, angles: [35, 0, -35])],
            needles: [
                FaceNeedle(pivot: P(209, 365), low: P(87, 298), high: P(327, 290), source: .readoutPeakVU(top: 3), clip: R(59, 256, 355, 369))],
            lampSpecs: [
                FaceLampSpec(point: P(292, 1143), d: 0.0815, source: .active("pre.bypass"))])

        m["danger.programeq"] = FaceLayout(image: "fxface_n_programeq",
            size: size,
            knobs: [
                FaceKnob(id: "peq.lowfreq", x: 0.2799, y: 0.378, r: 0.0957, angle: 0, stops: [-90, -50, 0, 50]),
                FaceKnob(id: "peq.lowboost", x: 0.7488, y: 0.3764, r: 0.122, angle: 0),
                FaceKnob(id: "peq.lowatten", x: 0.2632, y: 0.5263, r: 0.1172, angle: 0),
                FaceKnob(id: "peq.highfreq", x: 0.7512, y: 0.5271, r: 0.0981, angle: 0, stops: [-60, 0, 60]),
                FaceKnob(id: "peq.highboost", x: 0.244, y: 0.673, r: 0.1148, angle: 0),
                FaceKnob(id: "peq.bandwidth", x: 0.7488, y: 0.673, r: 0.1148, angle: 0),
                FaceKnob(id: "peq.attenfreq", x: 0.2656, y: 0.811, r: 0.0957, angle: 0, stops: [-60, 0, 60]),
                FaceKnob(id: "peq.highatten", x: 0.7488, y: 0.8094, r: 0.1172, angle: 0)],
            buttons: [
                FaceButton(id: "peq.bypass", x: 0.7608, y: 0.9091, w: 0.2392, h: 0.0359, tint: .bypassRed)],
            toggles: [
                FaceToggle(id: "peq.eqin", x: 0.311, y: 0.9091, r: 0.1053, feather: 0.14, poses: [.flipped, .printed], axis: .vertical, printedToward: 1)],
            needles: [
                FaceNeedle(pivot: P(210, 330), low: P(100, 250), high: P(318, 250), source: .outputLevel(minDB: -32, maxDB: 8), clip: R(72, 216, 346, 334))],
            lampSpecs: [
                FaceLampSpec(point: P(218, 1140), d: 0.0643, source: .param("peq.eqin"))])

        m["danger.satx"] = FaceLayout(image: "fxface_n_satx",
            size: size,
            knobs: [
                FaceKnob(id: "satx.low", x: 0.2584, y: 0.4944, r: 0.1531, angle: 0),
                FaceKnob(id: "satx.mid", x: 0.7177, y: 0.496, r: 0.1531, angle: 0),
                FaceKnob(id: "satx.high", x: 0.2584, y: 0.638, r: 0.1531, angle: 0),
                FaceKnob(id: "satx.output", x: 0.7225, y: 0.6396, r: 0.1579, angle: 0),
                FaceKnob(id: "satx.lowx", x: 0.2584, y: 0.7831, r: 0.1531, angle: 0),
                FaceKnob(id: "satx.highx", x: 0.7225, y: 0.7847, r: 0.1579, angle: 0)],
            buttons: [
                FaceButton(id: "satx.link", x: 0.8301, y: 0.3668, w: 0.1316, h: 0.0439),
                FaceButton(id: "satx.bypass", x: 0.3995, y: 0.8971, w: 0.311, h: 0.0478, tint: .bypassRed)],
            toggles: [
                FaceToggle(id: "satx.mode", x: 0.1483, y: 0.3549, r: 0.0622, feather: 0.14, poses: [.printed, .centre, .flipped], axis: .vertical)],
            needles: [
                FaceNeedle(pivot: P(209, 305), low: P(92, 215), high: P(327, 215), source: .vu(top: 3), clip: R(64, 181, 355, 309))],
            litImage: "fxface_n_satx_lit",
            ledArts: [FaceLEDArt(rect: R(187, 400, 211, 490), segments: 0, vertical: true, fromTop: false, source: .drivenOutput("satx.low", minDB: -40, maxDB: 0)), FaceLEDArt(rect: R(220, 400, 244, 490), segments: 0, vertical: true, fromTop: false, source: .drivenOutput("satx.mid", minDB: -40, maxDB: 0)), FaceLEDArt(rect: R(253, 400, 277, 490), segments: 0, vertical: true, fromTop: false, source: .drivenOutput("satx.high", minDB: -40, maxDB: 0))],
            lampSpecs: [
                FaceLampSpec(point: P(292, 1123), d: 0.0693, source: .active("satx.bypass"))])

        m["danger.soundimproved"] = FaceLayout(image: "fxface_n_soundimproved",
            size: size,
            knobs: [
                FaceKnob(id: "si.process", x: 0.2536, y: 0.4434, r: 0.1196, angle: 0),
                FaceKnob(id: "si.locontour", x: 0.7321, y: 0.4418, r: 0.122, angle: 0),
                FaceKnob(id: "si.tune", x: 0.2536, y: 0.6124, r: 0.122, angle: 0),
                FaceKnob(id: "si.output", x: 0.7416, y: 0.6093, r: 0.1244, angle: 0)],
            buttons: [
                FaceButton(id: "si.in", x: 0.7177, y: 0.7735, w: 0.1794, h: 0.0598, printedLit: true),
                FaceButton(id: "si.bypass", x: 0.3947, y: 0.8852, w: 0.3589, h: 0.0439, tint: .bypassRed)],
            toggles: [
                FaceToggle(id: "si.mode", x: 0.2751, y: 0.7735, r: 0.11, feather: 0.14, poses: [.lean(-70), .lean(70)], axis: .horizontal)],
            needles: [
                FaceNeedle(pivot: P(220, 375), low: P(85, 270), high: P(330, 270), source: .vu(top: 10), clip: R(57, 236, 358, 379))],
            lampSpecs: [
                FaceLampSpec(point: P(290, 1110), d: 0.0769, source: .active("si.bypass"))])

        m["danger.svt"] = FaceLayout(image: "fxface_n_svt",
            size: size,
            knobs: [
                FaceKnob(id: "svt.gain", x: 0.2919, y: 0.4522, r: 0.1244, angle: 0),
                FaceKnob(id: "svt.bass", x: 0.7033, y: 0.4522, r: 0.122, angle: 0),
                FaceKnob(id: "svt.midfreq", x: 0.2919, y: 0.5837, r: 0.1172, angle: 0),
                FaceKnob(id: "svt.midlevel", x: 0.7033, y: 0.5853, r: 0.1172, angle: 0),
                FaceKnob(id: "svt.treble", x: 0.2871, y: 0.7129, r: 0.1124, angle: 0),
                FaceKnob(id: "svt.master", x: 0.7033, y: 0.7129, r: 0.1124, angle: 0)],
            buttons: [
                FaceButton(id: "svt.bypass", x: 0.3397, y: 0.9091, w: 0.2871, h: 0.0439, tint: .bypassRed)],
            toggles: [
                FaceToggle(id: "svt.ultralo", x: 0.2919, y: 0.8333, r: 0.0861, feather: 0.14, poses: [.printed, .flipped], axis: .vertical, printedToward: 1),
                FaceToggle(id: "svt.ultrahi", x: 0.7033, y: 0.8333, r: 0.0861, feather: 0.14, poses: [.printed, .flipped], axis: .vertical, printedToward: 1)],
            needles: [
                FaceNeedle(pivot: P(209, 345), low: P(92, 258), high: P(324, 258), source: .vu(top: 3), clip: R(64, 224, 352, 349))],
            lampSpecs: [
                FaceLampSpec(point: P(292, 1140), d: 0.1148, source: .active("svt.bypass"))])

        m["danger.tapecassette"] = FaceLayout(image: "fxface_n_tapecassette",
            size: size,
            knobs: [
                FaceKnob(id: "tc.input", x: 0.2751, y: 0.4569, r: 0.1483, angle: 0),
                FaceKnob(id: "tc.saturation", x: 0.7201, y: 0.4569, r: 0.1459, angle: 0),
                FaceKnob(id: "tc.wow", x: 0.2751, y: 0.5734, r: 0.0861, angle: 0),
                FaceKnob(id: "tc.flutter", x: 0.7297, y: 0.575, r: 0.0909, angle: 0),
                FaceKnob(id: "tc.noise", x: 0.2703, y: 0.685, r: 0.0909, angle: 0),
                FaceKnob(id: "tc.output", x: 0.7297, y: 0.6906, r: 0.1435, angle: 0)],
            buttons: [
                FaceButton(id: "tc.type", x: 0.2201, y: 0.8293, w: 0.1675, h: 0.0518, value: 0),
                FaceButton(id: "tc.type", x: 0.4976, y: 0.8293, w: 0.1675, h: 0.0518, value: 1, printedLit: true),
                FaceButton(id: "tc.type", x: 0.7847, y: 0.8293, w: 0.1675, h: 0.0518, value: 2),
                FaceButton(id: "tc.bypass", x: 0.3589, y: 0.9211, w: 0.2273, h: 0.0678, tint: .bypassRed)],
            needles: [
                FaceNeedle(pivot: P(210, 455), low: P(95, 398), high: P(320, 398), source: .vu(top: 3), clip: R(67, 364, 348, 459))],
            extras: [.rotors([FaceRotor(center: P(138, 245), r: 40 / 418, kind: .cassetteSupply), FaceRotor(center: P(278, 245), r: 40 / 418, kind: .cassetteTakeUp)])],
            lampSpecs: [
                FaceLampSpec(point: P(282, 1150), d: 0.0819, source: .active("tc.bypass"))])

        m["danger.tonecontrol"] = FaceLayout(image: "fxface_n_tonecontrol",
            size: size,
            knobs: [
                FaceKnob(id: "tone.bass", x: 0.5048, y: 0.2376, r: 0.2033, angle: 0),
                FaceKnob(id: "tone.mid", x: 0.5048, y: 0.4346, r: 0.2033, angle: 0),
                FaceKnob(id: "tone.treble", x: 0.5048, y: 0.63, r: 0.201, angle: 0),
                FaceKnob(id: "tone.output", x: 0.5, y: 0.799, r: 0.1268, angle: 0)],
            buttons: [
                FaceButton(id: "tone.in", x: 0.5, y: 0.9067, w: 0.2392, h: 0.0439, printedLit: true)],
            lampSpecs: [
                FaceLampSpec(point: P(319, 1137), d: 0.0658, source: .param("tone.in"))])
        return m
    }()
}

/// Where each new-lineup knob's value tag sits (knob radii below the centre), measured from the art.
enum NewFaceTags {
    static let top: [String: CGFloat] = [
        "am.bias": 1.92,
        "am.carrier": 1.84,
        "am.depth": 1.82,
        "am.output": 1.7,
        "am.rate": 1.88,
        "am.spread": 1.54,
        "ap.depth": 1.107,
        "ap.offset": 1.088,
        "ap.output": 1.561,
        "ap.phase": 1.107,
        "ap.rate": 1.088,
        "ap.shape": 1.161,
        "b76.attack": 1.769,
        "b76.input": 1.788,
        "b76.output": 1.731,
        "b76.release": 1.769,
        "btl.bass": 1.139,
        "btl.gain": 1.135,
        "btl.master": 1.167,
        "btl.middle": 2.297,
        "btl.presence": 2.378,
        "c1.input": 1.603,
        "c1.intensity": 1.603,
        "c1.vibdepth": 1.651,
        "c1.vibrate": 1.594,
        "cab.cab": 1.179,
        "cab.distance": 1.132,
        "cab.highcut": 1.132,
        "cab.lowcut": 1.162,
        "cab.mic": 1.139,
        "cab.position": 1.162,
        "ch.delay": 1.688,
        "ch.depth": 1.729,
        "ch.feedback": 1.688,
        "ch.output": 1.729,
        "ch.rate": 1.771,
        "ch.width": 1.708,
        "crush.bits": 1.98,
        "crush.drive": 1.94,
        "crush.jitter": 1.94,
        "crush.rate": 1.98,
        "cs.high": 2.034,
        "cs.hpf": 2.071,
        "cs.low": 2.036,
        "cs.mid": 2.034,
        "cs.midfreq": 2.115,
        "cs.output": 1.912,
        "cs.ratio": 2.25,
        "cs.thresh": 2.25,
        "dd.drive": 1.106,
        "dd.tone": 1.191,
        "dist.bias": 1.547,
        "dist.drive": 1.536,
        "dist.highcut": 1.444,
        "dist.lowcut": 1.608,
        "dist.output": 1.491,
        "dist.tone": 1.564,
        "ens.depth": 1.554,
        "ens.drive": 1.143,
        "ens.output": 1.161,
        "ens.presence": 1.161,
        "ens.rate": 1.625,
        "ens.voice": 1.161,
        "eqc.high": 1.468,
        "eqc.low": 1.489,
        "eqc.midfreq": 1.528,
        "eqc.midgain": 1.553,
        "eqc.output": 1.395,
        "eqc.ratio": 1.553,
        "eqc.release": 1.5,
        "eqc.threshold": 1.435,
        "flexi.bass": 1.104,
        "flexi.gain": 1.812,
        "flexi.master": 1.104,
        "flexi.mid": 1.104,
        "flexi.presence": 1.125,
        "flexi.treble": 1.104,
        "lofi.bits": 1.404,
        "lofi.drive": 1.451,
        "lofi.flutter": 1.275,
        "lofi.noise": 1.265,
        "lofi.output": 1.577,
        "lofi.rate": 1.375,
        "lofi.tone": 1.18,
        "lofi.wow": 1.375,
        "mtl.bass": 1.881,
        "mtl.gain": 1.905,
        "mtl.master": 1.857,
        "mtl.middle": 1.81,
        "mtl.presence": 1.857,
        "mtl.treble": 1.881,
        "os.drive": 1.646,
        "os.level": 1.683,
        "os.tone": 1.683,
        "peq.attenfreq": 1.2,
        "peq.bandwidth": 1.938,
        "peq.highboost": 1.938,
        "peq.highfreq": 1.683,
        "peq.lowatten": 1.143,
        "peq.lowfreq": 1.775,
        "phono.age": 1.54,
        "phono.crackle": 1.52,
        "phono.noise": 1.286,
        "phono.output": 1.653,
        "phono.tone": 1.653,
        "phono.wobble": 1.229,
        "pre.output": 1.173,
        "satx.high": 1.734,
        "satx.low": 1.719,
        "satx.mid": 1.688,
        "satx.output": 1.652,
        "svt.bass": 1.373,
        "svt.gain": 1.385,
        "svt.master": 1.532,
        "svt.midfreq": 1.408,
        "svt.midlevel": 1.347,
        "svt.treble": 1.553,
        "tc.flutter": 1.658,
        "tc.input": 1.403,
        "tc.noise": 2.105,
        "tc.output": 1.5,
        "tc.saturation": 1.426,
        "tc.wow": 1.806,
        "tone.bass": 1.306,
        "tone.mid": 1.129,
        "tone.output": 1.17,
        "tone.treble": 1.179
    ]
}
