// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import Combine

// MARK: - The stock instruments' own faces: shared pieces
//
// SPECTRA, VECTOR, VOLT, MORPHEIND, CHAMBER and HORNLINE each draw their own face
// (UI/InstrumentFacesSynths.swift, InstrumentFacesSamplers.swift, InstrumentFacesModelled.swift)
// from the pieces here:
//
//   InstrumentFaceRoot   the face's state, accent and theme; lays the face out on its design
//                        canvas (1020 × 680) and scales it to the window (scrolls when the
//                        window is much shorter than the face).
//   FacePlate            a thin smoked-glass section with its title and rim.
//   FaceHeader           the top bar: accent rule, NAME, subtitle, a live status line.
//   KitFaceKnob             a parameter on a virtual knob: value arc on the 270° ring, the value
//                        inside a satin-metal cap, label under (or over) it. Turns with KnobTurn
//                        (up / down, Shift = fine, double-tap = default) like every knob.
//   FaceKeys / FaceOnOff / FaceSwitch / FaceLatch / FaceMenu / FaceStepper   keys and choices.
//   FacePiano            the full-width keyboard (notes from the face, keyswitch keys tinted).
//
// Stock faces use the approved hybrid: spatial glass plates and precise metallic
// controls, with the plug-in's own accent. The separate BreaKing/MS26/500 RACK
// art is not part of this component family. No live backdrop blur or redraw loop.

// MARK: Accent and state

/// A plug-in's accent: a deeper shade on light tones, a brighter one on the dark tone.
struct FaceAccent {
    let light: Color
    let dark: Color
    func color(_ p: ColorPalette) -> Color { p.isLight ? light : dark }
}

private struct FaceAccentKey: EnvironmentKey { static let defaultValue: Color = Hardware.amber }
extension EnvironmentValues {
    /// The open face's accent colour.
    var faceAccent: Color {
        get { self[FaceAccentKey.self] }
        set { self[FaceAccentKey.self] = newValue }
    }
}

/// What a face's controls read and write: the model's values with any automation the audio is
/// running with on top (polled while the face is open), and one undo step per gesture.
final class FaceState: ObservableObject {
    let instance: KitInstance
    @Published private(set) var automated: [Double] = []
    private var forward: AnyCancellable?

    init(_ instance: KitInstance) {
        self.instance = instance
        forward = instance.model.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var model: KitModel { instance.model }
    var definition: KitDefinition { instance.definition }

    func spec(_ id: String) -> ParameterSpec { definition.params[definition.i(id)].spec }

    /// The value shown: automated when a lane drives it, else the face's own.
    func value(_ id: String) -> Double {
        let i = definition.i(id)
        if i < automated.count, !automated[i].isNaN { return automated[i] }
        return model.values[i]
    }

    /// A step / count / toggle parameter as a whole number.
    func index(_ id: String) -> Int { Int(value(id).rounded()) }
    func on(_ id: String) -> Bool { value(id) >= 0.5 }

    func set(_ id: String, _ v: Double) {
        let spec = self.spec(id)
        model.set(id, spec.unit == .steps || spec.unit == .toggle ? v.rounded() : v)
    }

    /// One tap that changes one value: its own undo step.
    func tap(_ id: String, _ v: Double) {
        model.beginGesture()
        set(id, v)
        model.endGesture()
    }

    func begin() { model.beginGesture() }
    func end() { model.endGesture() }

    /// Automation, polled while the face is open (publishes only when it changed).
    func pollAutomation() {
        // Nothing automated (the usual case): no lock or copy on each tick of every open face.
        guard instance.mailbox.anyAutomated || !automated.isEmpty else { return }
        let a = instance.mailbox.automatedNow()
        let any = a.contains { !$0.isNaN }
        let v = any ? a : []
        let same = v.count == automated.count && zip(v, automated).allSatisfy { ($0.isNaN && $1.isNaN) || $0 == $1 }
        if !same { automated = v }
    }
}

/// Numbers the face polls from the audio side a few times a second (the header's LIVE lamp,
/// the playing articulation): publishes only when one changed.
final class FaceMeterPoll: ObservableObject {
    @Published private(set) var voices = 0
    @Published private(set) var playingArticulation = -1
    private var timer: Timer?

    init(_ instance: KitInstance) {
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self, weak instance] _ in
            guard let self, let m = instance?.mailbox.meters else { return }
            let v = Int(m[KitFaceMeters.voices])
            let a = Int(m[2])
            if v != self.voices { self.voices = v }
            if a != self.playingArticulation { self.playingArticulation = a }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    deinit { timer?.invalidate() }
}

/// Keeps an object alive for a view without watching it (its changes redraw only the views
/// that observe it themselves).
final class FaceHold<T: AnyObject>: ObservableObject {
    let value: T
    init(_ value: T) { self.value = value }
}

/// A status lamp: lit, it breathes with a soft halo. The breathing is a Core Animation loop
/// that runs on the system's render server (`BreathingHalo`), so a lit lamp costs SwiftUI no
/// frames; only turning it on or off updates the view.
struct KitFaceLamp: View {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let on: Bool
    var size: CGFloat = 8

