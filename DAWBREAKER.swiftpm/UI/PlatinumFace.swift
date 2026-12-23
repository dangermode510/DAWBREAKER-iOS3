// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import Combine

// MARK: - PLATINUM SYNTH: the face
//
// Laid out after its approved mock-ups: a slim preset bar (Browse / Simple / Advanced, the
// preset with ‹ ›, File, the output meter and level), then
//   Advanced  the SOURCE column (Global, A–D, Morph), the page it picks, the modulation strip
//             (Envelope, LFO, MSEG, Sequencer, Matrix) and the Perform / Arp / Effects strip;
//   Simple    the transform pad, the eight macros, two XY pads and the patch notes;
//   Browse    preset columns (category, subcategory, character), search and the list, over the
//             Simple page's performance controls.
// Every control is a live parameter of the engine (Stock/Kit/PlatinumSynthStock.swift); pages:
// UI/PlatinumFacePages.swift. Where the face sits is kept per instance (`PlatinumFaceState`), so
// closing the window or switching pages never resets it.
//
// Narrow windows (under `PlatinumFaceLayout.compactWidth`) never shrink the controls: the
// Advanced page shows one pane at a time (Source, Filters, Modulation, Perform) in a vertical
// scroll, and the other pages scroll too.
//
// Colours: surfaces and ink from palette roles; the instrument's teal accent marks what is on,
// amber the arpeggiator, rose the effect racks and sends (the mock-ups' three accents).

enum PlatinumStyle {
    static let accent = Color(red: 0.16, green: 0.80, blue: 0.80)
    static let teal = FaceAccent(light: Color(red: 0.04, green: 0.55, blue: 0.56), dark: accent)
    static let amber = FaceAccent(light: Color(red: 0.78, green: 0.50, blue: 0.06), dark: Color(red: 0.98, green: 0.70, blue: 0.24))
    static let rose = FaceAccent(light: Color(red: 0.80, green: 0.20, blue: 0.42), dark: Color(red: 0.96, green: 0.38, blue: 0.58))
}

enum PlatinumFaceLayout {
    /// The Advanced page's canvas (the mock-ups' proportion).
    static let design = CGSize(width: 1180, height: 760)
    /// Narrower than this, panes switch instead of the face scaling down.
    static let compactWidth: CGFloat = 860
    static let gap: CGFloat = 8
    static let corner: CGFloat = 12
}

// MARK: - Where the face is (kept per instance)

final class PlatinumFaceState: ObservableObject {
    enum Page: String, CaseIterable { case browse = "Browse", simple = "Simple", advanced = "Advanced" }
    enum Nav: Hashable { case global, source(Int), morph }
    enum ModTab: String, CaseIterable { case envelope = "Envelope", lfo = "LFO", mseg = "MSEG", sequencer = "Sequencer", matrix = "Matrix" }
    enum Lower: String, CaseIterable { case perform = "Perform", arp = "Arp", effects = "Effects" }
    enum Pane: String, CaseIterable { case source = "Source", filters = "Filters", modulation = "Modulation", perform = "Perform" }

    @Published var page: Page = .advanced
    @Published var nav: Nav = .global
    /// The element page each source shows (index into `Platinum.elements`).
    @Published var element: [Int] = [0, 4, 6, 5]
    @Published var modTab: ModTab = .envelope
    /// Envelope 0 amp, 1 env 2, 2 env 3; LFO 0 LFO 1, 1 LFO 2, 2 global.
    @Published var envelope = 0
    @Published var lfo = 0
    @Published var lower: Lower = .effects
    @Published var rack = 0
    @Published var pane: Pane = .source
    @Published var snapshot = 0
    // Browse
    @Published var category = "All"
    @Published var subcategory = "All"
    @Published var character = "All"
    @Published var collection = "All Collections"
    @Published var search = ""

    static func of(_ inst: KitInstance) -> PlatinumFaceState {
        if let s = inst.cache["ptFace"] as? PlatinumFaceState { return s }
        let s = PlatinumFaceState()
        inst.cache["ptFace"] = s
        return s
    }
}

// MARK: - Root

struct PlatinumFace: View {
    let instance: KitInstance
    @StateObject private var face: FaceState
    @ObservedObject private var where_: PlatinumFaceState
    @PaletteWatch() private var palette: ColorPalette
    private let tick = Timer.publish(every: 1.0 / 15.0, on: .main, in: .common).autoconnect()

