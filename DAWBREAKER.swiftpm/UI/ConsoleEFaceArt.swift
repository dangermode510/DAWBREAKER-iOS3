// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - CONSOLE E's face: where every part sits and how each control is touched
//
// Coordinates are the faceplate's own pixels (1024 × 1536, top-left origin). Resources/ConsoleEFace
// holds the plate with every moving part, lamp and scale number taken off (cef_plate) and each part
// as its own picture cut from the supplied knob, key and lamp sheets at their full resolution
// (cef_*). The face (UI/ConsoleEFace.swift) draws the plate, then each part at its place, scaled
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
}

enum ConsoleEFaceArt {
    static let size = CGSize(width: 1024, height: 1536)
    static let plate = "cef_plate"

    static let knobs: [ConsoleEKnobPart] = [
        ConsoleEKnobPart(id: "line", param: "cee.line", center: CGPoint(x: 168, y: 188), radius: 38.2, image: "cef_knob_silver"),
        ConsoleEKnobPart(id: "mic", param: "cee.mic", center: CGPoint(x: 166, y: 318), radius: 37.2, image: "cef_knob_red"),
        ConsoleEKnobPart(id: "ratio", param: "cee.ratio", center: CGPoint(x: 162, y: 478), radius: 33.9, image: "cef_knob_silver"),
        ConsoleEKnobPart(id: "compress", param: "cee.compress", center: CGPoint(x: 164, y: 590), radius: 36.0, image: "cef_knob_silver"),
        ConsoleEKnobPart(id: "attack", param: "cee.attack", center: CGPoint(x: 163, y: 720), radius: 31.3, image: "cef_knob_small"),
        ConsoleEKnobPart(id: "threshold", param: "cee.threshold", center: CGPoint(x: 300, y: 592), radius: 36.0, image: "cef_knob_silver"),
        ConsoleEKnobPart(id: "release", param: "cee.release", center: CGPoint(x: 306, y: 719), radius: 29.2, image: "cef_knob_small"),
        ConsoleEKnobPart(id: "gaterange", param: "cee.gaterange", center: CGPoint(x: 172, y: 862), radius: 31.2, image: "cef_knob_gate"),
        ConsoleEKnobPart(id: "gatethresh", param: "cee.gatethresh", center: CGPoint(x: 174, y: 950), radius: 32.4, image: "cef_knob_gate"),
        ConsoleEKnobPart(id: "gateattack", param: "cee.gateattack", center: CGPoint(x: 146, y: 1070), radius: 30.0, image: "cef_knob_gate"),
        ConsoleEKnobPart(id: "gaterelease", param: "cee.gaterelease", center: CGPoint(x: 296, y: 1070), radius: 30.0, image: "cef_knob_gate"),
        ConsoleEKnobPart(id: "hpf", param: "cee.hpf", center: CGPoint(x: 291, y: 1316), radius: 35.0, image: "cef_knob_silver"),
        ConsoleEKnobPart(id: "lpf", param: "cee.lpf", center: CGPoint(x: 164, y: 1407), radius: 36.0, image: "cef_knob_silver"),
        ConsoleEKnobPart(id: "hf", param: "cee.hf", center: CGPoint(x: 467, y: 184), radius: 39.6, image: "cef_knob_red"),
        ConsoleEKnobPart(id: "hffreq", param: "cee.hffreq", center: CGPoint(x: 587, y: 274), radius: 36.0, image: "cef_knob_red"),
        ConsoleEKnobPart(id: "hmf", param: "cee.hmf", center: CGPoint(x: 467, y: 367), radius: 37.2, image: "cef_knob_green"),
        ConsoleEKnobPart(id: "hmffreq", param: "cee.hmffreq", center: CGPoint(x: 587, y: 461), radius: 36.0, image: "cef_knob_green"),
        ConsoleEKnobPart(id: "hmfq", param: "cee.hmfq", center: CGPoint(x: 467, y: 537), radius: 37.2, image: "cef_knob_green"),
        ConsoleEKnobPart(id: "lmf", param: "cee.lmf", center: CGPoint(x: 468, y: 710), radius: 37.2, image: "cef_knob_blue"),
        ConsoleEKnobPart(id: "lmffreq", param: "cee.lmffreq", center: CGPoint(x: 590, y: 766), radius: 36.0, image: "cef_knob_blue"),
        ConsoleEKnobPart(id: "lf", param: "cee.lf", center: CGPoint(x: 467, y: 885), radius: 38.4, image: "cef_knob_brown"),
        ConsoleEKnobPart(id: "lffreq", param: "cee.lffreq", center: CGPoint(x: 590, y: 913), radius: 34.8, image: "cef_knob_brown"),
        ConsoleEKnobPart(id: "output", param: "cee.output", center: CGPoint(x: 807, y: 1364), radius: 54.1, image: "cef_knob_silver")
    ]

