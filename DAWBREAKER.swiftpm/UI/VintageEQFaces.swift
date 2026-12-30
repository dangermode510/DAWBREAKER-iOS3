// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import Combine
import UIKit

// MARK: - The Vintage EQ faces: the hardware's own panels, every part moving like the real one
//
// VINTAGE TUBE EQ (the midrange unit racked above the program unit), VINTAGE GRAPHIC EQ and
// VINTAGE CONSOLE EQ draw their plate and moving parts from the art kit (UI/VintageEQArt.swift,
// Resources/VintageEQ) at the window's own size: every picture is sized from its source pixels
// straight to the screen (no scaling of a finished layer, so nothing goes soft), the window has
// the plate's shape (WindowPlate, Stock/Kit/VintageEQStock.swift) so the plate edge is the window edge.
//
// Touch: ONE layer over the plate takes every touch and hands it to the control under the
// finger (UI/VintageEQControls.swift lists each control's area and how it moves; the same code
// is driven by tools/vintageface). Knobs and selectors turn with Console E's drag, switches and
// buttons flip on a tap, faders slide in their slots. Lamps are dark when off (no glow at all).
// VU needles are the art's needle, turned about its pivot by the DSP's own needle movement.
// These hardware faces are never restyled by the shell theme. DSP: Engine/VintageEQDSP.swift.

extension FaceAccent {
    static let vintageTube = FaceAccent(light: Color(red: 0.62, green: 0.36, blue: 0.10), dark: Color(red: 0.95, green: 0.70, blue: 0.38))
    static let vintageGraphic = FaceAccent(light: Color(red: 0.10, green: 0.25, blue: 0.62), dark: Color(red: 0.42, green: 0.60, blue: 0.98))
    static let vintageConsole = FaceAccent(light: Color(red: 0.55, green: 0.14, blue: 0.12), dark: Color(red: 0.90, green: 0.42, blue: 0.36))
}

extension InstrumentFaces {
    @MainActor static func vintageTube(_ i: KitInstance) -> AnyView {
        AnyView(VintageFaceRoot(instance: i, art: VintageArtwork.tube, panel: VintagePanels.tube, accent: .vintageTube) { s in
            VintageTubeFace(instance: i, s: s)
        })
    }
    @MainActor static func vintageGraphic(_ i: KitInstance) -> AnyView {
        AnyView(VintageFaceRoot(instance: i, art: VintageArtwork.graphic, panel: VintagePanels.graphic, accent: .vintageGraphic) { s in
            VintageGraphicFace(instance: i, s: s)
        })
    }
    @MainActor static func vintageConsole(_ i: KitInstance) -> AnyView {
        AnyView(VintageFaceRoot(instance: i, art: VintageArtwork.console, panel: VintagePanels.console, accent: .vintageConsole) { s in
            VintageConsoleFace(s: s)
        })
    }
}

/// FaceState is what every touch reads and writes.
extension FaceState: VintageParameters {
    func range(_ id: String) -> (min: Double, max: Double, def: Double) {
        let p = spec(id)
        return (p.minimum, p.maximum, p.defaultValue)
    }
    func position(_ id: String, of v: Double) -> Double { spec(id).normalized(v) }
    func value(_ id: String, atPosition t: Double) -> Double { spec(id).denormalized(t) }
}

/// Loads the artwork once (from the bundle root or its folder, whichever the build used).
enum VintageImages {
    @MainActor private static var cache: [String: UIImage] = [:]
    @MainActor static func image(_ name: String) -> UIImage? {
        if let hit = cache[name] { return hit }
        var found = UIImage(named: name)
        if found == nil {
            for bundle in [Bundle.main] + Bundle.allBundles {
                for ext in ["png", "jpg"] {
                    // CONSOLE E's face (UI/ConsoleEFace.swift) keeps its pictures in their own folder.
                    let folder = name.hasPrefix("cef_") ? "ConsoleEFace" : "VintageEQ"
                    if let url = bundle.url(forResource: name, withExtension: ext) ?? bundle.url(forResource: name, withExtension: ext, subdirectory: folder),
                       let img = UIImage(contentsOfFile: url.path) { found = img; break }
                }
                if found != nil { break }
            }
        }
        if let found { cache[name] = found }
        return found
    }
}

// MARK: Root: the plate at the window's size, one touch layer on top

struct VintageFaceRoot<Content: View>: View {
    @PaletteWatch() private var palette: ColorPalette
    @StateObject private var face: FaceState
    let art: VintageArt
    let panel: VintagePanel
    let accent: FaceAccent
    let content: (CGFloat) -> Content