    init(instance: KitInstance) {
        self.instance = instance
        _face = StateObject(wrappedValue: FaceState(instance))
        _where_ = ObservedObject(wrappedValue: PlatinumFaceState.of(instance))
    }

    var body: some View {
        GeometryReader { g in
            let compact = g.size.width < PlatinumFaceLayout.compactWidth
            Group {
                if compact {
                    PlatinumCompact(instance: instance, state: where_)
                } else {
                    FaceCanvas(design: PlatinumFaceLayout.design) {
                        PlatinumWide(instance: instance, state: where_)
                            .padding(PlatinumFaceLayout.gap)
                    }
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .environmentObject(face)
        .environment(\.faceAccent, PlatinumStyle.teal.color(palette))
        .environment(\.pluginFace, false)
        .background(StockHybridBackdrop(accent: PlatinumStyle.teal.color(palette)))
        .modifier(SampleDrop(instance: instance))
        .onReceive(tick) { _ in face.pollAutomation() }
        .onDisappear { face.end() }
    }
}

/// The full layout on its design canvas.
private struct PlatinumWide: View {
    let instance: KitInstance
    @ObservedObject var state: PlatinumFaceState

    var body: some View {
        VStack(spacing: PlatinumFaceLayout.gap) {
            PlatinumTopBar(instance: instance, state: state)
                .frame(height: 44)
            switch state.page {
            case .advanced:
                HStack(alignment: .top, spacing: PlatinumFaceLayout.gap) {
                    PlatinumNavColumn(state: state)
                        .frame(width: 78)
                    PlatinumMainPane(instance: instance, state: state)
                }
                .frame(height: 300)
                PlatinumModulationStrip(state: state)
                    .frame(height: 150)
                PlatinumLowerStrip(instance: instance, state: state)
                    .frame(maxHeight: .infinity)
            case .simple:
                PlatinumSimplePage(instance: instance, state: state, notes: true)
                    .frame(maxHeight: .infinity)
            case .browse:
                PlatinumBrowser(instance: instance, state: state)
                    .frame(height: 300)
                PlatinumSimplePage(instance: instance, state: state, notes: false)
                    .frame(maxHeight: .infinity)
            }
            PlatinumFooter(state: state)
                .frame(height: 16)
        }
    }
}

/// Narrow windows: one pane at a time, scrolling, controls at full size.
private struct PlatinumCompact: View {
    let instance: KitInstance
    @ObservedObject var state: PlatinumFaceState

    var body: some View {
        VStack(spacing: PlatinumFaceLayout.gap) {
            PlatinumTopBar(instance: instance, state: state, compact: true)
            if state.page == .advanced {
                PlatinumKeyRow(options: PlatinumFaceState.Pane.allCases.map(\.rawValue),
                               selected: state.pane.rawValue) { state.pane = PlatinumFaceState.Pane(rawValue: $0) ?? .source }
                    .padding(.horizontal, PlatinumFaceLayout.gap)
            }
            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: PlatinumFaceLayout.gap) {
                    switch state.page {
                    case .advanced: advanced
                    case .simple: PlatinumSimplePage(instance: instance, state: state, notes: true, compact: true)
                    case .browse:
                        PlatinumBrowser(instance: instance, state: state, compact: true)
                        PlatinumSimplePage(instance: instance, state: state, notes: false, compact: true)
                    }
                }
                .padding(PlatinumFaceLayout.gap)
            }
            .stillWhileKnobsTurn()
        }
        .padding(.top, PlatinumFaceLayout.gap)
    }

    @ViewBuilder private var advanced: some View {
        switch state.pane {
        case .source:
            PlatinumNavRow(state: state)
            PlatinumMainPane(instance: instance, state: state, compact: true)
        case .filters:
            PlatinumNavRow(state: state)
            PlatinumFiltersPane(instance: instance, state: state)
        case .modulation:
            PlatinumModulationStrip(state: state, compact: true)
        case .perform:
            PlatinumLowerStrip(instance: instance, state: state, compact: true)
        }
    }
}

// MARK: - Top bar

struct PlatinumTopBar: View {
    let instance: KitInstance
    @ObservedObject var state: PlatinumFaceState
    var compact = false
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent

