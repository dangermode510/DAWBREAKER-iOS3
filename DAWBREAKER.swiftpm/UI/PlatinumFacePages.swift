// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - PLATINUM SYNTH: the face's pages (UI/PlatinumFace.swift holds the frame and controls)

// MARK: - Main pane (Global, a source, Morph)

struct PlatinumMainPane: View {
    let instance: KitInstance
    @ObservedObject var state: PlatinumFaceState
    var compact = false

    var body: some View {
        switch state.nav {
        case .global: PlatinumGlobalPage(compact: compact)
        case .source(let s): PlatinumSourcePage(instance: instance, state: state, source: s, compact: compact)
        case .morph: PlatinumMorphPage(instance: instance)
        }
    }
}

/// Narrow windows' Filters pane: the shown source's three filters, or the main filters.
struct PlatinumFiltersPane: View {
    let instance: KitInstance
    @ObservedObject var state: PlatinumFaceState

    var body: some View {
        if case .source(let s) = state.nav {
            PlatinumSourceFilters(source: s)
        } else {
            PlatinumMainFilters()
        }
    }
}

// MARK: Global

private struct PlatinumGlobalPage: View {
    var compact: Bool
    var body: some View {
        if compact {
            VStack(spacing: PlatinumFaceLayout.gap) {
                PlatinumSourceMixer()
                PlatinumMainFilters()
                PlatinumVoicesSection()
            }
        } else {
            HStack(spacing: PlatinumFaceLayout.gap) {
                PlatinumSourceMixer()
                    .frame(maxWidth: .infinity)
                PlatinumMainFilters()
                    .frame(width: 270)
                PlatinumVoicesSection()
                    .frame(width: 160)
            }
        }
    }
}

/// SOURCE MIXER: each source's switch, what it plays, level, pan, tune and route.
private struct PlatinumSourceMixer: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        PlatinumSection("SOURCE MIXER") {
            HStack {
                Text("ID").frame(width: 26, alignment: .leading)
                Text("Source").frame(maxWidth: .infinity, alignment: .leading)
                Text("Vol").frame(width: 52)
                Text("Pan").frame(width: 52)
                Text("Tune").frame(width: 52)
                Text("Route").frame(width: 92)
            }
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(palette.textSecondary)
            ForEach(0..<4, id: \.self) { s in PlatinumMixerRow(source: s) }
        }
    }
}

private struct PlatinumMixerRow: View {
    let source: Int
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent

    var body: some View {
        let key = Platinum.sources[source]
        let on = face.on("pt.\(key).on")
        HStack(spacing: 0) {
            Button { face.tap("pt.\(key).on", on ? 0 : 1) } label: {
                VStack(spacing: 2) {
                    Circle().fill(on ? accent : palette.textSecondary.opacity(0.4)).frame(width: 5, height: 5)
                    Text(Platinum.sourceNames[source])
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(on ? accent : palette.textSecondary)
                }
                .frame(width: 26, height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Source \(Platinum.sourceNames[source]) \(on ? "on" : "off")")
            VStack(alignment: .leading, spacing: 2) {
                Text(PlatinumText.soundName(face.model.extras, source: source))
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(on ? palette.textPrimary : palette.textSecondary)
                    .lineLimit(1)
                Text(PlatinumText.elementSummary(face, source: source))
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 6)
            PlatinumMiniKnob(id: "pt.\(key).vol").frame(width: 52)
            PlatinumMiniKnob(id: "pt.\(key).pan").frame(width: 52)
            PlatinumMiniKnob(id: "pt.\(key).tune").frame(width: 52)
            PlatinumRouteMenu(source: source)
                .frame(width: 92)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.well.opacity(0.55)))
        .opacity(on ? 1 : 0.72)
    }
}

/// A small knob with only its value under it (mixer rows).
private struct PlatinumMiniKnob: View {
    let id: String
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    @State private var turning = false

    var body: some View {
        let spec = face.spec(id)
        let v = face.value(id)
        let n = spec.normalized(v)
        let state = face
        let id = self.id
        VStack(spacing: 1) {
            PlatinumDial(normalized: n, origin: VirtualKnobStyle.origin(minimum: spec.minimum, maximum: spec.maximum,
                                                                       defaultNormalized: spec.normalized(spec.defaultValue)),
                         size: 24, accent: accent, turning: turning)
                .contentShape(Circle().inset(by: -10))
                .knobTurn(value: n, onBegin: { turning = true; state.begin() }, onChange: { state.set(id, spec.denormalized($0)) },
                          onEnd: { turning = false; state.end() }, onDoubleTap: { state.tap(id, spec.defaultValue) })
                .accessibilityElement()
                .accessibilityLabel(spec.label)
                .accessibilityValue(spec.formatted(v))
            Text(spec.formatted(v))
                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                .foregroundStyle(turning ? palette.textPrimary : palette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 4)
                .background(Capsule().fill(turning ? accent.opacity(0.28) : Color.clear))
        }
    }
}

/// A source's route: the main filters, or straight to an FX rack (past them).
struct PlatinumRouteMenu: View {
    let source: Int
    var prefix = ""
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let id = "pt.\(Platinum.sources[source]).route"
        let r = face.index(id)
        Menu {
            Section("Main filters") {
                ForEach(0..<3, id: \.self) { i in routeButton(id, i, r) }
            }
            Section("Direct to FX (past the main filters)") {
                ForEach(3..<Platinum.routes.count, id: \.self) { i in routeButton(id, i, r) }
            }
        } label: {
            PlatinumChip(text: prefix + Platinum.routes[min(max(r, 0), Platinum.routes.count - 1)], menu: !prefix.isEmpty, height: 28, on: r >= 3)
        }
        .accessibilityLabel("Source \(Platinum.sourceNames[source]) route")
    }

    private func routeButton(_ id: String, _ i: Int, _ r: Int) -> some View {
        Button { face.tap(id, Double(i)) } label: {
            if i == r { Label(Platinum.routes[i], systemImage: "checkmark") } else { Text(Platinum.routes[i]) }
        }
    }
}

/// MAIN FILTERS: two per-voice filters, parallel or in series.
struct PlatinumMainFilters: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent

    var body: some View {
        PlatinumSection("MAIN FILTERS") {
            ForEach(1...2, id: \.self) { f in PlatinumMainFilterCard(filter: f) }
            HStack(spacing: 6) {
                let series = face.index("pt.mf.routing") == 1
                PlatinumKey(title: "Parallel", on: !series, height: 28) { face.tap("pt.mf.routing", 0) }
                PlatinumKey(title: "Series", on: series, height: 28) { face.tap("pt.mf.routing", 1) }
                Text(series ? "F1 → F2" : "F1 | F2")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accent)
                    .frame(width: 54)
            }
        }
    }
}

private struct PlatinumMainFilterCard: View {
    let filter: Int
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        let p = "pt.mf\(filter)"
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                PlatinumToggle(id: "\(p).on", title: "F\(filter)", height: 22, dot: true).frame(width: 52)
                PlatinumChoice(id: "\(p).type", height: 22)
            }
            HStack(spacing: 6) {
                PlatinumScreen {
                    PlatinumFilterCurve(type: face.index("\(p).type"), cutoff: face.value("\(p).cutoff"), res: face.value("\(p).res"),
                                        on: face.on("\(p).on"))
                }
                .frame(width: 92, height: 54)
                PlatinumKnob(id: "\(p).cutoff", label: "Cutoff", size: 32)
                PlatinumKnob(id: "\(p).res", label: "Res", size: 32)
                PlatinumSendMenu(id: "\(p).send")
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.well.opacity(0.5)))
    }
}

/// A main filter's SEND: the FX rack its output goes to.
private struct PlatinumSendMenu: View {
    let id: String
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        let r = face.index(id)
        Menu {
            ForEach(Platinum.racks.indices, id: \.self) { i in
                Button { face.tap(id, Double(i)) } label: {
                    if i == r { Label("FX \(Platinum.racks[i])", systemImage: "checkmark") } else { Text("FX \(Platinum.racks[i])") }
                }
            }
        } label: {
            VStack(spacing: 3) {
                Circle().strokeBorder(PlatinumStyle.rose.color(palette), lineWidth: 2.5).frame(width: 26, height: 26)
                    .overlay(Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.textPrimary))
                Text("Send").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(palette.textPrimary)
                Text("FX \(Platinum.racks[min(max(r, 0), 4)])").font(.system(size: 9.5, design: .monospaced)).foregroundStyle(palette.textSecondary)
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Send")
    }
}

/// MASTER & VOICES.
private struct PlatinumVoicesSection: View {
    @EnvironmentObject private var face: FaceState

