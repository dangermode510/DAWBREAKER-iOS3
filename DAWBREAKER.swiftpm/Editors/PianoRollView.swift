// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - DAWBREAKER's piano roll
//
// The Editor pane (E) for a MIDI track. It edits the notes of one region (the selected one,
// else the one under the playhead), or of every picked clip on the track at once when two or
// more are picked (Model/RollJoin.swift), straight in the project, through the session's edit
// funnel, so Undo, autosave and the engine all see every change. Scale highlighting and
// Scale Lock read the project's key; ghost notes are the other regions on this track and the
// other MIDI tracks (each in its colour; hold or right-click Ghost to pick the tracks), drawn
// faint and never editable from here.
//
//   Pointer (primary): drag a note to move it (or the selection; Shift-drag copies when Shift
//   is still down at the release); dragged up or down, the moved notes (a chord too) play
//   again at each new pitch. Drag its tail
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
    /// Where the roll is scrolled. A box the roll itself never watches: a scroll step redraws only
    /// the keyboard, the grid, the scroll bar and the velocity lane (each in its own Watching),
    /// never the header or the rest of the roll, so a two-finger scroll stays light.
    @State private var scroll = RollScroll()
    private var scrollBeats: Double { get { scroll.beats } nonmutating set { scroll.beats = newValue } }
    /// The top row index from the bottom (pitch 0 = row 0).
    private var scrollRows: Double { get { scroll.rows } nonmutating set { scroll.rows = newValue } }
    /// Two or more fingers are on the keyboard / grid: a scroll or zoom, so one-finger edits stand aside.
    @State private var twoFingers = false
    /// Trackpad pinch: the last scale (each change applies only its own step), where the
    /// pointer is (the zoom's anchor), and who owns the pinch (never zoomed twice).
    @State private var trackpadScale: CGFloat? = nil
    @State private var pointer = PointerSpot()
    @State private var pinchOwner = PinchOwner()
    /// The menu's Velocity…: a quick slider for the selected notes.
    @State private var showVelocity = false
    @State private var menuVelocity = 100.0
    /// The notes' velocities when Velocity… opened: with more than one note the slider moves them
    /// all by the same amount from there (relative edit), so their differences stay.
    @State private var menuOrigin: [UUID: Int] = [:]
    @State private var menuStart = 100
    private var velocity: Int { session.noteVelocity }
    private let keyWidth: CGFloat = 64
    private let rulerHeight: CGFloat = 24

    /// The song position the roll last picked its region at. Kept in step with the playhead only
    /// when the region under it changes, so the roll redraws when it should show another region,
    /// not on every display frame.
    @State private var regionBeat = 0.0
    /// The grid's width, for the zoom keys (they zoom around the playhead or the middle).
    @State private var gridWidth: CGFloat = 0

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        let _ = session.structureVersion
        let track = session.project.track(trackID)
        let region = session.editingRegion(for: trackID, atBeat: regionBeat)
        VStack(spacing: 0) {
            header(track: track, region: region)
            if let region, let track {
                GeometryReader { geo in
                    // No pan / volume column here: the keys start at the left edge (the track's
                    // fader and pan are in the mixer, the Fader dock and the track header).
                    HStack(spacing: 0) {
                        RollWatching(scroll: scroll, zoom: session.rollZoom) {
                            KeyboardColumn(width: keyWidth, rowHeight: session.editorRowHeight, scrollRows: scrollRows, mask: session.project.key.highlightMask,
                                           root: session.project.key.root, height: geo.size.height - rulerHeight, twoFingers: twoFingers)
                                .padding(.top, rulerHeight)
                        }
                        RollWatching(scroll: scroll, zoom: session.rollZoom) {
                            NoteGrid(track: track, region: region, scrollBeats: scrollBeats, scrollRows: scrollRows,
                                     ppb: session.editorPointsPerBeat, rowH: session.editorRowHeight, velocity: velocity,
                                     snapStep: snapStep, lineStep: lineStep, rulerHeight: rulerHeight,
                                     size: CGSize(width: geo.size.width - keyWidth, height: geo.size.height), twoFingers: twoFingers,
                                     // A drag-select at an edge moves the view the other way from a hand scroll.
                                     edgeScroll: { dx, dy in
                                         if dx != 0 { session.rollFollowPause.scrolled() }   // Follow holds off while it moves
                                         pan(dx: -dx, dy: -dy, geo)
                                     })
                                // Vertical scroll bar: the whole MIDI range, lowest note to highest.
                                .overlay(alignment: .trailing) {
                                    RollScrollBar(scrollRows: scroll.rowsBinding, visibleRows: visibleRows(geo))
                                        .padding(.top, rulerHeight)
                                }
                        }
                        .background(RollFollower(scrollBeats: scroll.beatsBinding, width: Double(geo.size.width - keyWidth)))
                            // Right-click / long-press in the note editor: Quantize, Velocity,
                            // Transpose, Nudge (the selected notes, or all of them if none is).
                            .dawContextMenu { rollMenu(track: track, region: region) }
                            .popover(isPresented: $showVelocity) { velocityPopover(track: track, region: region).paletteScene() }
                            .onContinuousHover(coordinateSpace: .global) { phase in
                                if case .active(let p) = phase { session.pointerWindow = .pianoRoll; session.pointerPoint = p }
                                else { session.pointerLeft(.pianoRoll) }
                            }
                    }
                    // ⌘S: Strum & Expression opens in its own floating window over the workspace
                    // (Editors/NoteExpressionWindow.swift). The roll going away puts the notes back.
                    .onDisappear {
                        if session.expressionOpen { session.cancelExpression() }
                        if session.quickQuantizeOpen { session.cancelQuickQuantize() }
                    }
                    // Two fingers anywhere on the keyboard or the grid: scroll (up / down through the
                    // pitches, sideways through time) or pinch zoom, never both at once. The keyboard
                    // and the grid read the same scrollRows / row height, so they move together.
                    // Pinch: zoom around the fingers (like the Tracks area), so the notes under
                    // them stay under them; the grid and Line / Cell snap follow the zoom.
                    .overlay(RollGestures(onPinch: { scale, horizontal, anchor in
                        zoom(scale, horizontal: horizontal, at: anchor, geo)
                    }, onPan: { dx, dy in pan(dx: Double(dx), dy: Double(dy), geo)
                    }, onTouchHold: { p in session.showTouchToolBubble(.pianoRoll, at: p) },
                       onTwoFingers: { on in twoFingers = on }, pinchOwner: pinchOwner,
                       onOptionScroll: { session.optionScrolled() }))
                    // Trackpad / touchpad pinch (no fingers on the screen): spread to zoom in,
                    // pinch to zoom out, around the pointer; ⇧ zooms time and rows together. The same path as
                    // the Tracks area; finger pinches stay with RollGestures.
                    .simultaneousGesture(
                        MagnificationGesture()
                            .onChanged { value in
                                let last = trackpadScale ?? 1
                                trackpadScale = value
                                guard !twoFingers, pinchOwner.claim(.swiftUI) else { return }
                                let anchor = pointer.at ?? CGPoint(x: keyWidth + (geo.size.width - keyWidth) / 2, y: geo.size.height / 2)
                                let step = Double(value / max(last, 0.0001))
                                zoom(step, horizontal: true, at: anchor, geo)
                                if Trackpad.pinchAxes(shift: session.shiftHeld).vertical { zoom(step, horizontal: false, at: anchor, geo) }
                            }
                            .onEnded { _ in trackpadScale = nil; pinchOwner.release(.swiftUI) })
                    .onContinuousHover { pointer.follow($0) }
                    .onAppear { gridWidth = geo.size.width - keyWidth }
                    .onChange(of: geo.size.width) { w in gridWidth = w - keyWidth }
                }
                .background(Hardware.glass)
                // Always there; folded (its fold arrow) only its top row shows, the notes take the rest.
                RollWatching(scroll: scroll, zoom: session.rollZoom) { VelocityLane(track: track, region: region, scrollBeats: scrollBeats, ppb: session.editorPointsPerBeat, labelWidth: keyWidth) }
                    .frame(height: VelocityLane.height(folded: session.velocityLaneFolded))
            } else {
                VStack(spacing: 10) {
                    Text("PIANO ROLL").font(.system(size: 24, weight: .black, design: .monospaced)).kerning(3).foregroundStyle(Hardware.textPrimary)
                    Text("No MIDI region on this track yet. Tap MIDI REGION in the Tracks Area, or arm record (R) and play.")
                        .font(.system(size: 12)).foregroundStyle(Hardware.textSecondary).multilineTextAlignment(.center).frame(maxWidth: 480)
                    Button { session.addMidiRegion(trackID: trackID, atBeat: clock.transport.positionBeats) } label: {
                        Text("ADD MIDI REGION AT PLAYHEAD").font(Hardware.label(10)).kerning(1).foregroundStyle(Hardware.onAccent)
                            .padding(.horizontal, 14).frame(height: 30).background(RoundedRectangle(cornerRadius: 4).fill(Hardware.accent))
                    }.buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Hardware.surround)
            }
        }
        // Library drops (plug-ins, sounds, sample folders): onto this track at the beat under
        // the finger (left of the grid = the grid's first beat).
        .libraryDrop(trackID: trackID) { p in
            scrollBeats + Double(max(0, p.x - keyWidth)) / session.editorPointsPerBeat
        }
        .onAppear {
            regionBeat = clock.transport.positionBeats
            arrive(session.editingRegion(for: trackID, atBeat: regionBeat))
        }
        .onReceive(clock.position.$value) { t in
            let beat = t.positionBeats
            if session.editingRegionID(for: trackID, atBeat: beat) != session.editingRegionID(for: trackID, atBeat: regionBeat) {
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

    /// Header keys that act on "the region" pick it first; the joined clips are already picked.
    private func pick(_ region: Region) {
        if region.id != RollJoin.id { session.selectedRegionID = region.id }
    }

    /// Zoom time (`horizontal`) or the rows by `scale`, keeping the beat / pitch under `p`
    /// (points in the keyboard + grid area) where it is.
    private func zoom(_ scale: Double, horizontal: Bool, at p: CGPoint, _ geo: GeometryProxy) {
        ScrollMotion.moved(.pianoRoll)
        if horizontal {
            let gx = Double(min(max(p.x - keyWidth, 0), max(0, geo.size.width - keyWidth)))
            let old = session.editorPointsPerBeat
            let new = min(PianoRollView.maxPointsPerBeat, max(PianoRollView.minPointsPerBeat, old * scale))
            session.editorPointsPerBeat = new
            // Around the fingers and nothing else: the notes under them stay under them at every
            // zoom (2026-11-06; it used to slide to keep the playhead in).
            scrollBeats = ZoomAnchor.scroll(scroll: scrollBeats, anchor: gx, oldScale: old, newScale: new)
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

    /// The zoom keys: around the playhead when it is on screen, else the middle of the grid
    /// (`ZoomKeyAnchor`), so the notes you are looking at stay where they are.
    private func zoomKey(_ factor: Double) {
        let old = session.editorPointsPerBeat
        let new = min(PianoRollView.maxPointsPerBeat, max(PianoRollView.minPointsPerBeat, old * factor))
        guard new != old else { return }
        scrollBeats = ZoomKeyAnchor.scroll(scrollBeats, old: old, new: new, width: Double(max(gridWidth, 1)),
                                           playhead: clock.transport.positionBeats)
        session.editorPointsPerBeat = new
    }

    /// Zoom range: out as far as the Tracks area goes (so Line snap reaches Bar), in to 1/128 beat.
    static let minPointsPerBeat = 2.0, maxPointsPerBeat = 2400.0

    /// Scroll to a region's start and just above its highest note (C5 area when it is empty).
    private func arrive(_ region: Region?) {
        if let region { scrollBeats = max(0, region.startBeats) }
        if let top = region?.notes.map(\.pitch).max() { scrollRows = Double(min(127, top + 6)) } else { scrollRows = 72 }
    }

    /// Quantize / Nudge step: the snap, or the grid line when the snap is off.
    private var commandStep: Double { session.rollCommandStep }

    /// The ⌘S window's subtitle: which notes it shapes.
    @ViewBuilder private func rollMenu(track: Track, region: Region) -> some View {
        let scope = session.selectedNoteIDs.isEmpty ? "All Notes" : "\(session.selectedNoteIDs.count) Selected"
        Text(scope)
        Button { session.quantizeNotes(regionID: region.id, trackID: track.id, step: commandStep) } label: {
            Label("Quantize to \(ZoomGrid.label(commandStep, beatsPerBar: session.beatsPerBar))", systemImage: "square.grid.3x3")
        }
        Button { session.openQuickQuantize(regionID: region.id, trackID: track.id) } label: {
            Label("Quick Quantize…  ⌘Q", systemImage: "square.grid.3x3.topleft.filled")
        }
        // The region's own Quantize grid and playback rows (same items as the clip menu; with
        // several clips picked they set every picked clip).
        if let region = session.rollClipForCommands(region, trackID: track.id) { RegionParameterMenuItems(region: region, trackID: track.id) }
        Divider()
        Button { session.fitToScale(regionID: region.id, trackID: track.id) } label: {
            Label("Fit to Scale (\(session.project.key.label))", systemImage: "music.note.list")
        }
        Button { session.openExpression(regionID: region.id, trackID: track.id) } label: {
            Label("Strum & Expression…  ⌘S", systemImage: "guitars")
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
            // Shift-← / Shift-→ nudge by the same step (Model/Session+KeyFocus.swift).
            let step = session.rollNudgeStep
            Button("Left \(ZoomGrid.label(step, beatsPerBar: session.beatsPerBar))") { session.nudgeNotes(regionID: region.id, trackID: track.id, by: -step) }
            Button("Right \(ZoomGrid.label(step, beatsPerBar: session.beatsPerBar))") { session.nudgeNotes(regionID: region.id, trackID: track.id, by: step) }
            Menu {
                ForEach(NudgeValue.allCases, id: \.self) { v in
                    Button { session.setNudgeValue(v) } label: {
                        if v == session.nudgeValue { Label(v.label, systemImage: "checkmark") } else { Text(v.label) }
                    }
                }
            } label: { Label("Set Nudge Value", systemImage: "ruler") }
        } label: { Label("Nudge", systemImage: "arrow.left.and.right") }
        if region.isMIDITakeFolder {
            // A MIDI take folder (cycle passes): the roll edits the take that plays.
            Menu {
                TakeFolderMenuItems(region: region, trackID: track.id)
            } label: { Label("Take Folder (\(region.activeTake + 1) of \(region.takeCount))", systemImage: "square.stack") }
        }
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
            Text(velocityScope(region) + (menuOrigin.count > 1 ? ", moved together" : ""))
                .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
        }
        .padding(18)
        .frame(width: 300)
        .background(Hardware.popover.ignoresSafeArea())
    }

    /// Which notes Velocity… sets: the selected ones, else every note shown.
    private func velocityScope(_ region: Region) -> String {
        if !session.selectedNoteIDs.isEmpty { return "\(session.selectedNoteIDs.count) selected notes" }
        return region.id == RollJoin.id ? "All notes in the picked clips" : "All notes in the region"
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

    /// Moves the view the way a hand scroll of (dx, dy) points does (content follows the fingers),
    /// never before bar 1 nor past the lowest / highest note.
    private func pan(dx: Double, dy: Double, _ geo: GeometryProxy) {
        ScrollMotion.moved(.pianoRoll)
        if abs(dx) > 2, clock.transport.playing { session.rollFollowPause.scrolled() }   // scrolling pauses Follow for a moment
        scrollBeats = max(0, scrollBeats - dx / session.editorPointsPerBeat)
        scrollRows = RollGeometry.clampedScrollRows(scrollRows + dy / session.editorRowHeight, visibleRows: visibleRows(geo))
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

    /// Every key of the Classic header is here too (2026-11-04): Follow, zoom − / +, delete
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
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1) }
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
                ForEach(NoteVelocity.menu, id: \.self) { v in
                    Button { session.noteVelocity = v } label: {
                        if session.noteVelocity == v { MenuCheckedLabel("New notes: \(MIDIValueDisplay.current.text(v))") } else { Text("New notes: \(MIDIValueDisplay.current.text(v))") }
                    }
                }
            } label: {
                altChip("Velocity", width: 112, lit: false)
            }
            .accessibilityLabel("New note velocity")
            // Line / Cell follow the zoom: only this menu watches it (Session.rollZoom).
            Watching(session.rollZoom) {
                Menu {
                    SnapMenuItems(selection: $session.editorSnap, includeMain: true) { $0.readout(beatsPerBar: session.beatsPerBar, lineBeats: lineStep) }
                } label: { altChip(altSnapLabel, width: 92) }
                .accessibilityLabel("Snap")
            }
            AltKeyMenu(face: false)
                .font(.system(size: 13))
            Spacer(minLength: 4)
            altToggle("Scale Lock", icon: key.scaleLock ? "lock.fill" : "lock.open", on: key.scaleLock) { session.setKey(scaleLock: !key.scaleLock) }
                .accessibilityHint("Snaps notes to the key and highlights the scale")
            if let region {
                altIcon("music.note.list", on: false, name: "Fit to Scale") {
                    pick(region); session.fitToScale(regionID: region.id, trackID: trackID)
                }
            }
            altToggle("Ghost", icon: "square.on.square.dashed", on: session.ghostNotesOn) { session.ghostNotesOn.toggle() }
                .accessibilityLabel("Ghost notes")
                .accessibilityHint("Two-finger tap or right-click to tick which tracks show")
                .dawContextMenu { GhostTracksMenu(editingTrackID: trackID) }
            altIcon("arrow.right.to.line", on: session.followRoll, name: "Follow playhead") { session.followRoll.toggle() }
            // New-note velocity (the Classic header's VEL slider).
            HStack(spacing: 4) {
                Text("Vel").font(.system(size: 12, weight: .medium)).foregroundStyle(Hardware.textSecondary)
                AltHSlider(value: Double(session.noteVelocity - 1) / 126,
                           onChange: { session.noteVelocity = max(1, min(127, Int(($0 * 126).rounded()) + 1)) },
                           fill: VelocityLane.red, defaultValue: Double(NoteVelocity.newNotes - 1) / 126, thumb: 14, name: "New note velocity",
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
            .shellKeyPress()
            .accessibilityLabel("Musical typing")
            .accessibilityValue(session.editorTypingOn ? "On" : "Off")
            altIcon("minus.magnifyingglass", on: false, name: "Zoom out") { zoomKey(1 / 1.25) }
            altIcon("plus.magnifyingglass", on: false, name: "Zoom in") { zoomKey(1.25) }
            if let region {
                altIcon("trash", on: false, name: "Delete selected notes") {
                    pick(region); session.deleteSelectedNotes(trackID: trackID)
                }
            }
        }
        .padding(.horizontal, 10).frame(height: 46)
    }

    private func altIcon(_ icon: String, on: Bool, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            AltKeyFace(lit: on, width: 36, height: 32) { Image(systemName: icon).font(.system(size: 14, weight: .semibold)) }
        }
        .shellKeyPress()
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
                        if isCmd { Text("⌘").font(.system(size: ShellType.floor, weight: .bold)).foregroundStyle(Hardware.textSecondary).padding(2) }
                    }
                }
                .shellKeyPress()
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
        .shellKeyPress()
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
            if let region {
                toggle("FIT TO SCALE", on: false, tint: Hardware.accent) {
                    pick(region); session.fitToScale(regionID: region.id, trackID: trackID)
                }
            }
            // Two-finger tap or right-click GHOST: tick which tracks' notes show (Editors/GhostTracksMenu.swift).
            toggle("GHOST", on: session.ghostNotesOn, tint: Hardware.capBlue) { session.ghostNotesOn.toggle() }
                .accessibilityHint("Two-finger tap or right-click to tick which tracks show")
                .dawContextMenu { GhostTracksMenu(editingTrackID: trackID) }
            toggle("TYPING", on: session.editorTypingOn, tint: Hardware.capGreen) { session.editorTypingOn.toggle() }
            toggle("FOLLOW", on: session.followRoll, tint: Hardware.accent) { session.followRoll.toggle() }
            Spacer(minLength: 8)
            rollTools
            Spacer(minLength: 8)
            // Line / Cell follow the zoom: only this menu watches it (Session.rollZoom).
            Watching(session.rollZoom) {
                Menu {
                    SnapMenuItems(selection: $session.editorSnap, includeMain: true) { $0.readout(beatsPerBar: session.beatsPerBar, lineBeats: lineStep) }
                } label: {
                    VStack(spacing: 0) {
                        Text("Snap").font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                        Text(snapLabel).font(.system(size: 12, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                    }
                }
            }
            HStack(spacing: 4) {
                EngravedLabel(text: "VEL", size: 8, color: Hardware.textSecondary)
                Slider(value: Binding(get: { Double(session.noteVelocity) }, set: { session.noteVelocity = Int($0) }), in: 1...127).frame(width: 80).tint(Hardware.accent)
                Text(MIDIValueDisplay.current.text(velocity)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Hardware.textPrimary).lineLimit(1).frame(width: 40)
            }
            HStack(spacing: 2) {
                small("minus.magnifyingglass") { zoomKey(1 / 1.25) }
                small("plus.magnifyingglass") { zoomKey(1.25) }
            }
            if let region {
                small("trash") { pick(region); session.deleteSelectedNotes(trackID: trackID) }
            }
        }
        .padding(.horizontal, 10).frame(height: 40)
        .background(Hardware.surround)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1) }
    }

    /// The piano roll's tools, in the header: tap one to make it the pointer (the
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
                    .foregroundStyle(on ? Hardware.onAccent : Hardware.textPrimary)
                    .padding(.horizontal, 10).frame(minWidth: 44, minHeight: 32)
                    .background(RoundedRectangle(cornerRadius: 5).fill(on ? Hardware.accent : Hardware.wash(0.06)))
                    .overlay(alignment: .topTrailing) {
                        if isCmd { Text("⌘").font(.system(size: ShellType.floor, weight: .bold)).foregroundStyle(on ? Hardware.onAccent : Hardware.textSecondary).padding(2) }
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
        .background(RoundedRectangle(cornerRadius: 7).fill(Hardware.shade(0.35)))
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

    /// The grid line the roll draws at its zoom, and the snap in beats (Session+Notes.swift, so
    /// ⌘Q and the ⌘S window use the same snap).
    private var lineStep: Double { session.rollLineBeats }
    private var snapStep: Double { session.rollSnapBeats }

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

/// Redraws its content when the roll scrolls or zooms (and only then): the keyboard, the grid
/// and the velocity lane sit in one each, the roll itself watches neither.
private struct RollWatching<Content: View>: View {
    @ObservedObject var scroll: RollScroll
    @ObservedObject var zoom: RollZoom
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/// The piano roll's scroll (Editors/PianoRollView.swift). Only the parts that move with it watch it.
final class RollScroll: ObservableObject {
    @Published var beats = 0.0
    @Published var rows = 36.0
    var beatsBinding: Binding<Double> { Binding(get: { self.beats }, set: { if $0 != self.beats { self.beats = $0 } }) }
    var rowsBinding: Binding<Double> { Binding(get: { self.rows }, set: { if $0 != self.rows { self.rows = $0 } }) }
}

/// The piano roll's vertical scroll bar: the thumb is the visible rows out of all 128 notes;
/// drag it (or tap the track) to jump anywhere from the lowest note to the highest.
private struct RollScrollBar: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var scrollRows: Double
    let visibleRows: Double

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
                Capsule().fill(Hardware.wash(0.06)).frame(width: 6)
                Capsule().fill(Hardware.textPrimary.opacity(0.55)).frame(width: 6, height: thumbH)
                    .offset(y: travel * t)
            }
            .frame(width: 14, height: h)
            .contentShape(Rectangle())
            // Trackpad / mouse: the hand (the bar pans the rows; Intelligent Cursor).
            .cursorZone(.hand, level: CursorLevel.border)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    guard pressGate.admit(d.startLocation) else { return }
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
    /// The grid's width (points): the beats on screen are worked out at each use, so a zoom
    /// never needs the roll to redraw this.
    let width: Double
    @EnvironmentObject var session: Session
    private var visibleBeats: Double { width / session.editorPointsPerBeat }
    @EnvironmentObject var clock: DisplayClock
    @State private var catcher = PlayheadCatch()

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        Color.clear
            .allowsHitTesting(false)
            .onReceive(clock.position.$value) { t in
                if let to = catcher.scroll(for: t, on: session.followRoll, paused: !session.rollFollowPause.following(),
                                           scroll: scrollBeats, visible: visibleBeats) {
                    scrollBeats = to
                }
            }
            // Turning Follow on brings the playhead into view straight away, playing or not.
            .onChange(of: session.followRoll) { on in
                guard on, let to = Session.followScroll(scroll: scrollBeats, visible: visibleBeats,
                                                        playhead: clock.transport.positionBeats) else { return }
                scrollBeats = to
            }
    }
}
