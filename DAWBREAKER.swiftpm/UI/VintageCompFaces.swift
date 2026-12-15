// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import Combine
import UIKit
import GameController

// MARK: - OPTO, FET, VCA, BUS COMP and RED COMP: the hardware faces
//
// Each face is its supplied faceplate (Resources/VintageComp/vcomp_<unit>_plate.jpg, the model
// names painted out and the Danger Audio name printed in) with every moving part a separate layer
// placed in the plate's own pixels. The window has the plate's shape (WindowPlate), so the plate
// fills it edge to edge at any size.
//
// Knobs: a spun-metal knob's body stays still, lit as the room lights it, and only its pointer
// turns (`<part>_body` / `<part>_pointer`, cut from the supplied knob art); RED COMP's caps keep
// their reflections still while the dot turns; OPTO's moulded knobs turn whole about the art's
// own pivot. Each knob reads its printed scale: the angle of every printed mark (measured on the
// art), so the pointer lands on the number the sound is at. Stepped controls (BUS COMP's ATTACK /
// RELEASE / RATIO, RED COMP's RATIO, OPTO's meter switch) click from mark to mark. Every knob
// turns with Console E's weight: 450 pt of drag on the screen for the whole sweep, whatever the
// window's size.
//
// Buttons and lamps swap between their lit and unlit art; unlit art shows no light at all.
// Needles are drawn as shapes traced from the supplied needle (sharp at any size and angle) and
// driven by the DSP's own meter movement (Engine/Kit/VintageCompParts.swift), read at 60 Hz; the
// face never animates them itself. A dark unit (POWER off, FET's METER OFF) shows its dim dial
// and the needle on its pin.

// MARK: Layout

/// A printed scale: (value, angle) pairs, angles in degrees clockwise from straight up.
struct CompScale {
    let marks: [(Double, Double)]
    var log = false

    private func key(_ v: Double) -> Double { log ? Foundation.log(max(v, 1e-9)) : v }

    func angle(_ value: Double) -> Double {
        let v = key(value)
        guard let first = marks.first, let last = marks.last else { return 0 }
        if v <= key(first.0) { return first.1 }
        if v >= key(last.0) { return last.1 }
        for i in 1..<marks.count where v <= key(marks[i].0) {
            let a = marks[i - 1], b = marks[i]
            let t = (v - key(a.0)) / max(key(b.0) - key(a.0), 1e-12)
            return a.1 + (b.1 - a.1) * t
        }
        return last.1
    }

    func value(_ angle: Double) -> Double {
        guard let first = marks.first, let last = marks.last else { return 0 }
        if angle <= first.1 { return first.0 }
        if angle >= last.1 { return last.0 }
        for i in 1..<marks.count where angle <= marks[i].1 {
            let a = marks[i - 1], b = marks[i]
            let t = (angle - a.1) / max(b.1 - a.1, 1e-12)
            let k = key(a.0) + (key(b.0) - key(a.0)) * t
            return log ? exp(k) : k
        }
        return last.0
    }

    var sweep: (Double, Double) { (marks.first?.1 ?? -135, marks.last?.1 ?? 135) }
}

/// A rotary control on the plate.
struct CompKnobSpec {
    let id: String
    let sprite: String
    let rect: CGRect
    let shadow: CGRect?
    let scale: CompScale
    /// The angle the sprite's pointer has as drawn.
    let pictured: Double
    /// Clicks between marks (a step parameter: mark values are its indices).
    var stepped = false
    /// RED COMP: the cap stays still, only `<sprite>_dot` turns.
    var fixedCap = false
    /// A pull switch in the shaft (VCA THRESHOLD's PULL/SC): the knob stands proud while on.
    var pull: String? = nil
    /// The knob's body (`<sprite>_body`) stays still, lit as the room lights it, and only its
    /// pointer (`<sprite>_pointer`) turns: spun metal and skirts look the same at every angle,
    /// so turning the whole picture would turn its reflections with it.
    var still = false
    /// The point the art turns about, in the sprite's own pixels (nil: its centre).
    var pivot: CGPoint? = nil
    /// A click at one end of the travel (FET ATTACK's OFF): the value the knob settles on.
    var detent: ((Double) -> Double)? = nil
}

/// A push button, latching switch or toggle on the plate.
struct CompButtonSpec {
    enum Action {
        /// Sets a step parameter to this index (lit while it is).
        case select(Int)
        /// Flips a toggle.
        case toggle
        /// A FET ratio button: this bit of the ratio set.
        case ratioBit(Int)
    }
    let id: String
    let rect: CGRect
    let lit: String
    let dark: String
    let action: Action
    var glow: (String, CGRect)?
    var label: String
}

/// A lamp the DSP lights (meter slot ≥ 0.5).
struct CompLampSpec {
    let slot: Int
    let rect: CGRect
    let on: String
    let off: String
    let glow: (String, CGRect)?
}

/// A meter: dial (lit and dim), needle on its pivot, glass.
struct CompMeterSpec {
    let slot: Int
    let dial: String
    let rect: CGRect
    let needle: CompNeedleInk
    let needleRect: CGRect
    let arch: Bool
}

/// A two-way switch the art has no part for (OPTO's COMPRESS / LIMIT), printed in the plate's
/// own ink: the chosen word in the red of the logo, the other in faded ink.
struct CompPrintedSwitch {
    let id: String
    let rect: CGRect
    let names: [String]
    let ink: Color
    let lit: Color
    /// A printed name before the choices ("LIMITER  OFF · ON").
    var title: String? = nil
    var fontSize: CGFloat = 20
}

/// A stepped control the art has no part for (RED COMP's LIMIT THRESHOLD), printed: its name and
/// the step it is on. Drag up / down like a knob (Shift fine), double-tap for the default.
struct CompPrintedStepper {
    let id: String
    let rect: CGRect
    let title: String
    let ink: Color
    let lit: Color
}

/// A printed lamp: a dot and a word that light while the DSP lights the slot (RED COMP's LIMIT).
struct CompPrintedLamp {
    let slot: Int
    let rect: CGRect
    let text: String
    let ink: Color
    let lit: Color
}

/// The VCA's PULL/SC: the printed words open the key menu (internal, or a track / input to
/// listen to); while pulled they are lit and the key's name is printed under them.
struct CompSidechainSpec {
    let id: String
    let rect: CGRect
    let nameRect: CGRect
    let ink: Color
    let lit: Color
}

struct CompFaceLayout {
    let plate: String
    let size: CGSize
    let knobs: [CompKnobSpec]
    let buttons: [CompButtonSpec]
    let lamps: [CompLampSpec]
    let meters: [CompMeterSpec]
    var switches: [CompPrintedSwitch] = []
    var steppers: [CompPrintedStepper] = []
    var printedLamps: [CompPrintedLamp] = []
    var sidechain: CompSidechainSpec? = nil
}

// MARK: The five plates

