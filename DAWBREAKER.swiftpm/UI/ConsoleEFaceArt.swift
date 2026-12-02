// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - CONSOLE E's face: where every part sits and how each control is touched
//
// Coordinates are the faceplate's own pixels (892 × 1422, top-left origin): the supplied 1024 × 1536
// plate cropped to its panel edges, so the window (the plate's shape) holds no border round it.
// Resources/ConsoleEFace holds the plate with every moving part, lamp and scale number taken off
// (cef_plate) and each part as its own picture cut from the supplied knob, key and lamp sheets at
// their full resolution (cef_*). The face (UI/ConsoleEFace.swift) draws the plate, then each part at its place, scaled
// straight from its own pixels; the scales are written in live. Touch goes through the shared
// Vintage touch code (UI/VintageEQControls.swift): the panel below lists every control once, and
// tools/consoleeface drives every one of them through it. Foundation only (the Linux check reads it).

struct ConsoleEKnobPart {
    let id: String
    let param: String
    let center: CGPoint
    /// The picture's radius on the plate.
    let radius: CGFloat
    let image: String
}

struct ConsoleELampPart {
    let center: CGPoint
    let diameter: CGFloat
    /// "green", "amber" or "red": cef_lamp_<colour>_on / _off (cef_led_ for the meters).
    let colour: String
}

struct ConsoleEKeyPart {
    let param: String
    /// Where the plate's own key sits (touch area).
    let rect: CGRect
    /// The picture's frame (its own shape, centred on the key).
    let frame: CGRect
    let on: String
    let off: String

    /// Enlarge the actual cap, not just its hit rectangle. Keep the power and hold
    /// assemblies at their native sizes so they still fit the panel cut-outs.
    var displayFrame: CGRect {
        guard param != "cee.power", param != "cee.hold" else { return frame }
        return frame.insetBy(dx: -frame.width * 0.075, dy: -frame.height * 0.075)
    }
}

enum ConsoleEFaceArt {
    static let size = CGSize(width: 892, height: 1422)
    static let plate = "cef_plate"
    static let openWidth: CGFloat = 400

    static let knobs: [ConsoleEKnobPart] = [
        ConsoleEKnobPart(id: "line", param: "cee.line", center: CGPoint(x: 80, y: 93), radius: 33.0, image: "cef_knob_silver"),
        ConsoleEKnobPart(id: "mic", param: "cee.mic", center: CGPoint(x: 80, y: 235), radius: 33.0, image: "cef_knob_red"),
        ConsoleEKnobPart(id: "ratio", param: "cee.ratio", center: CGPoint(x: 80, y: 425), radius: 33.0, image: "cef_knob_silver"),
        ConsoleEKnobPart(id: "threshold", param: "cee.threshold", center: CGPoint(x: 187, y: 490), radius: 33.0, image: "cef_knob_silver"),
        ConsoleEKnobPart(id: "release", param: "cee.release", center: CGPoint(x: 80, y: 594), radius: 33.0, image: "cef_knob_small"),
        ConsoleEKnobPart(id: "gaterange", param: "cee.gaterange", center: CGPoint(x: 80, y: 767), radius: 33.0, image: "cef_knob_gate"),
        ConsoleEKnobPart(id: "gatethresh", param: "cee.gatethresh", center: CGPoint(x: 187, y: 712), radius: 33.0, image: "cef_knob_gate"),
        ConsoleEKnobPart(id: "gaterelease", param: "cee.gaterelease", center: CGPoint(x: 80, y: 934), radius: 33.0, image: "cef_knob_gate"),
        ConsoleEKnobPart(id: "hpf", param: "cee.hpf", center: CGPoint(x: 80, y: 1340), radius: 33.0, image: "cef_knob_silver"),
        ConsoleEKnobPart(id: "lpf", param: "cee.lpf", center: CGPoint(x: 218, y: 1250), radius: 33.0, image: "cef_knob_silver"),
        ConsoleEKnobPart(id: "hf", param: "cee.hf", center: CGPoint(x: 374, y: 92), radius: 33.0, image: "cef_knob_red"),
        ConsoleEKnobPart(id: "hffreq", param: "cee.hffreq", center: CGPoint(x: 514, y: 177), radius: 33.0, image: "cef_knob_red"),
        ConsoleEKnobPart(id: "hmf", param: "cee.hmf", center: CGPoint(x: 374, y: 270), radius: 33.0, image: "cef_knob_green"),
        ConsoleEKnobPart(id: "hmffreq", param: "cee.hmffreq", center: CGPoint(x: 514, y: 359), radius: 33.0, image: "cef_knob_green"),
        ConsoleEKnobPart(id: "hmfq", param: "cee.hmfq", center: CGPoint(x: 374, y: 438), radius: 33.0, image: "cef_knob_green"),
        ConsoleEKnobPart(id: "lmf", param: "cee.lmf", center: CGPoint(x: 374, y: 589), radius: 33.0, image: "cef_knob_blue"),
        ConsoleEKnobPart(id: "lmffreq", param: "cee.lmffreq", center: CGPoint(x: 514, y: 678), radius: 33.0, image: "cef_knob_blue"),
        ConsoleEKnobPart(id: "lmfq", param: "cee.lmfq", center: CGPoint(x: 374, y: 758), radius: 33.0, image: "cef_knob_blue"),
        ConsoleEKnobPart(id: "lf", param: "cee.lf", center: CGPoint(x: 374, y: 936), radius: 33.0, image: "cef_knob_brown"),
        ConsoleEKnobPart(id: "lffreq", param: "cee.lffreq", center: CGPoint(x: 514, y: 852), radius: 33.0, image: "cef_knob_brown"),
        ConsoleEKnobPart(id: "output", param: "cee.output", center: CGPoint(x: 741, y: 1302), radius: 54.1, image: "cef_knob_silver")
    ]

