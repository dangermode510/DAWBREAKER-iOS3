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
//              Every tool but SELECT and SPLIT drags a box on empty space.
//   Knobs      The selected notes' pitch, drift, vibrato, formant, level and length.
//   Keys       UNDO · REDO · SNAP · CORRECT (centre and straighten, by amounts) · QUANTIZE (to
//              the grid) · JOIN · RESET · A/B (hear the recording as it was) · DETECT AGAIN.
// PITCHLINE's NOTES page wears PITCHLINE's crimson; TUNE's keeps the shell's accent.
// PITCHLINE has no separate page: its face's one screen shows this editor in its `face` look
// (on the screen's dark glass, glass keys, the tools in one strip, the actions beside the
// knobs), with PITCHLINE's LIVE · NOTES switch leading the strip and its live pitch drawn over
// the notes (`overlay`, given where the roll is scrolled to).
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

private struct FloatingWindowShieldKey: EnvironmentKey { static let defaultValue: UUID? = nil }
extension EnvironmentValues {
    /// The gesture shield of the floating window a view is drawn in (its two-finger scrolls pass it).
    var floatingWindowShield: UUID? {
        get { self[FloatingWindowShieldKey.self] }
        set { self[FloatingWindowShieldKey.self] = newValue }
    }
}

/// Where the roll is scrolled and zoomed to: what an overlay needs to draw on the notes.
struct NoteRollViewport {
    let scrollBeats: Double
    let pointsPerBeat: Double
    /// The pitch at the top row, and each row's height.
    let topPitch: Double
    let rowHeight: Double

    func x(_ beat: Double) -> CGFloat { CGFloat((beat - scrollBeats) * pointsPerBeat) }
    /// The middle of the row of `pitch` (where a note's body is centred).
    func y(_ pitch: Double) -> CGFloat { CGFloat((topPitch - pitch) * rowHeight) }
}

struct TuneNoteEditorView: View {
    /// `page`: the window's NOTES page (TUNE). `face`: inside a plug-in face's screen (PITCHLINE).
    enum Look { case page, face }

    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    let instanceID: UUID
    let look: Look
    /// Leads the tool strip (PITCHLINE's LIVE · NOTES switch).
    let leading: AnyView?
    /// Drawn over the notes, under the playhead, never touched.
    let overlay: ((NoteRollViewport) -> AnyView)?

    init(instanceID: UUID, look: Look = .page, leading: AnyView? = nil, overlay: ((NoteRollViewport) -> AnyView)? = nil) {
        self.instanceID = instanceID
        self.look = look
        self.leading = leading
        self.overlay = overlay
    }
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
    /// Knob turns in progress: the values the selected notes had when the turn began.
    @State private var knobStart: [NoteRef: TunedNote] = [:]
    /// Two fingers are scrolling or zooming: the first finger's edit is taken back.
    @State private var twoFingers = false
    /// Clips this page already asked to detect (asked once each while it is open).
    @State private var asked: Set<UUID> = []
    /// The clips' loudness, for the notes' bodies (worked out once, not on every frame).
    @State private var loudness = NoteLoudnessCache()
    /// A note drag holds the face's scroll still (the face scrolls in a short window).
    @State private var holdsScroll = false

    static let keyboardWidth: CGFloat = 46
    static let rulerHeight: CGFloat = 18
    static let lowestPitch = 24.0, highestPitch = 96.0

    private var channel: Track? { session.noteTuneChannel(instanceID) }

