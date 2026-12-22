// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Step Sequencer window parts: edit modes, value keys, subrows, automation rows,
// the kit / pattern strip, pages and the Pattern / Row / Step inspector
//
// Editors/BeatSequencerView.swift lays these out. Every control is icon first, with a tooltip
// (`.help`), an accessibility label and value, and a touch target of at least 28 pt. Every edit
// goes through Model/Session+StepSequencer.swift: one undo step (a drag lands as one at its end).
// Lanes draw in their own track's colour (the track's palette entry, looked up by its id), so a
// colour change on the track shows here at once.

/// The edit-mode bar: On/Off always first, then every mode as an icon key.
struct StepModeBar: View {
    @ObservedObject var state: StepSeqState
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(StepEditMode.allCases) { m in
                    let on = state.mode == m
                    Button { state.mode = m } label: {
                        HStack(spacing: 5) {
                            Image(systemName: m.icon).font(.system(size: 12, weight: .semibold))
                            if on { Text(m.title).font(.system(size: 11, weight: .bold)).lineLimit(1) }
                        }
                        .foregroundStyle(on ? .white : palette.textPrimary)
                        .padding(.horizontal, on ? 10 : 0)
                        .frame(minWidth: 34, minHeight: 30)
                        .neuKey(on: on, fill: palette.control, onFill: palette.accent, corner: 7, depth: 1.5)
                        .contentShape(Rectangle())
                    }
                    .shellKeyPress()
                    .help(m.title)
                    .accessibilityLabel("Edit mode \(m.title)")
                    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(.horizontal, 12)
        }
        .frame(height: 40)
    }
}

/// A lane's (or subrow's) values in one edit mode, one Canvas: bars for values, dots for toggles.
/// Tap: toggles (or sets the value under the finger); drag up / down: the value; drag across:
/// a straight ramp through the steps passed. Unlit steps of note modes show nothing and take nothing.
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

    @State private var first: (step: Int, value: Int)? = nil
    @State private var changed = false
    @State private var takenBack = false
    @State private var shown: Int? = nil

    private static let pad: CGFloat = 5

    var body: some View {
        Canvas { ctx, size in
            let top = Self.pad, bottom = size.height - Self.pad
            let r = mode.range
            for i in view.visibleSteps where i < values.count {
                let x = view.x(ofStep: i)
                let column = CGRect(x: x + 2, y: top, width: max(2, view.keyWidth - 4), height: bottom - top)
                let corner = min(4, column.width / 3)
                var c = ctx
                if i >= patternSteps { c.opacity = 0.35 }
                c.fill(Path(roundedRect: column, cornerRadius: corner), with: .color(paint.key.opacity(0.55)))
                if i % 16 == 0 && i > 0 {
                    c.fill(Path(CGRect(x: x - 0.5, y: 2, width: 1, height: size.height - 4)), with: .color(paint.dim.opacity(0.35)))
                }
                guard let v = values[i] else { continue }
                if mode.isToggle {
                    guard v != 0 else { continue }
                    let d = min(column.width, column.height) * 0.55
                    let dot = CGRect(x: column.midX - d / 2, y: column.midY - d / 2, width: d, height: d)
                    c.fill(Path(roundedRect: dot, cornerRadius: d / 4), with: .color(color))
                    continue
                }
                let span = Double(max(1, r.upperBound - r.lowerBound))
                // Bipolar modes (offset, octave) draw from the middle.
                let bipolar = r.lowerBound < 0
                let f = CGFloat((Double(v - r.lowerBound)) / span)
                let bar: CGRect
                if bipolar {
                    let mid = column.midY
                    let y = column.maxY - f * column.height
                    bar = CGRect(x: column.minX, y: min(mid, y), width: column.width, height: max(2, abs(mid - y)))
                } else {
                    let h = max(3, f * column.height)
                    bar = CGRect(x: column.minX, y: column.maxY - h, width: column.width, height: h)
                }
                let alpha = lit.indices.contains(i) && lit[i] ? 0.9 : 0.45
                c.fill(Path(roundedRect: bar, cornerRadius: corner), with: .color(color.opacity(alpha)))
                if shown == i || view.keyWidth >= 26 {
                    c.draw(Text(mode.text(v)).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(paint.text),
                           at: CGPoint(x: column.midX, y: column.minY + 8), anchor: .center)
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
                    if fingers.twoFingers || PressDown.multiTouched { if changed { onTakeBack() }; changed = false; takenBack = true; return }
                    drag(g)
                }
                .onEnded { g in
                    guard pressGate.end(g.startLocation) else { return }
                    defer { takenBack = false; changed = false; first = nil; shown = nil }
                    if takenBack { return }
                    if !changed, mode.isToggle, let k = view.step(at: g.location.x), k < values.count {
                        onPick(k)
                        onSet([k: (values[k] ?? 0) != 0 ? 0 : 1])
                        onEnd(mode.title)
                        return
                    }
                    if changed { onEnd(mode.title) }
                }
        )
        .accessibilityElement()
        .accessibilityLabel(mode.title)
        .accessibilityValue(values.prefix(patternSteps).enumerated().compactMap { i, v in v.map { "\(i + 1): \(mode.text($0))" } }.joined(separator: ", "))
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

/// An automation row's values: 0…1 bars, a slide drawn as a ramp to the next step.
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
            let top: CGFloat = 4, bottom = size.height - 4
            for i in view.visibleSteps {
                let x = view.x(ofStep: i)
                let column = CGRect(x: x + 2, y: top, width: max(2, view.keyWidth - 4), height: bottom - top)
                var c = ctx
                if i >= patternSteps { c.opacity = 0.35 }
                c.fill(Path(roundedRect: column, cornerRadius: 3), with: .color(paint.key.opacity(0.5)))
                guard let v = values[i] else { continue }
                let y = column.maxY - CGFloat(v) * column.height
                c.fill(Path(roundedRect: CGRect(x: column.minX, y: y, width: column.width, height: max(2, column.maxY - y)), cornerRadius: 3),
                       with: .color(color.opacity(0.85)))
                if slides.contains(i), let n = values[i + 1] {
                    var p = Path()
                    p.move(to: CGPoint(x: column.midX, y: y))
                    p.addLine(to: CGPoint(x: column.midX + view.keyWidth, y: column.maxY - CGFloat(n) * column.height))
                    c.stroke(p, with: .color(paint.text.opacity(0.8)), lineWidth: 1.5)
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
                    if fingers.twoFingers || PressDown.multiTouched { if changed { onTakeBack() }; takenBack = true; return }
                    guard let k = view.step(at: min(max(0, g.location.x), view.width - 0.5)) else { return }
                    let v = Double(min(1, max(0, (height - 4 - g.location.y) / max(1, height - 8))))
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
                    if !takenBack && changed { onEnd() }
                    takenBack = false; changed = false; last = nil
                }
        )
    }
}