    /// Every lamp and LED is this many times the plate's printed lens, so it reads from across the room.
    static let lightScale: CGFloat = 1.75
    static let lamps: [String: ConsoleELampPart] = [
        "line": ConsoleELampPart(center: CGPoint(x: 150, y: 38), diameter: 26 * lightScale, colour: "green"),
        "mic": ConsoleELampPart(center: CGPoint(x: 150, y: 180), diameter: 26 * lightScale, colour: "red"),
        "ovld": ConsoleELampPart(center: CGPoint(x: 276, y: 318), diameter: 24 * lightScale, colour: "red"),
        "link": ConsoleELampPart(center: CGPoint(x: 276, y: 374), diameter: 22 * lightScale, colour: "amber"),
        "dynin": ConsoleELampPart(center: CGPoint(x: 80, y: 1132), diameter: 22 * lightScale, colour: "green"),
        "exmode": ConsoleELampPart(center: CGPoint(x: 164, y: 852), diameter: 18 * lightScale, colour: "amber"),
        "cmp": ConsoleELampPart(center: CGPoint(x: 235, y: 1132), diameter: 22 * lightScale, colour: "green"),
        "exp": ConsoleELampPart(center: CGPoint(x: 152, y: 1132), diameter: 22 * lightScale, colour: "amber"),
        "gate": ConsoleELampPart(center: CGPoint(x: 212, y: 852), diameter: 22 * lightScale, colour: "red"),
        "predyn": ConsoleELampPart(center: CGPoint(x: 276, y: 1347), diameter: 23 * lightScale, colour: "amber"),
        "blk": ConsoleELampPart(center: CGPoint(x: 485, y: 515), diameter: 21 * lightScale, colour: "amber"),
        "brn": ConsoleELampPart(center: CGPoint(x: 543, y: 515), diameter: 21 * lightScale, colour: "amber"),
        "eqin": ConsoleELampPart(center: CGPoint(x: 374, y: 1131), diameter: 21 * lightScale, colour: "green"),
        "dynsc": ConsoleELampPart(center: CGPoint(x: 446, y: 1131), diameter: 21 * lightScale, colour: "amber"),
        "preeq": ConsoleELampPart(center: CGPoint(x: 518, y: 1131), diameter: 21 * lightScale, colour: "amber"),
        "overload": ConsoleELampPart(center: CGPoint(x: 561, y: 1178), diameter: 21 * lightScale, colour: "red")
    ]