    init(instance: KitInstance, art: VintageArt, panel: VintagePanel, accent: FaceAccent, @ViewBuilder content: @escaping (CGFloat) -> Content) {
        _face = StateObject(wrappedValue: FaceState(instance))
        self.art = art
        self.panel = panel
        self.accent = accent
        self.content = content
    }

    var body: some View {
        GeometryReader { g in
            // Screen points per plate pixel (the window has the plate's shape; any sliver left
            // over from rounding is split evenly).
            let s = max(0.05, min(g.size.width / art.size.width, g.size.height / art.size.height))
            ZStack(alignment: .topLeading) {
                VintagePicture(name: art.plate)
                    .frame(width: art.size.width * s, height: art.size.height * s)
                    .allowsHitTesting(false)
                content(s)
                    .allowsHitTesting(false)
                VintageTouchLayer(panel: panel, scale: s)
            }
            .frame(width: art.size.width * s, height: art.size.height * s, alignment: .topLeading)
            .frame(width: g.size.width, height: g.size.height)
        }
        .environmentObject(face)
        .environment(\.faceAccent, accent.color(palette))
        .environment(\.pluginFace, false)
        .onReceive(FaceRefresh.automation.frames) { face.pollAutomation() }
        .onDisappear { face.end() }
    }
}

/// The one layer that takes the face's touches: finds the control under the finger and moves it
/// (UI/VintageEQControls.swift). Blank plate takes nothing.
private struct VintageTouchLayer: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.sessionHandle) private var handle
    let panel: VintagePanel
    let scale: CGFloat
    @State private var touch: VintageTouch?
    @State private var started = false
    @State private var taps = VintageTaps()
    /// The knob, selector or fader a pointer rests on (trackpad, mouse, Pencil).
    @State private var hovered: Int?
    /// The control a two-finger tap or right-click opened the Modulate menu on.
    @State private var menuIndex: Int?

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p):
                    let index = panel.control(at: CGPoint(x: p.x / scale, y: p.y / scale))
                    if hovered != index { hovered = index }
                case .ended:
                    if hovered != nil { hovered = nil }
                }
            }
            // The value of the control being turned, or the one the pointer rests on: these faces
            // print no readouts of their own. Toggles and choices show their state already.
            .overlay(alignment: .topLeading) {
                if let i = touch?.index ?? hovered, let tag = valueTag(i) {
                    KnobValueTag(text: tag.text, active: touch != nil, fontSize: 11, hovered: true)
                        .position(tag.at)
                        .allowsHitTesting(false)
                }
            }
            // Modulation: a ring round each modulated control, the Modulate menu of the control
            // under a two-finger tap or right-click, and modulators dropped on a control.
            .overlay(alignment: .topLeading) { rings }
            .dawContextMenu {
                if let i = menuIndex, let m = modulation(i) { ModulateMenuItems(session: m.session, channel: m.channel, target: m.target) }
            }
            .onDAWContextMenuOpen { p in menuIndex = panel.control(at: CGPoint(x: p.x / scale, y: p.y / scale)) }
            .modifier(VintageModulationDrop(session: handle.session, channel: channel) { p in
                panel.control(at: CGPoint(x: p.x / scale, y: p.y / scale)).flatMap { modulation($0)?.target }
            })
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { g in
                    if !started {
                        guard PressDown.grabMayStart(started: false) else { return }
                        started = true
                        let plate = CGPoint(x: g.startLocation.x / scale, y: g.startLocation.y / scale)
                        touch = VintageTouch(panel: panel, plate: plate, screen: g.startLocation, scale: scale, params: face)
                        if touch != nil { KnobTurnActivity.begin(); ToolCursor.shared.controlGrabbed(.parameter) }
                    }
                    guard var t = touch else { return }
                    let before = face.value(t.parameter)
                    if t.move(to: g.location, fine: KnobTurn.fineKeyDown, params: face, time: g.time), isStepped(t), face.value(t.parameter) != before {
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                    touch = t
                }
                .onEnded { _ in finish() })
            .cursorZone(.parameter)
            .onDisappear { finish() }
            .accessibilityElement(children: .ignore)
    }

    private var channel: UUID? {
        face.instance.slotInstanceID.flatMap { id in handle.session?.channelHolding(instance: id) }
    }

    /// Control `i`'s modulation (knobs, selectors and faders on a channel; never switches).
    private func modulation(_ i: Int) -> FaceModulation? {
        guard panel.controls.indices.contains(i) else { return nil }
        let resolved = panel.controls[i].resolved(face.value)
        switch resolved.action {
        case .knob, .selector, .fader: break
        case .toggle, .choose: return nil
        }
        return handle.session?.faceModulation(instance: face.instance.slotInstanceID, parameter: face.spec(resolved.id).id)
    }

    /// Rings round the modulated controls (ModulationRing draws nothing on the others).
    @ViewBuilder
    private var rings: some View {
        if channel != nil {
            ForEach(panel.controls.indices, id: \.self) { i in
                if let m = modulation(i) {
                    let hit = panel.controls[i].hit
                    let d: CGFloat = {
                        switch hit {
                        case let .disc(_, r): return r * 2
                        case let .ring(_, _, outer): return outer * 2
                        case let .box(r): return min(r.width, r.height)
                        }
                    }()
                    ModulationRing(session: m.session, channel: m.channel, target: m.target, diameter: d * scale, tint: ColorPalette.face.accent)
                        .position(x: hit.target.x * scale, y: hit.target.y * scale)
                }
            }
        }
    }

    /// The tag for control `i`: its value in its units, just above the part (screen points).
    private func valueTag(_ i: Int) -> (text: String, at: CGPoint)? {
        guard panel.controls.indices.contains(i) else { return nil }
        let control = panel.controls[i]
        let resolved = control.resolved(face.value)
        switch resolved.action {
        case .knob, .selector, .fader: break
        case .toggle, .choose: return nil
        }
        let spec = face.spec(resolved.id)
        let v = face.value(resolved.id)
        let text = ParameterDisplay.text(spec, v, context: nil) ?? spec.formatted(v, context: nil)
        let top: CGFloat = {
            switch control.hit {
            case let .disc(c, r): return c.y - r
            case let .ring(c, _, outer): return c.y - outer
            case let .box(r): return r.minY
            }
        }()
        let x = control.hit.target.x
        return (text, CGPoint(x: x * scale, y: max(12, top * scale - 14)))
    }

    private func isStepped(_ t: VintageTouch) -> Bool {
        switch panel.controls[t.index].resolved(face.value).action {
        case .selector: return true
        default: return false
        }
    }

    private func finish() {
        if var t = touch {
            var memory = taps
            if t.end(params: face, taps: &memory), case .toggle = panel.controls[t.index].action {
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            }
            taps = memory
            KnobTurnActivity.end()
        }
        touch = nil
        started = false
    }
}