/// The page overview: a key per 16 steps showing where steps are lit; tap to go there; its
/// context menu cuts, copies, pastes or clears that page on every lane.
struct StepPageStrip: View {
    let mainID: UUID
    let pages: Int
    let density: [Double]
    let onGo: (Int) -> Void
    @EnvironmentObject var session: Session
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<max(1, pages), id: \.self) { p in
                Button { onGo(p) } label: {
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 3).fill(palette.well)
                        RoundedRectangle(cornerRadius: 3).fill(palette.accent.opacity(0.75))
                            .frame(height: max(2, 20 * CGFloat(p < density.count ? density[p] : 0)))
                        Text("\(p + 1)").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.textPrimary).padding(.bottom, 2)
                    }
                    .frame(width: 26, height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Page \(p + 1): bars \(p + 1)")
                .accessibilityLabel("Page \(p + 1)")
                .dawContextMenu {
                    Button { session.pageEdit(mainID: mainID, page: p, action: .cut) } label: { Label("Cut Page \(p + 1)", systemImage: "scissors") }
                    Button { session.pageEdit(mainID: mainID, page: p, action: .copy) } label: { Label("Copy Page \(p + 1)", systemImage: "doc.on.doc") }
                    Button { session.pageEdit(mainID: mainID, page: p, action: .paste) } label: { Label("Paste to Page \(p + 1)", systemImage: "doc.on.clipboard") }
                    Button(role: .destructive) { session.pageEdit(mainID: mainID, page: p, action: .clear) } label: { Label("Clear Page \(p + 1)", systemImage: "eraser") }
                }
            }
        }
        .padding(3)
        .neuInset(palette.well, corner: 8, depth: 1.5)
    }
}

