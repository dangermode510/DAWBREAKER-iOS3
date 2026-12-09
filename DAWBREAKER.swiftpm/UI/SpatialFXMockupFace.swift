// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The approved plug-in faces, drawn from their layouts (UI/SpatialFXMockupData.swift)
//
// A stock plug-in with an approved layout opens on it: its pages, then rows and columns of live
// displays and control plates, exactly as laid out. Each plate names its controls by the layout's
// own parameter names; `SpatialFXMockupBinding` ties those to the plug-in's real parameters once
// (by name first, then by kind, range and number), so every control drives the real parameter map.
// Parameters the layout doesn't place are never lost: MORE shows them. CLASSIC shows the previous
// face, with every editor it had (sample loading, pads, step grids); NEW FACE comes back.

// MARK: Layout data

struct SpatialFXMockup: Decodable {
    let name: String
    let sub: String
    let params: [SpatialFXMockupParam]
    let pages: [SpatialFXMockupPage]
}

struct SpatialFXMockupParam: Decodable {
    /// "k" knob, "t" switch, "s" choices.
    let k: String
    let l: String
    let lo: Double?
    let hi: Double?
    let n: Int?
}

struct SpatialFXMockupPage: Decodable {
    let t: String?
    /// The page's power switch, by the layout's parameter name.
    let pw: String?
    /// The band keys that change what the page shows: one layout per key.
    let key: String?
    let v: [SpatialFXMockupNode]
}

struct SpatialFXMockupNode: Decodable {
    /// "r" side by side, "c" stacked, "s" a display, "p" a plate of controls.
    let t: String
    let k: [SpatialFXMockupChild]?
    let title: String?
    let shows: String?
    let tabs: [String]?
    let tabShows: [String]?
    let labs: [String]?
    let cols: Int?
    let keys: [String]?
    let big: Double?
    let sl: Bool?
    let id: String?
}

struct SpatialFXMockupChild: Decodable {
    /// A share of the room, or points when over 20.
    let w: Double
    let n: SpatialFXMockupNode
}

enum SpatialFXMockups {
    /// Every approved layout, by plug-in name (decoded once, on first use).
    static let all: [String: SpatialFXMockup] = {
        guard let data = SpatialFXMockupData.json.data(using: .utf8),
              let list = try? JSONDecoder().decode([SpatialFXMockup].self, from: data) else { return [:] }
        var map: [String: SpatialFXMockup] = [:]
        for m in list { map[m.name.uppercased()] = m }
        return map
    }()

    /// The approved layout for a stock audio plug-in, if it has one.
    static func layout(for d: KitDefinition) -> SpatialFXMockup? {
        guard d.kind == .audioEffect else { return nil }
        return all[d.name.uppercased()]
    }

    private static let bindKey = "mockup.binding"

    /// The layout's parameter names tied to this instance's parameters (worked out once per instance).
    @MainActor static func binding(_ instance: KitInstance, _ mock: SpatialFXMockup) -> SpatialFXMockupBinding {
        if let b = instance.cache[bindKey] as? SpatialFXMockupBinding { return b }
        let b = SpatialFXMockupBinding(mock, instance.definition.params.map(\.spec))
        instance.cache[bindKey] = b
        return b
    }
}

// MARK: Binding the layout's names to the real parameters

struct SpatialFXMockupBinding {
    /// Layout parameter name → parameter ID.
    let ids: [String: String]
    /// Every parameter, by ID.
    let specs: [String: ParameterSpec]
    /// The parameters no plate places, in the plug-in's own order (shown under MORE).
    let leftovers: [ParameterSpec]

    init(_ mock: SpatialFXMockup, _ all: [ParameterSpec]) {
        var specs: [String: ParameterSpec] = [:]
        for s in all { specs[s.id.rawValue] = s }
        let placed = Self.placed(mock)
        let wanted = mock.params.filter { placed.contains($0.l) }
        var pairs: [(score: Double, m: Int, a: Int)] = []
        for (mi, m) in wanted.enumerated() {
            for (ai, a) in all.enumerated() {
                let s = Self.score(m, a)
                guard s >= 4 else { continue }
                let order = abs(Double(mi) / Double(max(wanted.count, 1)) - Double(ai) / Double(max(all.count, 1)))
                pairs.append((s - order, mi, ai))
            }
        }
        pairs.sort { $0.score > $1.score }
        var ids: [String: String] = [:]
        var usedA = Set<Int>()
        var usedM = Set<Int>()
        for p in pairs where !usedA.contains(p.a) && !usedM.contains(p.m) {
            usedA.insert(p.a)
            usedM.insert(p.m)
            ids[wanted[p.m].l] = all[p.a].id.rawValue
        }
        self.ids = ids
        self.specs = specs
        leftovers = all.enumerated().filter { !usedA.contains($0.offset) }.map(\.element)
    }