    /// A gain-reduction column, top (1 dB) to bottom (20 dB), LEDs 38 apart at `x`.
    static func reductionColumn(x: CGFloat, top: CGFloat) -> [(db: Double, lamp: ConsoleELampPart)] {
        let marks: [(Double, String)] = [(1, "green"), (3, "green"), (6, "green"), (10, "green"), (15, "amber"), (20, "red")]
        return marks.enumerated().map { i, m in
            (m.0, ConsoleELampPart(center: CGPoint(x: x, y: top + CGFloat(i) * 38), diameter: 18 * lightScale, colour: m.1))
        }
    }
    /// The compressor's GR column (right edge of its section) and the gate / expander's (right edge of its own).
    static let compReductionLEDs = reductionColumn(x: 283, top: 432)
    static let gateReductionLEDs = reductionColumn(x: 283, top: 790)
    /// Where each column's numbers sit (centred), left of its LEDs.
    static let reductionNumberX: CGFloat = 250

    /// The output meter, top (CLIP: over 0 dBFS) to bottom (−36 dBFS): LEDs 48 apart.
    static let meterLEDs: [(db: Double, lamp: ConsoleELampPart)] = {
        let marks: [(Double, String)] = [(0.0001, "red"), (6, "amber"), (3, "amber"), (0, "green"), (-3, "green"), (-6, "green"),
                                         (-9, "green"), (-12, "green"), (-18, "green"), (-24, "green"), (-30, "green"), (-36, "green")]
        return marks.enumerated().map { i, m in
            (m.0, ConsoleELampPart(center: CGPoint(x: 668, y: 500 + CGFloat(i) * 48), diameter: 23 * lightScale, colour: m.1))
        }
    }()
    /// The meter's printed names (CLIP, +6 … −36), centred left of its LEDs.
    static let meterNames = ["CLIP", "+6", "+3", "0", "−3", "−6", "−9", "−12", "−18", "−24", "−30", "−36"]
    static let meterNameX: CGFloat = 622
    /// The meter's scale line, right of its LEDs, with a tick at each LED.
    static let meterLineX: CGFloat = 700
    /// The meter's corner of the silver panel, repainted from the plate's own plain metal so the
    /// bigger LEDs, their names, HOLD and the IN / OUT switch can be laid out afresh.
    static let meterPanel = CGRect(x: 598, y: 322, width: 124, height: 808)
    /// Plain silver on the plate (no printing), tiled over `meterPanel`: two strips side by side.
    static let silverTiles: [CGRect] = [CGRect(x: 600, y: 800, width: 90, height: 140), CGRect(x: 702, y: 800, width: 32, height: 140)]

    static let keys: [String: ConsoleEKeyPart] = [
        "flip": ConsoleEKeyPart(param: "cee.flip", rect: CGRect(x: 185, y: 25, width: 66, height: 34), frame: CGRect(x: 185, y: 25, width: 66, height: 34), on: "cef_flip_on", off: "cef_flip_off"),
        "xfmr": ConsoleEKeyPart(param: "cee.xfmr", rect: CGRect(x: 185, y: 89, width: 66, height: 34), frame: CGRect(x: 185, y: 89, width: 66, height: 34), on: "cef_xfmr_on", off: "cef_xfmr_off"),
        "phase": ConsoleEKeyPart(param: "cee.phase", rect: CGRect(x: 185, y: 153, width: 66, height: 34), frame: CGRect(x: 185, y: 153, width: 66, height: 34), on: "cef_phase_on", off: "cef_phase_off"),
        "pad": ConsoleEKeyPart(param: "cee.pad", rect: CGRect(x: 185, y: 217, width: 66, height: 34), frame: CGRect(x: 185, y: 217, width: 66, height: 34), on: "cef_pad_on", off: "cef_pad_off"),
        "hfbell": ConsoleEKeyPart(param: "cee.hfbell", rect: CGRect(x: 480, y: 55, width: 66, height: 34), frame: CGRect(x: 480, y: 55, width: 66, height: 34), on: "cef_bell_on", off: "cef_bell_off"),
        "lfbell": ConsoleEKeyPart(param: "cee.lfbell", rect: CGRect(x: 480, y: 945, width: 66, height: 34), frame: CGRect(x: 480, y: 945, width: 66, height: 34), on: "cef_bell_on", off: "cef_bell_off"),
        "hold": ConsoleEKeyPart(param: "cee.hold", rect: CGRect(x: 600, y: 352, width: 48, height: 46), frame: CGRect(x: 602.1, y: 349, width: 43.7, height: 52.0), on: "cef_hold_on", off: "cef_hold_off"),
        "power": ConsoleEKeyPart(param: "cee.power", rect: CGRect(x: 383, y: 1222, width: 146, height: 145), frame: CGRect(x: 382.7, y: 1222, width: 146.6, height: 145.0), on: "cef_power_on", off: "cef_power_off")
    ]

