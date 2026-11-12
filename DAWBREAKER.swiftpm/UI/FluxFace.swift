// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import Combine

// MARK: - DANGER FLUX: the face
//
// Soft (neumorphic) face on the stock plug-in kit's pieces, with its own magenta accent.
//   Top        DANGER FLUX, the preset browser (‹ name ›, the bank menu, SAVE), BYPASS, the
//              input / output meters, COMPACT / ADVANCED.
//   Generator  CATEGORY, INTENSITY, GENERATE, RANDOMIZE, RESET.
//   Pedalboard the eight pedals in their SLOT order, IN → … → OUT with the flow lit while sound
//              passes; each pedal has its footswitch, lamp and level, and is dragged by its top
//              row (≡) to a new place. COMPACT shows each pedal's main knob and MIX on the pedal;
//              ADVANCED shows every control of the pedal picked, in the panel under the board.
//   Bottom     the five macros, INPUT, DRY/WET and OUTPUT.
// Every value sits in its own fixed place (inside the knob caps); nothing is drawn over
// anything else. Knobs are the kit's virtual knobs (KnobTurn: up / down, Shift = fine,
// double-tap = default). The window scales the face; nothing here takes the trackpad's scroll.

enum FluxFaces {
    @MainActor static func face(_ i: KitInstance) -> AnyView { AnyView(FluxFaceRoot(instance: i)) }

    /// ADVANCED is remembered for the next window (all instances share the choice).
    static let advancedKey = "flux.advanced"
    static let compactCanvas = CGSize(width: 1020, height: 540)
    static let advancedCanvas = CGSize(width: 1020, height: 690)
}

extension FaceAccent {
    static let flux = FaceAccent(light: Color(red: 0.66, green: 0.12, blue: 0.78), dark: Color(red: 0.93, green: 0.33, blue: 1.0))
}

private struct FluxFaceRoot: View {
    let instance: KitInstance
    @State private var advanced: Bool = UserDefaults.standard.object(forKey: FluxFaces.advancedKey) as? Bool ?? true

    var body: some View {
        let design: CGSize = advanced ? FluxFaces.advancedCanvas : FluxFaces.compactCanvas
        InstrumentFaceRoot(instance: instance, accent: .flux, design: design) {
            FluxFace(instance: instance, advanced: $advanced)
        }
        .onChange(of: advanced) { UserDefaults.standard.set($0, forKey: FluxFaces.advancedKey) }
    }
}

// MARK: Meters

/// The levels the face shows, polled 30 times a second (publishes only on change).
private final class FluxMeterPoll: ObservableObject {
    @Published private(set) var input: (Float, Float) = (0, 0)
    @Published private(set) var output: (Float, Float) = (0, 0)
    @Published private(set) var pedal: [Float] = Array(repeating: 0, count: Flux.pedalCount)
    @Published private(set) var wet: [Float] = Array(repeating: 0, count: Flux.pedalCount)
    private weak var instance: KitInstance?
    private var timer: Timer?

    init(_ instance: KitInstance) {
        self.instance = instance
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    deinit { timer?.invalidate() }

    /// A level as a 0…1 meter height (−60 … 0 dB), in 1/40 steps.
    static func height(_ x: Float) -> Float {
        guard x > 0.001 else { return 0 }
        let db = 20 * log10f(x)
        return (min(max((db + 60) / 60, 0), 1) * 40).rounded() / 40
    }

    private func tick() {
        guard let m = instance?.mailbox.meters else { return }
        let i = (Self.height(m[FluxDSP.Meter.inL]), Self.height(m[FluxDSP.Meter.inR]))
        let o = (Self.height(m[FluxDSP.Meter.outL]), Self.height(m[FluxDSP.Meter.outR]))
        let p = (0..<Flux.pedalCount).map { Self.height(m[FluxDSP.Meter.pedal + $0]) }
        let w = (0..<Flux.pedalCount).map { (m[FluxDSP.Meter.wet + $0] * 20).rounded() / 20 }
        if i != input { input = i }
        if o != output { output = o }
        if p != pedal { pedal = p }
        if w != wet { wet = w }
    }
}

/// A thin recessed meter: the level rises from the bottom.
private struct FluxLevelBar: View {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let level: Float
    var width: CGFloat = 5
    var height: CGFloat = 34