    var body: some View {
        ZStack {
            BreathingHalo(color: UIColor(accent), on: on)
                .frame(width: size * 2.4, height: size * 2.4)
            Circle().fill(on ? accent : palette.textDisabled).frame(width: size, height: size)
        }
        .frame(width: size * 2.4, height: size * 2.4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// `KitFaceLamp`'s halo: a disc in the lamp's colour that breathes between 12 % at 0.6 size and
/// 45 % at full size, 0.9 s each way, while lit; unlit it fades out in 0.2 s.
struct BreathingHalo: UIViewRepresentable {
    let color: UIColor
    let on: Bool

    func makeUIView(context: Context) -> BreathingHaloView { BreathingHaloView() }
    func updateUIView(_ view: BreathingHaloView, context: Context) { view.set(color: color, on: on) }
}

final class BreathingHaloView: UIView {
    static let low: Float = 0.12, high: Float = 0.45
    static let lowScale: CGFloat = 0.6
    static let breath: CFTimeInterval = 0.9, fadeOut: CFTimeInterval = 0.2
    private let disc = CALayer()
    private var lit: Bool?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        disc.opacity = 0
        layer.addSublayer(disc)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        disc.bounds = CGRect(origin: .zero, size: bounds.size)
        disc.position = CGPoint(x: bounds.midX, y: bounds.midY)
        disc.cornerRadius = min(bounds.width, bounds.height) / 2
        CATransaction.commit()
    }

    func set(color: UIColor, on: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        disc.backgroundColor = color.cgColor
        CATransaction.commit()
        guard on != lit else { return }
        lit = on
        if on { breathe() } else { fade() }
    }

    private func breathe() {
        disc.removeAllAnimations()
        disc.opacity = Self.low
        disc.transform = CATransform3DMakeScale(Self.lowScale, Self.lowScale, 1)
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = Self.low
        opacity.toValue = Self.high
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = Self.lowScale
        scale.toValue = 1.0
        let group = CAAnimationGroup()
        group.animations = [opacity, scale]
        group.duration = Self.breath
        group.autoreverses = true
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        // Kept when the app goes to the background and comes back.
        group.isRemovedOnCompletion = false
        disc.add(group, forKey: "breathe")
    }

    private func fade() {
        let from = disc.presentation()?.opacity ?? disc.opacity
        disc.removeAllAnimations()
        disc.opacity = 0
        disc.transform = CATransform3DMakeScale(Self.lowScale, Self.lowScale, 1)
        let out = CABasicAnimation(keyPath: "opacity")
        out.fromValue = from
        out.toValue = 0
        out.duration = Self.fadeOut
        out.timingFunction = CAMediaTimingFunction(name: .easeOut)
        disc.add(out, forKey: "fade")
    }
}

// MARK: Layout

enum KitFaceLayout {
    /// Every instrument face is designed on this canvas (3 : 2, the mockups' proportion).
    static let canvas = CGSize(width: 1020, height: 680)
    static let gap: CGFloat = 9
    static let plateCorner: CGFloat = 14
    /// The largest the face grows in a big window.
    static let maxScale: CGFloat = 1.3
}

/// Lays `content` out at `design` size and scales it uniformly to the room it has. When the
/// room is much shorter than the face it keeps the width and scrolls instead.
struct FaceCanvas<Content: View>: View {
    let design: CGSize
    let content: () -> Content

    init(design: CGSize, @ViewBuilder content: @escaping () -> Content) {
        self.design = design
        self.content = content
    }

    var body: some View {
        GeometryReader { g in
            let w = max(g.size.width, 1)
            let h = max(g.size.height, 1)
            let byWidth = w / design.width
            let fit = min(byWidth, h / design.height)
            let scrolls = fit < byWidth * 0.82
            let s = min(scrolls ? byWidth : fit, KitFaceLayout.maxScale)
            if scrolls {
                ScrollView(.vertical, showsIndicators: true) {
                    scaled(s)
                }
                .stillWhileKnobsTurn()
            } else {
                scaled(s)
                    .frame(width: w, height: h)
            }
        }
    }

    private func scaled(_ s: CGFloat) -> some View {
        content()
            .frame(width: design.width, height: design.height)
            .scaleEffect(s, anchor: .topLeading)
            .frame(width: design.width * s, height: design.height * s, alignment: .topLeading)
    }
}

/// Every instrument face's outermost view: state, accent, theme, polling, canvas.
struct InstrumentFaceRoot<Content: View>: View {
    @PaletteWatch() private var palette: ColorPalette
    @StateObject private var face: FaceState
    let accent: FaceAccent
    let design: CGSize
    /// false: no live column (the approved layouts draw their own displays, UI/SpatialFXMockupFace.swift).
    let live: Bool
    let content: () -> Content
    private let instance: KitInstance
    private let tick = Timer.publish(every: 1.0 / 15.0, on: .main, in: .common).autoconnect()

    /// `design`: the face's canvas (most faces 1020 × 680; MIRROR EQ is wider than tall).
    init(instance: KitInstance, accent: FaceAccent, design: CGSize = KitFaceLayout.canvas, live: Bool = true,
         @ViewBuilder content: @escaping () -> Content) {
        _face = StateObject(wrappedValue: FaceState(instance))
        self.instance = instance
        self.accent = accent
        self.design = design
        self.live = live
        self.content = content
    }

    @ViewBuilder var body: some View {
        if instance.definition.kind == .audioEffect { spatial } else { hybrid }
    }

    /// A stock Audio FX: the Spatial look, with its live column (UI/SpatialFX.swift).
    private var spatial: some View {
        let base = SpatialFX.look(instance.definition.typeID)
        let look = live ? base : SpatialFXLook(tint: base.tint, displays: [])
        return SpatialFXFrame(instance: instance, design: design, look: look) {
            content()
                .padding(KitFaceLayout.gap)
        }
        .environmentObject(face)
        .background(StockHybridBackdrop(accent: look.tint.color))
        .environment(\.faceAccent, look.tint.color)
        .environment(\.pluginFace, false)
        .environment(\.spatialFX, true)
        .environment(\.colorScheme, .dark)
        .onReceive(tick) { _ in face.pollAutomation() }
        .onDisappear { face.end() }
    }

    private var hybrid: some View {
        FaceCanvas(design: design) {
            content()
                .padding(KitFaceLayout.gap)
        }
        .environmentObject(face)
        .environment(\.faceAccent, accent.color(palette))
        .environment(\.pluginFace, false)          // follows the shell's palette and theme
        .background(StockHybridBackdrop(accent: accent.color(palette)))
        .onReceive(tick) { _ in face.pollAutomation() }
        .onDisappear { face.end() }
    }
}

// MARK: Plates and titles

/// A section title: bold, optionally after a short accent rule.
struct FaceTitle: View {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let text: String
    var size: CGFloat = 15
    var rule = false
    var line = false

    init(_ text: String, size: CGFloat = 15, rule: Bool = false, line: Bool = false) {
        self.text = text
        self.size = size
        self.rule = rule
        self.line = line
    }

    var body: some View {
        HStack(spacing: 7) {
            if rule {
                RoundedRectangle(cornerRadius: 1.5).fill(accent).frame(width: 3, height: size * 1.05)
            }
            Text(text)
                 .font(.system(size: size, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: !line, vertical: false)
            if line {
                Rectangle().fill(palette.textPrimary.opacity(0.22)).frame(height: 1).padding(.leading, 8)
            }
        }
    }
}

/// A small control label (knob names, key rows).
struct FaceLabel: View {
    @PaletteWatch() private var palette: ColorPalette
    let text: String
    var size: CGFloat = 10
    var secondary = false

    init(_ text: String, size: CGFloat = 10, secondary: Bool = false) {
        self.text = text
        self.size = size
        self.secondary = secondary
    }

    var body: some View {
        Text(text)
             .font(.system(size: size, weight: .medium))
            .foregroundStyle(secondary ? palette.textSecondary : palette.textPrimary)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A soft raised section with its title and content.
struct FacePlate<Content: View>: View {
    @PaletteWatch() private var palette: ColorPalette
    let title: String?
    let rule: Bool
    let line: Bool
    let titleSize: CGFloat
    let padding: CGFloat
    let fit: Bool
    let content: () -> Content

    /// `fit`: the content keeps its own height and shrinks (never grows) to fit the plate, so it
    /// can never spill over a neighbour. Off for content that fills the plate (pads, screens).
    init(_ title: String? = nil, rule: Bool = false, line: Bool = false, titleSize: CGFloat = 15, padding: CGFloat = 10,
         fit: Bool = true, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.rule = rule
        self.line = line
        self.fit = fit
        self.titleSize = titleSize
        self.padding = padding
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title { FaceTitle(title, size: titleSize, rule: rule, line: line) }
            if fit {
                FaceFit(content: content)
            } else {
                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .stockHybridPlate(palette.panel, corner: KitFaceLayout.plateCorner)
    }
}

/// Lays its content out at the width it is given and its own height, then scales it down
/// (never up) when that is more than the room it has: content can never spill out of its plate.
struct FaceFit<Content: View>: View {
    let content: () -> Content
    @State private var natural: CGSize = .zero

    var body: some View {
        GeometryReader { g in
            let w = max(g.size.width, 1), h = max(g.size.height, 1)
            let s = natural.width > 0 && natural.height > 0 ? min(1, w / natural.width, h / natural.height) : 1
            content()
                .transformPreference(FaceFitSize.self) { $0 = .zero }      // a nested fit measures itself
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { c in Color.clear.preference(key: FaceFitSize.self, value: c.size) })
                .scaleEffect(s)
                .frame(width: w, height: h)
        }
        .onPreferenceChange(FaceFitSize.self) { natural = $0 }
    }
}

private struct FaceFitSize: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let n = nextValue()
        value = CGSize(width: max(value.width, n.width), height: max(value.height, n.height))
    }
}

/// A thin divider line inside a plate.
struct FaceDivider: View {
    @PaletteWatch() private var palette: ColorPalette
    var vertical = true
    var body: some View {
        Rectangle()
            .fill(palette.textPrimary.opacity(0.14))
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            .padding(vertical ? .vertical : .horizontal, 6)
    }
}

/// The top bar: accent rule, NAME and subtitle, then a live status line and any trailing keys.
struct FaceHeader<Trailing: View>: View {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let name: String
    let subtitle: String
    let status: String
    var lamp: Bool?
    var rule = true
    let trailing: () -> Trailing

    init(_ name: String, _ subtitle: String, status: String, lamp: Bool? = nil, rule: Bool = true,
         @ViewBuilder trailing: @escaping () -> Trailing) {
        self.name = name
        self.subtitle = subtitle
        self.status = status
        self.lamp = lamp
        self.rule = rule
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 14) {
            if rule {
                Circle()
                    .strokeBorder(accent.opacity(0.90), lineWidth: 2)
                    .overlay { Circle().fill(accent).padding(6) }
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(name)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                Text(subtitle.uppercased())
                    .font(.system(size: 10.5, weight: .medium))
                    .kerning(1.6)
                    .foregroundStyle(palette.textPrimary.opacity(0.8))
                    .lineLimit(1)
            }
            .fixedSize()
            Rectangle().fill(palette.textPrimary.opacity(0.18)).frame(width: 1, height: 34)
            HStack(spacing: 8) {
                if let lamp {
                    KitFaceLamp(on: lamp, size: 8)
                }
                Text(status)
                    .font(.system(size: 12.5, weight: .semibold))
                    .kerning(1.1)
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            trailing()
        }
        .padding(.horizontal, 16)
        .frame(height: 58)
        .frame(maxWidth: .infinity)
        .background(alignment: .bottom) {
            Rectangle().fill(StockHybrid.rim(palette)).frame(height: 1)
                .allowsHitTesting(false)
        }
    }
}

extension FaceHeader where Trailing == EmptyView {
    init(_ name: String, _ subtitle: String, status: String, lamp: Bool? = nil, rule: Bool = true) {
        self.init(name, subtitle, status: status, lamp: lamp, rule: rule) { EmptyView() }
    }
}

// MARK: Value text

/// How a knob writes its value inside its cap: a number and an optional unit line.
enum FaceFormat {
    case auto
    case semitones
    case cents
    case seconds
    /// Seconds written as ms under one second (8 ms, 420 ms, 1.2 s).
    case time
    case count(String)
    case plain(Int)
    case signed(Int)
    /// A number with `decimals` and a unit line.
    case units(Int, String)
    case note
    /// A step parameter whose names start with a number ("24 dB"): the number, then `unit`.
    case stepUnit(String)

    /// `context`: the value of the control the readout depends on (`ParameterDisplay.context`).
    func parts(_ v: Double, _ spec: ParameterSpec, context: Double? = nil) -> (value: String, unit: String?) {
        switch self {
        case .semitones:
            let whole = abs(v - v.rounded()) < 0.05
            return (whole ? FaceFormat.signedInt(v) : String(format: "%+.1f", v), "st")
        case .cents:
            return (FaceFormat.signedInt(v), "ct")
        case .seconds:
            if v < 0.1 { return (String(format: "%.3f", v), "s") }
            return (String(format: v < 10 ? "%.2f" : "%.1f", v), "s")
        case .time:
            if v < 1 { return (String(format: v < 0.01 ? "%.1f" : "%.0f", v * 1000), "ms") }
            return (String(format: "%.1f", v), "s")
        case .count(let unit):
            return ("\(Int(v.rounded()))", unit.isEmpty ? nil : unit)
        case .plain(let d):
            return (String(format: "%.\(d)f", v), nil)
        case .signed(let d):
            return (d == 0 ? FaceFormat.signedInt(v) : String(format: "%+.\(d)f", v), nil)
        case .units(let d, let unit):
            return (String(format: "%.\(d)f", v), unit)
        case .note:
            return (NoteName.of(Int(v.rounded())), nil)
        case .stepUnit(let unit):
            let i = Int(v.rounded())
            let name = spec.stepNames.indices.contains(i) ? spec.stepNames[i] : "\(i)"
            return (String(name.split(separator: " ").first ?? Substring(name)), unit)
        case .auto:
            // A knob with a readout law reads what its DSP does (ParameterDisplay); others by unit.
            if ParameterDisplay.laws[spec.id] != nil { return FaceFormat.split(spec.formatted(v, context: context)) }
            return FaceFormat.automatic(v, spec)
        }
    }

    static func signedInt(_ v: Double) -> String {
        let i = Int(v.rounded())
        return i > 0 ? "+\(i)" : "\(i)"
    }

    private static func automatic(_ v: Double, _ spec: ParameterSpec) -> (value: String, unit: String?) {
        switch spec.unit {
        case .percent:
            return (spec.minimum < 0 ? signedInt(v) + "%" : "\(Int(v.rounded()))%", nil)
        case .hertz:
            if v >= 1000 { return (String(format: "%.2f", v / 1000), "kHz") }
            if v < 20 { return (String(format: "%.2f", v), "Hz") }
            return (String(format: "%.0f", v), "Hz")
        case .milliseconds:
            if v >= 1000 { return (String(format: "%.2f", v / 1000), "s") }
            return (String(format: "%.0f", v), "ms")
        case .decibels:
            return (String(format: "%.1f", v), "dB")
        case .pan:
            return (PanReadout.text(v), nil)
        case .toggle:
            return (v >= 0.5 ? "ON" : "OFF", nil)
        case .steps:
            let i = Int(v.rounded())
            if spec.stepNames.indices.contains(i) { return (spec.stepNames[i], nil) }
            return ("\(i)", nil)
        case .none:
            return split(spec.formatted(v))
        }
    }

    /// A readout ("2.40 s", "+3 st", "Q 0.71") as the cap's number and unit line.
    static func split(_ text: String) -> (value: String, unit: String?) {
        guard let cut = text.lastIndex(of: " ") else { return (text, nil) }
        let head = String(text[..<cut]), tail = String(text[text.index(after: cut)...])
        // A unit written first ("Q 0.71") keeps its order.
        return Double(head.replacingOccurrences(of: "+", with: "")) == nil && Double(tail) != nil ? (text, nil) : (head, tail)
    }
}

// MARK: Knob

/// The drawing of a face knob: the 270° track, the value arc from its origin, a pointer mark
/// at the value, and a soft raised cap with the value written inside.
struct FaceDial: View {
    @PaletteWatch() private var palette: ColorPalette
    let normalized: Double
    let origin: Double
    let size: CGFloat
    let value: String
    let unit: String?
    let accent: Color
    let turning: Bool
    var title: String? = nil
    @Environment(\.spatialFX) private var spatialFX

    @ViewBuilder var body: some View {
        if spatialFX {
            SpatialFXDial(normalized: normalized, origin: origin, size: size, value: value, unit: unit, title: title,
                          accent: accent, turning: turning)
        } else {
            hybrid
        }
    }

    private var hybrid: some View {
        let ring = max(2.5, size * 0.055)
        let capD = size - ring * 2 - max(4, size * 0.055)
        return ZStack {
            KnobArc(from: 0, to: 1)
                .stroke(palette.textPrimary.opacity(palette.isLight ? 0.13 : 0.2), style: StrokeStyle(lineWidth: ring, lineCap: .round))
                .frame(width: size - ring, height: size - ring)
            KnobArc(from: origin, to: normalized)
                 .stroke(accent, style: StrokeStyle(lineWidth: ring, lineCap: .round))
                .frame(width: size - ring, height: size - ring)
                .animation(turning ? nil : .easeOut(duration: 0.22), value: normalized)
            Capsule()
                .fill(palette.textPrimary.opacity(0.85))
                .frame(width: max(2, ring * 0.45), height: ring * 1.9)
                .offset(y: -(size - ring) / 2)
                .rotationEffect(.degrees(KnobTurn.angle(normalized)))
                .animation(turning ? nil : .easeOut(duration: 0.22), value: normalized)
            Color.clear
                .frame(width: capD, height: capD)
                .background(StockHybridDialCap(active: turning, accent: accent))
                .overlay(Circle().strokeBorder(turning ? accent : Color.clear, lineWidth: 1.5))
            VStack(spacing: -1) {
                if let title {
                    Text(title)
                        .font(.system(size: max(6.5, capD * 0.13), weight: .bold))
                        .foregroundStyle(palette.textPrimary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                        .padding(.bottom, 2)
                }
                Text(value)
                     .font(.system(size: max(8, capD * (unit == nil ? 0.25 : 0.23)), weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                if let unit {
                    Text(unit)
                        .font(.system(size: max(6.5, capD * 0.16), weight: .medium))
                        .foregroundStyle(palette.textPrimary.opacity(0.8))
                        .lineLimit(1)
                }
            }
            .frame(width: capD * 0.82)
        }
        .frame(width: size + 4, height: size + 4)
        .accessibilityHidden(true)
    }
}

/// A face knob's link to modulation (UI/ModulationRing.swift): the ring round its dial and the
/// Modulate items in its menu, as on the host-drawn plug-in knobs.
struct FaceModulation {
    let session: Session
    let channel: UUID
    let target: AutomationTarget
}

/// A dragged modulator dropped on a face knob that can take one.
private struct FaceModulationDrop: ViewModifier {
    let modulation: FaceModulation?
    func body(content: Content) -> some View {
        if let m = modulation { content.modulationDrop(session: m.session, channel: m.channel, target: m.target) } else { content }
    }
}

/// A knob over any 0…1 value (zone settings and other values that are not parameters).
struct FaceValueKnob: View {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let normalized: Double
    let value: String
    let unit: String?
    let label: String
    var caption: String?
    var size: CGFloat
    var top: Bool
    var inside: Bool
    var labelSize: CGFloat
    var origin: Double
    var defaultNormalized: Double?
    var spoken: String
    /// A parameter on a channel: its modulation ring and Modulate menu (nil = none).
    var modulation: FaceModulation? = nil
    let onBegin: () -> Void
    let onChange: (Double) -> Void
    let onEnd: () -> Void
    @State private var turning = false

    init(normalized: Double, value: String, unit: String? = nil, label: String, caption: String? = nil, size: CGFloat = 44,
         top: Bool = false, inside: Bool = false, labelSize: CGFloat = 10, origin: Double = 0, defaultNormalized: Double? = nil,
         accessibilityValue: String? = nil, modulation: FaceModulation? = nil,
         onBegin: @escaping () -> Void, onChange: @escaping (Double) -> Void, onEnd: @escaping () -> Void) {
        self.normalized = normalized
        self.value = value
        self.unit = unit
        self.label = label
        self.caption = caption
        self.size = size
        self.top = top
        self.inside = inside
        self.labelSize = labelSize
        self.origin = origin
        self.defaultNormalized = defaultNormalized
        self.spoken = accessibilityValue ?? (unit.map { "\(value) \($0)" } ?? value)
        self.modulation = modulation
        self.onBegin = onBegin
        self.onChange = onChange
        self.onEnd = onEnd
    }

    private var reset: (() -> Void)? {
        guard let d = defaultNormalized else { return nil }
        let begin = onBegin, change = onChange, end = onEnd
        return { begin(); change(d); end() }
    }

    var body: some View {
        let n = normalized
        let change = onChange
        VStack(spacing: 2) {
            if top && !inside && !label.isEmpty { FaceLabel(label, size: labelSize) }
            FaceDial(normalized: n, origin: origin, size: size, value: value, unit: unit, accent: accent, turning: turning,
                     title: inside && !label.isEmpty ? label : nil)
                // Modulation: the reach and the moving value round the dial (its frame is size + 4,
                // the ring's is diameter + 12), and the dial's Modulate menu.
                .overlay { if let m = modulation { ModulationRing(session: m.session, channel: m.channel, target: m.target, diameter: size - 8, tint: accent) } }
                .dawContextMenu { if let m = modulation { ModulateMenuItems(session: m.session, channel: m.channel, target: m.target) } }
                .modifier(FaceModulationDrop(modulation: modulation))
                .contentShape(Circle())
                .knobTurn(value: n,
                          onBegin: { turning = true; onBegin() },
                          onChange: onChange,
                          onEnd: { turning = false; onEnd() },
                          onDoubleTap: reset)
                .accessibilityElement()
                .accessibilityLabel(label.isEmpty ? "Knob" : label)
                .accessibilityValue(spoken)
                .accessibilityAdjustableAction { direction in
                    onBegin()
                    change(min(max(n + (direction == .increment ? 0.02 : -0.02), 0), 1))
                    onEnd()
                }
            if !top && !inside && !label.isEmpty { FaceLabel(label, size: labelSize) }
            if let caption { FaceLabel(caption, size: labelSize - 1, secondary: true) }
        }
    }
}

/// A parameter on a face knob.
struct KitFaceKnob: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.sessionHandle) private var handle
    let id: String
    var size: CGFloat
    var label: String?
    var caption: String?
    var top: Bool
    var inside: Bool
    var format: FaceFormat
    var labelSize: CGFloat

    /// `label` nil = the parameter's own name, "" = none. `caption`: a small line under the
    /// label (a range). `top`: the label sits over the knob; `inside`: in the cap over the value.
    init(_ id: String, size: CGFloat = 44, label: String? = nil, caption: String? = nil, top: Bool = false, inside: Bool = false,
         format: FaceFormat = .auto, labelSize: CGFloat = 10) {
        self.id = id
        self.size = size
        self.label = label
        self.caption = caption
        self.top = top
        self.inside = inside
        self.format = format
        self.labelSize = labelSize
    }

    var body: some View {
        let spec = face.spec(id)
        let value = face.value(id)
        let context = ParameterDisplay.contextValue(of: spec.id) { face.value($0.rawValue) }
        let parts = format.parts(value, spec, context: context)
        let state = face
        let id = self.id
        // On a channel's slot or instrument: the knob can be modulated (ring and menu).
        let modulation = handle.session.flatMap { s -> FaceModulation? in
            guard let instance = state.instance.slotInstanceID, let channel = s.channelHolding(instance: instance) else { return nil }
            return FaceModulation(session: s, channel: channel, target: .parameter(instance: instance, id: spec.id))
        }
        FaceValueKnob(normalized: spec.normalized(value), value: parts.value, unit: parts.unit, label: label ?? spec.label,
                      caption: caption, size: size, top: top, inside: inside, labelSize: labelSize,
                      origin: VirtualKnobStyle.origin(minimum: spec.minimum, maximum: spec.maximum, defaultNormalized: spec.normalized(spec.defaultValue)),
                      defaultNormalized: spec.normalized(spec.defaultValue),
                      accessibilityValue: spec.formatted(value, context: context),
                      modulation: modulation,
                      onBegin: { state.begin() },
                      onChange: { state.set(id, spec.denormalized($0)) },
                      onEnd: { state.end() })
    }
}

// MARK: Keys

/// How a lit key looks: a soft tint with an accent edge, or filled with the accent.
enum FaceKeyLook {
    case tint
    case solid
}

/// The surface behind a face key: raised when off, pressed in and lit when on.
struct FaceKeySurface: View {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.spatialFX) private var spatialFX
    let on: Bool
    let accent: Color
    var corner: CGFloat = 8
    var look: FaceKeyLook = .tint

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        ZStack {
            StockHybridSurface(fill: on ? palette.well : palette.control,
                               corner: corner, selected: on, accent: accent)
            if on {
                shape.fill(look == .solid ? accent.opacity(spatialFX ? 0.95 : 0.81) : accent.opacity(0.16))
                    .transition(.opacity)
                shape.strokeBorder(accent.opacity(look == .solid ? 0.8 : 0.68), lineWidth: 1)
                    .transition(.opacity)
            }
        }
        // A key lights and goes out with a short glide, not a jump.
        .animation(.easeOut(duration: 0.16), value: on)
    }
}

extension View {
    /// A face key's soft surface behind this view's own frame.
    func faceKey(on: Bool, accent: Color, corner: CGFloat = 8, look: FaceKeyLook = .tint) -> some View {
        background(FaceKeySurface(on: on, accent: accent, corner: corner, look: look))
    }
}

/// The ink on a key: white on a solid accent, the accent's ink on a tint, else the text colour.
private func faceKeyInk(on: Bool, look: FaceKeyLook, palette: ColorPalette, spatial: Bool) -> Color {
    on && look == .solid ? (spatial ? SpatialFX.onAccent : Color.white) : palette.textPrimary
}

/// A step parameter as a row (or column) of keys, the lit one with a lamp.
struct FaceKeys: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.spatialFX) private var spatialFX
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let id: String
    var names: [String]?
    var height: CGFloat
    var fontSize: CGFloat
    var vertical: Bool
    var look: FaceKeyLook
    var lamp: Bool