/// Modulators dropped on the face connect to the control under the drop (on a channel only).
private struct VintageModulationDrop: ViewModifier {
    let session: Session?
    let channel: UUID?
    let target: (CGPoint) -> AutomationTarget?
    func body(content: Content) -> some View {
        if let session, let channel { content.modulationDrop(session: session, channel: channel, at: target) } else { content }
    }
}

/// One picture of the artwork (decoded once, cached), resampled from its own pixels.
struct VintagePicture: View {
    @PaletteWatch() private var palette: ColorPalette
    let name: String
    var body: some View {
        if let ui = VintageImages.image(name) {
            Image(uiImage: palette.crayon ? CrayonFaceArt.part(ui, name: name) : ui).resizable().interpolation(.high).antialiased(true)
        } else {
            Color.clear
        }
    }
}

/// Places a picture so its frame is `rect` (plate pixels) at `s` points per pixel.
private struct Placed: View {
    let name: String
    let rect: CGRect
    let s: CGFloat
    var body: some View {
        VintagePicture(name: name)
            .frame(width: rect.width * s, height: rect.height * s)
            .position(x: rect.midX * s, y: rect.midY * s)
    }
}

/// Printed ink for the scales written in at the face's size.
enum VintageInk {
    static var cream: Color { ShellTheme.isCrayon ? CrayonFaceArt.ink : Color(red: 0.93, green: 0.90, blue: 0.82) }
    static let dark = Color(red: 0.12, green: 0.11, blue: 0.10)
    static let lcd = Color(red: 0.10, green: 0.10, blue: 0.10)
}

// MARK: Parts

/// A knob or selector: its shadow (fixed: the light does not turn with it) and the whole moving
/// assembly turned to `angle` about its pivot. The assembly's picture is centred on the pivot and
/// sized to the real part (VintagePartArt). Steps snap with a short spring.
private struct VintageTurned: View {
    let part: VintagePart
    let angle: Double
    let s: CGFloat
    var stepped = false

