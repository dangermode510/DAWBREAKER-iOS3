// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - DAWBREAKER's piano roll
//
// The Editor pane (E) for a MIDI track. It edits the notes of one region (the selected one,
// else the one under the playhead) straight in the project, through the session's edit
// funnel, so Undo, autosave and the engine all see every change. Scale highlighting and
// Scale Lock read the project's key; ghost notes are the other regions on this track and the
// other MIDI tracks, drawn faint and never editable from here.
//
//   Pointer (primary): drag a note to move it (or the selection; ⌥-drag copies); dragged up or
//   down, the moved notes (a chord too) play again at each new pitch, like Logic. Drag its tail
//   for length, drag empty grid to box-select, tap a note to select, double-tap to delete.
//   ⌘ tool (bubble while ⌘ is held; two-finger touch-and-hold for touch): Pencil draws notes
//   (drag for length), Scissors cuts a note where tapped, Marquee selects a time range —
//   tap it to hear just that section, double-tap to cut the notes at its edges.
//   keyboard column       plays the track (through Scale Lock, recorded when armed)
//   two-finger drag       scroll: up / down through the pitches, sideways through time (the
//                         keyboard scrolls with the grid); each scroll locks to one axis, never diagonal
//   pinch                 zoom time (fingers side by side) / rows (fingers one above the other),
//                         around the fingers; the grid and Line / Cell snap follow the zoom
//   trackpad              two-finger scroll moves the roll on one axis (⌘ swaps the axes);
//                         ⌥-scroll or pinch zooms time around the pointer (⇧: time and rows)