    var body: some View {
        let preset = face.model.extras.strings["preset"] ?? "Init Patch"
        Group {
            if compact {
                VStack(spacing: 6) {
                    HStack(spacing: 8) { logo; Spacer(minLength: 4); PlatinumOutput(instance: instance) }
                    HStack(spacing: 8) { pages; presetBar(preset) }
                }
            } else {
                HStack(spacing: 10) {
                    logo
                    pages
                    presetBar(preset)
                    PlatinumOutput(instance: instance)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .stockHybridPlate(palette.panel, corner: PlatinumFaceLayout.corner)
    }

    private var logo: some View {
        HStack(spacing: 7) {
            Image(systemName: "waveform.path")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(accent)
            Text("PLATINUM SYNTH")
                .font(.system(size: 15, weight: .heavy))
                .tracking(1.6)
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }

    private var pages: some View {
        PlatinumKeyRow(options: PlatinumFaceState.Page.allCases.map(\.rawValue), selected: state.page.rawValue, width: 78) {
            state.page = PlatinumFaceState.Page(rawValue: $0) ?? .advanced
        }
        .fixedSize()
    }

    private func presetBar(_ preset: String) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                step(-1, "chevron.left")
                Text(preset)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
                step(1, "chevron.right")
            }
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.well.opacity(0.85)))
            .frame(minWidth: 220, maxWidth: .infinity)
            Menu {
                Button("Init Patch") { PlatinumPresetLoader.initPatch(instance) }
                if let p = PlatinumPresets.preset(named: preset) {
                    Button("Revert to \(p.name)") { PlatinumPresetLoader.load(p, into: instance) }
                }
                Divider()
                Button("Clear All Sources") { PlatinumPresetLoader.clearSources(instance) }
            } label: {
                PlatinumChip(text: "File", menu: true)
            }
            .fixedSize()
        }
    }

    private func step(_ by: Int, _ symbol: String) -> some View {
        Button {
            PlatinumPresetLoader.step(by, instance: instance)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(palette.textSecondary)
                .frame(width: 34, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(by < 0 ? "Previous preset" : "Next preset")
    }
}

/// OUTPUT: the instrument's level, and MASTER as a value that drags up and down.
private struct PlatinumOutput: View {
    let instance: KitInstance
    @StateObject private var meter: PlatinumMeterPoll
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @State private var turning = false

    init(instance: KitInstance) {
        self.instance = instance
        _meter = StateObject(wrappedValue: PlatinumMeterPoll(instance))
    }

    var body: some View {
        let spec = face.spec("pt.master")
        let v = face.value("pt.master")
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("OUTPUT")
                    .font(.system(size: 8.5, weight: .bold))
                    .tracking(1)
                    .foregroundStyle(palette.textSecondary)
                PlatinumMeterBar(level: meter.level)
                    .frame(width: 120, height: 9)
            }
            Text(spec.formatted(v))
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(palette.textPrimary)
                .frame(width: 84, height: 32)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.well.opacity(0.85)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(turning ? PlatinumStyle.teal.color(palette) : Color.clear, lineWidth: 1.2))
                .contentShape(Rectangle())
                .knobTurn(value: spec.normalized(v),
                          onBegin: { turning = true; face.begin() },
                          onChange: { face.set("pt.master", spec.denormalized($0)) },
                          onEnd: { turning = false; face.end() },
                          onDoubleTap: { face.tap("pt.master", spec.defaultValue) })
                .accessibilityElement()
                .accessibilityLabel("Master")
                .accessibilityValue(spec.formatted(v))
        }
        .fixedSize()
    }
}

/// The instrument's output level and its sources' levels, polled from the audio side
/// (15 times a second, published only when they move).
final class PlatinumMeterPoll: ObservableObject {
    @Published private(set) var level: Float = 0
    @Published private(set) var sources: [Float] = [0, 0, 0, 0]
    @Published private(set) var arpStep = -1
    private var timer: Timer?