enum CompFaces {
    private static func R(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
    private static func knob(_ unit: String, _ id: String, _ part: String, _ r: CGRect, _ s: CGRect?, _ marks: [(Double, Double)],
                             pictured: Double, log: Bool = false, stepped: Bool = false, fixedCap: Bool = false, pull: String? = nil,
                             still: Bool = true, pivot: CGPoint? = nil) -> CompKnobSpec {
        CompKnobSpec(id: id, sprite: "vcomp_\(unit)_\(part)\(fixedCap ? "_cap" : "")", rect: r, shadow: s,
                        scale: CompScale(marks: marks, log: log), pictured: pictured, stepped: stepped, fixedCap: fixedCap, pull: pull,
                        still: still && !fixedCap, pivot: pivot)
    }

    // Values remain in the original absolute parameter domain. Printed
    // attenuation and pointer share the same positions on the hardware arc.
    static let fetAttenuationMarks: [(Double, Double, String)] = [
        (-12, -160, "∞"), (0, -120, "48"), (12, -80, "36"),
        (18, -40, "30"), (24, 0, "24"), (30, 40, "18"),
        (36, 80, "12"), (42, 120, "6"), (48, 160, "0")
    ]
    static let fet: CompFaceLayout = {
        let dial = fetAttenuationMarks.map { ($0.0, $0.1) }
        let ratioRects = [R(1140, 279, 51, 63), R(1140, 220, 51, 63), R(1140, 158, 51, 63), R(1140, 96, 51, 63)]   // 4, 8, 12, 20
        let meterRects = [R(1696, 93, 49, 63), R(1696, 153, 49, 63), R(1696, 215, 49, 63), R(1696, 275, 49, 63)]  // GR, +8, +4, OFF
        let ratioArt = ["4", "8", "12", "20"]
        let meterArt = ["gr", "plus8", "plus4", "off"]
        let meterNames = ["GR", "+8", "+4", "OFF"]
        return CompFaceLayout(
            plate: "vcomp_fet_plate", size: CGSize(width: 1896, height: 447),
            knobs: [
                knob("fet", "fet.input", "input", R(177, 115, 203, 203), R(168, 108, 227, 227), dial, pictured: 29),
                knob("fet", "fet.output", "output", R(539, 115, 203, 203), R(530, 108, 227, 227), dial, pictured: 29),
                {
                    var k = knob("fet", "fet.attack", "attack", R(895, 89, 87, 87), R(886, 82, 111, 111),
                                 [(0, -132), (1, -96), (3, -47.5), (5, 47.5), (7, 94)], pictured: 0)
                    k.detent = CompFet.attackDetent      // OFF clicks in at the end, then 1 … 7
                    return k
                }(),
                knob("fet", "fet.release", "release", R(895, 254, 87, 87), R(886, 247, 111, 111),
                     [(1, -96), (3, -47.5), (5, 47.5), (7, 94)], pictured: 0)],
            buttons: (0..<4).map { b in
                CompButtonSpec(id: "fet.ratio", rect: ratioRects[b], lit: "vcomp_fet_ratio_\(ratioArt[b])_on", dark: "vcomp_fet_ratio_\(ratioArt[b])_off",
                                  action: .ratioBit(b), label: "Ratio \(Int(CompFet.ratios[b]))")
            } + (0..<4).map { m in
                CompButtonSpec(id: "fet.meter", rect: meterRects[m], lit: "vcomp_fet_meter_\(meterArt[m])_on", dark: "vcomp_fet_meter_\(meterArt[m])_off",
                                  action: .select(m), label: "Meter \(meterNames[m])")
            },
            lamps: [],
            meters: [CompMeterSpec(slot: CompMeterSlot.needle, dial: "vcomp_fet_vu", rect: R(1257, 105, 370, 137),
                                      needle: .black, needleRect: R(1285, 127, 228, 228), arch: false)])
    }()

    static let vca: CompFaceLayout = {
        let meterButtons: [(String, CGRect, String)] = [("meter_input", R(420, 404, 111, 71), "Meter input"),
                                                         ("meter_output", R(528, 404, 113, 71), "Meter output"),
                                                         ("meter_gain_change", R(636, 404, 111, 71), "Meter gain change")]
        return CompFaceLayout(
            plate: "vcomp_vca_plate", size: CGSize(width: 1345, height: 589),
            knobs: [
                knob("vca", "vca.threshold", "threshold", R(185, 190, 115, 115), R(176, 183, 139, 139),
                     [(10, -116), (30, -75), (100, -26), (300, 27), (1000, 65), (3000, 113)], pictured: -32, log: true, pull: "vca.sc"),
                knob("vca", "vca.ratio", "compression", R(424, 175, 141, 141), R(415, 168, 165, 165),
                     [(0, -152), (1, -119), (2, -81), (3, -41), (4, 0), (5, 41), (6, 81), (7, 120), (8, 150)], pictured: -34),
                knob("vca", "vca.output", "output_gain", R(682, 192, 113, 113), R(673, 185, 137, 137),
                     [(-20, -132), (-10, -66), (0, 0), (10, 67), (20, 130)], pictured: 27)],
            buttons: [CompButtonSpec(id: "vca.power", rect: R(174, 407, 111, 71), lit: "vcomp_vca_power_on", dark: "vcomp_vca_power_off",
                                        action: .toggle, label: "Power")]
                + meterButtons.enumerated().map { i, b in
                    CompButtonSpec(id: "vca.meter", rect: b.1, lit: "vcomp_vca_\(b.0)_on", dark: "vcomp_vca_\(b.0)_off", action: .select(i), label: b.2)
                },
            lamps: [CompLampSpec(slot: CompMeterSlot.lampA, rect: R(183, 115, 41, 41), on: "vcomp_vca_below_on", off: "vcomp_vca_below_off",
                                    glow: ("vcomp_vca_below_glow", R(142, 74, 123, 123))),
                    CompLampSpec(slot: CompMeterSlot.lampB, rect: R(271, 115, 41, 41), on: "vcomp_vca_above_on", off: "vcomp_vca_above_off",
                                    glow: ("vcomp_vca_above_glow", R(230, 74, 123, 123)))],
            meters: [CompMeterSpec(slot: CompMeterSlot.needle, dial: "vcomp_vca_vu", rect: R(886, 130, 314, 144),
                                      needle: .black, needleRect: R(911, 162, 222, 222), arch: false)],
            sidechain: CompSidechainSpec(id: "vca.sc", rect: R(188, 312, 116, 32), nameRect: R(120, 344, 252, 22),
                                         ink: Color(red: 0.86, green: 0.84, blue: 0.80), lit: Color(red: 0.96, green: 0.30, blue: 0.22)))
    }()

    static let redComp = CompFaceLayout(
        plate: "vcomp_redcomp_plate", size: CGSize(width: 1633, height: 569),
        knobs: [
            knob("redcomp", "redcomp.ratio", "ratio", R(263, 97, 111, 111), R(254, 90, 135, 135),
                 [(0, -135), (1, -80), (2, -30), (3, 32), (4, 90), (5, 132)], pictured: 0, stepped: true, fixedCap: true),
            knob("redcomp", "redcomp.threshold", "threshold", R(504, 94, 111, 111), R(495, 87, 135, 135),
                 [(-24, -135), (-15, -69), (-6, -2), (3, 68), (12, 132)], pictured: 0, fixedCap: true),
            knob("redcomp", "redcomp.input", "input", R(79, 312, 111, 111), R(70, 305, 135, 135),
                 [(-18, -145), (-12, -96), (-6, -54), (0, 3), (6, 59), (12, 92), (18, 140)], pictured: 0, fixedCap: true),
            knob("redcomp", "redcomp.attack", "attack", R(296, 312, 111, 111), R(287, 305, 135, 135),
                 [(0, -145), (10, 140)], pictured: 0, fixedCap: true),
            knob("redcomp", "redcomp.release", "release", R(521, 312, 111, 111), R(512, 305, 135, 135),
                 [(0.1, -135), (1, -62), (2, 0), (3, 62), (4, 132)], pictured: 0, fixedCap: true),
            knob("redcomp", "redcomp.makeup", "makeup_gain", R(1421, 90, 113, 113), R(1412, 83, 137, 137),
                 [(0, -132), (5, -72), (10, 0), (15, 72), (20, 132)], pictured: 0, fixedCap: true),
            knob("redcomp", "redcomp.mix", "dry_wet", R(1421, 311, 113, 113), R(1412, 304, 137, 137),
                 [(0, -135), (100, 127)], pictured: 0, fixedCap: true)],
        buttons: [
            CompButtonSpec(id: "redcomp.auto", rect: R(416, 226, 49, 49), lit: "vcomp_redcomp_auto_release_on",
                              dark: "vcomp_redcomp_auto_release_off", action: .toggle,
                              glow: ("vcomp_redcomp_auto_release_glow", R(367, 177, 147, 147)), label: "Auto release"),
            CompButtonSpec(id: "redcomp.meter", rect: R(768, 357, 93, 49), lit: "vcomp_redcomp_input_output_alternate",
                              dark: "vcomp_redcomp_input_output_default", action: .select(1), label: "Meter input/output")],
        lamps: [],
        meters: [CompMeterSpec(slot: CompMeterSlot.needle, dial: "vcomp_redcomp_input_output_vu", rect: R(691, 77, 255, 147),
                                  needle: .red, needleRect: R(723, 124, 198, 198), arch: true),
                 CompMeterSpec(slot: CompMeterSlot.needle2, dial: "vcomp_redcomp_gain_reduction_vu", rect: R(1063, 160, 255, 145),
                                  needle: .black, needleRect: R(1180, 235, 140, 140), arch: true)],
        switches: [CompPrintedSwitch(id: "redcomp.comp", rect: R(150, 472, 300, 36), names: ["OFF", "ON"], ink: redInk, lit: redLit,
                                       title: "COMPRESSOR", fontSize: 15),
                   CompPrintedSwitch(id: "redcomp.limit", rect: R(1066, 468, 196, 36), names: ["OFF", "ON"], ink: redInk, lit: redLit,
                                       title: "LIMITER", fontSize: 15)],
        steppers: [CompPrintedStepper(id: "redcomp.limthresh", rect: R(1266, 468, 150, 36), title: "THRESH", ink: redInk, lit: redLit)],
        printedLamps: [CompPrintedLamp(slot: CompMeterSlot.lampB, rect: R(1420, 468, 100, 36), text: "LIMIT", ink: redInk,
                                       lit: Color(red: 1.0, green: 0.86, blue: 0.40))])
    private static let redInk = Color(red: 0.97, green: 0.90, blue: 0.82)
    private static let redLit = Color(red: 1.0, green: 0.97, blue: 0.90)

    static let busComp = CompFaceLayout(
        plate: "vcomp_buscomp_plate", size: CGSize(width: 636, height: 1425),
        knobs: [
            knob("buscomp", "buscomp.threshold", "threshold", R(138, 385, 107, 107), R(129, 378, 131, 131),
                 [(-15, -127.5), (0, 0), (15, 127.5)], pictured: -55),
            knob("buscomp", "buscomp.makeup", "makeup", R(394, 385, 107, 107), R(385, 378, 131, 131),
                 [(0, -132), (7.5, 0), (15, 130)], pictured: 0),
            knob("buscomp", "buscomp.attack", "attack", R(134, 577, 105, 105), R(125, 570, 129, 129),
                 [(0, -88), (1, -57), (2, -21), (3, 12), (4, 52), (5, 88)], pictured: -29, stepped: true),
            knob("buscomp", "buscomp.release", "release", R(395, 577, 105, 105), R(386, 570, 129, 129),
                 [(0, -88), (1, -56), (2, -19), (3, 20), (4, 67)], pictured: 72, stepped: true),
            knob("buscomp", "buscomp.ratio", "ratio", R(134, 776, 107, 107), R(125, 769, 131, 131),
                 [(0, -30), (1, 1), (2, 32)], pictured: -36, stepped: true),
            knob("buscomp", "buscomp.hpf", "sidechain_filter", R(114, 992, 107, 107), R(105, 985, 131, 131),
                 [(20, -130), (80, 0), (500, 128)], pictured: -142, log: true),
            knob("buscomp", "buscomp.mix", "mix", R(410, 992, 107, 107), R(401, 985, 131, 131),
                 [(0, -135), (50, 0), (100, 127)], pictured: 140),
            knob("buscomp", "buscomp.rate", "rate", R(120, 1197, 107, 107), R(111, 1190, 131, 131),
                 [(1, -135), (3, -92), (5, -47), (10, 2), (20, 50), (40, 92), (60, 132)], pictured: 48)],
        buttons: [
            CompButtonSpec(id: "buscomp.in", rect: R(377, 757, 147, 145), lit: "vcomp_buscomp_in_on", dark: "vcomp_buscomp_in_off",
                              action: .toggle, label: "In"),
            CompButtonSpec(id: "buscomp.fade", rect: R(377, 1181, 149, 149), lit: "vcomp_buscomp_auto_fade_on",
                              dark: "vcomp_buscomp_auto_fade_off", action: .toggle, label: "Auto fade")],
        lamps: [],
        meters: [CompMeterSpec(slot: CompMeterSlot.needle, dial: "vcomp_buscomp_gain_reduction", rect: R(142, 132, 355, 148),
                                  needle: .black, needleRect: R(140, 153, 252, 252), arch: false)])

    static let opto: CompFaceLayout = {
        let dial: [(Double, Double)] = [(0, -137.5), (10, -110), (20, -82), (30, -56), (40, -27.5), (50, -1), (60, 26), (70, 52.5),
                                        (80, 80), (90, 106), (100, 132.5)]
        return CompFaceLayout(
            plate: "vcomp_opto_plate", size: CGSize(width: 1631, height: 453),
            knobs: [
                // The pointer is the whole knob here (moulded bakelite, a slotted trim cap): they turn whole.
                knob("opto", "opto.emphasis", "emphasis", R(244, 287, 65, 65), R(235, 280, 89, 89), [(0, -135), (100, 135)], pictured: 0, still: false),
                knob("opto", "opto.gain", "gain", R(421, 197, 141, 141), R(412, 190, 165, 165), dial, pictured: 12.5, still: false),
                knob("opto", "opto.peak", "peak_reduction", R(1091, 197, 141, 141), R(1082, 190, 165, 165), dial, pictured: 20, still: false),
                knob("opto", "opto.meter", "meter_selector", R(1340, 102, 101, 109), R(1331, 95, 125, 133),
                     [(0, -48), (1, -6), (2, 38)], pictured: -9, stepped: true, still: false, pivot: CGPoint(x: 50, y: 58))],
            buttons: [
                CompButtonSpec(id: "opto.power", rect: R(137, 265, 65, 84), lit: "vcomp_opto_power_default",
                                  dark: "vcomp_opto_power_alternate", action: .toggle, label: "Power"),
                CompButtonSpec(id: "opto.in", rect: R(1370, 265, 65, 84), lit: "vcomp_opto_bypass_default",
                                  dark: "vcomp_opto_bypass_alternate", action: .toggle, label: "Bypass in or out")],
            lamps: [],
            meters: [CompMeterSpec(slot: CompMeterSlot.needle, dial: "vcomp_opto_gain_reduction", rect: R(676, 113, 301, 131),
                                      needle: .black, needleRect: R(699, 135, 216, 216), arch: false)],
            switches: [CompPrintedSwitch(id: "opto.mode", rect: R(145, 166, 236, 36), names: ["COMPRESS", "LIMIT"],
                                            ink: Color(red: 0.17, green: 0.16, blue: 0.15), lit: Color(red: 0.66, green: 0.10, blue: 0.09))])
    }()

    @MainActor static func face(_ i: KitInstance, _ layout: CompFaceLayout) -> AnyView {
        AnyView(CompFaceRoot(instance: i, layout: layout))
    }
}

// MARK: The face

/// The plate and its moving parts at the plate's own pixel size, scaled to fit the window.
private struct CompFaceRoot: View {
    @StateObject private var face: FaceState
    let layout: CompFaceLayout