struct PianoRollView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let trackID: UUID
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var scrollBeats = 0.0
    @State private var scrollRows = 36.0          // top row index from the bottom (pitch 0 = row 0)
    /// Two or more fingers are on the keyboard / grid: a scroll or zoom, so one-finger edits stand aside.
    @State private var twoFingers = false
    /// Trackpad pinch: the last scale (each change applies only its own step), where the
    /// pointer is (the zoom's anchor), and who owns the pinch (never zoomed twice).
    @State private var trackpadScale: CGFloat? = nil
    @State private var pointer: CGPoint? = nil
    @State private var pinchOwner = PinchOwner()
    /// The menu's Velocity…: a quick slider for the selected notes.
    @State private var showVelocity = false
    @State private var menuVelocity = 100.0
    /// The notes' velocities when Velocity… opened: with more than one note the slider moves them
    /// all by the same amount from there (Logic's relative edit), so their differences stay.
    @State private var menuOrigin: [UUID: Int] = [:]
    @State private var menuStart = 100
    private var velocity: Int { session.noteVelocity }
    private let keyWidth: CGFloat = 64
    /// The Alternate theme's pan / volume column left of the keys (0 in Classic).
    private var sideWidth: CGFloat { ShellTheme.isAlternate ? AltRollChannel.width : 0 }
    private let rulerHeight: CGFloat = 24

    /// The song position the roll last picked its region at. Kept in step with the playhead only
    /// when the region under it changes, so the roll redraws when it should show another region,
    /// not on every display frame.
    @State private var regionBeat = 0.0

    var body: some View {
        let _ = session.structureVersion
        let track = session.project.track(trackID)
        let region = session.editingRegion(for: trackID, atBeat: regionBeat)
        VStack(spacing: 0) {
            header(track: track, region: region)
            if let region, let track {
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        // Alternate theme: the track's pan and volume beside the keys (its own
                        // column; the keyboard and grid start after it).
                        if ShellTheme.isAlternate {
                            AltRollChannel(trackID: track.id, live: session.live(track.id))
                                .frame(width: AltRollChannel.width, height: geo.size.height)
                        }
                        KeyboardColumn(width: keyWidth, rowHeight: session.editorRowHeight, scrollRows: scrollRows, mask: session.project.key.highlightMask,
                                       root: session.project.key.root, height: geo.size.height - rulerHeight, twoFingers: twoFingers)
                            .padding(.top, rulerHeight)
                        NoteGrid(track: track, region: region, scrollBeats: scrollBeats, scrollRows: scrollRows, velocity: velocity,
                                 snapStep: snapStep, lineStep: lineStep, rulerHeight: rulerHeight,
                                 size: CGSize(width: geo.size.width - keyWidth - sideWidth, height: geo.size.height), twoFingers: twoFingers)
                            // Vertical scroll bar: the whole MIDI range, lowest note to highest.
                            .overlay(alignment: .trailing) {
                                RollScrollBar(scrollRows: $scrollRows, visibleRows: visibleRows(geo))
                                    .padding(.top, rulerHeight)
                            }
                            .background(RollFollower(scrollBeats: $scrollBeats,
                                                     visibleBeats: Double(geo.size.width - keyWidth - sideWidth) / session.editorPointsPerBeat))
                            // Right-click / long-press in the note editor: Quantize, Velocity,
                            // Transpose, Nudge (the selected notes, or all of them if none is).
                            .dawContextMenu { rollMenu(track: track, region: region) }
                            .popover(isPresented: $showVelocity) { velocityPopover(track: track, region: region).paletteScene() }
                            .onContinuousHover(coordinateSpace: .global) { phase in
                                if case .active(let p) = phase { session.pointerWindow = .pianoRoll; session.pointerPoint = p }
                                else { session.pointerLeft(.pianoRoll) }
                            }
                    }
                    // Two fingers anywhere on the keyboard or the grid: scroll (up / down through the
                    // pitches, sideways through time) or pinch zoom, never both at once. The keyboard
                    // and the grid read the same scrollRows / row height, so they move together.
                    // Pinch: zoom around the fingers (like the Tracks area), so the notes under
                    // them stay under them; the grid and Line / Cell snap follow the zoom.
                    .overlay(RollGestures(onPinch: { scale, horizontal, anchor in
                        zoom(scale, horizontal: horizontal, at: anchor, geo)
                    }, onPan: { dx, dy in
                        if abs(dx) > 2, clock.transport.playing { session.rollFollowPause.scrolled() }   // scrolling pauses Follow for a moment
                        scrollBeats = max(0, scrollBeats - Double(dx) / session.editorPointsPerBeat)
                        scrollRows = RollGeometry.clampedScrollRows(scrollRows + Double(dy) / session.editorRowHeight,
                                                                    visibleRows: visibleRows(geo))
                    }, onTouchHold: { p in session.showTouchToolBubble(.pianoRoll, at: p) },
                       onTwoFingers: { on in twoFingers = on }, pinchOwner: pinchOwner,
                       onCommandScroll: { session.commandScrolled() }))
                    // Trackpad / touchpad pinch (no fingers on the screen): spread to zoom in,
                    // pinch to zoom out, around the pointer; ⇧ zooms time and rows together. The same path as
                    // the Tracks area; finger pinches stay with RollGestures.
                    .simultaneousGesture(
                        MagnificationGesture()
                            .onChanged { value in
                                let last = trackpadScale ?? 1
                                trackpadScale = value
                                guard !twoFingers, pinchOwner.claim(.swiftUI) else { return }
                                let anchor = pointer ?? CGPoint(x: keyWidth + sideWidth + (geo.size.width - keyWidth - sideWidth) / 2, y: geo.size.height / 2)
                                let step = Double(value / max(last, 0.0001))
                                zoom(step, horizontal: true, at: anchor, geo)
                                if Trackpad.pinchAxes(shift: session.shiftHeld).vertical { zoom(step, horizontal: false, at: anchor, geo) }
                            }
                            .onEnded { _ in trackpadScale = nil; pinchOwner.release(.swiftUI) })
                    .onContinuousHover { phase in
                        if case .active(let p) = phase { pointer = p } else { pointer = nil }
                    }
                }
                .background(Hardware.glass)
                if session.velocityLaneOpen {
                    VelocityLane(track: track, region: region, scrollBeats: scrollBeats, labelWidth: keyWidth + sideWidth)
                        .frame(height: 176)
                }
            } else {
                VStack(spacing: 10) {
                    Text("PIANO ROLL").font(.system(size: 24, weight: .black, design: .monospaced)).kerning(3).foregroundStyle(Hardware.textPrimary)
                    Text("No MIDI region on this track yet. Tap MIDI REGION in the Tracks Area, or arm record (R) and play.")
                        .font(.system(size: 12)).foregroundStyle(Hardware.textSecondary).multilineTextAlignment(.center).frame(maxWidth: 480)
                    Button { session.addMidiRegion(trackID: trackID, atBeat: clock.transport.positionBeats) } label: {
                        Text("ADD MIDI REGION AT PLAYHEAD").font(Hardware.label(10)).kerning(1).foregroundStyle(Color.black.opacity(0.85))
                            .padding(.horizontal, 14).frame(height: 30).background(RoundedRectangle(cornerRadius: 4).fill(Hardware.accent))
                    }.buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Hardware.surround)
            }
        }
        // Library drops (plug-ins, sounds, sample folders): onto this track at the beat under
        // the finger (left of the grid = the grid's first beat).
        .libraryDrop(trackID: trackID) { p in
            scrollBeats + Double(max(0, p.x - keyWidth - sideWidth)) / session.editorPointsPerBeat
        }
        .onAppear {
            regionBeat = clock.transport.positionBeats
            arrive(session.editingRegion(for: trackID, atBeat: regionBeat))
        }
        .onReceive(clock.position.$value) { t in
            let beat = t.positionBeats
            if session.editingRegion(for: trackID, atBeat: beat)?.id != session.editingRegion(for: trackID, atBeat: regionBeat)?.id {
                regionBeat = beat
            }
        }
        // Another track selected: the roll shows that track's region, scrolled to its notes
        // (time and pitch), and the old track's note selection is let go.
        .onChange(of: trackID) { _ in
            session.selectedNoteIDs = []
            regionBeat = clock.transport.positionBeats
            arrive(session.editingRegion(for: trackID, atBeat: regionBeat))
        }
        .onChange(of: region?.id) { _ in if let region { scrollBeats = max(0, region.startBeats) } }
    }

    /// Zoom time (`horizontal`) or the rows by `scale`, keeping the beat / pitch under `p`
    /// (points in the keyboard + grid area) where it is.
    private func zoom(_ scale: Double, horizontal: Bool, at p: CGPoint, _ geo: GeometryProxy) {
        if horizontal {
            let gx = Double(min(max(p.x - keyWidth - sideWidth, 0), max(0, geo.size.width - keyWidth - sideWidth)))
            let old = session.editorPointsPerBeat
            let new = min(PianoRollView.maxPointsPerBeat, max(PianoRollView.minPointsPerBeat, old * scale))
            session.editorPointsPerBeat = new
            let laneWidth = Double(max(1, geo.size.width - keyWidth - sideWidth))
            // Around the fingers, but the playhead stays on screen through the zoom.
            scrollBeats = PlayheadKeep.scroll(ZoomAnchor.scroll(scroll: scrollBeats, anchor: gx, oldScale: old, newScale: new),
                                              visibleBeats: laneWidth / new, playhead: clock.transport.positionBeats,
                                              beforeScroll: scrollBeats, beforeVisibleBeats: laneWidth / old)
        } else {
            let gy = Double(min(max(p.y - rulerHeight, 0), max(0, geo.size.height - rulerHeight)))
            let old = session.editorRowHeight
            let new = min(40, max(6, old * scale))
            session.editorRowHeight = new
            // Rows count down the screen from scrollRows, so the anchor's row is scrollRows − y/h.
            let rowAtAnchor = scrollRows - gy / old
            scrollRows = RollGeometry.clampedScrollRows(rowAtAnchor + gy / new, visibleRows: visibleRows(geo))
        }
    }

    /// Zoom range: out as far as the Tracks area goes (so Line snap reaches Bar), in to 1/128 beat.
    static let minPointsPerBeat = 2.0, maxPointsPerBeat = 2400.0

    /// Scroll to a region's start and just above its highest note (C5 area when it is empty).
    private func arrive(_ region: Region?) {
        if let region { scrollBeats = max(0, region.startBeats) }
        if let top = region?.notes.map(\.pitch).max() { scrollRows = Double(min(127, top + 6)) } else { scrollRows = 72 }
    }

    /// Quantize / Nudge step: the snap, or the grid line when the snap is off.
    private var commandStep: Double { snapStep < 1.0 / 96 ? lineStep : snapStep }

    @ViewBuilder private func rollMenu(track: Track, region: Region) -> some View {
        let scope = session.selectedNoteIDs.isEmpty ? "All Notes" : "\(session.selectedNoteIDs.count) Selected"
        Text(scope)
        Button { session.quantizeNotes(regionID: region.id, trackID: track.id, step: commandStep) } label: {
            Label("Quantize to \(ZoomGrid.label(commandStep, beatsPerBar: session.beatsPerBar))", systemImage: "square.grid.3x3")
        }
        Button {
            let ids = session.selectedNoteIDs.isEmpty ? Set(region.notes.map(\.id)) : session.selectedNoteIDs
            let vs = region.notes.filter { ids.contains($0.id) }.map(\.velocity)
            menuVelocity = (vs.isEmpty ? Double(session.noteVelocity) : Double(vs.reduce(0, +)) / Double(vs.count)).rounded()
            menuStart = Int(menuVelocity)
            menuOrigin = Dictionary(uniqueKeysWithValues: region.notes.filter { ids.contains($0.id) }.map { ($0.id, $0.velocity) })
            showVelocity = true
        } label: { Label("Velocity…", systemImage: "slider.horizontal.3") }
        Menu {
            Button("Up a Semitone") { session.transposeSelectedNotes(regionID: region.id, trackID: track.id, by: 1) }
            Button("Down a Semitone") { session.transposeSelectedNotes(regionID: region.id, trackID: track.id, by: -1) }
            Button("Up an Octave") { session.transposeSelectedNotes(regionID: region.id, trackID: track.id, by: 12) }
            Button("Down an Octave") { session.transposeSelectedNotes(regionID: region.id, trackID: track.id, by: -12) }
        } label: { Label("Transpose", systemImage: "arrow.up.arrow.down") }
        .disabled(session.selectedNoteIDs.isEmpty)
        Menu {
            Button("Left \(ZoomGrid.label(commandStep, beatsPerBar: session.beatsPerBar))") { session.nudgeNotes(regionID: region.id, trackID: track.id, by: -commandStep) }
            Button("Right \(ZoomGrid.label(commandStep, beatsPerBar: session.beatsPerBar))") { session.nudgeNotes(regionID: region.id, trackID: track.id, by: commandStep) }
        } label: { Label("Nudge", systemImage: "arrow.left.and.right") }
    }

    private func velocityPopover(track: Track, region: Region) -> some View {
        VStack(spacing: 12) {
            Text("VELOCITY").font(Hardware.label(11)).kerning(1.5).foregroundStyle(Hardware.textPrimary)
            Text(MIDIValueDisplay.current.text(menuVelocity.rounded())).font(.system(size: 32, weight: .medium, design: .monospaced)).foregroundStyle(VelocityLane.red)
            Slider(value: $menuVelocity, in: 1...127, step: 1, onEditingChanged: { editing in
                if !editing { applyMenuVelocity(track: track, region: region, commit: true) }
            })
            .tint(VelocityLane.red)
            .onChange(of: menuVelocity) { _ in applyMenuVelocity(track: track, region: region, commit: false) }
            Text((session.selectedNoteIDs.isEmpty ? "All notes in the region" : "\(session.selectedNoteIDs.count) selected notes")
                 + (menuOrigin.count > 1 ? ", moved together" : ""))
                .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
        }
        .padding(18)
        .frame(width: 300)
        .background(Hardware.popover.ignoresSafeArea())
    }

    /// Velocity…'s slider: one note takes the value; several move together by the slider's change
    /// from where they were when the window opened.
    private func applyMenuVelocity(track: Track, region: Region, commit: Bool) {
        if menuOrigin.count > 1 {
            session.offsetVelocities(regionID: region.id, trackID: track.id, from: menuOrigin, by: Int(menuVelocity) - menuStart, commit: commit)
        } else {
            session.setNoteVelocity(regionID: region.id, trackID: track.id, value: Int(menuVelocity), commit: commit)
        }
    }

    /// How many note rows the grid shows.
    private func visibleRows(_ geo: GeometryProxy) -> Double { max(1, Double(geo.size.height - rulerHeight) / session.editorRowHeight) }

    // MARK: Header

    @ViewBuilder private func header(track: Track?, region: Region?) -> some View {
        if ShellTheme.isAlternate { altHeader(track: track, region: region) } else { classicHeader(track: track, region: region) }
    }

    // MARK: Alternate header (UI/ShellTheme.swift)
    //
    // Piano Roll · the track chip · the tools (left, so the row has room) · Velocity · snap ·
    // key · Scale Lock (also turns the scale highlighting on) · Ghost Notes · typing · more.

    /// Every key of the Classic header is here too (Tyrone, 2026-11-04): Follow, zoom − / +, delete
    /// selected notes and the new-note velocity slider are their own keys. Too narrow for the row,
    /// it drops the title, then scrolls sideways.
    private func altHeader(track: Track?, region: Region?) -> some View {
        ViewThatFits(in: .horizontal) {
            altHeaderRow(track: track, region: region, compact: false)
            altHeaderRow(track: track, region: region, compact: true)
            ScrollView(.horizontal, showsIndicators: false) { altHeaderRow(track: track, region: region, compact: true) }
        }
        .frame(height: 46)
        .background(Hardware.surround)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1) }
    }

    private func altHeaderRow(track: Track?, region: Region?, compact: Bool) -> some View {
        let key = session.project.key
        return HStack(spacing: compact ? 6 : 8) {
            if !compact {
                Text("Piano Roll").font(.system(size: 17, weight: .bold)).foregroundStyle(Hardware.textPrimary).lineLimit(1).fixedSize()
                    .accessibilityAddTraits(.isHeader)
            }
            HStack(spacing: 6) {
                Image(systemName: track.map(AltTrackIcon.name) ?? "pianokeys").font(.system(size: 12, weight: .semibold))
                VStack(alignment: .leading, spacing: 0) {
                    Text(track?.name ?? "—").font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(region?.name ?? "no region").font(.system(size: 10)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
                }
            }
            .foregroundStyle(Hardware.textPrimary)
            .padding(.horizontal, 10).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill((track?.color.color ?? Hardware.accent).opacity(0.35)))
            .frame(maxWidth: 150, alignment: .leading)
            AltRule(height: 26)
            altTools
            AltRule(height: 26)
            Menu {
                Toggle("Velocity Lane", isOn: $session.velocityLaneOpen)
                Divider()
                ForEach([127, 110, 100, 80, 64, 40], id: \.self) { v in
                    Button { session.noteVelocity = v } label: {
                        if session.noteVelocity == v { MenuCheckedLabel("New notes: \(MIDIValueDisplay.current.text(v))") } else { Text("New notes: \(MIDIValueDisplay.current.text(v))") }
                    }
                }
            } label: {
                altChip(session.velocityLaneOpen ? "Velocity ✓" : "Velocity", width: 112, lit: session.velocityLaneOpen)
            }
            .accessibilityLabel("Velocity")
            Menu {
                SnapMenuItems(selection: $session.editorSnap, includeMain: true) { $0.readout(beatsPerBar: session.beatsPerBar, lineBeats: lineStep) }
            } label: { altChip(altSnapLabel, width: 92) }
            .accessibilityLabel("Snap")
            AltKeyMenu(face: false)
                .font(.system(size: 13))
            Spacer(minLength: 4)
            altToggle("Scale Lock", icon: key.scaleLock ? "lock.fill" : "lock.open", on: key.scaleLock) { session.setKey(scaleLock: !key.scaleLock) }
                .accessibilityHint("Snaps live notes to the key and highlights the scale")
            altToggle("Ghost", icon: "square.on.square.dashed", on: session.ghostNotesOn) { session.ghostNotesOn.toggle() }
                .accessibilityLabel("Ghost notes")
            altIcon("arrow.right.to.line", on: session.followRoll, name: "Follow playhead") { session.followRoll.toggle() }
            // New-note velocity (the Classic header's VEL slider).
            HStack(spacing: 4) {
                Text("Vel").font(.system(size: 12, weight: .medium)).foregroundStyle(Hardware.textSecondary)
                AltHSlider(value: Double(session.noteVelocity - 1) / 126,
                           onChange: { session.noteVelocity = max(1, min(127, Int(($0 * 126).rounded()) + 1)) },
                           fill: VelocityLane.red, defaultValue: 99.0 / 126, thumb: 14, name: "New note velocity",
                           valueText: { MIDIValueDisplay.current.text(Int(($0 * 126).rounded()) + 1) })
                    .frame(width: compact ? 60 : 80, height: 28)
                Text(MIDIValueDisplay.current.text(session.noteVelocity)).font(.system(size: 11).monospacedDigit()).foregroundStyle(Hardware.textPrimary)
                    .lineLimit(1).frame(width: 34)
            }
            Button { session.editorTypingOn.toggle() } label: {
                AltKeyFace(lit: session.editorTypingOn, width: 42, height: 32) {
                    Image(systemName: "keyboard").font(.system(size: 15, weight: .semibold))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Musical typing")
            .accessibilityValue(session.editorTypingOn ? "On" : "Off")
            altIcon("minus.magnifyingglass", on: false, name: "Zoom out") {
                session.editorPointsPerBeat = max(PianoRollView.minPointsPerBeat, session.editorPointsPerBeat / 1.25)
            }
            altIcon("plus.magnifyingglass", on: false, name: "Zoom in") {
                session.editorPointsPerBeat = min(PianoRollView.maxPointsPerBeat, session.editorPointsPerBeat * 1.25)
            }
            if let region {
                altIcon("trash", on: false, name: "Delete selected notes") {
                    session.selectedRegionID = region.id; session.deleteSelectedNotes(regionID: region.id, trackID: trackID)
                }
            }
        }
        .padding(.horizontal, 10).frame(height: 46)
    }

    private func altIcon(_ icon: String, on: Bool, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            AltKeyFace(lit: on, width: 36, height: 32) { Image(systemName: icon).font(.system(size: 14, weight: .semibold)) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    /// The tools as flat keys (Pointer filled in the accent when on), then Stamp's chord menu.
    private var altTools: some View {
        HStack(spacing: 4) {
            ForEach([EditTool.pointer] + ToolWindow.pianoRoll.cmdTools, id: \.self) { t in
                let on = session.rollTool == t
                let isCmd = session.rollTool == .pointer && session.rollCmdTool == t
                Button { session.setTool(t, window: .pianoRoll) } label: {
                    AltKeyFace(lit: on, width: 40, height: 32) {
                        Image(systemName: t.symbol).font(.system(size: 14, weight: .semibold))
                    }
                    .overlay(alignment: .topTrailing) {
                        if isCmd { Text("⌘").font(.system(size: 8, weight: .bold)).foregroundStyle(Hardware.textSecondary).padding(2) }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.rawValue.capitalized + (isCmd ? ", command tool" : ""))
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
            stampChordMenu
        }
    }

    private var altSnapLabel: String {
        let v = session.editorSnap == .main ? session.arrangeSnap : session.editorSnap
        return v.followsZoom ? ZoomGrid.label(snapStep, beatsPerBar: session.beatsPerBar) : (session.editorSnap == .main ? "Main" : session.editorSnap.label)
    }

    private func altChip(_ text: String, width: CGFloat, lit: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(text).font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 2)
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(lit ? Hardware.accent : Hardware.textPrimary)
        .padding(.horizontal, 10)
        .frame(width: width, height: 32)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Hardware.control))
        .contentShape(Rectangle())
    }

    private func altToggle(_ title: String, icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            AltKeyFace(lit: on, height: 32) {
                HStack(spacing: 6) {
                    Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                    Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1).fixedSize()
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(on ? "On" : "Off")
    }

    private func classicHeader(track: Track?, region: Region?) -> some View {
        let key = session.project.key
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(track?.name ?? "—").font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Text(region?.name ?? "no region").font(.system(size: 10)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            }
            .frame(width: 120, alignment: .leading)
            // Key + scale
            Menu {
                ForEach(0..<12, id: \.self) { r in Button(MusicalKey.noteNames[r]) { session.setKey(root: r) } }
            } label: { chip(key.rootName, width: 40) }
            Menu {
                ForEach(MusicScale.all) { sc in Button(sc.name) { session.setKey(scaleID: sc.id) } }
            } label: { chip(key.scale.name, width: 130) }
            toggle("SCALE LOCK", on: key.scaleLock, tint: Hardware.accent) { session.setKey(scaleLock: !key.scaleLock) }
            toggle("GHOST", on: session.ghostNotesOn, tint: Hardware.capBlue) { session.ghostNotesOn.toggle() }
            toggle("TYPING", on: session.editorTypingOn, tint: Hardware.capGreen) { session.editorTypingOn.toggle() }
            toggle("VELOCITY", on: session.velocityLaneOpen, tint: VelocityLane.red) { session.velocityLaneOpen.toggle() }
            toggle("FOLLOW", on: session.followRoll, tint: Hardware.accent) { session.followRoll.toggle() }
            Spacer(minLength: 8)
            rollTools
            Spacer(minLength: 8)
            Menu {
                SnapMenuItems(selection: $session.editorSnap, includeMain: true) { $0.readout(beatsPerBar: session.beatsPerBar, lineBeats: lineStep) }
            } label: {
                VStack(spacing: 0) {
                    Text("Snap").font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                    Text(snapLabel).font(.system(size: 12, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                }
            }
            HStack(spacing: 4) {
                EngravedLabel(text: "VEL", size: 8, color: Hardware.textSecondary)
                Slider(value: Binding(get: { Double(session.noteVelocity) }, set: { session.noteVelocity = Int($0) }), in: 1...127).frame(width: 80).tint(Hardware.accent)
                Text(MIDIValueDisplay.current.text(velocity)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Hardware.textPrimary).lineLimit(1).frame(width: 40)
            }
            HStack(spacing: 2) {
                small("minus.magnifyingglass") { session.editorPointsPerBeat = max(PianoRollView.minPointsPerBeat, session.editorPointsPerBeat / 1.25) }
                small("plus.magnifyingglass") { session.editorPointsPerBeat = min(PianoRollView.maxPointsPerBeat, session.editorPointsPerBeat * 1.25) }
            }
            if let region {
                small("trash") { session.selectedRegionID = region.id; session.deleteSelectedNotes(regionID: region.id, trackID: trackID) }
            }
        }
        .padding(.horizontal, 10).frame(height: 40)
        .background(Hardware.surround)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1) }
    }

    /// The piano roll's tools, in the header like Logic's: tap one to make it the pointer (the
    /// same as picking it in the tool pie; POINTER goes back to normal). While the Pointer is on,
    /// the ⌘-click alternate (the last tool picked) is marked with ⌘.
    private var rollTools: some View {
        HStack(spacing: 2) {
            ForEach([EditTool.pointer] + ToolWindow.pianoRoll.cmdTools, id: \.self) { t in
                let on = session.rollTool == t
                let isCmd = session.rollTool == .pointer && session.rollCmdTool == t
                Button { session.setTool(t, window: .pianoRoll) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: t.symbol).font(.system(size: 14, weight: .semibold))
                        if t == .pointer { Text("Pointer").font(.system(size: 12, weight: .medium)) }
                    }
                    .foregroundStyle(on ? Color.black.opacity(0.85) : Hardware.textPrimary)
                    .padding(.horizontal, 10).frame(minWidth: 44, minHeight: 32)
                    .background(RoundedRectangle(cornerRadius: 5).fill(on ? Hardware.accent : Color.white.opacity(0.06)))
                    .overlay(alignment: .topTrailing) {
                        if isCmd { Text("⌘").font(.system(size: 8, weight: .bold)).foregroundStyle(on ? Color.black.opacity(0.7) : Hardware.textSecondary).padding(2) }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.rawValue.capitalized + (isCmd ? ", command tool" : ""))
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
            // Stamp Chord's chord: right of the Stamp tool (the last tool), CPTP's chord list.
            stampChordMenu
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.black.opacity(0.35)))
    }

    /// The Stamp tool's dropdown: every chord CPTP stamps, by group, plus CPTP's chords from the
    /// key (Triad / 7th / 9th / Sus on the tapped degree) and their voicing. Picking one turns the
    /// Stamp tool on, so the next tap on the grid places it.
    private var stampChordMenu: some View {
        let current = session.stampChord
        return Menu {
            ForEach(StampChord.groups) { group in
                Menu(group.title) {
                    ForEach(group.chords, id: \.self) { c in
                        Button { session.pickStampChord(c) } label: {
                            if c == current { MenuCheckedLabel(c.name) } else { Text(c.name) }
                        }
                    }
                }
            }
            Menu("From the Key") {
                ForEach(StampKeyType.allCases) { t in
                    let c = StampChord.fromKey(t)
                    Button { session.pickStampChord(c) } label: {
                        if c == current { MenuCheckedLabel(t.rawValue) } else { Text(t.rawValue) }
                    }
                }
                Menu("Voicing") {
                    ForEach(StampVoicing.allCases) { v in
                        Button { session.stampVoicing = v } label: {
                            if v == session.stampVoicing { MenuCheckedLabel(v.rawValue) } else { Text(v.rawValue) }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(current.keyType == nil ? current.name : "\(current.name) · \(session.stampVoicing.rawValue)")
                    .font(.system(size: 11, weight: .medium)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Hardware.textSecondary)
            }
            .foregroundStyle(Hardware.textPrimary)
            .padding(.horizontal, 6).frame(width: 100, height: 32, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Stamp chord: \(current.name)")
    }

    private var snapLabel: String {
        let base = session.editorSnap == .main ? "Main · \(session.arrangeSnap.label)" : session.editorSnap.label
        // Line / Cell show what the zoom has made them: "Line · 1/64".
        let v = session.editorSnap == .main ? session.arrangeSnap : session.editorSnap
        return v.followsZoom ? base + " · " + ZoomGrid.label(snapStep, beatsPerBar: session.beatsPerBar) : base
    }

    /// The grid line the roll draws at its zoom: finer as you zoom in, down to 1/128 note.
    private var lineStep: Double { ZoomGrid.lineBeats(pointsPerBeat: session.editorPointsPerBeat, beatsPerBar: session.beatsPerBar) }

    /// Snap in beats: the roll's own setting, or the arrangement's when set to Main.
    private var snapStep: Double {
        let v = session.editorSnap == .main ? session.arrangeSnap : session.editorSnap
        return v.beats(beatsPerBar: session.beatsPerBar, lineBeats: lineStep)
    }

    private func chip(_ text: String, width: CGFloat) -> some View {
        HStack(spacing: 3) {
            Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 8)).foregroundStyle(Hardware.textSecondary)
        }
        .padding(.horizontal, 8).frame(width: width, height: 26).background(RoundedRectangle(cornerRadius: 4).fill(Hardware.rail))
    }

    private func toggle(_ title: String, on: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Hardware.label(9)).kerning(1)
                .foregroundStyle(on ? Color.black.opacity(0.85) : Hardware.textPrimary)
                .padding(.horizontal, 8).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 4).fill(on ? tint : Hardware.rail))
        }.buttonStyle(.plain)
    }

    private func small(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                .frame(width: 28, height: 26).background(RoundedRectangle(cornerRadius: 4).fill(Hardware.rail))
        }.buttonStyle(.plain)
    }
}