    init(_ instance: KitInstance) {
        let t = Timer(timeInterval: 1.0 / 15.0, repeats: true) { [weak self, weak instance] _ in
            guard let self, let m = instance?.mailbox.meters else { return }
            let l = m[KitFaceMeters.level]
            if abs(l - self.level) > 0.004 { self.level = l }
            let s = (0..<4).map { m[2 + $0] }
            if zip(s, self.sources).contains(where: { abs($0 - $1) > 0.004 }) { self.sources = s }
            let step = Int(m[6])
            if step != self.arpStep { self.arpStep = step }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    deinit { timer?.invalidate() }
}

/// Two rows of meter segments: green to −12 dB, amber to −3 dB, rose above.
struct PlatinumMeterBar: View {
    let level: Float
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        let db = 20 * log10(max(Double(level), 1e-6))
        let lit = Int(((db + 48) / 48 * 18).rounded())
        let green = PlatinumStyle.teal.color(palette), amber = PlatinumStyle.amber.color(palette), rose = PlatinumStyle.rose.color(palette)
        HStack(spacing: 1.5) {
            ForEach(0..<18, id: \.self) { i in
                let colour = i >= 16 ? rose : (i >= 13 ? amber : green)
                RoundedRectangle(cornerRadius: 1)
                    .fill(i < lit ? colour : palette.textPrimary.opacity(0.12))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Navigation

struct PlatinumNavColumn: View {
    @ObservedObject var state: PlatinumFaceState
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        VStack(spacing: 7) {
            PlatinumCaption("SOURCE")
                .padding(.bottom, 2)
            ForEach(PlatinumNavItem.all, id: \.title) { item in
                PlatinumKey(title: item.title, on: state.nav == item.nav, height: 30) { state.nav = item.nav }
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxHeight: .infinity, alignment: .top)
        .stockHybridPlate(palette.panel, corner: PlatinumFaceLayout.corner)
    }
}

struct PlatinumNavRow: View {
    @ObservedObject var state: PlatinumFaceState
    var body: some View {
        HStack(spacing: 6) {
            ForEach(PlatinumNavItem.all, id: \.title) { item in
                PlatinumKey(title: item.title, on: state.nav == item.nav, height: 34) { state.nav = item.nav }
            }
        }
    }
}

struct PlatinumNavItem {
    let title: String
    let nav: PlatinumFaceState.Nav
    static let all: [PlatinumNavItem] = [PlatinumNavItem(title: "Global", nav: .global)]
        + (0..<4).map { PlatinumNavItem(title: Platinum.sourceNames[$0], nav: .source($0)) }
        + [PlatinumNavItem(title: "Morph", nav: .morph)]
}

struct PlatinumFooter: View {
    @ObservedObject var state: PlatinumFaceState
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(accent).frame(width: 5, height: 5)
            Text("INSTRUMENT / FOUR-SOURCE SYNTH")
            Spacer()
            Text(path)
        }
        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
        .tracking(0.8)
        .foregroundStyle(palette.textSecondary)
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
    }

    private var path: String {
        var parts = [state.page.rawValue.uppercased()]
        if state.page == .advanced {
            switch state.nav {
            case .global: parts.append("GLOBAL")
            case .morph: parts.append("MORPH")
            case .source(let s):
                parts.append("SOURCE \(Platinum.sourceNames[s])")
                parts.append(Platinum.elements[state.element[s]].uppercased())
            }
        }
        parts.append("PLATINUM SYNTH")
        return parts.joined(separator: " / ")
    }
}

// MARK: - Presets (main thread)

enum PlatinumPresetLoader {
    /// Loads a factory preset as one undo step: its knobs, sounds and snapshot base.
    static func load(_ p: PlatinumPreset, into inst: KitInstance) {
        let factory = StockFactoryPreset(typeID: Platinum.typeID, name: p.name, folder: p.category, values: p.values,
                                         strings: PlatinumPresets.extras(p))
        apply(StockFactoryPresets.kitState(factory, defaults: defaults, current: inst.model.state), to: inst, label: "load \(p.name)")
    }

    static func initPatch(_ inst: KitInstance) {
        var state = inst.model.state
        state.values = defaults
        state.extras.strings = state.extras.strings.filter { !PlatinumPresets.isPatchString($0.key) }
        state.extras.numbers = state.extras.numbers.filter { !PlatinumPresets.isPatchNumber($0.key) }
        apply(state, to: inst, label: "init patch")
    }

    static func clearSources(_ inst: KitInstance) {
        inst.model.setMany("clear sources") { _, x in
            for key in x.strings.keys where key.hasPrefix("file.") || key.hasPrefix("name.") { x.strings[key] = nil }
        }
    }

    /// ‹ › on the preset bar: the next or previous factory preset (from the one loaded).
    static func step(_ by: Int, instance inst: KitInstance) {
        let list = PlatinumPresets.all
        guard !list.isEmpty else { return }
        let now = inst.model.extras.strings["preset"].flatMap { name in list.firstIndex { $0.name == name } }
        let next = now.map { ($0 + by + list.count) % list.count } ?? (by > 0 ? 0 : list.count - 1)
        load(list[next], into: inst)
    }

    private static let defaults: [String: Double] =
        Dictionary(Platinum.params.map { ($0.spec.id.rawValue, $0.spec.defaultValue) }, uniquingKeysWith: { a, _ in a })

    private static func apply(_ state: KitState, to inst: KitInstance, label: String) {
        let values = inst.definition.values(from: state)
        inst.model.setMany(label) { v, x in
            v = values
            x = state.extras
        }
    }
}

// MARK: - Controls

/// A small spaced caption ("SOURCE MIXER").
struct PlatinumCaption: View {
    let text: String
    @PaletteWatch() private var palette: ColorPalette
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .tracking(1.2)
            .foregroundStyle(palette.textSecondary)
            .lineLimit(1)
            .fixedSize()
    }
}

/// A section: glass plate, caption, content.
struct PlatinumSection<Content: View>: View {
    let title: String?
    let trailing: AnyView?
    let content: () -> Content
    @PaletteWatch() private var palette: ColorPalette

    init(_ title: String? = nil, trailing: AnyView? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if title != nil || trailing != nil {
                HStack(spacing: 8) {
                    if let title { PlatinumCaption(title) }
                    Spacer(minLength: 0)
                    if let trailing { trailing }
                }
            }
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .stockHybridPlate(palette.panel, corner: PlatinumFaceLayout.corner)
    }
}

/// An inner group inside a section (AMPLITUDE, LOOP …): a hairline box.
struct PlatinumGroup<Content: View>: View {
    let title: String
    let content: () -> Content
    @PaletteWatch() private var palette: ColorPalette

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PlatinumCaption(title)
            content()
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(palette.textPrimary.opacity(0.12), lineWidth: 1))
    }
}

