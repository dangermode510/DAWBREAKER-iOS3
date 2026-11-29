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
        ConsoleEKnobPart(id: "threshold", param: "cee.threshold", center: CGPoint(x: 218, y: 514), radius: 33.0, image: "cef_knob_silver"),
        ConsoleEKnobPart(id: "release", param: "cee.release", center: CGPoint(x: 80, y: 594), radius: 33.0, image: "cef_knob_small"),
        ConsoleEKnobPart(id: "gaterange", param: "cee.gaterange", center: CGPoint(x: 80, y: 767), radius: 33.0, image: "cef_knob_gate"),
        ConsoleEKnobPart(id: "gatethresh", param: "cee.gatethresh", center: CGPoint(x: 218, y: 677), radius: 33.0, image: "cef_knob_gate"),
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

    static let lamps: [String: ConsoleELampPart] = [
        "line": ConsoleELampPart(center: CGPoint(x: 135, y: 46), diameter: 26, colour: "green"),
        "mic": ConsoleELampPart(center: CGPoint(x: 135, y: 188), diameter: 26, colour: "red"),
        "ovld": ConsoleELampPart(center: CGPoint(x: 267, y: 320), diameter: 24, colour: "red"),
        "link": ConsoleELampPart(center: CGPoint(x: 218, y: 366), diameter: 22, colour: "amber"),
        "dynin": ConsoleELampPart(center: CGPoint(x: 80, y: 1132), diameter: 22, colour: "green"),
        "exmode": ConsoleELampPart(center: CGPoint(x: 190, y: 813), diameter: 18, colour: "amber"),
        "cmp": ConsoleELampPart(center: CGPoint(x: 235, y: 1132), diameter: 22, colour: "green"),
        "exp": ConsoleELampPart(center: CGPoint(x: 152, y: 1132), diameter: 22, colour: "amber"),
        "gate": ConsoleELampPart(center: CGPoint(x: 218, y: 813), diameter: 22, colour: "red"),
        "predyn": ConsoleELampPart(center: CGPoint(x: 218, y: 1308), diameter: 23, colour: "amber"),
        "blk": ConsoleELampPart(center: CGPoint(x: 482, y: 505), diameter: 21, colour: "amber"),
        "brn": ConsoleELampPart(center: CGPoint(x: 535, y: 505), diameter: 21, colour: "amber"),
        "eqin": ConsoleELampPart(center: CGPoint(x: 374, y: 1132), diameter: 21, colour: "green"),
        "dynsc": ConsoleELampPart(center: CGPoint(x: 446, y: 1132), diameter: 21, colour: "amber"),
        "preeq": ConsoleELampPart(center: CGPoint(x: 518, y: 1132), diameter: 21, colour: "amber"),
        "overload": ConsoleELampPart(center: CGPoint(x: 565, y: 1212), diameter: 21, colour: "red")
    ]

    /// The gate's GR column, top (1 dB) to bottom (20 dB).
    static let reductionLEDs: [(db: Double, lamp: ConsoleELampPart)] = [
        (1, ConsoleELampPart(center: CGPoint(x: 240, y: 835), diameter: 18, colour: "green")),
        (3, ConsoleELampPart(center: CGPoint(x: 240, y: 865.225), diameter: 18, colour: "green")),
        (6, ConsoleELampPart(center: CGPoint(x: 240, y: 895.45), diameter: 18, colour: "green")),
        (10, ConsoleELampPart(center: CGPoint(x: 240, y: 925.675), diameter: 18, colour: "green")),
        (15, ConsoleELampPart(center: CGPoint(x: 240, y: 955.9), diameter: 18, colour: "amber")),
        (20, ConsoleELampPart(center: CGPoint(x: 240, y: 986.125), diameter: 18, colour: "red"))
    ]

    /// The output meter, top (CLIP: over 0 dBFS) to bottom (−36 dBFS).
    static let meterLEDs: [(db: Double, lamp: ConsoleELampPart)] = [
        (0.0001, ConsoleELampPart(center: CGPoint(x: 668, y: 443), diameter: 23, colour: "red")),
        (6, ConsoleELampPart(center: CGPoint(x: 668, y: 473.5), diameter: 23, colour: "amber")),
        (3, ConsoleELampPart(center: CGPoint(x: 668, y: 502.5), diameter: 23, colour: "amber")),
        (0, ConsoleELampPart(center: CGPoint(x: 668, y: 531.5), diameter: 23, colour: "green")),
        (-3, ConsoleELampPart(center: CGPoint(x: 668, y: 560), diameter: 23, colour: "green")),
        (-6, ConsoleELampPart(center: CGPoint(x: 668, y: 589), diameter: 23, colour: "green")),
        (-9, ConsoleELampPart(center: CGPoint(x: 668, y: 617), diameter: 23, colour: "green")),
        (-12, ConsoleELampPart(center: CGPoint(x: 668, y: 645.5), diameter: 23, colour: "green")),
        (-18, ConsoleELampPart(center: CGPoint(x: 668, y: 674), diameter: 23, colour: "green")),
        (-24, ConsoleELampPart(center: CGPoint(x: 668, y: 702), diameter: 23, colour: "green")),
        (-30, ConsoleELampPart(center: CGPoint(x: 668, y: 731), diameter: 23, colour: "green")),
        (-36, ConsoleELampPart(center: CGPoint(x: 668, y: 759), diameter: 23, colour: "green"))
    ]

    static let keys: [String: ConsoleEKeyPart] = [
        "flip": ConsoleEKeyPart(param: "cee.flip", rect: CGRect(x: 185, y: 25, width: 66, height: 34), frame: CGRect(x: 185, y: 25, width: 66, height: 34), on: "cef_flip_on", off: "cef_flip_off"),
        "xfmr": ConsoleEKeyPart(param: "cee.xfmr", rect: CGRect(x: 185, y: 89, width: 66, height: 34), frame: CGRect(x: 185, y: 89, width: 66, height: 34), on: "cef_xfmr_on", off: "cef_xfmr_off"),
        "phase": ConsoleEKeyPart(param: "cee.phase", rect: CGRect(x: 185, y: 153, width: 66, height: 34), frame: CGRect(x: 185, y: 153, width: 66, height: 34), on: "cef_phase_on", off: "cef_phase_off"),
        "pad": ConsoleEKeyPart(param: "cee.pad", rect: CGRect(x: 185, y: 217, width: 66, height: 34), frame: CGRect(x: 185, y: 217, width: 66, height: 34), on: "cef_pad_on", off: "cef_pad_off"),
        "hfbell": ConsoleEKeyPart(param: "cee.hfbell", rect: CGRect(x: 480, y: 55, width: 66, height: 34), frame: CGRect(x: 480, y: 55, width: 66, height: 34), on: "cef_bell_on", off: "cef_bell_off"),
        "lfbell": ConsoleEKeyPart(param: "cee.lfbell", rect: CGRect(x: 480, y: 945, width: 66, height: 34), frame: CGRect(x: 480, y: 945, width: 66, height: 34), on: "cef_bell_on", off: "cef_bell_off"),
        "hold": ConsoleEKeyPart(param: "cee.hold", rect: CGRect(x: 634, y: 362, width: 48, height: 46), frame: CGRect(x: 636.1, y: 359, width: 43.7, height: 52.0), on: "cef_hold_on", off: "cef_hold_off"),
        "power": ConsoleEKeyPart(param: "cee.power", rect: CGRect(x: 383, y: 1222, width: 146, height: 145), frame: CGRect(x: 382.7, y: 1222, width: 146.6, height: 145.0), on: "cef_power_on", off: "cef_power_off")
    ]

    /// The plate's own keys whose state a lamp shows (touch areas).
    static let plateKeys: [String: CGRect] = [
        "link": CGRect(x: 185, y: 385, width: 66, height: 34),
        "sel": CGRect(x: 480, y: 455, width: 68, height: 34),
        "eqin": CGRect(x: 351, y: 1048, width: 46, height: 65),
        "dynsc": CGRect(x: 423, y: 1048, width: 46, height: 65),
        "preeq": CGRect(x: 495, y: 1048, width: 46, height: 65),
        "dynin": CGRect(x: 57, y: 1048, width: 46, height: 65),
        "expin": CGRect(x: 129, y: 1048, width: 46, height: 65),
        "cmpin": CGRect(x: 212, y: 1048, width: 46, height: 65),
        "gatemode": CGRect(x: 185, y: 750, width: 66, height: 34),
        "gatefast": CGRect(x: 151, y: 971, width: 66, height: 30),
        "hpfin": CGRect(x: 47, y: 1210, width: 66, height: 34),
        "predyn": CGRect(x: 185, y: 1325, width: 66, height: 45)
    ]

    /// The meter's IN / OUT switch (up = OUT).
    static let meterSwitch = CGRect(x: 625, y: 960, width: 54, height: 103)
    static let meterSwitchUp = "cef_meter_switch_up", meterSwitchDown = "cef_meter_switch_down"
    /// The fader: its slot's centre line, the cap picture's size, the printed scale (cap centre y for each mark).
    static let faderX: CGFloat = 769.5
    static let faderCap = CGSize(width: 70, height: 171.3)
    static let faderImage = "cef_fader_cap"
    static let faderMarks: [(db: Double, y: CGFloat)] = [(10, 383), (5, 473), (0, 551), (-5, 629.5), (-10, 711.5), (-20, 778.5), (-30, 848), (-40, 915), (-50, 984.5), (ConsoleEChannel.faderFloor, 1053)]
    /// Compressor fast-attack switch, separate from the three rotary controls.
    static let fastAttack = CGRect(x: 152, y: 620, width: 68, height: 30)
    static let fastAttackLamp = ConsoleELampPart(center: CGPoint(x: 142, y: 635), diameter: 21, colour: "red")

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