    static let lamps: [String: ConsoleELampPart] = [
        "line": ConsoleELampPart(center: CGPoint(x: 220, y: 137), diameter: 22, colour: "green"),
        "mic": ConsoleELampPart(center: CGPoint(x: 221, y: 270), diameter: 22, colour: "red"),
        "ovld": ConsoleELampPart(center: CGPoint(x: 341, y: 402), diameter: 20, colour: "red"),
        "link": ConsoleELampPart(center: CGPoint(x: 305, y: 441), diameter: 17, colour: "amber"),
        "cmp": ConsoleELampPart(center: CGPoint(x: 156, y: 1214), diameter: 17, colour: "green"),
        "exp": ConsoleELampPart(center: CGPoint(x: 232, y: 1214), diameter: 17, colour: "amber"),
        "gate": ConsoleELampPart(center: CGPoint(x: 308, y: 1214), diameter: 17, colour: "red"),
        "predyn": ConsoleELampPart(center: CGPoint(x: 324, y: 1385), diameter: 18, colour: "amber"),
        "blk": ConsoleELampPart(center: CGPoint(x: 574, y: 638), diameter: 16, colour: "amber"),
        "brn": ConsoleELampPart(center: CGPoint(x: 621, y: 639), diameter: 16, colour: "amber"),
        "eqin": ConsoleELampPart(center: CGPoint(x: 426, y: 1145), diameter: 16, colour: "green"),
        "dynsc": ConsoleELampPart(center: CGPoint(x: 492, y: 1145), diameter: 16, colour: "amber"),
        "preeq": ConsoleELampPart(center: CGPoint(x: 556, y: 1145), diameter: 16, colour: "amber"),
        "posteq": ConsoleELampPart(center: CGPoint(x: 620, y: 1146), diameter: 16, colour: "amber"),
        "overload": ConsoleELampPart(center: CGPoint(x: 631, y: 1208), diameter: 16, colour: "red")
    ]

    /// The gate's GR column, top (1 dB) to bottom (20 dB).
    static let reductionLEDs: [(db: Double, lamp: ConsoleELampPart)] = [
        (1, ConsoleELampPart(center: CGPoint(x: 317, y: 924), diameter: 16, colour: "green")),
        (3, ConsoleELampPart(center: CGPoint(x: 317, y: 943.5), diameter: 16, colour: "green")),
        (6, ConsoleELampPart(center: CGPoint(x: 317, y: 963), diameter: 16, colour: "green")),
        (10, ConsoleELampPart(center: CGPoint(x: 317, y: 982.5), diameter: 16, colour: "green")),
        (15, ConsoleELampPart(center: CGPoint(x: 317, y: 1002), diameter: 16, colour: "amber")),
        (20, ConsoleELampPart(center: CGPoint(x: 317, y: 1021.5), diameter: 16, colour: "red"))
    ]