/// A key: accent-lit when on. Hit area at least 30 pt tall (44 in narrow windows' rows).
struct PlatinumKey: View {
    let title: String
    let on: Bool
    var height: CGFloat = 26
    var dot: Bool = false
    var dim: Bool = false
    var tint: Color? = nil
    let action: () -> Void
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent

    var body: some View {
        let lit = tint ?? accent
        Button(action: action) {
            HStack(spacing: 5) {
                if dot { Circle().fill(on ? lit : palette.textSecondary.opacity(0.5)).frame(width: 5, height: 5) }
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(on ? lit : (dim ? palette.textDisabled : palette.textPrimary))
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .contentShape(Rectangle())
            .stockHybridKey(on: on, accent: lit, fill: on ? lit.opacity(0.16) : palette.control.opacity(0.7), corner: 7)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A row of keys, one lit.
struct PlatinumKeyRow: View {
    let options: [String]
    let selected: String
    var width: CGFloat? = nil
    var height: CGFloat = 30
    let pick: (String) -> Void

    var body: some View {
        HStack(spacing: 5) {
            ForEach(options, id: \.self) { o in
                PlatinumKey(title: o, on: o == selected, height: height) { pick(o) }
                    .frame(width: width)
            }
        }
    }
}

/// A toggle parameter as a key ("On", "Wide Unison").
struct PlatinumToggle: View {
    let id: String
    var title: String = "On"
    var height: CGFloat = 24
    var dot = false
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let on = face.on(id)
        PlatinumKey(title: on ? title : (title == "On" ? "Off" : title), on: on, height: height, dot: dot) {
            face.tap(id, on ? 0 : 1)
        }
    }
}

/// A step parameter as a pop-up menu ("Harmonic ▾").
struct PlatinumChoice: View {
    let id: String
    var names: [String]? = nil
    var height: CGFloat = 24
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let spec = face.spec(id)
        let list = names ?? spec.stepNames
        let current = face.index(id)
        let lo = Int(spec.minimum.rounded())
        Menu {
            ForEach(list.indices, id: \.self) { i in
                Button { face.tap(id, Double(lo + i)) } label: {
                    if lo + i == current { Label(list[i], systemImage: "checkmark") } else { Text(list[i]) }
                }
            }
        } label: {
            PlatinumChip(text: list.indices.contains(current - lo) ? list[current - lo] : "—", menu: true, height: height)
        }
        .accessibilityLabel(spec.label)
    }
}

/// A chip with an optional menu chevron.
struct PlatinumChip: View {
    let text: String
    var menu = false
    var height: CGFloat = 28
    var on = false
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent

    var body: some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if menu { Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) }
        }
        .foregroundStyle(on ? accent : palette.textPrimary)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .stockHybridKey(on: on, accent: accent, fill: on ? accent.opacity(0.16) : palette.control.opacity(0.7), corner: 7)
        .contentShape(Rectangle())
    }
}