    init(instance: KitInstance, layout: CompFaceLayout) {
        _face = StateObject(wrappedValue: FaceState(instance))
        self.layout = layout
    }

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width / layout.size.width, g.size.height / layout.size.height)
            ZStack(alignment: .topLeading) {
                Group {
                    if layout.plate == "vcomp_fet_plate" {
                        FetAttenuationPlate()
                    } else if layout.plate == "vcomp_redcomp_plate" {
                        RedMeterSourcePlate()
                    } else {
                        CompImage(name: layout.plate)
                    }
                }
                .frame(width: layout.size.width, height: layout.size.height)
                .overlay { VintageMetalSurface() }
                .allowsHitTesting(false)
                if layout.plate == "vcomp_opto_plate" {
                    Text("+10").font(.system(size: 18, weight: .bold)).foregroundStyle(Color(white: 0.12)).position(x: 1310, y: 99)
                    Text("+4").font(.system(size: 18, weight: .bold)).foregroundStyle(Color(white: 0.12)).position(x: 1475, y: 119)
                    Circle().fill(Color(white: 0.12)).frame(width: 7, height: 7).position(x: 1335, y: 105)
                }
                ForEach(layout.meters.indices, id: \.self) { m in
                    CompNeedleView(instance: face.instance, spec: layout.meters[m])
                }
                ForEach(layout.lamps.indices, id: \.self) { l in
                    CompLampView(instance: face.instance, spec: layout.lamps[l])
                }
                ForEach(layout.buttons.indices, id: \.self) { b in
                    CompButtonView(spec: layout.buttons[b], all: layout.buttons)
                }
                ForEach(layout.switches.indices, id: \.self) { w in
                    CompSwitchView(spec: layout.switches[w])
                }
                ForEach(layout.steppers.indices, id: \.self) { w in
                    CompStepperView(spec: layout.steppers[w])
                }
                ForEach(layout.printedLamps.indices, id: \.self) { w in
                    CompPrintedLampView(instance: face.instance, spec: layout.printedLamps[w])
                }
                if let sc = layout.sidechain {
                    CompSidechainView(spec: sc)
                }
                ForEach(layout.knobs.indices, id: \.self) { k in
                    CompKnobView(spec: layout.knobs[k], scale: s)
                }
            }
            .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
            .scaleEffect(s, anchor: .topLeading)
            .frame(width: layout.size.width * s, height: layout.size.height * s, alignment: .topLeading)
            .frame(width: g.size.width, height: g.size.height)
        }
        .background(Color.black)
        .environmentObject(face)
        .onReceive(FaceRefresh.automation.frames) { face.pollAutomation() }
        .onDisappear { face.end() }
    }
}