    init(_ id: String, names: [String]? = nil, height: CGFloat = 28, fontSize: CGFloat = 11, vertical: Bool = false,
         look: FaceKeyLook = .tint, lamp: Bool = true) {
        self.id = id
        self.names = names
        self.height = height
        self.fontSize = fontSize
        self.vertical = vertical
        self.look = look
        self.lamp = lamp
    }

    var body: some View {
        let spec = face.spec(id)
        let titles = names ?? spec.stepNames
        let current = face.index(id)
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 7)) : AnyLayout(HStackLayout(spacing: 7))
        layout {
            ForEach(Array(titles.enumerated()), id: \.offset) { i, title in
                key(i, title, on: i == current, label: spec.label)
            }
        }
    }

    private func key(_ i: Int, _ title: String, on: Bool, label: String) -> some View {
        Button { face.tap(id, Double(i)) } label: {
            HStack(spacing: 6) {
                if lamp && on {
                    Circle().fill(look == .solid ? Color.white : accent).frame(width: 7, height: 7)
                }
                Text(title)
                    .font(.system(size: fontSize, weight: .bold))
                    .foregroundStyle(faceKeyInk(on: on, look: look, palette: palette, spatial: spatialFX))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .faceKey(on: on, accent: accent, look: look)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label) \(title)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// An on / off parameter as two keys, OFF and ON.
struct FaceOnOff: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.spatialFX) private var spatialFX
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let id: String
    var vertical: Bool
    var look: FaceKeyLook
    var height: CGFloat
    var lamp: Bool

    init(_ id: String, vertical: Bool = false, look: FaceKeyLook = .tint, height: CGFloat = 28, lamp: Bool = true) {
        self.id = id
        self.vertical = vertical
        self.look = look
        self.height = height
        self.lamp = lamp
    }

    var body: some View {
        let on = face.on(id)
        let label = face.spec(id).label
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 7)) : AnyLayout(HStackLayout(spacing: 7))
        layout {
            key("OFF", lit: !on, value: 0, label: label)
            key("ON", lit: on, value: 1, label: label)
        }
    }

    private func key(_ title: String, lit: Bool, value: Double, label: String) -> some View {
        // With lamps, only ON lights up (OFF's lamp shows it); without them the picked key lights.
        let shows = lit && (value == 1 || !lamp)
        return Button { face.tap(id, value) } label: {
            HStack(spacing: 6) {
                if lamp {
                    Circle().fill(lit ? (look == .solid ? Color.white : accent) : palette.textDisabled).frame(width: 7, height: 7)
                }
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(faceKeyInk(on: shows, look: look, palette: palette, spatial: spatialFX))
            }
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .faceKey(on: shows, accent: accent, look: look)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label) \(title)")
        .accessibilityAddTraits(lit ? .isSelected : [])
    }
}