// MARK: - Keyboard column (scale highlighting; plays the track)

private struct KeyboardColumn: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let width: CGFloat
    let rowHeight: Double
    let scrollRows: Double
    let mask: UInt16
    let root: Int
    let height: CGFloat
    /// Two fingers are down (a scroll or zoom): the keys stop playing until every finger lifts.
    let twoFingers: Bool
    @EnvironmentObject var session: Session
    @State private var held: Int? = nil

    var body: some View {
        Canvas { ctx, size in
            let rows = Int(size.height / rowHeight) + 2
            let top = Int(scrollRows.rounded(.down))
            for i in 0..<rows {
                let pitch = top - i
                guard pitch >= 0 && pitch <= 127 else { continue }
                let y = CGFloat(i) * rowHeight + (scrollRows - Double(top)) * rowHeight
                let rect = CGRect(x: 0, y: y, width: size.width - 2, height: rowHeight - 1)
                let black = [1, 3, 6, 8, 10].contains(pitch % 12)
                let inScale = MusicScale.inScale(pitch, mask: mask)
                let isRoot = pitch % 12 == root
                var fill: Color = black ? Hardware.capBlack : Hardware.ivory
                if inScale { fill = isRoot ? Hardware.capAmber : (black ? Color(red: 0.30, green: 0.26, blue: 0.14) : Color(red: 0.98, green: 0.90, blue: 0.70)) }
                if held == pitch { fill = Hardware.ledGreen }
                ctx.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(fill))
                if pitch % 12 == 0 && rowHeight >= 9 {
                    ctx.draw(Text("C\(pitch / 12 - 1)").font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundColor(.black.opacity(0.6)),
                             at: CGPoint(x: size.width - 16, y: y + rowHeight / 2))
                }
            }
        }
        .frame(width: width, height: height)
        .background(Hardware.rail)
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard !twoFingers else { return }
                let pitch = RollGeometry.pitch(forY: Double(g.location.y), scrollRows: scrollRows, rowHeight: rowHeight)
                guard pitch >= 0 && pitch <= 127 else { return }
                if held != pitch { if let h = held { session.liveNoteOff(h) }; held = pitch; session.liveNoteOn(pitch) }
            }
            .onEnded { _ in if let h = held { session.liveNoteOff(h) }; held = nil })
        // A second finger turns the touch into a scroll: the key the first finger was playing stops.
        .onChange(of: twoFingers) { on in if on, let h = held { session.liveNoteOff(h); held = nil } }
    }
}

// MARK: - Hearing a move (Logic: notes dragged to a new pitch play again there)

/// The notes a piano-roll move is sounding. Each new pitch stops what is playing and starts the
/// moved notes (one note, several, a chord) at their new pitches, each at its own velocity; the
/// finger lifting stops them. Out-of-range pitches are skipped, a pitch is played once (at the
/// louder velocity) even if two moved notes land on it, and at most `limit` notes sound at a time. Checked by the self-test.
final class NoteAudition {
    static let limit = 16
    /// Pitches sounding now.
    private(set) var held: [Int] = []

    func play(_ notes: [(pitch: Int, velocity: Int)], on: (Int, Int) -> Void, off: (Int) -> Void) {
        stop(off)
        // One voice per pitch (the loudest of the notes on it), lowest first.
        var loudest: [Int: Int] = [:]
        for n in notes where (0...127).contains(n.pitch) { loudest[n.pitch] = max(loudest[n.pitch] ?? 0, n.velocity) }
        for p in loudest.keys.sorted().prefix(Self.limit) {
            held.append(p)
            on(p, max(1, min(127, loudest[p] ?? 100)))
        }
    }

