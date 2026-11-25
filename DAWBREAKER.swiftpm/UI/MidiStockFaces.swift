// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import Combine

// MARK: - The stock MIDI FX faces: shared pieces
//
// Every Danger Audio MIDI FX is a stock plug-in with its own face in its own window (none is a
// 500-series module). Each face follows the shell's palette and theme like every stock face
// (Spatial by default, Precision Dark), has its own accent, and is built from the same pieces:
//   • keys, knobs and latches bound to the processor's parameters (one undo per gesture);
//   • a LIVE screen on dark glass that draws what goes in and what comes out as it happens,
//     read from the processor's activity ring (Engine/MidiActivity.swift): notes as bars on a
//     scrolling pitch lane (input as ghosts, output lit, a ring blooming on every new note),
//     velocities as stems, controllers as a moving waveform with the area under it lit;
//   • a keyboard that lights the keys sounding at the output (and outlines the ones held in).
// The live layers redraw at the display's rate only while something moves and rest four
// seconds after the last event (UI/RestingTimeline.swift); nothing here takes the trackpad's
// scroll, and nothing is drawn over a control.
// The faces: UI/MidiStockFacesNotes.swift (ARPEGGIATOR, CHORD, REPEAT, GROOVE) and
// UI/MidiStockFacesShape.swift (CONTROL, KEYMAP, VELOCITY, REMAP).

enum MidiStockFaces {
    static let canvas = CGSize(width: 1020, height: 640)
    /// Seconds of activity a live screen shows (and keeps redrawing after the last event).
    static let window: Double = 4

    /// The face of a built-in MIDI FX.
    @MainActor @ViewBuilder static func face(session: Session, instanceID: UUID, descriptor: MidiProcessorDescriptor) -> some View {
        let root = { (accent: FaceAccent) in (session, instanceID, descriptor, accent) }
        switch descriptor.typeID {
        case ChordModule.descriptor.typeID:
            MidiStockFaceRoot(root(.midiChord)) { ChordStockFace() }
        case ControlModule.descriptor.typeID:
            MidiStockFaceRoot(root(.midiControl)) { ControlStockFace() }
        case RepeatModule.descriptor.typeID:
            MidiStockFaceRoot(root(.midiRepeat)) { RepeatStockFace() }
        case GrooveModule.descriptor.typeID:
            MidiStockFaceRoot(root(.midiGroove)) { GrooveStockFace() }
        case KeymapModule.descriptor.typeID:
            MidiStockFaceRoot(root(.midiKeymap)) { KeymapStockFace() }
        case VelocityModule.descriptor.typeID:
            MidiStockFaceRoot(root(.midiVelocity)) { VelocityStockFace() }
        case RemapModule.descriptor.typeID:
            MidiStockFaceRoot(root(.midiRemap)) { RemapStockFace() }
        default:
            MidiStockFaceRoot(root(.arpeggio)) { ArpStockFace() }
        }
    }
}

/// One accent per MIDI FX; no other stock plug-in uses these.
extension FaceAccent {
    static let arpeggio = FaceAccent(light: Color(red: 0.04, green: 0.55, blue: 0.66), dark: Color(red: 0.22, green: 0.84, blue: 0.95))
    static let midiChord = FaceAccent(light: Color(red: 0.72, green: 0.50, blue: 0.02), dark: Color(red: 1.00, green: 0.78, blue: 0.24))
    static let midiControl = FaceAccent(light: Color(red: 0.47, green: 0.25, blue: 0.85), dark: Color(red: 0.70, green: 0.55, blue: 1.00))
    static let midiRepeat = FaceAccent(light: Color(red: 0.80, green: 0.10, blue: 0.48), dark: Color(red: 1.00, green: 0.36, blue: 0.70))
    static let midiGroove = FaceAccent(light: Color(red: 0.85, green: 0.38, blue: 0.05), dark: Color(red: 1.00, green: 0.58, blue: 0.22))
    static let midiKeymap = FaceAccent(light: Color(red: 0.05, green: 0.56, blue: 0.40), dark: Color(red: 0.25, green: 0.92, blue: 0.66))
    static let midiVelocity = FaceAccent(light: Color(red: 0.78, green: 0.16, blue: 0.16), dark: Color(red: 1.00, green: 0.42, blue: 0.38))
    static let midiRemap = FaceAccent(light: Color(red: 0.14, green: 0.36, blue: 0.86), dark: Color(red: 0.42, green: 0.64, blue: 1.00))
}

