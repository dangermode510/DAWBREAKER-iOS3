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
            ConsoleEReferencePlate(s: s)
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

/// Replace the old printed face in one cached layer. No baked-in controls or
/// old divider lines remain underneath the live controls.
private struct ConsoleEReferencePlate: View {
    @PaletteWatch() private var palette: ColorPalette
    let s: CGFloat
    @MainActor private static let texture: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let size = ConsoleEFaceArt.size
        let plate = VintageImages.image(ConsoleEFaceArt.plate)?.cgImage
        let crop = plate?.cropping(to: CGRect(x: 150, y: 480, width: 35, height: 115))
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let g = context.cgContext
            let panels = [CGRect(x: 8, y: 8, width: 299, height: 1406),
                          CGRect(x: 322, y: 8, width: 265, height: 1406)]
            for panel in panels {
                g.saveGState()
                g.clip(to: panel)
                UIColor(white: 0.13, alpha: 1).setFill()
                g.fill(panel)
                if let crop {
                    let tile = UIImage(cgImage: crop)
                    for y in stride(from: panel.minY, to: panel.maxY, by: 115) {
                        for x in stride(from: panel.minX, to: panel.maxX, by: 35) {
                            tile.draw(in: CGRect(x: x, y: y, width: 35, height: 115))
                        }
                    }
                }
                g.restoreGState()
            }
            // The meter corner of the silver panel: the plate's own plain metal, tiled, so the
            // meter, HOLD and the IN / OUT switch are laid out afresh with nothing printed under them.
            let patch = ConsoleEFaceArt.meterPanel
            let strips = ConsoleEFaceArt.silverTiles.compactMap { r in plate?.cropping(to: r).map { (UIImage(cgImage: $0), r.size) } }
            g.saveGState()
            g.clip(to: patch)
            for y in stride(from: patch.minY, to: patch.maxY, by: strips.first?.1.height ?? patch.height) {
                var x = patch.minX
                for (tile, size) in strips {
                    tile.draw(in: CGRect(x: x, y: y, width: size.width, height: size.height))
                    x += size.width
                }
            }
            g.restoreGState()
        }
    }()

    var body: some View {
        ZStack(alignment: .topLeading) {
            Group {
                if palette.crayon {
                    CrayonFacePaper()
                        .overlay { CrayonFaceEdge(corner: 3).stroke(CrayonFaceArt.ink, lineWidth: max(0.8, s)) }
                } else { Image(uiImage: Self.texture).resizable().interpolation(.high) }
            }
            .frame(width: ConsoleEFaceArt.size.width * s, height: ConsoleEFaceArt.size.height * s)
            .position(x: ConsoleEFaceArt.size.width * s / 2, y: ConsoleEFaceArt.size.height * s / 2)
            // Fine stepped rules follow the supplied reference's sectional grouping.
            Path { p in
                for points in ConsoleEFaceArt.rules {
                    guard let first = points.first else { continue }
                    p.move(to: CGPoint(x: first.x * s, y: first.y * s))
                    for pt in points.dropFirst() { p.addLine(to: CGPoint(x: pt.x * s, y: pt.y * s)) }
                }
            }.stroke(VintageInk.cream.opacity(0.85), lineWidth: 1.6 * s)
            // The meter's scale line, with a tick at each LED.
            Path { p in
                let x = ConsoleEFaceArt.meterLineX * s, leds = ConsoleEFaceArt.meterLEDs.map(\.lamp)
                guard let top = leds.first, let bottom = leds.last else { return }
                p.move(to: CGPoint(x: x, y: (top.center.y - top.diameter / 2) * s))
                p.addLine(to: CGPoint(x: x, y: (bottom.center.y + bottom.diameter / 2) * s))
                for led in leds {
                    p.move(to: CGPoint(x: x - 7 * s, y: led.center.y * s))
                    p.addLine(to: CGPoint(x: x, y: led.center.y * s))
                }
            }.stroke(VintageInk.dark, lineWidth: 1.6 * s)
        }.allowsHitTesting(false)
    }
}

/// A real cap is a single cached, high-resolution image: recessed socket, raised
/// bevel, brushed grain and the printed legend on the cap. Only the two mechanical
/// states are drawn; no animation timer or per-frame texture generation.
private struct ConsoleEHardwareKey: View {
    let label: String
    let rect: CGRect
    let pressed: Bool
    let s: CGFloat

    @MainActor private static var cache: [String: UIImage] = [:]