    var body: some View {
        let turn = angle - part.pictured
        let art = VintagePartArt.boxes[part.image]
        let picture = art?.picture ?? part.rect
        ZStack(alignment: .topLeading) {
            if let shadow = part.shadow { Placed(name: shadow.image, rect: art?.shadow ?? shadow.rect, s: s) }
            VintagePicture(name: part.image)
                .frame(width: picture.width * s, height: picture.height * s)
                .rotationEffect(.degrees(turn))
                .animation(stepped ? .spring(response: 0.16, dampingFraction: 0.62) : nil, value: turn)
                .position(x: picture.midX * s, y: picture.midY * s)
        }
    }
}

/// Angles for a parameter on a travel.
private extension FaceState {
    func knobAngle(_ id: String, _ t: VintageTravel) -> Double {
        let r = range(id)
        let n = r.max > r.min ? (value(id) - r.min) / (r.max - r.min) : 0
        return t.from + (t.to - t.from) * min(max(n, 0), 1)
    }
    func detentAngle(_ id: String, _ t: VintageTravel, values: [Double]? = nil) -> Double {
        t.detents[VintageTouch.detent(value(id), values: values, min: range(id).min, count: t.detents.count)]
    }
}

/// A two-pose part: a toggle lever (the art's pose or its alternate) or a lit / unlit button.
private struct VintageTwoPose: View {
    let part: VintagePart
    /// The picture showing now.
    let showing: String
    let s: CGFloat
    var body: some View {
        PlacedPart(name: showing, rect: part.rect, s: s)
            .animation(nil, value: showing)
    }
}

/// A still part's picture where the model puts it (its own box, which can run past the control's
/// rect), over its contact shadow when it casts one, and a lit state's glow (screen layer round
/// the light) where it has one (VintagePartArt).
private struct PlacedPart: View {
    let name: String
    let rect: CGRect
    let s: CGFloat
    var body: some View {
        let art = VintagePartArt.boxes[name]
        ZStack(alignment: .topLeading) {
            if let shadow = art?.shadow { Placed(name: name + "_shadow", rect: shadow, s: s) }
            Placed(name: name, rect: art?.picture ?? rect, s: s)
            if let glow = VintagePartArt.boxes[name + "_glow"]?.picture {
                Placed(name: name + "_glow", rect: glow, s: s).blendMode(.screen).allowsHitTesting(false)
            }
        }
    }
}

private extension VintagePart {
    /// A lever's picture for a state: `defaultIsOn` says which way the art's own pose stands.
    func lever(on: Bool, defaultIsOn: Bool = true) -> String {
        on == defaultIsOn ? image : (states["alternate"] ?? image)
    }
    /// A button's picture: lit when on, unlit when off.
    func button(on: Bool) -> String { on ? (states["on"] ?? image) : (states["off"] ?? image) }
}

/// A pilot / signal lamp: the dark lens when off, the lit lens and its glow when on.
private struct VintageLamp: View {
    let part: VintagePart
    let lit: Bool
    let s: CGFloat
    var body: some View {
        ZStack(alignment: .topLeading) {
            PlacedPart(name: lit ? (part.states["on"] ?? part.image) : (part.states["off"] ?? part.image), rect: part.rect, s: s)
            if lit, let glow = part.glow {
                // The light the lit lens throws on the plate, rendered so a screen blend gives the lit plate.
                Placed(name: glow.image, rect: glow.rect, s: s).blendMode(.screen)
            }
        }
    }
}

/// A scale written in around a knob at the face's size: labels (and optional dots) at angles.
private struct VintageScale: View {
    let center: CGPoint
    let radius: CGFloat
    let marks: [(angle: Double, text: String)]
    let s: CGFloat
    var size: CGFloat = 21
    var ink: Color = VintageInk.cream
    var dots: CGFloat? = nil

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(marks.enumerated()), id: \.offset) { _, m in
                let a = m.angle * .pi / 180
                Text(m.text)
                    .font(.system(size: size * s, weight: .bold))
                    .fontWidth(.condensed)
                    .foregroundStyle(ink)
                    .fixedSize()
                    .position(x: (center.x + radius * CGFloat(sin(a))) * s, y: (center.y - radius * CGFloat(cos(a))) * s)
                if let d = dots {
                    Circle().fill(ink)
                        .frame(width: 5 * s, height: 5 * s)
                        .position(x: (center.x + d * CGFloat(sin(a))) * s, y: (center.y - d * CGFloat(cos(a))) * s)
                }
            }
        }
    }

    static func marks(_ travel: VintageTravel, _ names: [String]) -> [(angle: Double, text: String)] {
        zip(travel.detents, names).map { (angle: $0, text: $1) }
    }
    static func marks(_ travel: VintageTravel, min lo: Double, max hi: Double, values: [Double], format: (Double) -> String) -> [(angle: Double, text: String)] {
        values.map { v in (angle: travel.from + (travel.to - travel.from) * (v - lo) / (hi - lo), text: format(v)) }
    }
}