    /// The output meter, top (CLIP: over 0 dBFS) to bottom (−36 dBFS).
    static let meterLEDs: [(db: Double, lamp: ConsoleELampPart)] = [
        (0.0001, ConsoleELampPart(center: CGPoint(x: 734, y: 505), diameter: 19, colour: "red")),
        (6, ConsoleELampPart(center: CGPoint(x: 734, y: 535.5), diameter: 19, colour: "amber")),
        (3, ConsoleELampPart(center: CGPoint(x: 734, y: 564.5), diameter: 19, colour: "amber")),
        (0, ConsoleELampPart(center: CGPoint(x: 734, y: 593.5), diameter: 19, colour: "green")),
        (-3, ConsoleELampPart(center: CGPoint(x: 734, y: 622), diameter: 19, colour: "green")),
        (-6, ConsoleELampPart(center: CGPoint(x: 734, y: 651), diameter: 19, colour: "green")),
        (-9, ConsoleELampPart(center: CGPoint(x: 734, y: 679), diameter: 19, colour: "green")),
        (-12, ConsoleELampPart(center: CGPoint(x: 734, y: 707.5), diameter: 19, colour: "green")),
        (-18, ConsoleELampPart(center: CGPoint(x: 734, y: 736), diameter: 19, colour: "green")),
        (-24, ConsoleELampPart(center: CGPoint(x: 734, y: 764), diameter: 19, colour: "green")),
        (-30, ConsoleELampPart(center: CGPoint(x: 734, y: 793), diameter: 19, colour: "green")),
        (-36, ConsoleELampPart(center: CGPoint(x: 734, y: 821), diameter: 19, colour: "green"))
    ]

    static let keys: [String: ConsoleEKeyPart] = [
        "flip": ConsoleEKeyPart(param: "cee.flip", rect: CGRect(x: 274, y: 120, width: 69, height: 33), frame: CGRect(x: 278.3, y: 120.0, width: 60.3, height: 33.0), on: "cef_flip_on", off: "cef_flip_off"),
        "xfmr": ConsoleEKeyPart(param: "cee.xfmr", rect: CGRect(x: 274, y: 179, width: 69, height: 34), frame: CGRect(x: 276.7, y: 179.0, width: 63.7, height: 34.0), on: "cef_xfmr_on", off: "cef_xfmr_off"),
        "phase": ConsoleEKeyPart(param: "cee.phase", rect: CGRect(x: 274, y: 239, width: 69, height: 33), frame: CGRect(x: 277.6, y: 239.0, width: 61.9, height: 33.0), on: "cef_phase_on", off: "cef_phase_off"),
        "pad": ConsoleEKeyPart(param: "cee.pad", rect: CGRect(x: 274, y: 306, width: 69, height: 33), frame: CGRect(x: 276.8, y: 306.0, width: 63.3, height: 33.0), on: "cef_pad_on", off: "cef_pad_off"),
        "hfbell": ConsoleEKeyPart(param: "cee.hfbell", rect: CGRect(x: 561, y: 155, width: 66, height: 33), frame: CGRect(x: 563.9, y: 155.0, width: 60.2, height: 33.0), on: "cef_bell_on", off: "cef_bell_off"),
        "lfbell": ConsoleEKeyPart(param: "cee.lfbell", rect: CGRect(x: 559, y: 972, width: 70, height: 33), frame: CGRect(x: 563.9, y: 972.0, width: 60.2, height: 33.0), on: "cef_bell_on", off: "cef_bell_off"),
        "gate": ConsoleEKeyPart(param: "cee.gate", rect: CGRect(x: 282, y: 836, width: 65, height: 36), frame: CGRect(x: 282.0, y: 836.0, width: 65.0, height: 36.0), on: "cef_gate_on", off: "cef_gate_off"),
        "hpfin": ConsoleEKeyPart(param: "cee.hpfin", rect: CGRect(x: 127, y: 1283, width: 61, height: 36), frame: CGRect(x: 127.0, y: 1283.0, width: 61.0, height: 36.0), on: "cef_hpf_on", off: "cef_hpf_off"),
        "hold": ConsoleEKeyPart(param: "cee.hold", rect: CGRect(x: 700, y: 424, width: 48, height: 46), frame: CGRect(x: 702.1, y: 421.0, width: 43.7, height: 52.0), on: "cef_hold_on", off: "cef_hold_off"),
        "power": ConsoleEKeyPart(param: "cee.power", rect: CGRect(x: 449, y: 1284, width: 146, height: 145), frame: CGRect(x: 448.7, y: 1284.0, width: 146.6, height: 145.0), on: "cef_power_on", off: "cef_power_off")
    ]