    var body: some View {
        let h: CGFloat = height * CGFloat(level)
        ZStack(alignment: .bottom) {
            Capsule().fill(palette.well)
            Capsule().fill(accent).frame(height: max(h, level > 0 ? width : 0))
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}

/// IN L R  |  OUT L R.
private struct FluxIOMeters: View {
    @ObservedObject var meters: FluxMeterPoll

    var body: some View {
        HStack(spacing: 10) {
            pair("IN", meters.input)
            pair("OUT", meters.output)
        }
        .padding(.horizontal, 10)
        .frame(height: 46)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Input and output meters")
    }

    private func pair(_ title: String, _ v: (Float, Float)) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 3) {
                FluxLevelBar(level: v.0)
                FluxLevelBar(level: v.1)
            }
            FaceLabel(title, size: 8.5, secondary: true)
        }
    }
}

// MARK: The face

private struct FluxFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @Binding var advanced: Bool
    @StateObject private var meters: FluxMeterPoll
    @State private var selected = Flux.saturation

    init(instance: KitInstance, advanced: Binding<Bool>) {
        self.instance = instance
        _advanced = advanced
        _meters = StateObject(wrappedValue: FluxMeterPoll(instance))
    }

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FluxTopBar(instance: instance, meters: meters, advanced: $advanced)
            FluxGeneratorRow(instance: instance)
            FluxPedalboard(meters: meters, advanced: advanced, selected: $selected) { pedal in
                selected = pedal
                if !advanced { advanced = true }
            }
            .frame(height: advanced ? 128 : 236)
            if advanced {
                FluxDetail(pedal: selected)
                    .frame(maxHeight: .infinity)
            }
            FluxBottom()
                .frame(height: 150)
        }
    }
}

// MARK: Top bar

private struct FluxTopBar: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @ObservedObject var meters: FluxMeterPoll
    @Binding var advanced: Bool

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 2).fill(accent).frame(width: 4, height: 38)
            VStack(alignment: .leading, spacing: 0) {
                Text("DANGER FLUX")
                    .font(.system(size: 26, weight: .black))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                Text("STEREO MULTI-EFFECT")
                    .font(.system(size: 10, weight: .semibold))
                    .kerning(2.2)
                    .foregroundStyle(palette.textPrimary.opacity(0.8))
                    .lineLimit(1)
            }
            .fixedSize()
            Rectangle().fill(palette.textPrimary.opacity(0.18)).frame(width: 1, height: 34)
            FluxPresetBrowser(instance: instance)
                .frame(maxWidth: .infinity)
            FaceLatch("flux.bypass", title: "BYPASS", width: 92)
            FluxIOMeters(meters: meters)
                .neuInset(palette.well, corner: 8, depth: 1.5)
            FluxViewSwitch(advanced: $advanced)
        }
        .padding(.horizontal, 16)
        .frame(height: 62)
        .frame(maxWidth: .infinity)
        .neuRaised(palette.panel, corner: KitFaceLayout.plateCorner, depth: Neu.panelDepth)
    }
}

/// COMPACT | ADVANCED.
private struct FluxViewSwitch: View {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    @Binding var advanced: Bool

    var body: some View {
        VStack(spacing: 5) {
            key("ADVANCED", on: advanced) { advanced = true }
            key("COMPACT", on: !advanced) { advanced = false }
        }
        .frame(width: 96)
    }

    private func key(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 22, maxHeight: 22)
                .faceKey(on: on, accent: accent, corner: 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title.capitalized) view")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: Preset browser

private struct FluxPresetBrowser: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @State private var users: [PluginPreset] = []
    @State private var saving = false
    @State private var saveName = ""