    /// The plate's own keys whose state a lamp shows (touch areas).
    static let plateKeys: [String: CGRect] = [
        "link": CGRect(x: 185, y: 357, width: 66, height: 34),
        "sel": CGRect(x: 480, y: 440, width: 68, height: 34),
        "eqin": CGRect(x: 351, y: 1046, width: 46, height: 60),
        "dynsc": CGRect(x: 423, y: 1046, width: 46, height: 60),
        "preeq": CGRect(x: 495, y: 1046, width: 46, height: 60),
        "dynin": CGRect(x: 57, y: 1046, width: 46, height: 60),
        "expin": CGRect(x: 129, y: 1046, width: 46, height: 60),
        "cmpin": CGRect(x: 212, y: 1046, width: 46, height: 60),
        "gatemode": CGRect(x: 154, y: 790, width: 66, height: 34),
        "gatefast": CGRect(x: 150, y: 945, width: 66, height: 30),
        "hpfin": CGRect(x: 47, y: 1210, width: 66, height: 34),
        "predyn": CGRect(x: 185, y: 1325, width: 66, height: 45)
    ]

    /// The meter's IN / OUT switch (up = OUT).
    static let meterSwitch = CGRect(x: 660, y: 345, width: 54, height: 103)
    static let meterSwitchUp = "cef_meter_switch_up", meterSwitchDown = "cef_meter_switch_down"
    /// The fader: its slot's centre line, the cap picture's size, the printed scale (cap centre y for each mark).
    static let faderX: CGFloat = 769.5
    static let faderCap = CGSize(width: 70, height: 171.3)
    static let faderImage = "cef_fader_cap"
    static let faderMarks: [(db: Double, y: CGFloat)] = [(10, 383), (5, 473), (0, 551), (-5, 629.5), (-10, 711.5), (-20, 778.5), (-30, 848), (-40, 915), (-50, 984.5), (ConsoleEChannel.faderFloor, 1053)]
    /// Compressor fast-attack switch, separate from the three rotary controls.
    static let fastAttack = CGRect(x: 164, y: 570, width: 66, height: 30)
    static let fastAttackLamp = ConsoleELampPart(center: CGPoint(x: 139, y: 585), diameter: 21 * lightScale, colour: "red")

    static func faderY(_ db: Double) -> CGFloat {
        let d = min(max(db, ConsoleEChannel.faderFloor), 10)
        for i in 1..<faderMarks.count where d >= faderMarks[i].db {
            let a = faderMarks[i - 1], b = faderMarks[i]
            return b.y + (a.y - b.y) * CGFloat((d - b.db) / (a.db - b.db))
        }
        return faderMarks[faderMarks.count - 1].y
    }
    static func faderDB(_ y: CGFloat) -> Double {
        let yy = min(max(y, faderMarks[0].y), faderMarks[faderMarks.count - 1].y)
        for i in 1..<faderMarks.count where yy <= faderMarks[i].y {
            let a = faderMarks[i - 1], b = faderMarks[i]
            let d = a.db + (b.db - a.db) * Double((yy - a.y) / (b.y - a.y))
            return abs(d) < 0.3 ? 0 : d    // the 0 dB mark catches
        }
        return ConsoleEChannel.faderFloor
    }

