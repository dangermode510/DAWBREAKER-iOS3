// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// The instrument faces' HUD layout: a slim bar of sections, the instrument's display as large as
// the face allows, one floating HUD docked at the display's foot (flat rings, sliders, switches,
// menus; what does not fit waits behind More, which widens the HUD to the right), and the keyboard.
// The HUD slides up into place and back down, and More slides open and shut, on one spring.

/// Face dials draw flat (track, value arc, dot, value inside; no raised cap) under a HUD face.
private struct FaceFlatDialKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var faceFlatDial: Bool {
        get { self[FaceFlatDialKey.self] }
        set { self[FaceFlatDialKey.self] = newValue }
    }
}

/// One control in a HUD section. Labels are written as shown (sentence case).
indirect enum FaceHUDItem {
    /// A flat ring, dragged up and down.
    case ring(String, String, FaceFormat = .auto)
    /// A horizontal slider (levels).
    case slider(String, String, FaceFormat = .auto)
    /// An on / off switch.
    case toggle(String, String)
    /// A drop-down over a stepped value; `names` writes a step (nil = the parameter's own names).
    case choice(String, String, ((Int) -> String)? = nil)
    /// `on` while the toggle parameter is on, else `off` (a rate in Hz or a note value under SYNC).
    case either(String, FaceHUDItem, FaceHUDItem)

    func resolved(_ face: FaceState) -> FaceHUDItem {
        if case .either(let toggle, let on, let off) = self { return (face.on(toggle) ? on : off).resolved(face) }
        return self
    }

    var isContinuous: Bool {
        switch self {
        case .ring, .slider: return true
        default: return false
        }
    }
    var isToggle: Bool { if case .toggle = self { return true } else { return false } }
    var isChoice: Bool { if case .choice = self { return true } else { return false } }
}

struct FaceHUDSection {
    let title: String
    let items: [FaceHUDItem]

    init(_ title: String, _ items: [FaceHUDItem]) {
        self.title = title
        self.items = items
    }

    /// Attack, decay, sustain, release; with `sync`, the note values while its SYNC is on, and the
    /// SYNC switch itself.
    static func envelope(_ title: String, _ ids: [String], times: FaceFormat, sync: FaceEnvSync? = nil,
                         extra: [FaceHUDItem] = []) -> FaceHUDSection {
        let names = ["Attack", "Decay", "Sustain", "Release"]
        var items: [FaceHUDItem] = (0..<4).map { k -> FaceHUDItem in
            let plain = FaceHUDItem.ring(ids[k], names[k], k == 2 ? .auto : times)
            if let sync, let note = sync.knob(k) { return .either(sync.toggle, .ring(note, names[k]), plain) }
            return plain
        }
        items += extra
        if let sync { items.append(.toggle(sync.toggle, "Sync")) }
        return FaceHUDSection(title, items)
    }

    /// Voices, bend range, glide, volume and legato (`prefix.voices` …), as FaceVoiceControls had them.
    static func voice(_ prefix: String, voicesUnit: String = "", menus: Bool = false) -> FaceHUDSection {
        let counts: [FaceHUDItem] = menus
            ? [.choice("\(prefix).voices", "Voices"), .choice("\(prefix).bend", "Bend", { "\($0) st" })]
            : [.ring("\(prefix).voices", "Voices", .count(voicesUnit)), .ring("\(prefix).bend", "Bend range", .count("st"))]
        return FaceHUDSection("Voice", counts + [.ring("\(prefix).glide", "Glide"), .slider("\(prefix).volume", "Volume"),
                                                 .toggle("\(prefix).mono", "Legato")])
    }
}