    var body: some View {
        PlatinumSection("MASTER & VOICES") {
            HStack(spacing: 5) {
                let mono = face.on("pt.mono")
                PlatinumKey(title: "Poly", on: !mono, height: 28) { face.tap("pt.mono", 0) }
                PlatinumKey(title: "Mono", on: mono, height: 28) { face.tap("pt.mono", 1) }
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                PlatinumKnob(id: "pt.voices", label: "Voices", size: 34)
                PlatinumKnob(id: "pt.unison", label: "Unison", size: 34)
                PlatinumKnob(id: "pt.glide", label: "Glide", size: 34)
                PlatinumKnob(id: "pt.detune", label: "Detune", size: 34)
                PlatinumKnob(id: "pt.spread", label: "Spread", size: 34)
                PlatinumKnob(id: "pt.master", label: "Master", size: 34)
            }
            PlatinumToggle(id: "pt.wide", title: "Wide Unison", height: 22, dot: true)
        }
    }
}

// MARK: Source page

struct PlatinumSourcePage: View {
    let instance: KitInstance
    @ObservedObject var state: PlatinumFaceState
    let source: Int
    var compact = false

    var body: some View {
        if compact {
            VStack(spacing: PlatinumFaceLayout.gap) {
                PlatinumSourceEditor(instance: instance, state: state, source: source)
                PlatinumSourceFilters(source: source)
            }
        } else {
            HStack(spacing: PlatinumFaceLayout.gap) {
                PlatinumSourceEditor(instance: instance, state: state, source: source)
                    .frame(maxWidth: .infinity)
                PlatinumSourceFilters(source: source)
                    .frame(width: 200)
            }
        }
    }
}

/// Whether an element can play with the source's sound now.
enum PlatinumAvailability {
    case available, needsSample, needsAnalysis

    static func of(_ element: Int, data: PlatinumSourceData?, addShape: Int) -> PlatinumAvailability {
        switch Platinum.elementKeys[element] {
        case "add": return addShape != 0 || data?.analysed == true ? .available : (data == nil ? .needsSample : .needsAnalysis)
        case "spec", "pitch": return data?.analysed == true ? .available : (data == nil ? .needsSample : .needsAnalysis)
        case "form": return .available
        case "gran", "smp": return data != nil ? .available : .needsSample
        default: return .available
        }
    }

    var note: String? {
        switch self {
        case .available: return nil
        case .needsSample: return "Needs a sound: import one or pick a built-in sound"
        case .needsAnalysis: return "Needs Full analysis: set Analysis to Full"
        }
    }
}

private struct PlatinumSourceEditor: View {
    let instance: KitInstance
    @ObservedObject var state: PlatinumFaceState
    let source: Int
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    @State private var importing = false

    var body: some View {
        let key = Platinum.sources[source]
        let shown = PlatinumWork.shown(instance)
        let data = shown.data[source]
        let addShape = face.index("pt.\(key).add.shape")
        let element = state.element[source]
        PlatinumSection("SOURCE \(Platinum.sourceNames[source])", trailing: AnyView(PlatinumStatusPill(state: shown.states[source],
                                                                                                         summary: PlatinumText.elementSummary(face, source: source)))) {
            HStack(spacing: 6) {
                PlatinumSoundMenu(instance: instance, source: source)
                Button {
                    PlatinumWork.setImportTarget(instance, source: source, mode: analysisMode)
                    importing = true
                } label: { PlatinumChip(text: "Import…") }
                    .buttonStyle(.plain)
                    .frame(width: 92)
                    .accessibilityLabel("Import a sound into source \(Platinum.sourceNames[source])")
                PlatinumAnalysisMenu(instance: instance, source: source)
                    .frame(width: 128)
                PlatinumToggle(id: "pt.\(key).on", title: "Source \(Platinum.sourceNames[source])", height: 28, dot: true)
                    .frame(width: 104)
            }
            PlatinumElementTabs(state: state, source: source, data: data, addShape: addShape)
            let availability = PlatinumAvailability.of(element, data: data, addShape: addShape)
            if let note = availability.note, face.on("pt.\(key).\(Platinum.elementKeys[element]).on") {
                Text(note)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(PlatinumStyle.amber.color(palette))
            }
            PlatinumElementPage(source: source, element: element, data: data)
                .opacity(availability == .available ? 1 : 0.55)
        }
        .modifier(SampleImport(instance: instance, importing: $importing))
    }

    private var analysisMode: PlatinumSourceData.Mode {
        PlatinumSourceData.Mode(rawValue: face.model.extras.strings["mode.\(Platinum.sources[source])"] ?? "") ?? .full
    }
}

/// The source's sound and state: loading, ready, failed.
private struct PlatinumStatusPill: View {
    let state: PlatinumWork.SourceState
    let summary: String
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent

    var body: some View {
        let look: (text: String, colour: Color, busy: Bool) = {
            switch state {
            case .empty: return (summary.isEmpty ? "NO SOUND" : summary, palette.textSecondary, false)
            case .loading(let t): return (t.uppercased(), PlatinumStyle.amber.color(palette), true)
            case .ready(_, let analysed): return ((summary.isEmpty ? "READY" : summary) + (analysed ? " · ANALYSED" : " · SAMPLE"), accent, false)
            case .failed(let e): return (e.uppercased(), PlatinumStyle.rose.color(palette), false)
            }
        }()
        HStack(spacing: 5) {
            if look.busy { ProgressView().controlSize(.mini) } else { Circle().fill(look.colour).frame(width: 5, height: 5) }
            Text(look.text)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(look.colour)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(Capsule().fill(palette.well.opacity(0.8)))
        .frame(maxWidth: 300, alignment: .trailing)
        .accessibilityElement(children: .combine)
    }
}

/// The sound menu: the built-in sounds and Clear.
private struct PlatinumSoundMenu: View {
    let instance: KitInstance
    let source: Int
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let current = face.model.extras.strings["file.\(Platinum.sources[source])"] ?? ""
        Menu {
            Section("Built-in sounds") {
                ForEach(PlatinumGenerated.all.indices, id: \.self) { i in
                    let g = PlatinumGenerated.all[i]
                    Button { PlatinumWork.setBuiltIn(instance, source: source, file: g.key) } label: {
                        if g.key == current { Label(g.name, systemImage: "checkmark") } else { Text(g.name) }
                    }
                }
            }
            if !current.isEmpty {
                Button("Clear Sound", role: .destructive) { PlatinumWork.setBuiltIn(instance, source: source, file: nil) }
            }
        } label: {
            PlatinumChip(text: PlatinumText.soundName(face.model.extras, source: source), menu: true)
        }
        .accessibilityLabel("Source \(Platinum.sourceNames[source]) sound")
    }
}

/// Analysis: Full (feeds additive, spectral and pitch) or Sample (plays the sound as it is).
private struct PlatinumAnalysisMenu: View {
    let instance: KitInstance
    let source: Int
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let mode = PlatinumSourceData.Mode(rawValue: face.model.extras.strings["mode.\(Platinum.sources[source])"] ?? "") ?? .full
        Menu {
            Button { PlatinumWork.setMode(instance, source: source, .full) } label: {
                if mode == .full { Label("Full (resynthesis)", systemImage: "checkmark") } else { Text("Full (resynthesis)") }
            }
            Button { PlatinumWork.setMode(instance, source: source, .sample) } label: {
                if mode == .sample { Label("Sample only", systemImage: "checkmark") } else { Text("Sample only") }
            }
        } label: {
            PlatinumChip(text: mode == .full ? "Analysis: Full" : "Analysis: Sample", menu: true)
        }
        .accessibilityLabel("Analysis mode")
    }
}

/// The seven element tabs: lit when on, a dash when they can't play with the sound now.
private struct PlatinumElementTabs: View {
    @ObservedObject var state: PlatinumFaceState
    let source: Int
    let data: PlatinumSourceData?
    let addShape: Int
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let key = Platinum.sources[source]
        HStack(spacing: 5) {
            ForEach(Platinum.elements.indices, id: \.self) { e in
                let on = face.on("pt.\(key).\(Platinum.elementKeys[e]).on")
                let available = PlatinumAvailability.of(e, data: data, addShape: addShape) == .available
                PlatinumKey(title: (available ? "" : "– ") + Platinum.elements[e], on: state.element[source] == e, height: 26,
                            dot: on && available, dim: !available) {
                    state.element[source] = e
                }
                .accessibilityValue(on ? (available ? "on" : "on, unavailable") : "off")
            }
        }
    }
}

