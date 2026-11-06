// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers

// MARK: - STEP SEQUENCER (the Editor pane's tab, and the STEP SEQUENCER MIDI FX's window)
//
// DAWBREAKER's own step sequencer, built from BreakBoss's: a channel rack on the left (each row a
// drum or a note, with ◀ ▶ shift, the dice and clear), the step grid (16 steps a bar at 1/16),
// and the lane under it for the chosen row (VELOCITY, REPEAT, LENGTH, PITCH, OFFSET). Every
// lit step is a note in the track's MIDI region, so the piano roll shows it, the song plays and
// records it, and it plays whatever instrument the track has. Model/StepSequencer.swift holds
// the rules; every edit goes through Session (one undo step each).
//
// Layout (no overlays): header rows, then rack | grid side by side, then the lane under the
// grid. The playhead's column is drawn in the grid's own background and takes no touches.

struct StepSequencerView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let trackID: UUID
    @EnvironmentObject var session: Session
    @ObservedObject private var ui: StepSequencerUIState

    /// First row on screen (rows scroll by dragging the rack column) and first step on screen.
    @State private var rowScroll = 0
    @State private var firstStep = 0
    /// Two fingers on the grid (sliding it sideways, never painting) and the sideways travel not
    /// yet turned into whole steps.
    @State private var twoFingers = false
    @State private var slideRemainder: CGFloat = 0
    @State private var rackDragStart: Int? = nil
    /// The grid drag: the step state it paints (on / off) and the cells it already set.
    @State private var paintOn: Bool? = nil
    @State private var painted: Set<String> = []
    /// The cells this drag changed, so a second finger landing takes them back (it slides instead).
    @State private var paintedCells: [(row: StepRow, step: Int)] = []
    @State private var paintGrid: StepGrid? = nil
    /// The row whose Import from Files… is open.
    @State private var importRow: StepRow? = nil
    @State private var swingTurning = false

    static let rackWidth: CGFloat = 196
    static let rowHeight: CGFloat = 30
    static let laneHeight: CGFloat = 112
    static let minCell: CGFloat = 18

    init(trackID: UUID, state: StepSequencerUIState) {
        self.trackID = trackID
        _ui = ObservedObject(wrappedValue: state)
    }

    var body: some View {
        let _ = session.structureVersion
        let track = session.project.track(trackID)
        let region = session.stepRegion(for: trackID)
        VStack(spacing: 0) {
            header(track: track, region: region)
            if let bb = session.breakBoss(on: trackID) {
                BreakBossLinkBar(trackID: trackID, controller: bb.controller)
            }
            if let region, track?.kind == .midi {
                let rows = session.stepRows(for: trackID, region: region)
                let grid = session.stepGrid(for: trackID, region: region)
                GeometryReader { geo in
                    content(region: region, rows: rows, grid: grid, size: geo.size)
                }
            } else {
                emptyState(track: track)
            }
        }
        .background(Hardware.surround)
        .fileImporter(isPresented: Binding(get: { importRow != nil }, set: { if !$0 { importRow = nil } }),
                      allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
            defer { importRow = nil }
            guard let row = importRow, case .success(let urls) = result, let url = urls.first else { return }
            session.importSound(url, onStepRow: row, trackID: trackID)
        }
    }

    // MARK: Header

    private func header(track: Track?, region: Region?) -> some View {
        let step = session.stepBeats(for: trackID)
        let stepLabel = StepSequencer.stepChoices.first { abs($0.beats - step) < 1e-9 }?.label ?? "1/16"
        let set = session.stepRowSet(for: trackID)
        // One row when the pane is wide enough, else two (the knobs under the pickers); never clipped.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { headerLeft(track: track, region: region, stepLabel: stepLabel, set: set); Spacer(minLength: 4); headerRight(region: region) }
                .padding(.horizontal, 10).frame(height: 44)
            VStack(spacing: 0) {
                HStack(spacing: 8) { headerLeft(track: track, region: region, stepLabel: stepLabel, set: set); Spacer(minLength: 0) }.frame(height: 40)
                HStack(spacing: 8) { Spacer(minLength: 0); headerRight(region: region) }.frame(height: 40)
            }
            .padding(.horizontal, 10)
        }
        .background(Hardware.surround)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1).allowsHitTesting(false) }
    }

    @ViewBuilder
    private func headerLeft(track: Track?, region: Region?, stepLabel: String, set: StepRowSet) -> some View {
            VStack(alignment: .leading, spacing: 1) {
                Text(track?.name ?? "—").font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Text(region?.name ?? "no region").font(.system(size: 10)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            }
            .frame(width: 110, alignment: .leading)
            HStack(spacing: 3) {
                ForEach(StepTool.allCases, id: \.self) { t in
                    SquareSwitch(title: t.rawValue, isOn: ui.tool == t, onColor: t == .draw ? Hardware.capGreen : Hardware.ledRed, width: 54, height: 26) { ui.tool = t }
                }
            }
            Menu {
                ForEach(StepSequencer.stepChoices, id: \.self) { c in
                    Button { ui.stepBeats[trackID] = c.beats; firstStep = 0 } label: {
                        if c.label == stepLabel { MenuCheckedLabel(c.label) } else { Text(c.label) }
                    }
                }
            } label: { chip("STEP", stepLabel, width: 54) }
            if let region {
                HStack(spacing: 3) {
                    EngravedLabel(text: "BARS", size: 8, color: Hardware.textSecondary)
                    ForEach(StepSequencer.barChoices, id: \.self) { b in
                        let on = abs(Session.patternBeats(region) - Double(b) * session.beatsPerBar) < 1e-6
                        SquareSwitch(title: "\(b)", isOn: on, onColor: Hardware.accent, width: 26, height: 26) {
                            session.setPatternBars(trackID: trackID, regionID: region.id, bars: b); firstStep = 0
                        }
                    }
                }
            }
            Menu {
                ForEach(StepRowSet.allCases) { s in
                    Button { ui.rowSets[trackID] = s; rowScroll = 0 } label: {
                        if s == set { MenuCheckedLabel(s.rawValue) } else { Text(s.rawValue) }
                    }
                }
            } label: { chip("ROWS", set.rawValue, width: 112) }
            patternsMenu(set: set)
            kitsMenu()
    }

    @ViewBuilder
    private func headerRight(region: Region?) -> some View {
            if let region {
                let swings = session.stepGrid(for: trackID, region: region).swings
                VirtualKnob(normalized: region.stepSwing,
                            onChange: { v in session.setStepSwing(trackID: trackID, regionID: region.id, to: v, commit: false) },
                            valueText: String(format: "%.0f%%", 50 + 22 * region.stepSwing),
                            name: "Swing",
                            cap: paletteWatch.control, fill: paletteWatch.accent, diameter: 28, defaultNormalized: 0,
                            onBegin: { swingTurning = true },
                            onEnd: {
                                swingTurning = false
                                let v = session.project.track(trackID)?.region(region.id)?.stepSwing ?? 0
                                session.setStepSwing(trackID: trackID, regionID: region.id, to: v, commit: true)
                            })
                    .disabled(!swings)          // triplet steps don't swing (BreakBoss's rule)
                    .opacity(swings ? 1 : 0.4)
                VStack(spacing: 0) {
                    EngravedLabel(text: "SWING", size: 8, color: swingTurning ? Hardware.amber : Hardware.textSecondary)
                    Text(String(format: "%.0f%%", 50 + 22 * region.stepSwing)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                }
                .frame(width: 40)
                .opacity(swings ? 1 : 0.4)
            }
            VirtualKnob(normalized: Double(session.noteVelocity - 1) / 126,
                        onChange: { v in session.noteVelocity = max(1, min(127, Int((1 + v * 126).rounded()))) },
                        valueText: "\(session.noteVelocity)", name: "New step velocity",
                        cap: paletteWatch.control, fill: VelocityLane.red, diameter: 28, defaultNormalized: 99.0 / 126)
            VStack(spacing: 0) {
                EngravedLabel(text: "VEL", size: 8, color: Hardware.textSecondary)
                Text("\(session.noteVelocity)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
            }
            .frame(width: 30)
            SquareSwitch(title: "LANE", isOn: ui.laneOpen, onColor: VelocityLane.red, width: 46, height: 26) { ui.laneOpen.toggle() }
    }

    /// BreakBoss's PATTERNS: every genre's presets, written into the clip.
    private func patternsMenu(set: StepRowSet) -> some View {
        Menu {
            Text(set == .breakBoss || set == .gmDrums ? "BreakBoss patterns → this clip" : "Pick BREAKBOSS PADS or GM DRUMS rows first")
            ForEach(PatternBank.styles, id: \.self) { style in
                Menu(style) {
                    ForEach(PatternBank.presets(in: style), id: \.name) { p in
                        Button(p.name) { session.writePreset(p, trackID: trackID) }
                    }
                }
            }
        } label: { chip("PATTERNS", ui.style, width: 104) }
        .disabled(!(set == .breakBoss || set == .gmDrums))
    }

    /// BreakBoss's KITS: every factory kit, by mode bank and genre tab, plus DRUM MACHINE ERA and the
    /// kits saved in BreakBoss. Picking one loads it on this track's BreakBoss (loading BreakBoss if needed).
    private func kitsMenu() -> some View {
        let bb = session.breakBoss(on: trackID)?.controller
        let current = bb?.state.kitID
        return Menu {
            Text(bb == nil ? "Picking a kit loads BreakBoss on this track" : "BreakBoss kits · the kit picks the mode")
            ForEach(SoundMode.allCases, id: \.self) { mode in
                Menu(mode.title) {
                    ForEach(KitLibrary.genreGroups(for: mode), id: \.genre) { g in
                        Menu(g.genre) { kitButtons(g.kits, current: current) }
                    }
                }
            }
            if !KitLibrary.machineEraKits.isEmpty {
                Menu(KitLibrary.machineEraSection) { kitButtons(KitLibrary.machineEraKits, current: current) }
            }
            if let bb, !bb.userKits.isEmpty {
                Menu("MY KITS") {
                    ForEach(bb.userKits, id: \.self) { name in
                        Button { session.selectStepUserKit(name, trackID: trackID) } label: {
                            if bb.state.userKit == name { MenuCheckedLabel(name) } else { Text(name) }
                        }
                    }
                }
            }
        } label: { chip("KIT", session.stepKitName(trackID: trackID), width: 120) }
        .disabled(session.project.track(trackID)?.supportsInstrument != true)
    }

    @ViewBuilder
    private func kitButtons(_ kits: [KitDefinition], current: String?) -> some View {
        ForEach(kits) { k in
            Button { session.selectStepKit(k, trackID: trackID) } label: {
                if k.id == current { MenuCheckedLabel(k.name) } else { Text(k.name) }
            }
        }
    }

    private func chip(_ title: String, _ value: String, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: 8, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            Text(value).font(.system(size: 11, weight: .medium)).foregroundStyle(Hardware.textPrimary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(width: width, height: 30)
        .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.panelLight))
        .contentShape(Rectangle())
    }

    private func emptyState(track: Track?) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Text("STEP SEQUENCER").font(.system(size: 22, weight: .black, design: .monospaced)).kerning(3).foregroundStyle(Hardware.textPrimary)
            if track?.kind == .midi {
                Text("This track has no MIDI region yet. A pattern region holds the steps, so the piano roll, the song and recording all see them.")
                    .font(.system(size: 12)).foregroundStyle(Hardware.textSecondary).multilineTextAlignment(.center).frame(maxWidth: 480)
                Button { session.createStepPattern(trackID: trackID) } label: {
                    Text("CREATE PATTERN REGION").font(Hardware.label(11)).foregroundStyle(Hardware.accentInk)
                        .padding(.horizontal, 16).frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Hardware.accent))
                }
                .buttonStyle(.plain)
            } else {
                Text("Steps are MIDI notes: select a software instrument track.").font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Rack + grid + lane

    private func visibleSteps(_ grid: StepGrid, width: CGFloat) -> Int {
        let fit = max(4, Int(width / Self.minCell))
        if grid.steps <= fit { return grid.steps }
        let perBar = max(1, Int((session.beatsPerBar / grid.stepBeats).rounded()))
        return max(perBar, fit / perBar * perBar)
    }

    @ViewBuilder
    private func content(region: Region, rows: [StepRow], grid: StepGrid, size: CGSize) -> some View {
        let gridW = max(40, size.width - Self.rackWidth)
        let pageSteps = visibleSteps(grid, width: gridW)
        // The grid slides a step at a time (two fingers sideways, a trackpad swipe, or the arrows a page).
        let maxFirst = max(0, grid.steps - pageSteps)
        let first = min(max(0, firstStep), maxFirst)
        let shown = min(pageSteps, grid.steps - first)
        let cellW = gridW / CGFloat(pageSteps)
        let laneH = ui.laneOpen ? Self.laneHeight : 0
        let rulerH: CGFloat = 22
        let gridH = max(Self.rowHeight, size.height - laneH - rulerH)
        let fitRows = max(1, Int(gridH / Self.rowHeight))
        let top = min(max(0, rowScroll), max(0, rows.count - fitRows))
        let shownRows = Array(rows[top..<min(rows.count, top + fitRows)])
        let selected = rows.first { $0.id == ui.selectedRow[trackID] } ?? rows.first
        let cellsByRow: [String: [Int: StepCell]] = Dictionary(uniqueKeysWithValues: shownRows.map { ($0.id, StepSequencer.cells(region.notes, row: $0, grid: grid)) })

        VStack(spacing: 0) {
            HStack(spacing: 0) {
                pager(first: first, shown: shown, pageSteps: pageSteps, total: grid.steps, rows: rows.count, top: top, fit: fitRows)
                    .frame(width: Self.rackWidth, height: rulerH)
                StepRuler(first: first, shown: shown, cellW: cellW, stepBeats: grid.stepBeats, beatsPerBar: session.beatsPerBar)
                    .frame(width: gridW, height: rulerH)
            }
            HStack(spacing: 0) {
                rack(rows: shownRows, all: rows, region: region, grid: grid, selected: selected, fitRows: fitRows)
                    .frame(width: Self.rackWidth, height: gridH, alignment: .top)
                    .clipped().contentShape(Rectangle())
                ZStack(alignment: .topLeading) {
                    StepPlayheadColumn(region: region, grid: grid, first: first, cellW: cellW, height: CGFloat(shownRows.count) * Self.rowHeight)
                        .allowsHitTesting(false)
                    StepGridCanvas(rows: shownRows, cells: cellsByRow, first: first, shown: shown, cellW: cellW,
                                   rowH: Self.rowHeight, beatsPerBar: session.beatsPerBar, stepBeats: grid.stepBeats,
                                   selectedRow: selected?.id, accent: paletteWatch.accent, lit: Hardware.capGreen, panel: paletteWatch.control)
                        .gesture(gridGesture(rows: shownRows, region: region, grid: grid, first: first, shown: shown, cellW: cellW))
                }
                .frame(width: gridW, height: gridH, alignment: .topLeading)
                .clipped().contentShape(Rectangle())
                // Two fingers on the grid (or a trackpad / mouse swipe): slide it sideways along the
                // pattern, a step at a time. On the window, like the piano roll (Editors/TwoFingerGestures.swift),
                // so the one-finger painting underneath keeps working.
                .overlay(RollGestures(onPinch: { _, _, _ in }, onPan: { dx, _ in
                    slideRemainder += dx
                    let steps = Int((slideRemainder / max(1, cellW)).rounded(.towardZero))
                    guard steps != 0 else { return }
                    slideRemainder -= CGFloat(steps) * cellW
                    firstStep = min(max(0, min(firstStep, maxFirst) - steps), maxFirst)
                }, onTwoFingers: { on in
                    slideRemainder = 0
                    if on { takeBackPaint(region: region) }
                    twoFingers = on
                }))
            }
            if ui.laneOpen, let selected {
                HStack(spacing: 0) {
                    laneHeader(row: selected).frame(width: Self.rackWidth, height: laneH)
                    StepLaneView(row: selected, region: region, grid: grid, lane: ui.lane, first: first, shown: shown, cellW: cellW,
                                 trackID: trackID, accent: paletteWatch.accent)
                        .frame(width: gridW, height: laneH)
                        .clipped().contentShape(Rectangle())
                }
                .overlay(alignment: .top) { Rectangle().fill(Hardware.seam).frame(height: 1).allowsHitTesting(false) }
            }
        }
    }

    /// Page arrows and the steps on screen (more steps than fit), and the rows' position (more rows than fit).
    private func pager(first: Int, shown: Int, pageSteps: Int, total: Int, rows: Int, top: Int, fit: Int) -> some View {
        HStack(spacing: 4) {
            if total > pageSteps {
                smallKey("chevron.left") { firstStep = max(0, first - pageSteps) }
                Text("\(first + 1)–\(first + shown)/\(total)").font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                smallKey("chevron.right") { firstStep = min(max(0, total - pageSteps), first + pageSteps) }
            }
            Spacer(minLength: 0)
            if rows > fit {
                smallKey("chevron.up") { rowScroll = max(0, top - 1) }
                smallKey("chevron.down") { rowScroll = min(rows - fit, top + 1) }
            }
        }
        .padding(.horizontal, 6)
        .background(Hardware.panel)
    }

    private func smallKey(_ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                .frame(width: 22, height: 18).background(RoundedRectangle(cornerRadius: 3).fill(Hardware.panelLight))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: The channel rack

    private func rack(rows: [StepRow], all: [StepRow], region: Region, grid: StepGrid, selected: StepRow?, fitRows: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                rackRow(row, region: region, grid: grid, isSelected: row.id == selected?.id)
                    .frame(height: Self.rowHeight)
            }
            Spacer(minLength: 0)
        }
        .background(Hardware.panel)
        // Drag the rack up / down to scroll the rows (when there are more than fit).
        .simultaneousGesture(
            DragGesture(minimumDistance: 8)
                .onChanged { v in
                    guard all.count > fitRows else { return }
                    let start = rackDragStart ?? rowScroll
                    if rackDragStart == nil { rackDragStart = rowScroll }
                    rowScroll = min(max(0, start - Int((v.translation.height / Self.rowHeight).rounded())), all.count - fitRows)
                }
                .onEnded { _ in rackDragStart = nil }
        )
    }

    private func rackRow(_ row: StepRow, region: Region, grid: StepGrid, isSelected: Bool) -> some View {
        HStack(spacing: 3) {
            Button {
                ui.selectedRow[trackID] = row.id
                if !session.engine.publishedTransport.playing { session.auditionStepRow(row, velocity: session.noteVelocity) }
            } label: {
                HStack(spacing: 4) {
                    Rectangle().fill(isSelected ? paletteWatch.accent : Color.clear).frame(width: 3)
                    Text(row.name).font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(row.extra ? Hardware.textSecondary : Hardware.textPrimary).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(row.name) row")
            rowKey("chevron.left", "Shift \(row.name) left") { session.editSteps(trackID: trackID, regionID: region.id) { StepSequencer.shiftRow(&$0, row: row, grid: grid, by: -1) } }
            rowKey("chevron.right", "Shift \(row.name) right") { session.editSteps(trackID: trackID, regionID: region.id) { StepSequencer.shiftRow(&$0, row: row, grid: grid, by: 1) } }
            rowKey("dice", "New steps for \(row.name)") { session.randomizeStepRow(row, trackID: trackID, regionID: region.id, grid: grid) }
            rowKey("trash", "Clear \(row.name)") { session.editSteps(trackID: trackID, regionID: region.id) { StepSequencer.clearRow(&$0, row: row, grid: grid) } }
        }
        .padding(.trailing, 4)
        .background(isSelected ? paletteWatch.control.opacity(0.6) : Color.clear)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1).allowsHitTesting(false) }
        // A sound dropped on the row's name swaps the sound that row plays (Tyrone, Nov 5 / 6): from the
        // Library, or a file straight from the Files app.
        .onDrop(of: [.plainText, .text, .fileURL, .audio], isTargeted: nil) { providers in
            ui.selectedRow[trackID] = row.id
            if let file = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) {
                _ = file.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { session.importSound(url, onStepRow: row, trackID: trackID) }
                }
                return true
            }
            if let audio = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.audio.identifier) }) {
                audio.loadFileRepresentation(forTypeIdentifier: UTType.audio.identifier) { url, _ in
                    guard let url else { return }
                    // the system removes its copy when this returns: keep one
                    let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
                    guard (try? FileManager.default.copyItem(at: url, to: keep)) != nil else { return }
                    DispatchQueue.main.async { session.importSound(keep, onStepRow: row, trackID: trackID) }
                }
                return true
            }
            return DragPayload.load(from: providers) { payload in session.dropSound(payload, onStepRow: row, trackID: trackID) }
        }
        // Right-click (or touch and hold) on the row's name: its sound.
        .dawContextMenu {
            if session.breakBossPad(for: row, trackID: trackID) != nil {
                Button("Import from Files…") { importRow = row }
                Button("Back to the Kit's Sound") { session.revertRowSound(row, trackID: trackID) }
            } else {
                Text(session.breakBoss(on: trackID) == nil ? "Every row plays this track's instrument; row sounds swap on BreakBoss tracks"
                                                           : "Pick ROWS › BREAKBOSS PADS to swap a row's sound")
            }
        }
    }

    private func rowKey(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                .frame(width: 24, height: 22).background(RoundedRectangle(cornerRadius: 3).fill(Hardware.panelLight))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func laneHeader(row: StepRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.name).font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
            let lanes = StepLane.allCases.filter { $0 != .pitch || row.pitched }
            LazyVGrid(columns: [GridItem(.fixed(88), spacing: 3), GridItem(.fixed(88), spacing: 3)], alignment: .leading, spacing: 3) {
                ForEach(lanes) { l in
                    SquareSwitch(title: l.rawValue, isOn: ui.lane == l, onColor: VelocityLane.red, width: 88, height: 20) { ui.lane = l }
                }
            }
            Text((ui.lane == .pitch && !row.pitched) ? "PITCH is for the 808 row" : ui.lane.hint)
                .font(.system(size: 9)).foregroundStyle(Hardware.textSecondary).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(6)
        .background(Hardware.panel)
    }

    // MARK: Grid touches

    /// Tap a step: on / off (DRAW) or off (ERASE). Drag: paint the same state across steps and rows.
    private func gridGesture(rows: [StepRow], region: Region, grid: StepGrid, first: Int, shown: Int, cellW: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                guard !twoFingers else { return }
                let r = Int(v.location.y / Self.rowHeight)
                let s = first + Int(v.location.x / cellW)
                guard rows.indices.contains(r), s >= first, s < first + shown else { return }
                let row = rows[r]
                let key = "\(row.id)#\(s)"
                guard !painted.contains(key) else { return }
                painted.insert(key)
                let notes = session.project.track(trackID)?.region(region.id)?.notes ?? []
                let lit = StepSequencer.cell(notes, row: row, step: s, grid: grid) != nil
                if paintOn == nil {
                    paintOn = ui.tool == .erase ? false : !lit
                    ui.selectedRow[trackID] = row.id
                }
                guard let on = paintOn, on != lit else { return }
                let vel = session.noteVelocity
                session.editSteps(trackID: trackID, regionID: region.id, commit: false) {
                    StepSequencer.set(&$0, row: row, step: s, grid: grid, on: on, velocity: vel)
                }
                paintedCells.append((row: row, step: s))
                paintGrid = grid
                if on && !session.engine.publishedTransport.playing { session.auditionStepRow(row, velocity: vel) }
            }
            .onEnded { _ in
                if paintOn != nil, !paintedCells.isEmpty { session.editSteps(trackID: trackID, regionID: region.id, commit: true) { _ in } }
                paintOn = nil
                painted = []
                paintedCells = []
            }
    }

    /// A second finger landed: the first finger's paint is taken back (the two fingers slide the
    /// grid instead), so a slide never leaves a stray step behind.
    private func takeBackPaint(region: Region) {
        if let on = paintOn, let grid = paintGrid, !paintedCells.isEmpty {
            let cells = paintedCells, vel = session.noteVelocity
            // committed with the take-back, so nothing lands in Undo and the next edit starts clean
            session.editSteps(trackID: trackID, regionID: region.id, commit: true) { notes in
                for c in cells { StepSequencer.set(&notes, row: c.row, step: c.step, grid: grid, on: !on, velocity: vel) }
            }
        }
        paintOn = nil
        painted = []
        paintedCells = []
    }
}