    /// Every knob turns ±135° over its range (on its own taper).
    static let travel = VintageTravel.sweep(135)

    /// Every control on the face, once: what it sets, where it is touched, how it moves.
    static let panel: VintagePanel = {
        var c: [VintageControl] = knobs.map {
            VintageControl(id: $0.param, hit: .disc($0.center, max($0.radius, 22)), action: .knob(travel))
        }
        for (_, k) in keys.sorted(by: { $0.key < $1.key }) {
            c.append(VintageControl(id: k.param, hit: .box(k.rect.union(k.displayFrame).insetBy(dx: -4, dy: -4)), action: .toggle))
        }
        func key(_ name: String, _ id: String, _ action: VintageAction = .toggle) {
            guard let r = plateKeys[name] else { preconditionFailure("console e key \(name) missing") }
            c.append(VintageControl(id: id, hit: .box(r.insetBy(dx: -4, dy: -4)), action: action))
        }
        key("link", "cee.link")
        key("sel", "cee.black")
        key("eqin", "cee.eqin")
        key("dynsc", "cee.dynsc")
        key("preeq", "cee.posteq")
        key("cmpin", "cee.cmpin")
        key("dynin", "cee.dynin")
        key("expin", "cee.gate")
        key("gatemode", "cee.gatemode")
        key("gatefast", "cee.gatefast")
        key("hpfin", "cee.hpfin")
        key("predyn", "cee.predyn")
        c.append(VintageControl(id: "cee.meterin", hit: .box(meterSwitch.insetBy(dx: -6, dy: -6)), action: .toggle))
        c.append(VintageControl(id: "cee.fastattack", hit: .box(fastAttack.insetBy(dx: -4, dy: -4)), action: .toggle))
        let top = faderMarks[0].y, bottom = faderMarks[faderMarks.count - 1].y
        c.append(VintageControl(id: "cee.fader",
                                hit: .box(CGRect(x: faderX - faderCap.width / 2 - 6, y: top - faderCap.height / 2,
                                                 width: faderCap.width + 12, height: bottom - top + faderCap.height)),
                                action: .fader(VintageFaderLaw(vertical: true, low: top, high: bottom,
                                                               position: { faderY($0) }, value: { faderDB($0) }, follows: true))))
        return VintagePanel(size: size, controls: c)
    }()
}

/// A word or number printed on the face (drawn live, so it sits exactly with its control).
struct ConsoleELegend {
    let text: String
    let at: CGPoint
    let size: CGFloat
    /// Dark ink (on the silver panel) instead of cream (on the black panels).
    var dark = false
}