    func stop(_ off: (Int) -> Void) {
        for p in held { off(p) }
        held.removeAll()
    }
}

// MARK: - Rows ↔ pitches (shared by the grid and the keyboard column; checked by the self-test)

enum RollGeometry {
    /// Vertical scroll limits: the top row can go up to the highest MIDI note (127) and down
    /// until the lowest note (0) sits on the bottom row — the whole range, nothing past it.
    static func clampedScrollRows(_ rows: Double, visibleRows: Double) -> Double {
        let lowest = min(127, max(0, visibleRows - 1))
        return min(127, max(lowest, rows))
    }
    /// Scissors: the cut lands on the NEAREST snap line (not the one to the left), or exactly
    /// under the finger when the snap is off (its step is one tick).
    static func scissorsBeat(_ beat: Double, step: Double) -> Double {
        guard step > 0 else { return beat }
        return max(0, (beat / step).rounded() * step)
    }
    /// Top of pitch `p`'s row, measured down from the top of the rows (below the ruler).
    static func rowTop(_ p: Int, scrollRows: Double, rowHeight: Double) -> Double { (scrollRows - Double(p)) * rowHeight }
    /// The pitch whose row contains `y` (same measure). Row p spans [rowTop(p), rowTop(p) + rowHeight).
    /// (It used to round down, which landed every touch one row low: grabbing a note missed it
    /// and started a selection box, and a tap added its note a row below the finger.)
    static func pitch(forY y: Double, scrollRows: Double, rowHeight: Double) -> Int {
        Int((scrollRows - y / rowHeight).rounded(.up))
    }
    /// The Pointer trims a note when it grabs within this many points of either end: 10 pt, or a
    /// third of a short note, so the middle third of every note still moves it.
    static func trimZone(width: Double) -> Double { min(10, max(0, width) / 3) }

    /// A trimmed note's length: its end rounded to the nearest grid line, at least one step.
    static func trimmedLength(start: Double, end: Double, grid: Double) -> Double {
        guard grid > 0 else { return max(1.0 / 960, end - start) }
        let snappedEnd = (end / grid).rounded() * grid
        return max(grid, snappedEnd - start)
    }
    /// A start-trimmed note's new start: rounded to the nearest grid line (song beats in, song
    /// beats out), never past one step before the note's end and never before beat 0.
    static func trimmedStart(start: Double, end: Double, grid: Double) -> Double {
        let g = grid > 0 ? grid : 1.0 / 960
        let snapped = grid > 0 ? (start / grid).rounded() * grid : start
        return max(0, min(snapped, end - g))
    }
    /// Logic's group length edit: every selected note gets longer or shorter by the same amount
    /// as the note being dragged (`delta` beats). A note already shorter than `minLength` is
    /// never lengthened by a shrink; no note goes below that floor otherwise.
    static func groupLength(_ length: Double, delta: Double, minLength: Double) -> Double {
        max(min(length, minLength), length + delta)
    }
    /// Logic's group start trim: every selected note's start moves by the same `delta` beats with
    /// its end kept where it was; a start never passes `minLength` before the end or goes below 0.
    static func groupStart(start: Double, length: Double, delta: Double, minLength: Double) -> (start: Double, length: Double) {
        let end = start + length
        let floor = min(length, minLength)
        let s = max(0, min(start + delta, end - floor))
        return (s, end - s)
    }
    /// Logic's group velocity edit: every note keeps its distance from the others; each moves by
    /// `delta` from where it was when the edit started, held inside 1…127.
    static func offsetVelocity(_ v: Int, by delta: Int) -> Int { max(1, min(127, v + delta)) }
}

// MARK: - The grid of notes