// MARK: - BreakBoss link (only on a BreakBoss track)

/// BREAKBOSS → CLIP (the pattern on BreakBoss's screen into this clip) and BB PATTERN (whether
/// BreakBoss's own sequencer plays with the song; off = the clip plays its pads).
private struct BreakBossLinkBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let trackID: UUID
    @ObservedObject var controller: KnockController
    @EnvironmentObject var session: Session

    var body: some View {
        let own = controller.value(.followDAW) > 0.5 && controller.value(.playMode) > 0.5
        HStack(spacing: 8) {
            EngravedLabel(text: "BREAKBOSS", size: 9, color: Hardware.textSecondary)
            Button { session.writeBreakBossPattern(trackID: trackID) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.down").font(.system(size: 11, weight: .semibold))
                    Text("BREAKBOSS PATTERN → CLIP").font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                .foregroundStyle(Hardware.accentInk).padding(.horizontal, 10).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.accent))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            SquareSwitch(title: own ? "BB PATTERN ON" : "BB PATTERN OFF", isOn: own, onColor: Hardware.amber, width: 112, height: 24) {
                session.setBreakBossOwnPattern(trackID, on: !own)
            }
            Text(own ? "BreakBoss is playing its own pattern with the song. Steps you write here play on top; turn BB PATTERN off to hear only the clip."
                     : "The clip plays BreakBoss's pads: pads 36–47, the 808 on 48–84 (60 = the kit's tuning).")
                .font(.system(size: 10)).foregroundStyle(Hardware.textSecondary).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).frame(height: 32)
        .background(Hardware.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1).allowsHitTesting(false) }
    }
}