/// One element's controls.
private struct PlatinumElementPage: View {
    let source: Int
    let element: Int
    let data: PlatinumSourceData?
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let p = "pt.\(Platinum.sources[source])"
        switch Platinum.elementKeys[element] {
        case "add": PlatinumAdditive(p: p, data: data)
        case "spec": PlatinumSpectral(p: p, data: data)
        case "pitch": PlatinumPitch(p: p, data: data)
        case "form": PlatinumFormant(p: p, data: data)
        case "gran": PlatinumGranular(p: p, data: data)
        case "smp": PlatinumSampler(p: p, data: data)
        default: PlatinumVA(p: p)
        }
    }
}

/// The element page's top: its picture, its keys and four main knobs.
private struct PlatinumElementTop<Picture: View, Keys: View>: View {
    let caption: String
    let knobs: [(String, String)]
    let picture: () -> Picture
    let keys: () -> Keys

    init(caption: String, knobs: [(String, String)], @ViewBuilder picture: @escaping () -> Picture, @ViewBuilder keys: @escaping () -> Keys) {
        self.caption = caption
        self.knobs = knobs
        self.picture = picture
        self.keys = keys
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            PlatinumScreen(caption: caption) { picture() }
                .frame(width: 250, height: 74)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) { keys() }
                HStack(spacing: 4) {
                    ForEach(knobs.indices, id: \.self) { i in
                        PlatinumKnob(id: knobs[i].0, label: knobs[i].1, size: 34).frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }
}

/// A group with an On key, a mode menu and knobs.
private struct PlatinumKnobGroup: View {
    let title: String
    let toggle: String?
    let mode: String?
    let knobs: [(String, String)]
    var tint: FaceAccent? = nil

    var body: some View {
        PlatinumGroup(title) {
            HStack(spacing: 5) {
                if let toggle { PlatinumToggle(id: toggle, height: 22).frame(width: 46) }
                if let mode { PlatinumChoice(id: mode, height: 22) }
            }
            HStack(spacing: 2) {
                ForEach(knobs.indices, id: \.self) { i in
                    PlatinumKnob(id: knobs[i].0, label: knobs[i].1, size: 30, tint: tint).frame(maxWidth: .infinity)
                }
            }
        }
    }
}

private struct PlatinumAdditive: View {
    let p: String
    let data: PlatinumSourceData?
    @EnvironmentObject private var face: FaceState

    var body: some View {
        VStack(spacing: 8) {
            PlatinumElementTop(caption: "HARMONIC PARTIALS / 1–\(face.index("\(p).add.partials"))",
                               knobs: [("\(p).add.vol", "Volume"), ("\(p).add.partials", "Partials"), ("\(p).add.pvar", "PVar"), ("\(p).add.sym", "Sym")]) {
                PlatinumPartials(amps: partials, count: face.index("\(p).add.partials"))
            } keys: {
                PlatinumToggle(id: "\(p).add.on").frame(width: 46)
                PlatinumKeyRow(options: ["Sine", "Complex"], selected: face.index("\(p).add.wave") == 1 ? "Complex" : "Sine", height: 24) {
                    face.tap("\(p).add.wave", $0 == "Complex" ? 1 : 0)
                }
                PlatinumChoice(id: "\(p).add.shape")
            }
            HStack(spacing: 6) {
                PlatinumKnobGroup(title: "AMPLITUDE", toggle: "\(p).add.ampOn", mode: "\(p).add.ampMode",
                                  knobs: [("\(p).add.fund", "Fundamental"), ("\(p).add.oct", "Octaves"), ("\(p).add.oddEven", "Odd/Even"), ("\(p).add.fifths", "Fifths")])
                PlatinumKnobGroup(title: "PITCH", toggle: "\(p).add.pitchOn", mode: "\(p).add.pitchMode",
                                  knobs: [("\(p).add.pAmount", "Amount"), ("\(p).add.pPartial", "Partial"), ("\(p).add.pTuned", "Tuned")],
                                  tint: PlatinumStyle.amber)
                PlatinumKnobGroup(title: "PAN / OUTPUT", toggle: "\(p).add.panOn", mode: "\(p).add.panMode",
                                  knobs: [("\(p).add.panAmount", "Amount"), ("\(p).add.ramp", "Ramp"), ("\(p).add.rate", "Rate"), ("\(p).add.cycles", "Cycles")])
            }
        }
    }

    /// The partials the element draws: the analysed sound's, or the drawn shape's.
    private var partials: [Float] {
        let shape = face.index("\(p).add.shape")
        if shape == 0 { return data?.partialPicture ?? [] }
        let t = PlatinumTables.shared, K = PlatinumSourceData.harmonics
        return (0..<64).map { t.amp[shape * K + $0] }
    }
}

private struct PlatinumSpectral: View {
    let p: String
    let data: PlatinumSourceData?
    @EnvironmentObject private var face: FaceState

    var body: some View {
        VStack(spacing: 8) {
            PlatinumElementTop(caption: "SPECTRAL DATA / TIME →",
                               knobs: [("\(p).spec.vol", "Volume"), ("\(p).spec.lowCut", "Low Cut"), ("\(p).spec.highCut", "High Cut")]) {
                PlatinumSpectrogram(cells: data?.spectroPicture ?? [])
            } keys: {
                PlatinumToggle(id: "\(p).spec.on").frame(width: 46)
                PlatinumKeyRow(options: ["Pitch", "Noise"], selected: face.index("\(p).spec.mode") == 1 ? "Noise" : "Pitch", height: 24) {
                    face.tap("\(p).spec.mode", $0 == "Noise" ? 1 : 0)
                }
            }
            HStack(spacing: 6) {
                ForEach(1...2, id: \.self) { k in
                    PlatinumKnobGroup(title: "SPECTRAL FX \(k)", toggle: "\(p).spec.fx\(k)On", mode: "\(p).spec.fx\(k)Type",
                                      knobs: [("\(p).spec.fx\(k)Mix", "Mix"), ("\(p).spec.fx\(k)Len", "Length"),
                                              ("\(p).spec.fx\(k)Var", "Variance"), ("\(p).spec.fx\(k)Gate", "Gate")])
                }
            }
        }
    }
}

private struct PlatinumPitch: View {
    let p: String
    let data: PlatinumSourceData?
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette

    private static let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]

