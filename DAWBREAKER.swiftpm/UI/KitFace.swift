// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers

// MARK: - The kit plug-ins' face (soft / neumorphic)
//
// Every kit instrument and effect (Stock/Kit) draws this face. It follows the shell's look
// rather than the dark plug-in face palette: the window's surface colour, soft raised
// section plates lit from the upper left, an inset well for the plug-in's own display, soft
// keys that press in when on, and virtual knobs (VirtualKnob + KnobTurn: up / down only,
// Shift = fine, double-tap = default). Top to bottom:
//
//   [ NAME ]  subtitle                                  status   [ IMPORT ]
//   ┌ the plug-in's display (curve, taps, pad, sample) in an inset well ┐
//   [ SECTION ]  [ SECTION ]  [ SECTION ] …   (wrapping rows of raised plates)
//
// Nothing sits over anything else: every soft surface is the background of its own frame.
// One knob turn is one undo step (KitModel.beginGesture / endGesture). Automated controls
// show the value the audio is running with.

/// Automated values, polled while the face is open.
final class KitFaceLive: ObservableObject {
    @Published private(set) var automated: [Double] = []
    func take(_ a: [Double]) {
        let any = a.contains { !$0.isNaN }
        let v = any ? a : []
        let same = v.count == automated.count && zip(v, automated).allSatisfy { ($0.isNaN && $1.isNaN) || $0 == $1 }
        if !same { automated = v }
    }
}

struct KitFace: View {
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @ObservedObject private var model: KitModel
    @StateObject private var live = KitFaceLive()
    @State private var importing = false
    @State private var dropTargeted = false
    private let tick = Timer.publish(every: 1.0 / 15.0, on: .main, in: .common).autoconnect()

    init(instance: KitInstance) {
        self.instance = instance
        _model = ObservedObject(wrappedValue: instance.model)
    }