// MARK: - Drawing

/// Bar.beat numbers over the steps.
private struct StepRuler: View {
    let first: Int, shown: Int
    let cellW: CGFloat
    let stepBeats: Double
    let beatsPerBar: Double

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Hardware.panel))
            for k in 0..<shown {
                let s = first + k
                let beat = Double(s) * stepBeats
                let onBeat = abs(beat - beat.rounded()) < 1e-6
                guard onBeat else { continue }
                let bar = Int((beat / beatsPerBar).rounded(.down)) + 1
                let inBar = Int(beat.rounded()) % max(1, Int(beatsPerBar)) + 1
                let x = CGFloat(k) * cellW
                let label = inBar == 1 ? "\(bar)" : "\(bar).\(inBar)"
                ctx.draw(Text(label).font(.system(size: inBar == 1 ? 10 : 8, weight: inBar == 1 ? .bold : .regular, design: .monospaced))
                    .foregroundColor(inBar == 1 ? Hardware.textPrimary : Hardware.textSecondary),
                         at: CGPoint(x: x + 3, y: size.height / 2), anchor: .leading)
                ctx.fill(Path(CGRect(x: x, y: inBar == 1 ? 0 : size.height * 0.55, width: 1, height: size.height)), with: .color(Hardware.textSecondary.opacity(0.5)))
            }
        }
    }
}

