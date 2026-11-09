// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers

// MARK: - The Step Sequencer grid (rebuilt 2026-11-09)
//
// Lives in its pop-up window (UI/BeatSequencerWindow.swift). Every lane is a Quick Sampler track
// whose pattern region's notes are its steps (Model/BeatGrid.swift), so the grid and the piano
// roll show the same notes.
//
//   toolbar   KIT ◀ ▶ · PATTERN ◀ ▶ · LENGTH 16 / 32 / 64 · AT BAR ◀ n ▶ ⤓ · SWING key + knob ·
//             HUMANIZE key + knob · QUANTIZE · VEL (new steps) · FILES (sounds from the Files app) · CLEAR
//   ruler     bar.beat numbers; a red line to where the song is in the pattern (the only part that
//             follows the song position). Keys keep one size (BeatViewport.keyWidth): the wider the
//             window, the more steps show, up to 64; two fingers sideways (or a trackpad / mouse
//             scroll) move through them when the window is narrower. Steps past the length show
//             dimmed and empty; lighting one makes the pattern long enough to hold it.
//   a lane    name (tap: select + hear) · its sound · ROLL (the lane's notes in the piano roll) ·
//             VOL / PAN · green lamp (on / off) · the keys · dice (a new part) · ✕ (clear).
//             Drop a sound on a lane (Library, or a file from the Files app): the lane plays it.
//   keys      tap: on / off · drag along the lane: paint · pull DOWN on a key (finger, trackpad or
//             mouse): note repeats, 2 … 8 (an unlit key lights first), push back up: fewer.
//   lane menu Fill Every Step / 2 / 4, Randomize, Humanize, Quantize, Clear, Open in Piano Roll,
//             Replace Sound from Files…, Audio FX…, Remove Lane.
//   below     drop sounds or a folder (or tap to pick in Files) to add lanes.
//
// Every edit is one undo step (a drag too). Nothing sits over anything else: the toolbar, the
// ruler and each lane are their own rows; one Canvas draws a lane's keys.

/// The sequencer's own colours: near-black lanes, grey keys, red lamps.
enum BeatLook {
    static let red = Color(red: 0.90, green: 0.33, blue: 0.24)
    static let lampOff = Color(white: 0.17)
    static let well = Color(white: 0.085)
    static let plate = Color(white: 0.12)
    static let lightKey = (top: Color(white: 0.66), bottom: Color(white: 0.50))
    static let darkKey = (top: Color(white: 0.44), bottom: Color(white: 0.33))
    static let green = Color(red: 0.62, green: 0.95, blue: 0.30)
    static let text = Color(white: 0.92)
    static let dim = Color(white: 0.55)
}

/// Sounds dropped from outside the app (the Files app): copied out of the drop in the background,
/// handed over on the main thread. Library drops travel as `DragPayload` text instead.
enum BeatFileDrop {
    static let types: [UTType] = DragPayload.types + [.audio, .fileURL]

    /// True when the drop holds files rather than a Library payload.
    static func holdsFiles(_ providers: [NSItemProvider]) -> Bool {
        !providers.contains { $0.canLoadObject(ofClass: NSString.self) } &&
            providers.contains { $0.hasItemConformingToTypeIdentifier(UTType.audio.identifier) || $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
    }

    /// Each dropped sound is copied (off the main thread) into a temporary folder; `done` gets the copies.
    static func load(_ providers: [NSItemProvider], done: @escaping ([URL]) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SequencerDrop-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [(Int, URL)] = []
        for (i, p) in providers.enumerated() {
            let type = p.hasItemConformingToTypeIdentifier(UTType.audio.identifier) ? UTType.audio.identifier : UTType.fileURL.identifier
            group.enter()
            _ = p.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                defer { group.leave() }
                guard let url else { return }
                let copy = folder.appendingPathComponent("\(i)-" + url.lastPathComponent)
                guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { return }
                lock.lock(); urls.append((i, copy)); lock.unlock()
            }
        }
        group.notify(queue: .main) { done(urls.sorted { $0.0 < $1.0 }.map(\.1)) }
    }
}

struct BeatSequencerView: View {
    let mainID: UUID
    /// The pop-up window's gesture shield (its own two-finger scroll isn't blocked by it).
    var shieldID: UUID? = nil
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    /// How far the grid is scrolled sideways (points; BeatViewport keeps it in range).
    @State private var scrollX: CGFloat = 0
    /// Two fingers are on the grid (or a trackpad scroll runs): key drags stand aside.
    @State private var twoFingers = false
    /// The Files picker: open, and the lane it fills (nil = new lanes).
    @State private var importing = false
    @State private var importRow: UUID? = nil
    /// The lane a sound is being dragged over (it lights).
    @State private var dropLane: UUID? = nil