    func spec(_ label: String) -> ParameterSpec? {
        guard let id = ids[label] else { return nil }
        return specs[id]
    }

    /// The layout names its plates and page switches use, on every page and band.
    private static func placed(_ mock: SpatialFXMockup) -> Set<String> {
        var out = Set<String>()
        func walk(_ n: SpatialFXMockupNode) {
            n.k?.forEach { walk($0.n) }
            n.labs?.forEach { out.insert(Self.name($0)) }
        }
        for p in mock.pages {
            p.v.forEach(walk)
            if let pw = p.pw { out.insert(pw) }
        }
        return out
    }

    /// "NAME~Shown" → "NAME".
    static func name(_ lab: String) -> String {
        lab.split(separator: "~", maxSplits: 1).first.map(String.init) ?? lab
    }

    private static func words(_ s: String) -> (letters: [String], number: Int?) {
        var letters: [String] = []
        var digits = ""
        var current = ""
        var number: Int?
        func flush() {
            if !current.isEmpty { letters.append(current) }
            if !digits.isEmpty { number = Int(digits) }
            current = ""
            digits = ""
        }
        for ch in s.lowercased() {
            if ch.isLetter {
                if !digits.isEmpty { flush() }
                current.append(ch)
            } else if ch.isNumber {
                if !current.isEmpty { letters.append(current); current = "" }
                digits.append(ch)
            } else {
                flush()
            }
        }
        flush()
        return (letters, number)
    }