/// The steps: a key per step, lit with the step's velocity; repeat hits show as marks; a pitched
/// step shows its note; a longer note shows its tail across the steps it holds.
private struct StepGridCanvas: View {
    let rows: [StepRow]
    let cells: [String: [Int: StepCell]]
    let first: Int, shown: Int
    let cellW: CGFloat, rowH: CGFloat
    let beatsPerBar: Double
    let stepBeats: Double
    let selectedRow: String?
    let accent: Color, lit: Color, panel: Color

    var body: some View {
        Canvas { ctx, size in
            for (r, row) in rows.enumerated() {
                let y = CGFloat(r) * rowH
                if row.id == selectedRow { ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: rowH)), with: .color(accent.opacity(0.07))) }
                let rowCells = cells[row.id] ?? [:]
                for k in 0..<shown {
                    let s = first + k
                    let beat = Double(s) * stepBeats
                    let beatIndex = Int((beat + 1e-9).rounded(.down))
                    let rect = CGRect(x: CGFloat(k) * cellW + 1.5, y: y + 3, width: max(2, cellW - 3), height: rowH - 6)
                    // every other beat's keys darker (BreakBoss's grid)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(panel.opacity(beatIndex % 2 == 0 ? 1 : 0.55)))
                    guard let c = rowCells[s] else { continue }
                    let v = Double(c.velocity) / 127
                    // a held note: its tail over the steps it covers
                    let tailSteps = c.count == 1 ? c.lengthBeats / stepBeats : 0
                    if tailSteps > 1.05 {
                        let w = min(CGFloat(tailSteps) * cellW, size.width - CGFloat(k) * cellW) - 3
                        ctx.fill(Path(roundedRect: CGRect(x: rect.minX, y: rect.midY - 3, width: w, height: 6), cornerRadius: 2), with: .color(lit.opacity(0.45)))
                    }
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(lit.opacity(0.35 + 0.65 * v)))
                    if c.count > 1 {
                        for h in 0..<c.count {
                            let mx = rect.minX + 3 + CGFloat(h) * (rect.width - 6) / CGFloat(c.count)
                            ctx.fill(Path(CGRect(x: mx, y: rect.maxY - 6, width: max(2, (rect.width - 6) / CGFloat(c.count) - 2), height: 3)), with: .color(Color.black.opacity(0.7)))
                        }
                    }
                    if row.pitched && cellW >= 26 {
                        ctx.draw(Text(StepSequencer.noteName(c.pitch)).font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundColor(.black.opacity(0.8)),
                                 at: CGPoint(x: rect.midX, y: rect.minY + 8))
                    }
                }
                ctx.fill(Path(CGRect(x: 0, y: y + rowH - 1, width: size.width, height: 1)), with: .color(Hardware.seam))
            }
            // bar lines
            for k in 0...shown {
                let beat = Double(first + k) * stepBeats
                if abs((beat / beatsPerBar) - (beat / beatsPerBar).rounded()) < 1e-6 {
                    ctx.fill(Path(CGRect(x: CGFloat(k) * cellW - 0.5, y: 0, width: 1, height: size.height)), with: .color(Hardware.textSecondary.opacity(0.6)))
                }
            }
        }
    }
}

