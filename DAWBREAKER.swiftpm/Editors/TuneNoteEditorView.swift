// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The NOTES page (TUNE, PITCHLINE): the track's audio as notes on a piano roll
//
// Opened with NOTES on TUNE's or PITCHLINE's window bar (FACE goes back to the plug-in's own
// face, which this page never changes). The audio regions of the track it sits on are drawn along the song's bars; each
// note the voice sang is a soft blob on its pitch row, as thick as it is loud, with the pitch
// line it actually followed drawn through it (scoops, drift and vibrato). A note moved off its
// pitch or time leaves a faint outline where it was.
//
//   Tools      SELECT         tap a note to pick it, drag a box round several; nothing changes
//              PITCH · TIME   drag a note up / down for pitch (snapped to semitones, or the key's
//                             scale, while SNAP is on), sideways to move it in time; drag either
//                             edge to make it longer or shorter. Double-tap: onto the nearest note.
//              TIME           sideways only: drag the middle to move, an edge to stretch (the
//                             neighbours give or take the time). Double-tap: back to its own time.
//              DRIFT          drag a note up for more of its slow wander, down to straighten it.
//                             Double-tap: dead straight ⇄ as sung.
//              VIBRATO        up for deeper vibrato, down to flatten it. Double-tap: none ⇄ as sung.
//              FORMANT        up for a smaller, brighter voice, down for a bigger, darker one.
//                             Double-tap: back to the singer's own.
//              LEVEL          up louder, down quieter. Double-tap: back to 0 dB.
//              SPLIT          tap a note where it should be cut in two
//              Every tool but SELECT and SPLIT drags a box on empty space; a tap on empty space
//              lets the notes go. Shift adds to the pick.
//   HUD        The picked notes' own controls float just under them (Editors/NoteHUD.swift):
//              pitch to the cent, fine cents, drift (start and end too), vibrato, level, formant,
//              length, time, semitone steps,
//              To note, Straight, No vibrato, Join, Split, Reset.
//   Keys       UNDO · REDO · SNAP · CORRECT (centre and straighten, by amounts) · QUANTIZE (to
//              the grid) · A/B (hear the recording as it was) · DETECT AGAIN (the whole track).
//   Keyboard   (the page touched last) ↑ ↓ a semitone (the next snap step), ⇧ an octave, ⌥ 10
//              cents; ← → the note before / after (⇧ adds it); ⌥ ← → nudges 10 ms; ⌘A every note.
//   Hot spots  zoomed in, a picked or pointed-at note shows six spots on its block (SELECT and
//              PITCH · TIME): drift in and out at the top corners, Fine pitch top middle, Level
//              bottom left, Vibrato bottom middle, Formant bottom right; drag one up or down.
//   Menu       right-click (Control-click, two-finger tap) on notes: To Note, the Reset items
//              (original pitch, drift, vibrato, formant, gain, timing, all), Split at Playhead,
//              Join, Create MIDI Track from Flex Pitch Data.
// PITCHLINE's NOTES page wears PITCHLINE's crimson; TUNE's keeps the shell's accent. The audio
// editor's Flex Pitch (Model/FlexPitch.swift) shows this editor for the track itself
// (`init(trackID:)`), starting where the waveform view was.
//
// Two fingers (or the trackpad) scroll; pinch zooms time sideways and the rows up and down.
// Drags change the screen live and commit one undo step when the finger lifts; the engine then
// renders the edited clip in the background (Engine/NoteTuneCache.swift).

/// A note on screen: which clip it belongs to and which note.
struct NoteRef: Hashable {
    let clipID: UUID
    let noteID: UUID
}

enum NoteTool: String, CaseIterable, Identifiable {
    case select = "SELECT", main = "PITCH · TIME", time = "TIME", drift = "DRIFT", vibrato = "VIBRATO", formant = "FORMANT",
         level = "LEVEL", split = "SPLIT"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .main: return "arrow.up.and.down.and.arrow.left.and.right"
        case .time: return "arrow.left.and.right"
        case .drift: return "point.topleft.down.to.point.bottomright.curvepath"
        case .vibrato: return "water.waves"
        case .formant: return "person.wave.2"
        case .level: return "speaker.wave.2"
        case .split: return "scissors"
        }
    }
}

enum NoteSnap: String, CaseIterable, Identifiable {
    case off = "OFF", semitone = "SEMITONE", scale = "SCALE"
    var id: String { rawValue }
}

/// Whose notes the editor shows: a TUNE or PITCHLINE instance's track (its NOTES page), or an
/// audio track straight from the audio editor (Flex Pitch).
enum NoteEditorSource: Equatable {
    case plugin(UUID)
    case track(UUID)
}

private struct FloatingWindowShieldKey: EnvironmentKey { static let defaultValue: UUID? = nil }
extension EnvironmentValues {
    /// The gesture shield of the floating window a view is drawn in (its two-finger scrolls pass it).
    var floatingWindowShield: UUID? {
        get { self[FloatingWindowShieldKey.self] }
        set { self[FloatingWindowShieldKey.self] = newValue }
    }
}