// MARK: Context

/// What every piece of a MIDI FX face reads: the instance, its parameters (any change redraws
/// the face, so previews and screens follow knobs and automation), and its live activity.
final class MidiFaceContext: ObservableObject {
    let instanceID: UUID
    let descriptor: MidiProcessorDescriptor
    let feed: MidiFeed
    private weak var session: Session?
    private var watching: [AnyCancellable] = []

    init(session: Session, instanceID: UUID, descriptor: MidiProcessorDescriptor) {
        self.session = session
        self.instanceID = instanceID
        self.descriptor = descriptor
        feed = MidiFeed(instanceID: instanceID, engine: session.engine)
        for p in descriptor.parameters {
            watching.append(session.live(instance: instanceID, parameter: p.id).objectWillChange.sink { [weak self] _ in
                self?.objectWillChange.send()
            })
        }
    }

    func spec(_ id: ParameterID) -> ParameterSpec {
        descriptor.spec(id) ?? .toggle(id, label: "")
    }
    func live(_ id: ParameterID) -> ParameterLive? { session?.live(instance: instanceID, parameter: id) }
    func value(_ id: ParameterID) -> Double { live(id)?.value ?? spec(id).defaultValue }
    func index(_ id: ParameterID) -> Int { Int(value(id).rounded()) }
    func on(_ id: ParameterID) -> Bool { value(id) >= 0.5 }
    /// The project's key (CHORD's IN KEY), 0 when none.
    var keyMask: UInt16 { session?.project.key.mask ?? 0 }
    /// The project's key as the LCD shows it ("D MIN").
    var keyLabel: String { session?.project.key.label ?? "" }

    /// One gesture: one undo step, named after the control.
    func begin() { session?.beginGesture() }
    func change(_ id: ParameterID, _ value: Double) { session?.setParameter(instance: instanceID, id, value: value) }
    func end(_ id: ParameterID) { session?.endGesture(label: spec(id).label) }
    func set(_ id: ParameterID, _ value: Double) { begin(); change(id, value); end(id) }
}

/// The processor's activity, looked up when first needed (the window can open before the engine
/// has made the processor) and held after that.
final class MidiFeed {
    let instanceID: UUID
    private weak var engine: AudioEngine?
    private var activity: MidiActivity?
    private var lastTotal = -1

    init(instanceID: UUID, engine: AudioEngine) {
        self.instanceID = instanceID
        self.engine = engine
    }

    var source: MidiActivity? {
        if activity == nil { activity = (engine?.midiProcessor(for: instanceID) as? MidiModuleBase)?.activity }
        return activity
    }

    /// Whether anything happened since the last ask, or a note is sounding (RestingTimeline's
    /// `moving`: atomics only, no allocation).
    func moving() -> Bool {
        guard let a = source else { return false }
        let t = a.total
        defer { lastTotal = t }
        return t != lastTotal || a.anyHeld
    }
}

/// The face's outermost view: context, accent, theme, canvas.
struct MidiStockFaceRoot<Content: View>: View {
    @PaletteWatch() private var palette: ColorPalette
    @StateObject private var context: MidiFaceContext
    let accent: FaceAccent
    @ViewBuilder let content: () -> Content

    init(_ root: (Session, UUID, MidiProcessorDescriptor, FaceAccent), @ViewBuilder content: @escaping () -> Content) {
        _context = StateObject(wrappedValue: MidiFaceContext(session: root.0, instanceID: root.1, descriptor: root.2))
        accent = root.3
        self.content = content
    }