    var body: some View {
        let title = FluxPresets.title(instance, users: users)
        HStack(spacing: 6) {
            arrow("chevron.left", "Previous preset") { FluxPresets.step(instance, by: -1) }
            Menu { bank } label: {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(palette.textPrimary)
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)
                .neuInset(palette.well, corner: 7, depth: 1.5)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Preset")
            .accessibilityValue(title)
            arrow("chevron.right", "Next preset") { FluxPresets.step(instance, by: 1) }
            Button {
                saveName = FluxPresets.title(instance, users: users)
                saving = true
            } label: {
                Text("SAVE")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.textPrimary)
                    .frame(width: 54, height: 32)
                    .neuRaised(palette.control, corner: 7, depth: 2)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Save preset")
        }
        .onAppear { users = FluxPresets.userPresets() }
        .alert("Save Preset", isPresented: $saving) {
            TextField("Preset name", text: $saveName)
            Button("Save") {
                if FluxPresets.save(instance, name: saveName) { users = FluxPresets.userPresets() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saved presets also appear in Library › Plug-in Presets.")
        }
    }

    @ViewBuilder private var bank: some View {
        ForEach(0..<Flux.categories.count, id: \.self) { c in
            Menu(Flux.categories[c].capitalized) {
                ForEach(FluxGenerator.factory.indices.filter { FluxGenerator.factory[$0].category == c }, id: \.self) { i in
                    Button(FluxGenerator.factory[i].name) { FluxPresets.load(.factory(i), into: instance) }
                }
            }
        }
        if !users.isEmpty {
            Divider()
            Menu("Your Presets") {
                ForEach(users, id: \.id) { p in
                    Button(p.name) { FluxPresets.load(.user(p), into: instance) }
                }
            }
        }
        Divider()
        Button("Refresh Your Presets") { users = FluxPresets.userPresets() }
    }

    private func arrow(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(palette.textPrimary)
                .frame(width: 30, height: 32)
                .neuRaised(palette.control, corner: 6, depth: 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}

// MARK: Generator

private struct FluxGeneratorRow: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance

    var body: some View {
        HStack(spacing: 12) {
            FaceTitle("GENERATOR", size: 13, rule: true)
            FaceLabel("STYLE", size: 9.5, secondary: true)
            FaceMenu("flux.gencat", width: 176) { Flux.categories[min(max($0, 0), Flux.categories.count - 1)] }
            KitFaceKnob("flux.intensity", size: 40, label: "INTENSITY", labelSize: 8.5)
                .frame(width: 70)
            action("GENERATE", solid: true) { FluxPresets.generate(instance) }
            action("RANDOMIZE", solid: false) { FluxPresets.randomize(instance) }
            action("RESET", solid: false) { FluxPresets.reset(instance) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
        .frame(maxWidth: .infinity)
        .neuRaised(palette.panel, corner: KitFaceLayout.plateCorner, depth: Neu.panelDepth)
    }

    private func action(_ title: String, solid: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title)
                .font(.system(size: 11.5, weight: .heavy))
                .kerning(0.6)
                .foregroundStyle(solid ? Color.white : palette.textPrimary)
                .lineLimit(1)
                .frame(width: 112, height: 32)
                .faceKey(on: solid, accent: accent, corner: 8, look: .solid)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title.capitalized)
    }
}

// MARK: Pedalboard

/// Each pedal's knob on its own face in COMPACT.
private enum FluxMainKnob {
    static func id(_ pedal: Int) -> String {
        switch pedal {
        case Flux.saturation: return "flux.sat.drive"
        case Flux.resampler: return "flux.lofi.rate"
        case Flux.tape: return "flux.tape.sat"
        case Flux.chorus: return "flux.chorus.depth"
        case Flux.tremolo: return "flux.trem.depth"
        case Flux.reverse: return "flux.rev.length"
        case Flux.delay: return "flux.delay.feedback"
        default: return "flux.verb.decay"
        }
    }
}

/// How a few knobs write their value (the rest follow their unit).
private enum FluxFormat {
    static func of(_ id: String) -> FaceFormat {
        switch id {
        case "flux.verb.decay": return .seconds
        case "flux.trem.phase": return .units(0, "°")
        case "flux.lofi.bits": return .units(1, "bit")
        case "flux.chorus.voices": return .count("")
        default: return .auto
        }
    }
}

private struct FluxPedalboard: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    @ObservedObject var meters: FluxMeterPoll
    let advanced: Bool
    @Binding var selected: Int
    let open: (Int) -> Void
    @State private var dragSlot: Int? = nil
    @State private var dragX: CGFloat = 0

    private static let arrow: CGFloat = 14
    private static let jack: CGFloat = 30

    var body: some View {
        let order = currentOrder()
        GeometryReader { g in
            let tile = tileWidth(g.size.width)
            let pitch = tile + Self.arrow + 4
            let target = dragTarget(pitch)
            HStack(spacing: 2) {
                jackLabel("IN", lit: meters.input.0 + meters.input.1 > 0)
                ForEach(0..<Flux.pedalCount, id: \.self) { slot in
                    tileView(order, slot, tile: tile, pitch: pitch, target: target)
                    if slot < Flux.pedalCount - 1 {
                        flow(lit: flowLit(order, slot))
                    }
                }
                jackLabel("OUT", lit: meters.output.0 + meters.output.1 > 0)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }

    private func tileWidth(_ width: CGFloat) -> CGFloat {
        let fixed: CGFloat = Self.jack * 2 + Self.arrow * CGFloat(Flux.pedalCount - 1) + 2 * CGFloat(Flux.pedalCount * 2)
        return max((width - fixed) / CGFloat(Flux.pedalCount), 60)
    }

    private func currentOrder() -> [Int] {
        var v = Flux.ix.defaults
        for s in 0..<Flux.pedalCount { v[Flux.slot1 + s] = face.value("flux.slot\(s + 1)") }
        return Flux.order(from: v) ?? Array(0..<Flux.pedalCount)
    }

    /// Where the dragged pedal would land.
    private func dragTarget(_ pitch: CGFloat) -> Int? {
        guard let from = dragSlot else { return nil }
        let to = from + Int((dragX / pitch).rounded())
        return min(max(to, 0), Flux.pedalCount - 1)
    }

    /// How far a pedal steps aside while another is dragged over its place.
    private func shift(_ slot: Int, target: Int?, pitch: CGFloat) -> CGFloat {
        guard let from = dragSlot, let to = target, slot != from else { return 0 }
        if from < to && slot > from && slot <= to { return -pitch }
        if from > to && slot < from && slot >= to { return pitch }
        return 0
    }

    private func flowLit(_ order: [Int], _ slot: Int) -> Bool {
        meters.pedal[order[slot]] > 0 || (meters.input.0 + meters.input.1 > 0 && meters.wet[order[slot]] == 0)
    }

    @ViewBuilder
    private func tileView(_ order: [Int], _ slot: Int, tile: CGFloat, pitch: CGFloat, target: Int?) -> some View {
        let pedal = order[slot]
        let dragging = dragSlot == slot
        let x: CGFloat = dragging ? dragX : shift(slot, target: target, pitch: pitch)
        FluxPedalTile(pedal: pedal, slot: slot, advanced: advanced, selected: advanced && selected == pedal,
                      level: meters.pedal[pedal], wet: meters.wet[pedal], dragging: dragging,
                      onOpen: { open(pedal) },
                      move: { delta in move(order, from: slot, to: slot + delta) },
                      grip: grip(order, slot, pitch: pitch))
            .frame(width: tile)
            .offset(x: x)
            .zIndex(dragging ? 2 : 0)
            .animation(dragging ? nil : .easeOut(duration: 0.18), value: x)
    }

    /// The drag on a pedal's top row: it follows the finger, the others make room; letting go
    /// puts it there (one undo step).
    private func grip(_ order: [Int], _ slot: Int, pitch: CGFloat) -> AnyGesture<Void> {
        AnyGesture(
            DragGesture(minimumDistance: 6)
                .onChanged { g in
                    if dragSlot == nil { dragSlot = slot }
                    dragX = g.translation.width
                }
                .onEnded { _ in
                    let to = dragTarget(pitch) ?? slot
                    dragSlot = nil
                    dragX = 0
                    move(order, from: slot, to: to)
                }
                .map { _ in () }
        )
    }

    private func move(_ order: [Int], from: Int, to: Int) {
        let clamped = min(max(to, 0), Flux.pedalCount - 1)
        guard clamped != from else { return }
        let new = Flux.moved(order, from: from, to: clamped)
        face.model.setMany("pedal order") { v, _ in Flux.setOrder(new, into: &v) }
    }

    private func flow(lit: Bool) -> some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 11, weight: .heavy))
            .foregroundStyle(lit ? accent : palette.textDisabled)
            .frame(width: Self.arrow)
            .accessibilityHidden(true)
    }

    private func jackLabel(_ title: String, lit: Bool) -> some View {
        VStack(spacing: 4) {
            Circle()
                .fill(lit ? accent : palette.textDisabled)
                .frame(width: 8, height: 8)
            Text(title)
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(palette.textSecondary)
        }
        .frame(width: Self.jack)
        .accessibilityHidden(true)
    }
}

private struct FluxPedalTile: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let pedal: Int
    let slot: Int
    let advanced: Bool
    let selected: Bool
    let level: Float
    let wet: Float
    let dragging: Bool
    let onOpen: () -> Void
    let move: (Int) -> Void
    let grip: AnyGesture<Void>