/// A face laid out as section bar, display with the HUD at its foot, and what goes under (the keyboard).
struct FaceHUDLayout<Display: View, Below: View>: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let sections: [FaceHUDSection]
    /// Keys at the bar's right (an Import audio key).
    var trailing: AnyView?
    let display: Display
    let below: Below
    @State private var section = 0
    @State private var open = true
    @State private var more = false
    /// The width of the display area and of the HUD's own controls (what More widens from).
    @State private var boxW: CGFloat = 0
    @State private var mainW: CGFloat = 0
    /// The width the More part takes once open (measured at its full size, so it can slide out from behind the wall).
    @State private var moreW: CGFloat = 0
    /// The height of the HUD's own controls: the More part is held to it.
    @State private var mainH: CGFloat = 0

    init(sections: [FaceHUDSection], trailing: AnyView? = nil, @ViewBuilder display: () -> Display, @ViewBuilder below: () -> Below) {
        self.sections = sections
        self.trailing = trailing
        self.display = display()
        self.below = below()
    }

    /// Only a deliberate selection or More action animates, never analyzer values.
    private var motion: Animation { Motion.animation(.folder) }

    var body: some View {
        VStack(spacing: 6) {
            bar
            ZStack(alignment: .bottom) {
                display.frame(maxWidth: .infinity, maxHeight: .infinity)
                if open, sections.indices.contains(section) {
                    hud(sections[section])
                        // Reserve More's full right footprint while closed as well as open.
                        .alignmentGuide(HorizontalAlignment.center) { d in
                            guard boxW > 0, mainW > 0 else { return d[HorizontalAlignment.center] }
                            let fullWidth = max(mainW + moreW, d.width)
                            let lead = max(10, min(boxW / 2 - mainW / 2, boxW - 10 - fullWidth))
                            return boxW / 2 - lead
                        }
                        .padding(.bottom, 10)
                        .transition(.hudReveal)
                }
            }
            .background(GeometryReader { g in
                Color.clear.onAppear { boxW = g.size.width }.onChange(of: g.size.width) { boxW = $0 }
            })
            below
        }
        .environment(\.faceFlatDial, true)
    }

    // MARK: The slim bar

    private var bar: some View {
        HStack(spacing: 2) {
            ForEach(sections.indices, id: \.self) { i in
                let lit = i == section
                Button {
                    withAnimation(motion) {
                        if lit { open.toggle() } else { section = i; open = true }
                        more = false
                    }
                } label: {
                    VStack(spacing: 3) {
                        Text(sections[i].title)
                            .font(.system(size: 12, weight: lit ? .bold : .semibold))
                            .foregroundStyle(lit ? palette.textPrimary : palette.textSecondary)
                            .lineLimit(1)
                        Capsule().fill(lit && open ? accent : Color.clear).frame(height: 2)
                    }
                    .padding(.horizontal, 8)
                    .frame(minWidth: 44, minHeight: 24)
                    .fingerTouch()
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(lit ? .isSelected : [])
            }
            Spacer(minLength: 8)
            if let trailing { trailing }
        }
        .padding(.horizontal, 4)
        .frame(height: 24)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.textPrimary.opacity(0.08)).frame(height: 1) }
    }

    // MARK: The HUD

    /// One panel: a header across its whole width (name, menus, More, ✕), the section's own controls,
    /// and, while More is open, the rest of them beside those on the right at the same height: they come
    /// out from behind a wall at the HUD's own right edge as the HUD widens.
    private func hud(_ sec: FaceHUDSection) -> some View {
        let items = sec.items.map { $0.resolved(face) }
        let knobs = items.filter(\.isContinuous), toggles = items.filter(\.isToggle), menus = items.filter(\.isChoice)
        let rest = Array(knobs.dropFirst(4)) + Array(menus.dropFirst(2)) + Array(toggles.dropFirst(4))
        return VStack(spacing: 0) {
            header(sec.title, menus: Array(menus.prefix(2)), hasMore: !rest.isEmpty)
            rule
            HStack(alignment: .top, spacing: 0) {
                controls(knobs: Array(knobs.prefix(4)), toggles: Array(toggles.prefix(4)))
                    .background(GeometryReader { g in
                        Color.clear.onAppear { mainW = g.size.width; mainH = g.size.height }
                            .onChange(of: g.size) { mainW = $0.width; mainH = $0.height }
                    })
                if !rest.isEmpty {
                    // Reveal the extra controls in their final positions to the right.
                    HStack(spacing: 0) {
                        Rectangle().fill(palette.textPrimary.opacity(0.1)).frame(width: 1).padding(.vertical, 10)
                        moreBody(rest, lanes: (knobs: !knobs.isEmpty, toggles: !toggles.isEmpty))
                    }
                    .fixedSize()
                    .frame(height: mainH > 0 ? mainH : nil, alignment: .top)
                    .background(GeometryReader { g in
                        Color.clear.onAppear { moreW = g.size.width }.onChange(of: g.size.width) { moreW = $0 }
                    })
                    .frame(width: more ? moreW : 0, alignment: .leading)
                    .clipped()
                    .allowsHitTesting(more)
                    .accessibilityHidden(!more)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .modifier(FaceHUDGlass())
        .fixedSize()
    }

    private func header(_ title: String, menus: [FaceHUDItem], hasMore: Bool) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12.5, weight: .bold)).foregroundStyle(palette.textPrimary).lineLimit(1)
            ForEach(menus.indices, id: \.self) { cell(menus[$0]) }
            Spacer(minLength: 8)
            if hasMore {
                Button { withAnimation(motion) { more.toggle() } } label: {
                    HStack(spacing: 3) {
                        // Points the way the HUD slides: right to open, back left to close.
                        Image(systemName: more ? "chevron.left" : "chevron.right").font(.system(size: 10, weight: .bold))
                        Text("More").font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(minWidth: 72, minHeight: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(more ? accent.opacity(0.3) : palette.textPrimary.opacity(0.07)))
                    .fingerTouch()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(more ? "Hide more controls" : "More controls")
            }
            Button { withAnimation(motion) { open = false; more = false } } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 30, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(palette.textPrimary.opacity(0.06)))
                    .fingerTouch()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close controls")
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
    }

    private func controls(knobs: [FaceHUDItem], toggles: [FaceHUDItem]) -> some View {
        VStack(spacing: 0) {
            if !knobs.isEmpty {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(knobs.indices, id: \.self) { cell(knobs[$0]) }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
            }
            if !toggles.isEmpty {
                HStack(spacing: 6) {
                    ForEach(toggles.indices, id: \.self) { cell(toggles[$0]) }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
                .padding(.top, knobs.isEmpty ? 10 : 0)
            }
        }
        .frame(minWidth: 260)
    }

    /// What does not fit in the HUD's own controls, in the HUD's own lanes so it never makes the HUD taller:
    /// values and menus in the row of values, switches in the row of switches (with no row of values,
    /// everything shares the switch row; with no switch row, switches join the row of values).
    private func moreBody(_ items: [FaceHUDItem], lanes: (knobs: Bool, toggles: Bool)) -> some View {
        let switches = items.filter(\.isToggle), rest = items.filter { !$0.isToggle }
        let top = lanes.knobs ? (lanes.toggles ? rest : items) : [], foot = lanes.knobs ? (lanes.toggles ? switches : []) : items
        return VStack(alignment: .leading, spacing: 0) {
            if !top.isEmpty {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(top.indices, id: \.self) { cell(top[$0]) }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
            }
            if !foot.isEmpty {
                HStack(spacing: 6) {
                    ForEach(foot.indices, id: \.self) { cell(foot[$0]) }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
                .padding(.top, top.isEmpty ? 10 : 0)
            }
        }
    }

    private var rule: some View {
        Rectangle().fill(palette.textPrimary.opacity(0.1)).frame(height: 1).padding(.horizontal, 10)
    }

    private var hudInkPalette: ColorPalette {
        var p = palette
        p.spatial = ShellTheme.isSpatial
        p.solidGlass = p.solidGlass || ColorPalette.current.solidGlass
        return p
    }

    @ViewBuilder private func cell(_ item: FaceHUDItem) -> some View {
        switch item {
        case .ring(let id, let label, let format):
            KitFaceKnob(id, size: 50, label: label, top: true, format: format, labelSize: 11).frame(width: 84).spatialInkPlate(hudInkPalette)
        case .slider(let id, let label, let format):
            FaceHUDSlider(id: id, label: label, format: format).spatialInkPlate(hudInkPalette)
        case .toggle(let id, let label):
            FaceHUDSwitch(id: id, label: label).spatialInkPlate(hudInkPalette)
        case .choice(let id, let label, let names):
            FaceHUDChoice(id: id, label: label, names: names).spatialInkPlate(hudInkPalette)
        case .either:
            EmptyView()     // sections are resolved before they are laid out (`hud`)
        }
    }
}

/// Option 1 — the same thin smoked material as the floating shell windows,
/// in neutral gray rather than a color wash. Existing header/foot rules are
/// the second layer. A light-toned editor keeps its existing dark lettering
/// readable with neutral light pigment; dark plugin faces remain dark.
struct FaceHUDGlass: ViewModifier {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    let corner: CGFloat
    let darkFace: Bool

    init(corner: CGFloat = 14, darkFace: Bool = false) {
        self.corner = corner
        self.darkFace = darkFace
    }

    func body(content: Content) -> some View {
        var material = palette
        material.spatial = true     // a HUD uses thin glass even inside a plain plug-in face
        material.solidGlass = palette.solidGlass || reduceTransparency || contrast == .increased
        let light = palette.isLight && !darkFace
        let ink = light ? HUDSmoke.light : HUDSmoke.dark
        let tint = Color(.sRGB, red: ink.r, green: ink.g, blue: ink.b)
        let edge = light ? Color.black.opacity(HUDSmoke.edge.a) : Color.white.opacity(HUDSmoke.edge.a)
        let shape = RoundedRectangle(cornerRadius: corner)
        return content
            .background {
                if palette.crayon {
                    CrayonFacePaper().clipShape(shape)
                } else {
                    SmokedGlassSurface(shape: shape, palette: material, cover: ShellTheme.isSpatial ? HUDSmoke.clearCover : HUDSmoke.cover, pigment: tint)
                        .environment(\.colorScheme, light ? .light : .dark)
                }
            }
            .overlay {
                if palette.crayon { CrayonFaceEdge(corner: corner).stroke(CrayonFaceArt.ink, lineWidth: 0.9).allowsHitTesting(false).accessibilityHidden(true) }
                else { shape.strokeBorder(edge, lineWidth: 1).allowsHitTesting(false).accessibilityHidden(true) }
            }
    }
}

/// A parameter on a horizontal slider: the name, the value, and a track the finger sets directly.
/// A double tap on the name puts the default back.
struct FaceHUDSlider: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let id: String
    let label: String
    var format: FaceFormat = .auto
    @State private var dragging = false
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()

    init(id: String, label: String, format: FaceFormat = .auto) {
        self.id = id
        self.label = label
        self.format = format
    }

    var body: some View {
        let spec = face.spec(id)
        let value = face.value(id)
        let n = spec.normalized(value)
        let parts = format.parts(value, spec)
        let state = face
        let id = self.id
        VStack(alignment: .leading, spacing: 3) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(palette.textSecondary).lineLimit(1)
                Text(parts.value + (parts.unit.map { " " + $0 } ?? ""))
                    .font(.system(size: 15, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { state.tap(id, spec.defaultValue) }
            GeometryReader { g in
                let w = max(g.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.textPrimary.opacity(0.16)).frame(height: 3)
                    Capsule().fill(accent).frame(width: w * n, height: 3)
                    RoundedRectangle(cornerRadius: 1.5).fill(palette.textPrimary).frame(width: 4, height: 16).offset(x: w * n - 2)
                }
                .frame(width: w, height: 22)
                // The track draws 22 pt tall; the finger gets the gap above it and the cell's padding
                // below it as well (33 pt), without moving anything in the drawing.
                .contentShape(Path(CGRect(x: 0, y: -3, width: w, height: 33)))
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard pressGate.admit(drag.startLocation) else { return }
                        if !dragging { dragging = true; state.begin() }
                        state.set(id, spec.denormalized(min(max(drag.location.x / w, 0), 1)))
                    }
                    .onEnded { drag in
                        guard pressGate.end(drag.startLocation) else { return }
                        if dragging { state.end() }
                        dragging = false
                    })
            }
            .frame(height: 22)
        }
        .padding(.horizontal, 10)
        .frame(width: 150)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(spec.formatted(value))
        .accessibilityAdjustableAction { direction in
            state.begin()
            state.set(id, spec.denormalized(min(max(n + (direction == .increment ? 0.02 : -0.02), 0), 1)))
            state.end()
        }
    }
}