// MARK: VU meter

/// One VU meter: the dial card drawn from this meter's needle calibration, the art's needle turned to
/// where the DSP's movement has it (read once a frame, resting while still) with its shadow, the glass.
private struct VintageVU: View {
    let instance: KitInstance
    let slot: Int
    let rect: CGRect
    let dial: VintageDial
    let s: CGFloat
    @State private var motion = VintageVUMotion()

    var body: some View {
        // Dial pixels (1×) → points.
        let k = rect.width / (dial.pivot.x * 2) * s
        let length = (dial.radius + 6) * k
        let width = max(2, 12 * k)
        ZStack(alignment: .topLeading) {
            VintagePicture(name: dial.image).frame(width: rect.width * s, height: rect.height * s)
            RestingTimeline(minimumInterval: 1.0 / 60.0, moving: { motion.moved(Double(instance.mailbox.meters[slot])) }) { _ in
                let volts = Double(instance.mailbox.meters[slot])
                VintagePicture(name: dial.needle)
                    .frame(width: width, height: length)
                    .rotationEffect(.degrees(dial.angle(volts.isFinite ? volts : 0)), anchor: .bottom)
                    .position(x: dial.pivot.x * k, y: dial.pivot.y * k - length / 2)
                    .shadow(color: .black.opacity(0.3), radius: 1.2 * k, x: 1.4 * k, y: 2.2 * k)
            }
            VintagePicture(name: dial.image + "_glass").frame(width: rect.width * s, height: rect.height * s)
        }
        .frame(width: rect.width * s, height: rect.height * s, alignment: .topLeading)
        .clipped()
        .position(x: rect.midX * s, y: rect.midY * s)
    }
}

/// Whether a VU needle moved since the last look: a parked needle (silence, power off) lets its
/// redraw rest instead of drawing the same picture 60 times a second.
final class VintageVUMotion {
    private var last = Double.nan

    func moved(_ volts: Double) -> Bool {
        let v = volts.isFinite ? volts : 0
        defer { last = v }
        return !(abs(v - last) < 1e-4)
    }
}

// MARK: - VINTAGE TUBE EQ