    private var onID: String { Flux.params[Flux.onIndex[pedal]].spec.id.rawValue }
    private var mixID: String { "flux.\(Flux.pedalKeys[pedal]).mix" }

    var body: some View {
        let on = face.on(onID)
        VStack(spacing: 6) {
            header(on: on)
            Button(action: onOpen) {
                Text(Flux.pedalNames[pedal])
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, minHeight: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(Flux.pedalNames[pedal].capitalized) controls")
            if !advanced {
                KitFaceKnob(FluxMainKnob.id(pedal), size: 54, labelSize: 9)
                KitFaceKnob(mixID, size: 40, labelSize: 9)
            }
            Spacer(minLength: 0)
            footswitch(on: on)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(surface(on: on))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(Flux.pedalNames[pedal].capitalized), slot \(slot + 1)")
        .accessibilityAction(named: "Move left") { move(-1) }
        .accessibilityAction(named: "Move right") { move(1) }
    }

    /// Slot number, the drag grip and the lamp.
    private func header(on: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(palette.textSecondary)
            Text("\(slot + 1)")
                .font(.system(size: 10, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(palette.textSecondary)
            Spacer(minLength: 2)
            FluxLevelBar(level: on ? level : 0, width: 4, height: 14)
            Circle()
                .fill(wet > 0 ? accent.opacity(Double(0.35 + 0.65 * min(wet, 1))) : palette.textDisabled)
                .frame(width: 8, height: 8)
        }
        .frame(height: 18)
        .contentShape(Rectangle())
        .gesture(grip)
        .accessibilityHidden(true)
    }

    /// The stomp switch: pressed in and lit when on.
    private func footswitch(on: Bool) -> some View {
        Button { face.tap(onID, on ? 0 : 1) } label: {
            ZStack {
                Color.clear
                    .frame(width: 34, height: 34)
                    .background(NeuCircle(style: on ? .inset : .raised, fill: palette.control, depth: 2))
                Circle()
                    .strokeBorder(on ? accent : palette.textDisabled, lineWidth: 2)
                    .frame(width: 22, height: 22)
            }
            .frame(maxWidth: .infinity, minHeight: 36)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.15), value: on)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Flux.pedalNames[pedal].capitalized)
        .accessibilityValue(on ? "On" : "Off")
    }

    private func surface(on: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return ZStack {
            NeuSurface(style: .raised, fill: palette.panel, corner: 12, depth: dragging ? 4 : Neu.panelDepth)
            shape.strokeBorder(selected ? accent : (on ? accent.opacity(0.35) : Color.clear), lineWidth: selected ? 2 : 1)
        }
    }
}

// MARK: Detail (ADVANCED)

private struct FluxDetail: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    let pedal: Int