private struct NoteGrid: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let region: Region
    let scrollBeats: Double
    let scrollRows: Double
    let velocity: Int
    let snapStep: Double
    let lineStep: Double
    let rulerHeight: CGFloat
    let size: CGSize
    /// Two or more fingers are down: a scroll or zoom. Whatever the first finger started (a move,
    /// a trim, a new Pencil note, a cut, a box) is taken back, and nothing else edits until every
    /// finger has lifted.
    let twoFingers: Bool
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    private enum Drag { case none, move(ids: [UUID], originals: [UUID: MidiNote]), resize(grab: UUID, originals: [UUID: MidiNote]),
                       trimStart(grab: UUID, originals: [UUID: MidiNote]), lasso(origin: CGPoint), marquee(origin: CGPoint), stamp, done }
    @State private var drag: Drag = .none
    @State private var lassoRect: CGRect? = nil
    /// Stamp Chord: where the chord would go (root row, song beat on the snap), shown as outlines
    /// under the finger while it is down or under the pointer while it hovers; nil = nothing shown.
    @State private var stampAt: (root: Int, beat: Double)? = nil

    private var ppb: Double { session.editorPointsPerBeat }
    private var rowH: Double { session.editorRowHeight }
    private var step: Double { snapStep }
    /// Grid lines: the snap when it is coarse enough to draw (≥ 4 pt apart), else the zoom's line.
    private var drawStep: Double {
        let candidate = snapStep >= 1.0 / 96 ? snapStep : lineStep
        return candidate * ppb >= 4 ? candidate : lineStep
    }
    /// New notes are one snap long; with no snap, one grid line long.
    private var newNoteLength: Double { snapStep < 1.0 / 96 ? lineStep : snapStep }
    private var beatsPerBar: Double { session.beatsPerBar }

    private func x(forBeat b: Double) -> CGFloat { CGFloat((b - scrollBeats) * ppb) }
    private func beat(forX x: CGFloat) -> Double { scrollBeats + Double(x) / ppb }
    private func y(forPitch p: Int) -> CGFloat { CGFloat((scrollRows - Double(p)) * rowH) + rulerHeight }
    private func pitch(forY y: CGFloat) -> Int { RollGeometry.pitch(forY: Double(y - rulerHeight), scrollRows: scrollRows, rowHeight: rowH) }
    private func snap(_ b: Double) -> Double { (b / step).rounded(.down) * step }

    /// Stamp Chord: the root row and snapped song beat under a point, or nil outside the region.
    private func stampSpot(_ pt: CGPoint) -> (root: Int, beat: Double)? {
        guard pt.y >= rulerHeight else { return nil }
        let b = snap(beat(forX: pt.x))
        let p = pitch(forY: pt.y)
        guard (0...127).contains(p), b >= region.startBeats, b < region.endBeats else { return nil }
        return (p, b)
    }

    /// Puts the picked chord down: one undo step, the new notes selected, the chord heard.
    private func placeStamp(_ spot: (root: Int, beat: Double)) {
        let notes = session.stampChord.notes(root: spot.root, start: spot.beat - region.startBeats + region.offsetBeats,
                                             length: StampChord.length(snap: newNoteLength), velocity: velocity,
                                             key: session.project.key, voicing: session.stampVoicing)
        guard !notes.isEmpty else { session.endGesture(label: "Stamp Chord"); return }
        session.updateNotes(regionID: region.id, trackID: track.id, commit: true) { $0.append(contentsOf: notes) }
        session.selectedNoteIDs = Set(notes.map(\.id))
        for n in notes { session.liveNoteOn(n.pitch, velocity: velocity) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { for n in notes { session.liveNoteOff(n.pitch) } }
    }

    /// Ghost notes: other regions on this track and the other MIDI tracks, in song beats.
    private var ghosts: [(Double, Double, Int)] {
        guard session.ghostNotesOn else { return [] }
        var out: [(Double, Double, Int)] = []
        for t in session.project.tracks where t.kind == .midi {
            for r in t.regions where r.kind == .midi && r.id != region.id {
                for n in r.notes {
                    let s = r.startBeats + n.startBeats - r.offsetBeats
                    guard s >= r.startBeats, s < r.endBeats else { continue }
                    out.append((s, min(r.startBeats + n.endBeats - r.offsetBeats, r.endBeats), n.pitch))
                }
            }
        }
        return out
    }

    var body: some View {
        // Scale highlighting follows Scale Lock (Tyrone, 2026-11-04): lit rows only while it is on.
        let mask = session.project.key.highlightMask
        let root = session.project.key.root
        ZStack(alignment: .topLeading) {
            Canvas { ctx, sz in
                // Rows: in-scale rows lighter, root a touch warmer, black keys darker.
                let top = Int(scrollRows.rounded(.down))
                let rows = Int((sz.height - rulerHeight) / rowH) + 2
                for i in 0..<rows {
                    let p = top - i
                    guard p >= 0 && p <= 127 else { continue }
                    let yy = y(forPitch: p)
                    let inScale = MusicScale.inScale(p, mask: mask)
                    let black = [1, 3, 6, 8, 10].contains(p % 12)
                    var c = black ? Color.white.opacity(0.02) : Color.white.opacity(0.05)
                    if inScale { c = p % 12 == root ? Hardware.capAmber.opacity(0.10) : Color.white.opacity(0.09) }
                    ctx.fill(Path(CGRect(x: 0, y: yy, width: sz.width, height: rowH - 0.5)), with: .color(c))
                }
                // Region bounds shaded; outside is dim.
                let rx0 = x(forBeat: region.startBeats), rx1 = x(forBeat: region.endBeats)
                if rx0 > 0 { ctx.fill(Path(CGRect(x: 0, y: rulerHeight, width: rx0, height: sz.height)), with: .color(.black.opacity(0.35))) }
                if rx1 < sz.width { ctx.fill(Path(CGRect(x: rx1, y: rulerHeight, width: sz.width - rx1, height: sz.height)), with: .color(.black.opacity(0.35))) }
                // Grid lines + ruler.
                ctx.fill(Path(CGRect(x: 0, y: 0, width: sz.width, height: rulerHeight)), with: .color(Hardware.rail))
                var b = (scrollBeats / drawStep).rounded(.down) * drawStep
                let endBeat = scrollBeats + Double(sz.width) / ppb
                // Bar numbers step 1, 2, 4, 8… as you zoom out, like the Tracks area's ruler.
                let labelStep = RulerBars.step(pointsPerBar: ppb * beatsPerBar)
                while b <= endBeat {
                    let xx = x(forBeat: b)
                    let isBar = abs(b - (b / beatsPerBar).rounded() * beatsPerBar) < 1e-4
                    let isBeat = abs(b - b.rounded()) < 1e-4
                    let col: Color = isBar ? Hardware.textSecondary.opacity(0.9) : (isBeat ? Hardware.textSecondary.opacity(0.45) : Hardware.textSecondary.opacity(0.18))
                    ctx.fill(Path(CGRect(x: xx, y: isBar ? 0 : rulerHeight, width: isBar ? 1.2 : 0.6, height: sz.height)), with: .color(col))
                    if isBar, Int((b / beatsPerBar).rounded()) % labelStep == 0 {
                        ctx.draw(Text("\(Int((b / beatsPerBar).rounded()) + 1)").font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundColor(Hardware.textPrimary),
                                 at: CGPoint(x: xx + 10, y: rulerHeight / 2))
                    }
                    b += drawStep
                }
                // Ghost notes.
                for (s, e, p) in ghosts {
                    let r = CGRect(x: x(forBeat: s), y: y(forPitch: p) + 1, width: max(2, CGFloat((e - s) * ppb) - 1), height: rowH - 2)
                    ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(Hardware.capBlue.opacity(0.22)))
                }
                // This region's notes.
                for n in region.notes {
                    let s = region.startBeats + n.startBeats - region.offsetBeats
                    let r = CGRect(x: x(forBeat: s), y: y(forPitch: n.pitch) + 1, width: max(3, CGFloat(n.lengthBeats * ppb) - 1), height: rowH - 2)
                    let sel = session.selectedNoteIDs.contains(n.id)
                    let v = Double(n.velocity) / 127
                    let fill = sel ? Hardware.accent : track.color.color.opacity(0.45 + 0.55 * v)
                    ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(fill))
                    ctx.stroke(Path(roundedRect: r, cornerRadius: 2), with: .color(.black.opacity(0.6)), lineWidth: 0.8)
                    // No grabber drawn on a note (Tyrone, 2026-11-04): the Pointer trims at either end by itself.
                }
                // Stamp Chord: the chord about to be placed, outlined (nothing is written yet).
                if let at = stampAt {
                    let len = StampChord.length(snap: newNoteLength)
                    for p in session.stampChord.pitches(root: at.root, key: session.project.key, voicing: session.stampVoicing) {
                        let r = CGRect(x: x(forBeat: at.beat), y: y(forPitch: p) + 1, width: max(3, CGFloat(len * ppb) - 1), height: rowH - 2)
                        ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(Hardware.accent.opacity(0.25)))
                        ctx.stroke(Path(roundedRect: r, cornerRadius: 2), with: .color(Hardware.accent), lineWidth: p == at.root ? 1.6 : 1)
                    }
                }
                // Marquee: a time range across every pitch.
                if let m = session.rollMarquee, m.end > m.start {
                    let band = CGRect(x: x(forBeat: m.start), y: rulerHeight, width: CGFloat((m.end - m.start) * ppb), height: sz.height - rulerHeight)
                    ctx.fill(Path(band), with: .color(Color.white.opacity(0.12)))
                    ctx.stroke(Path(band), with: .color(Color.white.opacity(0.75)), lineWidth: 1)
                }
                // Lasso.
                if let l = lassoRect {
                    ctx.fill(Path(l), with: .color(Hardware.accent.opacity(0.12)))
                    ctx.stroke(Path(l), with: .color(Hardware.accent), lineWidth: 1)
                }
            }
            .frame(width: size.width, height: size.height)
            // Playhead: its own view (UI/DisplayClock.swift), so the grid isn't redrawn every frame.
            .overlay(TimelinePlayhead(position: clock.position, scrollBeats: scrollBeats, pointsPerBeat: ppb, lineWidth: 1.5,
                                  color: Hardware.textPrimary))
            .contentShape(Rectangle())
            .gesture(mainGesture)
            // Right-click / Control-click on a note that isn't selected selects it first, so the
            // menu works on that note (Logic).
            .onDAWContextMenuOpen { p in
                if let n = note(at: p), !session.selectedNoteIDs.contains(n.id) { session.selectedNoteIDs = [n.id] }
            }
            // Stamp Chord with a trackpad / mouse: the chord follows the pointer before the click.
            .onContinuousHover(coordinateSpace: .local) { phase in
                guard case .none = drag else { return }
                if case .active(let p) = phase, session.activeTool(.pianoRoll) == .stamp { stampAt = stampSpot(p) }
                else if stampAt != nil { stampAt = nil }
            }
        }
        .clipped().contentShape(Rectangle()).dawMenuClip()
        .onChange(of: twoFingers) { on in
            if on { takeBack(); return }
            // Every finger is up. If the touch was cancelled rather than ended, its end never
            // arrives: clear the take-back here (after any end that is still on its way).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                if takenBack, !twoFingers { takenBack = false; drag = .none; lassoRect = nil }
            }
        }
        // A drag cut short by the window closing never ends: no note is left hanging.
        .onDisappear { stopAudition() }
    }

    private func note(at pt: CGPoint) -> MidiNote? {
        let b = beat(forX: pt.x)
        let p = pitch(forY: pt.y)
        return region.notes.last { n in
            let s = region.startBeats + n.startBeats - region.offsetBeats
            return n.pitch == p && b >= s && b < s + max(n.lengthBeats, 4 / ppb)
        }
    }

    /// The notes a length / start drag works on: the whole selection when the grabbed note is in
    /// it, else just that note (which becomes the selection, like Logic).
    private func grabbedSelection(_ n: MidiNote) -> [UUID: MidiNote] {
        var ids = session.selectedNoteIDs
        if !ids.contains(n.id) { ids = [n.id]; session.selectedNoteIDs = ids }
        var out: [UUID: MidiNote] = [:]
        for m in region.notes where ids.contains(m.id) { out[m.id] = m }
        return out
    }

    @State private var lastTapTime: TimeInterval = 0
    @State private var lastMarqueeTap: TimeInterval = 0
    @State private var pendingCopy = false
    @State private var lastTapNote: UUID? = nil
    /// The note the finger came down on (a tap acts on it, not on the whole selection).
    @State private var pressedNote: UUID? = nil
    /// Shift was held when the touch began: a tap toggles that note in or out of the
    /// selection, a drag-select adds to it, a tap on empty grid keeps it.
    @State private var shiftAtStart = false
    /// The one-finger edit was taken back by a two-finger scroll / zoom; its end does nothing.
    @State private var takenBack = false
    /// Notes sounding while a move is dragged up / down (Logic retriggers them at each new pitch).
    @State private var audition = NoteAudition()
    /// The move's pitch offset last heard, so a sideways drag never retriggers.
    @State private var heardDPitch = 0
    /// What the selection and the Marquee were when the one-finger edit began (restored on take-back).
    @State private var selectionAtStart: Set<UUID> = []
    @State private var marqueeAtStart: MarqueeRange? = nil

    /// Every note the move auditioned stops.
    private func stopAudition() { audition.stop { session.liveNoteOff($0) } }

    /// Two fingers came down: undo the first finger's edit (no undo step, nothing saved) and put
    /// the selection back, so the scroll never moves, adds, cuts or selects notes.
    private func takeBack() {
        if case .none = drag {} else {
            session.cancelGesture()
            session.selectedNoteIDs = selectionAtStart
            session.rollMarquee = marqueeAtStart
        }
        takenBack = true
        stopAudition()
        drag = .done
        lassoRect = nil
        stampAt = nil
        pendingCopy = false
    }

    private var mainGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                if takenBack { return }
                if twoFingers { takeBack(); return }
                switch drag {
                case .none:
                    guard g.startLocation.y >= rulerHeight else { return }
                    let tool = session.activeTool(.pianoRoll)
                    selectionAtStart = session.selectedNoteIDs
                    shiftAtStart = session.shiftHeld
                    pressedNote = nil
                    marqueeAtStart = session.rollMarquee
                    session.beginGesture()
                    if tool == .stamp {
                        // Stamp Chord: the chord shows under the finger and is placed where it lifts
                        // (on top of notes too: the tool always stamps).
                        stampAt = stampSpot(g.startLocation)
                        drag = .stamp
                    } else if tool == .marquee {
                        drag = .marquee(origin: g.startLocation)
                    } else if let n = note(at: g.startLocation) {
                        if tool == .scissors {
                            // Scissors: cut the note where it was touched (on the snap). On a
                            // selected note, every selected note crossing that beat is cut too.
                            // Each piece is its own note and plays its own note-on.
                            let cut = RollGeometry.scissorsBeat(beat(forX: g.startLocation.x), step: step) - region.startBeats + region.offsetBeats
                            let ids: Set<UUID> = session.selectedNoteIDs.contains(n.id) ? session.selectedNoteIDs : [n.id]
                            session.splitNotes(ids, regionID: region.id, trackID: track.id, atContentBeat: cut)
                            drag = .done
                            return
                        }
                        let s = region.startBeats + n.startBeats - region.offsetBeats
                        let headX = x(forBeat: s)
                        let tailX = x(forBeat: s + n.lengthBeats)
                        let zone = RollGeometry.trimZone(width: Double(tailX - headX))
                        if Double(g.startLocation.x) > Double(tailX) - zone {
                            // Tail: length. A selected note takes every selected note with it (Logic).
                            drag = .resize(grab: n.id, originals: grabbedSelection(n))
                        } else if Double(g.startLocation.x) < Double(headX) + zone {
                            // Head (wide notes only, so the middle still moves): trim the start, end kept.
                            drag = .trimStart(grab: n.id, originals: grabbedSelection(n))
                        } else {
                            var ids = session.selectedNoteIDs
                            if !ids.contains(n.id) {
                                // Shift: the note joins the selection (and moves / copies with it).
                                if shiftAtStart { ids.insert(n.id) } else { ids = [n.id] }
                                session.selectedNoteIDs = ids
                            }
                            pressedNote = n.id
                            var originals: [UUID: MidiNote] = [:]
                            for m in region.notes where ids.contains(m.id) { originals[m.id] = m }
                            pendingCopy = session.optionHeld      // ⌥-drag: copies, made once the drag moves
                            heardDPitch = 0
                            drag = .move(ids: Array(ids), originals: originals)
                        }
                    } else if tool == .pencil {
                        // Pencil: a new note under the finger; dragging sets its length.
                        let b = snap(beat(forX: g.startLocation.x))
                        var p = pitch(forY: g.startLocation.y)
                        if session.project.key.scaleLock { p = MusicScale.snap(p, mask: session.project.key.mask) }
                        guard p >= 0 && p <= 127 && b >= region.startBeats && b < region.endBeats else { drag = .done; return }
                        let n = MidiNote(pitch: p, startBeats: b - region.startBeats + region.offsetBeats, lengthBeats: newNoteLength, velocity: velocity)
                        session.updateNotes(regionID: region.id, trackID: track.id, commit: false) { $0.append(n) }
                        session.selectedNoteIDs = [n.id]
                        session.liveNoteOn(p, velocity: velocity)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { session.liveNoteOff(p) }
                        drag = .resize(grab: n.id, originals: [n.id: n])
                    } else {
                        drag = .lasso(origin: g.startLocation)
                    }
                case let .move(ids, originals):
                    if pendingCopy && (abs(g.translation.width) > 4 || abs(g.translation.height) > 4) {
                        // ⌥-drag: leave the originals where they are and move copies of them.
                        pendingCopy = false
                        var copies: [UUID: MidiNote] = [:]
                        for (_, m) in originals { var c = m; c.id = UUID(); copies[c.id] = c }
                        let added = Array(copies.values)
                        session.updateNotes(regionID: region.id, trackID: track.id, commit: false) { $0.append(contentsOf: added) }
                        session.selectedNoteIDs = Set(copies.keys)
                        drag = .move(ids: Array(copies.keys), originals: copies)
                        return
                    }
                    let dBeats = snap(Double(g.translation.width) / ppb + (ppb > 0 ? 0 : 0))
                    let dPitch = -Int((Double(g.translation.height) / rowH).rounded())
                    session.updateNotes(regionID: region.id, trackID: track.id, commit: false) { notes in
                        for i in notes.indices where ids.contains(notes[i].id) {
                            guard let o = originals[notes[i].id] else { continue }
                            notes[i].startBeats = max(0, snap(o.startBeats + dBeats))
                            notes[i].pitch = max(0, min(127, o.pitch + dPitch))
                        }
                    }
                    // Up / down onto a new pitch: the moved notes play again there (the last
                    // pitch stops first), so you hear the note or chord where it now sits.
                    if dPitch != heardDPitch {
                        heardDPitch = dPitch
                        audition.play(originals.values.map { (pitch: max(0, min(127, $0.pitch + dPitch)), velocity: $0.velocity) },
                                      on: { session.liveNoteOn($0, velocity: $1) }, off: { session.liveNoteOff($0) })
                    }
                case let .resize(grab, originals):
                    // Trim: the dragged note's END lands on the grid (the snap, or the zoom's line),
                    // never shorter than one grid step; every other selected note changes length by
                    // the same amount, like Logic.
                    guard let original = originals[grab] else { break }
                    let dBeats = Double(g.translation.width) / ppb
                    let newLength = RollGeometry.trimmedLength(start: original.startBeats, end: original.endBeats + dBeats, grid: step)
                    let delta = newLength - original.lengthBeats
                    let floor = step > 0 ? step : 1.0 / 960
                    session.updateNotes(regionID: region.id, trackID: track.id, commit: false) { notes in
                        for i in notes.indices {
                            guard let o = originals[notes[i].id] else { continue }
                            notes[i].lengthBeats = notes[i].id == grab ? newLength : RollGeometry.groupLength(o.lengthBeats, delta: delta, minLength: floor)
                        }
                    }

                case let .trimStart(grab, originals):
                    // Start trim: the dragged note's START lands on the grid (song beats) with its end
                    // kept; every other selected note's start moves by the same amount.
                    guard let original = originals[grab] else { break }
                    let offset = region.startBeats - region.offsetBeats          // content → song beats
                    let songStart = original.startBeats + offset
                    let wanted = songStart + Double(g.translation.width) / ppb
                    let floor = step > 0 ? step : 1.0 / 960
                    let newSong = RollGeometry.trimmedStart(start: wanted, end: songStart + original.lengthBeats, grid: step)
                    let delta = newSong - songStart
                    session.updateNotes(regionID: region.id, trackID: track.id, commit: false) { notes in
                        for i in notes.indices {
                            guard let o = originals[notes[i].id] else { continue }
                            let t = RollGeometry.groupStart(start: o.startBeats, length: o.lengthBeats, delta: delta, minLength: floor)
                            notes[i].startBeats = t.start
                            notes[i].lengthBeats = t.length
                        }
                    }
                case let .lasso(origin):
                    lassoRect = CGRect(x: min(origin.x, g.location.x), y: min(origin.y, g.location.y),
                                       width: abs(g.translation.width), height: abs(g.translation.height))
                case let .marquee(origin):
                    let a = snap(beat(forX: min(origin.x, g.location.x)))
                    let b = snap(beat(forX: max(origin.x, g.location.x))) + step
                    let m = MarqueeRange(tracks: [], start: max(0, a), end: b)
                    session.rollMarquee = m
                    // Every note that overlaps the range is selected.
                    session.selectedNoteIDs = Set(region.notes.filter { n in
                        let s = region.startBeats + n.startBeats - region.offsetBeats
                        return s < m.end && s + n.lengthBeats > m.start
                    }.map(\.id))
                case .stamp:
                    stampAt = stampSpot(g.location)
                case .done:
                    break
                }
            }
            .onEnded { g in
                stopAudition()
                if takenBack || twoFingers {
                    // The touch became a two-finger scroll / zoom: no tap, no locate, no edit.
                    if !takenBack { takeBack() }
                    takenBack = false
                    drag = .none; lassoRect = nil; stampAt = nil; pendingCopy = false
                    return
                }
                if case .stamp = drag {
                    // Stamp Chord: place it where the finger lifted (the Marquee's tap rules don't apply).
                    if let spot = stampSpot(g.location) { placeStamp(spot) } else { session.endGesture(label: "Stamp Chord") }
                    stampAt = nil
                    drag = .none
                    return
                }
                let moved = abs(g.translation.width) > 4 || abs(g.translation.height) > 4
                // A tap inside the Marquee range: play just that section; a second tap cuts there.
                var resizing = false
                switch drag { case .resize, .trimStart: resizing = true; default: break }
                if !moved, !resizing, let m = session.rollMarquee {
                    let b = beat(forX: g.startLocation.x)
                    if b >= m.start && b <= m.end {
                        let now = Date().timeIntervalSinceReferenceDate
                        if now - lastMarqueeTap < 0.35 {
                            session.isolateRollMarquee(m, regionID: region.id, trackID: track.id, contentOffset: region.startBeats - region.offsetBeats)
                            lastMarqueeTap = 0
                        } else {
                            session.playRange(m)
                            lastMarqueeTap = now
                        }
                        session.endGesture(label: "Select")
                        drag = .none
                        return
                    }
                    session.rollMarquee = nil
                }
                switch drag {
                case .none, .done, .stamp: session.endGesture(label: "Edit notes")
                case .marquee:
                    if !moved { session.rollMarquee = nil }
                    session.endGesture(label: "Select")
                case .move(let ids, _):
                    if moved {
                        session.updateNotes(regionID: region.id, trackID: track.id, commit: true) { _ in }
                    } else if shiftAtStart, let id = pressedNote ?? ids.first {
                        // Shift-tap: that note in or out of the selection, the rest kept.
                        if selectionAtStart.contains(id) { session.selectedNoteIDs = selectionAtStart.subtracting([id]) }
                        else { session.selectedNoteIDs = selectionAtStart.union([id]) }
                        lastTapNote = nil
                        session.endGesture(label: "Select")
                    } else if let id = pressedNote ?? ids.first, let n = region.notes.first(where: { $0.id == id }) {
                        // A tap on a note: select; a second tap within 0.35 s deletes it.
                        let now = Date().timeIntervalSinceReferenceDate
                        if lastTapNote == n.id && now - lastTapTime < 0.35 {
                            session.selectedNoteIDs = [n.id]
                            session.deleteSelectedNotes(regionID: region.id, trackID: track.id)
                            lastTapNote = nil
                        } else {
                            session.selectedNoteIDs = [n.id]
                            lastTapNote = n.id; lastTapTime = now
                            session.liveNoteOn(n.pitch, velocity: n.velocity)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { session.liveNoteOff(n.pitch) }
                        }
                        session.endGesture(label: "Select")
                    }
                case .resize, .trimStart:
                    session.updateNotes(regionID: region.id, trackID: track.id, commit: true) { _ in }
                case .lasso:
                    if moved, let l = lassoRect {
                        var picked = Set<UUID>()
                        for n in region.notes {
                            let s = region.startBeats + n.startBeats - region.offsetBeats
                            let r = CGRect(x: x(forBeat: s), y: y(forPitch: n.pitch), width: CGFloat(n.lengthBeats * ppb), height: rowH)
                            if r.intersects(l) { picked.insert(n.id) }
                        }
                        // Shift-drag adds what the box touches to the selection.
                        session.selectedNoteIDs = shiftAtStart ? selectionAtStart.union(picked) : picked
                        session.endGesture(label: "Select")
                    } else if g.startLocation.y >= rulerHeight {
                        // Pointer tap on empty grid: clear the selection (the Pencil draws notes);
                        // with Shift the selection stays.
                        if !shiftAtStart { session.selectedNoteIDs = [] }
                        session.endGesture(label: "Select")
                    } else {
                        // Ruler tap: locate.
                        session.locate(beats: max(0, beat(forX: g.startLocation.x)))
                        session.endGesture(label: "Locate")
                    }
                }
                drag = .none
                lassoRect = nil
                pendingCopy = false
            }
    }
}