    var body: some View {
        FaceCanvas(design: MidiStockFaces.canvas) {
            content().padding(KitFaceLayout.gap)
        }
        .environmentObject(context)
        .environment(\.faceAccent, accent.color(palette))
        .environment(\.pluginFace, false)          // follows the shell's palette and theme
        .background(StockHybridBackdrop(accent: accent.color(palette)))
    }
}

// MARK: Controls

/// The face's top bar: NAME, "Stock MIDI FX", the live status line and any keys.
struct MidiFaceHeader<Trailing: View>: View {
    @EnvironmentObject var ctx: MidiFaceContext
    let status: String
    var lamp: Bool?
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        FaceHeader(ctx.descriptor.displayName, "Stock MIDI FX · " + ctx.descriptor.category.rawValue.capitalized,
                   status: status, lamp: lamp, trailing: trailing)
            .frame(height: 58)
    }
}

extension MidiFaceHeader where Trailing == EmptyView {
    init(status: String, lamp: Bool? = nil) {
        self.init(status: status, lamp: lamp) { EmptyView() }
    }
}

/// A step parameter as keys, the picked one lit (`rows` > 1 wraps them evenly).
struct MidiKeys: View {
    @EnvironmentObject var ctx: MidiFaceContext
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let id: ParameterID
    var height: CGFloat = 44
    var fontSize: CGFloat = 13
    var rows = 1