    var body: some View {
        let scale = face.index("\(p).pitch.mode") == 1
        let mask = face.index("\(p).pitch.mask")
        VStack(spacing: 8) {
            PlatinumElementTop(caption: "PITCH TRACK / TIME →",
                               knobs: [("\(p).pitch.amount", "Amount"), ("\(p).pitch.speed", "Speed")]) {
                PlatinumPitchTrack(points: data?.pitchPicture ?? [])
            } keys: {
                PlatinumToggle(id: "\(p).pitch.on").frame(width: 46)
                PlatinumChoice(id: "\(p).pitch.mode")
            }
            PlatinumGroup("PITCH TARGET") {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(scale ? "Scale" : "Chromatic").font(.system(size: 16, weight: .bold)).foregroundStyle(palette.textPrimary)
                        Text(scale ? "Snap to the nearest lit note." : "Snap to the nearest semitone.")
                            .font(.system(size: 10.5)).foregroundStyle(palette.textSecondary)
                    }
                    .frame(width: 150, alignment: .leading)
                    HStack(spacing: 3) {
                        ForEach(0..<12, id: \.self) { n in
                            let lit = !scale || mask & (1 << n) != 0
                            PlatinumKey(title: Self.names[n], on: lit, height: 34, dim: !scale) {
                                guard scale else { return }
                                face.tap("\(p).pitch.mask", Double(mask ^ (1 << n)))
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct PlatinumFormant: View {
    let p: String
    let data: PlatinumSourceData?
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let vowel = face.value("\(p).form.select")
        VStack(spacing: 8) {
            PlatinumElementTop(caption: "FORMANT RESPONSE / FREQUENCY →",
                               knobs: [("\(p).form.shift", "Shift"), ("\(p).form.size", "Size"), ("\(p).form.center", "Center"), ("\(p).form.select", "Select")]) {
                PlatinumFormantCurve(vowel: vowel, shift: face.value("\(p).form.shift"), size: face.value("\(p).form.size"))
            } keys: {
                PlatinumToggle(id: "\(p).form.on").frame(width: 46)
                PlatinumChoice(id: "\(p).form.mode")
            }
            PlatinumGroup("FORMANT FILTER BANK") {
                HStack(spacing: 6) {
                    ForEach(1...4, id: \.self) { k in
                        VStack(spacing: 4) {
                            PlatinumKey(title: "\(k) / Vowel \(["A", "E", "I", "O"][k - 1])", on: abs(vowel - Double(k)) < 0.5, height: 26) {
                                face.tap("\(p).form.select", Double(k))
                            }
                            PlatinumScreen { PlatinumFormantCurve(vowel: Double(k), shift: 0, size: 100) }
                                .frame(height: 34)
                        }
                    }
                }
            }
        }
    }
}

private struct PlatinumGranular: View {
    let p: String
    let data: PlatinumSourceData?
    @EnvironmentObject private var face: FaceState

    var body: some View {
        VStack(spacing: 8) {
            PlatinumElementTop(caption: "GRAIN WINDOW",
                               knobs: [("\(p).gran.vol", "Volume"), ("\(p).gran.size", "Size"), ("\(p).gran.density", "Density"), ("\(p).gran.position", "Position")]) {
                PlatinumWave(overview: data?.overview ?? [], marks: [face.value("\(p).gran.position") / 100], region: nil)
            } keys: {
                PlatinumToggle(id: "\(p).gran.on").frame(width: 46)
            }
            HStack(spacing: 6) {
                PlatinumKnobGroup(title: "GRAIN TIMING", toggle: "\(p).gran.timeOn", mode: "\(p).gran.timeMode",
                                  knobs: [("\(p).gran.jitter", "Jitter"), ("\(p).gran.stretch", "Stretch")])
                PlatinumKnobGroup(title: "GRAIN SHAPE", toggle: "\(p).gran.shapeOn", mode: "\(p).gran.shapeMode",
                                  knobs: [("\(p).gran.shape", "Shape"), ("\(p).gran.random", "Random")], tint: PlatinumStyle.amber)
                PlatinumKnobGroup(title: "STEREO", toggle: "\(p).gran.stereoOn", mode: "\(p).gran.stereoMode",
                                  knobs: [("\(p).gran.pan", "Pan"), ("\(p).gran.spread", "Spread")])
            }
        }
    }
}

private struct PlatinumSampler: View {
    let p: String
    let data: PlatinumSourceData?
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let region = (face.value("\(p).smp.start") / 100, face.value("\(p).smp.end") / 100)
        let loop = face.on("\(p).smp.loopOn") ? [face.value("\(p).smp.loopStart") / 100, face.value("\(p).smp.loopEnd") / 100] : []
        VStack(spacing: 8) {
            PlatinumElementTop(caption: "SAMPLE WAVEFORM",
                               knobs: [("\(p).smp.vol", "Volume"), ("\(p).smp.start", "Start"), ("\(p).smp.end", "End"), ("\(p).smp.tune", "Tune")]) {
                PlatinumWave(overview: data?.overview ?? [], marks: loop, region: region)
            } keys: {
                PlatinumToggle(id: "\(p).smp.on").frame(width: 46)
            }
            HStack(spacing: 6) {
                PlatinumKnobGroup(title: "PLAYBACK", toggle: "\(p).smp.playOn", mode: "\(p).smp.playMode",
                                  knobs: [("\(p).smp.speed", "Speed"), ("\(p).smp.fine", "Fine")])
                PlatinumKnobGroup(title: "LOOP", toggle: "\(p).smp.loopOn", mode: "\(p).smp.loopMode",
                                  knobs: [("\(p).smp.loopStart", "Start"), ("\(p).smp.loopEnd", "End"), ("\(p).smp.xfade", "Crossfade")],
                                  tint: PlatinumStyle.amber)
                PlatinumGroup("KEYMAP") {
                    HStack(spacing: 5) {
                        PlatinumToggle(id: "\(p).smp.keyOn", height: 22).frame(width: 46)
                        PlatinumChoice(id: "\(p).smp.keyMode", height: 22)
                    }
                    HStack(spacing: 2) {
                        PlatinumKnob(id: "\(p).smp.root", label: "Root", size: 30, text: { NoteName.of(Int($0.rounded())) }).frame(maxWidth: .infinity)
                        PlatinumKnob(id: "\(p).smp.velocity", label: "Velocity", size: 30).frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }
}

private struct PlatinumVA: View {
    let p: String
    @EnvironmentObject private var face: FaceState

    var body: some View {
        VStack(spacing: 8) {
            PlatinumElementTop(caption: "OSCILLATOR WAVEFORM",
                               knobs: [("\(p).va.vol", "Volume"), ("\(p).va.sym", "Sym"), ("\(p).va.sync", "Sync"), ("\(p).va.phase", "Phase")]) {
                PlatinumOscillator(wave: face.index("\(p).va.wave"), sym: face.value("\(p).va.sym") / 100, sync: face.value("\(p).va.sync") / 100)
            } keys: {
                PlatinumToggle(id: "\(p).va.on").frame(width: 46)
                PlatinumChoice(id: "\(p).va.wave")
            }
            HStack(spacing: 6) {
                PlatinumKnobGroup(title: "OSCILLATOR", toggle: "\(p).va.oscOn", mode: "\(p).va.wave",
                                  knobs: [("\(p).va.coarse", "Coarse"), ("\(p).va.fine", "Fine")])
                PlatinumKnobGroup(title: "UNISON", toggle: "\(p).va.uniOn", mode: "\(p).va.uniMode",
                                  knobs: [("\(p).va.uniVoices", "Voices"), ("\(p).va.uniDetune", "Detune"), ("\(p).va.uniSpread", "Spread")],
                                  tint: PlatinumStyle.amber)
                PlatinumKnobGroup(title: "OUTPUT", toggle: "\(p).va.outOn", mode: "\(p).va.outMode",
                                  knobs: [("\(p).va.pan", "Pan"), ("\(p).va.width", "Width")])
            }
        }
    }
}

/// SOURCE X FILTERS: three per-voice filters in series or parallel, and the route.
struct PlatinumSourceFilters: View {
    let source: Int
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let p = "pt.\(Platinum.sources[source])"
        PlatinumSection("SOURCE \(Platinum.sourceNames[source]) FILTERS") {
            HStack(spacing: 5) {
                let parallel = face.index("\(p).sf.routing") == 1
                PlatinumKey(title: "Series", on: !parallel, height: 26) { face.tap("\(p).sf.routing", 0) }
                PlatinumKey(title: "Parallel", on: parallel, height: 26) { face.tap("\(p).sf.routing", 1) }
                PlatinumToggle(id: "\(p).sf.on", height: 26, dot: true).frame(width: 52)
            }
            ForEach(1...3, id: \.self) { f in PlatinumSourceFilterRow(p: p, filter: f) }
            Spacer(minLength: 0)
            PlatinumRouteMenu(source: source, prefix: "Route: ")
        }
    }
}

private struct PlatinumSourceFilterRow: View {
    let p: String
    let filter: Int
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        let f = "\(p).sf\(filter)"
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    PlatinumToggle(id: "\(f).on", title: "\(filter)", height: 22, dot: true).frame(width: 40)
                    PlatinumChoice(id: "\(f).type", height: 22)
                }
                Text(face.spec("\(f).cutoff").formatted(face.value("\(f).cutoff")))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(palette.textSecondary)
            }
            PlatinumKnob(id: "\(f).cutoff", label: "Cutoff", size: 26)
            PlatinumKnob(id: "\(f).res", label: "Res", size: 26)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.well.opacity(0.5)))
        .opacity(face.on("\(p).sf.on") ? 1 : 0.6)
    }
}

// MARK: Morph

private struct PlatinumMorphPage: View {
    let instance: KitInstance
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        let xfade = face.index("pt.morph.mode") == 1
        PlatinumSection(nil) {
            HStack(spacing: 8) {
                PlatinumCaption("SOURCE MORPH")
                PlatinumKey(title: "Morph", on: !xfade, height: 26) { face.tap("pt.morph.mode", 0) }.frame(width: 80)
                PlatinumKey(title: "XFade", on: xfade, height: 26) { face.tap("pt.morph.mode", 1) }.frame(width: 80)
                Spacer()
                PlatinumToggle(id: "pt.morph.on", title: "Source Blend", height: 24, dot: true).frame(width: 130)
            }
            HStack(spacing: 14) {
                VStack(spacing: 30) { corner(0); corner(2) }.frame(width: 150)
                VStack(spacing: 4) {
                    PlatinumParamXY(xID: "pt.morph.x", yID: "pt.morph.y")
                    Text("X \(Int(face.value("pt.morph.x").rounded())) % / Y \(Int(face.value("pt.morph.y").rounded())) %")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(palette.textSecondary)
                }
                VStack(spacing: 30) { corner(1); corner(3) }.frame(width: 150)
            }
            .opacity(face.on("pt.morph.on") ? 1 : 0.6)
        }
    }

    private func corner(_ s: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            PlatinumChip(text: Platinum.sourceNames[s], height: 20, on: face.on("pt.\(Platinum.sources[s]).on")).frame(width: 40)
            Text(PlatinumText.soundName(face.model.extras, source: s))
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
            PlatinumToggle(id: "pt.morph.inc\(Platinum.sourceNames[s])", title: "Include", height: 26)
        }
    }
}