    static let headerWidth: CGFloat = 236
    static let sideWidth: CGFloat = 44
    static let laneHeight: CGFloat = 64
    static let rulerHeight: CGFloat = 30

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        let _ = session.structureVersion
        let p = session.project
        if let main = p.track(mainID), let s = main.sequencer {
            let rows = p.sequencerRows(mainID)
            VStack(spacing: 0) {
                toolbar(main: main, settings: s, rows: rows)
                grid(settings: s, rows: rows)
            }
            .background(Hardware.surround)
            // Drops anywhere else on the sequencer: sounds and folders add lanes; plug-ins go to the
            // stack's main (Audio FX on the sum).
            .onDrop(of: BeatFileDrop.types, isTargeted: nil) { providers, _ in
                if BeatFileDrop.holdsFiles(providers) {
                    BeatFileDrop.load(providers) { urls in session.importSequencerFiles(urls, mainID: mainID) }
                    return true
                }
                return DragPayload.load(from: providers) { payload in
                    if payload.kind == .plugin { session.drop(payload, onTrack: mainID, atBeat: 0) } else { session.addSequencerRows(payload, to: mainID) }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
                let row = importRow
                importRow = nil
                if case .success(let urls) = result { session.importSequencerFiles(urls, mainID: mainID, rowID: row) }
            }
        } else {
            Text("This stack has no step sequencer.").font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Hardware.surround)
        }
    }

    private func grid(settings s: BeatSequencer, rows: [Track]) -> some View {
        GeometryReader { geo in
            let available = max(60, geo.size.width - Self.headerWidth - Self.sideWidth)
            let view = BeatViewport(available: available, scroll: scrollX)
            VStack(spacing: 0) {
                ruler(settings: s, rows: rows, view: view)
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        ForEach(rows) { row in lane(row, settings: s, view: view) }
                        dropRow(empty: rows.isEmpty)
                    }
                }
                .stillWhileKnobsTurn()      // the lanes' VOL / PAN knobs turn; the list doesn't scroll
            }
            // Two fingers sideways (or a trackpad / mouse scroll) move the grid through the steps;
            // the keys never change size. Up / down stays with the lane list.
            .overlay(RollGestures(onPinch: { _, _, _ in }, onPan: { dx, _ in
                guard dx != 0 else { return }
                scrollX = BeatViewport(available: available, scroll: scrollX).scrolled(by: dx).scroll
            }, onTwoFingers: { on in twoFingers = on }, shieldID: shieldID))
        }
        .background(BeatLook.well)
    }

    // MARK: Toolbar

    private func toolbar(main: Track, settings s: BeatSequencer, rows: [Track]) -> some View {
        ViewThatFits(in: .horizontal) {
            toolbarRow(main: main, settings: s, rows: rows)
            ScrollView(.horizontal, showsIndicators: false) { toolbarRow(main: main, settings: s, rows: rows) }.stillWhileKnobsTurn()
        }
        .frame(height: 52)
        .background(Hardware.surround)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1) }
    }

    private func toolbarRow(main: Track, settings s: BeatSequencer, rows: [Track]) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(main.name).font(.system(size: 13, weight: .bold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Text("\(rows.count) LANE\(rows.count == 1 ? "" : "S")").font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Hardware.textSecondary).lineLimit(1)
            }
            .frame(width: 64, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { session.select(mainID) }
            kitControl(settings: s)
            patternControl(settings: s)
            lengthControl(settings: s)
            placeControl(settings: s)
            grooveControls(settings: s)
            velocityMenu
            textKey("FILES", lit: false, name: "Add sounds from the Files app") { importRow = nil; importing = true }
            Spacer(minLength: 4)
            textKey("CLEAR", lit: false, name: "Clear every lane's steps") { session.clearSequencerPattern(mainID: mainID) }
        }
        .padding(.horizontal, 10)
        .frame(height: 52)
    }

    /// KIT (the loaded kit decides the mode: what ◀ ▶ and the PATTERN list offer).
    private func kitControl(settings s: BeatSequencer) -> some View {
        let kit = DrumKitLibrary.kit(s.kitID)
        let mode = DrumKitLibrary.mode(forKit: s.kitID)
        return stepper(name: "kit") {
            if let k = DrumKitLibrary.kit(after: s.kitID, by: -1, mode: mode) { session.loadDrumKit(mainID: mainID, kitID: k.id) }
        } next: {
            if let k = DrumKitLibrary.kit(after: s.kitID, by: 1, mode: mode) { session.loadDrumKit(mainID: mainID, kitID: k.id) }
        } menu: {
            Menu {
                ForEach(DrumKitLibrary.kitMenu) { folder in
                    Menu {
                        ForEach(folder.tabs) { tab in
                            Menu(tab.tab) {
                                ForEach(tab.genres) { genre in
                                    Menu(genre.genre) {
                                        ForEach(genre.kits) { k in
                                            Button { session.loadDrumKit(mainID: mainID, kitID: k.id) } label: {
                                                if k.id == s.kitID { MenuCheckedLabel(k.name) } else { Text(k.name) }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    } label: {
                        if kit != nil && mode == folder.bank { MenuCheckedLabel(folder.bank.title) } else { Text(folder.bank.title) }
                    }
                }
            } label: { dropChip("KIT · \(mode.title)", kit?.name ?? "CHOOSE A KIT", width: 140) }
            .accessibilityLabel("Kit, \(mode.title.lowercased()), \(kit?.name ?? "none")")
        }
    }

    /// PATTERN (Vintage: the 13 live-drummer styles; Modern: every other style; Texture: all).
    private func patternControl(settings s: BeatSequencer) -> some View {
        let mode = DrumKitLibrary.mode(forKit: s.kitID)
        return stepper(name: "pattern") {
            if let p = DrumKitLibrary.pattern(after: s.patternName, by: -1, mode: mode) { session.loadDrumPattern(mainID: mainID, name: p.name) }
        } next: {
            if let p = DrumKitLibrary.pattern(after: s.patternName, by: 1, mode: mode) { session.loadDrumPattern(mainID: mainID, name: p.name) }
        } menu: {
            Menu {
                ForEach(DrumKitLibrary.styles(for: mode), id: \.self) { style in
                    Menu(style.uppercased()) {
                        ForEach(DrumKitLibrary.patterns(inStyle: style), id: \.name) { p in
                            Button { session.loadDrumPattern(mainID: mainID, name: p.name) } label: {
                                if p.name == s.patternName { MenuCheckedLabel(p.name) } else { Text(p.name) }
                            }
                        }
                    }
                }
            } label: { dropChip("PATTERN", s.patternName ?? "CHOOSE A PATTERN", width: 170) }
            .accessibilityLabel("Pattern, \(s.patternName ?? "none")")
        }
    }

    /// LENGTH 16 / 32 / 64 steps.
    private func lengthControl(settings s: BeatSequencer) -> some View {
        HStack(spacing: 2) {
            Text("STEPS").font(.system(size: 8, weight: .bold)).foregroundStyle(Hardware.textSecondary).padding(.horizontal, 4)
            ForEach(BeatSequencer.stepChoices, id: \.self) { n in
                modeKey("\(n)", on: s.steps == n) { session.setSequencerLength(mainID: mainID, steps: n) }
                    .accessibilityLabel("\(n) steps")
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(Hardware.shade(0.35)))
    }

    /// Where the pattern sits in the song.
    private func placeControl(settings s: BeatSequencer) -> some View {
        let bar = Int((s.patternStartBeat / session.beatsPerBar + 1e-9).rounded(.down)) + 1
        return HStack(spacing: 2) {
            key(icon: "chevron.left", name: "Pattern one bar earlier", enabled: s.patternStartBeat > 0) {
                session.moveSequencerPattern(mainID: mainID, byBars: -1)
            }
            VStack(spacing: 0) {
                Text("AT").font(.system(size: 8, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                Text("BAR \(bar)").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
            }
            .frame(width: 48)
            key(icon: "chevron.right", name: "Pattern one bar later") { session.moveSequencerPattern(mainID: mainID, byBars: 1) }
            key(icon: "arrow.down.to.line", name: "Pattern at the playhead's bar") { session.moveSequencerPatternToPlayhead(mainID: mainID) }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(Hardware.shade(0.35)))
    }

    /// SWING (played by the regions) · HUMANIZE (written into the notes) · QUANTIZE.
    private func grooveControls(settings s: BeatSequencer) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                textKey("SWING", lit: s.swingOn, name: "Swing on or off") { session.toggleSequencerSwing(mainID: mainID) }
                ColorKnob(value: Binding(get: { s.swing / 0.5 }, set: { v in session.setSequencerAmountLive(mainID: mainID) { $0.swing = v * 0.5 } }),
                          color: BeatLook.red, size: 28, bipolar: false,
                          onBegin: {}, onEnd: { session.endSequencerAmount("Swing amount") },
                          defaultValue: 0.5, name: "Swing amount", format: { "\(Int(($0 * 100).rounded()))%" })
            }
            HStack(spacing: 6) {
                textKey("HUMANIZE", lit: false, name: "Humanize every lane: random velocity and small timing moves") { session.humanizeSequencer(mainID: mainID) }
                ColorKnob(value: Binding(get: { s.humanize }, set: { v in session.setSequencerAmountLive(mainID: mainID) { $0.humanize = v } }),
                          color: BeatLook.red, size: 28, bipolar: false,
                          onBegin: {}, onEnd: { session.endSequencerAmount("Humanize amount") },
                          defaultValue: 0.35, name: "Humanize amount", format: { "\(Int(($0 * 100).rounded()))%" })
            }
            textKey("QUANTIZE", lit: false, name: "Quantize every lane to 1/16") { session.quantizeSequencer(mainID: mainID) }
        }
    }

    private var velocityMenu: some View {
        Menu {
            ForEach([127, 110, 100, 80, 64, 40], id: \.self) { v in
                Button { session.noteVelocity = v } label: {
                    if session.noteVelocity == v { MenuCheckedLabel("New steps: \(MIDIValueDisplay.current.text(v))") } else { Text("New steps: \(MIDIValueDisplay.current.text(v))") }
                }
            }
        } label: { dropChip("VEL", MIDIValueDisplay.current.text(session.noteVelocity), width: 52) }
        .accessibilityLabel("Velocity of new steps")
    }

    private func stepper<M: View>(name: String, previous: @escaping () -> Void, next: @escaping () -> Void, @ViewBuilder menu: () -> M) -> some View {
        HStack(spacing: 2) {
            key(icon: "chevron.left", name: "Previous \(name)", action: previous)
            menu()
            key(icon: "chevron.right", name: "Next \(name)", action: next)
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(Hardware.shade(0.35)))
    }

    private func dropChip(_ title: String, _ value: String, width: CGFloat) -> some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 8, weight: .semibold)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
                Text(value).font(.system(size: 11, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1).minimumScaleFactor(0.6)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.textSecondary)
        }
        .padding(.horizontal, 7)
        .frame(width: width, height: 34)
        .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.control))
        .contentShape(Rectangle())
    }

    private func key(icon: String, name: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(enabled ? Hardware.textPrimary : Hardware.textDisabled)
                .frame(width: 26, height: 34)
                .background(RoundedRectangle(cornerRadius: 5).fill(Hardware.wash(0.06)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(name)
    }

    private func modeKey(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .bold))
                .foregroundStyle(on ? .white : Hardware.textPrimary)
                .frame(width: 28, height: 30)
                .background(RoundedRectangle(cornerRadius: 5).fill(on ? BeatLook.red : Hardware.wash(0.06)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func textKey(_ title: String, lit: Bool, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 10, weight: .bold)).kerning(0.4)
                .foregroundStyle(lit ? .white : Hardware.textPrimary)
                .padding(.horizontal, 10).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 6).fill(lit ? BeatLook.red : Hardware.control))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(lit ? "On" : "Off")
    }

    // MARK: Ruler

    private func ruler(settings s: BeatSequencer, rows: [Track], view: BeatViewport) -> some View {
        let reference = rows.lazy.compactMap { BeatGrid.patternRegion(in: $0.regions, at: s.patternStartBeat) }.first
        let all = view.width >= BeatViewport.contentWidth - 0.5
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(s.steps) STEPS · \(min(view.stepsShown, BeatSequencer.maxSteps)) SHOWN · \(view.barsText)")
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(BeatLook.dim).lineLimit(1)
                Text(all ? "STRETCH OR SHRINK THE WINDOW FOR MORE OR FEWER STEPS" : "STRETCH THE WINDOW OR 2 FINGERS SIDEWAYS FOR MORE STEPS")
                    .font(.system(size: 8, weight: .medium)).foregroundStyle(BeatLook.dim.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.leading, 12)
            .frame(width: Self.headerWidth, alignment: .leading)
            TransportReader(clock.position) { t in
                let at = reference.flatMap { BeatGrid.position(songBeat: t.positionBeats, steps: s.steps, region: $0) }
                Canvas { ctx, size in
                    for i in view.visibleSteps where i % 4 == 0 {
                        let x = view.x(ofStep: i) + 3
                        let barN = i / 16 + 1, beat = (i % 16) / 4 + 1
                        let label = beat == 1 ? "\(barN)" : "\(barN).\(beat)"
                        let past = i >= s.steps
                        ctx.draw(Text(label).font(.system(size: beat == 1 ? 13 : 11, weight: beat == 1 ? .bold : .medium))
                                    .foregroundColor(past ? BeatLook.dim.opacity(0.5) : (beat == 1 ? BeatLook.text : BeatLook.dim)),
                                 at: CGPoint(x: x, y: 11), anchor: .leading)
                    }
                    ctx.fill(Path(CGRect(x: 0, y: size.height - 4, width: size.width, height: 3)), with: .color(BeatLook.plate))
                    if let at {
                        let w = min(size.width, CGFloat(at) * BeatViewport.keyWidth - view.scroll)
                        if w > 0 { ctx.fill(Path(CGRect(x: 0, y: size.height - 4, width: w, height: 3)), with: .color(BeatLook.red)) }
                    }
                }
                .clipped()
            }
            .frame(width: view.width, height: Self.rulerHeight)
            Spacer(minLength: 0)
        }
        .frame(height: Self.rulerHeight)
        .background(BeatLook.well)
        .accessibilityHidden(true)
    }

    // MARK: A lane

    private func lane(_ row: Track, settings s: BeatSequencer, view: BeatViewport) -> some View {
        let cells = session.sequencerCells(row, settings: s)
        let steps = (0..<BeatSequencer.maxSteps).map { i in i < cells.count ? cells[i].step : BeatStep() }
        let selected = session.selectedChannelID == row.id
        let targeted = dropLane == row.id
        return HStack(spacing: 0) {
            laneHeader(row, selected: selected)
                .frame(width: Self.headerWidth, height: Self.laneHeight)
            BeatLaneKeys(steps: steps, view: view, patternSteps: s.steps, height: Self.laneHeight, twoFingers: twoFingers,
                         onPaint: { idx, on in
                             session.setSequencerSteps(mainID: mainID, rowID: row.id, steps: idx, on: on, velocity: session.noteVelocity, live: true)
                         },
                         onRepeats: { step, n in session.setSequencerRepeats(mainID: mainID, rowID: row.id, step: step, repeats: n, live: true) },
                         onAudition: { session.auditionAddedStep(row.id) },
                         onEnd: { label in session.commitSequencerGesture(label) },
                         onTakeBack: { session.cancelLiveEdit() })
                .frame(width: view.width, height: Self.laneHeight)
                .clipped()
                .accessibilityElement()
                .accessibilityLabel("\(row.name) steps")
                .accessibilityValue(steps.prefix(s.steps).enumerated().filter { $0.element.on }.map { "\($0.offset + 1)" }.joined(separator: ", "))
            laneSide(row)
                .frame(width: Self.sideWidth, height: Self.laneHeight)
            Spacer(minLength: 0)
        }
        .frame(height: Self.laneHeight)
        .background(targeted ? BeatLook.red.opacity(0.22) : (selected ? BeatLook.red.opacity(0.06) : Color.clear))
        .dawContextMenu { laneMenu(row) }
        // A sound dropped ON the lane: the lane plays it (Library sound, or a file from the Files app).
        .onDrop(of: BeatFileDrop.types, isTargeted: Binding(get: { dropLane == row.id }, set: { on in
            if on { dropLane = row.id } else if dropLane == row.id { dropLane = nil }
        })) { providers, _ in
            if BeatFileDrop.holdsFiles(providers) {
                BeatFileDrop.load(providers) { urls in session.importSequencerFiles(Array(urls.prefix(1)), mainID: mainID, rowID: row.id) }
                return true
            }
            return DragPayload.load(from: providers) { payload in
                if payload.kind == .plugin { session.drop(payload, onTrack: row.id, atBeat: 0) } else { session.replaceSequencerSound(payload, rowID: row.id) }
            }
        }
    }

    private func laneHeader(_ row: Track, selected: Bool) -> some View {
        HStack(spacing: 6) {
            Button {
                session.select(row.id)
                session.auditionSequencerRow(row.id)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name).font(.system(size: 13, weight: .bold)).foregroundStyle(selected ? BeatLook.red : BeatLook.text).lineLimit(1)
                    Text(row.seqLane?.sound ?? "TAP TO HEAR").font(.system(size: 8, weight: .medium)).foregroundStyle(BeatLook.dim).lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(row.name), select and hear")
            Button { session.openSequencerLaneInPianoRoll(mainID: mainID, rowID: row.id) } label: {
                VStack(spacing: 1) {
                    Image(systemName: "pianokeys").font(.system(size: 11, weight: .semibold))
                    Text("ROLL").font(.system(size: 7, weight: .heavy))
                }
                .foregroundStyle(BeatLook.text)
                .frame(width: 32, height: 34)
                .background(RoundedRectangle(cornerRadius: 5).fill(BeatLook.plate))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(row.name)'s notes in the piano roll")
            BeatLaneStrip(live: session.live(row.id), rowID: row.id)
        }
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 7).fill(BeatLook.plate)
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(selected ? BeatLook.red : Color.clear, lineWidth: 1.5))
                .padding(.vertical, 3).padding(.horizontal, 4)
        )
    }

    /// Dice (a new part for the lane) and ✕ (clear it), stacked at the lane's end.
    private func laneSide(_ row: Track) -> some View {
        VStack(spacing: 4) {
            sideKey("die.face.5", name: "New random part for \(row.name)") { session.randomizeSequencerLane(mainID: mainID, rowID: row.id) }
            sideKey("xmark", name: "Clear \(row.name)") { session.clearSequencerRow(mainID: mainID, rowID: row.id) }
        }
    }

    private func sideKey(_ icon: String, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(BeatLook.text)
                .frame(width: 34, height: 26)
                .background(RoundedRectangle(cornerRadius: 5).fill(BeatLook.plate))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }

    @ViewBuilder
    private func laneMenu(_ row: Track) -> some View {
        Group {
            Button { session.fillSequencerLane(mainID: mainID, rowID: row.id, every: 1) } label: { Label("Fill Every Step", systemImage: "square.grid.4x3.fill") }
            Button { session.fillSequencerLane(mainID: mainID, rowID: row.id, every: 2) } label: { Label("Fill Every 2 Steps", systemImage: "square.grid.3x3") }
            Button { session.fillSequencerLane(mainID: mainID, rowID: row.id, every: 4) } label: { Label("Fill Every 4 Steps", systemImage: "square.grid.2x2") }
            Divider()
            Button { session.randomizeSequencerLane(mainID: mainID, rowID: row.id) } label: { Label("Randomize Lane", systemImage: "die.face.5") }
            Button { session.humanizeSequencer(mainID: mainID, rowID: row.id) } label: { Label("Humanize Lane", systemImage: "waveform.path") }
            Button { session.quantizeSequencer(mainID: mainID, rowID: row.id) } label: { Label("Quantize Lane", systemImage: "metronome") }
            Button { session.clearSequencerRow(mainID: mainID, rowID: row.id) } label: { Label("Clear Lane", systemImage: "eraser") }
        }
        Group {
            Divider()
            Button { session.openSequencerLaneInPianoRoll(mainID: mainID, rowID: row.id) } label: { Label("Open in Piano Roll", systemImage: "pianokeys") }
            Button { importRow = row.id; importing = true } label: { Label("Replace Sound from Files…", systemImage: "folder") }
            Button { session.openRack(row.id) } label: { Label("Audio FX…", systemImage: "slider.horizontal.3") }
            Divider()
            Button(role: .destructive) { session.removeSequencerRow(row.id) } label: { Label("Remove Lane", systemImage: "trash") }
        }
    }

    /// The last row: where more sounds go (a tap picks them in the Files app).
    private func dropRow(empty: Bool) -> some View {
        Button { importRow = nil; importing = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus.square.dashed").font(.system(size: 16, weight: .medium))
                Text(empty ? "PICK A KIT ABOVE, DROP SOUNDS HERE, OR TAP TO ADD SOUNDS FROM FILES"
                           : "DROP SOUNDS OR A FOLDER HERE, OR TAP TO ADD SOUNDS FROM FILES")
                    .font(.system(size: 11, weight: .semibold)).kerning(1).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(BeatLook.dim)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(BeatLook.dim.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10).padding(.vertical, 10)
        .accessibilityLabel("Add sounds from the Files app")
    }
}

