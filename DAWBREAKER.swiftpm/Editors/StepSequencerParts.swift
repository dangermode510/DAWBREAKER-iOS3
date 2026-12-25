// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Step Sequencer window parts (the approved mock-up's face)
//
// Editors/BeatSequencerView.swift lays these out. The face is flat and dark, as in the mock-up:
// rounded chips on the panel, grouped keys in one dark tray, the picked key a filled accent pill,
// lanes as rows of flat cells in the lane's own track colour (unlit cells a dim tint of it).
// Every control has a tooltip (`.help`), an accessibility label and value, and a touch target of
// at least 28 pt. Every edit goes through Model/Session+StepSequencer.swift: one undo step (a drag
// lands as one at its end).

/// The face's shared pieces: flat chips and trays from the palette's roles.
enum StepFace {
    static let corner: CGFloat = 9
    static let chipHeight: CGFloat = 34
    /// The kit strip's icon colour and the pattern strip's (the mock-up's orange and cyan).
    static let kitTint = Color(red: 0.98, green: 0.62, blue: 0.16)
    static let patternTint = Color(red: 0.16, green: 0.80, blue: 0.90)
    /// MIDI IN / OUT lamps and the play key; the record key.
    static let go = Color(red: 0.24, green: 0.82, blue: 0.36)
    static let rec = Color(red: 0.92, green: 0.22, blue: 0.22)

    static func hairline(_ p: ColorPalette) -> Color { p.textSecondary.opacity(0.16) }
}

extension View {
    /// A flat key or chip: the palette's control fill with a hairline edge; lit = the accent.
    func stepChip(_ p: ColorPalette, lit: Bool = false, tint: Color? = nil, corner: CGFloat = StepFace.corner) -> some View {
        background(RoundedRectangle(cornerRadius: corner, style: .continuous).fill(lit ? (tint ?? p.accent) : p.control))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(lit ? Color.clear : StepFace.hairline(p), lineWidth: 1))
    }

    /// A tray holding several keys (the mock-up's darker rounded group).
    func stepTray(_ p: ColorPalette, corner: CGFloat = 11) -> some View {
        padding(4)
            .background(RoundedRectangle(cornerRadius: corner, style: .continuous).fill(p.well))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(StepFace.hairline(p), lineWidth: 1))
    }

    /// An inspector card.
    func stepCard(_ p: ColorPalette) -> some View {
        padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(p.well))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(StepFace.hairline(p), lineWidth: 1))
    }
}

/// An icon key's face (optionally with a label and a trailing ▾ for a menu).
struct StepIconLabel: View {
    let icon: String
    var text: String? = nil
    var menu = false
    var lit = false
    var tint: Color? = nil
    var width: CGFloat? = nil
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(lit ? .white : (tint ?? palette.textPrimary))
            if let text { Text(text).font(.system(size: 12, weight: .semibold)).lineLimit(1).foregroundStyle(lit ? .white : palette.textPrimary) }
            if menu { Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.textSecondary) }
        }
        .padding(.horizontal, 11)
        .frame(minWidth: width ?? 40, minHeight: StepFace.chipHeight)
        .stepChip(palette, lit: lit)
        .contentShape(Rectangle())
    }
}

/// A dropdown chip: optional icon, the value, ▾.
struct StepDropChip: View {
    var icon: String? = nil
    let value: String
    var width: CGFloat? = nil
    var outline: Color? = nil
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.textPrimary) }
            Text(value).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.textPrimary).lineLimit(1).minimumScaleFactor(0.7)
            if width != nil { Spacer(minLength: 0) }
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.textSecondary)
        }
        .padding(.horizontal, 10)
        .frame(width: width, height: StepFace.chipHeight)
        .stepChip(palette)
        .overlay(RoundedRectangle(cornerRadius: StepFace.corner, style: .continuous).strokeBorder(outline ?? .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
    }
}

// MARK: - The edit-mode bar

/// The edit modes in one tray: the picked mode a filled accent pill with its name, the others
/// icons. The mock-up's eight first; the rest behind the last key.
struct StepModeBar: View {
    @ObservedObject var state: StepSeqState
    @PaletteWatch() private var palette: ColorPalette