struct TuneNoteEditorView: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    let source: NoteEditorSource

    init(instanceID: UUID) { source = .plugin(instanceID) }
    /// Flex Pitch: the track's own notes, in the audio editor.
    init(trackID: UUID) { source = .track(trackID) }
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.floatingWindowShield) private var shieldID

    @State private var tool: NoteTool = .main
    @State private var snap: NoteSnap = .semitone
    @State private var selection: Set<NoteRef> = []
    @State private var pointsPerBeat: Double = 60
    @State private var rowHeight: Double = 14
    @State private var scrollBeats: Double = 0
    /// The pitch at the top row.
    @State private var topPitch: Double = 76
    @State private var placed = false
    @State private var drag: NoteDrag? = nil
    @State private var marquee: CGRect? = nil
    @State private var lastTap: (ref: NoteRef, at: Date)? = nil
    @State private var correctOpen = false
    @State private var correctCentre: Double = 1
    @State private var correctStraighten: Double = 0.5
    @State private var quantizeOpen = false
    @State private var quantizeGrid: Double = 0.25
    @State private var quantizeStrength: Double = 1
    /// A HUD ring turn in progress: the values the selected notes had when it began.
    @State private var hudStart: [NoteRef: TunedNote] = [:]
    /// ✕ hid the HUD (it comes back with the next pick); More widened it.
    @State private var hudHidden = false
    @State private var hudMore = false
    /// The HUD's unscaled height; reserve its full expanded width even when closed.
    @State private var hudHeight: CGFloat = 150
    /// The arrow keys and ⌘A while this page was touched last (Session.noteKeys).
    @State private var keys = NoteKeyRoute()
    /// The notes' area (for bringing a note into view from the keyboard).
    @State private var gridSize: CGSize = .zero
    /// Two fingers are scrolling or zooming: the first finger's edit is taken back.
    @State private var twoFingers = false
    /// Clips this page already asked to detect (asked once each while it is open).
    @State private var asked: Set<UUID> = []
    /// The clips' loudness, for the notes' bodies (worked out once, not on every frame).
    @State private var loudness = NoteLoudnessCache()
    /// The note under the pointer (its hot spots show while zoomed in).
    @State private var hover: NoteRef? = nil

    static let keyboardWidth: CGFloat = 46
    static let rulerHeight: CGFloat = 18
    static let lowestPitch = 24.0, highestPitch = 96.0

    private var channel: Track? {
        switch source {
        case .plugin(let id): return session.noteTuneChannel(id)
        case .track(let id): return session.project.track(id)
        }
    }

    private var isPitchLine: Bool {
        if case .plugin(let id) = source { return session.isPitchLine(id) }
        return false
    }
    private var isFlex: Bool {
        if case .track = source { return true }
        return false
    }

    /// PITCHLINE's crimson on its own NOTES page; the shell's accent on TUNE's and Flex Pitch.
    private var accent: Color { isPitchLine ? FaceAccent.pitchLine.color(paletteWatch) : paletteWatch.accent }
    /// Writing on an accent fill.
    private var accentInk: Color { isPitchLine ? Color.white : paletteWatch.accentInk }
    private var ink: Color { paletteWatch.textPrimary }
    private var inkSoft: Color { paletteWatch.textSecondary }

    var body: some View { Watching(session.gesture) { page } }

    private var page: some View {
        let _ = session.structureVersion
        return VStack(spacing: 0) {
            toolbar
            if let channel, channel.kind == .audio || !session.noteTuneRegions(channel.id).isEmpty {
                let regions = session.noteTuneRegions(channel.id)
                if regions.isEmpty {
                    message("NO AUDIO ON \(channel.name.uppercased()) YET",
                            "Record or drop audio on this track; its notes appear here.")
                } else {
                    roll(channel: channel, regions: regions)
                }
            } else if isFlex {
                message("FLEX PITCH WORKS ON AUDIO TRACKS",
                        "Select an audio track and open its editor to see and edit the notes of its recordings.")
            } else {
                message("NOTES WORK ON AUDIO TRACKS",
                        "Put PITCHLINE or TUNE on an audio track to see and edit the notes of its recordings.")
            }
        }
        .background(paletteWatch.panel)
        .onAppear { detectMissing(); takeKeys() }
        .onDisappear {
            if session.noteKeys === keys { session.noteKeys = nil }
            // Flex Pitch off: the waveform comes back where the notes were.
            if isFlex && placed { session.audioEditor.scrollBeats = scrollBeats }
        }
        .onChange(of: selection) { _ in hudHidden = false }
        .onChange(of: session.structureVersion) { _ in detectMissing() }
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 8) {
            Spacer()
            Text(title).font(Hardware.label(12)).foregroundStyle(ink)
            Text(detail).font(.system(size: 11)).foregroundStyle(inkSoft).multilineTextAlignment(.center)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
    }

    private func detectMissing() {
        guard let channel else { return }
        for id in session.noteTuneUndetected(channel.id) where !asked.contains(id) {
            asked.insert(id)
            session.detectNotes(clipID: id)
        }
    }

    // MARK: Toolbar

    private var snapMenu: some View {
        Menu {
            ForEach(NoteSnap.allCases) { s in
                Button { snap = s } label: {
                    if snap == s { Label(s.rawValue, systemImage: "checkmark") } else { Text(s.rawValue) }
                }
            }
        } label: {
            keyFace("SNAP \(snap.rawValue)", icon: "magnet", on: snap != .off)
        }
        .accessibilityLabel("Pitch snap: \(snap.rawValue)")
    }

    private var toolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                key("", icon: "arrow.uturn.backward", on: false, label: "Undo") { session.undo() }
                key("", icon: "arrow.uturn.forward", on: false, label: "Redo") { session.redo() }
                divider
                ForEach(NoteTool.allCases) { t in
                    key(t.rawValue, icon: t.symbol, on: tool == t, label: "\(t.rawValue) tool") { tool = t }
                }
                divider
                snapMenu
                key("CORRECT", icon: "tuningfork", on: correctOpen, label: "Correct the pitch of the selected notes") {
                    // The panel drops down under the toolbar and slides back up (UI/Motion.swift).
                    Motion.run(.folder) { correctOpen.toggle(); if correctOpen { quantizeOpen = false } }
                }
                key("QUANTIZE", icon: "metronome", on: quantizeOpen, label: "Quantize the selected notes' timing") {
                    Motion.run(.folder) { quantizeOpen.toggle(); if quantizeOpen { correctOpen = false } }
                }
                divider
                if let channel {
                    let bypassed = session.noteTuneBypassed(trackID: channel.id)
                    key(bypassed ? "A · ORIGINAL" : "B · EDITED", icon: "a.square", on: bypassed,
                        label: bypassed ? "Hearing the recording as it was. Tap to hear the edits" : "Hearing the edits. Tap to hear the recording as it was") {
                        session.setNoteTuneBypass(trackID: channel.id, !bypassed)
                    }
                    key("DETECT AGAIN", icon: "waveform.badge.magnifyingglass", on: false, label: "Find the notes again (edits are cleared)") {
                        detectAgain()
                    }
                }
                divider
                key("", icon: "minus.magnifyingglass", on: false, label: "Zoom out") { pointsPerBeat = max(8, pointsPerBeat / 1.4) }
                key("", icon: "plus.magnifyingglass", on: false, label: "Zoom in") { pointsPerBeat = min(600, pointsPerBeat * 1.4) }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
        }
        .background(NeuBar(fill: paletteWatch.panel))
    }

    private var divider: some View {
        Rectangle().fill(paletteWatch.divider).frame(width: 1, height: 22).padding(.horizontal, 2)
    }

    private func keyFace(_ title: String, icon: String?, on: Bool) -> some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 11, weight: .bold)) }
            if !title.isEmpty { Text(title).font(.system(size: 10, weight: .bold)).kerning(0.4).lineLimit(1) }
        }
        .foregroundStyle(on ? accent : paletteWatch.textPrimary)
        .padding(.horizontal, icon == nil ? 4 : 9).frame(minWidth: 32).frame(height: 28)
        .neuKey(on: on, fill: paletteWatch.control, onFill: paletteWatch.well, corner: 6, depth: 2)
        .contentShape(Rectangle())
    }

    private func key(_ title: String, icon: String, on: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { keyFace(title, icon: icon, on: on) }
            .shellKeyPress()
            .fixedSize()
            .accessibilityLabel(label)
    }

    // MARK: Correct / Quantize panels (a row under the toolbar, never over the notes)

    @ViewBuilder private var actionRow: some View {
        if correctOpen {
            HStack(spacing: 14) {
                Text("CORRECT PITCH").font(Hardware.label(10)).foregroundStyle(paletteWatch.textSecondary)
                VirtualKnob(normalized: correctCentre, onChange: { correctCentre = $0 }, label: "CENTRE",
                            valueText: "\(Int((correctCentre * 100).rounded())) %", cap: paletteWatch.control,
                            fill: accent, diameter: 30, defaultNormalized: 1)
                VirtualKnob(normalized: correctStraighten, onChange: { correctStraighten = $0 }, label: "STRAIGHTEN",
                            valueText: "\(Int((correctStraighten * 100).rounded())) %", cap: paletteWatch.control,
                            fill: accent, diameter: 30, defaultNormalized: 0.5)
                Text(snap == .scale ? "TO THE KEY'S SCALE" : "TO THE NEAREST SEMITONE")
                    .font(.system(size: 9, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
                key("APPLY", icon: "checkmark", on: false, label: "Correct the selected notes (all notes when none are selected)") { correct() }
                Spacer()
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(paletteWatch.panelRaised)
        } else if quantizeOpen {
            HStack(spacing: 14) {
                Text("QUANTIZE TIME").font(Hardware.label(10)).foregroundStyle(paletteWatch.textSecondary)
                Menu {
                    ForEach([1.0, 0.5, 0.25, 0.125], id: \.self) { g in
                        Button { quantizeGrid = g } label: {
                            if quantizeGrid == g { Label(gridName(g), systemImage: "checkmark") } else { Text(gridName(g)) }
                        }
                    }
                } label: { keyFace("GRID \(gridName(quantizeGrid))", icon: "squareshape.split.3x3", on: false) }
                VirtualKnob(normalized: quantizeStrength, onChange: { quantizeStrength = $0 }, label: "STRENGTH",
                            valueText: "\(Int((quantizeStrength * 100).rounded())) %", cap: paletteWatch.control,
                            fill: accent, diameter: 30, defaultNormalized: 1)
                key("APPLY", icon: "checkmark", on: false, label: "Quantize the selected notes (all notes when none are selected)") { quantize() }
                Spacer()
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(paletteWatch.panelRaised)
        }
    }

    private func gridName(_ g: Double) -> String {
        switch g {
        case 1: return "1/4"
        case 0.5: return "1/8"
        case 0.25: return "1/16"
        default: return "1/32"
        }
    }

    // MARK: The roll

    private func roll(channel: Track, regions: [Region]) -> some View {
        VStack(spacing: 0) {
            // CORRECT / QUANTIZE drop down under the toolbar and slide back up (UI/Motion.swift).
            DropDown(open: correctOpen || quantizeOpen) { actionRow }
                .zIndex(1)
            GeometryReader { geo in
                let gridW = max(10, geo.size.width - Self.keyboardWidth)
                let gridH = max(10, geo.size.height - Self.rulerHeight)
                let items = layout(regions: regions)
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: Self.rulerHeight)
                        keyboard(height: gridH).clipped()
                    }
                    .frame(width: Self.keyboardWidth)
                    VStack(spacing: 0) {
                        ruler(width: gridW).frame(height: Self.rulerHeight).clipped()
                        ZStack(alignment: .topLeading) {
                            Canvas { ctx, size in draw(&ctx, size: size, regions: regions, items: items, color: channel.color.color) }
                            TransportReader(clock.position) { t in
                                let x = CGFloat((t.positionBeats - scrollBeats) * pointsPerBeat)
                                if x >= 0 && x <= gridW {
                                    Rectangle().fill(ink.opacity(0.85))
                                        .frame(width: 1.5, height: gridH)
                                        .offset(x: x)
                                        .allowsHitTesting(false)
                                }
                            }
                            if let m = marquee {
                                Rectangle().fill(paletteWatch.selectionFill)
                                    .frame(width: m.width, height: m.height)
                                    .offset(x: m.minX, y: m.minY)
                                    .allowsHitTesting(false)
                            }
                        }
                        .frame(width: gridW, height: gridH)
                        .clipped()
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                            .onChanged { g in guard pressGate.admit(g.startLocation) else { return }; dragChanged(g, items: items) }
                            .onEnded { g in guard pressGate.end(g.startLocation) else { return }; dragEnded(g, items: items) })
                        .overlay(RollGestures(onPinch: { scale, horizontal, anchor in
                            zoom(scale, horizontal: horizontal, at: anchor)
                        }, onPan: { dx, dy in
                            scrollBeats = max(0, scrollBeats - Double(dx) / pointsPerBeat)
                            topPitch = min(Self.highestPitch, max(Self.lowestPitch + Double(gridH) / rowHeight,
                                                                    topPitch + Double(dy) / rowHeight))
                        }, onTwoFingers: { on in
                            twoFingers = on
                            if on { cancelDrag() }
                        }, shieldID: shieldID))
                        // The pointer's note shows its hot spots; a right-click picks the note under it first.
                        .onContinuousHover { hoverMoved($0, items: items) }
                        .onDAWContextMenuOpen { p in pickForMenu(p, items: items) }
                        .dawContextMenu { notesMenu }
                        .accessibilityElement()
                        .accessibilityLabel("Notes of \(channel.name)")
                        .accessibilityValue(selection.isEmpty ? "No notes selected" : "\(ParameterDisplay.count(selection.count, "note")) selected")
                        // Over the notes' touch area, not part of it: the HUD's own controls take its touches.
                        .overlay(alignment: .topLeading) { hud(items: items, size: CGSize(width: gridW, height: gridH)) }
                    }
                }
                .onAppear { placeOnce(items: items, regions: regions, height: gridH); gridSize = CGSize(width: gridW, height: gridH) }
                .onChange(of: geo.size) { _ in gridSize = CGSize(width: gridW, height: gridH) }
                .onChange(of: items.count) { _ in placeOnce(items: items, regions: regions, height: gridH) }
            }
            .background(paletteWatch.well)
        }
    }

    private func zoom(_ scale: Double, horizontal: Bool, at anchor: CGPoint) {
        if horizontal {
            let beatAt = scrollBeats + Double(anchor.x) / pointsPerBeat
            pointsPerBeat = min(600, max(8, pointsPerBeat * scale))
            scrollBeats = max(0, beatAt - Double(anchor.x) / pointsPerBeat)
        } else {
            let pitchAt = topPitch - Double(anchor.y) / rowHeight
            rowHeight = min(40, max(6, rowHeight * scale))
            topPitch = min(Self.highestPitch, pitchAt + Double(anchor.y) / rowHeight)
        }
    }

    /// First look: the track's first note at the left, the notes' pitches in the middle.
    private func placeOnce(items: [NoteItem], regions: [Region], height: CGFloat) {
        guard !placed, !items.isEmpty else { return }
        placed = true
        if isFlex {
            // Where the waveform view was, at its zoom (inside this roll's range).
            scrollBeats = max(0, session.audioEditor.scrollBeats)
            pointsPerBeat = min(600, max(8, session.audioEditor.pointsPerBeat))
        } else if let first = regions.first { scrollBeats = max(0, first.startBeats - 1) }
        let pitches = items.map(\.note.targetPitch)
        if let lo = pitches.min(), let hi = pitches.max() {
            let mid = (lo + hi) / 2
            topPitch = min(Self.highestPitch, mid + Double(height) / rowHeight / 2)
        }
    }

    // MARK: Geometry

    private func x(_ beat: Double) -> CGFloat { CGFloat((beat - scrollBeats) * pointsPerBeat) }
    private func y(_ pitch: Double) -> CGFloat { CGFloat((topPitch - pitch) * rowHeight) }
    private func beat(_ x: CGFloat) -> Double { scrollBeats + Double(x) / pointsPerBeat }
    private func pitch(_ y: CGFloat) -> Double { topPitch - Double(y) / rowHeight }

    /// One note as drawn: in which region pass, at which song beats.
    struct NoteItem {
        let ref: NoteRef
        let note: TunedNote
        let map: NoteTuneRegionMap
        let hop: Double
        /// Song beats of the note's (edited) start and end in this pass.
        let b0: Double
        let b1: Double
        /// Where it was before any edit (song beats).
        let o0: Double
        let o1: Double
        /// The region it plays in (song beats): nothing past these is drawn or touched.
        let lo: Double
        let hi: Double
    }

    private func layout(regions: [Region]) -> [NoteItem] {
        var out: [NoteItem] = []
        for r in regions {
            guard let clipID = r.audioClipID, let doc = session.noteTuneDoc(clipID), let map = session.noteTuneMap(r) else { continue }
            let shifts = map.passShifts
            for n in doc.notes {
                for shift in shifts {
                    let b0 = map.beat(at: n.targetStart) + shift
                    let b1 = map.beat(at: n.targetEnd) + shift
                    let o0 = map.beat(at: n.start) + shift, o1 = map.beat(at: n.end) + shift
                    // Only what the region shows.
                    guard b1 > r.startBeats, b0 < r.endBeats else { continue }
                    out.append(NoteItem(ref: NoteRef(clipID: clipID, noteID: n.id), note: n, map: map, hop: doc.hop,
                                        b0: b0, b1: b1, o0: o0, o1: o1, lo: r.startBeats, hi: r.endBeats))
                }
            }
        }
        return out
    }

    private func rect(_ it: NoteItem) -> CGRect {
        let x0 = x(it.b0), x1 = max(x(it.b1), x0 + 3)
        let yc = y(it.note.targetPitch)
        return CGRect(x: x0, y: yc - CGFloat(rowHeight) / 2, width: x1 - x0, height: CGFloat(rowHeight))
    }

    /// The note under a point (touch area at least 22 pt tall), the top-most (last drawn) first.
    private func hit(_ p: CGPoint, items: [NoteItem]) -> NoteItem? {
        for it in items.reversed() {
            let r = rect(it)
            let grow = max(0, (22 - r.height) / 2)
            guard p.x >= x(it.lo), p.x <= x(it.hi) else { continue }
            if r.insetBy(dx: -2, dy: -grow).contains(p) { return it }
        }
        return nil
    }

    // MARK: Drawing

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, regions: [Region], items: [NoteItem], color: Color) {
        let pal = paletteWatch
        let soft = inkSoft, ink = self.ink
        let mask = session.project.key.mask
        let rows = Int(Double(size.height) / rowHeight) + 2
        let top = Int(topPitch.rounded(.up))
        // Rows: black keys darker, the key's scale lifted, a line under every C.
        for k in 0..<rows {
            let p = top - k
            guard Double(p) >= Self.lowestPitch - 1 else { break }
            let yy = y(Double(p)) - CGFloat(rowHeight) / 2
            let pc = ((p % 12) + 12) % 12
            let black = RollGeometry.isBlackKey(pc)
            let inScale = mask & (1 << UInt16(pc)) != 0
            let r = CGRect(x: 0, y: yy, width: size.width, height: CGFloat(rowHeight))
            if black { ctx.fill(Path(r), with: .color(Color.black.opacity(pal.isLight ? 0.06 : 0.22))) }
            if inScale && snap == .scale { ctx.fill(Path(r), with: .color(accent.opacity(0.06))) }
            if pc == 0 {
                ctx.fill(Path(CGRect(x: 0, y: yy + CGFloat(rowHeight) - 0.5, width: size.width, height: 0.5)),
                         with: .color(soft.opacity(0.35)))
            }
        }
        // Bars and beats.
        let bpb = Double(max(1, session.project.timeSignature.beatsPerBar))
        let firstBeat = Int(scrollBeats.rounded(.down))
        let lastBeat = Int(beat(size.width).rounded(.up))
        if lastBeat >= firstBeat {
            for b in firstBeat...lastBeat {
                let xx = x(Double(b))
                let bar = Double(b).truncatingRemainder(dividingBy: bpb) == 0
                if !bar && pointsPerBeat < 14 { continue }
                ctx.fill(Path(CGRect(x: xx, y: 0, width: bar ? 1 : 0.5, height: size.height)),
                         with: .color(soft.opacity(bar ? 0.35 : 0.15)))
            }
        }
        // Regions: a faint band where each plays.
        for r in regions {
            let x0 = x(r.startBeats), x1 = x(r.endBeats)
            guard x1 > 0, x0 < size.width else { continue }
            ctx.fill(Path(CGRect(x: x0, y: 0, width: x1 - x0, height: size.height)), with: .color(color.opacity(0.05)))
            ctx.fill(Path(CGRect(x: x0, y: 0, width: 1, height: size.height)), with: .color(color.opacity(0.5)))
            // The labels stay inside their region: a long name never runs over the next one.
            var inside = ctx
            inside.clip(to: Path(CGRect(x: x0, y: 0, width: max(0, x1 - x0 - 2), height: size.height)))
            let label = Text(r.name.uppercased()).font(.system(size: 9, weight: .bold)).foregroundColor(soft)
            inside.draw(label, at: CGPoint(x: max(x0, 0) + 4, y: 3), anchor: .topLeading)
            if let id = r.audioClipID, session.analyzingClipIDs.contains(id) {
                let t = Text("FINDING NOTES…").font(.system(size: 10, weight: .bold)).foregroundColor(accent)
                inside.draw(t, at: CGPoint(x: max(x0, 0) + 4, y: 16), anchor: .topLeading)
            }
        }
        // Notes.
        for it in items {
            let r = rect(it)
            guard r.maxX > -4, r.minX < size.width + 4, r.maxY > -40, r.minY < size.height + 40 else { continue }
            let selected = selection.contains(it.ref)
            let edited = it.note.isEdited
            // Only inside the region that plays it (a trimmed region cuts its notes too).
            let band = CGRect(x: x(it.lo), y: -1e5, width: max(0, x(it.hi) - x(it.lo)), height: 2e5)
            ctx.drawLayer { layer in
                layer.clip(to: Path(band))
                // Where it was: a faint outline at its old pitch and time.
                if abs(it.note.pitchShift) > 0.01 || it.note.timeEdited {
                    let ox0 = x(it.o0), ox1 = max(x(it.o1), ox0 + 3), oy = y(it.note.pitch)
                    let ghost = RoundedRectangle(cornerRadius: CGFloat(rowHeight) / 2)
                        .path(in: CGRect(x: ox0, y: oy - CGFloat(rowHeight) / 2, width: ox1 - ox0, height: CGFloat(rowHeight)))
                    layer.stroke(ghost, with: .color(soft.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                let fill = isPitchLine ? accent : (selected ? accent : (edited ? Hardware.amber : color))
                let body = blob(it, rect: r)
                layer.fill(body, with: .color(fill.opacity(selected ? 0.85 : 0.65)))
                layer.stroke(body, with: .color(isPitchLine && selected ? Color.white : fill), lineWidth: selected ? 1.5 : 1)
                // The pitch line as it will sound.
                layer.stroke(pitchLine(it), with: .color(isPitchLine ? (selected ? Color.white : Color(red: 1, green: 0.42, blue: 0.22)) : ink.opacity(0.9)), lineWidth: 1.2)
                if r.width > 40 && rowHeight >= 10 {
                    let name = Text(NoteTuneDoc.name(Int(it.note.targetPitch.rounded())))
                        .font(.system(size: max(7, min(10, CGFloat(rowHeight) * 0.6)), weight: .bold))
                        .foregroundColor(selected ? accentInk : Color.black.opacity(0.75))
                    layer.draw(name, at: CGPoint(x: max(r.minX, band.minX) + 4, y: r.midY), anchor: .leading)
                }
                if spotsShown(it, rect: r) { drawSpots(&layer, rect: r) }
            }
        }
    }

    /// The six hot spots on a picked or pointed-at note while zoomed in (SELECT, PITCH · TIME).
    private func spotsShown(_ it: NoteItem, rect r: CGRect) -> Bool {
        guard tool == .select || tool == .main, FlexHotSpot.shown(on: r) else { return false }
        return selection.contains(it.ref) || hover == it.ref
    }

    private func drawSpots(_ ctx: inout GraphicsContext, rect r: CGRect) {
        let fill = paletteWatch.panel
        for spot in FlexHotSpot.allCases {
            let c = spot.point(in: r)
            let dot = Path(ellipseIn: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7))
            ctx.fill(dot, with: .color(fill))
            ctx.stroke(dot, with: .color(accent), lineWidth: 1.5)
        }
    }

    /// The hot spot under `p` on a note that shows its spots.
    private func spotHit(_ p: CGPoint, items: [NoteItem]) -> (NoteItem, FlexHotSpot)? {
        for it in items.reversed() {
            let r = rect(it)
            guard p.x >= x(it.lo), p.x <= x(it.hi), spotsShown(it, rect: r), let s = FlexHotSpot.at(p, in: r) else { continue }
            return (it, s)
        }
        return nil
    }

    private func hoverMoved(_ phase: HoverPhase, items: [NoteItem]) {
        var now: NoteRef? = nil
        if case .active(let p) = phase, drag == nil, let it = hit(p, items: items) { now = it.ref }
        if now != hover { hover = now }
    }

    /// The note's body: as thick as the audio is loud along it (the clip's loudness, worked out
    /// once per clip: a drag redraws every frame and never measures the audio again).
    private func blob(_ it: NoteItem, rect r: CGRect) -> Path {
        guard let buffer = session.engine.clips.buffer(for: it.ref.clipID), r.width > 6 else {
            return RoundedRectangle(cornerRadius: min(r.height, r.width) / 2).path(in: r)
        }
        let levels = loudness.levels(it.ref.clipID, buffer: buffer, seconds: it.map.clipSeconds)
        let columns = max(2, min(200, Int(r.width / 3)))
        var tops: [CGPoint] = [], bottoms: [CGPoint] = []
        tops.reserveCapacity(columns + 1); bottoms.reserveCapacity(columns + 1)
        let n = it.note
        let gain = pow(10, n.gain / 20)
        for c in 0...columns {
            let f = Double(c) / Double(columns)
            let sec = n.start + f * n.duration
            var amp = 0.0
            let i = Int((sec / NoteLoudnessCache.step).rounded())
            if i >= 0 && i < levels.count && levels[i] > 0 {
                let db = 20 * log10(max(Double(levels[i]) * gain, 1e-6))
                amp = min(max((db + 48) / 42, 0), 1)
            }
            let half = r.height / 2 * CGFloat(0.25 + 0.75 * amp)
            let xx = r.minX + r.width * CGFloat(f)
            tops.append(CGPoint(x: xx, y: r.midY - half))
            bottoms.append(CGPoint(x: xx, y: r.midY + half))
        }
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.midY))
        for t in tops { p.addLine(to: t) }
        p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        for b in bottoms.reversed() { p.addLine(to: b) }
        p.closeSubpath()
        return p
    }

    private func pitchLine(_ it: NoteItem) -> Path {
        var p = Path()
        let line = it.note.editedLine(hop: it.hop)
        guard !line.isEmpty else { return p }
        let n = it.note
        let full = max(it.b1 - it.b0, 1e-9)
        var drawing = false
        for (i, v) in line.enumerated() {
            guard let v else { drawing = false; continue }
            let f = Double(i) * it.hop / max(n.duration, 1e-9)
            guard f <= 1 + 1e-9 else { break }
            let b = it.b0 + f * full
            let pt = CGPoint(x: x(b), y: y(v))
            if drawing { p.addLine(to: pt) } else { p.move(to: pt); drawing = true }
        }
        return p
    }

    // MARK: Keyboard and ruler

    private func keyboard(height: CGFloat) -> some View {
        Canvas { ctx, size in
            let rows = Int(Double(size.height) / rowHeight) + 2
            let top = Int(topPitch.rounded(.up))
            for k in 0..<rows {
                let p = top - k
                let yy = y(Double(p)) - CGFloat(rowHeight) / 2
                let pc = ((p % 12) + 12) % 12
                let black = RollGeometry.isBlackKey(pc)
                let r = CGRect(x: 0, y: yy, width: size.width, height: CGFloat(rowHeight))
                ctx.fill(Path(r.insetBy(dx: 0, dy: 0.25)), with: .color(black ? Color.black.opacity(0.75) : Hardware.ivory))
                if pc == 0 || rowHeight >= 16 {
                    let t = Text(NoteTuneDoc.name(p)).font(.system(size: max(7, min(10, CGFloat(rowHeight) * 0.65)), weight: .bold))
                        .foregroundColor(black ? Hardware.ivory : Color.black.opacity(0.7))
                    ctx.draw(t, at: CGPoint(x: size.width - 3, y: r.midY), anchor: .trailing)
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    private func ruler(width: CGFloat) -> some View {
        Canvas { ctx, size in
            let soft = inkSoft
            let bpb = max(1, session.project.timeSignature.beatsPerBar)
            let firstBar = Int((scrollBeats / Double(bpb)).rounded(.down))
            let lastBar = Int((beat(size.width) / Double(bpb)).rounded(.up))
            let every = pointsPerBeat * Double(bpb) < 36 ? 4 : 1
            if lastBar >= firstBar {
                for bar in firstBar...lastBar where bar % every == 0 {
                    let xx = x(Double(bar * bpb))
                    ctx.fill(Path(CGRect(x: xx, y: size.height - 6, width: 1, height: 6)), with: .color(soft))
                    ctx.draw(Text("\(bar + 1)").font(.system(size: 9, weight: .bold)).foregroundColor(soft),
                             at: CGPoint(x: xx + 3, y: 2), anchor: .topLeading)
                }
            }
        }
        .background(paletteWatch.panelRaised)
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture(coordinateSpace: .local).onEnded { v in session.locate(beats: beat(v.location.x)) })
        .accessibilityLabel("Bars. Tap to move the playhead")
    }

    // MARK: Gestures on the notes

    struct NoteDrag {
        enum Mode: Equatable { case undecided, pitch, time, length, lengthStart, value, marquee, split, spot(FlexHotSpot) }
        var mode: Mode
        var item: NoteItem?
        /// The notes being changed and their values when the drag began.
        var start: [NoteRef: TunedNote]
        var origin: CGPoint
    }

    private func cancelDrag() {
        if drag != nil { session.cancelLiveEdit() }
        drag = nil
        marquee = nil
    }

    private func dragChanged(_ g: DragGesture.Value, items: [NoteItem]) {
        guard !twoFingers else { return }
        if drag == nil {
            takeKeys()
            let p = g.startLocation
            if let spotted = spotHit(p, items: items) {
                // A hot spot: that control on this note (and the other picked ones).
                let (it, spot) = spotted
                if !selection.contains(it.ref) {
                    if session.shiftHeld { selection.insert(it.ref) } else { selection = [it.ref] }
                }
                drag = NoteDrag(mode: .spot(spot), item: it, start: currentNotes(selection), origin: p)
            } else if let it = hit(p, items: items) {
                if !selection.contains(it.ref) {
                    if session.shiftHeld { selection.insert(it.ref) } else { selection = [it.ref] }
                }
                let mode: NoteDrag.Mode
                let edge = edgeAt(p, of: it)
                switch tool {
                case .select: mode = .marquee
                case .main: mode = edge ?? .undecided
                case .time: mode = edge ?? .time
                case .split: mode = .split
                default: mode = .value
                }
                drag = NoteDrag(mode: mode, item: it, start: currentNotes(selection), origin: p)
            } else {
                drag = NoteDrag(mode: tool == .split ? .split : .marquee, item: nil, start: [:], origin: p)
            }
        }
        guard var d = drag else { return }
        let dx = g.location.x - d.origin.x, dy = g.location.y - d.origin.y
        if d.mode == .undecided {
            guard hypot(dx, dy) > 6 else { return }
            d.mode = abs(dy) >= abs(dx) ? .pitch : .time
            drag = d
        }
        switch d.mode {
        case .marquee:
            guard hypot(dx, dy) > 4 else { return }
            let r = CGRect(x: min(d.origin.x, g.location.x), y: min(d.origin.y, g.location.y), width: abs(dx), height: abs(dy))
            marquee = r
        case .pitch: applyPitch(d, dy: dy, live: true)
        case .time: applyTime(d, dx: dx, live: true)
        case .length: applyLength(d, dx: dx, live: true)
        case .lengthStart: applyLengthStart(d, dx: dx, live: true)
        case .value: applyValue(d, dy: dy, live: true)
        case .spot(let spot): applySpot(d, spot, dy: dy, live: true)
        case .undecided, .split: break
        }
    }

    private func dragEnded(_ g: DragGesture.Value, items: [NoteItem]) {
        defer { drag = nil; marquee = nil }
        guard let d = drag, !twoFingers else { return }
        let dx = g.location.x - d.origin.x, dy = g.location.y - d.origin.y
        let tapped = hypot(dx, dy) < 6
        switch d.mode {
        case .marquee:
            if tapped {
                // SELECT: a tap on a note picks it (with Shift it was added when the touch began).
                if let it = d.item {
                    if !session.shiftHeld { selection = [it.ref] }
                } else if !session.shiftHeld { selection.removeAll() }
                return
            }
            let box = CGRect(x: min(d.origin.x, g.location.x), y: min(d.origin.y, g.location.y), width: abs(dx), height: abs(dy))
            let inside = Set(items.filter { rect($0).intersects(box) }.map(\.ref))
            if session.shiftHeld { selection.formUnion(inside) } else { selection = inside }
        case .split:
            guard let it = d.item ?? hit(g.location, items: items) else { return }
            let sec = it.map.second(atBeat: beat(g.location.x))
            // The touch is on the edited note; split the file note at the matching moment.
            let n = it.note
            let f = (sec - n.targetStart) / max(n.targetEnd - n.targetStart, 1e-9)
            let at = n.start + min(max(f, 0), 1) * n.duration
            session.editNotes(clipID: it.ref.clipID, "Split Note") { doc in _ = doc.split(it.ref.noteID, at: at) }
        case .spot(let spot):
            if tapped { session.cancelLiveEdit(); return }
            applySpot(d, spot, dy: dy, live: false)
        case .undecided, .length, .lengthStart, .value, .pitch, .time:
            if tapped, let it = d.item {
                if let last = lastTap, last.ref == it.ref, Date().timeIntervalSince(last.at) < 0.35 {
                    doubleTapped(it.ref)
                    lastTap = nil
                } else {
                    lastTap = (it.ref, Date())
                    if !session.shiftHeld { selection = [it.ref] }
                }
                session.cancelLiveEdit()
                return
            }
            switch d.mode {
            case .pitch: applyPitch(d, dy: dy, live: false)
            case .time: applyTime(d, dx: dx, live: false)
            case .length: applyLength(d, dx: dx, live: false)
            case .lengthStart: applyLengthStart(d, dx: dx, live: false)
            case .value: applyValue(d, dy: dy, live: false)
            default: break
            }
        }
    }

    /// A touch on a note's left or right edge (10 pt; notes over 24 pt wide): stretch from there.
    private func edgeAt(_ p: CGPoint, of it: NoteItem) -> NoteDrag.Mode? {
        let r = rect(it)
        guard r.width > 24 else { return nil }
        if p.x > r.maxX - 10 { return .length }
        if p.x < r.minX + 10 { return .lengthStart }
        return nil
    }

    /// Each tool's double-tap on a note (and the other selected notes with it).
    private func doubleTapped(_ ref: NoteRef) {
        let refs = selection.contains(ref) ? selection : [ref]
        let byClip = grouped(refs)
        switch tool {
        case .select, .split: return
        case .main: snapSelected(refs)
        case .time: session.editNotes(byClip, "Note Time") { doc, _, ids in doc.update(ids) { $0.move = 0; $0.stretch = 1 } }
        case .drift:
            let straight = currentNotes([ref])[ref].map { $0.drift > 0.5 } ?? true
            session.editNotes(byClip, "Note Drift") { doc, _, ids in doc.update(ids) { $0.drift = straight ? 0 : 1 } }
        case .vibrato:
            let flat = currentNotes([ref])[ref].map { $0.vibrato > 0.5 } ?? true
            session.editNotes(byClip, "Note Vibrato") { doc, _, ids in doc.update(ids) { $0.vibrato = flat ? 0 : 1 } }
        case .formant: session.editNotes(byClip, "Note Formant") { doc, _, ids in doc.update(ids) { $0.formant = 0 } }
        case .level: session.editNotes(byClip, "Note Level") { doc, _, ids in doc.update(ids) { $0.gain = 0 } }
        }
    }

    private func currentNotes(_ refs: Set<NoteRef>) -> [NoteRef: TunedNote] {
        var out: [NoteRef: TunedNote] = [:]
        for r in refs {
            if let doc = session.noteTuneDoc(r.clipID), let i = doc.index(of: r.noteID) { out[r] = doc.notes[i] }
        }
        return out
    }

    private func grouped(_ refs: Set<NoteRef>) -> [UUID: Set<UUID>] {
        Dictionary(grouping: refs, by: \.clipID).mapValues { Set($0.map(\.noteID)) }
    }

    /// Writes new values for the drag's notes (from their values at the start).
    private func write(_ d: NoteDrag, _ label: String, live: Bool, _ change: @escaping (TunedNote, inout TunedNote) -> Void) {
        let start = d.start
        let byClip = grouped(Set(start.keys))
        session.editNotes(byClip, label, live: live) { doc, clipID, ids in
            for i in doc.notes.indices where ids.contains(doc.notes[i].id) {
                guard let s = start[NoteRef(clipID: clipID, noteID: doc.notes[i].id)] else { continue }
                var n = doc.notes[i]
                change(s, &n)
                n.clampEdits(maxMove: 30)
                doc.notes[i] = n
            }
        }
    }

    private var scaleMask: UInt16 { snap == .scale ? session.project.key.mask : 0 }

    private func applyPitch(_ d: NoteDrag, dy: CGFloat, live: Bool) {
        guard let it = d.item, let s0 = d.start[it.ref] else { return }
        let raw = -Double(dy) / rowHeight
        var delta = raw
        if snap != .off && !KnobTurn.fineKeyDown {
            delta = NoteTuneDoc.nearest(s0.targetPitch + raw, mask: scaleMask) - s0.targetPitch
        }
        write(d, "Note Pitch", live: live) { s, n in n.pitchShift = s.pitchShift + delta }
    }

    private func applyTime(_ d: NoteDrag, dx: CGFloat, live: Bool) {
        guard let it = d.item, let s0 = d.start[it.ref] else { return }
        let b = it.map.contentBeat(s0.targetStart) + Double(dx) / pointsPerBeat
        let dSec = it.map.second(atContentBeat: b) - s0.targetStart
        write(d, "Note Time", live: live) { s, n in n.move = s.move + dSec }
    }

    private func applyLength(_ d: NoteDrag, dx: CGFloat, live: Bool) {
        guard let it = d.item, let s0 = d.start[it.ref] else { return }
        let b = it.map.contentBeat(s0.targetEnd) + Double(dx) / pointsPerBeat
        let newEnd = it.map.second(atContentBeat: b)
        let factor = max(TunedNote.minimumSeconds, newEnd - s0.targetStart) / max(s0.targetEnd - s0.targetStart, 1e-6)
        write(d, "Note Length", live: live) { s, n in n.stretch = s.stretch * factor }
    }

    /// The left edge: the note starts earlier or later and its end stays where it is.
    private func applyLengthStart(_ d: NoteDrag, dx: CGFloat, live: Bool) {
        guard let it = d.item, let s0 = d.start[it.ref] else { return }
        let b = it.map.contentBeat(s0.targetStart) + Double(dx) / pointsPerBeat
        let latest = s0.targetEnd - TunedNote.minimumSeconds
        let newStart = min(it.map.second(atContentBeat: b), latest)
        let dSec = newStart - s0.targetStart
        let factor = (s0.targetEnd - newStart) / max(s0.targetEnd - s0.targetStart, 1e-6)
        write(d, "Note Length", live: live) { s, n in
            n.move = s.move + dSec
            n.stretch = s.stretch * factor
        }
    }

    private func applyValue(_ d: NoteDrag, dy: CGFloat, live: Bool) {
        let up = -Double(dy)
        switch tool {
        case .drift: write(d, "Note Drift", live: live) { s, n in n.drift = s.drift + up / 160 }
        case .vibrato: write(d, "Note Vibrato", live: live) { s, n in n.vibrato = s.vibrato + up / 100 }
        case .formant: write(d, "Note Formant", live: live) { s, n in n.formant = s.formant + up / 12 }
        case .level: write(d, "Note Level", live: live) { s, n in n.gain = s.gain + up / 6 }
        default: break
        }
    }

    /// A hot spot dragged up (more) or down (less), from each note's own value (fine key: a fifth as fast).
    private func applySpot(_ d: NoteDrag, _ spot: FlexHotSpot, dy: CGFloat, live: Bool) {
        let delta = -Double(dy) * spot.perPoint * (KnobTurn.fineKeyDown ? 0.2 : 1)
        let p = spot.param
        write(d, "Note \(p.rawValue)", live: live) { s, n in p.apply(p.value(s) + delta, from: s, primary: s, to: &n) }
    }

    // MARK: The notes' right-click menu

    /// A right-click on a note that isn't picked picks it alone (a picked one keeps the pick).
    private func pickForMenu(_ p: CGPoint, items: [NoteItem]) {
        guard let it = hit(p, items: items), !selection.contains(it.ref) else { return }
        selection = [it.ref]
    }

    @ViewBuilder private var notesMenu: some View {
        let none = selection.isEmpty
        Button(none ? "To Note (Every Note)" : "To Note") { snapTargets() }
        Divider()
        ForEach(NoteReset.allCases) { r in
            Button(none ? "\(r.rawValue) (Every Note)" : r.rawValue) { session.resetNotes(targets(), r) }
        }
        Divider()
        Button("Split at Playhead") { splitAtPlayhead() }.disabled(selection.count != 1)
        Button("Join") { join() }.disabled(selection.count < 2)
        Divider()
        Button("Create MIDI Track from Flex Pitch Data") {
            if let channel { session.createMIDITrackFromFlexPitch(channel.id, pickedOnly: false) }
        }
    }

    /// To Note on the picked notes (every note when none are picked).
    private func snapTargets() {
        let mask = scaleMask
        session.editNotes(targets(), "Snap Pitch") { doc, _, ids in doc.snapPitch(ids, mask: mask) }
    }

    // MARK: Actions

    /// The selection, or every note of the track when nothing is selected.
    private func targets() -> [UUID: Set<UUID>] {
        if !selection.isEmpty { return grouped(selection) }
        guard let channel else { return [:] }
        var out: [UUID: Set<UUID>] = [:]
        for id in Set(session.noteTuneRegions(channel.id).compactMap(\.audioClipID)) {
            if let doc = session.noteTuneDoc(id) { out[id] = Set(doc.notes.map(\.id)) }
        }
        return out
    }

    private func snapSelected(_ refs: Set<NoteRef>) {
        let mask = scaleMask
        session.editNotes(grouped(refs), "Snap Pitch") { doc, _, ids in doc.snapPitch(ids, mask: mask) }
    }

    private func correct() {
        let mask = scaleMask, c = correctCentre, s = correctStraighten
        session.editNotes(targets(), "Correct Pitch") { doc, _, ids in doc.correct(ids, centre: c, straighten: s, mask: mask) }
    }

    private func quantize() {
        guard let channel else { return }
        let grid = quantizeGrid, k = quantizeStrength
        // Each clip quantizes against the grid of the first region that plays it.
        var maps: [UUID: NoteTuneRegionMap] = [:]
        for r in session.noteTuneRegions(channel.id) { if let id = r.audioClipID, maps[id] == nil { maps[id] = session.noteTuneMap(r) } }
        session.editNotes(targets(), "Quantize Notes") { doc, clipID, ids in
            guard let map = maps[clipID] else { return }
            doc.quantize(ids, strength: k) { sec in
                let b = map.beat(at: sec)
                let q = (b / grid).rounded() * grid
                return map.second(atContentBeat: map.contentBeat(sec) + (q - b))
            }
        }
    }

    private func join() {
        guard !selection.isEmpty else { session.flash("SELECT NOTES TO JOIN"); return }
        var joinedAny = false
        session.editNotes(grouped(selection), "Join Notes") { doc, _, ids in
            if doc.join(ids) != nil { joinedAny = true }
        }
        if !joinedAny { session.flash("SELECT TWO OR MORE NOTES OF ONE RECORDING") }
        selection.removeAll()
    }

    private func resetSelected() {
        session.editNotes(targets(), "Reset Notes") { doc, _, ids in doc.reset(ids) }
    }

    private func detectAgain() {
        guard let channel else { return }
        for id in Set(session.noteTuneRegions(channel.id).compactMap(\.audioClipID)) { session.detectNotes(clipID: id, again: true) }
        selection.removeAll()
    }

    // MARK: The HUD (Editors/NoteHUD.swift)

    private var hudMotion: Animation { Motion.animation(.folder) }

    /// The note the HUD shows: the earliest selected one.
    private func primary(_ notes: [NoteRef: TunedNote]) -> TunedNote? {
        notes.min { a, b in
            a.value.targetStart != b.value.targetStart ? a.value.targetStart < b.value.targetStart : a.key.noteID.uuidString < b.key.noteID.uuidString
        }?.value
    }

    /// The picked notes' HUD, just under them (beside them when there is no room under; never
    /// over them), following them as they move; away while none of them is on screen.
    private func hud(items: [NoteItem], size: CGSize) -> some View {
        let notes = hudHidden ? [:] : currentNotes(selection)
        let first = primary(notes)
        let expandedWidth = NoteHUD.expandedWidth(pitchLine: isPitchLine)
        // Scale the whole HUD consistently for narrow windows, not just while More is open.
        let scale = min(1, max(1, size.width - 2 * NoteHUDPlace.margin) / expandedWidth)
        let reserved = CGSize(width: expandedWidth * scale, height: hudHeight * scale)
        let place = first == nil ? nil
            : NoteHUDPlace.origin(notes: items.filter { selection.contains($0.ref) }.map { rect($0) }, hud: reserved, area: size)
        return ZStack(alignment: .topLeading) {
            if let first, let place {
                NoteHUD(note: first, count: notes.count, accent: accent, more: $hudMore, actions: hudActions(count: notes.count), pitchLine: isPitchLine)
                    .background(GeometryReader { g in
                        Color.clear.onAppear { hudHeight = g.size.height }.onChange(of: g.size.height) { hudHeight = $0 }
                    })
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(width: (hudMore ? expandedWidth : NoteHUD.baseWidth(pitchLine: isPitchLine)) * scale,
                           height: reserved.height, alignment: .topLeading)
                    // A note being dragged shows through it.
                    .opacity(drag == nil ? 1 : 0.6)
                    .offset(x: place.x, y: place.y)
                    .transition(.hudReveal)
            }
        }
        .animation(hudMotion, value: place != nil)
    }

    private func hudActions(count: Int) -> NoteHUDActions {
        let join: (() -> Void)? = count >= 2 ? { self.join() } : nil
        let split: (() -> Void)? = count == 1 ? { self.splitAtPlayhead() } : nil
        return NoteHUDActions(
            begin: { _ in hudStart = currentNotes(selection) },
            change: { p, v in turn(p, v) },
            end: { p in
                // The turn's live steps become one undo step (`edit` compares with the project
                // from before the turn).
                if !hudStart.isEmpty { session.edit("Note \(p.rawValue)") { _ in } }
                hudStart = [:]
            },
            nudge: { nudge($0, snapped: snap != .off) },
            toNote: { snapSelected(selection) },
            straight: { on in session.editNotes(grouped(selection), "Note Straight") { doc, _, ids in doc.update(ids) { $0.drift = on ? 0 : 1 } } },
            noVibrato: { on in session.editNotes(grouped(selection), "Note Vibrato") { doc, _, ids in doc.update(ids) { $0.vibrato = on ? 0 : 1 } } },
            join: join,
            split: split,
            reset: { resetSelected() },
            close: { hudHidden = true; hudMore = false })
    }

    /// A HUD ring turned to `v`: every selected note (pitch and time move them all alike).
    private func turn(_ p: NoteParam, _ v: Double) {
        let start = hudStart.isEmpty ? currentNotes(selection) : hudStart
        guard let first = primary(start) else { return }
        let d = NoteDrag(mode: .value, item: nil, start: start, origin: .zero)
        write(d, "Note \(p.rawValue)", live: !hudStart.isEmpty) { s, n in p.apply(v, from: s, primary: first, to: &n) }
    }

    /// The selected notes a semitone (`snapped`: the next snap step) or `steps` of them up or down.
    private func nudge(_ steps: Int, snapped: Bool) {
        guard !selection.isEmpty else { return }
        let mask = scaleMask
        session.editNotes(grouped(selection), steps > 0 ? "Notes Up" : "Notes Down") { doc, _, ids in
            doc.nudgePitch(ids, steps: steps, snap: snapped, mask: mask)
        }
    }

    private func nudgeCents(_ cents: Double) {
        session.editNotes(grouped(selection), "Note Pitch") { doc, _, ids in doc.update(ids) { $0.pitchShift += cents / 100 } }
    }

    private func nudgeTime(_ seconds: Double) {
        session.editNotes(grouped(selection), "Note Time") { doc, _, ids in doc.update(ids) { $0.move += seconds } }
    }

    /// The HUD's Split: the picked note cut in two where the playhead crosses it.
    private func splitAtPlayhead() {
        guard let channel, let ref = selection.first else { return }
        let at = clock.transport.positionBeats
        let items = layout(regions: session.noteTuneRegions(channel.id))
        guard let it = items.first(where: { $0.ref == ref && at > $0.b0 && at < $0.b1 && at >= $0.lo && at <= $0.hi }) else {
            session.flash("PUT THE PLAYHEAD ON THE NOTE TO SPLIT IT")
            return
        }
        let n = it.note
        let f = (at - it.b0) / max(it.b1 - it.b0, 1e-9)
        let sec = n.start + min(max(f, 0), 1) * n.duration
        var made: UUID?
        session.editNotes(clipID: ref.clipID, "Split Note") { doc in made = doc.split(ref.noteID, at: sec) }
        if made == nil { session.flash("TOO CLOSE TO THE NOTE'S EDGE TO SPLIT") }
    }

    // MARK: The keyboard (Session.noteKeys: the page touched last)

    private func takeKeys() {
        keys.arrow = { key, shift, option in arrow(key, shift: shift, option: option) }
        keys.selectAll = { selectAll() }
        session.noteKeys = keys
    }

    /// ↑ ↓ a semitone (the next snap step), ⇧ an octave, ⌥ 10 cents; ← → the note before / after
    /// (⇧ adds it to the pick), ⌥ ← → 10 ms earlier / later. false: not this page's key now.
    private func arrow(_ key: ArrowKey, shift: Bool, option: Bool) -> Bool {
        switch key {
        case .up, .down:
            guard !selection.isEmpty else { return false }
            let up = key == .up
            if option { nudgeCents(up ? 10 : -10) }
            else if shift { nudge(up ? 12 : -12, snapped: false) }
            else { nudge(up ? 1 : -1, snapped: snap != .off) }
            return true
        case .left, .right:
            let forward = key == .right
            if option {
                guard !selection.isEmpty else { return false }
                nudgeTime(forward ? 0.01 : -0.01)
                return true
            }
            return stepPick(forward: forward, adding: shift)
        }
    }

    /// The note after (before) the picked ones becomes the pick (is added with ⇧), brought into view.
    private func stepPick(forward: Bool, adding: Bool) -> Bool {
        guard let channel else { return false }
        var firstPass: [NoteRef: NoteItem] = [:]
        for it in layout(regions: session.noteTuneRegions(channel.id)) where firstPass[it.ref].map({ it.b0 < $0.b0 }) ?? true {
            firstPass[it.ref] = it
        }
        let order = firstPass.values.sorted { $0.b0 != $1.b0 ? $0.b0 < $1.b0 : $0.note.targetPitch < $1.note.targetPitch }
        guard !order.isEmpty else { return false }
        let picked = order.indices.filter { selection.contains(order[$0].ref) }
        let next: Int
        if let edge = forward ? picked.last : picked.first {
            next = min(max(edge + (forward ? 1 : -1), 0), order.count - 1)
        } else {
            next = forward ? 0 : order.count - 1
        }
        let it = order[next]
        if adding { selection.insert(it.ref) } else { selection = [it.ref] }
        reveal(it)
        return true
    }

    /// Scrolls so the note is on screen (and the HUD's room under it, when there is any).
    private func reveal(_ it: NoteItem) {
        let wide = Double(gridSize.width) / pointsPerBeat, tall = Double(gridSize.height) / rowHeight
        guard wide > 0, tall > 0 else { return }
        if it.b0 < scrollBeats || it.b0 > scrollBeats + wide * 0.85 { scrollBeats = max(0, it.b0 - wide * 0.15) }
        let p = it.note.targetPitch
        if p > topPitch - 1 || p < topPitch - tall * 0.5 {
            topPitch = min(Self.highestPitch, max(Self.lowestPitch + tall, p + tall * 0.25))
        }
    }

    private func selectAll() -> Bool {
        guard let channel else { return false }
        selection = Set(layout(regions: session.noteTuneRegions(channel.id)).map(\.ref))
        return true
    }
}

// MARK: The clips' loudness (the notes' bodies)

/// Each clip's loudness along its file, one value every 10 ms (the RMS of the 20 ms around it),
/// worked out the first time a note of that clip is drawn. Drawing a note's body then reads a
/// few numbers instead of measuring the audio on every frame of a drag.
final class NoteLoudnessCache {
    static let step = 0.01
    private var store: [UUID: (frames: Int, levels: [Float])] = [:]

    func levels(_ clipID: UUID, buffer: ClipBuffer, seconds: Double) -> [Float] {
        if let hit = store[clipID], hit.frames == buffer.frames { return hit.levels }
        let made = NoteLoudnessCache.measure(frames: buffer.frames, seconds: seconds) { a, b in buffer.span(channel: -1, from: a, to: b).rms }
        store[clipID] = (buffer.frames, made)
        return made
    }

    /// The levels of `frames` frames lasting `seconds`; `rms(a, b)` measures frames a ..< b.
    static func measure(frames: Int, seconds: Double, rms: (Int, Int) -> Float) -> [Float] {
        guard frames > 0, seconds > 0 else { return [] }
        let rate = Double(frames) / seconds
        let count = Int((seconds / step).rounded(.up)) + 1
        return (0..<count).map { i in
            let sec = Double(i) * step
            let a = max(0, Int((sec - 0.01) * rate)), b = min(frames, Int((sec + 0.01) * rate))
            return b > a ? rms(a, b) : 0
        }
    }
}