    var body: some View {
        let spec = ctx.spec(id)
        let picked = ctx.index(id)
        let names = spec.stepNames
        let perRow = max(1, Int((Double(names.count) / Double(max(rows, 1))).rounded(.up)))
        VStack(spacing: 8) {
            ForEach(0..<max(rows, 1), id: \.self) { r in
                HStack(spacing: 8) {
                    ForEach(Array(names.indices.dropFirst(r * perRow).prefix(perRow)), id: \.self) { i in
                        key(names[i], i, picked: picked, spec: spec)
                    }
                    if r == rows - 1 && rows > 1 {
                        // The last row keeps the others' key width.
                        ForEach(0..<(perRow * rows - names.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: height) }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func key(_ name: String, _ i: Int, picked: Int, spec: ParameterSpec) -> some View {
        Button {
            guard i != picked else { return }
            ctx.set(id, Double(i))
        } label: {
            Text(name)
                .font(.system(size: fontSize, weight: .heavy))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .faceKey(on: i == picked, accent: accent)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(spec.label) \(name)")
        .accessibilityAddTraits(i == picked ? .isSelected : [])
    }
}

/// An on / off parameter as a latching key with its lamp.
struct MidiLatch: View {
    @EnvironmentObject var ctx: MidiFaceContext
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let id: ParameterID
    var title: String?
    var width: CGFloat = 96
    var height: CGFloat = 34

    var body: some View {
        let on = ctx.on(id)
        Button { ctx.set(id, on ? 0 : 1) } label: {
            HStack(spacing: 7) {
                KitFaceLamp(on: on, size: 7)
                Text(title ?? ctx.spec(id).label)
                    .font(.system(size: 12, weight: .heavy))
                    .kerning(1.2)
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(width: width, height: height)
            .faceKey(on: on, accent: accent)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title ?? ctx.spec(id).label)
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// A continuous parameter on the kit's virtual knob (up / down, Shift = fine, double-tap = default).
struct MidiKnob: View {
    @EnvironmentObject var ctx: MidiFaceContext
    let id: ParameterID
    var size: CGFloat = 70
    var label: String?
    var format: FaceFormat = .auto
    var dim = false

    var body: some View {
        let ctx = self.ctx, id = self.id
        let spec = ctx.spec(id), value = ctx.value(id)
        let parts = format.parts(value, spec)
        FaceValueKnob(normalized: spec.normalized(value), value: parts.value, unit: parts.unit, label: label ?? spec.label,
                      size: size, top: true, labelSize: 10.5,
                      origin: VirtualKnobStyle.origin(minimum: spec.minimum, maximum: spec.maximum, defaultNormalized: spec.normalized(spec.defaultValue)),
                      defaultNormalized: spec.normalized(spec.defaultValue), accessibilityValue: spec.formatted(value),
                      onBegin: { ctx.begin() },
                      onChange: { ctx.change(id, spec.denormalized($0)) },
                      onEnd: { ctx.end(id) })
            .opacity(dim ? 0.45 : 1)
            .frame(maxWidth: .infinity)
    }
}

// MARK: Live screen

/// What a live screen draws.
enum MidiTrace {
    /// Notes as bars on a scrolling pitch lane: input ghosts, output lit, a ring on every new note.
    case notes
    /// Each note's velocity as a stem: input ghosts, output lit.
    case velocity
    /// A controller as a moving waveform: `input` / `output` give an event's 0–127 value when it
    /// is the controller to draw, else nil.
    case controller(input: (MidiActivity.Event) -> Int?, output: (MidiActivity.Event) -> Int?)
}

/// The LIVE screen: what went in and came out over the last four seconds, newest at the right.
struct MidiLiveScreen: View {
    @EnvironmentObject var ctx: MidiFaceContext
    @Environment(\.faceAccent) private var accent
    let trace: MidiTrace
    var caption = "LIVE"
    var hint = "PLAY THE SONG OR HOLD NOTES"
    @State var range = MidiLaneRange()

    var body: some View {
        let feed = ctx.feed, trace = self.trace, accent = self.accent, range = self.range
        let reduce = UIAccessibility.isReduceMotionEnabled
        RestingTimeline(settle: MidiStockFaces.window, moving: { feed.moving() }) { _ in
            let frame = MidiFrame(feed.source)
            FaceScreen(glow: frame.glow(trace)) {
                ZStack {
                    Canvas { gc, size in
                        MidiTraceDraw(frame: frame, accent: accent, reduce: reduce).draw(trace, gc, size, range: range)
                    }
                    .padding(EdgeInsets(top: 30, leading: 10, bottom: 10, trailing: 10))
                    FaceScreenCaption(left: caption, right: frame.readout(trace))
                    if frame.isEmpty {
                        Text(hint)
                            .font(.system(size: 12, weight: .heavy))
                            .kerning(1.4)
                            .foregroundStyle(FaceGlass.ink.opacity(0.45))
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Live: what goes in and comes out")
    }
}

/// One picture's worth of activity.
struct MidiFrame {
    let events: [MidiActivity.Event]
    let now: Int64
    let rate: Double
    let heldOut: [Int]
    let heldIn: [Int]

    init(_ a: MidiActivity?) {
        events = a?.recent(seconds: MidiStockFaces.window) ?? []
        now = a?.now ?? 0
        rate = a?.sampleRate ?? 48_000
        heldOut = a?.heldPitches(out: true) ?? []
        heldIn = a?.heldPitches(out: false) ?? []
    }

    var isEmpty: Bool { events.isEmpty && heldOut.isEmpty && heldIn.isEmpty }
    /// Seconds since `frame`.
    func age(_ frame: Int64) -> Double { Double(now - frame) / rate }

    /// The backlight: bright for a moment after each new output note, or with the controller's value.
    func glow(_ trace: MidiTrace) -> Float {
        switch trace {
        case .controller(_, let output):
            guard let last = events.last(where: { $0.out && output($0) != nil }), let v = output(last) else { return 0 }
            return Float(v) / 127 * 0.8
        default:
            var g: Double = heldOut.isEmpty ? 0 : 0.25
            for e in events.reversed() where e.out && e.isNoteOn {
                let a = age(e.frame)
                if a > 0.4 { break }
                g = max(g, (1 - a / 0.4) * Double(e.data2) / 127)
            }
            return Float(g)
        }
    }

    /// The caption's right side.
    func readout(_ trace: MidiTrace) -> String? {
        switch trace {
        case .controller(_, let output):
            guard let last = events.last(where: { $0.out && output($0) != nil }), let v = output(last) else { return nil }
            return "OUT \(v)"
        case .velocity:
            guard let last = events.last(where: { $0.out && $0.isNoteOn }) else { return nil }
            return "VEL \(last.data2)"
        case .notes:
            guard !heldOut.isEmpty else { return nil }
            return heldOut.prefix(6).map { NoteName.of($0) }.joined(separator: " ")
        }
    }
}

/// The pitch lane's range, eased toward the notes in view so the lane glides instead of jumping.
final class MidiLaneRange {
    var low: Double = 48
    var high: Double = 72

    func follow(_ pitches: [Int]) {
        guard let lo = pitches.min(), let hi = pitches.max() else { return }
        var wantLow = Double(lo) - 2, wantHigh = Double(hi) + 2
        if wantHigh - wantLow < 24 {
            let mid = (wantLow + wantHigh) / 2
            wantLow = mid - 12; wantHigh = mid + 12
        }
        low += (wantLow - low) * 0.18
        high += (wantHigh - high) * 0.18
    }
}

/// Draws one trace on the glass.
struct MidiTraceDraw {
    let frame: MidiFrame
    let accent: Color
    let reduce: Bool
    /// How long a new note's ring blooms.
    static let bloomSeconds: Double = 0.35

    func draw(_ trace: MidiTrace, _ gc: GraphicsContext, _ size: CGSize, range: MidiLaneRange) {
        grid(gc, size)
        switch trace {
        case .notes: notes(gc, size, range: range)
        case .velocity: velocity(gc, size)
        case .controller(let input, let output): controller(gc, size, input: input, output: output)
        }
        // NOW: the right edge, where events arrive.
        var now = Path()
        now.move(to: CGPoint(x: size.width - 1, y: 0)); now.addLine(to: CGPoint(x: size.width - 1, y: size.height))
        gc.stroke(now, with: .color(accent.opacity(0.25)), lineWidth: 5)
        gc.stroke(now, with: .color(accent.opacity(0.8)), lineWidth: 1)
    }

    func x(_ f: Int64, _ size: CGSize) -> CGFloat {
        size.width * CGFloat(1 - frame.age(f) / MidiStockFaces.window)
    }

    /// Half-second lines that move with time, so the glass scrolls even between events.
    private func grid(_ gc: GraphicsContext, _ size: CGSize) {
        let step = Int64(frame.rate / 2)
        guard step > 0 else { return }
        var f = frame.now - frame.now % step
        var lines = Path(), beats = Path()
        while frame.age(f) <= MidiStockFaces.window {
            let gx = x(f, size)
            if (f / step) % 2 == 0 { beats.move(to: CGPoint(x: gx, y: 0)); beats.addLine(to: CGPoint(x: gx, y: size.height)) }
            else { lines.move(to: CGPoint(x: gx, y: 0)); lines.addLine(to: CGPoint(x: gx, y: size.height)) }
            f -= step
        }
        gc.stroke(lines, with: .color(FaceGlass.ink.opacity(0.06)), lineWidth: 1)
        gc.stroke(beats, with: .color(FaceGlass.ink.opacity(0.12)), lineWidth: 1)
    }

    private struct Span { let pitch: Int; let start: Int64; let end: Int64; let velocity: UInt8; let out: Bool; let open: Bool }

    /// Note-on to note-off pairs (the ones still held run to now; held notes that started before
    /// the window start at its left edge).
    private func spans() -> [Span] {
        var open = [Int: (Int64, UInt8)]()           // key: pitch + 128 × out
        var out: [Span] = []
        for e in frame.events where e.kind == 0x80 || e.kind == 0x90 {
            let key = Int(e.data1) + (e.out ? 128 : 0)
            if e.isNoteOn {
                if let o = open[key] { out.append(Span(pitch: Int(e.data1), start: o.0, end: e.frame, velocity: o.1, out: e.out, open: false)) }
                open[key] = (e.frame, e.data2)
            } else if let o = open.removeValue(forKey: key) {
                out.append(Span(pitch: Int(e.data1), start: o.0, end: e.frame, velocity: o.1, out: e.out, open: false))
            }
        }
        let windowStart = frame.now - Int64(MidiStockFaces.window * frame.rate)
        for p in frame.heldOut where open[p + 128] == nil { open[p + 128] = (windowStart, 100) }
        for p in frame.heldIn where open[p] == nil { open[p] = (windowStart, 100) }
        for (key, o) in open {
            let isOut = key >= 128, pitch = key % 128
            let held = isOut ? frame.heldOut.contains(pitch) : frame.heldIn.contains(pitch)
            out.append(Span(pitch: pitch, start: o.0, end: held ? frame.now : o.0 + Int64(frame.rate * 0.05), velocity: o.1, out: isOut, open: held))
        }
        return out
    }

    private func notes(_ gc: GraphicsContext, _ size: CGSize, range: MidiLaneRange) {
        let all = spans()
        range.follow(all.map(\.pitch))
        let lanes = max(range.high - range.low, 1)
        let laneH = size.height / CGFloat(lanes)
        let barH = max(3, min(14, laneH * 0.8))
        func y(_ p: Int) -> CGFloat { size.height * CGFloat(1 - (Double(p) - range.low) / lanes) - barH / 2 }
        // C lines on the lane.
        var cs = Path()
        for c in stride(from: 0, through: 120, by: 12) where Double(c) > range.low && Double(c) < range.high {
            let cy = y(c) + barH / 2
            cs.move(to: CGPoint(x: 0, y: cy)); cs.addLine(to: CGPoint(x: size.width, y: cy))
        }
        gc.stroke(cs, with: .color(FaceGlass.ink.opacity(0.1)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
        // Input: ghosts under the output.
        for s in all where !s.out {
            let r = CGRect(x: x(s.start, size), y: y(s.pitch), width: max(3, x(s.end, size) - x(s.start, size)), height: barH)
            let path = Path(roundedRect: r, cornerRadius: barH / 3)
            gc.fill(path, with: .color(FaceGlass.ink.opacity(0.07)))
            gc.stroke(path, with: .color(FaceGlass.ink.opacity(0.38)), lineWidth: 1)
        }
        // Output: lit, brighter with velocity, a glow round each bar.
        for s in all where s.out {
            let r = CGRect(x: x(s.start, size), y: y(s.pitch), width: max(3, x(s.end, size) - x(s.start, size)), height: barH)
            let path = Path(roundedRect: r, cornerRadius: barH / 3)
            let v = 0.35 + 0.65 * Double(s.velocity) / 127
            gc.stroke(path, with: .color(accent.opacity(0.22 * v)), lineWidth: 6)
            gc.fill(path, with: .color(accent.opacity(v)))
            if s.open {
                let head = CGRect(x: r.maxX - 3, y: r.minY - 1, width: 4, height: r.height + 2)
                gc.fill(Path(roundedRect: head, cornerRadius: 2), with: .color(.white.opacity(0.85)))
            }
            bloom(gc, at: CGPoint(x: r.minX, y: r.midY), started: s.start, scale: v)
        }
    }

    private func velocity(_ gc: GraphicsContext, _ size: CGSize) {
        func y(_ v: UInt8) -> CGFloat { size.height * CGFloat(1 - Double(v) / 127) }
        var guide = Path()
        for v in [32, 64, 96] as [UInt8] { guide.move(to: CGPoint(x: 0, y: y(v))); guide.addLine(to: CGPoint(x: size.width, y: y(v))) }
        gc.stroke(guide, with: .color(FaceGlass.ink.opacity(0.1)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
        for e in frame.events where e.isNoteOn && !e.out {
            let ex = x(e.frame, size)
            var stem = Path(); stem.move(to: CGPoint(x: ex, y: size.height)); stem.addLine(to: CGPoint(x: ex, y: y(e.data2)))
            gc.stroke(stem, with: .color(FaceGlass.ink.opacity(0.3)), lineWidth: 2)
            gc.stroke(Path(ellipseIn: CGRect(x: ex - 3, y: y(e.data2) - 3, width: 6, height: 6)), with: .color(FaceGlass.ink.opacity(0.5)), lineWidth: 1)
        }
        for e in frame.events where e.isNoteOn && e.out {
            let ex = x(e.frame, size), top = y(e.data2)
            var stem = Path(); stem.move(to: CGPoint(x: ex, y: size.height)); stem.addLine(to: CGPoint(x: ex, y: top))
            gc.stroke(stem, with: .color(accent.opacity(0.25)), lineWidth: 7)
            gc.stroke(stem, with: .color(accent), lineWidth: 2.5)
            gc.fill(Path(ellipseIn: CGRect(x: ex - 4, y: top - 4, width: 8, height: 8)), with: .color(accent))
            bloom(gc, at: CGPoint(x: ex, y: top), started: e.frame, scale: 1)
        }
    }

    private func controller(_ gc: GraphicsContext, _ size: CGSize, input: (MidiActivity.Event) -> Int?, output: (MidiActivity.Event) -> Int?) {
        func y(_ v: Int) -> CGFloat { size.height * CGFloat(1 - Double(v) / 127) }
        var guide = Path()
        for v in [32, 64, 96] { guide.move(to: CGPoint(x: 0, y: y(v))); guide.addLine(to: CGPoint(x: size.width, y: y(v))) }
        gc.stroke(guide, with: .color(FaceGlass.ink.opacity(0.1)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
        if let line = wave(size, pick: input, y: y) {
            gc.stroke(line.path, with: .color(FaceGlass.ink.opacity(0.4)), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [5, 3]))
        }
        if let line = wave(size, pick: output, y: y) {
            var area = line.path
            area.addLine(to: CGPoint(x: size.width, y: size.height)); area.addLine(to: CGPoint(x: line.startX, y: size.height)); area.closeSubpath()
            gc.fill(area, with: .linearGradient(Gradient(colors: [accent.opacity(0.45), accent.opacity(0.02)]),
                                                startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: size.height)))
            gc.stroke(line.path, with: .color(accent.opacity(0.3)), style: StrokeStyle(lineWidth: 7, lineJoin: .round))
            gc.stroke(line.path, with: .color(accent), style: StrokeStyle(lineWidth: 2.2, lineJoin: .round))
            let head = CGPoint(x: size.width - 1, y: line.lastY)
            gc.fill(Path(ellipseIn: CGRect(x: head.x - 5, y: head.y - 5, width: 10, height: 10)), with: .color(accent))
            gc.fill(Path(ellipseIn: CGRect(x: head.x - 2, y: head.y - 2, width: 4, height: 4)), with: .color(.white))
        }
    }

    /// A held-value line through every value the controller took (it holds between events and
    /// runs to now).
    private func wave(_ size: CGSize, pick: (MidiActivity.Event) -> Int?, y: (Int) -> CGFloat) -> (path: Path, startX: CGFloat, lastY: CGFloat)? {
        var path = Path()
        var lastY: CGFloat?
        var startX: CGFloat = 0
        for e in frame.events {
            guard let v = pick(e) else { continue }
            let ex = max(0, x(e.frame, size)), ey = y(v)
            if let ly = lastY {
                path.addLine(to: CGPoint(x: ex, y: ly))
                path.addLine(to: CGPoint(x: ex, y: ey))
            } else {
                startX = ex
                path.move(to: CGPoint(x: ex, y: ey))
            }
            lastY = ey
        }
        guard let ly = lastY else { return nil }
        path.addLine(to: CGPoint(x: size.width, y: ly))
        return (path, startX, ly)
    }

    /// A ring that grows and fades from a new note.
    private func bloom(_ gc: GraphicsContext, at p: CGPoint, started: Int64, scale: Double) {
        guard !reduce else { return }
        let a = frame.age(started)
        guard a >= 0 && a < MidiTraceDraw.bloomSeconds else { return }
        let t = a / MidiTraceDraw.bloomSeconds
        let r = CGFloat(4 + 22 * t * scale)
        gc.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                  with: .color(accent.opacity((1 - t) * 0.9)), lineWidth: CGFloat(2.5 * (1 - t) + 0.5))
    }
}

// MARK: Keyboard

/// A keyboard from `low` for `octaves`: keys in `preview` tinted with the accent, keys in `marks`
/// dotted (a scale), and live: keys sounding at the output lit, keys held at the input outlined.
struct MidiKeyboard: View {
    @EnvironmentObject var ctx: MidiFaceContext
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    var low = 36
    var octaves = 4
    var preview: Set<Int> = []
    var marks: Set<Int> = []

    private static let black: Set<Int> = [1, 3, 6, 8, 10]

    var body: some View {
        let feed = ctx.feed, accent = self.accent, low = self.low, octaves = self.octaves, preview = self.preview, marks = self.marks
        let white = palette.textPrimary.opacity(0.08), blackFill = palette.textPrimary.opacity(0.55), ink = palette.textPrimary
        RestingTimeline(settle: 0.3, moving: { feed.moving() }) { _ in
            let source = feed.source
            Canvas { gc, size in
                let whites = (0..<(octaves * 12)).filter { !MidiKeyboard.black.contains($0 % 12) }
                let w = size.width / CGFloat(whites.count)
                var rects: [Int: CGRect] = [:]
                for (i, k) in whites.enumerated() { rects[low + k] = CGRect(x: CGFloat(i) * w, y: 0, width: w, height: size.height) }
                for k in 0..<(octaves * 12) where MidiKeyboard.black.contains(k % 12) {
                    let left = rects[low + k - 1]!
                    rects[low + k] = CGRect(x: left.maxX - w * 0.32, y: 0, width: w * 0.64, height: size.height * 0.6)
                }
                func draw(_ pitch: Int, isBlack: Bool) {
                    guard let r = rects[pitch] else { return }
                    let shape = Path(roundedRect: r.insetBy(dx: isBlack ? 0 : 1.5, dy: 0), cornerRadius: 4)
                    let out = source?.isHeld(pitch, out: true) ?? false
                    let held = source?.isHeld(pitch, out: false) ?? false
                    gc.fill(shape, with: .color(isBlack ? blackFill : white))
                    if preview.contains(pitch) { gc.fill(shape, with: .color(accent.opacity(0.35))) }
                    if out {
                        gc.stroke(shape, with: .color(accent.opacity(0.35)), lineWidth: 6)
                        gc.fill(shape, with: .color(accent))
                    }
                    if held { gc.stroke(shape, with: .color(accent), lineWidth: 2.5) }
                    if marks.contains(pitch % 12) {
                        let d: CGFloat = 6
                        gc.fill(Path(ellipseIn: CGRect(x: r.midX - d / 2, y: r.maxY - d - 6, width: d, height: d)),
                                with: .color(out ? Color.white : accent))
                    }
                }
                for p in rects.keys.sorted() where !MidiKeyboard.black.contains((p - low) % 12) { draw(p, isBlack: false) }
                for p in rects.keys.sorted() where MidiKeyboard.black.contains((p - low) % 12) { draw(p, isBlack: true) }
                for o in 0..<octaves {
                    guard let r = rects[low + o * 12] else { continue }
                    gc.draw(Text(NoteName.of(low + o * 12)).font(.system(size: 10, weight: .bold)).foregroundColor(ink.opacity(0.6)),
                            at: CGPoint(x: r.midX, y: r.maxY - (marks.isEmpty ? 10 : 22)))
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Keyboard: the notes sounding")
    }
}