/// An on / off parameter as a pill with a switch in it.
struct FaceHUDSwitch: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let id: String
    let label: String

    init(id: String, label: String) {
        self.id = id
        self.label = label
    }

    var body: some View {
        let on = face.on(id)
        Button { face.tap(id, on ? 0 : 1) } label: {
            HStack(spacing: 8) {
                Capsule().fill(on ? accent : palette.textPrimary.opacity(0.22)).frame(width: 26, height: 15)
                    .overlay(alignment: on ? .trailing : .leading) {
                        Circle().fill(Color.white).frame(width: 11, height: 11).padding(2)
                    }
                Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.textPrimary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(width: 124, height: 32)
            .background(RoundedRectangle(cornerRadius: 9).fill(on ? accent.opacity(0.24) : palette.textPrimary.opacity(0.07)))
            .animation(.easeOut(duration: 0.16), value: on)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A stepped parameter as a drop-down: its name, then the step it is on.
struct FaceHUDChoice: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    let id: String
    let label: String
    var names: ((Int) -> String)?

    init(id: String, label: String, names: ((Int) -> String)? = nil) {
        self.id = id
        self.label = label
        self.names = names
    }

    private func name(_ i: Int, _ spec: ParameterSpec) -> String {
        if let names { return names(i) }
        return spec.stepNames.indices.contains(i) ? spec.stepNames[i] : "\(i)"
    }

    var body: some View {
        let spec = face.spec(id)
        let current = face.index(id)
        let lo = Int(spec.minimum.rounded()), hi = max(lo, Int(spec.maximum.rounded()))
        Menu {
            ForEach(lo...hi, id: \.self) { i in
                Button { face.tap(id, Double(i)) } label: {
                    if i == current { Label(name(i, spec), systemImage: "checkmark") } else { Text(name(i, spec)) }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(palette.textSecondary).lineLimit(1)
                Text(name(current, spec)).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(palette.textPrimary).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold)).foregroundStyle(palette.textSecondary)
            }
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(RoundedRectangle(cornerRadius: 5).fill(palette.textPrimary.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .fixedSize()
        .accessibilityLabel(label)
        .accessibilityValue(name(current, spec))
    }
}

extension View {
    /// A key's touch area grows to a finger's 44 pt without changing how big it is drawn or laid out.
    func fingerTouch() -> some View {
        modifier(FingerTouch())
    }
}

private struct FingerTouch: ViewModifier {
    @State private var size: CGSize = .zero

    func body(content: Content) -> some View {
        let dx = max(0, (44 - size.width) / 2), dy = max(0, (44 - size.height) / 2)
        content
            .background(GeometryReader { g in
                Color.clear.onAppear { size = g.size }.onChange(of: g.size) { size = $0 }
            })
            .padding(.horizontal, dx).padding(.vertical, dy)
            .contentShape(Rectangle())
            .padding(.horizontal, -dx).padding(.vertical, -dy)
    }
}