    var body: some View {
        let ids = Flux.ids(of: pedal)
        let specs: [ParameterSpec] = ids.map { face.spec($0) }
        let knobs: [String] = ids.indices.filter { isKnob(specs[$0]) }.map { ids[$0] }
        let choices: [String] = ids.indices.filter { !isKnob(specs[$0]) && specs[$0].unit != .toggle }.map { ids[$0] }
        let switches: [String] = ids.indices.filter { specs[$0].unit == .toggle }.map { ids[$0] }
        FacePlate(Flux.pedalNames[pedal], rule: true, line: true, titleSize: 15, padding: 12, fit: false) {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    ForEach(switches, id: \.self) { id in
                        FaceLatch(id, title: id == switches.first ? "ON" : nil, width: 104)
                    }
                    ForEach(choices, id: \.self) { id in
                        FluxChoice(id: id)
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 50)
                HStack(alignment: .top, spacing: 6) {
                    ForEach(knobs, id: \.self) { id in
                        KitFaceKnob(id, size: 66, top: true, format: FluxFormat.of(id), labelSize: 10)
                            .frame(maxWidth: .infinity)
                            .opacity(dimmed(id) ? 0.4 : 1)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func isKnob(_ s: ParameterSpec) -> Bool {
        s.unit != .toggle && (s.stepNames.isEmpty || s.unit != .steps)
    }

    /// A free-time knob while SYNC picks the length (and the other way round) does nothing.
    private func dimmed(_ id: String) -> Bool {
        switch id {
        case "flux.trem.rate": return face.on("flux.trem.sync")
        case "flux.rev.length": return face.on("flux.rev.sync")
        case "flux.delay.timeL", "flux.delay.timeR": return face.on("flux.delay.sync")
        default: return false
        }
    }
}

/// A pedal's choice: keys for a few names, a drop-down for the divisions.
private struct FluxChoice: View {
    @EnvironmentObject private var face: FaceState
    let id: String

    var body: some View {
        let spec = face.spec(id)
        VStack(alignment: .leading, spacing: 3) {
            FaceLabel(spec.label, size: 9, secondary: true)
            if spec.stepNames.count > 5 {
                FaceMenu(id, width: 96) { i in spec.stepNames.indices.contains(i) ? spec.stepNames[i] : "\(i)" }
                    .opacity(divisionIdle ? 0.4 : 1)
            } else {
                FaceKeys(id, height: 28, fontSize: 10)
                    .frame(width: CGFloat(spec.stepNames.count) * 74)
            }
        }
    }

    /// A division while SYNC is off does nothing.
    private var divisionIdle: Bool {
        switch id {
        case "flux.trem.div": return !face.on("flux.trem.sync")
        case "flux.rev.div": return !face.on("flux.rev.sync")
        case "flux.delay.divL", "flux.delay.divR": return !face.on("flux.delay.sync")
        default: return false
        }
    }
}

// MARK: Bottom

private struct FluxBottom: View {
    var body: some View {
        HStack(spacing: KitFaceLayout.gap) {
            FacePlate("CHARACTER", rule: true, titleSize: 14, padding: 10) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(["flux.warmth", "flux.movement", "flux.age", "flux.space", "flux.chaos"], id: \.self) { id in
                        KitFaceKnob(id, size: 72, labelSize: 10.5)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            FacePlate("MASTER", rule: true, titleSize: 14, padding: 10) {
                HStack(alignment: .top, spacing: 8) {
                    KitFaceKnob("flux.input", size: 56, labelSize: 10.5).frame(maxWidth: .infinity)
                    KitFaceKnob("flux.mix", size: 72, labelSize: 10.5).frame(maxWidth: .infinity)
                    KitFaceKnob("flux.output", size: 56, labelSize: 10.5).frame(maxWidth: .infinity)
                }
            }
            .frame(width: 360)
        }
    }
}