/// A face image, decoded once (ApprovedFaces' cache).
private struct CompImage: View {
    let name: String
    var body: some View {
        if let ui = ApprovedFaces.image(name) {
            Image(uiImage: ui).resizable().interpolation(.high)
        } else {
            Color.clear
        }
    }
}

/// Replace only the obsolete RED COMP meter legends. Cache the original
/// brushed red metal with the corrected lettering, leaving the toggle art intact.
private struct RedMeterSourcePlate: View {
    @MainActor private static let corrected: UIImage? = {
        guard let original = ApprovedFaces.image("vcomp_redcomp_plate"),
              let cg = original.cgImage else { return nil }
        let size = CGSize(width: 1633, height: 569)
        let sx = CGFloat(cg.width) / size.width, sy = CGFloat(cg.height) / size.height
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let source = CGRect(x: 704 * sx, y: 401 * sy, width: 70 * sx, height: 32 * sy).integral
        guard let crop = cg.cropping(to: source) else { return nil }
        let texture = UIImage(cgImage: crop)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            original.draw(in: CGRect(origin: .zero, size: size))
            let labels: [(CGRect, String)] = [
                (CGRect(x: 700, y: 362, width: 70, height: 32), "INPUT"),
                (CGRect(x: 858, y: 362, width: 78, height: 32), "OUTPUT")
            ]
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 17, weight: .medium),
                .foregroundColor: UIColor(red: 0.97, green: 0.90, blue: 0.82, alpha: 1)
            ]
            for (rect, label) in labels {
                texture.draw(in: rect)
                let str = label as NSString
                let bounds = str.size(withAttributes: attrs)
                str.draw(at: CGPoint(x: rect.midX - bounds.width / 2, y: rect.midY - bounds.height / 2),
                         withAttributes: attrs)
            }
        }
    }()
    var body: some View {
        if let image = Self.corrected {
            Image(uiImage: image).resizable().interpolation(.high)
        } else {
            CompImage(name: "vcomp_redcomp_plate")
        }
    }
}