/// A round hardware knob on a parameter: the 270° track with the value arc, and a cap whose
/// pointer turns with it (cap and pointer are one piece). The label and value sit beneath;
/// while it turns the value lights in a pill beneath the knob, never over it or the finger.
struct PlatinumKnob: View {
    let id: String
    var label: String? = nil
    var size: CGFloat = 38
    var tint: FaceAccent? = nil
    /// The value as shown (nil: the parameter's own format).
    var text: ((Double) -> String)? = nil
    @EnvironmentObject private var face: FaceState
    @Environment(\.sessionHandle) private var handle
    @Environment(\.faceAccent) private var accent
    @PaletteWatch() private var palette: ColorPalette
    @State private var turning = false

    var body: some View {
        let spec = face.spec(id)
        let v = face.value(id)
        let n = spec.normalized(v)
        let colour = tint?.color(palette) ?? accent
        let origin = VirtualKnobStyle.origin(minimum: spec.minimum, maximum: spec.maximum, defaultNormalized: spec.normalized(spec.defaultValue))
        let shown = text?(v) ?? spec.formatted(v)
        let state = face
        let id = self.id
        let modulation = handle.session.flatMap { s -> FaceModulation? in
            guard let slot = state.instance.slotInstanceID, let channel = s.channelHolding(instance: slot) else { return nil }
            return FaceModulation(session: s, channel: channel, target: .parameter(instance: slot, id: spec.id))
        }
        VStack(spacing: 3) {
            PlatinumDial(normalized: n, origin: origin, size: size, accent: colour, turning: turning)
                .overlay {
                    if let m = modulation {
                        ModulationRing(session: m.session, channel: m.channel, target: m.target, diameter: size - 4, tint: colour)
                    }
                }
                .dawContextMenu { if let m = modulation { ModulateMenuItems(session: m.session, channel: m.channel, target: m.target) } }
                .contentShape(Circle().inset(by: -6))
                .knobTurn(value: n,
                          onBegin: { turning = true; state.begin() },
                          onChange: { state.set(id, spec.denormalized($0)) },
                          onEnd: { turning = false; state.end() },
                          onDoubleTap: { state.tap(id, spec.defaultValue) })
                .accessibilityElement()
                .accessibilityLabel(label ?? spec.label)
                .accessibilityValue(shown)
                .accessibilityAdjustableAction { direction in
                    state.begin()
                    state.set(id, spec.denormalized(min(max(n + (direction == .increment ? 0.02 : -0.02), 0), 1)))
                    state.end()
                }
            Text(label ?? spec.label.capitalized)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(shown)
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(turning ? palette.textPrimary : palette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(turning ? colour.opacity(0.28) : Color.clear))
                .accessibilityHidden(true)
        }
        .frame(minWidth: size + 14)
    }
}

/// The knob's drawing. Track and arc are fixed to the panel; the cap and its pointer are one
/// piece that rotates to the value. The cap's shading is round (no corner highlight), so turning
/// it never shows a fixed reflection sliding over a moving pointer.
struct PlatinumDial: View {
    let normalized: Double
    let origin: Double
    let size: CGFloat
    let accent: Color
    let turning: Bool
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        let ring = max(2.5, size * 0.075)
        let capD = size - ring * 2 - 5
        ZStack {
            KnobArc(from: 0, to: 1)
                .stroke(palette.textPrimary.opacity(palette.isLight ? 0.14 : 0.18), style: StrokeStyle(lineWidth: ring, lineCap: .round))
                .frame(width: size - ring, height: size - ring)
            KnobArc(from: origin, to: normalized)
                .stroke(accent, style: StrokeStyle(lineWidth: ring, lineCap: .round))
                .frame(width: size - ring, height: size - ring)
            // Cap and pointer: one piece.
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [palette.controlTop, palette.control, palette.controlBottom],
                                         center: .center, startRadius: 0, endRadius: capD * 0.55))
                Circle()
                    .strokeBorder(palette.textPrimary.opacity(0.16), lineWidth: 1)
                Capsule()
                    .fill(palette.textPrimary.opacity(0.92))
                    .frame(width: max(2, capD * 0.07), height: capD * 0.3)
                    .offset(y: -capD * 0.27)
            }
            .frame(width: capD, height: capD)
            .shadow(color: palette.backdrop.opacity(0.6), radius: 2.5, y: 1.5)
            .rotationEffect(.degrees(KnobTurn.angle(normalized)))
            .overlay(Circle().strokeBorder(turning ? accent : Color.clear, lineWidth: 1.4).frame(width: capD, height: capD))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A dark glass screen for the pictures (spectra, waves, curves).