/// The step under the playhead, lit in the grid's background (watches the display clock alone,
/// so the grid itself doesn't redraw every frame). Takes no touches.
private struct StepPlayheadColumn: View {
    @EnvironmentObject var clock: DisplayClock
    let region: Region
    let grid: StepGrid
    let first: Int
    let cellW: CGFloat
    let height: CGFloat

    // Watches the display clock's small box only (UI/DisplayClock.swift), so only this view redraws.
    var body: some View { TransportReader(clock.position) { _ in clockedBody } }

    @ViewBuilder private var clockedBody: some View {
        let t = clock.transport
        let step = t.playing ? StepGrid.playingStep(songBeat: t.positionBeats, region: region, grid: grid) : nil
        Canvas { ctx, size in
            guard let step, step >= first else { return }
            let x = CGFloat(step - first) * cellW
            guard x < size.width else { return }
            ctx.fill(Path(CGRect(x: x, y: 0, width: cellW, height: min(height, size.height))), with: .color(Hardware.amber.opacity(0.28)))
        }
    }
}

/// The lane under the grid for the chosen row: drag across the steps to set each one.
private struct StepLaneView: View {
    let row: StepRow
    let region: Region
    let grid: StepGrid
    let lane: StepLane
    let first: Int, shown: Int
    let cellW: CGFloat
    let trackID: UUID
    let accent: Color
    @EnvironmentObject var session: Session
    @State private var dragging = false