/// Reprint the two FET attenuator legends on the existing brushed-metal plate.
/// Bake the correction once, not on every knob move or meter refresh. All other
/// artwork, including branding, remains the original image.
private struct FetAttenuationPlate: View {
    @MainActor private static let corrected: UIImage? = {
        guard let original = ApprovedFaces.image("vcomp_fet_plate"),
              let cg = original.cgImage else { return nil }
        let size = CGSize(width: 1896, height: 447)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        // A blank strip of the original black brushed metal, outside the
        // screws, legends and moving parts. Crop in the asset's pixel space.
        let sx = CGFloat(cg.width) / size.width
        let sy = CGFloat(cg.height) / size.height
        let stripRect = CGRect(x: 78 * sx, y: 48 * sy, width: 45 * sx, height: 342 * sy).integral
        guard let strip = cg.cropping(to: stripRect) else { return nil }
        let texture = UIImage(cgImage: strip)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let g = context.cgContext
            original.draw(in: CGRect(origin: .zero, size: size))
            let ink = UIColor(red: 0.89, green: 0.87, blue: 0.81, alpha: 1)
            func legend(_ label: String, at point: CGPoint, size: CGFloat) {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: size, weight: .medium),
                    .foregroundColor: ink
                ]
                let string = label as NSString
                let bounds = string.size(withAttributes: attrs)
                string.draw(at: CGPoint(x: point.x - bounds.width / 2, y: point.y - bounds.height / 2),
                            withAttributes: attrs)
            }
            for (x, title) in [(CGFloat(278.5), "INPUT"), (CGFloat(640.5), "OUTPUT")] {
                let center = CGPoint(x: x, y: 216.5)
                // Cover the obsolete ascending labels, ticks and static knob
                // shadow. The real knob and its shadow are independent layers.
                let patch = CGRect(x: x - 156, y: 48, width: 312, height: 342)
                // Feather the replacement into the surrounding original metal.
                // This is baked into the cached plate, never drawn per frame.
                let patchFormat = UIGraphicsImageRendererFormat()
                patchFormat.scale = 1
                patchFormat.opaque = false
                let blended = UIGraphicsImageRenderer(size: patch.size, format: patchFormat).image { ctx in
                    let bounds = CGRect(origin: .zero, size: patch.size)
                    texture.draw(in: bounds)
                    let c = ctx.cgContext
                    let feather: CGFloat = 16
                    let colors = [UIColor.clear.cgColor, UIColor.black.cgColor] as CFArray
                    if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                        func fade(_ rect: CGRect, _ start: CGPoint, _ end: CGPoint) {
                            c.saveGState()
                            c.clip(to: rect)
                            c.setBlendMode(.destinationIn)
                            c.drawLinearGradient(gradient, start: start, end: end, options: [])
                            c.restoreGState()
                        }
                        let w = bounds.width, h = bounds.height
                        fade(CGRect(x: 0, y: 0, width: feather, height: h),
                             .zero, CGPoint(x: feather, y: 0))
                        fade(CGRect(x: w - feather, y: 0, width: feather, height: h),
                             CGPoint(x: w, y: 0), CGPoint(x: w - feather, y: 0))
                        fade(CGRect(x: 0, y: 0, width: w, height: feather),
                             .zero, CGPoint(x: 0, y: feather))
                        fade(CGRect(x: 0, y: h - feather, width: w, height: feather),
                             CGPoint(x: 0, y: h), CGPoint(x: 0, y: h - feather))
                    }
                }
                blended.draw(in: patch)
                // Match the replacement metal to the surrounding plate before printing legends.
                for degrees in stride(from: -160, through: 160, by: 20) {
                    let a = CGFloat(degrees) * .pi / 180
                    let point = CGPoint(x: x + 115 * sin(a), y: center.y - 115 * cos(a))
                    g.setFillColor(ink.cgColor)
                    g.fillEllipse(in: CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5))
                }
                for (_, angle, label) in CompFaces.fetAttenuationMarks {
                    let a = CGFloat(angle) * .pi / 180
                    legend(label, at: CGPoint(x: x + 137 * sin(a), y: center.y - 137 * cos(a)), size: 21)
                }
                legend(title, at: CGPoint(x: x, y: 378), size: 22)
            }
        }
    }()
    var body: some View {
        if let image = Self.corrected {
            Image(uiImage: image).resizable().interpolation(.high).brightness(-0.10)
        } else {
            CompImage(name: "vcomp_fet_plate").brightness(-0.10)
        }
    }
}

/// A knob: its shadow stays put, the sprite (or RED COMP's pointer dot) turns to the angle of
/// the value on the printed scale. Turns with KnobTurn like every knob (up / down, Shift = fine,
/// double-tap = default); a stepped knob clicks from mark to mark. The value shows above it
/// while it turns.
private struct CompKnobView: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.sessionHandle) private var handle
    let spec: CompKnobSpec
    let scale: CGFloat
    @State private var turning = false
    @State private var hovering = false

    var body: some View {
        let p = face.spec(spec.id)
        let value = face.value(spec.id)
        let angle = spec.scale.angle(value)
        let pulled = spec.pull.map { face.on($0) } ?? false
        let (a0, a1) = spec.scale.sweep
        let travel = (angle - a0) / max(a1 - a0, 1e-9)
        let r = spec.rect
        let modulation = handle.session?.faceModulation(instance: face.instance.slotInstanceID, parameter: p.id)
        ZStack {
            if let s = spec.shadow, spec.id != "fet.input", spec.id != "fet.output" {
                CompImage(name: "\(spec.sprite.replacingOccurrences(of: "_cap", with: ""))_shadow")
                    .frame(width: s.width, height: s.height)
                    .position(x: s.midX - r.minX, y: s.midY - r.minY)
                    .allowsHitTesting(false)
            }
            if spec.fixedCap {
                CompImage(name: spec.sprite).frame(width: r.width, height: r.height)
                CompImage(name: spec.sprite.replacingOccurrences(of: "_cap", with: "_dot"))
                    .frame(width: r.width, height: r.height)
                    .rotationEffect(.degrees(angle - spec.pictured))
            } else if spec.still {
                CompImage(name: spec.sprite + "_body").frame(width: r.width, height: r.height)
                CompImage(name: spec.sprite + "_pointer").frame(width: r.width, height: r.height)
                    .rotationEffect(.degrees(angle - spec.pictured))
            } else {
                CompImage(name: spec.sprite).frame(width: r.width, height: r.height)
                    .rotationEffect(.degrees(angle - spec.pictured), anchor: pivotAnchor)
            }
        }
        .frame(width: r.width, height: r.height)
        .scaleEffect(pulled ? 1.05 : 1)
        .shadow(color: .black.opacity(pulled ? 0.55 : 0), radius: pulled ? 10 : 0, y: pulled ? 6 : 0)
        .animation(.spring(response: 0.22, dampingFraction: 0.68), value: pulled)
        .animation(spec.stepped ? .spring(response: 0.16, dampingFraction: 0.72) : nil, value: angle)
        .contentShape(Circle())
        // Modulated: the ring round the cap (only while it is), the Modulate menu and drops.
        .overlay { if let m = modulation { ModulationRing(session: m.session, channel: m.channel, target: m.target, diameter: min(r.width, r.height), tint: ColorPalette.face.accent) } }
        .modifier(KnobModulation(modulation: modulation))
        // Console E's weight: a whole sweep takes 450 pt of drag on the screen, whatever size
        // the window is (the travel is counted in screen points, not plate pixels).
        .knobTurn(value: travel, travel: KnobTurn.heavyTravel, screenTravel: true,
                  onBegin: { turning = true; face.begin() },
                  onChange: { t in face.set(spec.id, target(t)) },
                  onEnd: { turning = false; face.end() },
                  onDoubleTap: { face.begin(); face.set(spec.id, p.defaultValue); face.end() })
        .knobHover($hovering)
        .overlay(alignment: .top) {
            if turning || hovering {
                Text(readout(p, value))
                    .font(.system(size: 13 / max(scale, 0.2) * 0.55, weight: .bold)).monospacedDigit()
                    .foregroundStyle(Color(white: 0.95))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.78)))
                    .fixedSize()
                    .offset(y: -r.height * 0.32 - 14 / max(scale, 0.2) * 0.55)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .position(x: r.midX, y: r.midY)
        .accessibilityElement()
        .accessibilityLabel(p.label)
        .accessibilityValue(readout(p, value))
        .accessibilityAdjustableAction { direction in
            let step = spec.stepped ? 1.0 / Double(max(spec.scale.marks.count - 1, 1)) : 0.02
            face.begin()
            face.set(spec.id, target(min(max(travel + (direction == .increment ? step : -step), 0), 1)))
            face.end()
        }
    }

    /// The art's own turning point as a unit point of its frame (the manifest's pivot).
    private var pivotAnchor: UnitPoint {
        guard let p = spec.pivot else { return .center }
        return UnitPoint(x: p.x / spec.rect.width, y: p.y / spec.rect.height)
    }

    /// The value for a travel 0 … 1 along the printed sweep (stepped knobs snap to a mark).
    private func target(_ t: Double) -> Double {
        let (a0, a1) = spec.scale.sweep
        let v = spec.scale.value(a0 + (a1 - a0) * min(max(t, 0), 1))
        if let detent = spec.detent { return detent(v) }
        return spec.stepped ? v.rounded() : v
    }

    private func readout(_ p: ParameterSpec, _ v: Double) -> String {
        ParameterDisplay.text(p, v, context: nil) ?? p.formatted(v, context: nil)
    }
}