struct PlatinumScreen<Content: View>: View {
    var caption: String? = nil
    let content: () -> Content
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent

    init(caption: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.caption = caption
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ZStack {
                StockHybridScreenSurface(accent: accent, corner: 8, glow: 0.4)
                content()
                    .padding(6)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .stockHybridWell(palette.well, corner: 8)
            if let caption {
                Text(caption)
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .tracking(0.6)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
            }
        }
    }
}

/// An XY pad over two values (0…1 each, y up): the point and crosshair follow the finger 1:1,
/// one undo step per drag.
struct PlatinumXYPad: View {
    let x: Double
    let y: Double
    var tint: Color? = nil
    var xLabel: String? = nil
    var yLabel: String? = nil
    let begin: () -> Void
    let move: (Double, Double) -> Void
    let end: () -> Void
    @State private var gate = PressGate()
    @State private var dragging = false
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent

    var body: some View {
        let c = tint ?? accent
        GeometryReader { g in
            let px = CGFloat(x) * g.size.width, py = CGFloat(1 - y) * g.size.height
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    for i in 1..<8 {
                        let fx = size.width * CGFloat(i) / 8, fy = size.height * CGFloat(i) / 8
                        ctx.stroke(Path { $0.move(to: CGPoint(x: fx, y: 0)); $0.addLine(to: CGPoint(x: fx, y: size.height)) },
                                   with: .color(Color.white.opacity(0.07)), lineWidth: 1)
                        ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: fy)); $0.addLine(to: CGPoint(x: size.width, y: fy)) },
                                   with: .color(Color.white.opacity(0.07)), lineWidth: 1)
                    }
                }
                Rectangle().fill(c.opacity(0.75)).frame(width: 1, height: g.size.height).offset(x: px)
                Rectangle().fill(c.opacity(0.75)).frame(width: g.size.width, height: 1).offset(y: py)
                Circle()
                    .fill(c)
                    .frame(width: dragging ? 16 : 12, height: dragging ? 16 : 12)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1.2))
                    .offset(x: px - (dragging ? 8 : 6), y: py - (dragging ? 8 : 6))
                if let xLabel {
                    Text(xLabel).font(.system(size: 9, weight: .medium)).foregroundStyle(Color.white.opacity(0.6))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(5)
                }
                if let yLabel {
                    Text(yLabel).font(.system(size: 9, weight: .medium)).foregroundStyle(Color.white.opacity(0.6))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(5)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    guard gate.admit(d.startLocation) else { return }
                    if !dragging { dragging = true; begin() }
                    let nx = min(max(Double(d.location.x / max(g.size.width, 1)), 0), 1)
                    let ny = min(max(1 - Double(d.location.y / max(g.size.height, 1)), 0), 1)
                    move(nx, ny)
                }
                .onEnded { d in
                    _ = gate.end(d.startLocation)
                    if dragging { dragging = false; end() }
                })
        }
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(StockHybrid.tone(0x0C1116)))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(palette.textPrimary.opacity(0.14), lineWidth: 1))
        .accessibilityElement()
        .accessibilityLabel("XY pad")
        .accessibilityValue("X \(Int(x * 100)) %, Y \(Int(y * 100)) %")
    }
}

/// An XY pad on two parameters (0…100 %).
struct PlatinumParamXY: View {
    let xID: String
    let yID: String
    var tint: Color? = nil
    var xLabel: String? = nil
    var yLabel: String? = nil
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let xs = face.spec(xID), ys = face.spec(yID)
        let state = face
        let xID = self.xID, yID = self.yID
        PlatinumXYPad(x: xs.normalized(face.value(xID)), y: ys.normalized(face.value(yID)), tint: tint, xLabel: xLabel, yLabel: yLabel,
                      begin: { state.begin() },
                      move: { x, y in state.set(xID, xs.denormalized(x)); state.set(yID, ys.denormalized(y)) },
                      end: { state.end() })
    }
}