// MARK: - Two-finger scroll / pinch zoom (UIKit, attached to the hosting view so SwiftUI's
// single-finger drags stay free — the same pattern as the Tracks Area)

/// What two fingers on the roll are doing. Decided once per touch, from how far the fingers'
/// midpoint has travelled against how much their spread has changed, so a scroll never zooms
/// and a zoom never scrolls. Every scroll locks to the axis it starts on (up / down or sideways,
/// never diagonal), so scrolling through the pitches never drifts in time. Checked by the self-test.
enum TwoFingerIntent: Equatable {
    enum Axis: Equatable { case vertical, horizontal }
    case undecided
    case scroll(Axis)
    case zoom

    /// Midpoint travel (pt) that makes it a scroll; spread change (pt) that makes it a zoom.
    static let scrollTravel: CGFloat = 10
    static let zoomSpread: CGFloat = 18

    static func decide(travel: CGPoint, spreadChange: CGFloat) -> TwoFingerIntent {
        let moved = hypot(travel.x, travel.y), spread = abs(spreadChange)
        if spread >= zoomSpread && spread > moved { return .zoom }
        if moved >= scrollTravel && moved >= spread { return .scroll(axis(for: travel)) }
        return .undecided
    }

    /// The axis a scroll locks to: whichever way the fingers went further (a tie is up / down,
    /// the roll's main scroll). There is no diagonal scroll.
    static func axis(for travel: CGPoint) -> Axis {
        abs(travel.y) >= abs(travel.x) ? .vertical : .horizontal
    }

    /// The part of a move the scroll uses on this axis.
    static func filtered(_ d: CGPoint, _ axis: Axis) -> CGPoint {
        switch axis {
        case .vertical: return CGPoint(x: 0, y: d.y)
        case .horizontal: return CGPoint(x: d.x, y: 0)
        }
    }
}

/// One two-finger touch on the roll, as three recognizers report it (the finger tracker, a
/// two-finger pan, the pinch). Each report says how many fingers that recognizer holds and, with
/// two or more, where the first two are. The touch is decided once (scroll on one axis, or zoom);
/// a report with the same positions as the last moves nothing, so several recognizers seeing
/// the same fingers never scroll twice. Pure: the self-test drives it with made-up fingers.
struct TwoFingerSession {
    enum Source: Hashable { case tracker, pan, pinch }
    enum Event: Equatable {
        /// Two or more fingers came down (true) / every finger is up (false).
        case fingers(Bool)
        /// Scroll by this much (already locked to the touch's axis).
        case pan(CGPoint)
        /// Zoom by `scale`: time (true) or rows (false), around `at`.
        case zoom(Double, Bool, CGPoint)
        case zoomEnded
    }

    private var counts: [Source: Int] = [:]
    private(set) var twoDown = false
    private var active = false
    private(set) var intent: TwoFingerIntent = .undecided
    private var startMid: CGPoint = .zero, lastMid: CGPoint = .zero
    private var startSpread: CGFloat = 0, lastSpread: CGFloat = 0
    /// Fingers side by side zoom time; one above the other zoom the rows.
    private var horizontalSpread = true

    func holds(_ source: Source) -> Bool { counts[source, default: 0] >= 2 }

    /// `travelSoFar`: how far the fingers had moved before this recognizer began (the pan's
    /// translation); `spreadScale`: how much the spread had changed (the pinch's scale).
    mutating func report(_ source: Source, count: Int, points: [CGPoint],
                         travelSoFar: CGPoint = .zero, spreadScale: CGFloat = 1) -> [Event] {
        counts[source] = count
        var out: [Event] = []
        let most = counts.values.max() ?? 0
        if points.count >= 2 {
            let pa = points[0], pb = points[1]
            let mid = CGPoint(x: (pa.x + pb.x) / 2, y: (pa.y + pb.y) / 2)
            let spread = hypot(pa.x - pb.x, pa.y - pb.y)
            if !twoDown { twoDown = true; out.append(.fingers(true)) }
            if !active {
                // A new pair: start over from where the fingers came down.
                active = true
                intent = .undecided
                startMid = CGPoint(x: mid.x - travelSoFar.x, y: mid.y - travelSoFar.y)
                startSpread = spread / max(spreadScale, 0.0001)
                lastMid = startMid; lastSpread = startSpread
                horizontalSpread = abs(pa.x - pb.x) >= abs(pa.y - pb.y)
            }
            if intent == .undecided {
                intent = TwoFingerIntent.decide(travel: CGPoint(x: mid.x - startMid.x, y: mid.y - startMid.y),
                                                spreadChange: spread - startSpread)
                if intent == .undecided { return out }
            }
            switch intent {
            case .undecided: break
            case .scroll(let axis):
                let d = TwoFingerIntent.filtered(CGPoint(x: mid.x - lastMid.x, y: mid.y - lastMid.y), axis)
                if d != .zero { out.append(.pan(d)) }
            case .zoom:
                if lastSpread > 1, spread > 1, spread != lastSpread { out.append(.zoom(Double(spread / lastSpread), horizontalSpread, mid)) }
            }
            lastMid = mid; lastSpread = spread
            return out
        }
        guard most < 2 else { return out }
        // Down to one finger (or none) everywhere: the scroll / zoom is over. One-finger edits
        // stay off until every finger is up, so the finger left behind never edits.
        if active {
            if intent == .zoom { out.append(.zoomEnded) }
            active = false
            intent = .undecided
        }
        if most == 0, twoDown { twoDown = false; out.append(.fingers(false)) }
        return out
    }
}