private struct VintageTubeFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    let s: CGFloat
    private let art = VintageArtwork.tube
    private typealias T = VintagePanels

    private func gainMarks() -> [(angle: Double, text: String)] {
        VintageScale.marks(T.gainTravel, min: -18, max: 18, values: [-18, -12, -6, 0, 6, 12, 18]) { v in v > 0 ? "+\(Int(v))" : "\(Int(v))" }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Group {
                // Midrange unit (top rack): its scales, then its parts.
                selectorScale("low_peak_frequency", T.lowPeakTravel, ["200", "300", "500", "700", "1k"])
                selectorScale("dip_frequency", T.dipTravel, ["200", "300", "500", "700", "1k", "1.5", "2", "3", "4", "5", "7"], size: 19)
                selectorScale("high_peak_frequency", T.highPeakTravel, ["1.5", "2", "3", "4", "5"])
                VintageScale(center: art["mid_gain"].center, radius: art["mid_gain"].radius + 20, marks: gainMarks(), s: s, size: 19)
                selectorScale("mid_mains", T.midMainsTravel, ["OFF", "60 Hz", "50 Hz"], size: 17, extra: 18)
                selectorScale("low_frequency", T.lowFreqTravel, ["20", "30", "60", "100"])
                selectorScale("high_frequency", T.highFreqTravel, ["3", "4", "5", "8", "10", "12", "16"], extra: 4)
                selectorScale("attenuation_frequency", T.attenTravel, ["5", "10", "20"])
                selectorScale("program_mains", T.mainsTravel, ["OFF", "60 Hz", "50 Hz"], size: 17, extra: 18)
                VintageScale(center: art["program_gain"].center, radius: art["program_gain"].radius + 20, marks: gainMarks(), s: s, size: 19)
            }
            Group {
                VintageTwoPose(part: art["mid_in"], showing: art["mid_in"].lever(on: face.on("vtube.midin")), s: s)
                VintageLamp(part: art["mid_power_lamp"], lit: face.on("vtube.midin"), s: s)
                VintageTurned(part: art["low_peak_frequency"], angle: face.detentAngle("vtube.peaklowfreq", T.lowPeakTravel), s: s, stepped: true)
                VintageTurned(part: art["low_peak"], angle: face.knobAngle("vtube.peaklow", VintageTravel()), s: s)
                VintageTurned(part: art["dip_frequency"], angle: face.detentAngle("vtube.dipfreq", T.dipTravel), s: s, stepped: true)
                VintageTurned(part: art["dip"], angle: face.knobAngle("vtube.dip", VintageTravel()), s: s)
                VintageTurned(part: art["high_peak_frequency"], angle: face.detentAngle("vtube.peakhighfreq", T.highPeakTravel), s: s, stepped: true)
                VintageTurned(part: art["high_peak"], angle: face.knobAngle("vtube.peakhigh", VintageTravel()), s: s)
                VintageTurned(part: art["mid_gain"], angle: face.knobAngle("vtube.midgain", T.gainTravel), s: s)
                VintageTurned(part: art["mid_mains"], angle: face.detentAngle("vtube.midmains", T.midMainsTravel), s: s, stepped: true)
            }
            Group {
                VintageTwoPose(part: art["program_in"], showing: art["program_in"].lever(on: face.on("vtube.in")), s: s)
                VintageLamp(part: art["program_power_lamp"], lit: face.on("vtube.in"), s: s)
                VintageTurned(part: art["low_boost"], angle: face.knobAngle("vtube.lowboost", VintageTravel()), s: s)
                VintageTurned(part: art["low_attenuation"], angle: face.knobAngle("vtube.lowatten", VintageTravel()), s: s)
                VintageTurned(part: art["high_boost"], angle: face.knobAngle("vtube.highboost", VintageTravel()), s: s)
                VintageTurned(part: art["high_attenuation"], angle: face.knobAngle("vtube.highatten", VintageTravel()), s: s)
                VintageTurned(part: art["attenuation_frequency"], angle: face.detentAngle("vtube.attensel", T.attenTravel), s: s, stepped: true)
                VintageTurned(part: art["low_frequency"], angle: face.detentAngle("vtube.lowfreq", T.lowFreqTravel), s: s, stepped: true)
                VintageTurned(part: art["bandwidth"], angle: face.knobAngle("vtube.bandwidth", VintageTravel()), s: s)
                VintageTurned(part: art["high_frequency"], angle: face.detentAngle("vtube.highfreq", T.highFreqTravel), s: s, stepped: true)
            }
            Group {
                VintageTurned(part: art["program_mains"], angle: face.detentAngle("vtube.mains", T.mainsTravel), s: s, stepped: true)
                VintageTurned(part: art["program_gain"], angle: face.knobAngle("vtube.gain", T.gainTravel), s: s)
                if let r = art.meters["mid_vu"] {
                    VintageVU(instance: instance, slot: VintageTubeEQ.Meter.midNeedle, rect: r, dial: VintageArtwork.tubeMidDial, s: s)
                }
                if let r = art.meters["program_vu"] {
                    VintageVU(instance: instance, slot: VintageTubeEQ.Meter.programNeedle, rect: r, dial: VintageArtwork.tubeProgramDial, s: s)
                }
            }
        }
    }

    private func selectorScale(_ partID: String, _ travel: VintageTravel, _ names: [String], size: CGFloat = 21, extra: CGFloat = 0) -> VintageScale {
        let p = art[partID]
        return VintageScale(center: p.center, radius: p.radius + 26 + extra, marks: VintageScale.marks(travel, names), s: s, size: size)
    }
}

// MARK: - VINTAGE GRAPHIC EQ