extension ConsoleEFaceArt {
    /// The numbers each knob shows (value, text). The OUTPUT knob's scale is printed on the plate.
    static let scaleMarks: [String: [(Double, String)]] = [
        "cee.line": [(-20, "−20"), (-10, "−10"), (0, "0"), (10, "+10"), (20, "+20")],
        "cee.mic": [(20, "20"), (30, "30"), (40, "40"), (50, "50"), (60, "60"), (70, "70")],
        "cee.ratio": [(1, "1"), (1.5, "1.5"), (2, "2"), (4, "4"), (10, "10"), (20, "20")],
        "cee.threshold": [(-20, "−20"), (-10, "−10"), (0, "0"), (10, "+10")],
        "cee.release": [(100, ".1"), (300, ".3"), (1000, "1"), (4000, "4")],
        "cee.gaterange": [(0, "0"), (10, "10"), (20, "20"), (30, "30"), (40, "40")],
        "cee.gatethresh": [(-30, "−30"), (-20, "−20"), (-10, "−10"), (0, "0"), (10, "+10")],
        "cee.gaterelease": [(100, ".1"), (300, ".3"), (1000, "1"), (4000, "4")],
        "cee.hpf": [(16, "16"), (30, "30"), (60, "60"), (120, "120"), (350, "350")],
        "cee.lpf": [(3000, "3"), (6000, "6"), (12000, "12"), (22000, "OUT")],
        "cee.hf": [(-18, "−18"), (-9, "−9"), (0, "0"), (9, "+9"), (18, "+18")],
        "cee.hffreq": [(1500, "1.5"), (3000, "3"), (6000, "6"), (12000, "12"), (16000, "16")],
        "cee.hmf": [(-18, "−18"), (-9, "−9"), (0, "0"), (9, "+9"), (18, "+18")],
        "cee.hmffreq": [(600, ".6"), (1000, "1"), (2500, "2.5"), (5000, "5"), (7000, "7")],
        "cee.hmfq": [(0.1, ".1"), (0.3, ".3"), (1, "1"), (3.5, "3.5")],
        "cee.lmf": [(-18, "−18"), (-9, "−9"), (0, "0"), (9, "+9"), (18, "+18")],
        "cee.lmffreq": [(200, ".2"), (400, ".4"), (700, ".7"), (1500, "1.5"), (2500, "2.5")],
        "cee.lf": [(-18, "−18"), (-9, "−9"), (0, "0"), (9, "+9"), (18, "+18")],
        "cee.lmfq": [(0.1, ".1"), (0.3, ".3"), (1, "1"), (3.5, "3.5")],
        "cee.lffreq": [(30, "30"), (50, "50"), (100, "100"), (200, "200"), (450, "450")]
    ]
    /// A scale's dot and number sit this far outside the knob's picture.
    static let scaleDotGap: CGFloat = 4, scaleTextGap: CGFloat = 14, scaleTextSize: CGFloat = 14

    /// Where a knob's mark sits: its dot and its number, for the mark's place on the sweep (0…1).
    static func scalePlaces(_ k: ConsoleEKnobPart, position t: Double) -> (dot: CGPoint, text: CGPoint) {
        let a = (travel.from + (travel.to - travel.from) * t) * .pi / 180
        func at(_ r: CGFloat) -> CGPoint { CGPoint(x: k.center.x + r * CGFloat(sin(a)), y: k.center.y - r * CGFloat(cos(a))) }
        return (at(k.radius + scaleDotGap), at(k.radius + scaleTextGap))
    }

    /// The fine section rules, as lines through these points.
    static let rules: [[CGPoint]] = [
        [CGPoint(x: 12, y: 300), CGPoint(x: 115, y: 300), CGPoint(x: 160, y: 345), CGPoint(x: 298, y: 345)],
        [CGPoint(x: 12, y: 666), CGPoint(x: 118, y: 666), CGPoint(x: 134, y: 650), CGPoint(x: 298, y: 650)],
        [CGPoint(x: 329, y: 160), CGPoint(x: 401, y: 160), CGPoint(x: 467, y: 285), CGPoint(x: 581, y: 285)],
        [CGPoint(x: 329, y: 828), CGPoint(x: 405, y: 850), CGPoint(x: 467, y: 752), CGPoint(x: 581, y: 752)],
        [CGPoint(x: 12, y: 1159), CGPoint(x: 307, y: 1159)],
        [CGPoint(x: 329, y: 1159), CGPoint(x: 426, y: 1159), CGPoint(x: 470, y: 1201), CGPoint(x: 581, y: 1201)]
    ]