    static let primary: [StepEditMode] = [.onOff, .velocity, .note, .repeats, .gate, .loopStart, .tie, .condition]
    static let more: [StepEditMode] = StepEditMode.allCases.filter { !primary.contains($0) }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Self.primary) { m in key(m) }
            if Self.more.contains(state.mode) { key(state.mode) }
            Menu {
                ForEach(Self.more) { m in
                    Button { state.mode = m } label: {
                        if state.mode == m { MenuCheckedLabel(m.title) } else { Label(m.title, systemImage: m.icon) }
                    }
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .bold)).foregroundStyle(palette.textSecondary)
                    .frame(width: 40, height: 32).contentShape(Rectangle())
            }
            .help("More edit modes")
            .accessibilityLabel("More edit modes")
        }
        .stepTray(palette)
    }

    private func key(_ m: StepEditMode) -> some View {
        let on = state.mode == m
        return Button { state.mode = m } label: {
            HStack(spacing: 7) {
                Image(systemName: m.icon).font(.system(size: 14, weight: .semibold))
                if on { Text(m.title).font(.system(size: 12, weight: .semibold)).lineLimit(1) }
            }
            .foregroundStyle(on ? .white : palette.textPrimary)
            .padding(.horizontal, on ? 14 : 0)
            .frame(minWidth: 46, minHeight: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? palette.accent : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(m.title)
        .accessibilityLabel("Edit mode \(m.title)")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Value keys

/// Virtual children for a Canvas row: the hit/focus regions follow the visible cells exactly.
/// They're only accessibility elements, not a second layer of touch views or drawings.
struct StepAccessibleCells<Content: View>: View {
    let view: BeatViewport
    @ViewBuilder let content: (Int) -> Content

    var body: some View {
        HStack(spacing: 0) {
            ForEach(view.visibleSteps, id: \.self) { i in
                content(i)
                    .frame(width: max(0, min(view.width, view.x(ofStep: i + 1)) - max(0, view.x(ofStep: i))))
                    .frame(maxHeight: .infinity)
            }
        }
    }
}

/// A lane's (or subrow's) values in one edit mode, one Canvas of flat cells: bars for levels,
/// width for gate, dots for repeats, names for notes / rates / conditions / channels, filled
/// cells for toggles. Drag up / down sets the value; drag across draws a straight line through
/// the steps. Unlit steps of note modes show nothing and take nothing.
struct StepValueKeys: View {
    @State private var pressGate = PressGate()
    let mode: StepEditMode
    let values: [Int?]
    let lit: [Bool]
    let view: BeatViewport
    let patternSteps: Int
    let color: Color
    let paint: BeatPaint
    let fingers: BeatScroll
    /// The keys' height (value maths reads it).
    var height: CGFloat = 44
    /// The velocity lane's "unlit steps too": unlit steps take a value for when they light.
    var editsUnlit = false
    let onSet: ([Int: Int]) -> Void
    let onEnd: (String) -> Void
    var onTakeBack: () -> Void = {}
    var onPick: (Int) -> Void = { _ in }
    /// Discrete edits use the Session's undoable edit, never a delayed live-edit commit.
    var onTapValue: (Int, Int) -> Void = { _, _ in }
    var onTapReset: (Int) -> Void = { _ in }
    @State private var pendingTap: StepValueTap? = nil
    @State private var movedForReset = false


    @State private var first: (step: Int, value: Int)? = nil
    @State private var changed = false
    @State private var takenBack = false
    @State private var shown: Int? = nil
    @State private var toggleValue: Int? = nil
    @State private var toggleLast: Int? = nil
    @State private var toggleTouched: Set<Int> = []

    private static let pad: CGFloat = 3

    var body: some View {
        Canvas { ctx, size in
            let r = mode.range
            for i in view.visibleSteps where i < values.count {
                let cell = BeatLaneKeys.cellRect(step: i, view: view, height: size.height)
                let corner: CGFloat = 3
                var c = ctx
                if i >= patternSteps { c.opacity = 0.35 }
                c.fill(Path(roundedRect: cell, cornerRadius: corner), with: .color(color.opacity(0.16)))
                guard let v = values[i] else { continue }
                let litHere = lit.indices.contains(i) && lit[i]
                let ink = color.opacity(litHere || mode.isToggle ? 1 : 0.5)
                switch mode {
                case .onOff, .tie, .skip, .loopStart, .loopEnd:
                    if v != 0 { c.fill(Path(roundedRect: cell, cornerRadius: corner), with: .color(color)) }
                case .gate:
                    let w = max(2, cell.width * CGFloat(v) / 100)
                    c.fill(Path(roundedRect: CGRect(x: cell.minX, y: cell.minY, width: w, height: cell.height), cornerRadius: corner), with: .color(ink))
                    if shown == i && cell.width >= 16 {
                        c.draw(Text(mode.text(v)).font(.system(size: 9, weight: .bold)).foregroundColor(paint.text),
                               at: CGPoint(x: cell.midX, y: cell.midY), anchor: .center)
                    }
                case .repeats:
                    Self.dots(c, in: cell, count: v, color: ink)
                    if shown == i && cell.width >= 12 {
                        c.draw(Text("\(v)").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(paint.text),
                               at: CGPoint(x: cell.midX, y: cell.minY + 6), anchor: .center)
                    }
                case .note, .rate, .condition, .channel:
                    c.fill(Path(roundedRect: cell, cornerRadius: corner), with: .color(color.opacity(litHere ? 0.55 : 0.3)))
                    if view.keyWidth >= 18 || shown == i {
                        c.draw(Text(mode.text(v)).font(.system(size: 9, weight: .bold)).foregroundColor(paint.text),
                               at: CGPoint(x: cell.midX, y: cell.midY), anchor: .center)
                    }
                default:
                    // Levels: from the bottom, or from the middle for bipolar modes (offset, octave).
                    let span = Double(max(1, r.upperBound - r.lowerBound))
                    let f = CGFloat(Double(v - r.lowerBound) / span)
                    let bar: CGRect
                    if r.lowerBound < 0 {
                        let mid = cell.midY, y = cell.maxY - f * cell.height
                        bar = CGRect(x: cell.minX, y: min(mid, y), width: cell.width, height: max(2, abs(mid - y)))
                    } else {
                        let h = max(2, f * cell.height)
                        bar = CGRect(x: cell.minX, y: cell.maxY - h, width: cell.width, height: h)
                    }
                    c.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(ink))
                    if shown == i {
                        c.draw(Text(mode.text(v)).font(.system(size: 9, weight: .bold)).foregroundColor(paint.text),
                               at: CGPoint(x: cell.midX, y: max(cell.minY + 6, bar.minY - 6)), anchor: .center)
                    }
                }
            }
        }
        .frame(height: height)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    guard pressGate.admit(g.startLocation) else { return }
                    guard !takenBack else { return }
                    if fingers.twoFingers || PressDown.multiTouched { takeBack(); return }
                    if mode.isToggle {
                        if abs(g.translation.width) > 5 || abs(g.translation.height) > 5 || toggleValue != nil { dragToggle(g) }
                    } else if mode.supportsTapReset {
                        // Distinguish taps from actual motion without delaying a moving finger.
                        if movedForReset || hypot(Double(g.translation.width), Double(g.translation.height)) > StepValueTap.travel {
                            if !movedForReset { flushTap(); movedForReset = true }
                            drag(g)
                        }
                    } else { drag(g) }
                }
                .onEnded { g in
                    guard pressGate.end(g.startLocation) else { return }
                    defer {
                        takenBack = false; changed = false; first = nil; shown = nil; movedForReset = false
                        toggleValue = nil; toggleLast = nil; toggleTouched = []
                    }
                    if (fingers.twoFingers || PressDown.multiTouched) && !takenBack { takeBack() }
                    if takenBack { return }
                    if mode.supportsTapReset && !movedForReset && !changed {
                        receiveTap(at: g.location)
                        return
                    }
                    if toggleValue == nil, !changed, mode.isToggle, let k = view.step(at: g.location.x), k < values.count {
                        guard (mode != .loopStart && mode != .loopEnd) || k < patternSteps else { return }
                        onPick(k)
                        onSet([k: (values[k] ?? 0) != 0 ? 0 : 1])
                        onEnd(mode.title)
                        return
                    }
                    if changed { onEnd(mode.title) }
                }
        )
        .onDisappear { flushTap() }
        .accessibilityChildren {
            StepAccessibleCells(view: view) { i in
                if values.indices.contains(i), (i < patternSteps || mode == .onOff), let v = values[i] {
                    if mode.isToggle {
                        Button {
                            flushTap()
                            onPick(i)
                            onSet([i: v == 0 ? 1 : 0])
                            onEnd(mode.title)
                        } label: { Text("Step \(i + 1), \(mode.title)") }
                        .accessibilityValue(mode.text(v))
                    } else {
                        Text("Step \(i + 1), \(mode.title)")
                            .accessibilityValue(mode.text(v))
                            .accessibilityAdjustableAction { direction in
                                let delta: Int
                                switch direction {
                                case .increment: delta = 1
                                case .decrement: delta = -1
                                @unknown default: return
                                }
                                let next = min(mode.range.upperBound, max(mode.range.lowerBound, v + delta))
                                guard next != v else { return }
                                flushTap()
                                onPick(i)
                                onSet([i: next])
                                onEnd(mode.title)
                            }
                            .accessibilityActions {
                                if mode.supportsTapReset {
                                    Button("Reset value") {
                                        flushTap()
                                        onPick(i)
                                        onTapReset(i)
                                    }
                                }
                            }
                    }
                } else {
                    Text("Step \(i + 1), No \(mode.title) value")
                }
            }
        }
    }

    private func flushTap() {
        guard let tap = pendingTap else { return }
        pendingTap = nil
        onTapValue(tap.step, tap.value)
    }

    private func receiveTap(at point: CGPoint) {
        guard let k = view.step(at: point.x), k >= 0, k < patternSteps,
              values.indices.contains(k), values[k] != nil,
              lit.indices.contains(k), lit[k] else { flushTap(); return }
        let now = ProcessInfo.processInfo.systemUptime
        onPick(k)
        if let pending = pendingTap, pending.matches(step: k, time: now) {
            pendingTap = nil
            onTapReset(k)
        } else {
            flushTap()
            let tap = StepValueTap(step: k, value: value(at: point.y, height: height), time: now)
            pendingTap = tap
            DispatchQueue.main.asyncAfter(deadline: .now() + StepValueTap.window) {
                if pendingTap == tap { flushTap() }
            }
        }
    }

    /// Note repeats as dots: up to 4 a row, the rows centred in the cell.
    static func dots(_ c: GraphicsContext, in cell: CGRect, count n: Int, color: Color) {
        let perRow = min(4, max(1, n)), rows = max(1, (n + perRow - 1) / perRow)
        let gap = min(2, min(cell.width / CGFloat(perRow * 3), cell.height / CGFloat(rows * 3)))
        let d = max(0.5, min(5, min((cell.width - CGFloat(perRow - 1) * gap) / CGFloat(perRow),
                                   (cell.height - CGFloat(rows - 1) * gap) / CGFloat(rows))))
        let w = CGFloat(perRow) * d + CGFloat(perRow - 1) * gap, h = CGFloat(rows) * d + CGFloat(rows - 1) * gap
        for k in 0..<n {
            let x = cell.midX - w / 2 + CGFloat(k % perRow) * (d + gap)
            let y = cell.midY - h / 2 + CGFloat(k / perRow) * (d + gap)
            c.fill(Path(ellipseIn: CGRect(x: x, y: y, width: d, height: d)), with: .color(color))
        }
    }

    private func takeBack() {
        if changed { onTakeBack() }
        changed = false; takenBack = true; shown = nil
        // Scroll/pinch is never the second tap and must not perform a deferred edit.
        pendingTap = nil
    }

    /// A horizontal toggle drag paints/erases according to the first step. A loop marker is a
    /// singleton instead: dragging it moves it to each step under the finger, never toggles all.
    private func dragToggle(_ g: DragGesture.Value) {
        let x = min(max(0, g.location.x), view.width - 0.5)
        guard let k = view.step(at: x), values.indices.contains(k),
              let origin = view.step(at: g.startLocation.x), values.indices.contains(origin) else { return }
        let singleton = mode == .loopStart || mode == .loopEnd
        guard !singleton || k < patternSteps else { return }
        if toggleValue == nil {
            toggleValue = singleton ? 1 : ((values[origin] ?? 0) != 0 ? 0 : 1)
            toggleLast = origin
            onPick(origin)
        }
        guard let v = toggleValue, let last = toggleLast else { return }
        let candidates = singleton ? [k] : Array(min(last, k)...max(last, k))
        let out = candidates.filter { values.indices.contains($0) && (singleton || !toggleTouched.contains($0)) }
        if !singleton { toggleTouched.formUnion(out) }
        toggleLast = k
        shown = k
        guard !out.isEmpty else { return }
        changed = true
        onSet(Dictionary(uniqueKeysWithValues: out.map { ($0, v) }))
    }

    private func value(at y: CGFloat, height: CGFloat) -> Int {
        let span = max(1, height - 2 * Self.pad)
        let f = Double(min(1, max(0, (height - Self.pad - y) / span)))
        let r = mode.range
        return r.lowerBound + Int((f * Double(r.upperBound - r.lowerBound)).rounded())
    }

    private func drag(_ g: DragGesture.Value) {
        guard !mode.isToggle else { return }
        guard let k = view.step(at: min(max(0, g.location.x), view.width - 0.5)), k < values.count else { return }
        // Note modes edit lit steps only.
        if mode.needsNote && values[k] == nil && !editsUnlit { return }
        let v = value(at: g.location.y, height: height)
        var out: [Int: Int] = [k: v]
        if let f = first, abs(f.step - k) > 1 {
            let lo = min(f.step, k), hi = max(f.step, k)
            for (i, x) in StepEdit.ramp(Array(lo...hi), from: f.step < k ? f.value : v, to: f.step < k ? v : f.value)
                where i < values.count && (editsUnlit || !mode.needsNote || values[i] != nil) { out[i] = x }
        }
        if first == nil { first = (k, v); onPick(k) }
        shown = k
        changed = true
        onSet(out)
    }
}