private struct VintageGraphicFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    let s: CGFloat
    private let art = VintageArtwork.graphic
    @StateObject private var overload = VintageOverload()

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<VintagePanels.graphicBandParts.count, id: \.self) { i in
                let part = art[VintagePanels.graphicBandParts[i]]
                let x = VintagePanels.graphicX(face.value("vgraphic.band\(i)"), band: i)
                Placed(name: part.image, rect: (VintagePartArt.boxes[part.image]?.picture ?? part.rect).offsetBy(dx: x - part.center.x, dy: 0), s: s)
            }
            Group {
                VintageTwoPose(part: art["polarity"], showing: art["polarity"].button(on: face.on("vgraphic.polarity")), s: s)
                VintageTwoPose(part: art["analog"], showing: art["analog"].lever(on: face.on("vgraphic.analog")), s: s)
                VintageTurned(part: art["output"], angle: face.knobAngle("vgraphic.output", VintagePanels.outputTravel), s: s)
                VintageTwoPose(part: art["eq_in"], showing: art["eq_in"].button(on: face.on("vgraphic.in")), s: s)
                VintageLamp(part: art["in_lamp"], lit: face.on("vgraphic.in"), s: s)
                VintageLamp(part: art["meter_lamp"], lit: overload.lit, s: s)
                readout
                if let r = art.meters["left_vu"] {
                    VintageVU(instance: instance, slot: VintageGraphicEQ.Meter.left, rect: r, dial: VintageArtwork.graphicDial, s: s)
                }
                if let r = art.meters["right_vu"] {
                    VintageVU(instance: instance, slot: VintageGraphicEQ.Meter.right, rect: r, dial: VintageArtwork.graphicRightDial, s: s)
                }
            }
        }
        .onAppear { overload.follow(instance) }
    }

    /// OUTPUT's window (the art's blank display) with the value written in.
    private var readout: some View {
        let r = CGRect(x: 666 - 75, y: 858 - 22, width: 105, height: 39)
        let v = face.value("vgraphic.output")
        return ZStack {
            VintagePicture(name: "veq_graphic_display")
            Text(String(format: "%+.1f dB", v).replacingOccurrences(of: "+0.0", with: "0.0"))
                .font(.system(size: 21 * s, weight: .semibold).monospacedDigit())
                .foregroundStyle(VintageInk.lcd)
        }
        .frame(width: r.width * s, height: r.height * s)
        .position(x: r.midX * s, y: r.midY * s)
    }
}

/// The graphic's overload lamp: lit while the output peaks above −1 dBFS, held 150 ms.
final class VintageOverload: ObservableObject {
    @Published private(set) var lit = false
    private var timer: Timer?
    private var heldUntil = Date.distantPast
    func follow(_ instance: KitInstance) {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self, weak instance] _ in
            guard let self, let m = instance?.mailbox.meters else { return }
            let now = Date()
            if m[VintageGraphicEQ.Meter.overload] > 0.891 { self.heldUntil = now.addingTimeInterval(0.15) }
            let on = now < self.heldUntil
            if on != self.lit { self.lit = on }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    deinit { timer?.invalidate() }
}

// MARK: - VINTAGE CONSOLE EQ

private struct VintageConsoleFace: View {
    @EnvironmentObject private var face: FaceState
    let s: CGFloat
    private let art = VintageArtwork.console
    private typealias T = VintagePanels

    var body: some View {
        let mic = face.on("vconsole.mic")
        ZStack(alignment: .topLeading) {
            Group {
                bandTitles
                gainScale(mic)
                VintageScale(center: art["hf"].center, radius: art["hf"].radius + 26,
                             marks: VintageScale.marks(T.hfTravel, min: -16, max: 16, values: [-16, -8, 0, 8, 16]) { v in v > 0 ? "+\(Int(v))" : "\(Int(v))" },
                             s: s, size: 18, dots: art["hf"].radius + 9)
                VintageScale(center: art["hmf"].center, radius: art["hmf"].radius + T.collarWidth + 26,
                             marks: VintageScale.marks(T.midTravel, ["OFF", ".36", ".7", "1.6", "3.2", "4.8", "7.2"]), s: s, size: 17,
                             dots: art["hmf"].radius + T.collarWidth + 8)
                VintageScale(center: art["lmf"].center, radius: art["lmf"].radius + T.collarWidth + 26,
                             marks: VintageScale.marks(T.lowTravel, ["OFF", "35", "60", "110", "220"]), s: s, size: 17,
                             dots: art["lmf"].radius + T.collarWidth + 8)
                VintageScale(center: art["lf"].center, radius: art["lf"].radius + 27,
                             marks: VintageScale.marks(T.hpfTravel, ["OFF", "50", "80", "160", "300"]), s: s, size: 17, dots: art["lf"].radius + 9)
            }
            Group {
                VintageTwoPose(part: art["line_mic"], showing: art["line_mic"].lever(on: mic), s: s)
                VintageTwoPose(part: art["pad"], showing: art["pad"].lever(on: face.on("vconsole.pad")), s: s)
                if mic {
                    VintageTurned(part: art["eq_gain"], angle: face.detentAngle("vconsole.micgain", T.micTravel), s: s, stepped: true)
                } else {
                    VintageTurned(part: art["eq_gain"], angle: face.detentAngle("vconsole.linegain", T.lineTravel), s: s, stepped: true)
                }
                VintageTurned(part: art["hf"], angle: face.knobAngle("vconsole.hf", T.hfTravel), s: s)
                collar("hmf", face.detentAngle("vconsole.midfreq", T.midTravel))
                VintageTurned(part: art["hmf"], angle: face.knobAngle("vconsole.mid", .sweep(135)), s: s)
                collar("lmf", face.detentAngle("vconsole.lowfreq", T.lowTravel))
                VintageTurned(part: art["lmf"], angle: face.knobAngle("vconsole.low", .sweep(135)), s: s)
                VintageTurned(part: art["lf"], angle: face.detentAngle("vconsole.hpf", T.hpfTravel), s: s, stepped: true)
            }
            Group {
                let fader = art["channel_fader"]
                Placed(name: fader.image, rect: (VintagePartArt.boxes[fader.image]?.picture ?? fader.rect)
                    .offsetBy(dx: 0, dy: T.faderY(face.value("vconsole.fader")) - fader.center.y), s: s)
                VintageTurned(part: art["output"], angle: face.knobAngle("vconsole.output", .sweep(126)), s: s)
                VintageTwoPose(part: art["eq"], showing: art["eq"].button(on: face.on("vconsole.eq")), s: s)
                VintageTwoPose(part: art["phase"], showing: art["phase"].button(on: face.on("vconsole.phase")), s: s)
                VintageTwoPose(part: art["power"], showing: art["power"].lever(on: face.on("vconsole.power")), s: s)
                VintageLamp(part: art["power_lamp"], lit: face.on("vconsole.power"), s: s)
            }
        }
    }