    @MainActor private static func cap(_ label: String, size: CGSize, pressed: Bool) -> UIImage {
        let key = "\(label)|\(size.width)|\(size.height)|\(pressed)"
        if let image = cache[key] { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let g = context.cgContext
            let outer = CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)
            func fill(_ rect: CGRect, _ radius: CGFloat, _ gray: CGFloat) {
                UIColor(white: gray, alpha: 1).setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: radius).fill()
            }
            func gradient(_ rect: CGRect, _ radius: CGFloat, _ top: CGFloat, _ bottom: CGFloat) {
                g.saveGState()
                UIBezierPath(roundedRect: rect, cornerRadius: radius).addClip()
                let colors = [UIColor(white: top, alpha: 1).cgColor,
                              UIColor(white: bottom, alpha: 1).cgColor] as CFArray
                if let ramp = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil) {
                    g.drawLinearGradient(ramp, start: CGPoint(x: rect.midX, y: rect.minY),
                                         end: CGPoint(x: rect.midX, y: rect.maxY), options: [])
                }
                g.restoreGState()
            }
            fill(outer, 3, 0.075)
            gradient(outer.insetBy(dx: 1.5, dy: 1.5), 2.5, 0.26, 0.48)
            let rim = outer.insetBy(dx: 4, dy: 4)
            let cap = CGRect(x: rim.minX, y: rim.minY + (pressed ? 2 : 0),
                             width: rim.width, height: rim.height - 2)
            gradient(cap, 2, pressed ? 0.60 : 0.91, pressed ? 0.36 : 0.44)
            let top = cap.insetBy(dx: 2.2, dy: 2.2)
            gradient(top, 1.5, pressed ? 0.67 : 0.88, pressed ? 0.51 : 0.67)
            // Fine, deterministic brushing, clipped to the metal top and baked once.
            g.saveGState()
            UIBezierPath(roundedRect: top, cornerRadius: 1.5).addClip()
            g.setLineWidth(0.5)
            for row in 0..<Int(top.height * 2) {
                let y = top.minY + CGFloat(row) * 0.5
                let alpha = CGFloat((row * 17 + 3) % 7 + 1) / 140
                g.setStrokeColor(UIColor(white: row % 2 == 0 ? 1 : 0, alpha: alpha).cgColor)
                g.move(to: CGPoint(x: top.minX, y: y))
                g.addLine(to: CGPoint(x: top.maxX, y: y))
                g.strokePath()
            }
            g.restoreGState()
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            let fontSize: CGFloat = label.contains("\n") ? 15 : min(18, top.width / CGFloat(max(label.count, 3)) * 1.8)
            let font = UIFont.systemFont(ofSize: fontSize, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(white: 0.09, alpha: 1),
                                                       .paragraphStyle: paragraph]
            let legend = label as NSString
            let h = ceil(legend.boundingRect(with: CGSize(width: top.width, height: top.height),
                                          options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs, context: nil).height)
            legend.draw(in: CGRect(x: top.minX, y: top.midY - h / 2, width: top.width, height: h), withAttributes: attrs)
        }
        cache[key] = image
        return image
    }

    var body: some View {
        let original = Self.cap(label, size: rect.size, pressed: pressed)
        return Image(uiImage: CrayonFaceArt.part(original, name: "cef_cap_\(label)_\(rect.size.width)_\(rect.size.height)_\(pressed)"))
            .resizable()
            .interpolation(.high)
            .frame(width: rect.width * s, height: rect.height * s)
            .position(x: rect.midX * s, y: rect.midY * s)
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
        ZStack {
            // The socket stays fixed as the real photographed cap rotates.
            Circle().fill(Color.black.opacity(0.85))
                .frame(width: (part.radius * 2 + 4) * s, height: (part.radius * 2 + 4) * s)
                .offset(y: 2 * s)
            Circle().strokeBorder(LinearGradient(colors: [Color(white: 0.48), Color(white: 0.06)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing),
                                  lineWidth: 1.6 * s)
                .frame(width: (part.radius * 2 + 3) * s, height: (part.radius * 2 + 3) * s)
            VintagePicture(name: part.image)
                .frame(width: part.radius * 2 * s, height: part.radius * 2 * s)
                .rotationEffect(.degrees(angle))
        }
        .position(x: part.center.x * s, y: part.center.y * s)
    }
}