/// An automation row: dim cells in the lane's colour and the values as a line through nodes; a
/// sliding step ramps to the next value, a held one stays until the next.
struct StepAutoKeys: View {
    @State private var pressGate = PressGate()
    let values: [Int: Double]
    let slides: Set<Int>
    let view: BeatViewport
    let patternSteps: Int
    let color: Color
    let paint: BeatPaint
    let fingers: BeatScroll
    var height: CGFloat = 40
    let onSet: ([Int: Double?]) -> Void
    let onEnd: () -> Void
    var onTakeBack: () -> Void = {}

    @State private var changed = false
    @State private var takenBack = false
    @State private var last: (step: Int, value: Double)? = nil

    var body: some View {
        Canvas { ctx, size in
            let top: CGFloat = 6, bottom = size.height - 6
            for i in view.visibleSteps {
                let cell = BeatLaneKeys.cellRect(step: i, view: view, height: size.height)
                var c = ctx
                if i >= patternSteps { c.opacity = 0.35 }
                c.fill(Path(roundedRect: cell, cornerRadius: 3), with: .color(color.opacity(0.16)))
            }
            func point(_ i: Int, _ v: Double) -> CGPoint {
                CGPoint(x: view.x(ofStep: i) + view.keyWidth / 2, y: bottom - CGFloat(v) * (bottom - top))
            }
            let set = values.keys.sorted()
            guard !set.isEmpty else { return }
            var line = Path()
            for (n, i) in set.enumerated() {
                let p = point(i, values[i] ?? 0)
                if n == 0 { line.move(to: p) } else {
                    let prev = set[n - 1]
                    if !slides.contains(prev) { line.addLine(to: CGPoint(x: p.x, y: point(prev, values[prev] ?? 0).y)) }
                    line.addLine(to: p)
                }
            }
            ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            for i in set where view.visibleSteps.contains(i) {
                let p = point(i, values[i] ?? 0)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(color))
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)), with: .color(paint.text))
            }
        }
        .frame(height: height)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    guard pressGate.admit(g.startLocation) else { return }
                    guard !takenBack else { return }
                    if fingers.twoFingers || PressDown.multiTouched { if changed { onTakeBack() }; takenBack = true; return }
                    guard let k = view.step(at: min(max(0, g.location.x), view.width - 0.5)) else { return }
                    let v = Double(min(1, max(0, (height - 6 - g.location.y) / max(1, height - 12))))
                    var out: [Int: Double?] = [k: v]
                    if let l = last, abs(l.step - k) > 1 {
                        let lo = min(l.step, k), hi = max(l.step, k)
                        for i in (lo + 1)..<hi { out[i] = l.value + (v - l.value) * Double(i - l.step) / Double(k - l.step) }
                    }
                    last = (k, v)
                    changed = true
                    onSet(out)
                }
                .onEnded { g in
                    guard pressGate.end(g.startLocation) else { return }
                    if (fingers.twoFingers || PressDown.multiTouched) && !takenBack {
                        if changed { onTakeBack() }
                        takenBack = true
                    }
                    if !takenBack && changed { onEnd() }
                    takenBack = false; changed = false; last = nil
                }
        )
        .accessibilityChildren {
            StepAccessibleCells(view: view) { i in
                if i < patternSteps {
                    let value = values[i]
                    Text("Step \(i + 1), Automation")
                        .accessibilityValue(value.map { "\(Int(($0 * 100).rounded())) percent" } ?? "Unset")
                        .accessibilityAdjustableAction { direction in
                            let delta: Double
                            switch direction {
                            case .increment: delta = 0.01
                            case .decrement: delta = -0.01
                            @unknown default: return
                            }
                            let next = min(1, max(0, (value ?? 0) + delta))
                            guard value != next else { return }
                            onSet([i: next])
                            onEnd()
                        }
                        .accessibilityAction(named: Text("Clear automation step")) {
                            guard value != nil else { return }
                            onSet([i: nil])
                            onEnd()
                        }
                } else {
                    Text("Step \(i + 1), Outside loop")
                }
            }
        }
    }
}

// MARK: - Mini map

/// The whole pattern at a glance (every lane's lit steps, tiny, in its colour), with the part on
/// screen outlined. Tap to show that bar (page edits are in the strip's … menu).
struct StepMiniMap: View {
    /// Each lane: its colour and its lit steps.
    let lanes: [StepMiniLane]
    let steps: Int
    let shown: Range<Int>
    let onGo: (Int) -> Void
    @PaletteWatch() private var palette: ColorPalette

    static let width: CGFloat = 96

    var body: some View {
        let pages = max(1, (steps + BeatSequencer.stepsPerBar - 1) / BeatSequencer.stepsPerBar)
        Canvas { ctx, size in
            guard steps > 0, !lanes.isEmpty else { return }
            let cw = size.width / CGFloat(steps), rh = size.height / CGFloat(lanes.count)
            for (r, lane) in lanes.enumerated() {
                for i in 0..<min(steps, lane.lit.count) where lane.lit[i] {
                    ctx.fill(Path(CGRect(x: CGFloat(i) * cw + 0.5, y: CGFloat(r) * rh + 0.5, width: max(1, cw - 1), height: max(1, rh - 1))),
                             with: .color(lane.color))
                }
            }
            let a = CGFloat(max(0, shown.lowerBound)) * cw, b = CGFloat(min(steps, shown.upperBound)) * cw
            if b > a {
                ctx.stroke(Path(roundedRect: CGRect(x: a, y: 0.5, width: b - a, height: size.height - 1), cornerRadius: 2),
                           with: .color(palette.textPrimary.opacity(0.7)), lineWidth: 1)
            }
        }
        .padding(5)
        .frame(width: Self.width, height: StepFace.chipHeight)
        .background(RoundedRectangle(cornerRadius: StepFace.corner, style: .continuous).fill(palette.well))
        .overlay(RoundedRectangle(cornerRadius: StepFace.corner, style: .continuous).strokeBorder(StepFace.hairline(palette), lineWidth: 1))
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture().onEnded { e in
            let step = Int((e.location.x - 5) / max(1, Self.width - 10) * CGFloat(steps))
            onGo(max(0, min(pages - 1, step / BeatSequencer.stepsPerBar)) * BeatSequencer.stepsPerBar)
        })
        .help("The whole pattern: tap to go there")
        .accessibilityLabel("Pattern overview")
        .accessibilityHint("Adjust to scroll between bars")
        .accessibilityValue("Bar \(shown.lowerBound / BeatSequencer.stepsPerBar + 1)")
        .accessibilityAdjustableAction { direction in
            let bar = shown.lowerBound / BeatSequencer.stepsPerBar
            switch direction {
            case .increment: onGo(min(BeatSequencer.maxSteps / BeatSequencer.stepsPerBar - 1, bar + 1) * BeatSequencer.stepsPerBar)
            case .decrement: onGo(max(0, bar - 1) * BeatSequencer.stepsPerBar)
            @unknown default: break
            }
        }
    }
}