    /// The frequency collar round a MID / LOW knob, with its pointer, turned to the selected
    /// frequency (its picture is centred on the knob's pivot).
    private func collar(_ partID: String, _ angle: Double) -> some View {
        let p = art[partID]
        let name = "veq_console_\(partID)_collar"
        let r = p.radius + T.collarWidth
        let size = VintagePartArt.boxes[name]?.picture.size ?? CGSize(width: r * 2, height: r * 2)
        return VintagePicture(name: name)
            .frame(width: size.width * s, height: size.height * s)
            .rotationEffect(.degrees(angle))
            .animation(.spring(response: 0.16, dampingFraction: 0.62), value: angle)
            .position(x: p.center.x * s, y: p.center.y * s)
    }

    /// The red GAIN knob's ring: LINE −10 … +20 or MIC 20 … 80, by the LINE / MIC switch.
    private func gainScale(_ mic: Bool) -> some View {
        let p = art["eq_gain"]
        let marks: [(angle: Double, text: String)]
        if mic {
            let names = VintageConsoleEQ.micSteps.enumerated().map { $0.offset % 2 == 0 ? String(Int($0.element)) : "" }
            marks = VintageScale.marks(T.micTravel, names)
        } else {
            marks = VintageScale.marks(T.lineTravel, VintageConsoleEQ.lineSteps.map { $0 > 0 ? "+\(Int($0))" : "\(Int($0))" })
        }
        return VintageScale(center: p.center, radius: p.radius + 24, marks: marks, s: s, size: 17, dots: p.radius + 7)
    }

    private var midFrequencyLabel: String {
        let names = ["OFF", "360 Hz", "700 Hz", "1.6 kHz", "3.2 kHz", "4.8 kHz", "7.2 kHz"]
        return names[min(max(face.index("vconsole.midfreq"), 0), names.count - 1)]
    }

    /// The band names down the left of the knobs.
    private var bandTitles: some View {
        let x: CGFloat = 255 - 120
        let rows: [(String, String, String)] = [("eq_gain", "GAIN", "dB"), ("hf", "HF", "12k"), ("hmf", "MID", "kHz"), ("lmf", "LOW", "Hz"), ("lf", "HPF", "Hz")]
        return ZStack(alignment: .topLeading) {
            ForEach(rows, id: \.1) { row in
                let c = art[row.0].center
                VStack(spacing: 3 * s) {
                    Text(row.1).font(.system(size: 21 * s, weight: .bold)).fontWidth(.condensed)
                    Text(row.0 == "hmf" ? midFrequencyLabel : row.2).font(.system(size: 14 * s, weight: .semibold)).fontWidth(.condensed).opacity(0.8)
                }
                .foregroundStyle(VintageInk.cream)
                .fixedSize()
                .position(x: x * s, y: c.y * s)
            }
        }
    }
}