    /// PITCHLINE's crimson on its own NOTES page; the shell's accent on TUNE's.
    private var accent: Color {
        session.isPitchLine(instanceID) ? FaceAccent.pitchLine.color(paletteWatch) : paletteWatch.accent
    }
    /// Writing on an accent fill.
    private var accentInk: Color { session.isPitchLine(instanceID) ? Color.white : paletteWatch.accentInk }
    /// On a face's dark glass (the same in every theme) rather than the shell's panel.
    private var onGlass: Bool { look == .face }
    private var ink: Color { onGlass ? FaceGlass.ink : paletteWatch.textPrimary }
    private var inkSoft: Color { onGlass ? FaceGlass.ink.opacity(0.62) : paletteWatch.textSecondary }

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
                    inspector
                }
            } else {
                message("NOTES WORK ON AUDIO TRACKS",
                        "Put PITCHLINE or TUNE on an audio track to see and edit the notes of its recordings.")
            }
        }
        .background(onGlass ? Color.clear : paletteWatch.panel)
        .onAppear { detectMissing() }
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

    @ViewBuilder private var toolbar: some View {
        if onGlass { glassToolbar } else { pageToolbar }
    }

    /// The face look: one strip on the glass. The tools show their icon, the chosen one its name
    /// too; the actions sit beside the knobs (`glassActions`).
    private var glassToolbar: some View {
        HStack(spacing: 8) {
            if let leading { leading }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    divider
                    key("", icon: "arrow.uturn.backward", on: false, label: "Undo") { session.undo() }
                    key("", icon: "arrow.uturn.forward", on: false, label: "Redo") { session.redo() }
                    divider
                    ForEach(NoteTool.allCases) { t in
                        key(tool == t ? t.rawValue : "", icon: t.symbol, on: tool == t, label: "\(t.rawValue) tool") { tool = t }
                    }
                    divider
                    snapMenu(short: true)
                }
                .padding(.vertical, 6)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
    }

    private func snapMenu(short: Bool) -> some View {
        Menu {
            ForEach(NoteSnap.allCases) { s in
                Button { snap = s } label: {
                    if snap == s { Label(s.rawValue, systemImage: "checkmark") } else { Text(s.rawValue) }
                }
            }
        } label: {
            keyFace(short ? (snap == .semitone ? "SEMI" : snap.rawValue) : "SNAP \(snap.rawValue)", icon: "magnet", on: snap != .off)
        }
        .accessibilityLabel("Pitch snap: \(snap.rawValue)")
    }

    private var pageToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                key("", icon: "arrow.uturn.backward", on: false, label: "Undo") { session.undo() }
                key("", icon: "arrow.uturn.forward", on: false, label: "Redo") { session.redo() }
                divider
                ForEach(NoteTool.allCases) { t in
                    key(t.rawValue, icon: t.symbol, on: tool == t, label: "\(t.rawValue) tool") { tool = t }
                }
                divider
                snapMenu(short: false)
                key("CORRECT", icon: "tuningfork", on: correctOpen, label: "Correct the pitch of the selected notes") {
                    // The panel drops down under the toolbar and slides back up (UI/Motion.swift).
                    Motion.run(.folder) { correctOpen.toggle(); if correctOpen { quantizeOpen = false } }
                }
                key("QUANTIZE", icon: "metronome", on: quantizeOpen, label: "Quantize the selected notes' timing") {
                    Motion.run(.folder) { quantizeOpen.toggle(); if quantizeOpen { correctOpen = false } }
                }
                key("JOIN", icon: "link", on: false, label: "Join the selected notes") { join() }
                key("RESET", icon: "arrow.counterclockwise", on: false, label: "Take every edit off the selected notes") { resetSelected() }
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
        Rectangle().fill(onGlass ? FaceGlass.ink.opacity(0.14) : paletteWatch.divider).frame(width: 1, height: 22).padding(.horizontal, 2)
    }

    @ViewBuilder private func keyFace(_ title: String, icon: String, on: Bool) -> some View {
        if onGlass { glassKeyFace(title, icon: icon, on: on) } else { pageKeyFace(title, icon: icon, on: on) }
    }

    /// A key on the glass: a faint pane, lit with the accent's tint and edge.
    private func glassKeyFace(_ title: String, icon: String?, on: Bool, size: CGFloat = 10) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 11, weight: .bold)) }
            if !title.isEmpty { Text(title).font(.system(size: size, weight: .heavy)).kerning(0.4).lineLimit(1) }
        }
        .foregroundStyle(on ? Color.white : FaceGlass.ink.opacity(0.85))
        .padding(.horizontal, 8).frame(minWidth: 32).frame(height: 28)
        .background(shape.fill(on ? accent.opacity(0.32) : FaceGlass.ink.opacity(0.07)))
        .overlay(shape.strokeBorder(on ? accent : FaceGlass.ink.opacity(0.12), lineWidth: on ? 1.5 : 1))
        .contentShape(Rectangle())
    }

    private func pageKeyFace(_ title: String, icon: String?, on: Bool, size: CGFloat = 10, height: CGFloat = 28) -> some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 11, weight: .bold)) }
            if !title.isEmpty { Text(title).font(.system(size: size, weight: .bold)).kerning(0.4).lineLimit(1) }
        }
        .foregroundStyle(on ? accent : paletteWatch.textPrimary)
        .padding(.horizontal, icon == nil ? 4 : 9).frame(minWidth: 32).frame(height: height)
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
                            if let overlay {
                                overlay(NoteRollViewport(scrollBeats: scrollBeats, pointsPerBeat: pointsPerBeat,
                                                         topPitch: topPitch, rowHeight: rowHeight))
                                    .frame(width: gridW, height: gridH)
                                    .allowsHitTesting(false)
                            }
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
                        .accessibilityElement()
                        .accessibilityLabel("Notes of \(channel.name)")
                        .accessibilityValue(selection.isEmpty ? "No notes selected" : "\(ParameterDisplay.count(selection.count, "note")) selected")
                    }
                }
                .onAppear { placeOnce(items: items, regions: regions, height: gridH) }
                .onChange(of: items.count) { _ in placeOnce(items: items, regions: regions, height: gridH) }
            }
            .background(onGlass ? Color.clear : paletteWatch.well)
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
        if let first = regions.first { scrollBeats = max(0, first.startBeats - 1) }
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
                let fill = selected ? accent : (edited ? Hardware.amber : color)
                let body = blob(it, rect: r)
                layer.fill(body, with: .color(fill.opacity(selected ? 0.85 : 0.65)))
                layer.stroke(body, with: .color(fill), lineWidth: selected ? 1.5 : 1)
                // The pitch line as it will sound.
                layer.stroke(pitchLine(it), with: .color(ink.opacity(0.9)), lineWidth: 1.2)
                if r.width > 40 && rowHeight >= 10 {
                    let name = Text(NoteTuneDoc.name(Int(it.note.targetPitch.rounded())))
                        .font(.system(size: max(7, min(10, CGFloat(rowHeight) * 0.6)), weight: .bold))
                        .foregroundColor(selected ? accentInk : Color.black.opacity(0.75))
                    layer.draw(name, at: CGPoint(x: max(r.minX, band.minX) + 4, y: r.midY), anchor: .leading)
                }
            }
        }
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
        .background(onGlass ? FaceGlass.ink.opacity(0.05) : paletteWatch.panelRaised)
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture(coordinateSpace: .local).onEnded { v in session.locate(beats: beat(v.location.x)) })
        .accessibilityLabel("Bars. Tap to move the playhead")
    }

    // MARK: Gestures on the notes

    struct NoteDrag {
        enum Mode { case undecided, pitch, time, length, lengthStart, value, marquee, split }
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
        releaseScroll()
    }

    /// On a face: the scroll it may sit in keeps still while a finger edits the notes (the same
    /// hold a knob's turn takes, UI/KnobScrollGuard.swift).
    private func holdScroll() {
        guard onGlass, !holdsScroll else { return }
        holdsScroll = true
        KnobTurnActivity.begin()
    }

    private func releaseScroll() {
        guard holdsScroll else { return }
        holdsScroll = false
        KnobTurnActivity.end()
    }

    private func dragChanged(_ g: DragGesture.Value, items: [NoteItem]) {
        guard !twoFingers else { return }
        if drag == nil {
            holdScroll()
            let p = g.startLocation
            if let it = hit(p, items: items) {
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
        case .undecided, .split: break
        }
    }

    private func dragEnded(_ g: DragGesture.Value, items: [NoteItem]) {
        defer { drag = nil; marquee = nil; releaseScroll() }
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

    // MARK: Inspector (the selected notes' values, on virtual knobs)

    private var inspector: some View {
        let notes = currentNotes(selection)
        let first = primary(notes)
        let on = first != nil
        return HStack(spacing: onGlass ? 8 : 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(on ? "\(notes.count) NOTE\(notes.count == 1 ? "" : "S")" : "NO NOTE SELECTED")
                    .font(Hardware.label(10)).foregroundStyle(paletteWatch.textPrimary)
                if let f = first {
                    Text("\(NoteTuneDoc.name(Int(f.targetPitch.rounded()))) \(cents(f.targetPitch))")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(accent)
                } else {
                    Text("Tap a note, or drag a box round several").font(.system(size: 10)).foregroundStyle(paletteWatch.textSecondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: onGlass ? 104 : 150, alignment: .leading)
            knob("PITCH", first?.pitchShift ?? 0, range: -12...12, text: { String(format: "%+.2f st", $0) }, on: on, label: "Note Pitch") { s, v, n in
                n.pitchShift = s.pitchShift + (v - (knobStartValue(\.pitchShift) ?? v))
            }
            knob("DRIFT", first?.drift ?? 1, range: TunedNote.driftRange, text: { "\(Int(($0 * 100).rounded())) %" }, on: on, label: "Note Drift") { _, v, n in n.drift = v }
            knob("VIBRATO", first?.vibrato ?? 1, range: TunedNote.vibratoRange, text: { "\(Int(($0 * 100).rounded())) %" }, on: on, label: "Note Vibrato") { _, v, n in n.vibrato = v }
            knob("FORMANT", first?.formant ?? 0, range: TunedNote.formantRange, text: { String(format: "%+.1f st", $0) }, on: on, label: "Note Formant") { _, v, n in n.formant = v }
            knob("LEVEL", first?.gain ?? 0, range: TunedNote.gainRange, text: { String(format: "%+.1f dB", $0) }, on: on, label: "Note Level") { _, v, n in n.gain = v }
            knob("LENGTH", log2(first?.stretch ?? 1), range: -2...2, text: { "\(Int((pow(2, $0) * 100).rounded())) %" }, on: on, label: "Note Length") { _, v, n in n.stretch = pow(2, v) }
            Spacer(minLength: 0)
            if onGlass { glassActions }
        }
        .padding(.horizontal, onGlass ? 10 : 12).padding(.vertical, 6)
        .frame(height: 74)
        .background(inspectorFill)
    }

    @ViewBuilder private var inspectorFill: some View {
        if onGlass {
            // A tray set into the bottom of the glass: the knobs and keys stand on the face's own
            // surface, so their writing reads in every tone (the glass stays dark in all of them).
            // (Its rounded foot runs past the glass's edge, which cuts it square.)
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(paletteWatch.panel)
                .padding(.horizontal, 4)
                .padding(.bottom, -12)
        } else {
            NeuBar(fill: paletteWatch.panel)
        }
    }

    /// The face look's actions, two rows of three beside the knobs (the page has them in its
    /// toolbar).
    private var glassActions: some View {
        let bypassed = channel.map { session.noteTuneBypassed(trackID: $0.id) } ?? false
        return VStack(spacing: 4) {
            HStack(spacing: 4) {
                action("CORRECT", on: correctOpen, label: "Correct the pitch of the selected notes") {
                    Motion.run(.folder) { correctOpen.toggle(); if correctOpen { quantizeOpen = false } }
                }
                action("QUANTIZE", on: quantizeOpen, label: "Quantize the selected notes' timing") {
                    Motion.run(.folder) { quantizeOpen.toggle(); if quantizeOpen { correctOpen = false } }
                }
                action("JOIN", on: false, label: "Join the selected notes") { join() }
            }
            HStack(spacing: 4) {
                action("RESET", on: false, label: "Take every edit off the selected notes") { resetSelected() }
                action(bypassed ? "A · ORIG" : "B · EDIT", on: bypassed,
                       label: bypassed ? "Hearing the recording as it was. Tap to hear the edits" : "Hearing the edits. Tap to hear the recording as it was") {
                    if let channel { session.setNoteTuneBypass(trackID: channel.id, !bypassed) }
                }
                action("DETECT", on: false, label: "Find the notes again (edits are cleared)") { detectAgain() }
            }
        }
        .fixedSize()
    }

    private func action(_ title: String, on: Bool, label: String, run: @escaping () -> Void) -> some View {
        Button(action: run) { pageKeyFace(title, icon: nil, on: on, size: 8.5, height: 26).frame(width: 60) }
            .shellKeyPress()
            .accessibilityLabel(label)
    }

    private func detectAgain() {
        guard let channel else { return }
        for id in Set(session.noteTuneRegions(channel.id).compactMap(\.audioClipID)) { session.detectNotes(clipID: id, again: true) }
        selection.removeAll()
    }

    private func cents(_ p: Double) -> String {
        let c = Int(((p - p.rounded()) * 100).rounded())
        return c == 0 ? "±0 ¢" : String(format: "%+d ¢", c)
    }

    private func knobStartValue(_ key: KeyPath<TunedNote, Double>) -> Double? {
        primary(knobStart).map { $0[keyPath: key] }
    }

    /// The note the inspector shows: the earliest selected one.
    private func primary(_ notes: [NoteRef: TunedNote]) -> TunedNote? {
        notes.values.min { a, b in a.targetStart != b.targetStart ? a.targetStart < b.targetStart : a.id.uuidString < b.id.uuidString }
    }

    /// A virtual knob over the selected notes: turning sets the value on every selected note
    /// (pitch moves them all by the same interval).
    private func knob(_ title: String, _ value: Double, range: ClosedRange<Double>, text: @escaping (Double) -> String, on: Bool,
                      label: String, set: @escaping (TunedNote, Double, inout TunedNote) -> Void) -> some View {
        let lo = range.lowerBound, hi = range.upperBound
        let norm = min(max((value - lo) / (hi - lo), 0), 1)
        let defaultValue: Double = {
            switch title {
            case "DRIFT", "VIBRATO": return 1
            default: return 0
            }
        }()
        return VirtualKnob(normalized: norm, onChange: { v in
            guard on else { return }
            let value = lo + v * (hi - lo)
            let start = knobStart.isEmpty ? currentNotes(selection) : knobStart
            let d = NoteDrag(mode: .value, item: nil, start: start, origin: .zero)
            write(d, label, live: !knobStart.isEmpty) { s, n in set(s, value, &n) }
        }, label: title, valueText: on ? text(value) : "—", cap: paletteWatch.control,
           fill: on ? accent : paletteWatch.textDisabled, diameter: 32,
           origin: lo < 0 && hi > 0 ? (0 - lo) / (hi - lo) : 0,
           defaultNormalized: (defaultValue - lo) / (hi - lo),
           onBegin: { if on { knobStart = currentNotes(selection) } },
           onEnd: {
               if on && !knobStart.isEmpty { session.edit(label) { _ in } }
               knobStart = [:]
           })
        .opacity(on ? 1 : 0.5)
        .allowsHitTesting(on)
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
