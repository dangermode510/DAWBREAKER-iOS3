// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - CONSOLE E's face: the supplied faceplate, every part from its own full-size picture
//
// The plate (Resources/ConsoleEFace/cef_plate) carries the panels and their printing; every knob,
// key, lamp, LED, the meter switch and the fader cap is its own picture cut from the supplied
// sheets (UI/ConsoleEFaceArt.swift says where each sits), drawn straight from its own pixels at
// the window's size, so nothing is a scaled-up copy. Knob scales are written in live so each
// number is where that value really is. Lamps show the lit lens with a soft glow when on and the
// dark lens with no glow at all when off; with POWER out every lamp, LED and lit key is dark.
// The window has the plate's shape (KitDefinition.plate), so the plate's edge is the window's
// edge. Touch: the shared Vintage touch layer (one layer, every control in ConsoleEFaceArt.panel).
// DSP and parameters: Stock/ConsoleE/ConsoleEChannelDSP.swift (Library entry: ConsoleEChannelStock.swift).

extension FaceAccent {
    static let consoleEChannel = FaceAccent(light: Color(red: 0.42, green: 0.36, blue: 0.20), dark: Color(red: 0.86, green: 0.78, blue: 0.55))
}

extension InstrumentFaces {
    @MainActor static func consoleEChannel(_ i: KitInstance) -> AnyView {
        let art = VintageArt(plate: ConsoleEFaceArt.plate, size: ConsoleEFaceArt.size, parts: [:], meters: [:])
        return AnyView(VintageFaceRoot(instance: i, art: art, panel: ConsoleEFaceArt.panel, accent: .consoleEChannel) { s in
            ConsoleEChannelFace(instance: i, s: s)
        })
    }
}

private struct ConsoleEChannelFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    let s: CGFloat
    private typealias A = ConsoleEFaceArt

    var body: some View {
        let power = face.on("cee.power")
        ZStack(alignment: .topLeading) {
            ConsoleECompressorPlate(s: s)
            ForEach(A.knobs, id: \.id) { k in
                ConsoleEKnobView(part: k, s: s)
            }
            ConsoleEScales(s: s)
            ConsoleEKeys(power: power, s: s)
            ConsoleELamps(power: power, s: s)
            ConsoleEMeters(instance: instance, power: power, s: s)
            ConsoleEPicture(name: face.on("cee.meterin") ? A.meterSwitchDown : A.meterSwitchUp, rect: A.meterSwitch, s: s)
            ConsoleEPicture(name: A.faderImage,
                            rect: CGRect(x: A.faderX - A.faderCap.width / 2, y: A.faderY(face.value("cee.fader")) - A.faderCap.height / 2,
                                         width: A.faderCap.width, height: A.faderCap.height), s: s)
        }
    }
}