// MARK: - Modulation strip

struct PlatinumModulationStrip: View {
    @ObservedObject var state: PlatinumFaceState
    var compact = false
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent

    var body: some View {
        PlatinumSection(nil) {
            HStack(spacing: 6) {
                PlatinumCaption("MODULATION").frame(width: 100, alignment: .leading)
                PlatinumKeyRow(options: PlatinumFaceState.ModTab.allCases.map(\.rawValue), selected: state.modTab.rawValue, height: 24) {
                    state.modTab = PlatinumFaceState.ModTab(rawValue: $0) ?? .envelope
                }
                .frame(maxWidth: 420)
                Spacer(minLength: 0)
                Text(perVoice ? "PER VOICE" : "GLOBAL")
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(1)
                    .foregroundStyle(perVoice ? accent : PlatinumStyle.amber.color(palette))
            }
            switch state.modTab {
            case .envelope: PlatinumEnvelopePane(state: state, compact: compact)
            case .lfo: PlatinumLFOPane(state: state, compact: compact)
            case .mseg: PlatinumMSEGPane(compact: compact)
            case .sequencer: PlatinumSequencerPane(compact: compact)
            case .matrix: PlatinumMatrixPane()
            }
        }
    }

    private var perVoice: Bool { !(state.modTab == .lfo && state.lfo == 2) }
}

/// The card on the left of a modulation pane: what it is, where it goes, and a way to add a route.
private struct PlatinumModCard: View {
    let title: String
    let picker: [String]
    let selected: Int
    let source: Int
    let pick: (Int) -> Void
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if picker.count > 1 {
                Menu {
                    ForEach(picker.indices, id: \.self) { i in Button(picker[i]) { pick(i) } }
                } label: {
                    HStack(spacing: 4) {
                        Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(palette.textPrimary)
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(palette.textSecondary)
                    }
                }
            } else {
                Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(palette.textPrimary)
            }
            ForEach(PlatinumText.routes(face, source: source), id: \.self) { line in
                Text(line).font(.system(size: 10.5)).foregroundStyle(palette.textSecondary).lineLimit(1)
            }
            if source > 0 {
                Menu {
                    ForEach(1..<Platinum.modDests.count, id: \.self) { d in
                        if Platinum.allowed(source: source, dest: d) {
                            Button(Platinum.modDests[d]) { PlatinumMatrix.add(face, source: source, dest: d) }
                        }
                    }
                } label: {
                    Text("+ Add modulation").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(accent)
                        .frame(minHeight: 30)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(width: 140, alignment: .topLeading)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.well.opacity(0.55)))
    }
}

private struct PlatinumEnvelopePane: View {
    @ObservedObject var state: PlatinumFaceState
    var compact: Bool
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let names = ["Amp Envelope", "Envelope 2", "Envelope 3"]
        let e = "pt.env\(state.envelope + 1)"
        let row = HStack(spacing: 8) {
            PlatinumModCard(title: names[state.envelope], picker: names, selected: state.envelope, source: state.envelope == 0 ? 0 : state.envelope) {
                state.envelope = $0
            }
            PlatinumScreen {
                PlatinumEnvelopeCurve(a: face.value("\(e).a"), d: face.value("\(e).d"), s: face.value("\(e).s") / 100, r: face.value("\(e).r"))
            }
            .frame(maxWidth: .infinity)
        }
        let knobs = HStack(spacing: 4) {
            PlatinumKnob(id: "\(e).a", label: "Attack", size: 34).frame(maxWidth: .infinity)
            PlatinumKnob(id: "\(e).d", label: "Decay", size: 34).frame(maxWidth: .infinity)
            PlatinumKnob(id: "\(e).s", label: "Sustain", size: 34).frame(maxWidth: .infinity)
            PlatinumKnob(id: "\(e).r", label: "Release", size: 34).frame(maxWidth: .infinity)
            if state.envelope == 0 { PlatinumKnob(id: "pt.env1.vel", label: "Velocity", size: 34).frame(maxWidth: .infinity) }
        }
        if compact {
            VStack(spacing: 8) { row.frame(height: 110); knobs }
        } else {
            HStack(spacing: 8) { row; knobs.frame(width: 360) }
        }
    }
}

private struct PlatinumLFOPane: View {
    @ObservedObject var state: PlatinumFaceState
    var compact: Bool
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let names = ["LFO 1", "LFO 2", "Global LFO"]
        let l = ["pt.lfo1", "pt.lfo2", "pt.glfo"][state.lfo]
        let synced = face.on("\(l).sync")
        let row = HStack(spacing: 8) {
            PlatinumModCard(title: names[state.lfo], picker: names, selected: state.lfo, source: [3, 4, 10][state.lfo]) { state.lfo = $0 }
            PlatinumScreen { PlatinumLFOCurve(shape: face.index("\(l).shape")) }
                .frame(maxWidth: .infinity)
        }
        let knobs = HStack(spacing: 6) {
            VStack(spacing: 5) {
                PlatinumChoice(id: "\(l).shape")
                PlatinumToggle(id: "\(l).sync", title: "Sync", height: 24, dot: true)
                if state.lfo < 2 { PlatinumToggle(id: "\(l).retrig", title: "Retrigger", height: 24, dot: true) }
            }
            .frame(width: 110)
            if synced {
                PlatinumChoice(id: "\(l).div").frame(width: 90)
            } else {
                PlatinumKnob(id: "\(l).rate", label: "Rate", size: 34).frame(maxWidth: .infinity)
            }
        }
        if compact {
            VStack(spacing: 8) { row.frame(height: 110); knobs }
        } else {
            HStack(spacing: 8) { row; knobs.frame(width: 300) }
        }
    }
}

private struct PlatinumMSEGPane: View {
    var compact: Bool
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let row = HStack(spacing: 8) {
            PlatinumModCard(title: "MSEG", picker: [], selected: 0, source: 5) { _ in }
            PlatinumScreen { PlatinumMSEGEditor() }
                .frame(maxWidth: .infinity)
        }
        let knobs = HStack(spacing: 6) {
            PlatinumKnob(id: "pt.mseg.time", label: "Time", size: 34).frame(maxWidth: .infinity)
            PlatinumKnob(id: "pt.mseg.points", label: "Points", size: 34).frame(maxWidth: .infinity)
            PlatinumToggle(id: "pt.mseg.loop", title: "Loop", height: 26, dot: true).frame(width: 80)
        }
        if compact {
            VStack(spacing: 8) { row.frame(height: 120); knobs }
        } else {
            HStack(spacing: 8) { row; knobs.frame(width: 260) }
        }
    }
}

private struct PlatinumSequencerPane: View {
    var compact: Bool
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let row = HStack(spacing: 8) {
            PlatinumModCard(title: "Sequencer", picker: [], selected: 0, source: 6) { _ in }
            PlatinumStepBars(ids: (1...16).map { "pt.seq.s\($0)" }, count: face.index("pt.seq.steps"), bipolar: true, playing: -1)
                .frame(maxWidth: .infinity)
        }
        let knobs = HStack(spacing: 6) {
            PlatinumKnob(id: "pt.seq.steps", label: "Steps", size: 34).frame(maxWidth: .infinity)
            PlatinumChoice(id: "pt.seq.div").frame(width: 80)
            PlatinumKnob(id: "pt.seq.glide", label: "Glide", size: 34).frame(maxWidth: .infinity)
        }
        if compact {
            VStack(spacing: 8) { row.frame(height: 120); knobs }
        } else {
            HStack(spacing: 8) { row; knobs.frame(width: 260) }
        }
    }
}

/// The 16 matrix slots: source, destination, amount. Per-voice sources can't reach the FX racks;
/// a slot set that way is marked and does nothing.
private struct PlatinumMatrixPane: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 5) {
                ForEach(1...Platinum.matrixSlots, id: \.self) { k in PlatinumMatrixRow(slot: k) }
            }
        }
        .stillWhileKnobsTurn()
    }
}