    /// The plate's own keys whose state a lamp shows (touch areas).
    static let plateKeys: [String: CGRect] = [
        "link": CGRect(x: 279, y: 458, width: 58, height: 31),
        "sel": CGRect(x: 563, y: 577, width: 67, height: 32),
        "eqin": CGRect(x: 400, y: 1067, width: 50, height: 59),
        "dynsc": CGRect(x: 465, y: 1067, width: 50, height: 59),
        "preeq": CGRect(x: 530, y: 1067, width: 50, height: 58),
        "posteq": CGRect(x: 593, y: 1067, width: 50, height: 58),
        "cmpin": CGRect(x: 132, y: 1150, width: 45, height: 46),
        "expin": CGRect(x: 210, y: 1150, width: 44, height: 46),
        "gatein": CGRect(x: 285, y: 1150, width: 47, height: 46),
        "predyn": CGRect(x: 291, y: 1403, width: 64, height: 45)
    ]

    /// The meter's IN / OUT switch (up = OUT).
    static let meterSwitch = CGRect(x: 691, y: 1022, width: 54, height: 103)
    static let meterSwitchUp = "cef_meter_switch_up", meterSwitchDown = "cef_meter_switch_down"
    /// The fader: its slot's centre line, the cap picture's size, the printed scale (cap centre y for each mark).
    static let faderX: CGFloat = 835.5
    static let faderCap = CGSize(width: 70, height: 171.3)
    static let faderImage = "cef_fader_cap"
    static let faderMarks: [(db: Double, y: CGFloat)] = [(10, 445), (5, 535), (0, 613), (-5, 691.5), (-10, 773.5), (-20, 840.5), (-30, 910), (-40, 977), (-50, 1046.5), (ConsoleEChannel.faderFloor, 1115)]
    /// The RELEASE knob's AUTO key: the word to its right.
    static let autoRelease = CGRect(x: 330, y: 694, width: 46, height: 22)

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
            c.append(VintageControl(id: k.param, hit: .box(k.rect.insetBy(dx: -4, dy: -4)), action: .toggle))
        }
        func key(_ name: String, _ id: String, _ action: VintageAction = .toggle) {
            guard let r = plateKeys[name] else { preconditionFailure("console e key \(name) missing") }
            c.append(VintageControl(id: id, hit: .box(r.insetBy(dx: -4, dy: -4)), action: action))
        }
        key("link", "cee.link")
        key("sel", "cee.black")
        key("eqin", "cee.eqin")
        key("dynsc", "cee.dynsc")
        key("preeq", "cee.posteq", .choose(0))
        key("posteq", "cee.posteq", .choose(1))
        key("cmpin", "cee.cmpin")
        key("expin", "cee.gatemode", .choose(0))
        key("gatein", "cee.gatemode", .choose(1))
        key("predyn", "cee.predyn")
        c.append(VintageControl(id: "cee.meterin", hit: .box(meterSwitch.insetBy(dx: -6, dy: -6)), action: .toggle))
        c.append(VintageControl(id: "cee.autorelease", hit: .box(autoRelease), action: .toggle))
        let top = faderMarks[0].y, bottom = faderMarks[faderMarks.count - 1].y
        c.append(VintageControl(id: "cee.fader",
                                hit: .box(CGRect(x: faderX - faderCap.width / 2 - 6, y: top - faderCap.height / 2,
                                                 width: faderCap.width + 12, height: bottom - top + faderCap.height)),
                                action: .fader(VintageFaderLaw(vertical: true, low: top, high: bottom,
                                                               position: { faderY($0) }, value: { faderDB($0) }, follows: true))))
        return VintagePanel(size: size, controls: c)
    }()
}