/// The scales round the knobs, written at the face's size: a dot and a number at each value's
/// real place on the knob's sweep.
private struct ConsoleEScales: View {
    @EnvironmentObject private var face: FaceState
    let s: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(ConsoleEFaceArt.knobs.filter { ConsoleEFaceArt.scaleMarks[$0.param] != nil }, id: \.id) { k in
                scale(k)
            }
            // All legends share the same plate coordinate space as their controls.
            ForEach(ConsoleEFaceArt.legends.indices, id: \.self) { i in
                let l = ConsoleEFaceArt.legends[i]
                ink(l.text, at: l.at, size: l.size, colour: l.dark ? VintageInk.dark : VintageInk.cream)
            }
        }
    }

    private func scale(_ k: ConsoleEKnobPart) -> some View {
        let marks = ConsoleEFaceArt.scaleMarks[k.param] ?? []
        return ZStack(alignment: .topLeading) {
            ForEach(Array(marks.enumerated()), id: \.offset) { _, m in
                let place = ConsoleEFaceArt.scalePlaces(k, position: face.position(k.param, of: m.0))
                Circle().fill(VintageInk.cream)
                    .frame(width: 5.0 * s, height: 5.0 * s)
                    .position(x: place.dot.x * s, y: place.dot.y * s)
                Text(m.1)
                    .font(.system(size: ConsoleEFaceArt.scaleTextSize * s, weight: .bold))
                    .fontWidth(.condensed)
                    .foregroundStyle(VintageInk.cream)
                    .fixedSize()
                    .position(x: place.text.x * s, y: place.text.y * s)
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
    /// How strong the glow round a lit light starts, and how strongly the lit lens shows.
    static let glow = 0.32, lens = 0.8
}

/// One lamp or LED: the lit lens and a soft glow when on, the dark lens and nothing else when off.
private struct ConsoleELampView: View {
    let lamp: ConsoleELampPart
    let lit: Bool
    let s: CGFloat
    var led = false
    var body: some View {
        let kind = led ? "cef_led_" : "cef_lamp_"
        // A soft, low glow (tighter on the close-set meter LEDs), and the lit lens laid over the
        // dark one at part strength, so a lit light reads clearly without flaring.
        let halo: CGFloat = led ? 0.8 : 1.0
        ZStack(alignment: .topLeading) {
            if lit {
                Circle()
                    .fill(RadialGradient(colors: [ConsoleELampColour.named(lamp.colour).opacity(ConsoleELampColour.glow), .clear],
                                         center: .center, startRadius: 0, endRadius: lamp.diameter * halo * s))
                    .frame(width: lamp.diameter * halo * 2 * s, height: lamp.diameter * halo * 2 * s)
                    .position(x: lamp.center.x * s, y: lamp.center.y * s)
                    .blendMode(.screen)
            }
            VintagePicture(name: kind + lamp.colour + "_off")
                .frame(width: lamp.diameter * s, height: lamp.diameter * s)
                .position(x: lamp.center.x * s, y: lamp.center.y * s)
            if lit {
                VintagePicture(name: kind + lamp.colour + "_on")
                    .frame(width: lamp.diameter * s, height: lamp.diameter * s)
                    .opacity(ConsoleELampColour.lens)
                    .position(x: lamp.center.x * s, y: lamp.center.y * s)
            }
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
                    ConsoleEPicture(name: on ? k.on : k.off, rect: k.displayFrame, s: s)
                }
            }
            // These switches were previously only printed into the plate. Give
            // them full-size caps and independent mechanical states too.
            let post = face.index("cee.posteq") == 1
            let gate = face.index("cee.gatemode") == 1
            let caps: [(String, String, Bool)] = [
                ("link", "LINK", face.on("cee.link")),
                ("sel", "SELECT", face.on("cee.black")),
                ("eqin", "EQ\nIN", face.on("cee.eqin")),
                ("dynsc", "DYN\nSC", face.on("cee.dynsc")),
                ("preeq", "PRE\nDYN", post),
                ("dynin", "DYN\nIN", face.on("cee.dynin")),
                ("cmpin", "CMP\nIN", face.on("cee.cmpin")),
                ("expin", "EXP\nIN", face.on("cee.gate")),
                ("gatemode", "SELECT", gate),
                ("gatefast", "F. ATK", face.on("cee.gatefast")),
                ("hpfin", "HPF", face.on("cee.hpfin")),
                ("predyn", "PRE\nDYN", face.on("cee.predyn"))
            ]
            ConsoleEHardwareKey(label: "F. ATK", rect: ConsoleEFaceArt.fastAttack,
                                pressed: face.on("cee.fastattack"), s: s)
            ConsoleELampView(lamp: ConsoleEFaceArt.fastAttackLamp,
                             lit: power && face.on("cee.fastattack"), s: s)
            ForEach(caps.indices, id: \.self) { index in
                let cap = caps[index]
                if let r = ConsoleEFaceArt.plateKeys[cap.0] {
                    ConsoleEHardwareKey(label: cap.1, rect: r, pressed: cap.2, s: s)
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
            ("dynin", face.on("cee.dynin")), ("exp", face.on("cee.gate")), ("exmode", !gate), ("gate", gate), ("predyn", face.on("cee.predyn")), ("blk", black), ("brn", !black),
            ("eqin", face.on("cee.eqin")), ("dynsc", face.on("cee.dynsc")), ("preeq", post)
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
    var cursor = 0
    var lastChange = -Double.infinity
    var drawn = ConsoleEChannel.DisplayFeed.Levels.zero
    var db = -200.0
    var time = 0.0
}

/// OVLD, OVERLOAD, the compressor's and the gate's GR columns and the output meter, read from the DSP while they move.
private struct ConsoleEMeters: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    let power: Bool
    let s: CGFloat
    @State private var hold = ConsoleEHold()
    private typealias M = ConsoleEChannel.Meter
    /// HOLD keeps the peak lit this long.
    private static let holdSeconds = 2.0

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if scenePhase == .active, let feed = (instance.processor?.dsp as? ConsoleEChannelDSP)?.displayFeed {
            meterLayer(feed)
                .onAppear { feed.attach(); hold.cursor = feed.read(after: .max).serial }
                .onDisappear { feed.detach() }
        }
    }

    private func meterLayer(_ feed: ConsoleEChannel.DisplayFeed) -> some View {
        let input = face.on("cee.meterin"), holding = face.on("cee.hold")
        return RestingTimeline(minimumInterval: 1.0 / 30.0, moving: {
            feed.read(after: hold.cursor).levels != hold.drawn || Date.timeIntervalSinceReferenceDate - hold.lastChange < 0.12 ||
                (holding && hold.db > -200 && Date.timeIntervalSinceReferenceDate - hold.time < Self.holdSeconds)
        }) { date in
            let meters = readings(feed)
            let level = Double(M.shown({ meters[$0] }, inputSelected: input))
            let db = level > 0 ? 20 * log10(level) : -200
            let shown = held(db, holding: holding, now: date.timeIntervalSinceReferenceDate)
            let comp = Double(meters[M.compReduction]), gate = Double(meters[M.gateReduction])
            ZStack(alignment: .topLeading) {
                ForEach(Array(ConsoleEFaceArt.meterLEDs.enumerated()), id: \.offset) { i, m in
                    // CLIP (the top LED) lights over 0 dBFS; the others at their mark and above.
                    let lit = power && (i == 0 ? shown > 0 : shown >= m.db)
                    ConsoleELampView(lamp: m.lamp, lit: lit, s: s, led: true)
                }
                // Each GR column lights every LED whose mark its section's real reduction has reached.
                ForEach(Array(ConsoleEFaceArt.compReductionLEDs.enumerated()), id: \.offset) { _, m in
                    ConsoleELampView(lamp: m.lamp, lit: power && M.lit(comp, mark: m.db), s: s, led: true)
                }
                ForEach(Array(ConsoleEFaceArt.gateReductionLEDs.enumerated()), id: \.offset) { _, m in
                    ConsoleELampView(lamp: m.lamp, lit: power && M.lit(gate, mark: m.db), s: s, led: true)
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

    private func readings(_ feed: ConsoleEChannel.DisplayFeed) -> ConsoleEChannel.DisplayFeed.Levels {
        let snapshot = feed.read(after: hold.cursor)
        hold.cursor = snapshot.serial
        if snapshot.levels != hold.drawn { hold.lastChange = Date.timeIntervalSinceReferenceDate }
        hold.drawn = snapshot.levels
        return snapshot.levels
    }

    /// The level shown: with HOLD the highest peak stays for `holdSeconds`, then follows again.
    private func held(_ db: Double, holding: Bool, now: Double) -> Double {
        guard holding else { hold.db = -200; return db }
        if db >= hold.db || now - hold.time > Self.holdSeconds { hold.db = db; hold.time = now }
        return max(db, hold.db)
    }
}