private struct PlatinumMatrixRow: View {
    let slot: Int
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        let src = face.index("pt.mx\(slot).src"), dst = face.index("pt.mx\(slot).dst")
        let allowed = Platinum.allowed(source: src, dest: dst)
        HStack(spacing: 5) {
            Text("\(slot)").font(.system(size: 10, design: .monospaced)).foregroundStyle(palette.textSecondary).frame(width: 18)
            PlatinumChoice(id: "pt.mx\(slot).src", height: 26)
            Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.textSecondary)
            PlatinumChoice(id: "pt.mx\(slot).dst", height: 26)
            PlatinumMatrixAmount(id: "pt.mx\(slot).amt").frame(width: 70)
            Text(src == 0 ? "" : (Platinum.isVoiceSource(src) ? "VOICE" : "GLOBAL"))
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(allowed ? palette.textSecondary : PlatinumStyle.rose.color(palette))
                .frame(width: 40)
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 7).fill(palette.well.opacity(allowed ? 0.5 : 0.25)))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(allowed ? Color.clear : PlatinumStyle.rose.color(palette).opacity(0.7), lineWidth: 1))
        .accessibilityHint(allowed ? "" : "A per-voice source can't reach an effect rack")
    }
}

/// A matrix amount as a horizontal bar from the centre that drags left and right.
private struct PlatinumMatrixAmount: View {
    let id: String
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    @State private var turning = false

    var body: some View {
        let spec = face.spec(id)
        let v = face.value(id)
        let state = face, id = self.id
        GeometryReader { g in
            let half = g.size.width / 2
            let w = CGFloat(v / 100) * half
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4).fill(palette.textPrimary.opacity(0.1))
                Rectangle().fill(accent.opacity(turning ? 1 : 0.75))
                    .frame(width: abs(w), height: g.size.height - 6)
                    .offset(x: w >= 0 ? half : half + w)
                Text(spec.formatted(v)).font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.textPrimary)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 26)
        .contentShape(Rectangle())
        .knobTurn(value: spec.normalized(v), screenTravel: true,
                  onBegin: { turning = true; state.begin() }, onChange: { state.set(id, spec.denormalized($0)) },
                  onEnd: { turning = false; state.end() }, onDoubleTap: { state.tap(id, 0) })
        .accessibilityElement()
        .accessibilityLabel(spec.label)
        .accessibilityValue(spec.formatted(v))
    }
}

/// Adds a matrix route from the modulation card: the first empty slot, or the one already
/// going there.
enum PlatinumMatrix {
    static func add(_ face: FaceState, source: Int, dest: Int) {
        let rows = (1...Platinum.matrixSlots).map { (k: $0, src: face.index("pt.mx\($0).src"), dst: face.index("pt.mx\($0).dst")) }
        guard let slot = rows.first(where: { $0.src == source && $0.dst == dest })?.k ?? rows.first(where: { $0.src == 0 })?.k else { return }
        face.model.setMany("add modulation") { v, _ in
            let d = face.definition
            v[d.i("pt.mx\(slot).src")] = Double(source)
            v[d.i("pt.mx\(slot).dst")] = Double(dest)
            if v[d.i("pt.mx\(slot).amt")] == 0 { v[d.i("pt.mx\(slot).amt")] = 50 }
        }
    }
}

// MARK: - Perform / Arp / Effects

struct PlatinumLowerStrip: View {
    let instance: KitInstance
    @ObservedObject var state: PlatinumFaceState
    var compact = false
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        PlatinumSection(nil) {
            HStack(spacing: 6) {
                PlatinumKeyRow(options: PlatinumFaceState.Lower.allCases.map(\.rawValue), selected: state.lower.rawValue, width: compact ? nil : 80, height: 26) {
                    state.lower = PlatinumFaceState.Lower(rawValue: $0) ?? .effects
                }
                if state.lower == .effects {
                    PlatinumKeyRow(options: Platinum.racks, selected: Platinum.racks[state.rack], width: compact ? nil : 46, height: 26) { r in
                        state.rack = Platinum.racks.firstIndex(of: r) ?? 0
                    }
                    .padding(.leading, compact ? 0 : 60)
                }
                Spacer(minLength: 0)
                if state.lower == .arp {
                    PlatinumToggle(id: "pt.arp.sync", title: "Sync", height: 24, dot: true).frame(width: 80)
                } else if state.lower == .effects {
                    Text("POST VOICE SUM").font(.system(size: 9, weight: .bold)).tracking(0.8)
                        .foregroundStyle(PlatinumStyle.rose.color(palette))
                }
            }
            switch state.lower {
            case .perform: PlatinumMacroGrid(columns: compact ? 4 : 8, size: 38)
            case .arp: PlatinumArpPane(instance: instance, compact: compact)
            case .effects: PlatinumRack(rack: state.rack, compact: compact)
            }
        }
    }
}

private struct PlatinumArpPane: View {
    let instance: KitInstance
    var compact: Bool
    @StateObject private var meter: PlatinumMeterPoll
    @EnvironmentObject private var face: FaceState

    init(instance: KitInstance, compact: Bool) {
        self.instance = instance
        self.compact = compact
        _meter = StateObject(wrappedValue: PlatinumMeterPoll(instance))
    }

    var body: some View {
        let knobs = HStack(spacing: 6) {
            VStack(spacing: 5) {
                PlatinumToggle(id: "pt.arp.on", title: "Arp", height: 24, dot: true)
                PlatinumChoice(id: "pt.arp.mode")
                PlatinumToggle(id: "pt.arp.latch", title: "Latch", height: 24, dot: true)
            }
            .frame(width: 92)
            if face.on("pt.arp.sync") {
                PlatinumKnob(id: "pt.arp.div", label: "Rate", size: 36, tint: PlatinumStyle.amber)
            } else {
                PlatinumKnob(id: "pt.arp.rate", label: "Rate", size: 36, tint: PlatinumStyle.amber)
            }
            PlatinumKnob(id: "pt.arp.gate", label: "Gate", size: 36, tint: PlatinumStyle.amber)
            PlatinumKnob(id: "pt.arp.swing", label: "Swing", size: 36, tint: PlatinumStyle.amber)
            PlatinumKnob(id: "pt.arp.octaves", label: "Octaves", size: 36, tint: PlatinumStyle.amber)
            PlatinumKnob(id: "pt.arp.steps", label: "Steps", size: 36, tint: PlatinumStyle.amber)
        }
        let bars = PlatinumStepBars(ids: (1...16).map { "pt.arp.v\($0)" }, count: face.index("pt.arp.steps"), bipolar: false, playing: meter.arpStep)
        if compact {
            VStack(spacing: 8) { knobs; bars.frame(height: 100) }
        } else {
            HStack(spacing: 10) { knobs.frame(width: 400); bars }
        }
    }
}

/// One FX rack's four slots (post voice sum).
private struct PlatinumRack: View {
    let rack: Int
    var compact: Bool

    var body: some View {
        let cols = compact ? 2 : 4
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: cols), spacing: 8) {
            ForEach(1...Platinum.slotsPerRack, id: \.self) { s in PlatinumFXSlot(rack: rack, slot: s) }
        }
    }
}

private struct PlatinumFXSlot: View {
    let rack: Int
    let slot: Int
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        let p = "pt.fx.\(Platinum.rackIDs[rack]).\(slot)"
        let type = face.index("\(p).type")
        let on = face.on("\(p).on")
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(String(format: "%02d", slot)).font(.system(size: 10, design: .monospaced)).foregroundStyle(palette.textSecondary)
                Menu {
                    ForEach(Platinum.fxTypes.indices, id: \.self) { t in
                        Button(t == 0 ? "Empty" : Platinum.fxTypes[t]) { PlatinumFXTypes.pick(face, prefix: p, type: t) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(type == 0 ? "Add effect" : Platinum.fxTypes[type]).font(.system(size: 13, weight: .bold)).foregroundStyle(palette.textPrimary)
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(palette.textSecondary)
                    }
                    .frame(minHeight: 30)
                }
                Spacer(minLength: 0)
                if type != 0 {
                    Button { face.tap("\(p).on", on ? 0 : 1) } label: {
                        Circle().fill(on ? PlatinumStyle.teal.color(palette) : palette.textSecondary.opacity(0.4)).frame(width: 8, height: 8)
                            .frame(width: 30, height: 30).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(on ? "Effect on" : "Effect off")
                }
            }
            if type != 0 {
                HStack(spacing: 2) {
                    ForEach(1...3, id: \.self) { k in
                        PlatinumKnob(id: "\(p).p\(k)", label: Platinum.fxKnobs[type][k - 1], size: 30, tint: PlatinumStyle.rose)
                            .frame(maxWidth: .infinity)
                    }
                }
                .opacity(on ? 1 : 0.55)
            } else {
                Spacer(minLength: 54)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(palette.textPrimary.opacity(0.13), lineWidth: 1))
    }
}