/// Cover the obsolete baked-in rotary caps and labels with a cached crop of the
/// original panel metal; the new release knob and switch are separate live parts.
private struct ConsoleECompressorPlate: View {
    @EnvironmentObject private var face: FaceState
    let s: CGFloat
    @MainActor private static let texture: UIImage? = {
        guard let plate = VintageImages.image(ConsoleEFaceArt.plate)?.cgImage,
              let crop = plate.cropping(to: CGRect(x: 145, y: 475, width: 43, height: 125)) else { return nil }
        return UIImage(cgImage: crop)
    }()
    var body: some View {
        ZStack(alignment: .topLeading) {
            patch(CGRect(x: 40, y: 483, width: 123, height: 241))
            patch(CGRect(x: 188, y: 611, width: 116, height: 113))
            let r = ConsoleEFaceArt.fastAttack
            let active = face.on("cee.fastattack") && face.on("cee.power")
            ZStack {
                RoundedRectangle(cornerRadius: 3 * s)
                    .fill(LinearGradient(colors: [Color(white: active ? 0.76 : 0.57), Color(white: 0.29)], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 3 * s).strokeBorder(Color.black.opacity(0.8), lineWidth: 1.5 * s)
                Text("F. ATK").font(.system(size: 15 * s, weight: .bold)).foregroundStyle(Color(white: 0.08))
            }
            .frame(width: r.width * s, height: r.height * s)
            .position(x: r.midX * s, y: r.midY * s)
            Circle().fill(active ? ConsoleELampColour.amber : Color(white: 0.14))
                .frame(width: 9 * s, height: 9 * s)
                .position(x: r.midX * s, y: (r.minY - 10) * s)
        }
    }
    private func patch(_ r: CGRect) -> some View {
        Group {
            if let texture = Self.texture {
                Image(uiImage: texture).resizable().interpolation(.high)
            } else {
                Color(white: 0.12)
            }
        }
        .frame(width: r.width * s, height: r.height * s)
        .position(x: r.midX * s, y: r.midY * s)
    }
}

/// One picture placed at a plate rectangle.
private struct ConsoleEPicture: View {
    let name: String
    let rect: CGRect
    let s: CGFloat
    var body: some View {
        VintagePicture(name: name)
            .frame(width: rect.width * s, height: rect.height * s)
            .position(x: rect.midX * s, y: rect.midY * s)
    }
}

/// A knob: its picture turned to the value's place on its ±135° sweep (on the parameter's taper).
private struct ConsoleEKnobView: View {
    @EnvironmentObject private var face: FaceState
    let part: ConsoleEKnobPart
    let s: CGFloat
    var body: some View {
        let t = face.position(part.param, of: face.value(part.param))
        let angle = ConsoleEFaceArt.travel.from + (ConsoleEFaceArt.travel.to - ConsoleEFaceArt.travel.from) * t
        VintagePicture(name: part.image)
            .frame(width: part.radius * 2 * s, height: part.radius * 2 * s)
            .rotationEffect(.degrees(angle))
            .position(x: part.center.x * s, y: part.center.y * s)
    }
}

/// The scales round the knobs, written at the face's size: a dot and a number at each value's
/// real place on the knob's sweep.
private struct ConsoleEScales: View {
    @EnvironmentObject private var face: FaceState
    let s: CGFloat