    private static func squashed(_ s: String) -> String {
        String(s.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private static func kind(_ a: ParameterSpec) -> String {
        if a.unit == .toggle { return "t" }
        if !a.stepNames.isEmpty { return "s" }
        return "k"
    }

    private static func near(_ x: Double, _ y: Double) -> Bool {
        abs(x - y) <= max(0.001, 0.01 * max(abs(x), abs(y)))
    }

    private static func score(_ m: SpatialFXMockupParam, _ a: ParameterSpec) -> Double {
        if squashed(m.l) == squashed(a.label) { return 100 }
        guard m.k == kind(a) else { return 0 }
        let mine = words(m.l)
        let theirs = words(a.label + " " + a.id.rawValue)
        var s: Double = 0
        for w in mine.letters {
            if theirs.letters.contains(w) {
                s += 3
            } else if theirs.letters.contains(where: { $0.hasPrefix(w) || (w.count > 2 && w.hasPrefix($0) && $0.count > 2) }) {
                s += w.count > 1 ? 2 : 1
            }
        }
        if let n = mine.number {
            if let t = theirs.number { s += n == t ? 2 : -4 } else { s -= 1 }
        }
        switch m.k {
        case "k":
            if let lo = m.lo, let hi = m.hi { s += near(lo, a.minimum) && near(hi, a.maximum) ? 3 : -2 }
        case "s":
            let count = a.stepNames.filter { !$0.isEmpty }.count
            if let n = m.n { s += n == count ? 3 : -2 }
        default:
            break
        }
        return s
    }
}

// MARK: The face

/// Opens on the approved layout; CLASSIC shows the previous face.
struct SpatialFXMockupFaces: View {
    let instance: KitInstance
    let mock: SpatialFXMockup
    let classic: (@MainActor (KitInstance) -> AnyView)?
    @State private var showClassic: Bool

    private static let key = "mockup.classic"
    /// The approved layouts' canvas, without their title strip (the window has its own).
    static let design = CGSize(width: 1200, height: 690)

    init(instance: KitInstance, mock: SpatialFXMockup, classic: (@MainActor (KitInstance) -> AnyView)?) {
        self.instance = instance
        self.mock = mock
        self.classic = classic
        _showClassic = State(initialValue: classic != nil && (instance.cache[SpatialFXMockupFaces.key] as? Bool ?? false))
    }

    var body: some View {
        if showClassic, let classic {
            VStack(spacing: 0) {
                HStack {
                    Spacer(minLength: 0)
                    SpatialFXPageKey(title: "NEW FACE", on: false) { show(false) }
                        .frame(width: 110, height: 28)
                        .accessibilityHint("Shows the new face")
                }
                .padding(.horizontal, 10)
                .frame(height: 38)
                classic(instance)
            }
        } else {
            let accent = instance.definition.accent
            InstrumentFaceRoot(instance: instance, accent: FaceAccent(light: accent, dark: accent),
                               design: Self.design, live: false) {
                SpatialFXMockupFace(mock: mock, classic: classic == nil ? nil : { show(true) })
            }
        }
    }

    private func show(_ on: Bool) {
        instance.cache[Self.key] = on
        showClassic = on
    }
}

struct SpatialFXMockupFace: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let mock: SpatialFXMockup
    let classic: (() -> Void)?
    @State private var page = 0
    @State private var more = false
    @State private var bands: [String: Int] = [:]

    var body: some View {
        let d = face.definition
        let binding = SpatialFXMockups.binding(face.instance, mock)
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader(d.name, mock.sub.isEmpty ? d.subtitle : mock.sub, status: "") {
                HStack(spacing: 8) {
                    if !binding.leftovers.isEmpty {
                        SpatialFXPageKey(title: "MORE", on: more) { more.toggle() }
                            .frame(width: 88, height: 32)
                            .accessibilityHint("Every control the layout doesn't show")
                    }
                    if let classic {
                        SpatialFXPageKey(title: "CLASSIC", on: false, action: classic)
                            .frame(width: 104, height: 32)
                            .accessibilityHint("Shows the previous face")
                    }
                }
            }
            if more {
                ScrollView(.vertical, showsIndicators: false) {
                    SpatialFXControlPlate(title: "More", specs: binding.leftovers, perRow: 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if mock.pages.count > 1 {
                    pageBar(binding).frame(height: 40)
                }
                SpatialFXMockupNodeView(node: current, context: context(binding))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var current: SpatialFXMockupNode {
        let p = mock.pages[min(page, mock.pages.count - 1)]
        let i = p.key.flatMap { bands[$0] } ?? 0
        return p.v[min(i, p.v.count - 1)]
    }

    private func context(_ binding: SpatialFXMockupBinding) -> SpatialFXMockupContext {
        SpatialFXMockupContext(binding: binding, typeID: face.definition.typeID, bands: bands) { id, i in
            bands[id] = i
        }
    }

    private func pageBar(_ binding: SpatialFXMockupBinding) -> some View {
        HStack(spacing: 7) {
            ForEach(mock.pages.indices, id: \.self) { i in
                let p = mock.pages[i]
                HStack(spacing: 0) {
                    if let pw = p.pw, let spec = binding.spec(pw) {
                        let id = spec.id.rawValue
                        let on = face.on(id)
                        Button { face.tap(id, on ? 0 : 1) } label: {
                            Circle()
                                .fill(on ? accent : Color.white.opacity(0.14))
                                .frame(width: 10, height: 10)
                                .padding(4)
                                .background(Circle().fill(Color.black.opacity(0.6)))
                                .frame(width: 38, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(p.t ?? "") power")
                        .accessibilityValue(on ? "On" : "Off")
                    }
                    SpatialFXPageKey(title: p.t ?? "PAGE \(i + 1)", on: page == i) { page = i }
                }
            }
        }
    }
}

struct SpatialFXMockupContext {
    let binding: SpatialFXMockupBinding
    let typeID: String
    let bands: [String: Int]
    let pick: (String, Int) -> Void
}

/// One piece of a layout: rows and columns share the room by weight (points when over 20).
struct SpatialFXMockupNodeView: View {
    let node: SpatialFXMockupNode
    let context: SpatialFXMockupContext

    var body: some View {
        switch node.t {
        case "r", "c":
            GeometryReader { g in
                let across = node.t == "r"
                let parts = node.k ?? []
                let sizes = Self.lengths(parts, total: across ? g.size.width : g.size.height)
                if across {
                    HStack(spacing: Self.gap) {
                        ForEach(parts.indices, id: \.self) { i in
                            SpatialFXMockupNodeView(node: parts[i].n, context: context)
                                .frame(width: sizes[i], height: g.size.height)
                        }
                    }
                } else {
                    VStack(spacing: Self.gap) {
                        ForEach(parts.indices, id: \.self) { i in
                            SpatialFXMockupNodeView(node: parts[i].n, context: context)
                                .frame(width: g.size.width, height: sizes[i])
                        }
                    }
                }
            }
        case "s":
            SpatialFXMockupScreen(node: node, typeID: context.typeID)
        default:
            SpatialFXMockupPlate(node: node, context: context)
        }
    }

    static let gap: CGFloat = 9

    static func lengths(_ parts: [SpatialFXMockupChild], total: CGFloat) -> [CGFloat] {
        let fixed = parts.reduce(CGFloat(0)) { $0 + ($1.w > 20 ? CGFloat($1.w) : 0) }
        let shares = parts.reduce(CGFloat(0)) { $0 + ($1.w > 20 ? 0 : CGFloat($1.w)) }
        let room = max(0, total - gap * CGFloat(max(parts.count - 1, 0)) - fixed)
        return parts.map { $0.w > 20 ? CGFloat($0.w) : room * CGFloat($0.w) / max(shares, 0.001) }
    }
}

/// A live display, with its view keys when the layout gives it several.
struct SpatialFXMockupScreen: View {
    @EnvironmentObject private var face: FaceState
    let node: SpatialFXMockupNode
    let typeID: String
    @State private var tab = 0

    var body: some View {
        let title = node.title ?? ""
        if node.shows == "turbine", typeID == "danger.stockflanger" {
            SpatialFXWell(title: title) { turbine }
        } else if let tabs = node.tabs, let kinds = node.tabShows, tabs.count == kinds.count, !tabs.isEmpty {
            let kind = SpatialFXDisplay(rawValue: kinds[min(tab, kinds.count - 1)]) ?? .wave
            SpatialFXDisplayView(kind: kind, title: title.isEmpty ? kind.title : title)
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 4) {
                        ForEach(tabs.indices, id: \.self) { i in
                            SpatialFXPageKey(title: tabs[i], on: tab == i) { tab = i }
                                .frame(width: max(64, CGFloat(tabs[i].count) * 7.5 + 20), height: 22)
                        }
                    }
                    .padding(.top, 3)
                    .padding(.trailing, 6)
                }
        } else {
            let kind = SpatialFXDisplay(rawValue: node.shows ?? "") ?? .wave
            SpatialFXDisplayView(kind: kind, title: title.isEmpty ? kind.title : title)
        }
    }

    private var turbine: some View {
        let sync = face.on("flanger.sync")
        return FlangerTurbine(rate: sync ? TempoSync.hz(tempo: ModuleClock.tempo, division: face.index("flanger.division")) : face.value("flanger.rate"),
                              depth: face.value("flanger.depth") / 100,
                              delay: face.spec("flanger.delay").normalized(face.value("flanger.delay")),
                              feedback: face.value("flanger.feedback") / 100)
    }
}

/// A plate of controls in the layout's grid; band keys over it when the layout has them.
struct SpatialFXMockupPlate: View {
    let node: SpatialFXMockupNode
    let context: SpatialFXMockupContext

    var body: some View {
        let labs = node.labs ?? []
        let cols = max(1, node.cols ?? labs.count)
        let rows = max(1, (labs.count + cols - 1) / cols)
        let title = node.title ?? ""
        FacePlate(title.isEmpty ? nil : title, titleSize: 12, padding: 6, fit: false) {
            VStack(spacing: 6) {
                if let keys = node.keys, let id = node.id {
                    let on = context.bands[id] ?? 0
                    HStack(spacing: 5) {
                        ForEach(keys.indices, id: \.self) { i in
                            SpatialFXPageKey(title: keys[i], on: on == i) { context.pick(id, i) }
                        }
                    }
                    .frame(height: 30)
                }
                if !labs.isEmpty {
                    VStack(spacing: 4) {
                        ForEach(0..<rows, id: \.self) { r in
                            HStack(spacing: 4) {
                                ForEach(0..<cols, id: \.self) { c in
                                    let i = r * cols + c
                                    cell(i < labs.count ? labs[i] : nil)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private func cell(_ lab: String?) -> some View {
        if let lab, let spec = context.binding.spec(SpatialFXMockupBinding.name(lab)) {
            SpatialFXMockupControl(spec: spec, title: Self.title(lab, spec), big: node.big != nil)
        } else {
            Color.clear
        }
    }

    /// The layout's own caption, or the parameter's name where the layout used a short code.
    private static func title(_ lab: String, _ spec: ParameterSpec) -> String {
        let parts = lab.split(separator: "~", maxSplits: 1).map(String.init)
        if parts.count > 1 { return parts[1] }
        let name = parts.first ?? ""
        let coded = name.count <= 4 && name.contains(where: \.isNumber)
        return coded ? spec.label : name
    }
}

/// One control, sized to its cell: a switch, keys or a menu for choices, else a knob.
struct SpatialFXMockupControl: View {
    let spec: ParameterSpec
    let title: String
    let big: Bool

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let id = spec.id.rawValue
            let names = spec.stepNames
            Group {
                if spec.unit == .toggle {
                    FaceLatch(id, title: title, width: max(40, min(w - 6, 140)), height: max(24, min(36, h - 4)))
                } else if !names.isEmpty {
                    let shown = names.filter { !$0.isEmpty }.count
                    VStack(spacing: 5) {
                        FaceLabel(title, size: 10, secondary: true)
                        if shown <= 4, w >= CGFloat(shown) * 46 {
                            FaceKeys(id, height: max(24, min(30, h - 22)), fontSize: 10.5, look: .solid, lamp: false)
                                .frame(width: max(40, w - 6))
                        } else {
                            FaceMenu(id, width: max(60, min(w - 6, 160))) { i in names.indices.contains(i) ? names[i] : "" }
                        }
                    }
                } else {
                    KitFaceKnob(id, size: max(24, min(w * 0.62, h - 46, big ? 100 : 76)), label: title, labelSize: 10.5)
                }
            }
            .frame(width: w, height: h)
        }
    }
}