/// One compact kit / pattern strip: [kit] ◀ kit ▾ ▶ | [pattern] ◀ pattern ▾ ▶. Each menu lists its
/// own categories; ◀ ▶ step through the category picked last (`StepPatternStore`).
struct StepKitPatternStrip: View {
    let mainID: UUID
    let settings: BeatSequencer
    @EnvironmentObject var session: Session
    @PaletteWatch() private var palette: ColorPalette
    @State private var kitCategory = StepPatternStore.shared.kitCategory
    @State private var patternCategory = StepPatternStore.shared.patternCategory
    @State private var currentPattern: StepPatternRef? = nil
    @State private var naming: StepNaming? = nil
    @State private var nameText = ""
    @State private var folderText = ""

    enum StepNaming: Identifiable { case pattern, template, kit; var id: Self { self } }

    private var store: StepPatternStore { StepPatternStore.shared }
    private var kitName: String { DrumKitLibrary.kit(settings.kitID)?.name ?? (settings.kitID == nil ? "Choose a kit" : "Kit") }
    private var patternRef: StepPatternRef? {
        currentPattern ?? settings.patternName.map { name in
            store.patterns.first { $0.name == name }.map { .user($0.id) } ?? .factory(name)
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "cylinder.split.1x2").font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.accent)
                .frame(width: 22).accessibilityHidden(true)
            arrow("chevron.left", "Previous kit in \(kitCategory.title)") { stepKit(-1) }
            kitMenu
            arrow("chevron.right", "Next kit in \(kitCategory.title)") { stepKit(1) }
            Rectangle().fill(palette.textSecondary.opacity(0.35)).frame(width: 1, height: 24).padding(.horizontal, 3)
            Image(systemName: "square.grid.3x3.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.accent)
                .frame(width: 22).accessibilityHidden(true)
            arrow("chevron.left", "Previous pattern in \(patternCategory.title)") { stepPattern(-1) }
            patternMenu
            arrow("chevron.right", "Next pattern in \(patternCategory.title)") { stepPattern(1) }
        }
        .padding(3)
        .neuInset(palette.well, corner: 9, depth: 1.5)
        .alert(naming == .kit ? "Save Kit" : (naming == .template ? "Save as Template" : "Save Pattern"),
               isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $nameText)
            if naming != .kit { TextField("Folder (optional)", text: $folderText) }
            Button("Save") {
                switch naming {
                case .kit?: session.saveStepKit(mainID: mainID, name: nameText)
                case .template?: session.saveStepPattern(mainID: mainID, name: nameText, category: folderText, template: true)
                case .pattern?: session.saveStepPattern(mainID: mainID, name: nameText, category: folderText, template: false)
                case nil: break
                }
                naming = nil
            }
            Button("Cancel", role: .cancel) { naming = nil }
        }
    }

    private func arrow(_ icon: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.textPrimary)
                .frame(width: 28, height: 32)
                .neuRaised(palette.control, corner: 7, depth: 1.5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }

    private func chip(_ text: String, width: CGFloat) -> some View {
        HStack(spacing: 4) {
            Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.textPrimary).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.textSecondary)
        }
        .padding(.horizontal, 8)
        .frame(width: width, height: 32)
        .neuRaised(palette.control, corner: 7, depth: 1.5)
        .contentShape(Rectangle())
    }

    private var kitMenu: some View {
        Menu {
            ForEach(StepKitCategory.allCases, id: \.self) { c in
                Menu {
                    let list = store.kitEntries(in: c)
                    if list.isEmpty { Text(c == .user ? "No user kits yet" : (c == .folders ? "No Sample Folders linked" : "No favorites yet")) }
                    if c == .all {
                        // The factory banks, as before: bank › tab › genre › kit.
                        ForEach(DrumKitLibrary.kitMenu) { folder in
                            Menu(folder.bank.title) {
                                ForEach(folder.tabs) { tab in
                                    Menu(tab.tab) {
                                        ForEach(tab.genres) { genre in
                                            Menu(genre.genre) {
                                                ForEach(genre.kits) { k in kitButton(k.id, k.name, category: c) }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    } else {
                        ForEach(list.indices, id: \.self) { i in kitButton(list[i].id, list[i].name, category: c) }
                    }
                } label: {
                    if c == kitCategory { MenuCheckedLabel(c.title) } else { Text(c.title) }
                }
            }
            Divider()
            if let id = settings.kitID {
                Button { store.toggleFavoriteKit(id); session.objectWillChange.send() } label: {
                    Label(store.favoriteKits.contains(id) ? "Remove from Favorites" : "Add to Favorites", systemImage: "star")
                }
            }
            Button { nameText = ""; naming = .kit } label: { Label("Save Kit…", systemImage: "square.and.arrow.down") }
        } label: { chip(kitName, width: 132) }
        .help("Kit: \(kitName)")
        .accessibilityLabel("Kit, \(kitName)")
    }

    private func kitButton(_ id: String, _ name: String, category c: StepKitCategory) -> some View {
        Button {
            kitCategory = c
            store.kitCategory = c
            session.loadStepKitEntry(mainID: mainID, id)
        } label: {
            if id == settings.kitID { MenuCheckedLabel(name) } else { Text(name) }
        }
    }

    private var patternCategories: [StepPatternCategory] {
        [.all, .user, .templates, .favorites]
    }

    private var patternMenu: some View {
        let name = settings.patternName ?? "Choose a pattern"
        return Menu {
            ForEach(patternCategories, id: \.self) { c in
                Menu {
                    if c == .all {
                        // Every factory style as its own folder, then the saved patterns.
                        ForEach(DrumKitLibrary.styles, id: \.self) { style in
                            Menu(style) {
                                ForEach(DrumKitLibrary.patterns(inStyle: style), id: \.name) { p in
                                    patternButton(.factory(p.name), p.name, category: .style(style))
                                }
                            }
                        }
                        let users = store.patterns(in: .user)
                        if !users.isEmpty { Divider() }
                        ForEach(users.indices, id: \.self) { i in patternButton(users[i].ref, users[i].name, category: c) }
                    } else if c == .user {
                        // Saved patterns, by the folder each was saved in.
                        ForEach(store.userFolders, id: \.self) { folder in
                            Menu(folder) {
                                let inFolder = store.patterns.filter { !$0.isTemplate && $0.category == folder }
                                ForEach(inFolder) { u in patternButton(.user(u.id), u.name, category: c) }
                            }
                        }
                        let loose = store.patterns.filter { !$0.isTemplate && $0.category.isEmpty }
                        if loose.isEmpty && store.userFolders.isEmpty { Text("Nothing saved here yet") }
                        ForEach(loose) { u in patternButton(.user(u.id), u.name, category: c) }
                    } else {
                        let list = store.patterns(in: c)
                        if list.isEmpty { Text("Nothing saved here yet") }
                        ForEach(list.indices, id: \.self) { i in patternButton(list[i].ref, list[i].name, category: c) }
                    }
                } label: {
                    if c == patternCategory || (c == .all && isStyle(patternCategory)) { MenuCheckedLabel(c.title) } else { Text(c.title) }
                }
            }
            Divider()
            if let ref = patternRef {
                Button { store.toggleFavoritePattern(ref); session.objectWillChange.send() } label: {
                    Label(store.isFavorite(ref) ? "Remove from Favorites" : "Add to Favorites", systemImage: "star")
                }
            }
            Button { nameText = settings.patternName ?? ""; folderText = ""; naming = .pattern } label: { Label("Save Pattern…", systemImage: "square.and.arrow.down") }
            Button { nameText = ""; folderText = ""; naming = .template } label: { Label("Save as Template…", systemImage: "doc.badge.plus") }
            if case .user(let id)? = patternRef, store.pattern(id)?.isTemplate == true {
                Button { session.setDefaultStepTemplate(id) } label: { Label("Use as Default Template", systemImage: "checkmark.seal") }
            }
            if store.defaultTemplateID != nil {
                Button { session.setDefaultStepTemplate(nil) } label: { Label("Revert Default Template", systemImage: "arrow.uturn.backward") }
            }
            if case .user(let id)? = patternRef {
                Button(role: .destructive) { store.delete(id); currentPattern = nil; session.objectWillChange.send() } label: {
                    Label("Delete Saved Pattern", systemImage: "trash")
                }
            }
        } label: { chip(name, width: 148) }
        .help("Pattern: \(name)")
        .accessibilityLabel("Pattern, \(name)")
    }

    private func isStyle(_ c: StepPatternCategory) -> Bool { if case .style = c { return true } else { return false } }

    private func patternButton(_ ref: StepPatternRef, _ name: String, category c: StepPatternCategory) -> some View {
        Button {
            patternCategory = c
            store.patternCategory = c
            currentPattern = ref
            session.loadStepPattern(mainID: mainID, ref)
        } label: {
            if ref == patternRef { MenuCheckedLabel(name) } else { Text(name) }
        }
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

/// − value + : a stepped number with readable value; tap the value for a menu of choices.
struct StepStepper: View {
    let title: String
    let value: String
    let mixed: Bool
    let onStep: (Int) -> Void
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(palette.textSecondary).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { onStep(-1) } label: { Image(systemName: "minus").frame(width: 28, height: 28).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Down").accessibilityLabel("\(title) down")
            Text(mixed ? "Mixed" : value).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(palette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7).frame(minWidth: 52)
            Button { onStep(1) } label: { Image(systemName: "plus").frame(width: 28, height: 28).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Up").accessibilityLabel("\(title) up")
        }
        .foregroundStyle(palette.textPrimary)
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
            let x = view.x(ofStep: at)
            let r = CGRect(x: x + 1.5, y: 3, width: max(2, view.keyWidth - 3), height: size.height - 6)
            ctx.stroke(Path(roundedRect: r, cornerRadius: min(6, r.width / 3)), with: .color(color), lineWidth: 2)
        }
    }
}

// MARK: - The inspector

/// Pattern · Row · Step: every setting the keys don't show, in plain steppers and menus.
struct StepInspector: View {
    let mainID: UUID
    let settings: BeatSequencer
    let rows: [Track]
    @ObservedObject var state: StepSeqState
    @EnvironmentObject var session: Session
    @PaletteWatch() private var palette: ColorPalette
    @State private var search = ""

    private var row: Track? { rows.first { $0.id == session.selectedChannelID } ?? rows.first }

    var body: some View {
        VStack(spacing: 8) {
            Picker("Inspector", selection: $state.inspector) {
                Text("Pattern").tag(StepInspectorTab.pattern)
                Text("Row").tag(StepInspectorTab.row)
                Text("Step").tag(StepInspectorTab.step)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 10).padding(.top, 10)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 6) {
                    switch state.inspector {
                    case .pattern: patternTab
                    case .row: rowTab
                    case .step: stepTab
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
            }
        }
        .background(palette.panel)
        .overlay(alignment: .leading) { Rectangle().fill(palette.textSecondary.opacity(0.2)).frame(width: 1) }
    }

    // MARK: Pattern

    private func setPattern(_ label: String, _ change: @escaping (inout BeatSequencer) -> Void) {
        session.setPatternSettings(mainID: mainID, label: label, change)
    }

    @ViewBuilder private var patternTab: some View {
        let s = settings
        Group {
        section("Timing")
        StepStepper(title: "Length", value: "\(s.steps) steps", mixed: false) { d in session.setPatternLength(mainID: mainID, steps: s.steps + d) }
        menuRow("Rate", s.stepRate.label) {
            ForEach(StepRate.all, id: \.self) { r in
                Button { setPattern("Pattern rate") { $0.rate = r == .sixteenth ? nil : r; $0.halfTime = false } } label: { checked(r.label, r == s.stepRate) }
            }
        }
        menuRow("Direction", (s.direction ?? .forward).title) {
            ForEach(StepDirection.allCases) { d in
                Button { setPattern("Pattern direction") { $0.direction = d == .forward ? nil : d } } label: { checked(d.title, d == (s.direction ?? .forward)) }
            }
        }
        menuRow("Swing on", s.swingEighths == true ? "8ths" : "16ths") {
            Button { setPattern("Swing on 16ths") { $0.swingEighths = nil } } label: { checked("16ths", s.swingEighths != true) }
            Button { setPattern("Swing on 8ths") { $0.swingEighths = true } } label: { checked("8ths", s.swingEighths == true) }
        }
        toggleRow("Legato", s.legato == true) { on in setPattern("Legato") { $0.legato = on ? true : nil } }
        toggleRow("Mono", s.mono == true) { on in setPattern("Mono") { $0.mono = on ? true : nil } }
        StepStepper(title: "MIDI channel", value: "\(s.midiChannel ?? 1)", mixed: false) { d in
            setPattern("MIDI channel") { let c = min(16, max(1, ($0.midiChannel ?? 1) + d)); $0.midiChannel = c == 1 ? nil : c }
        }

        }
        Group {
        section("Harmony")
        menuRow("Key", s.keyRoot.map { MusicalKey.noteNames[$0] } ?? "Song key") {
            Button { setPattern("Pattern key") { $0.keyRoot = nil } } label: { checked("Song key", s.keyRoot == nil) }
            ForEach(0..<12, id: \.self) { k in
                Button { setPattern("Pattern key") { $0.keyRoot = k } } label: { checked(MusicalKey.noteNames[k], s.keyRoot == k) }
            }
        }
        menuRow("Scale", s.scaleID.map { MusicScale.named($0).name } ?? "Song scale") {
            Button { setPattern("Pattern scale") { $0.scaleID = nil } } label: { checked("Song scale", s.scaleID == nil) }
            ForEach(MusicScale.all) { sc in
                Button { setPattern("Pattern scale") { $0.scaleID = sc.id } } label: { checked(sc.name, s.scaleID == sc.id) }
            }
        }
        toggleRow("Follow song key", s.followKey != false) { on in setPattern("Follow key") { $0.followKey = on ? nil : false } }
        toggleRow("Quantize to scale", s.scaleQuantize == true) { on in setPattern("Scale quantize") { $0.scaleQuantize = on ? true : nil } }
        toggleRow("No transpose", s.noTranspose == true) { on in setPattern("No transpose") { $0.noTranspose = on ? true : nil } }
        StepStepper(title: "Transpose", value: signed(s.transpose ?? 0), mixed: false) { d in
            setPattern("Transpose") { let v = min(24, max(-24, ($0.transpose ?? 0) + d)); $0.transpose = v == 0 ? nil : v }
        }
        menuRow("Chords from", chordSourceName(s.chordSource ?? .off)) {
            Button { setPattern("Chords from") { $0.chordSource = nil } } label: { checked("Off", (s.chordSource ?? .off) == .off) }
            Button { setPattern("Chords from") { $0.chordSource = .chordTrack } } label: { checked("Chord Track", s.chordSource == .chordTrack) }
            Menu("A track's chords") {
                ForEach(session.project.tracks.filter { $0.kind == .midi && $0.stackParentID != mainID }) { t in
                    Button { setPattern("Chords from") { $0.chordSource = .track(t.id) } } label: { checked(t.name, s.chordSource == .track(t.id)) }
                }
            }
        }

        }
        Group {
        section("Find a pattern")
        TextField("Search patterns", text: $search)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12))
            .autocorrectionDisabled()
        if !search.trimmingCharacters(in: .whitespaces).isEmpty {
            let found = Array(StepPatternStore.shared.patterns(in: .all, search: search).prefix(40))
            if found.isEmpty { caption("No pattern matches") }
            ForEach(found.indices, id: \.self) { i in
                Button { session.loadStepPattern(mainID: mainID, found[i].ref) } label: {
                    Text(found[i].name).font(.system(size: 12)).foregroundStyle(palette.textPrimary).lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        }
    }

    // MARK: Row

    private func setRow(_ row: Track, _ label: String, _ change: @escaping (inout BeatRowSettings) -> Void) {
        session.setRowSettings(mainID: mainID, rowID: row.id, label: label, change)
    }

    @ViewBuilder private var rowTab: some View {
        if let row {
            let r = row.seqLane?.row ?? BeatRowSettings()
            let s = settings
            HStack(spacing: 6) {
                Capsule().fill(row.color.color).frame(width: 4, height: 18)
                Text(row.name).font(.system(size: 13, weight: .bold)).foregroundStyle(palette.textPrimary).lineLimit(1)
            }
            .padding(.top, 4)
            Group {
            section("Sound")
            menuRow("Kind", r.rowKind.title) {
                ForEach(BeatRowKind.allCases) { k in
                    Button { setRow(row, "Row kind") { $0.kind = k == .drum ? nil : k } } label: { checked(k.title, k == r.rowKind) }
                }
            }
            if r.rowKind == .chordDegree {
                menuRow("Chord tone", BeatRowSettings.degreeNames[min(BeatRowSettings.degreeNames.count - 1, max(0, r.degree ?? 0))]) {
                    ForEach(BeatRowSettings.degreeNames.indices, id: \.self) { d in
                        Button { setRow(row, "Chord tone") { $0.degree = d == 0 ? nil : d } } label: { checked(BeatRowSettings.degreeNames[d], d == (r.degree ?? 0)) }
                    }
                }
            }
            let pitch = BeatGrid.lanePitch(Project.lanePattern(row, settings: s), home: Session.laneRoot(row))
            StepStepper(title: "Note", value: StepEdit.noteName(pitch), mixed: false) { d in
                session.setRowNote(mainID: mainID, rowID: row.id, pitch: min(127, max(0, pitch + d)))
            }
            StepStepper(title: "Transpose", value: signed(r.transpose ?? 0), mixed: false) { d in
                setRow(row, "Row transpose") { let v = min(48, max(-48, ($0.transpose ?? 0) + d)); $0.transpose = v == 0 ? nil : v }
            }
            StepStepper(title: "MIDI channel", value: r.channel.map { "\($0)" } ?? "Pattern", mixed: false) { d in
                setRow(row, "Row channel") { let c = ($0.channel ?? 0) + d; $0.channel = c < 1 ? nil : min(16, c) }
            }
            }
            Group {
            section("Playback")
            StepStepper(title: "Length", value: r.length.map { "\($0) steps" } ?? "Pattern", mixed: false) { d in
                setRow(row, "Row length") { let n = ($0.length ?? s.steps) + d; $0.length = n == s.steps ? nil : min(BeatSequencer.maxSteps, max(1, n)) }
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
            let n = Project.rowSteps(row.seqLane, s)
            StepStepper(title: "Loop start", value: "\((r.loopStart ?? 0) + 1)", mixed: false) { d in
                setRow(row, "Loop start") { let v = min(n - 1, max(0, ($0.loopStart ?? 0) + d)); $0.loopStart = v == 0 ? nil : v }
            }
            StepStepper(title: "Loop end", value: "\((r.loopEnd ?? (r.length ?? n) - 1) + 1)", mixed: false) { d in
                setRow(row, "Loop end") { let end = $0.loopEnd ?? (($0.length ?? n) - 1); let v = min(n - 1, max(0, end + d)); $0.loopEnd = v == ($0.length ?? n) - 1 ? nil : v }
            }
            StepStepper(title: "Start offset", value: "\(r.startOffset ?? 0)", mixed: false) { d in
                setRow(row, "Start offset") { let v = min(n - 1, max(0, ($0.startOffset ?? 0) + d)); $0.startOffset = v == 0 ? nil : v }
            }
            }
            section("Row")
            HStack(spacing: 6) {
                smallKey("arrow.left", "Rotate left") { session.rotateSequencer(mainID: mainID, rowID: row.id, by: -1) }
                smallKey("arrow.right", "Rotate right") { session.rotateSequencer(mainID: mainID, rowID: row.id, by: 1) }
                smallKey("doc.on.doc", "Copy row settings") { session.copyRowSettings(row.id) }
                smallKey("doc.on.clipboard", "Paste row settings") { session.pasteRowSettings(mainID: mainID, rowID: row.id) }
                smallKey("arrow.counterclockwise", "Reset row settings") { setRow(row, "Reset row settings") { $0 = BeatRowSettings() } }
            }
        } else {
            caption("Add a lane to set its row.")
        }
    }

    // MARK: Step

    /// The modes the Step tab lists for the picked steps.
    private static let stepModes: [StepEditMode] = [.velocity, .gate, .note, .octave, .repeats, .chance, .offset, .rate, .condition, .channel]

    @ViewBuilder private var stepTab: some View {
        if let row {
            let picked = state.picked(row.id)
            let values = StepModeValues(all: Self.stepModes.map { session.project.stepValues(row.id, mode: $0) })
            Text(picked.isEmpty ? "Tap a step to pick it" : (picked.count == 1 ? "\(row.name) · step \(picked[0] + 1)" : "\(row.name) · \(picked.count) steps"))
                .font(.system(size: 12, weight: .bold)).foregroundStyle(palette.textPrimary).padding(.top, 4)
            HStack(spacing: 6) {
                smallKey("rectangle.dashed", "Pick the whole row") {
                    state.selection = [row.id: Set(0..<Project.rowSteps(row.seqLane, settings))]
                }
                smallKey("circle.grid.2x1.fill", "Pick the lit steps") {
                    let lit = session.project.stepValues(row.id, mode: .onOff).enumerated().filter { $0.element == 1 }.map(\.offset)
                    state.selection = [row.id: Set(lit)]
                }
                smallKey("xmark.circle", "Pick nothing") { state.selection = [:] }
            }
            if !picked.isEmpty {
                ForEach(Self.stepModes.indices, id: \.self) { m in
                    let mode = Self.stepModes[m]
                    let vs = picked.compactMap { values.all[m].indices.contains($0) ? values.all[m][$0] : nil }
                    if !vs.isEmpty || !mode.needsNote {
                        StepStepper(title: mode.title, value: vs.first.map { mode.text($0) } ?? mode.text(mode.neutral),
                                    mixed: Set(vs).count > 1) { d in
                            session.nudgeSteps(mainID: mainID, rowID: row.id, mode: mode, steps: picked, by: d)
                        }
                    }
                }
                section("Note repeat shape")
                let meta = row.seqLane?.meta?[picked[0]] ?? BeatStepMeta()
                StepStepper(title: "End level", value: "\(Int(((meta.repeatEnd ?? 1) * 100).rounded()))%", mixed: false) { d in
                    session.setRepeatShape(mainID: mainID, rowID: row.id, steps: picked, end: (meta.repeatEnd ?? 1) + 0.1 * Double(d), curve: nil, timing: nil)
                }
                StepStepper(title: "Curve", value: signed(Int(((meta.repeatCurve ?? 0) * 100).rounded())), mixed: false) { d in
                    session.setRepeatShape(mainID: mainID, rowID: row.id, steps: picked, end: nil, curve: (meta.repeatCurve ?? 0) + 0.1 * Double(d), timing: nil)
                }
                StepStepper(title: "Timing", value: signed(Int(((meta.repeatTiming ?? 0) * 100).rounded())), mixed: false) { d in
                    session.setRepeatShape(mainID: mainID, rowID: row.id, steps: picked, end: nil, curve: nil, timing: (meta.repeatTiming ?? 0) + 0.1 * Double(d))
                }
                section("Edit")
                HStack(spacing: 6) {
                    let range = picked[0]...picked[picked.count - 1]
                    smallKey("scissors", "Cut steps") { session.cutSteps(mainID: mainID, rowID: row.id, steps: range) }
                    smallKey("doc.on.doc", "Copy steps") { session.copySteps(mainID: mainID, rowID: row.id, steps: range) }
                    smallKey("doc.on.clipboard", "Paste at the first picked step") { session.pasteSteps(mainID: mainID, rowID: row.id, at: picked[0]) }
                    smallKey("eraser", "Clear steps") { session.clearSteps(mainID: mainID, rowID: row.id, steps: range) }
                    smallKey("die.face.5", "Randomize \(state.mode.title)") {
                        session.randomizeSteps(mainID: mainID, rowID: row.id, mode: state.mode, steps: picked)
                    }
                }
            }
        } else {
            caption("Add a lane to edit its steps.")
        }
    }

    // MARK: Parts

    private func section(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .bold)).foregroundStyle(palette.textSecondary)
            .padding(.top, 10).accessibilityAddTraits(.isHeader)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(palette.textSecondary)
    }

    private func signed(_ v: Int) -> String { v > 0 ? "+\(v)" : "\(v)" }

    private func chordSourceName(_ c: StepChordSource) -> String {
        switch c {
        case .off: return "Off"
        case .chordTrack: return "Chord Track"
        case .track(let id): return session.project.track(id)?.name ?? "Track"
        }
    }

    @ViewBuilder private func checked(_ title: String, _ on: Bool) -> some View {
        if on { MenuCheckedLabel(title) } else { Text(title) }
    }

    private func menuRow<Items: View>(_ title: String, _ value: String, @ViewBuilder items: () -> Items) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(palette.textSecondary).lineLimit(1)
            Spacer(minLength: 4)
            Menu { items() } label: {
                HStack(spacing: 4) {
                    Text(value).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.textPrimary).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.textSecondary)
                }
                .padding(.horizontal, 8).frame(minWidth: 96, minHeight: 28, alignment: .trailing)
                .neuRaised(palette.control, corner: 6, depth: 1)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(title)
            .accessibilityValue(value)
        }
    }

    private func toggleRow(_ title: String, _ on: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: set)) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.textPrimary)
        }
        .tint(palette.accent)
        .frame(minHeight: 30)
    }

    private func smallKey(_ icon: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.textPrimary)
                .frame(width: 34, height: 30)
                .neuRaised(palette.control, corner: 6, depth: 1.5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }
}

/// Every Step-tab mode's values for one lane (one read a redraw).
private struct StepModeValues { let all: [[Int?]] }