/// A push button / switch: lit or dark art, pressed in while held. FET's ratio buttons latch
/// together when pressed together (or with Shift held), as on the hardware: all four in is the
/// all-buttons mode.
private struct CompButtonView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var face: FaceState
    let spec: CompButtonSpec
    let all: [CompButtonSpec]
    @State private var pressed = false
    /// A two-finger trackpad / mouse scroll passing over never presses the key.
    @State private var pressGate = PressGate()
    /// FET ratio buttons held down right now (a press while another is held adds to the set).
    @MainActor static var heldRatioBits = Set<Int>()

    private var isLit: Bool {
        switch spec.action {
        case .select(let i): return face.index(spec.id) == i
        case .toggle: return face.on(spec.id)
        case .ratioBit(let b): return (face.index(spec.id) + 1) & (1 << b) != 0
        }
    }

    var body: some View {
        let lit = isLit
        let r = spec.rect
        ZStack {
            if let glow = spec.glow, lit {
                let g = glow.1
                CompImage(name: glow.0)
                    .frame(width: g.width, height: g.height)
                    .position(x: g.midX - r.minX, y: g.midY - r.minY)
                    .blendMode(.screen)
                    .allowsHitTesting(false)
            }
            CompImage(name: lit ? (spec.id == "fet.ratio" ? "vcomp_fet_ratio_4_on" : spec.id == "fet.meter" ? "vcomp_fet_meter_gr_on" : spec.lit) : spec.dark)
                .frame(width: r.width, height: r.height)
                .scaleEffect(pressed ? 0.965 : 1)
                .brightness(pressed ? -0.06 : 0)
        }
        .frame(width: r.width, height: r.height)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: lit)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.11), value: pressed)
        .contentShape(Rectangle())
        // A two-finger trackpad scroll passing over never presses the key (PressGate, UI/ToolCursor.swift).
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in if !pressed, pressGate.admit(g.startLocation) { pressed = true; press() } }
            .onEnded { g in
                if pressGate.end(g.startLocation), pressed { release() }
                pressed = false
            })
        .position(x: r.midX, y: r.midY)
        .accessibilityElement()
        .accessibilityLabel(spec.label)
        .accessibilityAddTraits(lit ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { press(); release() }
    }

    private func press() {
        switch spec.action {
        case .select(let i):
            if all.filter({ $0.id == spec.id }).count == 1 {
                // A single key for a two-way choice (RED COMP's INPUT / OUTPUT): it flips.
                face.tap(spec.id, face.index(spec.id) == i ? Double(1 - i) : Double(i))
            } else {
                face.tap(spec.id, Double(i))
            }
        case .toggle:
            face.tap(spec.id, face.on(spec.id) ? 0 : 1)
        case .ratioBit(let b):
            let mask = face.index(spec.id) + 1
            // Pressed with another held: joins the set. Shift: toggles this one in or out.
            // Alone: this ratio only.
            var next: Int
            if !Self.heldRatioBits.isEmpty { next = mask | (1 << b) }
            else if Self.shiftHeld { next = mask ^ (1 << b) }
            else { next = 1 << b }
            if next == 0 { next = 1 << b }
            Self.heldRatioBits.insert(b)
            face.tap(spec.id, Double(next - 1))
        }
    }

    private func release() {
        if case .ratioBit(let b) = spec.action { Self.heldRatioBits.remove(b) }
    }

    /// Shift on a hardware keyboard adds / removes a ratio button instead of choosing it alone.
    private static var shiftHeld: Bool {
        guard let k = GCKeyboard.coalesced?.keyboardInput else { return false }
        return (k.button(forKeyCode: .leftShift)?.isPressed ?? false) || (k.button(forKeyCode: .rightShift)?.isPressed ?? false)
    }
}

/// A printed two-way switch: tap flips it; the chosen word is lit.
private struct CompSwitchView: View {
    @EnvironmentObject private var face: FaceState
    let spec: CompPrintedSwitch

    var body: some View {
        let chosen = face.index(spec.id)
        let r = spec.rect
        HStack(spacing: spec.fontSize * 0.5) {
            if let t = spec.title { Text(t).foregroundStyle(spec.ink.opacity(0.85)).padding(.trailing, spec.fontSize * 0.2) }
            ForEach(spec.names.indices, id: \.self) { i in
                if i > 0 { Text("·").foregroundStyle(spec.ink.opacity(0.5)) }
                Text(spec.names[i]).foregroundStyle(i == chosen ? spec.lit : spec.ink.opacity(0.42))
            }
        }
        .font(.system(size: spec.fontSize, weight: .bold)).tracking(spec.fontSize * 0.11)
        .frame(width: r.width, height: r.height)
        .animation(.easeOut(duration: 0.12), value: chosen)
        .contentShape(Rectangle())
        .onTapGesture { face.tap(spec.id, Double((chosen + 1) % spec.names.count)) }
        .position(x: r.midX, y: r.midY)
        .accessibilityElement()
        .accessibilityLabel(face.spec(spec.id).label)
        .accessibilityValue(spec.names[min(max(chosen, 0), spec.names.count - 1)])
        .accessibilityAddTraits(.isButton)
    }
}

/// A printed stepped control: drag up / down through its steps, double-tap for the default.
private struct CompStepperView: View {
    @EnvironmentObject private var face: FaceState
    let spec: CompPrintedStepper

    var body: some View {
        let p = face.spec(spec.id)
        let names = p.stepNames
        let last = max(names.count - 1, 1)
        let i = min(max(face.index(spec.id), 0), names.count - 1)
        let r = spec.rect
        HStack(spacing: 8) {
            Text(spec.title).foregroundStyle(spec.ink.opacity(0.85))
            Text(names.isEmpty ? "" : names[i]).foregroundStyle(spec.lit).monospacedDigit()
        }
        .font(.system(size: 15, weight: .bold)).tracking(1.6)
        .frame(width: r.width, height: r.height)
        .contentShape(Rectangle())
        .knobTurn(value: Double(i) / Double(last),
                  onBegin: { face.begin() },
                  onChange: { t in face.set(spec.id, (min(max(t, 0), 1) * Double(last)).rounded()) },
                  onEnd: { face.end() },
                  onDoubleTap: { face.begin(); face.set(spec.id, p.defaultValue); face.end() })
        .position(x: r.midX, y: r.midY)
        .accessibilityElement()
        .accessibilityLabel(p.label)
        .accessibilityValue(names.isEmpty ? "" : names[i])
        .accessibilityAdjustableAction { d in
            face.begin(); face.set(spec.id, Double(min(max(i + (d == .increment ? 1 : -1), 0), last))); face.end()
        }
    }
}