    private var d: KitDefinition { instance.definition }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                header
                if let display = d.display {
                    display.make(instance)
                        .frame(maxWidth: .infinity)
                        .frame(height: display.height)
                        .padding(8)
                        .neuInset(palette.well, corner: 12)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .onDrop(of: DragPayload.types, isTargeted: $dropTargeted) { providers in
                            guard d.takesAudio else { return false }
                            return DragPayload.load(from: providers) { payload in
                                guard payload.kind == .sample else { return }
                                for url in payload.sounds.prefix(d.importLimit) { _ = payload.withScope { instance.importAudio(url) } }
                            }
                        }
                }
                if d.keyboard {
                    KitPlayKeys(instance: instance)
                        .frame(height: 74)
                        .padding(8)
                        .neuInset(palette.well, corner: 12)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                KitFlow(spacing: 12) {
                    ForEach(Array(d.sections.enumerated()), id: \.offset) { _, section in
                        KitSectionPlate(section: section, instance: instance, model: model, automated: live.automated)
                    }
                }
            }
            .padding(16)
        }
        .stillWhileKnobsTurn()
        .background(palette.panel)
        .environment(\.pluginFace, false)          // follows the shell's soft theme
        .onReceive(tick) { _ in live.take(instance.mailbox.automatedNow()) }
        .onDisappear { model.endGesture() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: d.importLimit > 1) { result in
            if case .success(let urls) = result {
                FileLoading.whenLocal(Array(urls.prefix(d.importLimit)), bookmark: nil) { ready in
                    for url in ready { instance.importAudio(url) }
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(d.name)
                .font(.system(size: 17, weight: .heavy, design: .rounded))
                .kerning(1.6)
                .foregroundStyle(d.accent)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .neuRaised(palette.panel, corner: 10)
            Text(d.subtitle.uppercased())
                .font(Hardware.label(9))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(2)
            Spacer(minLength: 8)
            if let status = model.status {
                Text(status)
                    .font(Hardware.readout(10))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .neuInset(palette.well, corner: 8, depth: 1.5)
            }
            if d.takesAudio {
                Button { importing = true } label: {
                    Text("IMPORT AUDIO")
                        .font(Hardware.label(10))
                        .foregroundStyle(palette.textPrimary)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .neuKey(on: false, fill: palette.panel, onFill: palette.well, corner: 8)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// One raised plate: its title and its controls in a row.
private struct KitSectionPlate: View {
    @PaletteWatch() private var palette: ColorPalette
    let section: KitSection
    let instance: KitInstance
    @ObservedObject var model: KitModel
    let automated: [Double]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(section.title)
                .font(Hardware.label(9))
                .kerning(1.2)
                .foregroundStyle(palette.textSecondary)
            HStack(alignment: .top, spacing: 10) {
                ForEach(Array(section.controls.enumerated()), id: \.offset) { _, c in
                    control(c)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .neuRaised(palette.panel, corner: 12, depth: Neu.panelDepth)
    }

    private func shown(_ id: String) -> Double {
        let i = instance.definition.i(id)
        if i < automated.count, !automated[i].isNaN { return automated[i] }
        return model.values[i]
    }

    @ViewBuilder private func control(_ c: KitControl) -> some View {
        switch c {
        case .knob(let id): KitKnob(id: id, big: false, instance: instance, value: shown(id))
        case .big(let id): KitKnob(id: id, big: true, instance: instance, value: shown(id))
        case .stepKnob(let id): KitKnob(id: id, big: false, instance: instance, value: shown(id))
        case .keys(let id): KitKeys(id: id, instance: instance, value: shown(id))
        case .toggle(let id): KitToggle(id: id, instance: instance, value: shown(id))
        }
    }
}

/// A parameter on a virtual knob.
struct KitKnob: View {
    @PaletteWatch() private var palette: ColorPalette
    let id: String
    var big = false
    let instance: KitInstance
    let value: Double

    var body: some View {
        let spec = instance.definition.spec(id)!
        let model = instance.model
        let steps = spec.isSwitch && !spec.stepNames.isEmpty ? spec.stepNames.count : nil
        VirtualKnob(normalized: spec.normalized(value),
                    onChange: { model.set(id, spec.denormalized($0)) },
                    label: spec.label, valueText: spec.formatted(value), name: spec.label,
                    cap: palette.control, fill: instance.definition.accent,
                    diameter: big ? 52 : 38,
                    origin: VirtualKnobStyle.origin(minimum: spec.minimum, maximum: spec.maximum, defaultNormalized: spec.normalized(spec.defaultValue)),
                    ticks: VirtualKnobStyle.tickCount(steps: steps),
                    defaultNormalized: spec.normalized(spec.defaultValue),
                    onBegin: { model.beginGesture() }, onEnd: { model.endGesture() })
            .frame(minWidth: big ? 70 : 58)
    }
}

/// A step parameter as a row of soft keys.
private struct KitKeys: View {
    @PaletteWatch() private var palette: ColorPalette
    let id: String
    let instance: KitInstance
    let value: Double

    var body: some View {
        let spec = instance.definition.spec(id)!
        let current = Int(value.rounded())
        VStack(alignment: .leading, spacing: 5) {
            Text(spec.label).font(Hardware.label(8)).foregroundStyle(palette.textSecondary)
            HStack(spacing: 6) {
                ForEach(Array(spec.stepNames.enumerated()), id: \.offset) { i, name in
                    Button { instance.model.set(id, Double(i)) } label: {
                        Text(name)
                            .font(Hardware.label(9))
                            .foregroundStyle(i == current ? instance.definition.accent : palette.textPrimary)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .frame(minWidth: 34, minHeight: 26)
                            .neuKey(on: i == current, fill: palette.panel, onFill: palette.well, corner: 7)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(spec.label) \(name)")
                    .accessibilityAddTraits(i == current ? .isSelected : [])
                }
            }
        }
    }
}

/// An on / off parameter as one soft key.
private struct KitToggle: View {
    @PaletteWatch() private var palette: ColorPalette
    let id: String
    let instance: KitInstance
    let value: Double

    var body: some View {
        let spec = instance.definition.spec(id)!
        let on = value >= 0.5
        Button { instance.model.set(id, on ? 0 : 1) } label: {
            VStack(spacing: 4) {
                Circle().fill(on ? instance.definition.accent : palette.textDisabled).frame(width: 6, height: 6)
                Text(spec.label).font(Hardware.label(9)).foregroundStyle(palette.textPrimary).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 52, minHeight: 44)
            .neuKey(on: on, fill: palette.panel, onFill: palette.well, corner: 8)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spec.label)
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// Wrapping rows (the section plates): each row as wide as fits, left aligned.
struct KitFlow: Layout {
    var spacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 1000
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowH = max(rowH, size.height)
        }
        return CGSize(width: min(width, maxX), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowH = max(rowH, size.height)
        }
    }
}

// MARK: - Soft keyboard

/// Two octaves of soft keys to play an instrument from its face (‹ › move the octave). A key
/// pressed in sends a note on; lifting the finger (or sliding off) sends the note off.
struct KitPlayKeys: View {
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @State private var octave = 3                 // C3 = 60
    @State private var held: Int? = nil

    private var first: Int { (octave + 2) * 12 }
    private static let whiteSteps = [0, 2, 4, 5, 7, 9, 11]
    private static let blackSteps: [(step: Int, after: Int)] = [(1, 0), (3, 1), (6, 3), (8, 4), (10, 5)]

    var body: some View {
        HStack(spacing: 8) {
            VStack(spacing: 6) {
                octaveKey("‹", -1)
                Text("C\(octave)").font(Hardware.readout(10)).foregroundStyle(palette.textPrimary)
                octaveKey("›", 1)
            }
            .frame(width: 40)
            GeometryReader { g in
                let whites = 14
                let w = g.size.width / CGFloat(whites)
                ZStack(alignment: .topLeading) {
                    ForEach(0..<whites, id: \.self) { i in
                        let note = first + (i / 7) * 12 + KitPlayKeys.whiteSteps[i % 7]
                        Text(i % 7 == 0 ? "C\(octave + i / 7)" : " ")
                            .font(Hardware.label(8))
                            .foregroundStyle(palette.textSecondary)
                            .padding(.bottom, 4)
                            .frame(width: w - 3, height: g.size.height, alignment: .bottom)
                            .neuKey(on: held == note, fill: palette.control, onFill: palette.well, corner: 6, depth: 1.5)
                            .offset(x: CGFloat(i) * w)
                    }
                    ForEach(0..<10, id: \.self) { k in
                        let b = KitPlayKeys.blackSteps[k % 5]
                        let note = first + (k / 5) * 12 + b.step
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(held == note ? instance.definition.accent : palette.textPrimary.opacity(0.78))
                            .frame(width: w * 0.6, height: g.size.height * 0.58)
                            .offset(x: CGFloat((k / 5) * 7 + b.after + 1) * w - w * 0.3 - 1.5)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { gs in
                        let n = note(at: gs.location, size: g.size)
                        guard n != held else { return }
                        if let h = held { instance.noteOff(h) }
                        held = n
                        if let n { instance.noteOn(n, velocity: 100) }
                    }
                    .onEnded { _ in
                        if let h = held { instance.noteOff(h) }
                        held = nil
                    })
                .accessibilityLabel("Keyboard")
            }
        }
        .onDisappear { if let h = held { instance.noteOff(h) }; held = nil }
    }

    /// The key under a point (black keys first, they sit on top).
    private func note(at p: CGPoint, size: CGSize) -> Int? {
        guard p.x >= 0, p.y >= 0, p.x < size.width, p.y < size.height else { return nil }
        let w = size.width / 14
        if p.y < size.height * 0.58 {
            for k in 0..<10 {
                let b = KitPlayKeys.blackSteps[k % 5]
                let x = CGFloat((k / 5) * 7 + b.after + 1) * w - w * 0.3
                if p.x >= x && p.x < x + w * 0.6 { return first + (k / 5) * 12 + b.step }
            }
        }
        let i = min(13, Int(p.x / w))
        return first + (i / 7) * 12 + KitPlayKeys.whiteSteps[i % 7]
    }

    private func octaveKey(_ label: String, _ step: Int) -> some View {
        Button {
            if let h = held { instance.noteOff(h); held = nil }
            octave = min(max(octave + step, -1), 7)
        } label: {
            Text(label).font(Hardware.label(12)).foregroundStyle(palette.textPrimary)
                .frame(width: 34, height: 22)
                .neuKey(on: false, fill: palette.panel, onFill: palette.well, corner: 6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(step < 0 ? "Octave down" : "Octave up")
    }
}

// MARK: - Shared display pieces

/// Polls a closure on the main thread (displays that follow the sound).
final class KitPoll<T: Equatable>: ObservableObject {
    @Published private(set) var value: T
    private var timer: Timer?
    init(_ initial: T, every: Double = 1.0 / 20.0, _ read: @escaping () -> T) {
        value = initial
        let t = Timer(timeInterval: every, repeats: true) { [weak self] _ in
            let v = read()
            if v != self?.value { self?.value = v }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    deinit { timer?.invalidate() }
}

/// The soft display's grid and labels for a log frequency axis (20 Hz – 20 kHz) and dB range.
struct KitFrequencyGrid: View {
    @PaletteWatch() private var palette: ColorPalette
    var dbRange: Double = 24

    var body: some View {
        Canvas { ctx, size in
            for hz in [50.0, 100, 200, 500, 1000, 2000, 5000, 10000] {
                let x = KitPlot.x(hz, size.width)
                var p = Path(); p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height))
                ctx.stroke(p, with: .color(palette.gridLine), lineWidth: 1)
                let t = hz >= 1000 ? "\(Int(hz / 1000))k" : "\(Int(hz))"
                ctx.draw(Text(t).font(Hardware.label(8)).foregroundColor(palette.textSecondary), at: CGPoint(x: x + 2, y: size.height - 7), anchor: .leading)
            }
            for db in stride(from: -dbRange, through: dbRange, by: dbRange / 2) {
                let y = KitPlot.y(db, size.height, range: dbRange)
                var p = Path(); p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(p, with: .color(db == 0 ? palette.gridLineStrong : palette.gridLine), lineWidth: 1)
            }
        }
        .allowsHitTesting(false)
    }
}

enum KitPlot {
    static func x(_ hz: Double, _ w: CGFloat) -> CGFloat { CGFloat(log(max(hz, 20) / 20) / log(1000)) * w }
    static func hz(_ x: CGFloat, _ w: CGFloat) -> Double { 20 * pow(1000, Double(min(max(x / max(w, 1), 0), 1))) }
    static func y(_ db: Double, _ h: CGFloat, range: Double) -> CGFloat { h / 2 - CGFloat(db / range) * (h / 2 - 6) }
    static func db(_ y: CGFloat, _ h: CGFloat, range: Double) -> Double { Double((h / 2 - y) / max(h / 2 - 6, 1)) * range }
}

/// A live spectrum of the plug-in's output, drawn soft behind a display's curve.
struct KitSpectrumView: View {
    @PaletteWatch() private var palette: ColorPalette
    @StateObject private var poll: KitPoll<[Float]>
    var dbRange: Double = 24

    init(instance: KitInstance, dbRange: Double = 24) {
        self.dbRange = dbRange
        let fft = KitFFT(size: 2048)
        _poll = StateObject(wrappedValue: KitPoll([Float](repeating: -120, count: 96)) { [weak instance] in
            guard let instance else { return [] }
            return instance.mailbox.scope.spectrum(bins: 96, sampleRate: instance.sampleRate, fft: fft).map { ($0 * 2).rounded() / 2 }
        })
    }

    var body: some View {
        Canvas { ctx, size in
            let bins = poll.value
            guard bins.count > 1 else { return }
            var p = Path()
            p.move(to: CGPoint(x: 0, y: size.height))
            for (i, db) in bins.enumerated() {
                let x = CGFloat(i) / CGFloat(bins.count - 1) * size.width
                // −72…0 dBFS across the display's height.
                let y = size.height * CGFloat(min(max(-Double(db) / 72, 0), 1))
                p.addLine(to: CGPoint(x: x, y: y))
            }
            p.addLine(to: CGPoint(x: size.width, y: size.height))
            p.closeSubpath()
            ctx.fill(p, with: .color(palette.textPrimary.opacity(0.08)))
        }
        .allowsHitTesting(false)
    }
}

extension KitDefinition {
    /// How many files one import takes (VAULT maps many, GRAIN takes one).
    var importLimit: Int { takesAudio ? (importsMany ? 128 : 1) : 0 }
}