/// One lane in the mini map.
struct StepMiniLane { let color: Color; let lit: [Bool] }

// MARK: - Kit / pattern strip

/// Measures the specific chip in its own presenting window, including a moved Stage Manager
/// window, instead of picking an unrelated application key window.
final class StepPickerAnchor {
    weak var probe: PlaceProbeView?

    func sizeBelow() -> CGSize? {
        guard let probe, let window = probe.window, let rect = probe.shownFrame(in: window) else { return nil }
        let safe = window.safeAreaLayoutGuide.layoutFrame
        let width = safe.width - 32
        let below = safe.maxY - rect.maxY - 38
        // A native popover needs room for its arrow, the pinned footer and a scrollable row.
        // If it cannot fit downward, present a compact full sheet instead of forcing a flip.
        guard safe.intersects(rect), width >= 320, below >= 150 else { return nil }
        return CGSize(width: min(490, width), height: min(380, below))
    }
}

/// One strip: [kit] ◀ kit ▾ ▶ | [pattern] ◀ pattern ▾ ▶. Each ▾ opens its own two-column picker
/// (categories left, items right, an action at the foot); ◀ ▶ step through the category picked
/// last (`StepPatternStore`). Every kit and pattern the app had is in All.
struct StepKitPatternStrip: View {
    let mainID: UUID
    let settings: BeatSequencer
    let onImportKit: () -> Void
    let onSavePattern: () -> Void
    @EnvironmentObject var session: Session
    @PaletteWatch() private var palette: ColorPalette
    @State private var kitCategory = StepPatternStore.shared.kitCategory
    @State private var patternCategory = StepPatternStore.shared.patternCategory
    @State private var currentPattern: StepPatternRef? = nil
    @State private var kitOpen = false
    @State private var patternOpen = false
    @State private var kitAnchor = StepPickerAnchor()
    @State private var patternAnchor = StepPickerAnchor()
    @State private var kitSize = CGSize(width: 490, height: 380)
    @State private var patternSize = CGSize(width: 490, height: 380)
    @State private var kitSheet = false
    @State private var patternSheet = false
    @State private var importOnDismiss = false
    @State private var saveOnDismiss = false

    private var store: StepPatternStore { StepPatternStore.shared }
    private var kitName: String { kitEntryName(settings.kitID) }
    private var patternRef: StepPatternRef? {
        currentPattern ?? settings.patternName.map { name in
            store.patterns.first { $0.name == name }.map { .user($0.id) } ?? .factory(name)
        }
    }

    private func kitEntryName(_ id: String?) -> String {
        guard let id else { return "Choose a kit" }
        if let k = DrumKitLibrary.kit(id) { return k.name }
        return (store.kitEntries(in: .user) + store.kitEntries(in: .folders)).first { $0.id == id }?.name ?? "Kit"
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "cylinder.split.1x2").font(.system(size: 15, weight: .semibold)).foregroundStyle(StepFace.kitTint)
                .frame(width: 30).accessibilityHidden(true)
            arrow("chevron.left", "Previous kit in \(kitCategory.title)") { stepKit(-1) }
            Button {
                if let size = kitAnchor.sizeBelow() { kitSize = size; kitOpen = true }
                else { kitSheet = true }
            } label: { StepDropChip(value: kitName, width: 140, outline: kitOpen || kitSheet ? StepFace.kitTint : nil) }
                .buttonStyle(.plain)
                .help("Kit: \(kitName)")
                .accessibilityLabel("Kit, \(kitName)")
                .background(PlaceProbe(key: "stepKit") { [kitAnchor] in kitAnchor.probe = $0 }
                    .allowsHitTesting(false).accessibilityHidden(true))
                .popover(isPresented: $kitOpen, arrowEdge: .top) { kitPicker(size: kitSize) }
                .sheet(isPresented: $kitSheet, onDismiss: {
                    if importOnDismiss { importOnDismiss = false; onImportKit() }
                }) {
                    pickerSheet(title: "Kits", close: { kitSheet = false }) { size in kitPicker(size: size) }
                }
            arrow("chevron.right", "Next kit in \(kitCategory.title)") { stepKit(1) }
            Rectangle().fill(StepFace.hairline(palette)).frame(width: 1, height: 22).padding(.horizontal, 4)
            Image(systemName: "square.grid.3x3.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(StepFace.patternTint)
                .frame(width: 30).accessibilityHidden(true)
            arrow("chevron.left", "Previous pattern in \(patternCategory.title)") { stepPattern(-1) }
            Button {
                if let size = patternAnchor.sizeBelow() { patternSize = size; patternOpen = true }
                else { patternSheet = true }
            } label: {
                StepDropChip(value: settings.patternName ?? "Choose a pattern", width: 140, outline: patternOpen || patternSheet ? StepFace.patternTint : nil)
            }
            .buttonStyle(.plain)
            .help("Pattern: \(settings.patternName ?? "none")")
            .accessibilityLabel("Pattern, \(settings.patternName ?? "none")")
            .background(PlaceProbe(key: "stepPattern") { [patternAnchor] in patternAnchor.probe = $0 }
                .allowsHitTesting(false).accessibilityHidden(true))
            .popover(isPresented: $patternOpen, arrowEdge: .top) { patternPicker(size: patternSize) }
            .sheet(isPresented: $patternSheet, onDismiss: {
                if saveOnDismiss { saveOnDismiss = false; onSavePattern() }
            }) {
                pickerSheet(title: "Patterns", close: { patternSheet = false }) { size in patternPicker(size: size) }
            }
            arrow("chevron.right", "Next pattern in \(patternCategory.title)") { stepPattern(1) }
        }
        .stepTray(palette)
    }

    private func arrow(_ icon: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.textPrimary)
                .frame(width: 30, height: StepFace.chipHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }

    private func pickerSheet<Content: View>(title: String, close: @escaping () -> Void,
                                           @ViewBuilder content: @escaping (CGSize) -> Content) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 16, weight: .semibold))
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close \(title)")
            }
            .foregroundStyle(palette.textPrimary)
            .padding(.horizontal, 12)
            GeometryReader { geo in
                content(geo.size)
            }
        }
        .background(palette.popover)
    }

    // MARK: The pickers

    private func kitPicker(size: CGSize) -> some View {
        StepPicker(categories: StepKitCategory.allCases.map { StepPicker.Category(title: $0.title, on: $0 == kitCategory) },
                   tint: StepFace.kitTint, icon: "cylinder.split.1x2",
                   items: store.kitEntries(in: kitCategory).map {
                       StepPicker.Item(id: $0.id, name: $0.name, on: $0.id == settings.kitID, favorite: store.favoriteKits.contains($0.id))
                   },
                   footerIcon: "plus", footer: "Import kit…",
                   onCategory: { i in kitCategory = StepKitCategory.allCases[i]; store.kitCategory = kitCategory },
                   onPick: { id in session.loadStepKitEntry(mainID: mainID, id) },
                   onFavorite: { id in store.toggleFavoriteKit(id); session.objectWillChange.send() },
                   onFooter: {
                       if kitSheet { importOnDismiss = true; kitSheet = false }
                       else { kitOpen = false; onImportKit() }
                   }, size: size)
    }

    private var patternCategories: [StepPatternCategory] {
        [.all] + DrumKitLibrary.styles.map { .style($0) } + [.user, .templates, .favorites]
    }

    private func patternPicker(size: CGSize) -> some View {
        let cats = patternCategories
        let list = store.patterns(in: patternCategory)
        return StepPicker(categories: cats.map { StepPicker.Category(title: $0.title, on: $0 == patternCategory) },
                          tint: StepFace.patternTint, icon: "square.grid.3x3.fill",
                          items: list.map { StepPicker.Item(id: StepPatternStore.key($0.ref), name: $0.name, on: $0.ref == patternRef, favorite: store.isFavorite($0.ref)) },
                          footerIcon: "square.and.arrow.down", footer: "Save pattern…",
                          onCategory: { i in patternCategory = cats[i]; store.patternCategory = patternCategory },
                          onPick: { key in
                              guard let ref = list.first(where: { StepPatternStore.key($0.ref) == key })?.ref else { return }
                              currentPattern = ref
                              session.loadStepPattern(mainID: mainID, ref)
                          },
                          onFavorite: { key in
                              guard let ref = list.first(where: { StepPatternStore.key($0.ref) == key })?.ref else { return }
                              store.toggleFavoritePattern(ref)
                              session.objectWillChange.send()
                          },
                          onFooter: {
                              if patternSheet { saveOnDismiss = true; patternSheet = false }
                              else { patternOpen = false; onSavePattern() }
                          }, size: size)
    }

    private func stepKit(_ d: Int) {
        guard let next = store.stepKit(from: settings.kitID, by: d, in: kitCategory) else { session.flash("NO KITS IN \(kitCategory.title.uppercased())"); return }
        session.loadStepKitEntry(mainID: mainID, next)
    }

    private func stepPattern(_ d: Int) {
        guard let next = store.step(from: patternRef, by: d, in: patternCategory) else { session.flash("NO PATTERNS IN \(patternCategory.title.uppercased())"); return }
        currentPattern = next
        session.loadStepPattern(mainID: mainID, next)
    }
}

