// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Step Sequencer of a sequencer stack (built fresh 2026-11-06)
//
// The Editor pane (E) on a sequencer stack's main or any of its rows (Model/Session+Sequencer.swift).
// One row per sound track, top to bottom in stack order, like Logic's Drum Machine Designer
// in the Step Sequencer:
//
//   header        the stack · STEPS · RATE · SWING · ◀ BAR n ▶ / PLAYHEAD (which bar's pattern
//                 the grid edits) · STEPS / VELOCITY edit mode · VEL for new steps ·
//                 PIANO ROLL (the selected row's notes) · CLEAR (every row)
//   step lights   the step numbers; the one the song is on lights while it plays
//   a row         name (tap: select the row's track and hear it) · its note · M · S · ⋯
//                 (Clear Row, Piano Roll, Audio FX, Remove Row) · the steps:
//                   STEPS mode     tap a step on / off; drag along the row to paint the same way
//                   VELOCITY mode  drag up / down on lit steps to set their velocity
//   the last row  drop sounds or a folder here (or anywhere on the grid) to add rows
//
// Every edit is one undo step (a paint drag too). Nothing here sits over anything else: the
// step lights are their own row and the grid cells are drawn in one Canvas per row.

struct SequencerStackView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let mainID: UUID
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var velocityMode = false

    static let headerWidth: CGFloat = 236
    static let rowHeight: CGFloat = 46
    private let lightsHeight: CGFloat = 26

    var body: some View {
        let _ = session.structureVersion
        let p = session.project
        if let main = p.track(mainID), let s = main.sequencer {
            let rows = p.sequencerRows(mainID)
            VStack(spacing: 0) {
                toolbar(main: main, settings: s, rows: rows)
                GeometryReader { geo in
                    let cellWidth = max(10, (geo.size.width - Self.headerWidth - 12) / CGFloat(max(s.steps, 1)))
                    ScrollView(.vertical) {
                        VStack(spacing: 0) {
                            stepLights(settings: s, rows: rows, cellWidth: cellWidth)
                            ForEach(rows) { row in
                                rowView(row, settings: s, cellWidth: cellWidth)
                            }
                            dropRow(empty: rows.isEmpty)
                        }
                        .padding(.trailing, 12)
                    }
                }
                .background(Hardware.glass)
            }
            .background(Hardware.surround)
            // Library drops anywhere on the sequencer: sounds and folders add rows; plug-ins go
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

    // MARK: Header

    private func toolbar(main: Track, settings s: SequencerSettings, rows: [Track]) -> some View {
        ViewThatFits(in: .horizontal) {
            toolbarRow(main: main, settings: s, rows: rows)
            ScrollView(.horizontal, showsIndicators: false) { toolbarRow(main: main, settings: s, rows: rows) }
        }
        .frame(height: 44)
        .background(Hardware.surround)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1) }
    }

    private func toolbarRow(main: Track, settings s: SequencerSettings, rows: [Track]) -> some View {
        let bar = Int((s.patternStartBeat / session.beatsPerBar).rounded(.down)) + 1
        let rowForRoll = rows.first { $0.id == session.selectedChannelID } ?? rows.first
        return HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "square.grid.4x3.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(main.color.color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(main.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                    Text("STEP SEQUENCER · \(rows.count) SOUND\(rows.count == 1 ? "" : "S")").font(.system(size: 9, weight: .medium))
                        .foregroundStyle(Hardware.textSecondary).lineLimit(1)
                }
            }
            .frame(width: 170, alignment: .leading)
            .onTapGesture { session.select(mainID) }
            Menu {
                ForEach(SequencerSettings.stepChoices, id: \.self) { n in
                    Button { session.setSequencerStepCount(mainID: mainID, n) } label: {
                        if n == s.steps { MenuCheckedLabel("\(n) steps") } else { Text("\(n) steps") }
                    }
                }
            } label: { chip("STEPS", "\(s.steps)", width: 64) }
            .accessibilityLabel("Pattern length, \(s.steps) steps")
            Menu {
                ForEach(SequencerRate.allCases) { r in
                    Button { session.setSequencerRate(mainID: mainID, r) } label: {
                        if r == s.rate { MenuCheckedLabel(r.rawValue) } else { Text(r.rawValue) }
                    }
                }
            } label: { chip("RATE", s.rate.rawValue, width: 64) }
            .accessibilityLabel("Step rate, \(s.rate.rawValue)")
            Menu {
                ForEach(SequencerSettings.swingChoices, id: \.self) { w in
                    let title = "\(Int((w * 100).rounded()))%"
                    Button { session.setSequencerSwing(mainID: mainID, w) } label: {
                        if abs(w - s.swing) < 0.001 { MenuCheckedLabel(title) } else { Text(title) }
                    }
                }
            } label: { chip("SWING", "\(Int((s.swing * 100).rounded()))%", width: 64) }
            .accessibilityLabel("Swing")
            // Which bar's pattern the grid edits.
            HStack(spacing: 2) {
                key(icon: "chevron.left", name: "Pattern one bar earlier", lit: false, enabled: s.patternStartBeat > 0) {
                    session.moveSequencerPattern(mainID: mainID, byBars: -1)
                }
                VStack(spacing: 0) {
                    Text("PATTERN").font(.system(size: 8, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                    Text("BAR \(bar)").font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                }
                .frame(width: 58)
                key(icon: "chevron.right", name: "Pattern one bar later", lit: false) {
                    session.moveSequencerPattern(mainID: mainID, byBars: 1)
                }
                key(icon: "arrow.down.to.line", name: "Pattern at the playhead's bar", lit: false) {
                    session.moveSequencerPatternToPlayhead(mainID: mainID)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.black.opacity(0.35)))
            // Edit mode.
            HStack(spacing: 2) {
                modeKey("STEPS", on: !velocityMode) { velocityMode = false }
                modeKey("VELOCITY", on: velocityMode) { velocityMode = true }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.black.opacity(0.35)))
            Menu {
                ForEach([127, 110, 100, 80, 64, 40], id: \.self) { v in
                    Button { session.noteVelocity = v } label: {
                        if session.noteVelocity == v { MenuCheckedLabel("New steps: \(MIDIValueDisplay.current.text(v))") } else { Text("New steps: \(MIDIValueDisplay.current.text(v))") }
                    }
                }
            } label: { chip("VEL", MIDIValueDisplay.current.text(session.noteVelocity), width: 56) }
            .accessibilityLabel("Velocity of new steps")
            Spacer(minLength: 8)
            if let row = rowForRoll {
                textKey("PIANO ROLL", name: "Open \(row.name) in the piano roll") { session.openSequencerRowInPianoRoll(row.id) }
            }
            textKey("CLEAR", name: "Clear every row's steps") { session.clearSequencerPattern(mainID: mainID) }
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
    }

    private func chip(_ title: String, _ value: String, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: 8, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            Text(value).font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(width: width, height: 34)
        .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.control))
        .contentShape(Rectangle())
    }

    private func key(icon: String, name: String, lit: Bool, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(enabled ? Hardware.textPrimary : Hardware.textDisabled)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 5).fill(lit ? Hardware.accent : Color.white.opacity(0.06)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(name)
    }

    private func modeKey(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(on ? Hardware.accentInk : Hardware.textPrimary)
                .padding(.horizontal, 10).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 5).fill(on ? Hardware.accent : Color.white.opacity(0.06)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func textKey(_ title: String, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                .padding(.horizontal, 12).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.control))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }

    // MARK: Step lights

    /// The step numbers; while the song is inside the pattern, the step it is on lights. Only
    /// this strip follows the song position (the rows don't redraw per frame).
    private func stepLights(settings s: SequencerSettings, rows: [Track], cellWidth: CGFloat) -> some View {
        let reference = rows.lazy.compactMap { SequencerSteps.patternRegion(in: $0.regions, at: s.patternStartBeat) }.first
        return HStack(spacing: 0) {
            Text("STEP").font(.system(size: 9, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                .padding(.leading, 14)
                .frame(width: Self.headerWidth, alignment: .leading)
            TransportReader(clock.position) { t in
                let current = reference.flatMap { SequencerSteps.currentStep(songBeat: t.positionBeats, settings: s, region: $0) }
                Canvas { ctx, size in
                    let h = size.height
                    for i in 0..<s.steps {
                        let rect = CGRect(x: CGFloat(i) * cellWidth + 1, y: 4, width: max(1, cellWidth - 2), height: h - 8)
                        let lit = i == current
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 3),
                                 with: .color(lit ? Hardware.accent : (i / s.rate.groupSize) % 2 == 0 ? Hardware.panelLight : Hardware.panel))
                        let showNumber = cellWidth >= 16 || i % s.rate.groupSize == 0
                        if showNumber {
                            ctx.draw(Text("\(i + 1)").font(.system(size: 9, weight: .semibold, design: .monospaced))
                                        .foregroundColor(lit ? Hardware.accentInk : Hardware.textSecondary),
                                     at: CGPoint(x: rect.midX, y: rect.midY))
                        }
                    }
                }
            }
            .frame(width: cellWidth * CGFloat(s.steps), height: lightsHeight)
            Spacer(minLength: 0)
        }
        .frame(height: lightsHeight)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1) }
        .accessibilityHidden(true)
    }

    // MARK: Rows

    private func rowView(_ row: Track, settings s: SequencerSettings, cellWidth: CGFloat) -> some View {
        let region = SequencerSteps.patternRegion(in: row.regions, at: s.patternStartBeat)
        let cells = SequencerSteps.cells(pitch: row.stepRowPitch, settings: s, region: region)
        let selected = session.selectedChannelID == row.id
        return HStack(spacing: 0) {
            rowHeader(row, selected: selected)
                .frame(width: Self.headerWidth, height: Self.rowHeight)
            SequencerRowGrid(cells: cells, color: row.color.color, cellWidth: cellWidth, height: Self.rowHeight,
                             groupSize: s.rate.groupSize, velocityMode: velocityMode, newVelocity: session.noteVelocity,
                             onPaint: { steps, on in
                                 session.setSequencerSteps(mainID: mainID, rowID: row.id, steps: steps, on: on, velocity: session.noteVelocity, live: true)
                             },
                             onVelocity: { step, v in
                                 session.setSequencerVelocity(mainID: mainID, rowID: row.id, step: step, velocity: v, live: true)
                             },
                             onAudition: { session.auditionSequencerRow(row.id) },
                             onEnd: { label in session.commitSequencerGesture(label) })
                .frame(width: cellWidth * CGFloat(s.steps), height: Self.rowHeight)
                .accessibilityElement()
                .accessibilityLabel("\(row.name) steps")
                .accessibilityValue(cells.enumerated().filter { $0.element.isOn }.map { "\($0.offset + 1)" }.joined(separator: ", "))
            Spacer(minLength: 0)
        }
        .frame(height: Self.rowHeight)
        .background(selected ? Hardware.selection : Color.clear)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1) }
    }

    private func rowHeader(_ row: Track, selected: Bool) -> some View {
        HStack(spacing: 6) {
            Rectangle().fill(row.color.color).frame(width: 5)
            Button {
                session.select(row.id)
                session.auditionSequencerRow(row.id)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                    Text(row.rack.loadedCount > 0 ? "\(row.rack.loadedCount) AUDIO FX" : "TAP TO HEAR")
                        .font(.system(size: 9, weight: .medium)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(row.name), select and hear")
            Menu {
                Button("Up a Semitone") { session.setSequencerRowPitch(rowID: row.id, row.stepRowPitch + 1) }
                Button("Down a Semitone") { session.setSequencerRowPitch(rowID: row.id, row.stepRowPitch - 1) }
                Button("Up an Octave") { session.setSequencerRowPitch(rowID: row.id, row.stepRowPitch + 12) }
                Button("Down an Octave") { session.setSequencerRowPitch(rowID: row.id, row.stepRowPitch - 12) }
                Button("Back to \(SequencerSteps.noteName(SequencerSteps.defaultPitch)) (the sound's own pitch)") {
                    session.setSequencerRowPitch(rowID: row.id, SequencerSteps.defaultPitch)
                }
            } label: {
                Text(SequencerSteps.noteName(row.stepRowPitch)).font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Hardware.textPrimary)
                    .frame(width: 36, height: 26)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.control))
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Row note, \(SequencerSteps.noteName(row.stepRowPitch))")
            switchKey("M", on: row.mute, tint: Hardware.capBlue, name: "Mute \(row.name)") { session.setMute(row.id, !row.mute) }
            switchKey("S", on: row.solo, tint: Hardware.capAmber, name: "Solo \(row.name)") { session.setSolo(row.id, !row.solo) }
            Menu {
                Button { session.clearSequencerRow(mainID: mainID, rowID: row.id) } label: { Label("Clear Row", systemImage: "eraser") }
                Button { session.openSequencerRowInPianoRoll(row.id) } label: { Label("Open in Piano Roll", systemImage: "pianokeys") }
                Button { session.openRack(row.id) } label: { Label("Audio FX…", systemImage: "slider.horizontal.3") }
                Divider()
                Button(role: .destructive) { session.removeSequencerRow(row.id) } label: { Label("Remove Row", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 13, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("\(row.name) row options")
        }
        .padding(.trailing, 6)
        .background(Hardware.panel)
    }

    private func switchKey(_ title: String, on: Bool, tint: Color, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .bold))
                .foregroundStyle(on ? Color.black.opacity(0.85) : Hardware.textPrimary)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 4).fill(on ? tint : Hardware.control))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(on ? "On" : "Off")
    }

    /// The last row: where more sounds go.
    private func dropRow(empty: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.square.dashed").font(.system(size: 16, weight: .medium))
            Text(empty ? "DROP SOUNDS FROM THE LIBRARY HERE TO ADD ROWS" : "DROP MORE SOUNDS OR A FOLDER HERE TO ADD ROWS")
                .font(.system(size: 11, weight: .semibold)).kerning(1)
        }
        .foregroundStyle(Hardware.textSecondary)
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Hardware.textSecondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        .padding(.horizontal, 10).padding(.vertical, 10)
    }
}