// MARK: - A lane's VOL / PAN knobs and lamp

/// Watches only the lane's channel box, so turning a knob redraws just this.
struct BeatLaneStrip: View {
    @ObservedObject var live: ChannelLive
    let rowID: UUID
    @EnvironmentObject var session: Session

    /// The VOL knob's position for a level: 0.71 = 0 dB, the top = +6 dB, the bottom = silent.
    static func knob(fromDecibels db: Double) -> Double { db <= -119 ? 0 : min(1, sqrt(pow(10, db / 20) / 2)) }
    static func decibels(fromKnob v: Double) -> Double { v <= 0.001 ? -120 : max(-120, 20 * log10(2 * v * v)) }

    var body: some View {
        HStack(spacing: 4) {
            ColorKnob(value: Binding(get: { Self.knob(fromDecibels: live.faderDecibels) },
                                     set: { session.setFader(rowID, decibels: Self.decibels(fromKnob: $0)) }),
                      color: Color(white: 0.75), size: 30, bipolar: false,
                      onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Volume") },
                      defaultValue: Self.knob(fromDecibels: 0), name: "\(live.name) volume",
                      format: { v in PanReadout.decibels(Self.decibels(fromKnob: v)) })
            ColorKnob(value: Binding(get: { (live.pan + 1) / 2 }, set: { session.setPan(rowID, $0 * 2 - 1) }),
                      color: Color(white: 0.75), size: 30, bipolar: true,
                      onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Pan") },
                      defaultValue: 0.5, name: "\(live.name) pan",
                      format: { v in PanReadout.signed(v * 2 - 1) })
            Button { session.toggleSequencerLane(rowID) } label: {
                Circle().fill(live.mute ? BeatLook.lampOff : BeatLook.green)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.5), lineWidth: 1))
                    .frame(width: 13, height: 13)
                    .frame(width: 24, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(live.name) on")
            .accessibilityValue(live.mute ? "Off" : "On")
        }
    }
}