/// Reads every finger on the roll without ever claiming a touch: SwiftUI's one-finger drags
/// keep working underneath, and two fingers become a scroll or a zoom.
final class TwoFingerTracker: UIGestureRecognizer {
    /// Fingers currently on the area, in the order they came down.
    private(set) var fingers: [UITouch] = []

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
    }

    var onChange: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for t in touches where !fingers.contains(t) { fingers.append(t) }
        onChange?()
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { onChange?() }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches) }

    private func lift(_ touches: Set<UITouch>) {
        fingers.removeAll { touches.contains($0) }
        onChange?()
        // Never recognises: once every finger is up it fails, and UIKit resets it for the next touch.
        if fingers.isEmpty { state = .failed }
    }
    override func reset() {
        super.reset()
        if !fingers.isEmpty { fingers.removeAll(); onChange?() }
    }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

/// One pinch, one zoom. A trackpad pinch can reach both the UIKit recognizer and SwiftUI's
/// MagnificationGesture (iPadOS feeds it to SwiftUI, as in the Tracks area); whichever moves
/// first owns the pinch until it ends or goes quiet, so a pinch never zooms twice.
final class PinchOwner {
    enum Source { case uikit, swiftUI }
    private var owner: Source? = nil
    private var lastAt: TimeInterval = 0
    /// True when `source` may zoom now.
    func claim(_ source: Source, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        if let o = owner, o != source, now - lastAt < 0.25 { return false }
        owner = source; lastAt = now
        return true
    }
    func release(_ source: Source) { if owner == source { owner = nil } }
}

struct RollGestures: UIViewRepresentable {
    /// Zoom by `scale`: time (true) or rows / waveform height (false), around `anchor` (the
    /// fingers' midpoint or the pointer, in this overlay's own points) so what is under the
    /// fingers stays under them, as in the Tracks area.
    let onPinch: (Double, Bool, CGPoint) -> Void
    let onPan: (CGFloat, CGFloat) -> Void
    /// Two fingers held still: the touch tool bubble (global point).
    var onTouchHold: ((CGPoint) -> Void)? = nil
    /// Two or more fingers came down (true) / every finger lifted (false).
    var onTwoFingers: ((Bool) -> Void)? = nil
    /// Shared with the view's trackpad MagnificationGesture so a pinch zooms once.
    var pinchOwner: PinchOwner? = nil
    /// A trackpad scroll with ⌘ held (a Command-swipe): the ⌘ tool pie stays shut.
    var onCommandScroll: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> HostView {
        let v = HostView()
        v.backgroundColor = .clear
        v.isUserInteractionEnabled = false
        v.coordinator = context.coordinator
        return v
    }

    func updateUIView(_ v: HostView, context: Context) { context.coordinator.parent = self }

    final class HostView: UIView {
        weak var coordinator: Coordinator?
        private weak var attachedTo: UIView?
        private var recognizers: [UIGestureRecognizer] = []

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        // SwiftUI can put this view in the window before its hierarchy is complete; attaching
        // again on layout means the recognizers are never left out (as the app's menus do).
        override func layoutSubviews() {
            super.layoutSubviews()
            if attachedTo !== window { attach() }
        }

        /// The recognizers go on the WINDOW, not on this view's superview. SwiftUI hit-tests its
        /// own content, so a touch on the roll is delivered to the hosting view, never to the
        /// small UIKit wrapper SwiftUI puts around this view: recognizers there never saw a
        /// finger, which is why two-finger scrolling did nothing on the iPad. Every touch passes
        /// the window; the delegate keeps these to touches (and trackpad scrolls) on the roll.
        private func attach() {
            guard let co = coordinator else { return }
            if attachedTo === window, window != nil, !recognizers.isEmpty { return }
            if let old = attachedTo { for r in recognizers { old.removeGestureRecognizer(r) } }
            recognizers.removeAll(); attachedTo = nil
            guard let host = window else { return }
            co.area = self
            // Fingers on the screen: scroll and zoom both come from the fingers themselves.
            let fingers = TwoFingerTracker(target: nil, action: nil)
            fingers.delegate = co
            fingers.onChange = { [weak co, weak fingers] in if let co, let fingers { co.fingersChanged(fingers) } }
            // Two fingers on the screen, the Tracks area's way: a real two-finger pan. It takes
            // no touches away from SwiftUI (the first finger's edit is taken back instead).
            let pan = UIPanGestureRecognizer(target: co, action: #selector(Coordinator.fingersPanned(_:)))
            pan.minimumNumberOfTouches = 2
            pan.maximumNumberOfTouches = 2
            pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            pan.cancelsTouchesInView = false
            pan.delaysTouchesBegan = false
            pan.delaysTouchesEnded = false
            pan.delegate = co
            // Finger pinch (read like the pan) and trackpad pinch (no fingers on the screen):
            // zoom time, ⇧ zooms the rows.
            let pinch = UIPinchGestureRecognizer(target: co, action: #selector(Coordinator.pinch(_:)))
            pinch.cancelsTouchesInView = false
            pinch.delaysTouchesEnded = false
            pinch.delegate = co
            // Trackpad / mouse: scroll moves the roll (⌘ swaps the axes); ⌥-scroll zooms time, ⇧ with it time and keys.
            let scroll = UIPanGestureRecognizer(target: co, action: #selector(Coordinator.scroll(_:)))
            scroll.allowedScrollTypesMask = .all
            scroll.allowedTouchTypes = []
            scroll.delegate = co
            let hold = UILongPressGestureRecognizer(target: co, action: #selector(Coordinator.held(_:)))
            hold.numberOfTouchesRequired = 2
            hold.minimumPressDuration = 0.45
            hold.allowableMovement = 12
            hold.delegate = co
            host.addGestureRecognizer(fingers); host.addGestureRecognizer(pan); host.addGestureRecognizer(pinch)
            host.addGestureRecognizer(scroll); host.addGestureRecognizer(hold)
            recognizers = [fingers, pan, pinch, scroll, hold]
            attachedTo = host
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: RollGestures
        weak var area: UIView?
        init(_ parent: RollGestures) { self.parent = parent }

        @objc func held(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let area, area.bounds.contains(g.location(in: area)) else { return }
            parent.onTouchHold?(g.location(in: nil))
        }

        // MARK: Fingers on the screen
        //
        // Three recognizers see the same two fingers: the tracker (every touch, from the first
        // contact), a two-finger UIPanGestureRecognizer (the Tracks area's, which iPadOS always
        // delivers) and the pinch. Each reports where the fingers are; one state machine decides
        // scroll or zoom once per touch. A report with the same positions moves nothing, so the
        // roll never scrolls twice for one finger move, and the scroll still works when only the
        // pan sees the fingers.

        private var session = TwoFingerSession()
        private var twoDown: Bool { session.twoDown }

        func fingersChanged(_ g: TwoFingerTracker) {
            guard let area else { return }
            let f = g.fingers
            let points = f.count >= 2 ? [f[0].location(in: area), f[1].location(in: area)] : []
            perform(session.report(.tracker, count: f.count, points: points))
        }

        @objc func fingersPanned(_ g: UIPanGestureRecognizer) {
            guard let area else { return }
            let live = g.state == .began || g.state == .changed
            let points = live && g.numberOfTouches >= 2 ? [g.location(ofTouch: 0, in: area), g.location(ofTouch: 1, in: area)] : []
            // The pan begins after the fingers have already travelled: start from where they came down.
            perform(session.report(.pan, count: live ? g.numberOfTouches : 0, points: points,
                                   travelSoFar: g.state == .began ? g.translation(in: area) : .zero))
        }

        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            if g.numberOfTouches >= 2 || session.holds(.pinch) {
                // A finger pinch: one more view of the same fingers.
                guard let area else { return }
                let live = g.state == .began || g.state == .changed
                let points = live && g.numberOfTouches >= 2 ? [g.location(ofTouch: 0, in: area), g.location(ofTouch: 1, in: area)] : []
                perform(session.report(.pinch, count: live ? g.numberOfTouches : 0, points: points,
                                       spreadScale: g.state == .began ? max(g.scale, 0.0001) : 1))
                return
            }
            trackpadPinch(g)
        }

        private func perform(_ events: [TwoFingerSession.Event]) {
            for e in events {
                switch e {
                case .fingers(let on): parent.onTwoFingers?(on)
                case .pan(let d): parent.onPan(d.x, d.y)
                case .zoom(let scale, let horizontal, let at):
                    if parent.pinchOwner?.claim(.uikit) ?? true { parent.onPinch(scale, horizontal, at) }
                case .zoomEnded: parent.pinchOwner?.release(.uikit)
                }
            }
        }

        // MARK: Trackpad

        private var lastScale: CGFloat = 1
        private var trackpadShift = false
        /// The trackpad's pinch, which puts no finger on the screen.
        private func trackpadPinch(_ g: UIPinchGestureRecognizer) {
            guard !twoDown else { return }
            switch g.state {
            case .began:
                lastScale = g.scale
                trackpadShift = g.modifierFlags.contains(.shift)
            case .changed:
                let step = Double(g.scale / max(lastScale, 0.0001))
                lastScale = g.scale
                guard parent.pinchOwner?.claim(.uikit) ?? true, let area else { return }
                // Pinch zooms time; Shift + pinch zooms time and rows / height together.
                let axes = Trackpad.pinchAxes(shift: trackpadShift || g.modifierFlags.contains(.shift))
                if axes.horizontal { parent.onPinch(step, true, g.location(in: area)) }
                if axes.vertical { parent.onPinch(step, false, g.location(in: area)) }
            default: parent.pinchOwner?.release(.uikit)
            }
        }

        private var lastScroll: CGPoint = .zero
        private var scrollLock = TrackpadScrollLock()
        /// Trackpad / mouse scroll (UI/Trackpad.swift): up / down or sideways, never diagonal;
        /// ⌘ swaps the axes (Command-swipe); ⌥ zooms time (Shift: time and rows / height).
        @objc func scroll(_ g: UIPanGestureRecognizer) {
            guard let v = g.view else { return }
            let t = g.translation(in: v)
            if g.state == .began { lastScroll = .zero; scrollLock.begin() }
            guard g.state == .changed else { return }
            let mods = g.modifierFlags
            if mods.contains(.command) { parent.onCommandScroll?() }
            if Trackpad.scrollZooms(mods) {
                let dy = t.y - lastScroll.y
                lastScroll = t
                let at = area.map { g.location(in: $0) } ?? t
                let axes = Trackpad.pinchAxes(shift: mods.contains(.shift))
                let f = Trackpad.scrollZoomFactor(dy: dy)
                if axes.horizontal { parent.onPinch(f, true, at) }
                if axes.vertical { parent.onPinch(f, false, at) }
                return
            }
            lastScroll = t
            let d = scrollLock.step(translation: t, command: mods.contains(.command))
            if d != .zero { parent.onPan(d.x, d.y) }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }

        /// On the window these see every touch: only fingers that land on the roll count.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let area, area.window != nil else { return false }
            return RollGestures.covers(area, touch.location(in: area))
        }

        /// A trackpad scroll or pinch (no touches) counts only with the pointer over the roll.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let area, area.window != nil else { return false }
            return RollGestures.covers(area, g.location(in: area))
        }
    }

    /// The point is on the roll and the roll is on screen there (not clipped away by its window).
    static func covers(_ area: UIView, _ p: CGPoint) -> Bool {
        guard !area.isHidden, area.alpha > 0.01, area.bounds.contains(p), let window = area.window else { return false }
        let inWindow = area.convert(p, to: window)
        var v: UIView? = area.superview
        while let s = v, s !== window {
            if s.clipsToBounds, !s.bounds.contains(s.convert(inWindow, from: window)) { return false }
            v = s.superview
        }
        return window.bounds.contains(inWindow)
    }
}


// MARK: - Velocity lane (CPTP's look: a Velocity tab, Draw / Ramp, 127 · 64 · 0, one red stem
// with a dot per note, white when selected)

struct VelocityLane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let region: Region
    let scrollBeats: Double
    let labelWidth: CGFloat
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var ramp = false
    @State private var rampStart: CGPoint? = nil
    @State private var rampNow: CGPoint? = nil
    /// Draw on a SELECTED note's stem with more than one note selected: Logic's group edit. The
    /// selected notes' velocities when the finger went down, and the grabbed note's.
    @State private var groupOrigin: [UUID: Int]? = nil
    @State private var groupGrab = 0
    @State private var drawStarted = false