    /// The numbers each knob shows (value, text). The OUTPUT knob's scale is printed on the plate.
    static let marks: [String: [(Double, String)]] = [
        "cee.line": [(-20, "−20"), (-10, "−10"), (0, "0"), (10, "+10"), (20, "+20")],
        "cee.mic": [(20, "20"), (30, "30"), (40, "40"), (50, "50"), (60, "60"), (70, "70")],
        "cee.ratio": [(1, "1"), (1.5, "1.5"), (2, "2"), (4, "4"), (10, "10"), (20, "∞")],
        "cee.threshold": [(-20, "−20"), (-10, "−10"), (0, "0"), (10, "+10")],
        "cee.release": [(100, ".1"), (300, ".3"), (1000, "1"), (4000, "4")],
        "cee.gaterange": [(0, "0"), (10, "10"), (20, "20"), (30, "30"), (40, "40")],
        "cee.gatethresh": [(-30, "−30"), (-20, "−20"), (-10, "−10"), (0, "0"), (10, "+10")],
        "cee.gateattack": [(0.1, ".1"), (0.5, ".5"), (2, "2"), (20, "20")],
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
        "cee.lffreq": [(30, "30"), (50, "50"), (100, "100"), (200, "200"), (450, "450")]
    ]

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(ConsoleEFaceArt.knobs.filter { Self.marks[$0.param] != nil }, id: \.id) { k in
                scale(k)
            }
            // The HMF Q knob's unit and the meter switch's two positions.
            ink("Q", at: CGPoint(x: 401, y: 534), size: 14)
            ink("OUT", at: CGPoint(x: 652, y: 942), size: 15, colour: VintageInk.dark)
            ink("IN", at: CGPoint(x: 652, y: 1082), size: 15, colour: VintageInk.dark)
            ink("COMPRESS", at: CGPoint(x: 98, y: 477), size: 14)
            ink("RELEASE", at: CGPoint(x: 98, y: 683), size: 16)
            ink("s", at: CGPoint(x: 98, y: 702), size: 14)
        }
    }

    private func scale(_ k: ConsoleEKnobPart) -> some View {
        let marks = Self.marks[k.param] ?? []
        return ZStack(alignment: .topLeading) {
            ForEach(Array(marks.enumerated()), id: \.offset) { _, m in
                let t = face.position(k.param, of: m.0)
                let a = (ConsoleEFaceArt.travel.from + (ConsoleEFaceArt.travel.to - ConsoleEFaceArt.travel.from) * t) * .pi / 180
                let dot = k.radius + 4, text = k.radius + 14
                Circle().fill(VintageInk.cream)
                    .frame(width: 3.6 * s, height: 3.6 * s)
                    .position(x: (k.center.x + dot * CGFloat(sin(a))) * s, y: (k.center.y - dot * CGFloat(cos(a))) * s)
                Text(m.1)
                    .font(.system(size: 12 * s, weight: .bold))
                    .fontWidth(.condensed)
                    .foregroundStyle(VintageInk.cream)
                    .fixedSize()
                    .position(x: (k.center.x + text * CGFloat(sin(a))) * s, y: (k.center.y - text * CGFloat(cos(a))) * s)
            }
        }
    }

    private func ink(_ text: String, at p: CGPoint, size: CGFloat, colour: Color = VintageInk.cream) -> some View {
        Text(text)
            .font(.system(size: size * s, weight: .bold))
            .fontWidth(.condensed)
            .foregroundStyle(colour)
            .fixedSize()
            .position(x: p.x * s, y: p.y * s)
    }
}

/// The lamps' lit colours (for the glow round a lit lens).
private enum ConsoleELampColour {
    static let green = Color(red: 0.45, green: 1.0, blue: 0.35)
    static let amber = Color(red: 1.0, green: 0.78, blue: 0.25)
    static let red = Color(red: 1.0, green: 0.22, blue: 0.16)
    static func named(_ n: String) -> Color { n == "green" ? green : n == "red" ? red : amber }
}

/// One lamp or LED: the lit lens and a soft glow when on, the dark lens and nothing else when off.
private struct ConsoleELampView: View {
    let lamp: ConsoleELampPart
    let lit: Bool
    let s: CGFloat
    var led = false
    var body: some View {
        let kind = led ? "cef_led_" : "cef_lamp_"
        ZStack(alignment: .topLeading) {
            if lit {
                Circle()
                    .fill(RadialGradient(colors: [ConsoleELampColour.named(lamp.colour).opacity(0.55), .clear],
                                         center: .center, startRadius: 0, endRadius: lamp.diameter * 1.3 * s))
                    .frame(width: lamp.diameter * 2.6 * s, height: lamp.diameter * 2.6 * s)
                    .position(x: lamp.center.x * s, y: lamp.center.y * s)
                    .blendMode(.screen)
            }
            VintagePicture(name: kind + lamp.colour + (lit ? "_on" : "_off"))
                .frame(width: lamp.diameter * s, height: lamp.diameter * s)
                .position(x: lamp.center.x * s, y: lamp.center.y * s)
        }
    }
}

/// The keys whose cap shows their state (lit or not): their own pictures.
private struct ConsoleEKeys: View {
    @EnvironmentObject private var face: FaceState
    let power: Bool
    let s: CGFloat
    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(ConsoleEFaceArt.keys.keys.sorted(), id: \.self) { name in
                if let k = ConsoleEFaceArt.keys[name] {
                    // POWER lights by itself; every other lit key needs the power on.
                    let on = face.on(k.param) && (power || name == "power")
                    ConsoleEPicture(name: on ? k.on : k.off, rect: k.frame, s: s)
                }
            }
        }
    }
}