// MARK: - One row's steps

/// A row's cells, drawn in one Canvas, with one drag for every edit: STEPS mode lights or
/// clears the touched steps (the first decides which, like Logic's paint), VELOCITY mode sets
/// the lit steps' velocity from the finger's height.
struct SequencerRowGrid: View {
    let cells: [SequencerCell]
    let color: Color
    let cellWidth: CGFloat
    let height: CGFloat
    let groupSize: Int
    let velocityMode: Bool
    let newVelocity: Int
    let onPaint: ([Int], Bool) -> Void
    let onVelocity: (Int, Int) -> Void
    let onAudition: () -> Void
    let onEnd: (String) -> Void

    @State private var paint: Bool? = nil
    @State private var touched: Set<Int> = []

    var body: some View {
        Canvas { ctx, size in
            for (i, cell) in cells.enumerated() {
                let rect = CGRect(x: CGFloat(i) * cellWidth + 1, y: 4, width: max(1, cellWidth - 2), height: size.height - 8)
                let shade = (i / max(groupSize, 1)) % 2 == 0 ? Hardware.panelLight : Hardware.panel
                switch cell {
                case .outside:
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(Hardware.rail.opacity(0.6)))
                case .off:
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(shade))
                case .on(let v):
                    let level = CGFloat(min(127, max(1, v))) / 127
                    if velocityMode {
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(shade))
                        let bar = CGRect(x: rect.minX, y: rect.maxY - rect.height * level, width: rect.width, height: rect.height * level)
                        ctx.fill(Path(roundedRect: bar, cornerRadius: 3), with: .color(color))
                        if cellWidth >= 22 {
                            ctx.draw(Text("\(v)").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundColor(Hardware.textPrimary),
                                     at: CGPoint(x: rect.midX, y: rect.minY + 7))
                        }
                    } else {
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(color.opacity(0.35 + 0.65 * level)))
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let i = Int(g.location.x / max(cellWidth, 1))
                    guard cells.indices.contains(i), cells[i] != .outside else { return }
                    if velocityMode {
                        guard cells[i].isOn else { return }
                        let level = 1 - min(max((g.location.y - 4) / max(height - 8, 1), 0), 1)
                        touched.insert(i)
                        onVelocity(i, max(1, min(127, Int((level * 127).rounded()))))
                    } else {
                        if paint == nil {
                            paint = !cells[i].isOn
                            if paint == true { onAudition() }
                        }
                        guard let on = paint, !touched.contains(i) else { return }
                        touched.insert(i)
                        onPaint([i], on)
                    }
                }
                .onEnded { _ in
                    let label = velocityMode ? "Step velocity" : (paint == true ? (touched.count > 1 ? "Paint steps" : "Add step") : (touched.count > 1 ? "Erase steps" : "Clear step"))
                    if !touched.isEmpty { onEnd(label) }
                    paint = nil
                    touched = []
                }
        )
    }
}