/// A printed lamp: dot and word, lit by the DSP.
private struct CompPrintedLampView: View {
    @StateObject private var row: FaceMeterRow
    let spec: CompPrintedLamp

    init(instance: KitInstance, spec: CompPrintedLamp) {
        self.spec = spec
        _row = StateObject(wrappedValue: FaceMeterRow(instance, spec.slot..<(spec.slot + 1), step: 1))
    }

    var body: some View {
        let on = (row.values.first ?? 0) >= 0.5
        let r = spec.rect
        HStack(spacing: 7) {
            Circle().fill(on ? spec.lit : Color.black.opacity(0.45))
                .frame(width: 11, height: 11)
                .shadow(color: spec.lit.opacity(on ? 0.9 : 0), radius: on ? 6 : 0)
            Text(spec.text).foregroundStyle(spec.ink.opacity(on ? 1 : 0.6))
        }
        .font(.system(size: 15, weight: .bold)).tracking(1.6)
        .frame(width: r.width, height: r.height)
        .animation(.easeOut(duration: 0.08), value: on)
        .position(x: r.midX, y: r.midY)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(spec.text)
        .accessibilityValue(on ? "Lit" : "Off")
    }
}

/// VCA's PULL/SC: the words open the key menu. Pulled (EXT), they light and the key is printed
/// under them; the knob above stands proud (CompKnobView).
private struct CompSidechainView: View {
    @EnvironmentObject private var face: FaceState
    @EnvironmentObject private var session: Session
    let spec: CompSidechainSpec

    var body: some View {
        let pulled = face.on(spec.id)
        let slot = face.instance.slotInstanceID
        let source = slot.flatMap { session.sidechainSource(instance: $0) }
        let input = slot.flatMap { session.sidechainInput(instance: $0) }
        let keyName = input?.title ?? source.flatMap { id in session.project.allChannels.first { $0.id == id }?.name }
        let r = spec.rect, nr = spec.nameRect
        ZStack(alignment: .topLeading) {
            Menu {
                Button("Pushed in: the unit's own input") { face.tap(spec.id, 0) }
                if let slot {
                    Divider()
                    ForEach(InputChannels.allCases, id: \.self) { i in
                        Button("Pulled: " + i.title) { session.setSidechainInput(instance: slot, i); face.tap(spec.id, 1) }
                    }
                    let choices = session.sidechainChoices(instance: slot)
                    if !choices.isEmpty { Divider() }
                    ForEach(choices, id: \.id) { c in
                        Button("Pulled: " + c.name) { session.setSidechainSource(instance: slot, c.id); face.tap(spec.id, 1) }
                    }
                }
            } label: {
                Text("PULL/SC")
                    .font(.system(size: 17, weight: .medium)).tracking(1.2)
                    .foregroundStyle(pulled ? spec.lit : Color.clear)
                    .shadow(color: spec.lit.opacity(pulled ? 0.7 : 0), radius: 5)
                    .frame(width: r.width, height: r.height)
                    .contentShape(Rectangle())
            }
            .position(x: r.midX, y: r.midY)
            .accessibilityLabel("Side chain")
            .accessibilityValue(pulled ? "Pulled, key " + (keyName ?? "none") : "Pushed in")
            if pulled {
                Text(keyName.map { "KEY: " + $0.uppercased() } ?? "KEY: NONE PATCHED")
                    .font(.system(size: 12, weight: .semibold)).tracking(1)
                    .foregroundStyle(spec.ink.opacity(0.8))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: nr.width, height: nr.height)
                    .position(x: nr.midX, y: nr.midY)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.12), value: pulled)
    }
}

/// A lamp the audio lights (VCA's BELOW / ABOVE).
private struct CompLampView: View {
    @StateObject private var row: FaceMeterRow
    let spec: CompLampSpec

    init(instance: KitInstance, spec: CompLampSpec) {
        self.spec = spec
        _row = StateObject(wrappedValue: FaceMeterRow(instance, spec.slot..<(spec.slot + 1), step: 1))
    }

    var body: some View {
        let on = (row.values.first ?? 0) >= 0.5
        let r = spec.rect
        ZStack(alignment: .topLeading) {
            if let glow = spec.glow {
                let g = glow.1
                CompImage(name: glow.0)
                    .frame(width: g.width, height: g.height)
                    .position(x: g.midX, y: g.midY)
                    .blendMode(.screen)
                    .opacity(on ? 1 : 0)
            }
            CompImage(name: on ? spec.on : spec.off)
                .frame(width: r.width, height: r.height)
                .position(x: r.midX, y: r.midY)
        }
        .animation(.easeOut(duration: 0.08), value: on)
        .allowsHitTesting(false)
    }
}

/// A meter: the lit dial (dim when the unit is dark), the needle at the angle the DSP's meter
/// movement reports, the glass over both. Redraws only itself, 60 times a second at most.
private struct CompNeedleView: View {
    @StateObject private var row: FaceMeterRow
    let spec: CompMeterSpec

    init(instance: KitInstance, spec: CompMeterSpec) {
        self.spec = spec
        _row = StateObject(wrappedValue: FaceMeterRow(instance, 0..<(CompMeterSlot.power + 1), step: 0.05))
    }