/// The section lamps: each follows its control, all dark with the power out.
private struct ConsoleELamps: View {
    @EnvironmentObject private var face: FaceState
    let power: Bool
    let s: CGFloat
    var body: some View {
        let flip = face.on("cee.flip"), gate = face.index("cee.gatemode") == 1
        let black = face.on("cee.black"), post = face.index("cee.posteq") == 1
        let states: [(String, Bool)] = [
            ("line", !flip), ("mic", flip), ("link", face.on("cee.link")), ("cmp", face.on("cee.cmpin")),
            ("exp", !gate), ("gate", gate), ("predyn", face.on("cee.predyn")), ("blk", black), ("brn", !black),
            ("eqin", face.on("cee.eqin")), ("dynsc", face.on("cee.dynsc")), ("preeq", !post), ("posteq", post)
        ]
        ZStack(alignment: .topLeading) {
            ForEach(states.indices, id: \.self) { i in
                if let lamp = ConsoleEFaceArt.lamps[states[i].0] { ConsoleELampView(lamp: lamp, lit: power && states[i].1, s: s) }
            }
        }
    }
}

/// Peak-hold memory for the meter (HOLD): the highest level and when it was reached.
private final class ConsoleEHold {
    var db = -200.0
    var time = 0.0
}

/// OVLD, OVERLOAD, the gate's GR column and the output meter, read from the DSP while they move.
private struct ConsoleEMeters: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    let power: Bool
    let s: CGFloat
    @State private var hold = ConsoleEHold()
    private typealias M = ConsoleEChannel.Meter
    /// HOLD keeps the peak lit this long.
    private static let holdSeconds = 2.0

    var body: some View {
        let meters = instance.mailbox.meters
        let input = face.on("cee.meterin"), holding = face.on("cee.hold")
        RestingTimeline(minimumInterval: 1.0 / 30.0, moving: {
            meters[M.input] > 0.0001 || meters[M.output] > 0.0001 || meters[M.reduction] > 0.05
                || meters[M.inputOverload] > 0 || meters[M.eqOverload] > 0 || hold.db > -200
        }) { date in
            let level = Double(M.shown({ meters[$0] }, inputSelected: input))
            let db = level > 0 ? 20 * log10(level) : -200
            let shown = held(db, holding: holding, now: date.timeIntervalSinceReferenceDate)
            let reduction = Double(meters[M.reduction])
            ZStack(alignment: .topLeading) {
                ForEach(Array(ConsoleEFaceArt.meterLEDs.enumerated()), id: \.offset) { i, m in
                    // CLIP (the top LED) lights over 0 dBFS; the others at their mark and above.
                    let lit = power && (i == 0 ? shown > 0 : shown >= m.db)
                    ConsoleELampView(lamp: m.lamp, lit: lit, s: s, led: true)
                }
                ForEach(Array(ConsoleEFaceArt.reductionLEDs.enumerated()), id: \.offset) { _, m in
                    ConsoleELampView(lamp: m.lamp, lit: power && reduction >= m.db, s: s, led: true)
                }
                if let ovld = ConsoleEFaceArt.lamps["ovld"] {
                    ConsoleELampView(lamp: ovld, lit: power && meters[M.inputOverload] > 0, s: s)
                }
                if let over = ConsoleEFaceArt.lamps["overload"] {
                    ConsoleELampView(lamp: over, lit: power && meters[M.eqOverload] > 0, s: s)
                }
            }
        }
    }

    /// The level shown: with HOLD the highest peak stays for `holdSeconds`, then follows again.
    private func held(_ db: Double, holding: Bool, now: Double) -> Double {
        guard holding else { hold.db = -200; return db }
        if db >= hold.db || now - hold.time > Self.holdSeconds { hold.db = db; hold.time = now }
        return max(db, hold.db)
    }
}