    static let red = Color(red: 0.93, green: 0.16, blue: 0.20)
    static let redMuted = Color(red: 0.93, green: 0.16, blue: 0.20).opacity(0.35)
    private let pad: CGFloat = 8

    private var ppb: Double { session.editorPointsPerBeat }
    private func x(forSongBeat b: Double) -> CGFloat { CGFloat((b - scrollBeats) * ppb) }
    private func contentBeat(forX x: CGFloat) -> Double { scrollBeats + Double(x) / ppb - region.startBeats + region.offsetBeats }
    static func value(forY y: CGFloat, height h: CGFloat, pad: CGFloat) -> Int { Int((max(0, min(1, 1 - (y - pad) / (h - 2 * pad))) * 127).rounded()) }
    private func y(forValue v: Int, height h: CGFloat) -> CGFloat { pad + CGFloat(1 - Double(v) / 127) * (h - 2 * pad) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Text("Velocity").font(.system(size: 13, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                    .padding(.horizontal, 14).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Self.red.opacity(0.22)))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Self.red, lineWidth: 1.2))
                Spacer()
                laneTool("Draw", icon: "pencil", on: !ramp) { ramp = false }
                laneTool("Ramp", icon: "line.diagonal", on: ramp) { ramp = true }
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Hardware.surround)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    Text("127").frame(maxHeight: .infinity, alignment: .top)
                    Text("64").frame(maxHeight: .infinity, alignment: .center)
                    Text("0").frame(maxHeight: .infinity, alignment: .bottom)
                }
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
                .padding(.vertical, pad - 6)
                .frame(width: labelWidth - 8, alignment: .trailing).padding(.trailing, 8)
                GeometryReader { g in lane(size: g.size) }
            }
        }
        .background(Hardware.surround)
        .overlay(alignment: .top) { Rectangle().fill(Hardware.seam).frame(height: 1) }
    }

    private func laneTool(_ title: String, icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                Text(title).font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(on ? Self.red : Hardware.textPrimary)
            .padding(.horizontal, 12).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 5).fill(on ? Self.red.opacity(0.18) : Color.white.opacity(0.05)))
        }
        .buttonStyle(.plain)
    }

    private func lane(size: CGSize) -> some View {
        let h = size.height
        return Canvas { ctx, sz in
            // Beat / bar lines and the 64 line, like CPTP.
            let bpb = session.beatsPerBar
            var b = scrollBeats.rounded(.down)
            while b <= scrollBeats + Double(sz.width) / ppb {
                let xx = x(forSongBeat: b)
                let bar = abs(b / bpb - (b / bpb).rounded()) < 1e-6
                ctx.fill(Path(CGRect(x: xx, y: 0, width: 1, height: sz.height)), with: .color(Color.white.opacity(bar ? 0.14 : 0.06)))
                b += 1
            }
            ctx.fill(Path(CGRect(x: 0, y: y(forValue: 64, height: h), width: sz.width, height: 1)), with: .color(Color.white.opacity(0.08)))
            ctx.fill(Path(CGRect(x: 0, y: sz.height - 1, width: sz.width, height: 1)), with: .color(Color.white.opacity(0.14)))
            // One stem per note.
            for n in region.notes {
                let s = region.startBeats + n.startBeats - region.offsetBeats
                guard s >= region.startBeats, s < region.endBeats else { continue }
                let xx = x(forSongBeat: s)
                guard xx >= -6, xx <= sz.width + 6 else { continue }
                let top = y(forValue: n.velocity, height: h)
                let color = session.selectedNoteIDs.contains(n.id) ? Color.white : Self.red
                ctx.fill(Path(CGRect(x: xx - 1, y: top, width: 2, height: sz.height - 1 - top)), with: .color(color))
                ctx.fill(Path(ellipseIn: CGRect(x: xx - 5, y: top - 5, width: 10, height: 10)), with: .color(color))
            }
            if let a = rampStart, let c = rampNow {
                var p = Path(); p.move(to: a); p.addLine(to: c)
                ctx.stroke(p, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
            }
        }
        // The playhead: its own view, so the lane isn't redrawn every frame to move it.
        .overlay(TimelinePlayhead(position: clock.position, scrollBeats: scrollBeats, pointsPerBeat: ppb, lineWidth: 2, xShift: -1,
                              clampAtZero: true, color: Hardware.textPrimary.opacity(0.6)))
        .clipShape(Rectangle())
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                if ramp {
                    if rampStart == nil { rampStart = g.startLocation }
                    rampNow = g.location
                } else {
                    if !drawStarted {
                        drawStarted = true
                        // A selected note's stem under the finger, with others selected too: every
                        // selected note moves by the same amount, keeping their differences (Logic).
                        let at = contentBeat(forX: g.startLocation.x)
                        let sel = session.selectedNoteIDs
                        if sel.count > 1,
                           let hit = region.notes.filter({ sel.contains($0.id) && abs($0.startBeats - at) <= 8 / ppb })
                                                  .min(by: { abs($0.startBeats - at) < abs($1.startBeats - at) }) {
                            groupGrab = hit.velocity
                            groupOrigin = Dictionary(uniqueKeysWithValues: region.notes.filter { sel.contains($0.id) }.map { ($0.id, $0.velocity) })
                        }
                    }
                    if let origin = groupOrigin {
                        let delta = Self.value(forY: g.location.y, height: h, pad: pad) - groupGrab
                        session.offsetVelocities(regionID: region.id, trackID: track.id, from: origin, by: delta, commit: false)
                        return
                    }
                    // Draw: the note(s) under the finger take the height of the finger.
                    session.setVelocities(regionID: region.id, trackID: track.id, nearContentBeat: contentBeat(forX: g.location.x),
                                          tolerance: 8 / ppb, value: Self.value(forY: g.location.y, height: h, pad: pad), commit: false)
                }
            }
            .onEnded { g in
                if ramp, let a = rampStart {
                    session.rampVelocities(regionID: region.id, trackID: track.id,
                                           from: contentBeat(forX: a.x), Self.value(forY: a.y, height: h, pad: pad),
                                           to: contentBeat(forX: g.location.x), Self.value(forY: g.location.y, height: h, pad: pad))
                } else if let origin = groupOrigin {
                    let delta = Self.value(forY: g.location.y, height: h, pad: pad) - groupGrab
                    session.offsetVelocities(regionID: region.id, trackID: track.id, from: origin, by: delta, commit: true)
                } else {
                    session.setVelocities(regionID: region.id, trackID: track.id, nearContentBeat: contentBeat(forX: g.location.x),
                                          tolerance: 8 / ppb, value: Self.value(forY: g.location.y, height: h, pad: pad), commit: true)
                }
                rampStart = nil; rampNow = nil
                groupOrigin = nil; drawStarted = false
            })
    }
}


/// The piano roll's vertical scroll bar: the thumb is the visible rows out of all 128 notes;
/// drag it (or tap the track) to jump anywhere from the lowest note to the highest.
private struct RollScrollBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var scrollRows: Double
    let visibleRows: Double
    @State private var grabRows: Double? = nil

    var body: some View {
        GeometryReader { g in
            let h = g.size.height
            let frac = min(1, visibleRows / 128)
            let thumbH = max(28, h * frac)
            let travel = max(1, h - thumbH)
            let lowest = min(127, max(0, visibleRows - 1))
            let range = max(0.0001, 127 - lowest)
            let t = (127 - RollGeometry.clampedScrollRows(scrollRows, visibleRows: visibleRows)) / range   // 0 = top (highest notes)
            ZStack(alignment: .top) {
                Capsule().fill(Color.white.opacity(0.06)).frame(width: 6)
                Capsule().fill(Hardware.textPrimary.opacity(0.55)).frame(width: 6, height: thumbH)
                    .offset(y: travel * t)
            }
            .frame(width: 14, height: h)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    let y = min(max(0, d.location.y - thumbH / 2), travel)
                    scrollRows = RollGeometry.clampedScrollRows(127 - Double(y / travel) * range, visibleRows: visibleRows)
                })
        }
        .frame(width: 14)
        .accessibilityElement()
        .accessibilityLabel("Piano roll vertical scroll")
        .accessibilityAdjustableAction { dir in
            scrollRows = RollGeometry.clampedScrollRows(scrollRows + (dir == .increment ? 12 : -12), visibleRows: visibleRows)
        }
    }
}

/// Follow Playhead for the piano roll: pages the roll with the playhead while playing.
private struct RollFollower: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var scrollBeats: Double
    let visibleBeats: Double
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .onReceive(clock.position.$value) { t in
                guard session.followRoll, t.playing, session.rollFollowPause.following() else { return }
                if let to = Session.followScroll(scroll: scrollBeats, visible: visibleBeats, playhead: t.positionBeats) {
                    scrollBeats = to
                }
            }
    }
}


// MARK: - Alternate theme: the track's pan and volume beside the keys

struct AltRollChannel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    static let width: CGFloat = 96
    let trackID: UUID
    @ObservedObject var live: ChannelLive
    @EnvironmentObject var session: Session

    var body: some View {
        VStack(spacing: 8) {
            ColorKnob(value: Binding(get: { (live.pan + 1) / 2 }, set: { session.setPan(trackID, $0 * 2 - 1) }),
                      color: paletteWatch.control, size: 40, onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Pan") },
                      name: "Pan", format: { PanReadout.text($0 * 2 - 1) })
            HStack { Text("L"); Spacer(); Text("R") }
                .font(.system(size: 11, weight: .medium)).foregroundStyle(paletteWatch.textSecondary).frame(width: 64)
            AltFader(decibels: Binding(get: { live.faderDecibels }, set: { session.setFader(trackID, decibels: $0) }),
                     onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Volume") }, name: "Volume")
                .frame(maxHeight: .infinity)
            Text(live.faderDecibels <= -119 ? "-∞" : String(format: "%.1f", live.faderDecibels))
                .font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(paletteWatch.textPrimary)
        }
        .padding(.vertical, 10)
        .frame(width: AltRollChannel.width)
        .background(RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous).fill(paletteWatch.panel).padding(4))
    }
}