/// An on / off parameter as a sliding switch.
struct FaceSwitch: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let id: String

    init(_ id: String) { self.id = id }

    var body: some View {
        let on = face.on(id)
        Button { face.tap(id, on ? 0 : 1) } label: {
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule()
                    .fill(Color.clear)
                    .frame(width: 50, height: 26)
                    .background(Capsule().fill(on ? accent.opacity(0.55) : palette.well)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)))
                Circle()
                    .fill(Color.clear)
                    .frame(width: 22, height: 22)
                    .background(StockHybridDialCap(active: on, accent: accent))
                    .padding(2)
            }
            .frame(width: 50, height: 26)
            .animation(.spring(response: 0.26, dampingFraction: 0.72), value: on)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(face.spec(id).label)
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// An on / off parameter as one key with a lamp and its name.
struct FaceLatch: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let id: String
    var title: String?
    var width: CGFloat
    var height: CGFloat

    init(_ id: String, title: String? = nil, width: CGFloat = 86, height: CGFloat = 30) {
        self.id = id
        self.title = title
        self.width = width
        self.height = height
    }

    var body: some View {
        let on = face.on(id)
        let spec = face.spec(id)
        Button { face.tap(id, on ? 0 : 1) } label: {
            HStack(spacing: 6) {
                Circle().fill(on ? accent : palette.textDisabled).frame(width: 7, height: 7)
                Text(title ?? spec.label)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(width: width, height: height)
            .faceKey(on: on, accent: accent)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spec.label)
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// A whole-number parameter as a drop-down (root key, voices, bend range).
struct FaceMenu: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    let id: String
    let text: (Int) -> String
    var width: CGFloat

    init(_ id: String, width: CGFloat = 100, text: @escaping (Int) -> String = { "\($0)" }) {
        self.id = id
        self.width = width
        self.text = text
    }

    var body: some View {
        let spec = face.spec(id)
        let current = face.index(id)
        let lo = Int(spec.minimum.rounded()), hi = max(lo, Int(spec.maximum.rounded()))
        Menu {
            ForEach(Array(lo...hi), id: \.self) { n in
                Button { face.tap(id, Double(n)) } label: {
                    if n == current { Label(text(n), systemImage: "checkmark") } else { Text(text(n)) }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(text(current))
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)       // a long name shrinks a little before it is cut
                Spacer(minLength: 2)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(palette.textPrimary)
            }
            .padding(.horizontal, 10)
            .frame(width: width, height: 30)
            .stockHybridPlate(palette.control, corner: 7)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(spec.label)
        .accessibilityValue(text(current))
    }
}

/// ‹ value › : steps a whole number one at a time.
struct FaceStepper: View {
    @PaletteWatch() private var palette: ColorPalette
    let text: String
    let back: () -> Void
    let next: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            arrow("chevron.left", "Previous", back)
            Text(text)
                .font(.system(size: 12, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(palette.textPrimary)
                .frame(minWidth: 66, minHeight: 28)
                .stockHybridWell(palette.well, corner: 6)
            arrow("chevron.right", "Next", next)
        }
    }

    private func arrow(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(palette.textPrimary)
                .frame(width: 30, height: 28)
                .stockHybridPlate(palette.control, corner: 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}

/// A key that runs an action (IMPORT AUDIO, REMOVE).
struct FaceActionKey: View {
    @PaletteWatch() private var palette: ColorPalette
    let title: String
    var symbol: String?
    var width: CGFloat?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                }
                Text(title).font(.system(size: 12.5, weight: .bold)).kerning(0.8).lineLimit(1)
            }
            .foregroundStyle(palette.textPrimary)
            .padding(.horizontal, 14)
            .frame(width: width, height: 34)
            .stockHybridPlate(palette.control, corner: 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title.capitalized)
    }
}

// MARK: Keyboard

/// The face's keyboard: white keys across the whole width from `lowest` (a C), black keys over
/// them. Touch plays a note (lower on the key = louder); sliding moves to the next key. Keys in
/// `tinted` (keyswitches) are tinted with the accent and named.
struct FacePiano: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    var lowest: Int
    var whites: Int
    var tinted: Range<Int>?
    @State private var held: Int?

    init(instance: KitInstance, lowest: Int = 36, whites: Int = 36, tinted: Range<Int>? = nil) {
        self.instance = instance
        self.lowest = lowest
        self.whites = whites
        self.tinted = tinted
    }

    private static let whiteSteps = [0, 2, 4, 5, 7, 9, 11]
    /// Black keys: their semitone and the white key they follow.
    private static let blackSteps: [(step: Int, after: Int)] = [(1, 0), (3, 1), (6, 3), (8, 4), (10, 5)]

    var body: some View {
        let pressed = held
        let ink = Ink(accent: accent, light: palette.isLight, text: palette.textPrimary)
        GeometryReader { g in
            Canvas { ctx, size in FacePiano.draw(ctx, size, pressed: pressed, ink: ink, lowest: lowest, whites: whites, tinted: tinted) }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { gs in
                        guard pressGate.admit(gs.startLocation) else { return }
                        let hit = key(at: gs.location, size: g.size)
                        guard hit?.note != held else { return }
                        if let h = held { instance.noteOff(h) }
                        held = hit?.note
                        if let hit { instance.noteOn(hit.note, velocity: hit.velocity) }
                    }
                    .onEnded { pressStep in
                        guard pressGate.end(pressStep.startLocation) else { return }
                        if let h = held { instance.noteOff(h) }
                        held = nil
                    })
                .accessibilityElement()
                .accessibilityLabel("Keyboard")
        }
        .onDisappear {
            if let h = held { instance.noteOff(h) }
            held = nil
        }
    }

    private func whiteNote(_ i: Int) -> Int { FacePiano.whiteNote(i, lowest: lowest) }
    private static func whiteNote(_ i: Int, lowest: Int) -> Int { lowest + (i / 7) * 12 + FacePiano.whiteSteps[i % 7] }

    /// The colours the drawing needs (read in `body`, so a change redraws).
    struct Ink {
        let accent: Color
        let light: Bool
        let text: Color
    }

    private static func draw(_ ctx: GraphicsContext, _ size: CGSize, pressed held: Int?, ink: Ink, lowest: Int, whites: Int, tinted: Range<Int>?) {
        let accent = ink.accent
        let w = size.width / CGFloat(whites)
        let ivory = ink.light ? Color(white: 0.985) : Color(white: 0.88)
        let ivoryShade = ink.light ? Color(white: 0.86) : Color(white: 0.72)
        let ebony = Color(white: 0.12)
        let ebonyTop = Color(white: 0.28)
        for i in 0..<whites {
            let note = whiteNote(i, lowest: lowest)
            let r = CGRect(x: CGFloat(i) * w + 1, y: 0, width: w - 2, height: size.height - 1)
            let path = Path(roundedRect: r, cornerSize: CGSize(width: 4, height: 4), style: .continuous)
            let down = held == note
            let keyswitch = tinted?.contains(note) ?? false
            let top = down ? accent.opacity(0.55) : (keyswitch ? accent.opacity(0.35) : ivory)
            ctx.fill(path, with: .linearGradient(Gradient(colors: [top, down ? accent.opacity(0.75) : ivoryShade]),
                                                  startPoint: CGPoint(x: r.midX, y: r.minY), endPoint: CGPoint(x: r.midX, y: r.maxY)))
            ctx.stroke(path, with: .color(Color.black.opacity(0.18)), lineWidth: 0.8)
            if keyswitch || note % 12 == 0 {
                let name = NoteName.of(note)
                let label = keyswitch ? ink.text : Color.black.opacity(0.45)
                ctx.draw(Text(name).font(.system(size: min(9.5, w * 0.36), weight: .bold)).foregroundColor(label),
                         at: CGPoint(x: r.midX, y: r.maxY - 8))
            }
        }
        let octaves = whites / 7 + 1
        for o in 0..<octaves {
            for b in FacePiano.blackSteps {
                let whiteIndex = o * 7 + b.after
                guard whiteIndex + 1 < whites else { continue }
                let note = lowest + o * 12 + b.step
                let x = CGFloat(whiteIndex + 1) * w - w * 0.31
                let r = CGRect(x: x, y: 0, width: w * 0.62, height: size.height * 0.6)
                let path = Path(roundedRect: r, cornerSize: CGSize(width: 3, height: 3), style: .continuous)
                let down = held == note
                let keyswitch = tinted?.contains(note) ?? false
                let fill = down ? accent : (keyswitch ? accent.opacity(0.8) : ebony)
                ctx.fill(path, with: .linearGradient(Gradient(colors: [down ? accent : ebonyTop, fill]),
                                                      startPoint: CGPoint(x: r.midX, y: r.minY), endPoint: CGPoint(x: r.midX, y: r.maxY)))
            }
        }
    }

    /// The key under a point (black keys first: they sit on top) and its velocity.
    private func key(at p: CGPoint, size: CGSize) -> (note: Int, velocity: Int)? {
        guard p.x >= 0, p.y >= 0, p.x < size.width, p.y < size.height else { return nil }
        let w = size.width / CGFloat(whites)
        if p.y < size.height * 0.6 {
            let octaves = whites / 7 + 1
            for o in 0..<octaves {
                for b in FacePiano.blackSteps {
                    let whiteIndex = o * 7 + b.after
                    guard whiteIndex + 1 < whites else { continue }
                    let x = CGFloat(whiteIndex + 1) * w - w * 0.31
                    if p.x >= x && p.x < x + w * 0.62 {
                        return (lowest + o * 12 + b.step, velocity(p.y, size.height * 0.6))
                    }
                }
            }
        }
        let i = min(whites - 1, max(0, Int(p.x / w)))
        return (whiteNote(i), velocity(p.y, size.height))
    }

    private func velocity(_ y: CGFloat, _ length: CGFloat) -> Int {
        Int(50 + 77 * min(max(y / max(length, 1), 0), 1))
    }
}