/// The two-column picker: categories on the left (the picked one filled in the strip's colour),
/// items on the right (the loaded one tinted, with a check), an action at the foot. A long press
/// or right-click on an item adds it to Favorites or takes it out.
struct StepPicker: View {
    struct Category { let title: String; let on: Bool }
    struct Item { let id: String; let name: String; let on: Bool; let favorite: Bool }
    let categories: [Category]
    let tint: Color
    let icon: String
    let items: [Item]
    let footerIcon: String
    let footer: String
    let onCategory: (Int) -> Void
    let onPick: (String) -> Void
    let onFavorite: (String) -> Void
    let onFooter: () -> Void
    var size: CGSize = CGSize(width: 490, height: 380)
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        Group {
            if size.width < 320 {
                VStack(spacing: 0) {
                    // In a very narrow Stage Manager sheet the category column becomes a
                    // selector, leaving a usable width for actual sample/pattern names.
                    Menu {
                        ForEach(categories.indices, id: \.self) { i in
                            Button { onCategory(i) } label: {
                                if categories[i].on { MenuCheckedLabel(categories[i].title) }
                                else { Text(categories[i].title) }
                            }
                        }
                    } label: {
                        StepDropChip(value: categories.first(where: \.on)?.title ?? "Categories")
                    }
                    .padding(8)
                    .accessibilityLabel("Category")
                    .accessibilityValue(categories.first(where: \.on)?.title ?? "")
                    itemsColumn
                }
            } else {
                HStack(spacing: 0) {
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(categories.indices, id: \.self) { i in categoryRow(i) }
                        }
                        .padding(10)
                    }
                    .frame(width: min(190, size.width * 0.39))
                    Rectangle().fill(StepFace.hairline(palette)).frame(width: 1)
                    itemsColumn
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .background(palette.popover)
    }