/// Picking an FX type: its three knobs start at that type's own values (one undo step).
enum PlatinumFXTypes {
    static func pick(_ face: FaceState, prefix p: String, type t: Int) {
        face.model.setMany("effect type") { v, _ in
            let d = face.definition
            v[d.i("\(p).type")] = Double(t)
            v[d.i("\(p).on")] = 1
            for k in 0..<3 { v[d.i("\(p).p\(k + 1)")] = Platinum.fxDefaults[t][k] }
        }
    }
}

/// The eight macros, named by the patch.
struct PlatinumMacroGrid: View {
    var columns: Int
    var size: CGFloat
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let names = PlatinumText.macroNames(face.model.extras)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 8) {
            ForEach(0..<Platinum.macroCount, id: \.self) { k in
                PlatinumKnob(id: "pt.macro\(k + 1)", label: names[k], size: size, tint: k == 3 || k == 7 ? PlatinumStyle.rose : nil)
            }
        }
    }
}

// MARK: - Simple page

struct PlatinumSimplePage: View {
    let instance: KitInstance
    @ObservedObject var state: PlatinumFaceState
    var notes: Bool
    var compact = false
    @EnvironmentObject private var face: FaceState

    var body: some View {
        PlatinumSection(nil) {
            HStack(spacing: 6) {
                PlatinumKeyRow(options: PlatinumFaceState.Lower.allCases.map(\.rawValue), selected: state.lower.rawValue, width: 80, height: 26) {
                    state.lower = PlatinumFaceState.Lower(rawValue: $0) ?? .perform
                }
                Spacer(minLength: 0)
            }
            switch state.lower {
            case .perform: perform
            case .arp: PlatinumArpPane(instance: instance, compact: compact)
            case .effects: PlatinumRack(rack: state.rack, compact: compact)
            }
        }
    }

    @ViewBuilder private var perform: some View {
        if compact {
            VStack(alignment: .leading, spacing: 12) {
                PlatinumTransformPad(instance: instance, state: state).frame(height: 220)
                PlatinumCaption("MACROS")
                PlatinumMacroGrid(columns: 4, size: 44)
                if notes { PlatinumXYPerformance().frame(height: 160); PlatinumPatchNotes() }
            }
        } else {
            VStack(spacing: 12) {
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        PlatinumCaption("TRANSFORM PAD")
                        PlatinumTransformPad(instance: instance, state: state)
                    }
                    .frame(width: 440)
                    VStack(alignment: .leading, spacing: 6) {
                        PlatinumCaption("MACROS")
                        PlatinumMacroGrid(columns: 4, size: notes ? 58 : 44)
                        if !notes { PlatinumSnapshotSave(instance: instance, state: state) }
                    }
                }
                .frame(maxHeight: notes ? CGFloat(290) : CGFloat.infinity)
                if notes {
                    Divider()
                    HStack(alignment: .top, spacing: 18) {
                        VStack(alignment: .leading, spacing: 6) {
                            PlatinumCaption("XY PERFORMANCE")
                            PlatinumXYPerformance()
                        }
                        .frame(width: 440)
                        VStack(alignment: .leading, spacing: 6) {
                            PlatinumCaption("PATCH NOTES")
                            PlatinumPatchNotes()
                            PlatinumSnapshotSave(instance: instance, state: state)
                        }
                    }
                }
            }
        }
    }
}

/// The transform pad: tap a snapshot to recall it; drag across the pad to blend the snapshots
/// round the finger. One undo step per tap or drag.
private struct PlatinumTransformPad: View {
    let instance: KitInstance
    @ObservedObject var state: PlatinumFaceState
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    @State private var gate = PressGate()
    @State private var puck: CGPoint? = nil
    @State private var moved = false

    var body: some View {
        let selected = face.index("pt.snap.sel")
        GeometryReader { g in
            let cw = g.size.width / CGFloat(PlatinumSnapshots.columns), ch = g.size.height / CGFloat(PlatinumSnapshots.rows)
            ZStack(alignment: .topLeading) {
                ForEach(0..<PlatinumSnapshots.count, id: \.self) { k in
                    let col = k % PlatinumSnapshots.columns, row = k / PlatinumSnapshots.columns
                    let on = selected == k + 1
                    VStack(alignment: .leading) {
                        HStack {
                            Text(String(format: "%02d", k + 1)).font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(on ? accent : palette.textSecondary)
                            Spacer()
                            if PlatinumSnapshots.isSaved(k, face.model.extras) {
                                Circle().fill(PlatinumStyle.amber.color(palette)).frame(width: 5, height: 5)
                            }
                        }
                        Spacer()
                        Text(PlatinumSnapshots.names[k]).font(.system(size: 16, weight: .bold))
                            .foregroundStyle(on ? accent : palette.textPrimary)
                            .frame(maxWidth: .infinity)
                        Spacer()
                    }
                    .padding(8)
                    .frame(width: cw - 5, height: ch - 5)
                    .stockHybridKey(on: on, accent: accent, fill: on ? accent.opacity(0.16) : palette.control.opacity(0.7), corner: 9)
                    .offset(x: CGFloat(col) * cw, y: CGFloat(row) * ch)
                    .accessibilityElement()
                    .accessibilityLabel("Snapshot \(PlatinumSnapshots.names[k])")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { recall(k) }
                }
                if let puck {
                    Circle().strokeBorder(accent, lineWidth: 2).frame(width: 22, height: 22)
                        .overlay(Circle().fill(accent).frame(width: 7, height: 7))
                        .offset(x: puck.x - 11, y: puck.y - 11)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    guard gate.admit(d.startLocation) else { return }
                    let travelled = hypot(d.location.x - d.startLocation.x, d.location.y - d.startLocation.y)
                    guard travelled > 6 || moved else { return }
                    if !moved { moved = true; face.begin() }
                    let p = CGPoint(x: min(max(d.location.x, 0), g.size.width), y: min(max(d.location.y, 0), g.size.height))
                    puck = p
                    blend(x: Double(p.x / max(g.size.width, 1)), y: Double(p.y / max(g.size.height, 1)))
                }
                .onEnded { d in
                    let real = gate.end(d.startLocation)
                    if moved {
                        moved = false
                        face.end()
                    } else if real {
                        let col = min(PlatinumSnapshots.columns - 1, max(0, Int(d.location.x / max(cw, 1))))
                        let row = min(PlatinumSnapshots.rows - 1, max(0, Int(d.location.y / max(ch, 1))))
                        recall(row * PlatinumSnapshots.columns + col)
                    }
                })
        }
    }

    private func recall(_ k: Int) {
        puck = nil
        let x = face.model.extras, values = face.model.values
        let macros = PlatinumSnapshots.macros(k, extras: x, values: values)
        let base = PlatinumSnapshots.base(x, values: values)
        state.snapshot = k
        face.model.setMany("snapshot \(PlatinumSnapshots.names[k])") { v, extras in
            if extras.numbers["snap.base"] == nil { extras.numbers["snap.base"] = base }
            for (i, m) in macros.enumerated() { v[Platinum.macro[i]] = m }
            v[Platinum.snapSel] = Double(k + 1)
        }
    }

    private func blend(x: Double, y: Double) {
        let ex = face.model.extras, values = face.model.values
        let macros = PlatinumSnapshots.blend(x: x, y: y, extras: ex, values: values)
        let base = PlatinumSnapshots.base(ex, values: values)
        face.model.setMany("transform") { v, extras in
            if extras.numbers["snap.base"] == nil { extras.numbers["snap.base"] = base }
            for (i, m) in macros.enumerated() { v[Platinum.macro[i]] = m }
            v[Platinum.snapSel] = 0
        }
    }
}

/// Save snapshot: the macros now become the picked snapshot (one undo step).
private struct PlatinumSnapshotSave: View {
    let instance: KitInstance
    @ObservedObject var state: PlatinumFaceState
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        HStack(spacing: 6) {
            Text("Drag between snapshots to blend").font(.system(size: 10.5)).foregroundStyle(palette.textSecondary)
            Spacer(minLength: 4)
            Menu {
                ForEach(0..<PlatinumSnapshots.count, id: \.self) { k in
                    Button("Save as \(PlatinumSnapshots.names[k])") { save(k) }
                }
            } label: {
                PlatinumChip(text: "Save snapshot", menu: true)
            }
            .frame(width: 150)
        }
    }

    private func save(_ k: Int) {
        let now = Platinum.macro.map { face.model.values[$0] }
        let base = PlatinumSnapshots.base(face.model.extras, values: face.model.values)
        face.model.setMany("save snapshot") { v, x in
            if x.numbers["snap.base"] == nil { x.numbers["snap.base"] = base }
            x.numbers["snap.\(k + 1)"] = now
            v[Platinum.snapSel] = Double(k + 1)
        }
        state.snapshot = k
    }
}