    /// A step's value as 0…1 of the lane's height, and its label.
    private func value(_ c: StepCell, step: Int) -> (Double, String) {
        switch lane {
        case .velocity: return (Double(c.velocity) / 127, "\(c.velocity)")
        case .repeats: return (Double(c.count) / 4, "×\(c.count)")
        case .length:
            let steps = c.count == 1 ? c.lengthBeats / grid.stepBeats : 1.0 / Double(c.count)
            return (min(1, steps / 8), steps >= 1 ? String(format: "%.2g", steps) : String(format: "%.2f", steps))
        case .pitch:
            let semis = c.pitch - row.pitch
            return (Double(semis + 12) / 24, semis == 0 ? "0" : String(format: "%+d", semis))
        case .offset:
            let o = StepSequencer.offsetSteps(c, step: step, grid: grid)
            return (0.5 + o / (2 * StepGrid.maxOffset), String(format: "%+.0f%%", o * 100))
        }
    }

    var body: some View {
        let cells = StepSequencer.cells(region.notes, row: row, grid: grid)
        let centred = lane == .pitch || lane == .offset
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Hardware.surround))
            let floorY = size.height - 14
            let topY: CGFloat = 6
            if centred {
                let mid = topY + (floorY - topY) / 2
                ctx.fill(Path(CGRect(x: 0, y: mid, width: size.width, height: 1)), with: .color(Hardware.textSecondary.opacity(0.4)))
            }
            for k in 0..<shown {
                let s = first + k
                guard let c = cells[s] else { continue }
                if lane == .pitch && !row.pitched { continue }
                let (f, label) = value(c, step: s)
                let x = CGFloat(k) * cellW
                let h = (floorY - topY) * CGFloat(min(max(f, 0), 1))
                let barX = x + cellW * 0.25, barW = max(2, cellW * 0.5)
                if centred {
                    let mid = topY + (floorY - topY) / 2
                    let y = floorY - h
                    ctx.fill(Path(CGRect(x: barX, y: min(y, mid), width: barW, height: max(2, abs(mid - y)))), with: .color(VelocityLane.red))
                } else {
                    ctx.fill(Path(CGRect(x: barX, y: floorY - h, width: barW, height: max(2, h))), with: .color(VelocityLane.red))
                }
                if cellW >= 22 {
                    ctx.draw(Text(label).font(.system(size: 8, design: .monospaced)).foregroundColor(Hardware.textSecondary),
                             at: CGPoint(x: x + cellW / 2, y: size.height - 6))
                }
            }
            if lane == .pitch && !row.pitched {
                ctx.draw(Text("PITCH IS FOR THE 808 ROW").font(.system(size: 10, weight: .semibold)).foregroundColor(Hardware.textSecondary),
                         at: CGPoint(x: size.width / 2, y: size.height / 2))
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let s = first + Int(v.location.x / cellW)
                    guard s >= first, s < first + shown, !(lane == .pitch && !row.pitched) else { return }
                    let floorY = StepSequencerView.laneHeight - 14
                    let f = Double(min(max((floorY - v.location.y) / max(1, floorY - 6), 0), 1))
                    dragging = true
                    let row = self.row, grid = self.grid, lane = self.lane
                    session.editSteps(trackID: trackID, regionID: region.id, commit: false) { notes in
                        switch lane {
                        case .velocity: StepSequencer.setVelocity(&notes, row: row, step: s, grid: grid, Int((1 + f * 126).rounded()))
                        case .repeats: StepSequencer.setRepeat(&notes, row: row, step: s, grid: grid, max(1, Int((f * 4).rounded(.up))))
                        case .length: StepSequencer.setLength(&notes, row: row, step: s, grid: grid, steps: max(0.25, (f * 32).rounded() / 4))
                        case .pitch:
                            let semis = Int((f * 24).rounded()) - 12
                            let target = row.pitch + semis
                            if row.pitches.contains(target) { StepSequencer.setPitch(&notes, row: row, step: s, grid: grid, target) }
                        case .offset: StepSequencer.setOffset(&notes, row: row, step: s, grid: grid, steps: (f - 0.5) * 2 * StepGrid.maxOffset)
                        }
                    }
                }
                .onEnded { _ in
                    if dragging { session.editSteps(trackID: trackID, regionID: region.id, commit: true) { _ in } }
                    dragging = false
                }
        )
    }
}