// MARK: Selector

/// A step parameter as a pill with its name and a fan of segments over it (the lit one is the
/// choice). ‹ › step it; tapping the name lists every choice.
struct FaceSelector: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let id: String
    var width: CGFloat
    var height: CGFloat
    var arrows: Bool
    var fontSize: CGFloat

    init(_ id: String, width: CGFloat = 96, height: CGFloat = 46, arrows: Bool = false, fontSize: CGFloat = 11) {
        self.id = id
        self.width = width
        self.height = height
        self.arrows = arrows
        self.fontSize = fontSize
    }

    var body: some View {
        let spec = face.spec(id)
        let names = spec.stepNames
        let current = min(max(face.index(id), 0), max(names.count - 1, 0))
        let color = accent
        let dim = palette.textPrimary.opacity(0.16)
        ZStack(alignment: .bottom) {
            Canvas { ctx, size in
                FaceSelector.fan(ctx, size, count: names.count, lit: current, on: color, off: dim)
            }
            .allowsHitTesting(false)
            HStack(spacing: 2) {
                if arrows { step(-1, current: current, count: names.count, symbol: "arrowtriangle.left.fill") }
                Menu {
                    ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                        Button { face.tap(id, Double(i)) } label: {
                            if i == current { Label(name, systemImage: "checkmark") } else { Text(name) }
                        }
                    }
                } label: {
                    Text(names.indices.contains(current) ? names[current] : "")
                        .font(.system(size: fontSize, weight: .bold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, minHeight: height * 0.5)
                        .contentShape(Rectangle())
                }
                if arrows { step(1, current: current, count: names.count, symbol: "arrowtriangle.right.fill") }
            }
            .padding(.horizontal, 6)
            .frame(height: height * 0.56)
            .stockHybridPlate(palette.control, corner: height * 0.28)
        }
        .frame(width: width, height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(spec.label)
        .accessibilityValue(names.indices.contains(current) ? names[current] : "")
    }

    private func step(_ by: Int, current: Int, count: Int, symbol: String) -> some View {
        Button {
            guard count > 0 else { return }
            face.tap(id, Double((current + by + count) % count))
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(palette.textPrimary)
                .frame(width: 18, height: height * 0.5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(by < 0 ? "Previous" : "Next")
    }

    /// Segments on an arc over the pill, one per choice.
    static func fan(_ ctx: GraphicsContext, _ size: CGSize, count: Int, lit: Int, on: Color, off: Color) {
        guard count > 0 else { return }
        let center = CGPoint(x: size.width / 2, y: size.height * 0.98)
        let radius = min(size.width * 0.5, size.height * 0.95) - 3
        let span = 150.0, start = 195.0
        let each = span / Double(count)
        for i in 0..<count {
            let a0 = Angle.degrees(start + Double(i) * each + 1.5), a1 = Angle.degrees(start + Double(i + 1) * each - 1.5)
            var p = Path()
            p.addArc(center: center, radius: radius, startAngle: a0, endAngle: a1, clockwise: false)
            ctx.stroke(p, with: .color(i == lit ? on : off), style: StrokeStyle(lineWidth: max(3, radius * 0.16), lineCap: .butt))
        }
    }
}

// MARK: Hits (pads and zones light when they play)

/// The newest note the instrument started, and for a moment after, which one to light.
final class FaceHits: ObservableObject {
    @Published private(set) var flash: Int?
    @Published private(set) var note = -1
    @Published private(set) var velocity: Float = 0
    @Published private(set) var sounding = false
    private weak var instance: KitInstance?
    private var timer: Timer?
    private var count: Float = -1
    private var at = Date.distantPast

    init(_ instance: KitInstance) {
        self.instance = instance
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    deinit { timer?.invalidate() }

    private func tick() {
        guard let m = instance?.mailbox.meters else { return }
        let c = m[KitFaceMeters.notes]
        let now = Date()
        if count < 0 { count = c }
        if c != count {
            count = c
            at = now
            let n = Int(m[KitFaceMeters.lastNote])
            let v = m[KitFaceMeters.lastVelocity]
            if n != note { note = n }
            if v != velocity { velocity = v }
        }
        let lit: Int? = now.timeIntervalSince(at) < 0.22 ? note : nil
        if lit != flash { flash = lit }
        let s = m[KitFaceMeters.voices] > 0
        if s != sounding { sounding = s }
    }
}

// MARK: Shared blocks

/// How a face shows LEGATO.
enum FaceLegatoLook {
    /// One key with a lamp.
    case latch
    /// OFF and ON keys side by side, the title over them.
    case keys
    /// OFF over ON, the title over them.
    case keysVertical
    /// A sliding switch, the title over it.
    case toggle
}

/// The VOICE controls every instrument shares: voices, bend range, glide, legato, volume.
struct FaceVoiceControls: View {
    let prefix: String
    var legato: FaceLegatoLook
    var menus: Bool
    var knob: CGFloat
    var volume: CGFloat
    var top: Bool
    var inside: Bool
    var voicesUnit: String
    var spacing: CGFloat

    init(_ prefix: String, legato: FaceLegatoLook = .latch, menus: Bool = false, knob: CGFloat = 40, volume: CGFloat = 60,
         top: Bool = false, inside: Bool = false, voicesUnit: String = "", spacing: CGFloat = 10) {
        self.prefix = prefix
        self.legato = legato
        self.menus = menus
        self.knob = knob
        self.volume = volume
        self.top = top
        self.inside = inside
        self.voicesUnit = voicesUnit
        self.spacing = spacing
    }

    var body: some View {
        HStack(spacing: spacing) {
            if menus {
                titled("VOICES") { FaceMenu("\(prefix).voices", width: 96) }
                FaceDivider()
                titled("BEND RANGE") { FaceMenu("\(prefix).bend", width: 110) { "\($0) st" } }
                FaceDivider()
            } else {
                KitFaceKnob("\(prefix).voices", size: knob, label: "VOICES", top: top, inside: inside, format: .count(voicesUnit))
                KitFaceKnob("\(prefix).bend", size: knob, label: "BEND RANGE", top: top, inside: inside, format: .count("st"))
            }
            KitFaceKnob("\(prefix).glide", size: knob, label: "GLIDE", top: top, inside: inside)
            if menus || legato != .latch { FaceDivider() }
            legatoView
            FaceDivider()
            KitFaceKnob("\(prefix).volume", size: volume, label: "VOLUME", top: top || menus, inside: inside)
        }
    }

    @ViewBuilder private var legatoView: some View {
        switch legato {
        case .latch: FaceLatch("\(prefix).mono", title: "LEGATO")
        case .keys: titled("LEGATO") { FaceOnOff("\(prefix).mono").frame(width: 150) }
        case .keysVertical: titled("LEGATO") { FaceOnOff("\(prefix).mono", vertical: true, look: .solid, lamp: false).frame(width: 120) }
        case .toggle: titled("LEGATO") { FaceSwitch("\(prefix).mono") }
        }
    }

    private func titled<V: View>(_ title: String, @ViewBuilder _ content: () -> V) -> some View {
        VStack(spacing: 6) {
            FaceLabel(title, size: 10.5)
            content()
        }
    }
}

/// An envelope's SYNC key and the note-value parameters its attack, decay and release take
/// while it is on.
struct FaceEnvSync {
    let toggle: String
    let attack: String, decay: String, release: String
    /// The note-value parameter for knob `k` (0 attack, 1 decay, 3 release; nil for sustain).
    func knob(_ k: Int) -> String? {
        switch k {
        case 0: return attack
        case 1: return decay
        case 3: return release
        default: return nil
        }
    }
}

/// A plate title with a SYNC key at its right, the same height as a plain title (so the rows
/// under it line up with the plates beside it).
struct FaceSyncTitle: View {
    let title: String
    let sync: String
    var size: CGFloat = 14

    init(_ title: String, sync: String, size: CGFloat = 14) {
        self.title = title
        self.sync = sync
        self.size = size
    }

    var body: some View {
        HStack(spacing: 6) {
            FaceTitle(title, size: size)
            Spacer(minLength: 4)
            FaceLatch(sync, title: "SYNC", width: 58, height: size + 3)
        }
        .frame(height: size + 3)
    }
}

/// An envelope's picture over its knobs, the playing note riding the curve.
struct FaceEnvBlock: View {
    @EnvironmentObject private var face: FaceState
    let title: String?
    let clock: FaceNoteClock
    let ids: [String]
    let labels: [String]
    var extra: [(String, String)]
    var knob: CGFloat
    var curve: CGFloat
    var titleSize: CGFloat
    var times: FaceFormat
    var sync: FaceEnvSync?

    /// `ids`: attack, decay, sustain, release. `extra`: (id, label) knobs after them. `sync`: while
    /// its SYNC key is on, the attack, decay and release knobs pick note values instead (same slots).
    init(_ title: String?, clock: FaceNoteClock, ids: [String], labels: [String] = ["ATTACK", "DECAY", "SUSTAIN", "RELEASE"],
         extra: [(String, String)] = [], knob: CGFloat = 36, curve: CGFloat = 32, titleSize: CGFloat = 14, times: FaceFormat = .seconds,
         sync: FaceEnvSync? = nil) {
        self.sync = sync
        self.times = times
        self.title = title
        self.clock = clock
        self.ids = ids
        self.labels = labels
        self.extra = extra
        self.knob = knob
        self.curve = curve
        self.titleSize = titleSize
    }

    var body: some View {
        let synced = sync.map { face.on($0.toggle) } ?? false
        VStack(alignment: .leading, spacing: 4) {
            if let title { FaceTitle(title, size: titleSize) }
            FaceEnvelopeCurve(clock: clock, a: ids[0], d: ids[1], s: ids[2], r: ids[3], sync: sync)
                .frame(height: curve)
                .padding(.horizontal, 4)
            HStack(alignment: .top, spacing: 4) {
                ForEach(0..<4, id: \.self) { k in
                    let id = synced ? (sync?.knob(k) ?? ids[k]) : ids[k]
                    KitFaceKnob(id, size: knob, label: labels[k], format: k == 2 || synced ? .auto : times, labelSize: 9.5)
                        .frame(maxWidth: .infinity)
                }
                ForEach(Array(extra.enumerated()), id: \.offset) { _, e in
                    KitFaceKnob(e.0, size: knob, label: e.1, labelSize: 9.5)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }
}
