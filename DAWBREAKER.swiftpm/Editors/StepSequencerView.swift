// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The drum step sequencer (2026-11-06)
//
// The Step Sequencer window (UI/FloatingSequencerWindow.swift; E on a sequencer stack's main, any of
// its lanes or any of their clips, Model/Session+Sequencer.swift), FL Studio style, with the look of
// the reference screenshots: dark lanes of tall grey step keys whose lamp lights red, beat groups shaded light / dark, a bar ruler with a red line where the song is.
//
//   toolbar      KIT ◀ ▶ (genre tabs › genres › kits) · PATTERN ◀ ▶ (styles › patterns) ·
//                BARS 1 / 2 / 4 · the pattern's bar (◀ BAR n ▶, to the playhead) · SWING key + knob ·
//                HUMANIZE key + knob · QUANTIZE · VEL (new steps) · CLEAR
//   ruler        1  1.2  1.3  1.4  2 …; the red line runs to where the song is in the pattern.
//                Keys keep one size (SequencerViewport.keyWidth) however the window is resized: a
//                wider window shows more bars, and two fingers sideways (or a trackpad / mouse
//                scroll) move through all 4. Bars past the pattern's length show empty (dimmed);
//                lighting a step there makes the pattern long enough to hold it.
//   a lane       ▶ / ▼ (its drop-down lane) · name (tap: select + hear) · its sound · MIDI (export
//                the lane as a MIDI clip on its own track in the Drum Buss) · VOL and PAN knobs ·
//                green lamp (lane on / off) · the steps · dice (a new part) · ✕ (clear)
//   steps        tap: on / off · drag along the lane: paint · pull DOWN on a lit step: note repeats
//                (dots in its lamp), push up: fewer. A key looks the same lit or not; only its lamp lights.
//   drop-down    VELOCITY · PITCH · OFFSET · CHANCE tabs: drag a bar up or down (or across bars).
//                PITCH is a little note grid with KEY, scale, SNAP and FIT; + / − move it an octave.
//   lane menu    right-click (or hold) a lane: Fill Every Step / Every 2 Steps / Every 4 Steps,
//                Randomize, Humanize, Quantize, Clear, Export MIDI, the drop-down, Audio FX, Remove.
//
// Every edit is one undo step (a drag too). Nothing is drawn over anything else: the ruler, each
// lane and each drop-down are their own rows; one Canvas draws a lane's keys; only the ruler
// follows the song position.

/// The sequencer's own colours (the reference screenshots): near-black lanes, grey keys, red lamps.
enum SeqLook {
    static let red = Color(red: 0.90, green: 0.33, blue: 0.24)
    static let redDeep = Color(red: 0.55, green: 0.16, blue: 0.11)
    static let lampOff = Color(white: 0.17)
    static let well = Color(white: 0.085)
    static let plate = Color(white: 0.12)
    static let lightKey = (top: Color(white: 0.66), bottom: Color(white: 0.50))
    static let darkKey = (top: Color(white: 0.44), bottom: Color(white: 0.33))
    static let green = Color(red: 0.62, green: 0.95, blue: 0.30)
    static let text = Color(white: 0.92)
    static let dim = Color(white: 0.55)
}