    var body: some View {
        let v = row.values
        let angle = Double(v.indices.contains(spec.slot) ? v[spec.slot] : 0)
        let lit = (v.indices.contains(CompMeterSlot.power) ? v[CompMeterSlot.power] : 1) >= 0.5
        let r = spec.rect, n = spec.needleRect
        ZStack(alignment: .topLeading) {
            if spec.dial == "vcomp_opto_gain_reduction" {
                OptoVUDial(lit: lit)
                    .frame(width: r.width, height: r.height)
                OptoWideNeedle(angle: angle)
                    .fill(spec.needle.gradient)
                    .frame(width: r.width, height: r.height)
            } else {
                CompImage(name: spec.dial + (lit ? "_dial" : "_dim"))
                    .frame(width: r.width, height: r.height)
                CompNeedleShape()
                    .fill(spec.needle.gradient)
                    .frame(width: n.width, height: n.height)
                    .rotationEffect(.degrees(angle))
                    .position(x: n.midX - r.minX, y: n.midY - r.minY)
            }
            CompImage(name: spec.dial + "_glass")
                .frame(width: r.width, height: r.height)
        }
        .frame(width: r.width, height: r.height, alignment: .topLeading)
        .overlay { VintageLens() }
        .clipShape(CompWindowShape(arch: spec.arch))
        .clipped()
        .position(x: r.midX, y: r.midY)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The wide glass uses an elliptical projection of the original calibrated DSP angles.
/// Both the static scale and the moving needle must use exactly the same transform.
private struct OptoMeterGeometry {
    let size: CGSize
    var pivot: CGPoint { CGPoint(x: size.width / 2, y: size.height * 127 / 131) }
    var xScale: CGFloat { size.width / 301 * 1.48 }
    var yScale: CGFloat { size.height / 131 * 0.88 }
    static let arcRadius: CGFloat = 91
    static let tipRadius: CGFloat = 101

    func point(_ angle: Double, _ radius: CGFloat, offset: CGFloat = 0) -> CGPoint {
        let a = angle * .pi / 180
        let si = CGFloat(sin(a)), co = CGFloat(cos(a))
        return CGPoint(x: pivot.x + (radius * si + offset * co) * xScale,
                       y: pivot.y + (-radius * co + offset * si) * yScale)
    }
}

private struct OptoWideNeedle: Shape {
    let angle: Double
    func path(in rect: CGRect) -> Path {
        let g = OptoMeterGeometry(size: rect.size)
        var path = Path()
        path.move(to: g.point(angle, OptoMeterGeometry.tipRadius, offset: -0.65))
        path.addLine(to: g.point(angle, OptoMeterGeometry.tipRadius, offset: 0.65))
        path.addLine(to: g.point(angle, -1.5, offset: 2.4))
        path.addLine(to: g.point(angle, -1.5, offset: -2.4))
        path.closeSubpath()
        return path
    }
}

/// Original Danger Audio VU dial, shared by all three OPTO meter modes.
private struct OptoVUDial: View {
    let lit: Bool
    var body: some View {
        Canvas { ctx, size in
            let bg = Path(CGRect(origin: .zero, size: size))
            ctx.fill(bg, with: .linearGradient(Gradient(colors: lit
                ? [Color(red: 0.68, green: 0.40, blue: 0.16), Color(red: 0.99, green: 0.83, blue: 0.52), Color(red: 0.86, green: 0.59, blue: 0.28)]
                : [Color(white: 0.23), Color(white: 0.43), Color(white: 0.28)]),
                startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
            let ink = lit ? Color(red: 0.11, green: 0.08, blue: 0.05) : Color(white: 0.85)
            let red = lit ? Color(red: 0.52, green: 0.07, blue: 0.06) : Color(red: 0.95, green: 0.52, blue: 0.46)
            let geometry = OptoMeterGeometry(size: size)
            let arcRadius = OptoMeterGeometry.arcRadius
            func point(_ angle: Float, _ radius: CGFloat) -> CGPoint {
                geometry.point(Double(angle), radius)
            }
            // Preserve every calibrated tick, but print only major numerals so the
            // double-size type remains readable in the original meter aperture.
            let major: Set<Int> = [-20, -10, -5, 0, 3]
            for (db, angle) in CompDials.optoMarks {
                let value = Int(db), color = db > 0 ? red : ink
                let labelled = major.contains(value)
                var tick = Path()
                tick.move(to: point(angle, arcRadius))
                tick.addLine(to: point(angle, labelled ? OptoMeterGeometry.tipRadius : 97))
                ctx.stroke(tick, with: .color(color), lineWidth: labelled ? 3.2 : 2.0)
                if labelled {
                    let number = db > 0 ? "+\(value)" : value < 0 ? "−\(-value)" : "0"
                    let radius: CGFloat = value == -20 || value == 3 ? 105 : 116
                    var labelPoint = point(angle, radius)
                    // End numerals remain inside the glass even at the extreme angles.
                    labelPoint.x = min(size.width - 25, max(25, labelPoint.x))
                    if value == -20 || value == 3 { labelPoint.y += 11 }
                    ctx.draw(Text(number).font(.system(size: 24, weight: .bold).width(.condensed))
                        .foregroundColor(color), at: labelPoint)
                }
            }
            for (lo, hi, color) in [(Float(-52), Float(31), ink), (Float(31), Float(61), red)] {
                var arc = Path(); arc.move(to: point(lo, arcRadius))
                for i in 1...48 { arc.addLine(to: point(lo + (hi - lo) * Float(i) / 48, arcRadius)) }
                ctx.stroke(arc, with: .color(color), lineWidth: 3.5)
            }
            // The inner percentage scale uses the same coil-voltage calibration.
            for percent in [20, 40, 60, 80, 100] {
                let a = CompDials.optoOutput.angle(for: Float(percent) / 100)
                var tick = Path()
                tick.move(to: point(a, 76)); tick.addLine(to: point(a, 81))
                ctx.stroke(tick, with: .color(ink), lineWidth: 1.4)
                if percent == 20 || percent == 60 || percent == 100 {
                    ctx.draw(Text("\(percent)").font(.system(size: 18, weight: .semibold).width(.condensed))
                        .foregroundColor(ink), at: point(a, 63))
                }
            }
            ctx.draw(Text("VU").font(.system(size: 20, weight: .bold)).foregroundColor(ink),
                     at: CGPoint(x: size.width - 30, y: 18))
            ctx.draw(Text("DANGER AUDIO").font(.system(size: 26, weight: .heavy).width(.condensed)).foregroundColor(ink),
                     at: CGPoint(x: size.width / 2, y: size.height - 16))
        }
    }
}

/// A meter's window: its rectangle, or the round meter's arch (the top half of an ellipse as wide
/// as the window and twice as tall; `.clipped()` after it trims the lower half).
private struct CompWindowShape: Shape {
    let arch: Bool
    func path(in rect: CGRect) -> Path {
        guard arch else { return Path(rect) }
        return Path(ellipseIn: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * 2))
    }
}

/// A needle's paint, sampled from the supplied needle art: the dark meters' blackened brass, RED
/// COMP's level needle red.
enum CompNeedleInk {
    case black, red

    /// Across the blade: a lit edge and a shaded edge, so it reads as a pressed strip, not a line.
    var gradient: LinearGradient {
        let c: [Color]
        switch self {
        case .black: c = [Color(red: 0.12, green: 0.09, blue: 0.07), Color(red: 0.25, green: 0.20, blue: 0.14), Color(red: 0.08, green: 0.06, blue: 0.05)]
        case .red: c = [Color(red: 0.42, green: 0.08, blue: 0.05), Color(red: 0.60, green: 0.20, blue: 0.13), Color(red: 0.36, green: 0.06, blue: 0.04)]
        }
        return LinearGradient(colors: c, startPoint: .leading, endPoint: .trailing)
    }
}

/// A meter needle drawn as a shape, not a picture: the supplied needle's own outline (a blade
/// tapering from 5 px at the pivot to a 1 px point, 6 px short of its square's top edge, pointing
/// straight up from the square's centre). Drawn at the screen's own resolution at every size and
/// angle, so it stays sharp; a 2 px picture turned and scaled goes soft.
struct CompNeedleShape: Shape {
    func path(in rect: CGRect) -> Path {
        // Plate pixels (the face is laid out in them): every needle in the art is the same blade.
        let cx = rect.midX + 0.5, tip = rect.minY + 6, base = rect.midY + 1.5
        let half0: CGFloat = 2.6, half1: CGFloat = 0.55
        var p = Path()
        p.move(to: CGPoint(x: cx - half1, y: tip))
        p.addLine(to: CGPoint(x: cx + half1, y: tip))
        p.addLine(to: CGPoint(x: cx + half0, y: base))
        p.addLine(to: CGPoint(x: cx - half0, y: base))
        p.closeSubpath()
        return p
    }
}