/// Two XY pads, labelled by the matrix rows they drive.
private struct PlatinumXYPerformance: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        HStack(spacing: 10) {
            PlatinumParamXY(xID: "pt.xy1.x", yID: "pt.xy1.y", xLabel: "X: " + target(21), yLabel: "Y: " + target(22))
            PlatinumParamXY(xID: "pt.xy2.x", yID: "pt.xy2.y", tint: PlatinumStyle.rose.color(palette),
                            xLabel: "X: " + target(23), yLabel: "Y: " + target(24))
        }
    }

    /// The destinations an XY source drives, from the matrix.
    private func target(_ source: Int) -> String {
        let dests = (1...Platinum.matrixSlots).compactMap { k -> String? in
            face.index("pt.mx\(k).src") == source && face.index("pt.mx\(k).dst") > 0 ? Platinum.modDests[face.index("pt.mx\(k).dst")] : nil
        }
        return dests.isEmpty ? "unassigned" : dests.joined(separator: ", ")
    }
}

private struct PlatinumPatchNotes: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent

    var body: some View {
        let p = face.model.extras.strings["preset"].flatMap { PlatinumPresets.preset(named: $0) }
        VStack(alignment: .leading, spacing: 8) {
            Text(p?.name ?? "Init Patch").font(.system(size: 18, weight: .bold)).foregroundStyle(palette.textPrimary)
            Text(p?.notes ?? "A single VA saw on source A, ready to shape.")
                .font(.system(size: 12)).foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                ForEach(p?.tags ?? [], id: \.self) { t in
                    HStack(spacing: 4) {
                        Circle().fill(accent).frame(width: 4, height: 4)
                        Text(t).font(.system(size: 9, weight: .bold)).foregroundStyle(palette.textPrimary)
                    }
                    .padding(.horizontal, 7).frame(height: 20)
                    .background(RoundedRectangle(cornerRadius: 5).strokeBorder(palette.textPrimary.opacity(0.2)))
                }
            }
        }
    }
}

// MARK: - Browse

struct PlatinumBrowser: View {
    let instance: KitInstance
    @ObservedObject var state: PlatinumFaceState
    var compact = false
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        let list = shown
        PlatinumSection("PRESET BROWSER") {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(palette.textSecondary)
                    TextField("Search presets", text: $state.search)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7).fill(palette.well.opacity(0.85)))
                Menu {
                    ForEach(collections, id: \.self) { c in Button(c) { state.collection = c } }
                } label: { PlatinumChip(text: state.collection, menu: true) }
                    .frame(width: 170)
            }
            if compact {
                VStack(spacing: 6) {
                    columnRow
                    presetTable(list).frame(height: 260)
                }
            } else {
                HStack(spacing: 6) {
                    columnRow.frame(width: 330)
                    presetTable(list)
                }
            }
            Text("\(list.count) preset\(list.count == 1 ? "" : "s") shown")
                .font(.system(size: 9.5, design: .monospaced)).foregroundStyle(palette.textSecondary)
        }
    }

    private var columnRow: some View {
        HStack(spacing: 6) {
            PlatinumFilterColumn(title: "Category", items: ["All"] + PlatinumPreset.categories, selected: $state.category)
            PlatinumFilterColumn(title: "Subcategory", items: ["All"] + PlatinumPreset.subcategories, selected: $state.subcategory)
            PlatinumFilterColumn(title: "Character", items: ["All"] + PlatinumPreset.characters, selected: $state.character)
        }
    }

    private var collections: [String] {
        ["All Collections"] + Array(Set(PlatinumPresets.all.flatMap(\.tags))).sorted()
    }

    private var shown: [PlatinumPreset] {
        let q = state.search.trimmingCharacters(in: .whitespaces).lowercased()
        return PlatinumPresets.all.filter { p in
            (state.category == "All" || p.category == state.category)
                && (state.subcategory == "All" || p.subcategory == state.subcategory)
                && (state.character == "All" || p.character == state.character)
                && (state.collection == "All Collections" || p.tags.contains(state.collection))
                && (q.isEmpty || p.name.lowercased().contains(q) || p.tags.contains { $0.lowercased().contains(q) } || p.notes.lowercased().contains(q))
        }
    }

    private func presetTable(_ list: [PlatinumPreset]) -> some View {
        let loaded = face.model.extras.strings["preset"] ?? ""
        return VStack(spacing: 0) {
            HStack {
                Text("Preset").frame(maxWidth: .infinity, alignment: .leading)
                Text("Category").frame(width: 80, alignment: .leading)
                Text("Character").frame(width: 80, alignment: .leading)
                Text("Rating").frame(width: 70, alignment: .leading)
            }
            .font(.system(size: 9.5, weight: .semibold)).foregroundStyle(palette.textSecondary)
            .padding(.horizontal, 8).frame(height: 22)
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: 2) {
                    ForEach(list, id: \.name) { p in PlatinumPresetRow(instance: instance, preset: p, loaded: p.name == loaded) }
                }
            }
            if list.isEmpty {
                Text("No preset matches. Clear the search or pick All.")
                    .font(.system(size: 11)).foregroundStyle(palette.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 8).fill(palette.well.opacity(0.5)))
    }
}

private struct PlatinumFilterColumn: View {
    let title: String
    let items: [String]
    @Binding var selected: String
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(palette.textSecondary).padding(.leading, 6).frame(height: 22)
            ForEach(items, id: \.self) { i in
                PlatinumKey(title: i, on: selected == i, height: 26) { selected = i }
            }
            Spacer(minLength: 0)
        }
        .padding(4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 8).fill(palette.well.opacity(0.5)))
    }
}

private struct PlatinumPresetRow: View {
    let instance: KitInstance
    let preset: PlatinumPreset
    let loaded: Bool
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent

    var body: some View {
        Button { PlatinumPresetLoader.load(preset, into: instance) } label: {
            HStack {
                Text(preset.name).font(.system(size: 12.5, weight: loaded ? .bold : .medium))
                    .foregroundStyle(loaded ? accent : palette.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(preset.category).frame(width: 80, alignment: .leading)
                Text(preset.character).frame(width: 80, alignment: .leading)
                Text(String(repeating: "★", count: preset.rating) + String(repeating: "☆", count: max(0, 5 - preset.rating)))
                    .foregroundStyle(PlatinumStyle.amber.color(palette))
                    .frame(width: 70, alignment: .leading)
            }
            .font(.system(size: 11))
            .foregroundStyle(palette.textPrimary)
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 6).fill(loaded ? accent.opacity(0.16) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(preset.name), \(preset.category), \(preset.character), \(preset.rating) stars")
        .accessibilityAddTraits(loaded ? .isSelected : [])
    }
}

// MARK: - Words the face writes

enum PlatinumText {
    static func soundName(_ x: KitExtras, source s: Int) -> String {
        let key = Platinum.sources[s]
        guard let file = x.strings["file.\(key)"], !file.isEmpty else { return "No sound" }
        return x.strings["name.\(key)"] ?? PlatinumGenerated.name(file)
    }

    /// The elements switched on ("ADD + SPEC"), or the source being off.
    static func elementSummary(_ face: FaceState, source s: Int) -> String {
        let key = Platinum.sources[s]
        let short = ["ADD", "SPEC", "PITCH", "FORM", "GRAN", "SAMPLER", "VA"]
        let on = Platinum.elementKeys.indices.filter { face.on("pt.\(key).\(Platinum.elementKeys[$0]).on") }.map { short[$0] }
        return on.isEmpty ? "NO ELEMENTS" : on.joined(separator: " + ")
    }

    static func macroNames(_ x: KitExtras) -> [String] {
        if let p = x.strings["preset"].flatMap({ PlatinumPresets.preset(named: $0) }) { return p.macroNames }
        return Platinum.defaultMacroNames
    }

    /// The matrix routes from a modulation source ("→ Main F1 Cutoff 60 %").
    static func routes(_ face: FaceState, source: Int) -> [String] {
        guard source > 0 else { return ["Velocity → Level"] }
        let lines = (1...Platinum.matrixSlots).compactMap { k -> String? in
            guard face.index("pt.mx\(k).src") == source else { return nil }
            let d = face.index("pt.mx\(k).dst")
            guard d > 0 else { return nil }
            return "→ \(Platinum.modDests[d]) \(Int(face.value("pt.mx\(k).amt").rounded())) %"
        }
        return lines.isEmpty ? ["Not routed yet"] : Array(lines.prefix(3))
    }
}