    /// Every printed word and number, in the plate's coordinates.
    static let legends: [ConsoleELegend] = {
        var l: [ConsoleELegend] = [
            .init(text: "LINE", at: CGPoint(x: 60, y: 25), size: 20),
            .init(text: "MIC", at: CGPoint(x: 60, y: 167), size: 20),
            .init(text: "dB", at: CGPoint(x: 80, y: 145), size: 16),
            .init(text: "dB", at: CGPoint(x: 80, y: 287), size: 16),
            .init(text: "DYNAMICS", at: CGPoint(x: 83, y: 334), size: 21),
            .init(text: "OVERLOAD", at: CGPoint(x: 205, y: 318), size: 15),
            .init(text: "RATIO", at: CGPoint(x: 80, y: 475), size: 17),
            .init(text: "COMPRESS", at: CGPoint(x: 80, y: 493), size: 15),
            .init(text: "THRESHOLD", at: CGPoint(x: 187, y: 545), size: 17),
            .init(text: "RELEASE", at: CGPoint(x: 80, y: 646), size: 17),
            .init(text: "THRESHOLD", at: CGPoint(x: 187, y: 767), size: 17),
            .init(text: "RANGE", at: CGPoint(x: 80, y: 817), size: 17),
            .init(text: "EXPAND", at: CGPoint(x: 80, y: 835), size: 15),
            .init(text: "RELEASE", at: CGPoint(x: 80, y: 984), size: 17),
            .init(text: "EX", at: CGPoint(x: 164, y: 886), size: 15),
            .init(text: "G", at: CGPoint(x: 212, y: 886), size: 15),
            .init(text: "GR", at: CGPoint(x: reductionNumberX, y: compReductionLEDs[0].lamp.center.y - 24), size: 15),
            .init(text: "GR", at: CGPoint(x: reductionNumberX, y: gateReductionLEDs[0].lamp.center.y - 24), size: 15),
            .init(text: "DYNAMICS", at: CGPoint(x: 153, y: 1030), size: 18),
            .init(text: "FILTERS", at: CGPoint(x: 62, y: 1182), size: 20),
            .init(text: "Hz", at: CGPoint(x: 80, y: 1390), size: 17),
            .init(text: "kHz", at: CGPoint(x: 218, y: 1300), size: 17),
            .init(text: "HF", at: CGPoint(x: 344, y: 25), size: 20),
            .init(text: "HMF", at: CGPoint(x: 345, y: 338), size: 20),
            .init(text: "LMF", at: CGPoint(x: 345, y: 521), size: 20),
            .init(text: "LF", at: CGPoint(x: 345, y: 865), size: 20),
            .init(text: "EQUALISER", at: CGPoint(x: 513, y: 428), size: 17),
            .init(text: "BLK", at: CGPoint(x: 485, y: 553), size: 15),
            .init(text: "BRN", at: CGPoint(x: 543, y: 553), size: 15),
            .init(text: "Q", at: CGPoint(x: 374, y: 488), size: 16),
            .init(text: "Q", at: CGPoint(x: 374, y: 808), size: 16),
            .init(text: "EQUALISER", at: CGPoint(x: 446, y: 1030), size: 18),
            .init(text: "OVERLOAD", at: CGPoint(x: 505, y: 1178), size: 15),
            .init(text: "HOLD", at: CGPoint(x: 624, y: 335), size: 15, dark: true),
            .init(text: "OUT", at: CGPoint(x: meterSwitch.midX, y: meterSwitch.minY - 10), size: 15, dark: true),
            .init(text: "IN", at: CGPoint(x: meterSwitch.midX, y: meterSwitch.maxY + 11), size: 15, dark: true),
            .init(text: "dBFS", at: CGPoint(x: meterNameX, y: (meterLEDs.last?.lamp.center.y ?? 0) + 44), size: 15, dark: true)
        ]
        for column in [compReductionLEDs, gateReductionLEDs] {
            for m in column { l.append(.init(text: String(Int(m.db)), at: CGPoint(x: reductionNumberX, y: m.lamp.center.y), size: 15)) }
        }
        for (name, m) in zip(meterNames, meterLEDs) {
            l.append(.init(text: name, at: CGPoint(x: meterNameX, y: m.lamp.center.y), size: 15, dark: true))
        }
        for id in ["hf", "hmf", "lmf", "lf", "hffreq", "hmffreq", "lmffreq", "lffreq"] {
            if let k = knobs.first(where: { $0.id == id }) {
                let unit = id == "lffreq" ? "Hz" : id.hasSuffix("freq") ? "kHz" : "dB"
                l.append(.init(text: unit, at: CGPoint(x: k.center.x, y: k.center.y + 50), size: 16))
            }
        }
        return l
    }()
}