// MARK: - A lane's step keys

/// The keys of a lane, in one Canvas, with one drag for every edit. Tap: on / off. Drag along the
/// lane: paint (the first key decides on or off). Pull DOWN on a key: note repeats (an unlit key
/// lights first); push up: fewer.
struct BeatLaneKeys: View {
    let steps: [BeatStep]
    let view: BeatViewport
    /// The pattern's length in steps: keys past it draw dimmed (they show empty).
    var patternSteps: Int = BeatSequencer.maxSteps
    let height: CGFloat
    /// Two fingers on the grid: a drag in progress is taken back and nothing new starts.
    var twoFingers = false
    let onPaint: ([Int], Bool) -> Void
    let onRepeats: (Int, Int) -> Void
    let onAudition: () -> Void
    let onEnd: (String) -> Void
    /// Put back what a drag changed (it turned into a two-finger scroll).
    var onTakeBack: () -> Void = {}

    private var cell: CGFloat { BeatViewport.keyWidth }

    private enum Mode { case undecided, paint(Bool), repeats(start: Int, step: Int) }
    @State private var mode: Mode? = nil
    @State private var startIndex = 0
    @State private var touched: Set<Int> = []
    @State private var lastRepeats = 0
    @State private var takenBack = false

    var body: some View {
        Canvas { ctx, size in
            for i in view.visibleSteps where steps.indices.contains(i) {
                let x = view.x(ofStep: i)
                var ctx = ctx
                if i >= patternSteps { ctx.opacity = 0.4 }
                BeatLaneKeys.drawKey(ctx, rect: CGRect(x: x + 2, y: 5, width: max(2, cell - 4), height: size.height - 10),
                                     step: i < patternSteps ? steps[i] : BeatStep(), lightGroup: (i / 4) % 2 == 0)
                if i % 16 == 0 && i > 0 {
                    ctx.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)), with: .color(Color.white.opacity(0.25)))
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    guard !takenBack else { return }
                    if twoFingers { takeBack(); return }
                    changed(g)
                }
                .onEnded { g in
                    if takenBack || twoFingers { takenBack = false; mode = nil; touched = []; return }
                    ended(g)
                }
        )
        .onChange(of: twoFingers) { on in if on && mode != nil { takeBack() } }
    }

    private func takeBack() {
        switch mode {
        case .paint?, .repeats?: onTakeBack()
        default: break
        }
        mode = nil
        touched = []
        takenBack = true
    }

    /// One key: a tall grey key (light or dark by beat), its lamp at the top. Lit, the lamp is red
    /// (dim for a step that only sometimes plays) and the key takes a faint red cast. Note repeats
    /// split the key into that many slices under the lamp.
    static func drawKey(_ ctx: GraphicsContext, rect: CGRect, step st: BeatStep, lightGroup: Bool) {
        let shade = lightGroup ? BeatLook.lightKey : BeatLook.darkKey
        let body = Path(roundedRect: rect, cornerRadius: 4)
        ctx.fill(body, with: .linearGradient(Gradient(colors: [shade.top, shade.bottom]),
                                             startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
        if st.on { ctx.fill(body, with: .color(BeatLook.red.opacity(0.16 + 0.2 * Double(st.velocity) / 127))) }
        ctx.stroke(body, with: .color(Color.black.opacity(0.35)), lineWidth: 1)
        let lampW = min(rect.width - 6, 24), lampH: CGFloat = 7
        let lamp = CGRect(x: rect.midX - lampW / 2, y: rect.minY + 7, width: lampW, height: lampH)
        if st.on {
            ctx.fill(Path(roundedRect: lamp.insetBy(dx: -2, dy: -2), cornerRadius: 4), with: .color(BeatLook.red.opacity(0.25 * st.chance)))
            ctx.fill(Path(roundedRect: lamp, cornerRadius: 3), with: .color(BeatLook.red.opacity(0.45 + 0.55 * st.chance)))
        } else {
            ctx.fill(Path(roundedRect: lamp, cornerRadius: 3), with: .color(BeatLook.lampOff))
        }
        ctx.stroke(Path(roundedRect: lamp, cornerRadius: 3), with: .color(Color.black.opacity(0.5)), lineWidth: 0.75)
        if st.on && st.repeats > 1 {
            // The repeats: that many slices stacked down the key, like a roll.
            let n = min(BeatGrid.maxRepeats, st.repeats)
            let top = lamp.maxY + 5, bottom = rect.maxY - 5
            let gap: CGFloat = 1.5
            let h = max(1, (bottom - top - gap * CGFloat(n - 1)) / CGFloat(n))
            for d in 0..<n {
                let slice = CGRect(x: rect.minX + 3, y: top + CGFloat(d) * (h + gap), width: rect.width - 6, height: h)
                ctx.fill(Path(roundedRect: slice, cornerRadius: 1.5), with: .color(BeatLook.red.opacity(0.75)))
            }
        }
    }

    private func index(_ x: CGFloat) -> Int? {
        guard let k = view.step(at: x) else { return nil }
        return steps.indices.contains(k) ? k : nil
    }

    private func isOn(_ i: Int) -> Bool { i < patternSteps && steps[i].on }

    private func changed(_ g: DragGesture.Value) {
        if mode == nil {
            guard let k = index(g.startLocation.x) else { return }
            startIndex = k
            mode = .undecided
        }
        let dx = g.translation.width, dy = g.translation.height
        if case .undecided? = mode {
            guard abs(dx) > 5 || abs(dy) > 5 else { return }
            let on = isOn(startIndex)
            if abs(dy) > abs(dx) && (on || dy > 0) {
                // Pull down: note repeats. An unlit key lights first.
                if !on {
                    onAudition()
                    onPaint([startIndex], true)
                }
                let start = on ? steps[startIndex].repeats : 1
                lastRepeats = start
                mode = .repeats(start: start, step: startIndex)
            } else {
                let lit = !on
                mode = .paint(lit)
                if lit { onAudition() }
                touched.insert(startIndex)
                onPaint([startIndex], lit)
            }
        }
        switch mode {
        case .paint(let on)?:
            guard let k = index(g.location.x) else { return }
            let lo = min(k, touched.min() ?? k), hi = max(k, touched.max() ?? k)
            let new = (lo...hi).filter { !touched.contains($0) }
            guard !new.isEmpty else { return }
            touched.formUnion(new)
            onPaint(new, on)
        case .repeats(let start, let step)?:
            let n = BeatGrid.repeats(startingAt: start, pull: dy)
            if n != lastRepeats { lastRepeats = n; onRepeats(step, n) }
        default:
            break
        }
    }

    private func ended(_ g: DragGesture.Value) {
        defer { mode = nil; touched = [] }
        switch mode {
        case .undecided?:
            // A tap: the key flips.
            let on = !isOn(startIndex)
            if on { onAudition() }
            onPaint([startIndex], on)
            onEnd(on ? "Add step" : "Clear step")
        case .paint(let on)?:
            onEnd(on ? (touched.count > 1 ? "Paint steps" : "Add step") : (touched.count > 1 ? "Erase steps" : "Clear step"))
        case .repeats?:
            onEnd("Note repeat")
        case nil:
            break
        }
    }
}