struct SequencerStackView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let mainID: UUID
    /// The floating window's gesture shield (its own two-finger scroll isn't blocked by it).
    var shieldID: UUID? = nil
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    /// Lanes with their drop-down open, and the value each shows.
    @State private var open: [UUID: DrumLaneParam] = [:]
    /// The PITCH grid's lowest semitone, per lane.
    @State private var pitchFloor: [UUID: Int] = [:]
    /// How far the grid is scrolled sideways (points; SequencerViewport keeps it in range).
    @State private var scrollX: CGFloat = 0
    /// Two fingers are on the grid (or a trackpad scroll runs): key and bar drags stand aside.
    @State private var twoFingers = false

    static let headerWidth: CGFloat = 248
    static let sideWidth: CGFloat = 44
    static let laneHeight: CGFloat = 64
    static let dropHeight: CGFloat = 150
    static let pitchRows = 25
    static let pitchRowHeight: CGFloat = 9
    private let rulerHeight: CGFloat = 30

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        let _ = session.structureVersion
        let p = session.project
        if let main = p.track(mainID), let s = main.sequencer {
            let rows = p.sequencerRows(mainID)
            VStack(spacing: 0) {
                toolbar(main: main, settings: s, rows: rows)
                GeometryReader { geo in
                    let available = max(60, geo.size.width - Self.headerWidth - Self.sideWidth)
                    let view = SequencerViewport(available: available, scroll: scrollX)
                    VStack(spacing: 0) {
                        ruler(settings: s, rows: rows, view: view)
                        ScrollView(.vertical) {
                            VStack(spacing: 0) {
                                ForEach(rows) { row in
                                    lane(row, settings: s, view: view)
                                }
                                dropRow(empty: rows.isEmpty)
                            }
                        }
                        .stillWhileKnobsTurn()      // the lanes' VOL / PAN knobs turn; the list doesn't scroll
                    }
                    // Two fingers sideways (or a trackpad / mouse scroll) move the grid through the
                    // bars; the keys never change size. Up / down stays with the lane list.
                    .overlay(RollGestures(onPinch: { _, _, _ in }, onPan: { dx, _ in
                        guard dx != 0 else { return }
                        scrollX = SequencerViewport(available: available, scroll: scrollX).scrolled(by: dx).scroll
                    }, onTwoFingers: { on in twoFingers = on }, shieldID: shieldID))
                }
                .background(SeqLook.well)
            }
            .background(Hardware.surround)
            // Library drops anywhere on the sequencer: sounds and folders add lanes; plug-ins go
            // to the stack's main (Audio FX on the sum).
            .onDrop(of: DragPayload.types, isTargeted: nil) { providers, _ in
                DragPayload.load(from: providers) { payload in
                    if payload.kind == .plugin { session.drop(payload, onTrack: mainID, atBeat: 0) } else { session.addSequencerRows(payload, to: mainID) }
                }
            }
        } else {
            Text("This stack has no step sequencer.").font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Hardware.surround)
        }
    }

    // MARK: Toolbar

    private func toolbar(main: Track, settings s: SequencerSettings, rows: [Track]) -> some View {
        ViewThatFits(in: .horizontal) {
            toolbarRow(main: main, settings: s, rows: rows)
            ScrollView(.horizontal, showsIndicators: false) { toolbarRow(main: main, settings: s, rows: rows) }.stillWhileKnobsTurn()
        }
        .frame(height: 52)
        .background(Hardware.surround)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1) }
    }

    private func toolbarRow(main: Track, settings s: SequencerSettings, rows: [Track]) -> some View {
        let bar = Int((s.patternStartBeat / session.beatsPerBar).rounded(.down)) + 1
        let kit = DrumKitLibrary.kit(s.kitID)
        let mode = DrumKitLibrary.mode(forKit: s.kitID)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(main.name).font(.system(size: 13, weight: .bold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Text("\(rows.count) LANE\(rows.count == 1 ? "" : "S")").font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Hardware.textSecondary).lineLimit(1)
            }
            .frame(width: 70, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { session.select(mainID) }
            // KIT (the kit loaded decides the mode: what the ◀ ▶ keys and the PATTERN list offer)
            stepper(name: "kit") {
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
                } label: { dropChip("KIT · \(mode.title)", kit?.name ?? "CHOOSE A KIT", width: 150) }
                .accessibilityLabel("Kit, \(mode.title.lowercased()), \(kit?.name ?? "none")")
            }
            // PATTERN (Vintage: the 13 live-drummer styles only; Modern: every other style; Texture: all)
            stepper(name: "pattern") {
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
                } label: { dropChip("PATTERN", s.patternName ?? "CHOOSE A PATTERN", width: 190) }
                .accessibilityLabel("Pattern, \(s.patternName ?? "none")")
            }
            // BARS
            HStack(spacing: 2) {
                Text("BARS").font(.system(size: 8, weight: .bold)).foregroundStyle(Hardware.textSecondary).padding(.horizontal, 4)
                ForEach(SequencerSettings.barChoices, id: \.self) { b in
                    modeKey("\(b)", on: s.bars == b) { session.setSequencerBars(mainID: mainID, b) }
                        .accessibilityLabel("\(b) bar\(b == 1 ? "" : "s")")
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 7).fill(Hardware.shade(0.35)))
            // Where the pattern sits in the song.
            HStack(spacing: 2) {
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
            // SWING · HUMANIZE · QUANTIZE
            HStack(spacing: 8) {
            HStack(spacing: 6) {
                textKey("SWING", lit: s.swingOn, name: "Swing on or off") { session.toggleSequencerSwing(mainID: mainID) }
                ColorKnob(value: Binding(get: { s.swing / 0.5 }, set: { v in session.setSequencerAmountLive(mainID: mainID) { $0.swing = v * 0.5 } }),
                          color: SeqLook.red, size: 28, bipolar: false,
                          onBegin: { session.beginGesture() }, onEnd: { session.endSequencerAmount("Swing amount") },
                          defaultValue: 0.5, name: "Swing amount", format: { "\(Int(($0 * 100).rounded()))%" })
            }
            HStack(spacing: 6) {
                textKey("HUMANIZE", lit: false, name: "Humanize every lane") { session.humanizeSequencer(mainID: mainID) }
                ColorKnob(value: Binding(get: { s.humanize }, set: { v in session.setSequencerAmountLive(mainID: mainID) { $0.humanize = v } }),
                          color: SeqLook.red, size: 28, bipolar: false,
                          onBegin: { session.beginGesture() }, onEnd: { session.endSequencerAmount("Humanize amount") },
                          defaultValue: 0.35, name: "Humanize amount", format: { "\(Int(($0 * 100).rounded()))%" })
            }
            textKey("QUANTIZE", lit: false, name: "Quantize every lane to 1/16") { session.quantizeSequencer(mainID: mainID) }
            }
            Menu {
                ForEach([127, 110, 100, 80, 64, 40], id: \.self) { v in
                    Button { session.noteVelocity = v } label: {
                        if session.noteVelocity == v { MenuCheckedLabel("New steps: \(MIDIValueDisplay.current.text(v))") } else { Text("New steps: \(MIDIValueDisplay.current.text(v))") }
                    }
                }
            } label: { dropChip("VEL", MIDIValueDisplay.current.text(session.noteVelocity), width: 52) }
            .accessibilityLabel("Velocity of new steps")
            Spacer(minLength: 4)
            textKey("CLEAR", lit: false, name: "Clear every lane's steps") { session.clearSequencerPattern(mainID: mainID) }
        }
        .padding(.horizontal, 10)
        .frame(height: 52)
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
                .frame(width: 26, height: 30)
                .background(RoundedRectangle(cornerRadius: 5).fill(on ? SeqLook.red : Hardware.wash(0.06)))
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
                .background(RoundedRectangle(cornerRadius: 6).fill(lit ? SeqLook.red : Hardware.control))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(lit ? "On" : "Off")
    }

    // MARK: Ruler

    /// Bar.beat numbers over the keys and a red line to where the song is in the pattern. Only
    /// this strip follows the song position.
    private func ruler(settings s: SequencerSettings, rows: [Track], view: SequencerViewport) -> some View {
        let reference = rows.lazy.compactMap { SequencerSteps.patternRegion(in: $0.regions, at: s.patternStartBeat) }.first
        let all = view.width >= SequencerViewport.contentWidth - 0.5
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text("PATTERN \(s.bars) BAR\(s.bars == 1 ? "" : "S") · \(all ? "ALL 4 BARS SHOWN" : view.barsText + " SHOWN")")
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(SeqLook.dim).lineLimit(1)
                if !all {
                    Text("2 FINGERS SIDEWAYS FOR MORE BARS").font(.system(size: 8, weight: .medium)).foregroundStyle(SeqLook.dim.opacity(0.7)).lineLimit(1)
                }
            }
            .padding(.leading, 12)
            .frame(width: Self.headerWidth, alignment: .leading)
            TransportReader(clock.position) { t in
                let at = reference.flatMap { SequencerSteps.position(songBeat: t.positionBeats, settings: s, region: $0) }
                Canvas { ctx, size in
                    for i in view.visibleSteps where i % 4 == 0 {
                        let x = view.x(ofStep: i) + 3
                        let barN = i / 16 + 1, beat = (i % 16) / 4 + 1
                        let label = beat == 1 ? "\(barN)" : "\(barN).\(beat)"
                        // Past the pattern's end the numbers are dimmed (those bars show empty).
                        let past = i >= s.steps
                        ctx.draw(Text(label).font(.system(size: beat == 1 ? 13 : 11, weight: beat == 1 ? .bold : .medium))
                                    .foregroundColor(past ? SeqLook.dim.opacity(0.5) : (beat == 1 ? SeqLook.text : SeqLook.dim)),
                                 at: CGPoint(x: x, y: 11), anchor: .leading)
                    }
                    let track = CGRect(x: 0, y: size.height - 4, width: size.width, height: 3)
                    ctx.fill(Path(track), with: .color(SeqLook.plate))
                    if let at {
                        let w = min(size.width, CGFloat(at) * SequencerViewport.keyWidth - view.scroll)
                        if w > 0 { ctx.fill(Path(CGRect(x: 0, y: size.height - 4, width: w, height: 3)), with: .color(SeqLook.red)) }
                    }
                }
                .clipped()
            }
            .frame(width: view.width, height: rulerHeight)
            Spacer(minLength: 0)
        }
        .frame(height: rulerHeight)
        .background(SeqLook.well)
        .accessibilityHidden(true)
    }

    // MARK: A lane

    @ViewBuilder
    private func lane(_ row: Track, settings s: SequencerSettings, view: SequencerViewport) -> some View {
        let laneSteps = session.drumLane(row, settings: s)
        let selected = session.selectedChannelID == row.id
        let param = open[row.id]
        HStack(spacing: 0) {
            laneHeader(row, lane: laneSteps, selected: selected, open: param != nil)
                .frame(width: Self.headerWidth, height: Self.laneHeight)
            SequencerLaneKeys(steps: SequencerSteps.shown(laneSteps, patternSteps: s.steps, first: 0, count: DrumLane.maxSteps),
                              view: view, patternSteps: s.steps, height: Self.laneHeight, twoFingers: twoFingers,
                              onPaint: { steps, on in
                                  session.setSequencerSteps(mainID: mainID, rowID: row.id, steps: steps, on: on, velocity: session.noteVelocity, live: true)
                              },
                              onRepeats: { step, n in session.setSequencerRepeats(mainID: mainID, rowID: row.id, step: step, repeats: n, live: true) },
                              onAudition: { session.auditionSequencerRow(row.id) },
                              onEnd: { label in session.commitSequencerGesture(label) },
                              onTakeBack: { session.cancelLiveEdit() })
                .frame(width: view.width, height: Self.laneHeight)
                .clipped()
                .accessibilityElement()
                .accessibilityLabel("\(row.name) steps")
                .accessibilityValue(laneSteps.steps.prefix(s.steps).enumerated().filter { $0.element.on }.map { "\($0.offset + 1)" }.joined(separator: ", "))
            laneSide(row)
                .frame(width: Self.sideWidth, height: Self.laneHeight)
            Spacer(minLength: 0)
        }
        .frame(height: Self.laneHeight)
        .background(selected ? SeqLook.red.opacity(0.06) : Color.clear)
        .dawContextMenu { laneMenu(row) }
        // The lane's drop-down drops from under the lane and slides back up into it (UI/Motion.swift).
        DropDown(open: param != nil, alignment: .leading) {
            if let param {
                dropDown(row, lane: laneSteps, param: param, settings: s, view: view)
            }
        }
    }

    private func laneHeader(_ row: Track, lane: DrumLane, selected: Bool, open isOpen: Bool) -> some View {
        HStack(spacing: 6) {
            Button {
                Motion.run(.folder) { if isOpen { open[row.id] = nil } else { open[row.id] = .velocity } }
            } label: {
                Image(systemName: isOpen ? "arrowtriangle.down.fill" : "arrowtriangle.right.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(isOpen ? SeqLook.red : SeqLook.text)
                    .frame(width: 26, height: Self.laneHeight - 12)
                    .background(RoundedRectangle(cornerRadius: 5).fill(SeqLook.plate))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isOpen ? "Close \(row.name)'s drop-down lane" : "Open \(row.name)'s drop-down lane")
            Button {
                session.select(row.id)
                session.auditionSequencerRow(row.id)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name).font(.system(size: 13, weight: .bold)).foregroundStyle(selected ? SeqLook.red : SeqLook.text).lineLimit(1)
                    Text(lane.sound ?? "TAP TO HEAR").font(.system(size: 8, weight: .medium)).foregroundStyle(SeqLook.dim).lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(row.name), select and hear")
            Button { session.exportSequencerLane(mainID: mainID, rowID: row.id) } label: {
                VStack(spacing: 1) {
                    Image(systemName: "arrow.up.right.square").font(.system(size: 11, weight: .semibold))
                    Text("MIDI").font(.system(size: 7, weight: .heavy))
                }
                .foregroundStyle(SeqLook.text)
                .frame(width: 30, height: 34)
                .background(RoundedRectangle(cornerRadius: 5).fill(SeqLook.plate))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Export \(row.name) as a MIDI clip to the Drum Buss")
            SequencerLaneControls(live: session.live(row.id), rowID: row.id)
        }
        .padding(.horizontal, 6)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 7).fill(SeqLook.plate)
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(selected ? SeqLook.red : Color.clear, lineWidth: 1.5))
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
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(SeqLook.text)
                .frame(width: 34, height: 26)
                .background(RoundedRectangle(cornerRadius: 5).fill(SeqLook.plate))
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
        Button { session.exportSequencerLane(mainID: mainID, rowID: row.id) } label: { Label("Export MIDI to \(Session.drumBussName)", systemImage: "arrow.up.right.square") }
        Button { Motion.run(.folder) { open[row.id] = open[row.id] == nil ? .velocity : nil } } label: {
            Label(open[row.id] == nil ? "Show Drop-Down Lane" : "Hide Drop-Down Lane", systemImage: "chart.bar.fill")
        }
        Button { session.openRack(row.id) } label: { Label("Audio FX…", systemImage: "slider.horizontal.3") }
        Divider()
        Button(role: .destructive) { session.removeSequencerRow(row.id) } label: { Label("Remove Lane", systemImage: "trash") }
        }
    }

    // MARK: Drop-down lane

    @ViewBuilder
    private func dropDown(_ row: Track, lane: DrumLane, param: DrumLaneParam, settings s: SequencerSettings, view: SequencerViewport) -> some View {
        let isPitch = param == .pitch
        let height = isPitch ? CGFloat(Self.pitchRows) * Self.pitchRowHeight + 8 : Self.dropHeight
        let floor = pitchFloor[row.id] ?? -12
        HStack(spacing: 0) {
            dropPanel(row, param: param, settings: s, floor: floor, height: height)
                .frame(width: Self.headerWidth, height: height)
            SequencerValueLane(steps: SequencerSteps.shown(lane, patternSteps: s.steps, first: 0, count: DrumLane.maxSteps), view: view, height: height, param: param,
                               pitchFloor: floor, pitchRows: Self.pitchRows, keyRoot: s.keyRoot, degrees: Session.scaleDegrees(s.scaleID),
                               onSet: { steps, level in
                                   session.setSequencerValue(mainID: mainID, rowID: row.id, steps: steps, param: param, level: level, live: true)
                               },
                               onEnd: { session.commitSequencerGesture("Step \(param.rawValue)") },
                               twoFingers: twoFingers, onTakeBack: { session.cancelLiveEdit() })
                .frame(width: view.width, height: height)
                .clipped()
                .accessibilityElement()
                .accessibilityLabel("\(row.name) \(param.rawValue)")
            scale(param: param, floor: floor, height: height)
                .frame(width: Self.sideWidth, height: height)
            Spacer(minLength: 0)
        }
        .frame(height: height)
        .background(SeqLook.well)
    }

    private func dropPanel(_ row: Track, param: DrumLaneParam, settings s: SequencerSettings, floor: Int, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 3) {
                ForEach(DrumLaneParam.allCases) { p in
                    Button { open[row.id] = p } label: {
                        Text(p.title).font(.system(size: 9, weight: .bold)).kerning(0.3)
                            .foregroundStyle(p == param ? .white : SeqLook.text)
                            .frame(maxWidth: .infinity).frame(height: 26)
                            .background(RoundedRectangle(cornerRadius: 5).fill(p == param ? SeqLook.red : SeqLook.plate))
                            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(p == param ? [.isButton, .isSelected] : .isButton)
                }
            }
            if param == .pitch {
                HStack(spacing: 4) {
                    Menu {
                        ForEach(0..<12, id: \.self) { k in
                            Button { session.setSequencerKey(mainID: mainID, root: k) } label: {
                                if k == s.keyRoot { MenuCheckedLabel(SequencerSteps.keyNames[k]) } else { Text(SequencerSteps.keyNames[k]) }
                            }
                        }
                    } label: { smallChip("KEY \(SequencerSteps.keyNames[s.keyRoot])", lit: false, width: 50) }
                    Menu {
                        ForEach(MusicScale.all) { sc in
                            Button { session.setSequencerKey(mainID: mainID, scaleID: sc.id) } label: {
                                if sc.id == s.scaleID { MenuCheckedLabel(sc.name) } else { Text(sc.name) }
                            }
                        }
                    } label: { smallChip(MusicScale.all.first { $0.id == s.scaleID }?.name ?? "Chromatic", lit: false, width: 72) }
                    Button { session.setSequencerKey(mainID: mainID, snap: !s.snap) } label: { smallChip("SNAP", lit: s.snap, width: 40) }
                        .buttonStyle(.plain).accessibilityValue(s.snap ? "On" : "Off")
                    Button { session.fitSequencerLane(mainID: mainID, rowID: row.id) } label: { smallChip("FIT", lit: false, width: 34) }
                        .buttonStyle(.plain).accessibilityLabel("Fit the lane's pitches to the key")
                }
                HStack(spacing: 6) {
                    roundKey("plus", name: "Pitch grid up an octave", enabled: floor < DrumStep.pitchRange.upperBound - Self.pitchRows + 1) {
                        pitchFloor[row.id] = min(DrumStep.pitchRange.upperBound - Self.pitchRows + 1, floor + 12)
                    }
                    roundKey("minus", name: "Pitch grid down an octave", enabled: floor > DrumStep.pitchRange.lowerBound) {
                        pitchFloor[row.id] = max(DrumStep.pitchRange.lowerBound, floor - 12)
                    }
                    Text("DRAG A NOTE UP OR DOWN").font(.system(size: 8, weight: .semibold)).foregroundStyle(SeqLook.dim)
                    Spacer(minLength: 0)
                    diceKey(row, param: param)
                }
            } else {
                HStack {
                    Text("DRAG A BAR UP OR DOWN").font(.system(size: 9, weight: .semibold)).foregroundStyle(SeqLook.dim)
                    Spacer(minLength: 0)
                    diceKey(row, param: param)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.black.opacity(0.55)).padding(.vertical, 3).padding(.horizontal, 4))
    }

    private func smallChip(_ title: String, lit: Bool, width: CGFloat) -> some View {
        Text(title).font(.system(size: 9, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(lit ? .white : SeqLook.text)
            .frame(width: width, height: 26)
            .background(RoundedRectangle(cornerRadius: 5).fill(lit ? SeqLook.red : SeqLook.plate))
            .contentShape(Rectangle())
    }

    private func roundKey(_ icon: String, name: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold))
                .foregroundStyle(enabled ? SeqLook.text : SeqLook.dim.opacity(0.5))
                .frame(width: 26, height: 26)
                .background(Circle().strokeBorder(enabled ? SeqLook.text.opacity(0.7) : SeqLook.dim.opacity(0.4), lineWidth: 1.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(name)
    }

    private func diceKey(_ row: Track, param: DrumLaneParam) -> some View {
        Button { session.randomizeSequencerValues(mainID: mainID, rowID: row.id, param: param) } label: {
            Image(systemName: "die.face.5").font(.system(size: 13, weight: .semibold)).foregroundStyle(SeqLook.text)
                .frame(width: 32, height: 28)
                .background(RoundedRectangle(cornerRadius: 5).fill(SeqLook.plate))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Random \(param.rawValue) for \(row.name)")
    }

    /// The drop-down's scale at its right: 127 / 64 / 0, ±, 100 % … or the PITCH grid's notes.
    private func scale(param: DrumLaneParam, floor: Int, height: CGFloat) -> some View {
        Canvas { ctx, size in
            let g = ctx
            func label(_ text: String, _ y: CGFloat, highlight: Bool = false) {
                g.draw(Text(text).font(.system(size: 8, weight: highlight ? .bold : .medium, design: .monospaced))
                            .foregroundColor(highlight ? SeqLook.red : SeqLook.dim),
                         at: CGPoint(x: 4, y: y), anchor: .leading)
            }
            let top: CGFloat = 8, bottom = size.height - 8
            switch param {
            case .velocity:
                label("127", top); label("64", (top + bottom) / 2); label("0", bottom)
            case .offset:
                label("LATE", top); label("0", (top + bottom) / 2); label("EARLY", bottom)
            case .chance:
                label("100%", top); label("50%", (top + bottom) / 2); label("0%", bottom)
            case .pitch:
                let rowH = Self.pitchRowHeight
                for k in 0..<Self.pitchRows {
                    let semis = floor + k
                    let y = size.height - 4 - (CGFloat(k) + 0.5) * rowH
                    let note = SequencerSteps.defaultPitch + semis
                    if note % 12 == 0 || semis == 0 {
                        label(SequencerSteps.noteName(note) + (semis == 0 ? "" : " \(semis > 0 ? "+" : "")\(semis)"), y, highlight: semis == 0)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// The last row: where more sounds go.
    private func dropRow(empty: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.square.dashed").font(.system(size: 16, weight: .medium))
            Text(empty ? "PICK A KIT ABOVE, OR DROP SOUNDS FROM THE LIBRARY HERE TO ADD LANES" : "DROP MORE SOUNDS OR A FOLDER HERE TO ADD LANES")
                .font(.system(size: 11, weight: .semibold)).kerning(1)
        }
        .foregroundStyle(SeqLook.dim)
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 8).strokeBorder(SeqLook.dim.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        .padding(.horizontal, 10).padding(.vertical, 10)
    }
}

// MARK: - A lane's VOL / PAN knobs and lamp

/// Watches only the lane's channel box, so turning a knob redraws just this.
struct SequencerLaneControls: View {
    @ObservedObject var live: ChannelLive
    let rowID: UUID
    @EnvironmentObject var session: Session

    /// The VOL knob's position for a level: 0.71 = 0 dB, the top = +6 dB, the bottom = silent.
    static func knob(fromDecibels db: Double) -> Double { db <= -119 ? 0 : min(1, sqrt(pow(10, db / 20) / 2)) }
    static func decibels(fromKnob v: Double) -> Double { v <= 0.001 ? -120 : max(-120, 20 * log10(2 * v * v)) }

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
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
                Circle().fill(live.mute ? SeqLook.lampOff : SeqLook.green)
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

/// The keys of a lane, in one Canvas, with one drag for every edit. Tap: on / off. Drag along
/// the lane: paint (the first key decides on or off). Pull down on a lit key: note repeats,
/// push up: fewer.
struct SequencerLaneKeys: View {
    let steps: [DrumStep]
    /// The sideways view: which steps are on screen, at the one key size.
    let view: SequencerViewport
    /// The pattern's length in steps: keys past it draw dimmed (they show empty).
    var patternSteps: Int = DrumLane.maxSteps
    let height: CGFloat
    /// Two fingers on the grid: a drag in progress is taken back and nothing new starts.
    var twoFingers = false
    let onPaint: ([Int], Bool) -> Void
    let onRepeats: (Int, Int) -> Void
    let onAudition: () -> Void
    let onEnd: (String) -> Void
    /// Put back what a drag changed (it turned into a two-finger scroll).
    var onTakeBack: () -> Void = {}

    private var cell: CGFloat { SequencerViewport.keyWidth }

    private enum Mode { case undecided, paint(Bool), repeats(start: Int, step: Int) }
    @State private var mode: Mode? = nil
    @State private var startIndex = 0
    @State private var touched: Set<Int> = []
    /// This drag met two fingers: it was taken back and does nothing more until it ends.
    @State private var takenBack = false

    var body: some View {
        Canvas { ctx, size in
            for i in view.visibleSteps where steps.indices.contains(i) {
                let x = view.x(ofStep: i)
                var ctx = ctx
                if i >= patternSteps { ctx.opacity = 0.45 }
                SequencerLaneKeys.drawKey(ctx, rect: CGRect(x: x + 2, y: 5, width: max(2, cell - 4), height: size.height - 10),
                                          step: steps[i], lightGroup: (i / 4) % 2 == 0)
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

    /// A key drag that turned into a two-finger scroll: what it changed goes back, no undo step.
    private func takeBack() {
        if case .paint? = mode { onTakeBack() }
        if case .repeats? = mode { onTakeBack() }
        mode = nil
        touched = []
        takenBack = true
    }

    /// One key: a tall grey key (light or dark by beat), its lamp at the top. Lit, the lamp is red
    /// (dim for a step that only sometimes plays), the key takes a faint red cast; repeats show as
    /// dots in the lamp, a pitch as +n under it. Nothing else changes.
    static func drawKey(_ ctx: GraphicsContext, rect: CGRect, step st: DrumStep, lightGroup: Bool) {
        let shade = lightGroup ? SeqLook.lightKey : SeqLook.darkKey
        let body = Path(roundedRect: rect, cornerRadius: 4)
        ctx.fill(body, with: .linearGradient(Gradient(colors: [shade.top, shade.bottom]),
                                             startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
        if st.on { ctx.fill(body, with: .color(SeqLook.red.opacity(0.16))) }
        ctx.stroke(body, with: .color(Color.black.opacity(0.35)), lineWidth: 1)
        let lampW = min(rect.width - 6, 24), lampH: CGFloat = 7
        let lamp = CGRect(x: rect.midX - lampW / 2, y: rect.minY + 7, width: lampW, height: lampH)
        if st.on {
            ctx.fill(Path(roundedRect: lamp.insetBy(dx: -2, dy: -2), cornerRadius: 4), with: .color(SeqLook.red.opacity(0.25 * st.chance)))
            ctx.fill(Path(roundedRect: lamp, cornerRadius: 3), with: .color(SeqLook.red.opacity(0.45 + 0.55 * st.chance)))
        } else {
            ctx.fill(Path(roundedRect: lamp, cornerRadius: 3), with: .color(SeqLook.lampOff))
        }
        ctx.stroke(Path(roundedRect: lamp, cornerRadius: 3), with: .color(Color.black.opacity(0.5)), lineWidth: 0.75)
        if st.on && st.repeats > 1 {
            let n = st.repeats
            let gap = lampW / CGFloat(n + 1)
            for d in 0..<n {
                let c = CGPoint(x: lamp.minX + gap * CGFloat(d + 1), y: lamp.midY)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 1.3, y: c.y - 1.3, width: 2.6, height: 2.6)), with: .color(Color.black.opacity(0.75)))
            }
        }
        if st.on && st.pitch != 0 && rect.width >= 14 {
            ctx.draw(Text(st.pitch > 0 ? "+\(st.pitch)" : "\(st.pitch)").font(.system(size: 9, weight: .bold)).foregroundColor(Color.black.opacity(0.8)),
                     at: CGPoint(x: rect.midX, y: lamp.maxY + 12))
        }
    }

    private func index(_ x: CGFloat) -> Int? {
        guard let k = view.step(at: x) else { return nil }
        return steps.indices.contains(k) ? k : nil
    }

    private func changed(_ g: DragGesture.Value) {
        if mode == nil {
            guard let k = index(g.startLocation.x) else { return }
            startIndex = k
            mode = .undecided
        }
        let dx = g.translation.width, dy = g.translation.height
        if case .undecided? = mode {
            guard abs(dx) > 5 || abs(dy) > 5 else { return }
            let st = steps[startIndex]
            if st.on && abs(dy) > abs(dx) {
                mode = .repeats(start: st.repeats, step: startIndex)
            } else {
                let on = !st.on
                mode = .paint(on)
                if on { onAudition() }
                touched.insert(startIndex)
                onPaint([startIndex], on)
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
            let n = SequencerSteps.repeats(startingAt: start, pull: dy)
            if !touched.contains(n) || touched.count != 1 { touched = [n]; onRepeats(step, n) }
        default:
            break
        }
    }

    private func ended(_ g: DragGesture.Value) {
        defer { mode = nil; touched = [] }
        switch mode {
        case .undecided?:
            // A tap: the key flips.
            let on = !steps[startIndex].on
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

// MARK: - A drop-down lane's values

/// VELOCITY / OFFSET / CHANCE as bars (one per lit step; repeats split it), PITCH as notes on a
/// little grid. Drag up or down on a bar, or across several, to set them from the finger's height.
struct SequencerValueLane: View {
    let steps: [DrumStep]
    /// The sideways view: which steps are on screen, at the one key size.
    let view: SequencerViewport
    let height: CGFloat
    let param: DrumLaneParam
    let pitchFloor: Int
    let pitchRows: Int
    let keyRoot: Int
    let degrees: [Int]
    let onSet: ([Int], Double) -> Void
    let onEnd: () -> Void
    /// Two fingers on the grid: a drag in progress is taken back and nothing new starts.
    var twoFingers = false
    var onTakeBack: () -> Void = {}

    @State private var last: Int? = nil
    @State private var takenBack = false

    private var cell: CGFloat { SequencerViewport.keyWidth }
    /// The lit steps on screen.
    private var shownLit: [(Int, DrumStep)] { view.visibleSteps.filter { steps.indices.contains($0) && steps[$0].on }.map { ($0, steps[$0]) } }

    private var top: CGFloat { param == .pitch ? 4 : 10 }
    private var bottom: CGFloat { param == .pitch ? height - 4 : height - 10 }

    var body: some View {
        Canvas { ctx, size in
            let span = bottom - top
            // Beat lines and the bar line.
            for k in view.visibleSteps.lowerBound...view.visibleSteps.upperBound where k % 4 == 0 {
                let x = view.x(ofStep: k)
                ctx.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)),
                         with: .color(Color.white.opacity(k % 16 == 0 ? 0.22 : 0.07)))
            }
            if param == .pitch {
                let rowH = span / CGFloat(pitchRows)
                for r in 0..<pitchRows {
                    let semis = pitchFloor + r
                    let pc = ((SequencerSteps.defaultPitch + semis - keyRoot) % 12 + 12) % 12
                    let inKey = degrees.count >= 12 || degrees.contains(pc)
                    let y = bottom - CGFloat(r + 1) * rowH
                    ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: rowH)),
                             with: .color(semis == 0 ? SeqLook.red.opacity(0.10) : (inKey ? Color.white.opacity(0.05) : Color.black.opacity(0.25))))
                }
                for (k, st) in shownLit {
                    let r = st.pitch - pitchFloor
                    guard r >= 0, r < pitchRows else {
                        // Off the grid: an arrow at the edge it's past.
                        let y = r < 0 ? bottom - 4 : top + 4
                        ctx.fill(Path(ellipseIn: CGRect(x: view.x(ofStep: k) + cell / 2 - 2, y: y - 2, width: 4, height: 4)), with: .color(SeqLook.red))
                        continue
                    }
                    let y = bottom - CGFloat(r + 1) * rowH
                    let note = CGRect(x: view.x(ofStep: k) + 2, y: y + 0.5, width: max(2, cell - 4), height: max(2, rowH - 1))
                    ctx.fill(Path(roundedRect: note, cornerRadius: 2), with: .color(SeqLook.red.opacity(0.9)))
                    ctx.stroke(Path(roundedRect: note, cornerRadius: 2), with: .color(Color.white.opacity(0.35)), lineWidth: 0.75)
                }
                return
            }
            // A centre line for OFFSET (on the grid).
            if param == .offset {
                ctx.fill(Path(CGRect(x: 0, y: top + span / 2 - 0.5, width: size.width, height: 1)), with: .color(Color.white.opacity(0.18)))
            }
            for (k, st) in shownLit {
                let level = CGFloat(SequencerSteps.level(st, param))
                let x0 = view.x(ofStep: k)
                let n = max(1, st.repeats)
                let w = max(2, min(8, cell / CGFloat(n) - 2))
                for d in 0..<n {
                    let cx = x0 + 3 + w / 2 + CGFloat(d) * (cell - 6 - w) / CGFloat(max(1, n - 1))
                    let x = n == 1 ? x0 + 3 : cx - w / 2
                    let bar: CGRect
                    if param == .offset {
                        let mid = top + span / 2
                        let yv = bottom - level * span
                        bar = CGRect(x: x, y: min(mid, yv), width: w, height: max(2, abs(yv - mid)))
                    } else {
                        bar = CGRect(x: x, y: bottom - level * span, width: w, height: max(2, level * span))
                    }
                    ctx.fill(Path(roundedRect: bar, cornerRadius: 1.5), with: .color(SeqLook.red))
                }
                if cell >= 26 {
                    ctx.draw(Text(SequencerSteps.valueText(st, param)).font(.system(size: 8, weight: .semibold, design: .monospaced))
                                .foregroundColor(SeqLook.dim),
                             at: CGPoint(x: x0 + cell / 2, y: 4), anchor: .top)
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    guard !takenBack else { return }
                    if twoFingers {
                        if last != nil { onTakeBack() }
                        last = nil; takenBack = true
                        return
                    }
                    guard let k = index(g.location.x) else { return }
                    let level: Double
                    if param == .pitch {
                        let rowH = (bottom - top) / CGFloat(pitchRows)
                        let r = Int(((bottom - g.location.y) / rowH).rounded(.down))
                        let semis = pitchFloor + min(pitchRows - 1, max(0, r))
                        level = Double(semis - DrumStep.pitchRange.lowerBound) / Double(DrumStep.pitchRange.count - 1)
                    } else {
                        level = Double((bottom - g.location.y) / max(1, bottom - top))
                    }
                    let from = last ?? k
                    let span = Array(min(from, k)...max(from, k))
                    last = k
                    onSet(span, min(1, max(0, level)))
                }
                .onEnded { _ in
                    if last != nil && !takenBack && !twoFingers { onEnd() } else if last != nil { onTakeBack() }
                    last = nil
                    takenBack = false
                }
        )
        .onChange(of: twoFingers) { on in
            if on && last != nil { onTakeBack(); last = nil; takenBack = true }
        }
    }

    private func index(_ x: CGFloat) -> Int? {
        guard let k = view.step(at: x) else { return nil }
        return steps.indices.contains(k) ? k : nil
    }
}