    private var itemsColumn: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if items.isEmpty {
                        Text("Nothing here yet").font(.system(size: 13)).foregroundStyle(palette.textSecondary).padding(14)
                    }
                    ForEach(items.indices, id: \.self) { i in itemRow(items[i]) }
                }
                .padding(10)
            }
            Rectangle().fill(StepFace.hairline(palette)).frame(height: 1).padding(.horizontal, 12)
            Button(action: onFooter) {
                HStack(spacing: 8) {
                    Image(systemName: footerIcon).font(.system(size: 15, weight: .regular))
                    Text(footer).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(palette.textPrimary)
                .padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
    }

    private func categoryRow(_ i: Int) -> some View {
        let c = categories[i]
        return Button { onCategory(i) } label: {
            Text(c.title).font(.system(size: 15)).foregroundStyle(c.on ? tint : palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(c.on ? tint.opacity(0.2) : Color.clear))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(c.on ? tint : Color.clear, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(c.on ? [.isButton, .isSelected] : .isButton)
    }

    private func itemRow(_ it: Item) -> some View {
        Button { onPick(it.id) } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
                Text(it.name).font(.system(size: 15)).foregroundStyle(palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                if it.favorite { Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(palette.textSecondary) }
                Spacer(minLength: 0)
                if it.on { Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(tint) }
            }
            .padding(.horizontal, 12).frame(minHeight: 40)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(it.on ? tint.opacity(0.2) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(it.on ? tint.opacity(0.6) : Color.clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(it.on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: Text(it.favorite ? "Remove from Favorites" : "Add to Favorites")) {
            onFavorite(it.id)
        }
        .dawContextMenu {
            Button { onFavorite(it.id) } label: {
                Label(it.favorite ? "Remove from Favorites" : "Add to Favorites", systemImage: it.favorite ? "star.slash" : "star")
            }
        }
    }
}

// MARK: - Inspector parts

/// A labelled value with up / down arrows (the mock-up's Row Settings boxes).
struct StepSpinner: View {
    let title: String
    let value: String
    var mixed = false
    let onStep: (Int) -> Void
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(palette.textSecondary).lineLimit(1)
            HStack(spacing: 4) {
                Text(mixed ? "Mixed" : value).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                VStack(spacing: 0) {
                    Button { onStep(1) } label: {
                        Image(systemName: "chevron.up").font(.system(size: 8, weight: .bold)).frame(width: 22, height: 15).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("\(title) up")
                    Button { onStep(-1) } label: {
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).frame(width: 22, height: 15).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("\(title) down")
                }
                .foregroundStyle(palette.textSecondary)
            }
            .padding(.leading, 10).padding(.trailing, 2)
            .frame(height: 32)
            .stepChip(palette, corner: 7)
        }
        .accessibilityElement(children: .contain)
        .accessibilityValue(mixed ? "Mixed" : value)
    }
}

/// The row's playing step, outlined, for a lane that runs its own length, rate or direction (the
/// pattern's hops would show the wrong step there). Only this Canvas watches the song position.
struct StepRowPlayhead: View {
    @ObservedObject var position: TransportPositionBox
    let ticks: [StepRender.Tick]
    let spanStart: Double
    let view: BeatViewport
    let color: Color

    var body: some View {
        let t = position.value
        let at = t.playing ? StepRender.stepPlaying(ticks, at: t.positionBeats - spanStart) : nil
        Canvas { ctx, size in
            guard let at, view.visibleSteps.contains(at) else { return }
            let r = BeatLaneKeys.cellRect(step: at, view: view, height: size.height).insetBy(dx: -1, dy: -1)
            ctx.stroke(Path(roundedRect: r, cornerRadius: 4), with: .color(color), lineWidth: 2)
        }
    }
}

// MARK: - The inspector

/// The right-hand inspector, as in the mock-up: three tabs (Pattern · Row · Step), the lane it
/// shows, then cards. Row: Assignment, Follow Chords (Off / Chords / Degrees, chord source, chord
/// tone, scale), Row Settings (Note, Octave, Gate, Velocity, Chance, Repeat), Step Behavior (Tie,
/// Skip, Accent, Humanize), Automation Lanes and Row Modifiers.
struct StepInspector: View {
    let mainID: UUID
    let settings: BeatSequencer
    let rows: [Track]
    @ObservedObject var state: StepSeqState
    var dismissible = false
    @EnvironmentObject var session: Session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @PaletteWatch() private var palette: ColorPalette
    @State private var search = ""
    @State private var autoOpen = false
    @State private var modifiersOpen = false

    private var row: Track? { rows.first { $0.id == session.selectedChannelID } ?? rows.first }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                tabs
                if dismissible {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { state.inspectorShown = false }
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .frame(width: 44, height: 42).stepChip(palette).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close inspector")
                }
            }
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 10) {
                    switch state.inspector {
                    case .pattern: patternTab
                    case .row: rowTab
                    case .step: stepTab
                    }
                }
                .padding(.bottom, 12)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.panel))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(StepFace.hairline(palette), lineWidth: 1))
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            tab(.pattern, "tablecells", "Pattern")
            tab(.row, "chart.bar.fill", "Row")
            tab(.step, "square", "Step")
        }
        .stepTray(palette)
    }

    private func tab(_ t: StepInspectorTab, _ icon: String, _ name: String) -> some View {
        let on = state.inspector == t
        return Button { state.inspector = t } label: {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(on ? .white : palette.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? palette.accent : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel("\(name) inspector")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    /// The lane the Row and Step tabs show: its icon and name; pick another from the menu.
    private func lanePicker(_ row: Track) -> some View {
        Menu {
            ForEach(rows) { r in
                Button { session.select(r.id) } label: {
                    if r.id == row.id { MenuCheckedLabel(r.name) } else { Label(r.name, systemImage: AltTrackIcon.name(r)) }
                }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: AltTrackIcon.name(row)).font(.system(size: 16, weight: .semibold)).foregroundStyle(row.color.color)
                Text(row.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(palette.textSecondary)
            }
            .padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 44)
            .stepChip(palette, corner: 11)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Lane, \(row.name)")
    }

    // MARK: Pattern

    private func setPattern(_ label: String, _ change: @escaping (inout BeatSequencer) -> Void) {
        session.setPatternSettings(mainID: mainID, label: label, change)
    }

    @ViewBuilder private var patternTab: some View {
        let s = settings
        VStack(alignment: .leading, spacing: 8) {
            cardTitle("Timing")
            HStack(spacing: 8) {
                StepSpinner(title: "Length", value: "\(s.steps)") { d in session.setPatternLength(mainID: mainID, steps: s.steps + d) }
                StepSpinner(title: "Transpose", value: signed(s.transpose ?? 0)) { d in
                    setPattern("Transpose") { let v = min(24, max(-24, ($0.transpose ?? 0) + d)); $0.transpose = v == 0 ? nil : v }
                }
                StepSpinner(title: "Channel", value: "\(s.midiChannel ?? 1)") { d in
                    setPattern("MIDI channel") { let c = min(16, max(1, ($0.midiChannel ?? 1) + d)); $0.midiChannel = c == 1 ? nil : c }
                }
            }
            HStack(spacing: 8) {
                StepSpinner(title: "Swing", value: "\(Int((s.swing / 0.5 * 100).rounded()))%") { d in
                    session.setSequencerAmountLive(mainID: mainID) { $0.swing += 0.025 * Double(d) }
                    session.endSequencerAmount("Swing amount")
                }
                StepSpinner(title: "Humanize", value: "\(Int((s.humanize * 100).rounded()))%") { d in
                    session.setSequencerAmountLive(mainID: mainID) { $0.humanize += 0.05 * Double(d) }
                    session.endSequencerAmount("Humanize amount")
                }
            }
            menuRow("Swing on", s.swingEighths == true ? "8ths" : "16ths") {
                Button { setPattern("Swing on 16ths") { $0.swingEighths = nil } } label: { checked("16ths", s.swingEighths != true) }
                Button { setPattern("Swing on 8ths") { $0.swingEighths = true } } label: { checked("8ths", s.swingEighths == true) }
            }
            toggleRow("Legato", s.legato == true) { on in setPattern("Legato") { $0.legato = on ? true : nil } }
            toggleRow("Mono", s.mono == true) { on in setPattern("Mono") { $0.mono = on ? true : nil } }
        }
        .stepCard(palette)
        VStack(alignment: .leading, spacing: 8) {
            cardTitle("Key and Scale")
            menuRow("Key", s.keyRoot.map { MusicalKey.noteNames[$0] } ?? "Song key") {
                Button { setPattern("Pattern key") { $0.keyRoot = nil } } label: { checked("Song key", s.keyRoot == nil) }
                ForEach(0..<12, id: \.self) { k in
                    Button { setPattern("Pattern key") { $0.keyRoot = k } } label: { checked(MusicalKey.noteNames[k], s.keyRoot == k) }
                }
            }
            scaleRow(s)
            toggleRow("Follow song key", s.followKey != false) { on in setPattern("Follow key") { $0.followKey = on ? nil : false } }
            toggleRow("Quantize to scale", s.scaleQuantize == true) { on in setPattern("Scale quantize") { $0.scaleQuantize = on ? true : nil } }
            toggleRow("No transpose", s.noTranspose == true) { on in setPattern("No transpose") { $0.noTranspose = on ? true : nil } }
        }
        .stepCard(palette)
        VStack(alignment: .leading, spacing: 8) {
            cardTitle("Find a Pattern")
            TextField("Search patterns", text: $search)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .autocorrectionDisabled()
            if !search.trimmingCharacters(in: .whitespaces).isEmpty {
                let found = Array(StepPatternStore.shared.patterns(in: .all, search: search).prefix(40))
                if found.isEmpty { caption("No pattern matches") }
                ForEach(found.indices, id: \.self) { i in
                    Button { session.loadStepPattern(mainID: mainID, found[i].ref) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "square.grid.3x3.fill").font(.system(size: 11)).foregroundStyle(StepFace.patternTint)
                            Text(found[i].name).font(.system(size: 13)).foregroundStyle(palette.textPrimary).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 30).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .stepCard(palette)
    }

    private func scaleRow(_ s: BeatSequencer) -> some View {
        let chords = (s.chordSource ?? .off) != .off
        return menuRow("Scale", s.scaleID.map { MusicScale.named($0).name } ?? (chords ? "Auto (from Chords)" : "Song scale")) {
            Button { setPattern("Pattern scale") { $0.scaleID = nil } } label: { checked(chords ? "Auto (from Chords)" : "Song scale", s.scaleID == nil) }
            ForEach(MusicScale.all) { sc in
                Button { setPattern("Pattern scale") { $0.scaleID = sc.id } } label: { checked(sc.name, s.scaleID == sc.id) }
            }
        }
    }

    // MARK: Row

    private func setRow(_ row: Track, _ label: String, _ change: @escaping (inout BeatRowSettings) -> Void) {
        session.setRowSettings(mainID: mainID, rowID: row.id, label: label, change)
    }

    /// The steps a Row Settings value acts on: the picked steps, else every lit step.
    private func targetSteps(_ row: Track) -> [Int] {
        let picked = state.picked(row.id)
        if !picked.isEmpty { return picked }
        return session.project.stepValues(row.id, mode: .onOff).enumerated().filter { $0.element == 1 }.map(\.offset)
    }

    /// The target steps' value in `mode`: the shared one, "Mixed" when they differ, "–" when none.
    private func shared(_ row: Track, _ mode: StepEditMode, _ steps: [Int]) -> (text: String, mixed: Bool) {
        let all = session.project.stepValues(row.id, mode: mode)
        let vs = steps.compactMap { all.indices.contains($0) ? all[$0] : nil }
        guard let f = vs.first else { return ("–", false) }
        return (mode.text(f), Set(vs).count > 1)
    }

    @ViewBuilder private var rowTab: some View {
        if let row {
            let r = row.seqLane?.row ?? BeatRowSettings()
            let s = settings
            lanePicker(row)
            VStack(alignment: .leading, spacing: 6) {
                cardTitle("Assignment")
                Menu {
                    ForEach(BeatRowKind.allCases) { k in
                        Button { setRow(row, "Row kind") { $0.kind = k == .drum ? nil : k } } label: { checked(k.title, k == r.rowKind) }
                    }
                } label: { StepDropChip(icon: "pianokeys", value: "\(r.rowKind.title) (\(row.name))", width: nil) }
                .accessibilityLabel("Assignment, \(r.rowKind.title)")
            }
            followChords(row, r, s)
            rowSettings(row, r, s)
            stepBehavior(row)
            automationLanes(row, s)
            rowModifiers(row, r, s)
        } else {
            caption("Add a lane to set its row.")
        }
    }

    private func followChords(_ row: Track, _ r: BeatRowSettings, _ s: BeatSequencer) -> some View {
        let source = s.chordSource ?? .off
        let mode = r.rowKind == .chordDegree ? 2 : (r.rowKind == .melodic && source != .off ? 1 : 0)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                cardTitle("Follow Chords")
                Image(systemName: "info.circle").font(.system(size: 11)).foregroundStyle(palette.textSecondary)
                    .help("Off: the row keeps its own notes. Chords: its notes move with each chord. Degrees: it plays one tone of each chord.")
            }
            HStack(spacing: 2) {
                segment("Off", mode == 0) { setRow(row, "Follow chords off") { if $0.rowKind.pitched { $0.kind = .note } } }
                segment("Chords", mode == 1) {
                    setRow(row, "Follow chords") { $0.kind = .melodic }
                    if source == .off { setPattern("Chords from") { $0.chordSource = .chordTrack } }
                }
                segment("Degrees", mode == 2) {
                    setRow(row, "Chord degrees") { $0.kind = .chordDegree }
                    if source == .off { setPattern("Chords from") { $0.chordSource = .chordTrack } }
                }
            }
            .stepTray(palette, corner: 9)
            menuRow("Chord Track", chordSourceName(source)) {
                Button { setPattern("Chords from") { $0.chordSource = nil } } label: { checked("Off", source == .off) }
                Button { setPattern("Chords from") { $0.chordSource = .chordTrack } } label: { checked("Chords – Song", source == .chordTrack) }
                Menu("A track's chords") {
                    ForEach(session.project.tracks.filter { $0.kind == .midi && $0.stackParentID != mainID }) { t in
                        Button { setPattern("Chords from") { $0.chordSource = .track(t.id) } } label: { checked(t.name, source == .track(t.id)) }
                    }
                }
            }
            menuRow("Chord Mode", mode == 2 ? degreeName(r.degree ?? 0) : "Root Position") {
                ForEach(BeatRowSettings.degreeNames.indices, id: \.self) { d in
                    Button { setRow(row, "Chord tone") { $0.kind = .chordDegree; $0.degree = d == 0 ? nil : d } } label: {
                        checked(degreeName(d), mode == 2 && d == (r.degree ?? 0))
                    }
                }
            }
            scaleRow(s)
        }
        .stepCard(palette)
    }

    private func degreeName(_ d: Int) -> String {
        d == 0 ? "Root Position" : BeatRowSettings.degreeNames[min(BeatRowSettings.degreeNames.count - 1, max(0, d))]
    }

    private func rowSettings(_ row: Track, _ r: BeatRowSettings, _ s: BeatSequencer) -> some View {
        let steps = targetSteps(row)
        let pitch = BeatGrid.lanePitch(Project.lanePattern(row, settings: s), home: Session.laneRoot(row))
        let octave = (r.transpose ?? 0) / 12
        let gate = shared(row, .gate, steps), vel = shared(row, .velocity, steps)
        let chance = shared(row, .chance, steps), rep = shared(row, .repeats, steps)
        return VStack(alignment: .leading, spacing: 8) {
            cardTitle("Row Settings")
            HStack(spacing: 8) {
                StepSpinner(title: "Note", value: StepEdit.noteName(pitch)) { d in
                    session.setRowNote(mainID: mainID, rowID: row.id, pitch: min(127, max(0, pitch + d)))
                }
                StepSpinner(title: "Octave", value: signed(octave)) { d in
                    setRow(row, "Row octave") { let v = min(48, max(-48, ($0.transpose ?? 0) + 12 * d)); $0.transpose = v == 0 ? nil : v }
                }
                StepSpinner(title: "Gate", value: gate.text, mixed: gate.mixed) { d in nudge(row, .gate, steps, d * 5) }
            }
            HStack(spacing: 8) {
                StepSpinner(title: "Velocity", value: vel.text, mixed: vel.mixed) { d in nudge(row, .velocity, steps, d * 5) }
                StepSpinner(title: "Chance", value: chance.text, mixed: chance.mixed) { d in nudge(row, .chance, steps, d * 5) }
                StepSpinner(title: "Repeat", value: rep.text, mixed: rep.mixed) { d in nudge(row, .repeats, steps, d) }
            }
        }
        .stepCard(palette)
    }

    private func nudge(_ row: Track, _ mode: StepEditMode, _ steps: [Int], _ d: Int) {
        guard !steps.isEmpty else { session.flash("LIGHT OR PICK A STEP FIRST"); return }
        session.nudgeSteps(mainID: mainID, rowID: row.id, mode: mode, steps: steps, by: d)
    }

    private func stepBehavior(_ row: Track) -> some View {
        let steps = targetSteps(row)
        let picked = state.picked(row.id)
        return VStack(alignment: .leading, spacing: 8) {
            cardTitle("Step Behavior")
            HStack(spacing: 8) {
                behavior("link", "Tie") { flip(row, .tie, picked) }
                behavior("nosign", "Skip") { flip(row, .skip, picked) }
                behavior("chevron.up", "Accent") {
                    guard !steps.isEmpty else { session.flash("LIGHT OR PICK A STEP FIRST"); return }
                    session.setStepValues(mainID: mainID, rowID: row.id, mode: .velocity, Dictionary(uniqueKeysWithValues: steps.map { ($0, 127) }))
                }
                behavior("water.waves", "Humanize") { session.humanizeSequencer(mainID: mainID, rowID: row.id) }
            }
        }
        .stepCard(palette)
    }

    /// Tie / Skip flip on the picked steps (each step on its own).
    private func flip(_ row: Track, _ mode: StepEditMode, _ picked: [Int]) {
        guard !picked.isEmpty else { session.flash("PICK A STEP FIRST"); return }
        let now = session.project.stepValues(row.id, mode: mode)
        var out: [Int: Int] = [:]
        for i in picked where now.indices.contains(i) { out[i] = (now[i] ?? 0) != 0 ? 0 : 1 }
        session.setStepValues(mainID: mainID, rowID: row.id, mode: mode, out)
    }

    private func behavior(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(palette.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 48)
            .stepChip(palette, corner: 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    private func automationLanes(_ row: Track, _ s: BeatSequencer) -> some View {
        let autos = (s.autoRows ?? []).filter { $0.trackID == row.id }
        let targets = session.autoTargets(for: row.id)
        return VStack(alignment: .leading, spacing: 8) {
            disclosure("Automation Lanes (\(autos.count))", open: autoOpen) { autoOpen.toggle() }
            if autoOpen {
                ForEach(autos) { a in
                    HStack(spacing: 8) {
                        Image(systemName: "chart.xyaxis.line").font(.system(size: 12)).foregroundStyle(row.color.color)
                        Text(a.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.textPrimary).lineLimit(1)
                        Spacer(minLength: 0)
                        Button { session.removeAutoRow(mainID: mainID, rowID: a.id) } label: {
                            Image(systemName: "minus.circle").font(.system(size: 13)).foregroundStyle(palette.textSecondary)
                                .frame(width: 28, height: 28).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("Remove \(a.name)")
                    }
                }
                Menu {
                    ForEach(targets.indices, id: \.self) { i in
                        Button(targets[i].name) { session.addAutoRow(mainID: mainID, trackID: row.id, target: targets[i].target, name: targets[i].name) }
                    }
                } label: {
                    Label("Add Automation Lane", systemImage: "plus").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.textPrimary).frame(maxWidth: .infinity, minHeight: 30).stepChip(palette, corner: 7)
                }
            }
        }
        .stepCard(palette)
    }

    private func rowModifiers(_ row: Track, _ r: BeatRowSettings, _ s: BeatSequencer) -> some View {
        let n = Project.rowSteps(row.seqLane, s)
        return VStack(alignment: .leading, spacing: 8) {
            disclosure("Row Modifiers", open: modifiersOpen) { modifiersOpen.toggle() }
            if modifiersOpen {
                HStack(spacing: 8) {
                    StepSpinner(title: "Length", value: r.length.map { "\($0)" } ?? "Pattern") { d in
                        setRow(row, "Row length") { let v = ($0.length ?? s.steps) + d; $0.length = v == s.steps ? nil : min(BeatSequencer.maxSteps, max(1, v)) }
                    }
                    StepSpinner(title: "Start", value: "\(r.startOffset ?? 0)") { d in
                        setRow(row, "Start offset") { let v = min(n - 1, max(0, ($0.startOffset ?? 0) + d)); $0.startOffset = v == 0 ? nil : v }
                    }
                    StepSpinner(title: "Channel", value: r.channel.map { "\($0)" } ?? "Pattern") { d in
                        setRow(row, "Row channel") { let c = ($0.channel ?? 0) + d; $0.channel = c < 1 ? nil : min(16, c) }
                    }
                }
                HStack(spacing: 8) {
                    StepSpinner(title: "Loop start", value: "\((r.loopStart ?? 0) + 1)") { d in
                        setRow(row, "Loop start") { let v = min(n - 1, max(0, ($0.loopStart ?? 0) + d)); $0.loopStart = v == 0 ? nil : v }
                    }
                    StepSpinner(title: "Loop end", value: "\((r.loopEnd ?? (r.length ?? n) - 1) + 1)") { d in
                        setRow(row, "Loop end") { let end = $0.loopEnd ?? (($0.length ?? n) - 1); let v = min(n - 1, max(0, end + d)); $0.loopEnd = v == ($0.length ?? n) - 1 ? nil : v }
                    }
                    StepSpinner(title: "Transpose", value: signed(r.transpose ?? 0)) { d in
                        setRow(row, "Row transpose") { let v = min(48, max(-48, ($0.transpose ?? 0) + d)); $0.transpose = v == 0 ? nil : v }
                    }
                }
                menuRow("Rate", r.rate?.label ?? "Pattern") {
                    Button { setRow(row, "Row rate") { $0.rate = nil } } label: { checked("Pattern", r.rate == nil) }
                    ForEach(StepRate.all, id: \.self) { x in
                        Button { setRow(row, "Row rate") { $0.rate = x } } label: { checked(x.label, r.rate == x) }
                    }
                }
                menuRow("Direction", r.direction?.title ?? "Pattern") {
                    Button { setRow(row, "Row direction") { $0.direction = nil } } label: { checked("Pattern", r.direction == nil) }
                    ForEach(StepDirection.allCases) { x in
                        Button { setRow(row, "Row direction") { $0.direction = x } } label: { checked(x.title, r.direction == x) }
                    }
                }
                HStack(spacing: 8) {
                    smallKey("doc.on.doc", "Copy row settings") { session.copyRowSettings(row.id) }
                    smallKey("doc.on.clipboard", "Paste row settings") { session.pasteRowSettings(mainID: mainID, rowID: row.id) }
                    smallKey("arrow.counterclockwise", "Reset row settings") { setRow(row, "Reset row settings") { $0 = BeatRowSettings() } }
                }
            }
        }
        .stepCard(palette)
    }

    // MARK: Step

    /// The modes the Step tab lists for the picked steps.
    private static let stepModes: [StepEditMode] = [.velocity, .gate, .note, .octave, .repeats, .chance, .offset, .rate, .condition, .channel]

    @ViewBuilder private var stepTab: some View {
        if let row {
            let picked = state.picked(row.id)
            lanePicker(row)
            VStack(alignment: .leading, spacing: 8) {
                cardTitle(picked.isEmpty ? "Tap a step to pick it" : (picked.count == 1 ? "Step \(picked[0] + 1)" : "\(picked.count) Steps"))
                HStack(spacing: 8) {
                    smallKey("rectangle.dashed", "Pick the whole row") { state.selection = [row.id: Set(0..<Project.rowSteps(row.seqLane, settings))] }
                    smallKey("circle.grid.2x1.fill", "Pick the lit steps") {
                        let lit = session.project.stepValues(row.id, mode: .onOff).enumerated().filter { $0.element == 1 }.map(\.offset)
                        state.selection = [row.id: Set(lit)]
                    }
                    smallKey("xmark.circle", "Pick nothing") { state.selection = [:] }
                }
            }
            .stepCard(palette)
            if !picked.isEmpty {
                stepValues(row, picked)
                repeatShape(row, picked)
                stepEdits(row, picked)
            }
        } else {
            caption("Add a lane to edit its steps.")
        }
    }

    private func stepValues(_ row: Track, _ picked: [Int]) -> some View {
        let values = StepModeValues(all: Self.stepModes.map { session.project.stepValues(row.id, mode: $0) })
        return VStack(alignment: .leading, spacing: 8) {
            cardTitle("Values")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(Self.stepModes.indices, id: \.self) { m in
                    let mode = Self.stepModes[m]
                    let vs = picked.compactMap { values.all[m].indices.contains($0) ? values.all[m][$0] : nil }
                    StepSpinner(title: mode.title, value: vs.first.map { mode.text($0) } ?? "–", mixed: Set(vs).count > 1) { d in
                        session.nudgeSteps(mainID: mainID, rowID: row.id, mode: mode, steps: picked, by: d)
                    }
                }
            }
        }
        .stepCard(palette)
    }

    private func stepEdits(_ row: Track, _ picked: [Int]) -> some View {
        let range = picked[0]...picked[picked.count - 1]
        return VStack(alignment: .leading, spacing: 8) {
            cardTitle("Edit")
            HStack(spacing: 8) {
                smallKey("scissors", "Cut steps") { session.cutSteps(mainID: mainID, rowID: row.id, steps: range) }
                smallKey("doc.on.doc", "Copy steps") { session.copySteps(mainID: mainID, rowID: row.id, steps: range) }
                smallKey("doc.on.clipboard", "Paste at the first picked step") { session.pasteSteps(mainID: mainID, rowID: row.id, at: picked[0]) }
                smallKey("eraser", "Clear steps") { session.clearSteps(mainID: mainID, rowID: row.id, steps: range) }
                smallKey("die.face.5", "Randomize \(state.mode.title)") { session.randomizeSteps(mainID: mainID, rowID: row.id, mode: state.mode, steps: picked) }
            }
        }
        .stepCard(palette)
    }

    private func repeatShape(_ row: Track, _ picked: [Int]) -> some View {
        let meta = row.seqLane?.meta?[picked[0]] ?? BeatStepMeta()
        return VStack(alignment: .leading, spacing: 8) {
            cardTitle("Note Repeat Shape")
            HStack(spacing: 8) {
                StepSpinner(title: "End level", value: "\(Int(((meta.repeatEnd ?? 1) * 100).rounded()))%") { d in
                    session.setRepeatShape(mainID: mainID, rowID: row.id, steps: picked, end: (meta.repeatEnd ?? 1) + 0.1 * Double(d), curve: nil, timing: nil)
                }
                StepSpinner(title: "Curve", value: signed(Int(((meta.repeatCurve ?? 0) * 100).rounded()))) { d in
                    session.setRepeatShape(mainID: mainID, rowID: row.id, steps: picked, end: nil, curve: (meta.repeatCurve ?? 0) + 0.1 * Double(d), timing: nil)
                }
                StepSpinner(title: "Timing", value: signed(Int(((meta.repeatTiming ?? 0) * 100).rounded()))) { d in
                    session.setRepeatShape(mainID: mainID, rowID: row.id, steps: picked, end: nil, curve: nil, timing: (meta.repeatTiming ?? 0) + 0.1 * Double(d))
                }
            }
        }
        .stepCard(palette)
    }

    // MARK: Parts

    private func cardTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(palette.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }

    private func disclosure(_ title: String, open: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(palette.textPrimary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(palette.textSecondary)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .frame(minHeight: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(open ? "Open" : "Closed")
    }

    private func segment(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(on ? .white : palette.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? palette.accent : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(palette.textSecondary)
    }

    private func signed(_ v: Int) -> String { v > 0 ? "+\(v)" : "\(v)" }

    private func chordSourceName(_ c: StepChordSource) -> String {
        switch c {
        case .off: return "Off"
        case .chordTrack: return "Chords – Song"
        case .track(let id): return session.project.track(id)?.name ?? "Track"
        }
    }

    @ViewBuilder private func checked(_ title: String, _ on: Bool) -> some View {
        if on { MenuCheckedLabel(title) } else { Text(title) }
    }

    private func menuRow<Items: View>(_ title: String, _ value: String, @ViewBuilder items: () -> Items) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).foregroundStyle(palette.textSecondary).lineLimit(1)
            Spacer(minLength: 4)
            Menu { items() } label: { StepDropChip(value: value, width: 150) }
                .accessibilityLabel(title)
                .accessibilityValue(value)
        }
    }

    private func toggleRow(_ title: String, _ on: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: set)) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.textPrimary)
        }
        .tint(palette.accent)
        .frame(minHeight: 30)
    }

    private func smallKey(_ icon: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 32)
                .stepChip(palette, corner: 7)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }
}

/// Every Step-tab mode's values for one lane (one read a redraw).
private struct StepModeValues { let all: [[Int?]] }
