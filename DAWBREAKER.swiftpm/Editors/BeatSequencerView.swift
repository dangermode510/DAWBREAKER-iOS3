// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers

// MARK: - The Step Sequencer grid (rebuilt 2026-11-09, drum-machine pad look 2026-11-10)
//
// Lives in its pop-up window (UI/BeatSequencerWindow.swift). Every lane is a Q-Sampler track
// whose steps are notes kept in the lane (Model/BeatGrid.swift); MIDI clips are made only by
// PIANO ROLL. The shell's soft (neumorphic) look: raised keys and pads, pressed-in
// wells, a lit step pressed in and filled with its lane's colour.
//
//   toolbar   ON / OFF (off: the steps stop, the arrangement's clips play) · KIT ◀ ▶ · PATTERN ◀ ▶ · STEPS 16 / 32 / 64 · SWING key + knob · HUMANIZE key + knob ·
//             QUANTIZE · VEL (new steps) · FILES (sounds from the Files app) · PIANO ROLL (every lane
//             that is on hands its steps over as a MIDI clip on its own track and the sequencer
//             turns OFF: at the cycle's first bar, else the lane's first free spot from bar 1) · CLEAR
//   ruler     bar.beat numbers; a line to where the song is in the looping pattern (the only part
//             that follows the song position). Lanes that are on play the pattern (through the
//             cycle, or from bar 1) with the clips they made held quiet, window open or closed;
//             lanes that are off play their clips. 2 bars show; stretch the window and all 4 bars show,
//             the keys filling the width (BeatViewport). While 2 bars show, two fingers sideways
//             (or a trackpad / mouse scroll) move to bars 3–4. Steps past the length show dimmed
//             and empty; lighting one makes the pattern long enough to hold it.
//   a lane    its pad (name + sound in the lane's colour; tap: pick + hear) · ROLL (this lane's clip,
//             the lane turns off; UPDATE + NEW once it is back on with a clip out) · VOL / PAN ·
//             lamp (the sequencer's own on / off, never the track's mute) · the keys · dice · ✕.
//             Drop a sound on a lane (Library, or a file from the Files app): the lane plays it,
//             its pattern kept (on its track header in the Tracks area too).
//   keys      tap: on / off · drag along the lane: paint · pull DOWN on a key (finger, trackpad or
//             mouse): note repeats, 2 … 8 (an unlit key lights first), push back up: fewer.
//   velocity  under the lanes, the picked lane's lit steps as bars: drag up / down (or across) to
//             draw velocities; RANDOMIZE gives every lit step a new one.
//   lane menu Fill Every Step / 2 / 4, Randomize, Randomize Velocity, Humanize, Quantize, Clear,
//             Make Clip and Open in Piano Roll (or Update Clip / New Clip), Replace Sound from Files…,
//             Audio FX…, Remove Lane (a lane that made clips leaves as a plain track with them).
//   below     drop sounds or a folder (or tap to pick in Files) to add lanes.
//
// Every edit is one undo step (a drag too). Nothing sits over anything else: the toolbar, the
// ruler, each lane and the velocity lane are their own rows; one Canvas draws a lane's keys.

/// The sequencer's accent (lit toolbar keys, knobs) and the lane lamp.
enum BeatLook {
    static let red = Color(red: 0.90, green: 0.33, blue: 0.24)
    static let green = Color(red: 0.62, green: 0.95, blue: 0.30)
    /// A lane playing its pattern over its clips in the arrangement (Model/PlaybackModes.swift).
    static let amber = PlaybackModeLook.amber
}

/// The palette's colours, resolved once a redraw for the Canvases (keys, ruler, velocity bars).
struct BeatPaint {
    let key: Color
    /// Laid over every other beat's keys so the beats read at a glance.
    let groupShade: Color
    let light: Color
    let dark: Color
    let well: Color
    let text: Color
    let dim: Color

    init(_ p: ColorPalette) {
        key = p.control
        groupShade = p.isLight ? Color.black.opacity(0.06) : Color.white.opacity(0.045)
        light = Neu.light(p)
        dark = Neu.dark(p)
        well = p.well
        text = p.textPrimary
        dim = p.textSecondary
    }

    /// A soft key standing out of the well: shade down-right, glow up-left, then the face.
    func raised(_ ctx: GraphicsContext, _ r: CGRect, corner: CGFloat, face: Color) {
        ctx.fill(Path(roundedRect: r.offsetBy(dx: 1.5, dy: 1.5), cornerRadius: corner), with: .color(dark))
        ctx.fill(Path(roundedRect: r.offsetBy(dx: -1, dy: -1), cornerRadius: corner), with: .color(light))
        ctx.fill(Path(roundedRect: r, cornerRadius: corner), with: .color(face))
    }

    /// A key pressed into the well: its face, with the shade inside its upper-left edge.
    func pressed(_ ctx: GraphicsContext, _ r: CGRect, corner: CGFloat, face: Color) {
        let body = Path(roundedRect: r, cornerRadius: corner)
        ctx.fill(body, with: .color(well))
        ctx.fill(body, with: .color(face))
        var inner = ctx
        inner.clip(to: body)
        inner.stroke(Path(roundedRect: r.offsetBy(dx: 1.5, dy: 1.5).insetBy(dx: -1, dy: -1), cornerRadius: corner + 1),
                     with: .color(dark), lineWidth: 3)
    }
}

/// Sounds dropped from outside the app (the Files app) on the sequencer: the shared outside-file
/// drop (UI/DragPayload.swift). Library drops travel as `DragPayload` text instead.
typealias BeatFileDrop = FileDrop

/// The grid's sideways scroll, kept out of the sequencer's view state (R SEQ REDRAW): only the
/// ruler, each lane's keys and the velocity bars watch it, so a scroll step redraws those
/// Canvases and nothing else (never the toolbar, the lane pads and knobs, the window or the
/// Tracks area). Held in `@State`, never `@StateObject`, so the sequencer itself doesn't watch it.
/// Two fingers down is a plain value the key drags read: fingers landing or lifting redraw nothing.
final class BeatScroll: ObservableObject {
    @Published private(set) var x: CGFloat = 0
    var twoFingers = false
    /// The grid's width last laid out (the page keys jump by it); a plain value, never watched.
    private(set) var available: CGFloat = 0

    func noteAvailable(_ a: CGFloat) { available = a }

    /// Scroll so step `i` is the first shown (a page key).
    func show(step i: Int) {
        let target = CGFloat(i) * BeatViewport(available: available, scroll: 0).keyWidth
        scroll(by: x - target, available: available)
    }

    /// Two fingers moved `dx` sideways over a grid `available` points wide.
    func scroll(by dx: CGFloat, available: CGFloat) {
        let next = BeatViewport(available: available, scroll: x).scrolled(by: dx).scroll
        if next != x { x = next }
        ScrollMotion.moved(.sequencer)
    }
}

/// Builds its content from the grid's viewport, watching the scroll on its own: the only views a
/// sideways scroll step redraws.
struct BeatScrolled<Content: View>: View {
    @ObservedObject var scroll: BeatScroll
    let available: CGFloat
    @ViewBuilder let content: (BeatViewport) -> Content

    var body: some View { content(BeatViewport(available: available, scroll: scroll.x)) }
}

struct BeatSequencerView: View {
    let mainID: UUID
    /// The pop-up window's gesture shield (its own two-finger scroll isn't blocked by it).
    var shieldID: UUID? = nil
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How far the grid is scrolled sideways, and whether two fingers (or a trackpad scroll) are
    /// on it: key drags stand aside (BeatScroll, watched only by the keys and the ruler).
    @State private var scroll = BeatScroll()
    /// The toolbar's sideways scroll, for its always-shown bar (only the bar watches it).
    @State private var toolbarBar = ScrollSpanBox()
    /// The Files picker: open, and the lane it fills (nil = new lanes).
    @State private var importing = false
    @State private var importRow: UUID? = nil
    /// The lane a sound is being dragged over (it lights).
    @State private var dropLane: UUID? = nil

    static let headerWidth: CGFloat = 348
    static let sideWidth: CGFloat = 44
    /// Every lane is one row: its header (lamp, chevron, icon, name, M, S, VOL / PAN, ROLL, menu),
    /// its keys and its side keys. Subrows and automation rows sit under it at their own height.
    static let laneRowHeight: CGFloat = 64
    static let laneHeight: CGFloat = laneRowHeight
    static let subrowHeight: CGFloat = 46
    static let autoRowHeight: CGFloat = 46
    static let rulerHeight: CGFloat = 30
    static let velocityHeight: CGFloat = 92
    static let inspectorWidth: CGFloat = 268

    /// A lane's height with the window's vertical zoom (Shrink / Grow lanes on the edit bar).
    private var rowHeight: CGFloat { (Self.laneRowHeight * CGFloat(session.stepSeq.laneHeightScale)).rounded() }

    // Redraws on drag steps too (Model/GestureBox.swift), and on the window's edit state.
    var body: some View { Watching(session.gesture) { Watching(session.stepSeq) { gestureBody } } }

    @ViewBuilder private var gestureBody: some View {
        let _ = session.structureVersion
        let p = session.project
        if let main = p.track(mainID), let s = main.sequencer {
            let rows = p.sequencerRows(mainID)
            VStack(spacing: 0) {
                toolbar(main: main, settings: s, rows: rows)
                editBar(settings: s, rows: rows)
                // Step Input (Step Recording): its own row while it enters into this sequencer.
                if session.stepInputShows(.sequencer(mainID: mainID, rowID: mainID)) { StepInputBar(box: session.stepInput) }
                HStack(spacing: 0) {
                    grid(settings: s, rows: rows)
                    if session.stepSeq.inspectorShown {
                        StepInspector(mainID: mainID, settings: s, rows: rows, state: session.stepSeq)
                            .frame(width: Self.inspectorWidth)
                            .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                    }
                }
            }
            .background(palette.panel)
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
            Text("This stack has no step sequencer.").font(.system(size: 12)).foregroundStyle(palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(palette.panel)
        }
    }

    private func grid(settings s: BeatSequencer, rows: [Track]) -> some View {
        let paint = BeatPaint(palette)
        return GeometryReader { geo in
            let available = max(60, geo.size.width - Self.headerWidth - Self.sideWidth)
            let _ = scroll.noteAvailable(available)
            VStack(spacing: 0) {
                BeatScrolled(scroll: scroll, available: available) { view in ruler(settings: s, rows: rows, view: view, paint: paint) }
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            VStack(spacing: 0) {
                                lane(row, settings: s, available: available, paint: paint)
                                if row.seqLane?.expanded == true { subrows(row, settings: s, available: available, paint: paint) }
                            }
                        }
                        autoRows(settings: s, rows: rows, available: available, paint: paint)
                        dropRow(empty: rows.isEmpty)
                    }
                }
                .stillWhileKnobsTurn()      // the lanes' VOL / PAN knobs turn; the list doesn't scroll
                .reportsScrollMotion(.sequencer)
                if let row = velocityRow(rows) {
                    velocityLane(row, settings: s, available: available, paint: paint)
                }
            }
            // Two fingers sideways (or a trackpad / mouse scroll) move the grid through the steps
            // while 2 bars show. Up / down stays with the lane list. Only BeatScroll's watchers redraw.
            .overlay(RollGestures(onPinch: { _, _, _ in }, onPan: { dx, _ in
                guard dx != 0 else { return }
                scroll.scroll(by: dx, available: available)
            }, onTwoFingers: { on in scroll.twoFingers = on }, shieldID: shieldID))
        }
    }

    // MARK: Toolbar

    /// The toolbar scrolls sideways (two fingers, trackpad, mouse wheel) when the window is too
    /// narrow for it, with an always-shown scroll bar under it (UI/ShownScrollBar.swift): drag the
    /// thumb or tap the bar. A scroll moves the toolbar alone; only the bar redraws.
    private func toolbar(main: Track, settings s: BeatSequencer, rows: [Track]) -> some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                ScrollView(.horizontal, showsIndicators: false) {
                    toolbarRow(main: main, settings: s, rows: rows)
                        .frame(minWidth: geo.size.width, alignment: .leading)
                        .feedsScrollBars(x: toolbarBar, y: nil)
                }
                .stillWhileKnobsTurn()
                .reportsScrollMotion(.sequencer)
            }
            .frame(height: 56)
            ShownScrollBar(box: toolbarBar, axis: .horizontal)
                .padding(.horizontal, 12)
                .frame(height: ShownScrollBar.room)
        }
        .background(NeuBar(fill: palette.panel))
    }

    private func toolbarRow(main: Track, settings s: BeatSequencer, rows: [Track]) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(main.name).font(.system(size: 13, weight: .bold)).foregroundStyle(palette.textPrimary).lineLimit(1)
                Text("\(rows.count) LANE\(rows.count == 1 ? "" : "S")").font(.system(size: 9, weight: .medium))
                    .foregroundStyle(palette.textSecondary).lineLimit(1)
            }
            .frame(width: 64, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { session.select(mainID) }
            powerKey(settings: s)
            StepKitPatternStrip(mainID: mainID, settings: s)
            lengthControl(settings: s)
            rateControls(settings: s)
            halfTimeKey(settings: s)
            grooveControls(settings: s)
            velocityMenu
            recordControls
            Group {
                textKey("FILES", lit: false, name: "Add sounds from the Files app") { importRow = nil; importing = true }
                textKey("PIANO ROLL", lit: false, name: "Make MIDI clips of every lane that is on and open them in the piano roll") {
                    session.placeSequencerClips(mainID: mainID, focus: velocityRow(rows)?.id)
                }
                Spacer(minLength: 4)
                iconKey("sidebar.right", lit: session.stepSeq.inspectorShown, name: "Pattern, Row and Step inspector") {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.9)) { session.stepSeq.inspectorShown.toggle() }
                }
                textKey("CLEAR", lit: false, name: "Clear every lane's steps") { session.clearSequencerPattern(mainID: mainID) }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 56)
    }

    /// ON / OFF: whether the steps play (Model/PlaybackModes.swift). Off, every lane's track plays
    /// its clips in the arrangement while the pattern changes; PIANO ROLL turns it off. One fixed
    /// width, so the keys after it never shift as it flips.
    private func powerKey(settings s: BeatSequencer) -> some View {
        let on = !s.stepsOff
        return Button { session.toggleSequencerPower(mainID: mainID) } label: {
            HStack(spacing: 4) {
                Image(systemName: "power").font(.system(size: 11, weight: .bold))
                Text(on ? "ON" : "OFF").font(.system(size: 10, weight: .bold)).kerning(0.4)
            }
            .foregroundStyle(on ? .white : palette.textPrimary)
            .frame(width: Self.powerKeyWidth, height: 32)
            .neuKey(on: on, fill: palette.control, onFill: BeatLook.red, corner: 8, depth: 2)
            .contentShape(Rectangle())
        }
        .shellKeyPress()
        .accessibilityLabel("Step sequencer on or off: off, the arrangement's clips play")
        .accessibilityValue(on ? "On" : "Off")
    }

    static let powerKeyWidth: CGFloat = 62

    /// STEPS: − / + one step, or a length from the 3-, 4-, 5- and 7-step families (1 … 64).
    private func lengthControl(settings s: BeatSequencer) -> some View {
        HStack(spacing: 3) {
            key(icon: "minus", name: "One step shorter", enabled: s.steps > 1) { session.setPatternLength(mainID: mainID, steps: s.steps - 1) }
            Menu {
                ForEach(BeatSequencer.lengthFamilies, id: \.title) { family in
                    Section("\(family.title)-step lengths") {
                        ForEach(family.steps, id: \.self) { n in
                            Button { session.setPatternLength(mainID: mainID, steps: n) } label: {
                                if n == s.steps { MenuCheckedLabel("\(n) steps") } else { Text("\(n) steps") }
                            }
                        }
                    }
                }
            } label: { dropChip("STEPS", "\(s.steps)", width: 58) }
            .accessibilityLabel("Pattern length, \(s.steps) steps")
            key(icon: "plus", name: "One step longer", enabled: s.steps < BeatSequencer.maxSteps) { session.setPatternLength(mainID: mainID, steps: s.steps + 1) }
        }
        .padding(3)
        .neuInset(palette.well, corner: 9, depth: 1.5)
    }

    /// RATE (any straight, dotted or triplet note value) and DIRECTION (seven ways through the steps).
    private func rateControls(settings s: BeatSequencer) -> some View {
        HStack(spacing: 3) {
            Menu {
                ForEach(StepRate.Feel.allCases, id: \.self) { feel in
                    Section(feel.rawValue.capitalized) {
                        ForEach(StepRate.all.filter { $0.feel == feel }, id: \.self) { r in
                            Button {
                                session.setPatternSettings(mainID: mainID, label: "Pattern rate") { $0.rate = r == .sixteenth ? nil : r; $0.halfTime = false }
                            } label: {
                                if r == s.stepRate { MenuCheckedLabel(r.label) } else { Text(r.label) }
                            }
                        }
                    }
                }
            } label: { dropChip("RATE", s.stepRate.label, width: 58) }
            .accessibilityLabel("Step rate, \(s.stepRate.label)")
            Menu {
                ForEach(StepDirection.allCases) { d in
                    Button {
                        session.setPatternSettings(mainID: mainID, label: "Pattern direction") { $0.direction = d == .forward ? nil : d }
                    } label: {
                        if d == (s.direction ?? .forward) { MenuCheckedLabel(d.title) } else { Label(d.title, systemImage: d.icon) }
                    }
                }
            } label: { dropChip("DIRECTION", (s.direction ?? .forward).title, width: 92) }
            .accessibilityLabel("Direction, \((s.direction ?? .forward).title)")
        }
        .padding(3)
        .neuInset(palette.well, corner: 9, depth: 1.5)
    }

    /// LIVE REC (notes played while the song plays land in the picked lane), LEARN (add lanes for
    /// new notes, reassign the picked lane's note, or add an automation row for a moved control)
    /// and MIDI OUT (hear steps as they are edited).
    private var recordControls: some View {
        let st = session.stepSeq
        return HStack(spacing: 6) {
            textKey("LIVE REC", lit: st.liveRecord, name: "Live record into the picked lane while playing") { session.setSequencerLiveRecord(!st.liveRecord) }
                .dawContextMenu {
                    Button { st.quantizeRecording.toggle() } label: {
                        if st.quantizeRecording { MenuCheckedLabel("Quantize to Steps") } else { Text("Quantize to Steps") }
                    }
                }
            Menu {
                ForEach(StepLearn.allCases, id: \.self) { l in
                    Button { st.learn = l } label: {
                        let title = l == .off ? "Learn Off" : (l == .add ? "Learn Add: new notes add lanes" : "Learn Assign: a note sets the picked lane")
                        if st.learn == l { MenuCheckedLabel(title) } else { Text(title) }
                    }
                }
            } label: {
                Text(st.learn == .off ? "LEARN" : (st.learn == .add ? "LEARN ADD" : "LEARN ASSIGN")).font(.system(size: 10, weight: .bold)).kerning(0.4)
                    .foregroundStyle(st.learn != .off ? .white : palette.textPrimary)
                    .padding(.horizontal, 10).frame(height: 32)
                    .neuKey(on: st.learn != .off, fill: palette.control, onFill: BeatLook.red, corner: 8, depth: 2)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Learn")
            .accessibilityValue(st.learn.rawValue)
            textKey("MIDI OUT", lit: st.auditionEdits, name: "Hear steps as they are edited") { st.auditionEdits.toggle() }
        }
    }

    /// HALF TIME: the pattern at half speed (each step an 1/8, twice the bars, same tempo).
    private func halfTimeKey(settings s: BeatSequencer) -> some View {
        textKey("HALF TIME", lit: s.halfTime, name: "Half time: the pattern plays at half speed, twice the bars") {
            session.toggleSequencerHalfTime(mainID: mainID)
        }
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
                textKey(s.swingEighths == true ? "8THS" : "16THS", lit: false, name: "Swing on 8ths or 16ths") {
                    session.setPatternSettings(mainID: mainID, label: s.swingEighths == true ? "Swing on 16ths" : "Swing on 8ths") {
                        $0.swingEighths = $0.swingEighths == true ? nil : true
                    }
                }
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
            ForEach(NoteVelocity.menu, id: \.self) { v in
                Button { session.noteVelocity = v } label: {
                    if session.noteVelocity == v { MenuCheckedLabel("New steps: \(MIDIValueDisplay.current.text(v))") } else { Text("New steps: \(MIDIValueDisplay.current.text(v))") }
                }
            }
        } label: { dropChip("VEL", MIDIValueDisplay.current.text(session.noteVelocity), width: 52) }
        .accessibilityLabel("Velocity of new steps")
    }

    private func dropChip(_ title: String, _ value: String, width: CGFloat) -> some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: ShellType.floor, weight: .semibold)).foregroundStyle(palette.textSecondary).lineLimit(1)
                Text(value).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.textPrimary).lineLimit(1).minimumScaleFactor(0.6)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.textSecondary)
        }
        .padding(.horizontal, 7)
        .frame(width: width, height: 34)
        .neuRaised(palette.control, corner: 7, depth: 2)
        .contentShape(Rectangle())
    }

    private func key(icon: String, name: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(enabled ? palette.textPrimary : palette.textDisabled)
                .frame(width: 26, height: 34)
                .neuRaised(palette.control, corner: 7, depth: enabled ? 2 : 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(name)
    }

    private func textKey(_ title: String, lit: Bool, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 10, weight: .bold)).kerning(0.4)
                .foregroundStyle(lit ? .white : palette.textPrimary)
                .padding(.horizontal, 10).frame(height: 32)
                .neuKey(on: lit, fill: palette.control, onFill: BeatLook.red, corner: 8, depth: 2)
                .contentShape(Rectangle())
        }
        .shellKeyPress()
        .accessibilityLabel(name)
        .accessibilityValue(lit ? "On" : "Off")
    }

    private func iconKey(_ icon: String, lit: Bool, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(lit ? .white : palette.textPrimary)
                .frame(width: 36, height: 32)
                .neuKey(on: lit, fill: palette.control, onFill: BeatLook.red, corner: 8, depth: 2)
                .contentShape(Rectangle())
        }
        .shellKeyPress()
        .help(name)
        .accessibilityLabel(name)
        .accessibilityValue(lit ? "On" : "Off")
    }

    // MARK: The edit bar

    /// The edit modes, then what acts on the picked lane in the picked mode (rotate, randomize,
    /// reset), the lanes' height and the pages (cut / copy / paste / clear a page on every lane).
    private func editBar(settings s: BeatSequencer, rows: [Track]) -> some View {
        let st = session.stepSeq
        let row = velocityRow(rows)
        let pages = max(1, (s.steps + BeatSequencer.stepsPerBar - 1) / BeatSequencer.stepsPerBar)
        return HStack(spacing: 8) {
            StepModeBar(state: st)
                .frame(maxWidth: .infinity)
            if let row {
                HStack(spacing: 3) {
                    key(icon: "arrow.left", name: "Rotate \(row.name)'s \(st.mode.title) left") { rotate(row, st.mode, -1) }
                    key(icon: "arrow.right", name: "Rotate \(row.name)'s \(st.mode.title) right") { rotate(row, st.mode, 1) }
                    key(icon: "die.face.5", name: "Randomize \(row.name)'s \(st.mode.title)") {
                        session.randomizeSteps(mainID: mainID, rowID: row.id, mode: st.mode)
                    }
                    key(icon: "arrow.counterclockwise", name: "Reset \(row.name)'s \(st.mode.title)", enabled: st.mode != .onOff) {
                        session.resetSteps(mainID: mainID, rowID: row.id, mode: st.mode)
                    }
                }
                .padding(3)
                .neuInset(palette.well, corner: 9, depth: 1.5)
            }
            HStack(spacing: 3) {
                key(icon: "rectangle.compress.vertical", name: "Shorter lanes", enabled: st.laneHeightScale > 0.75) { st.laneHeightScale = max(0.75, st.laneHeightScale - 0.25) }
                key(icon: "rectangle.expand.vertical", name: "Taller lanes", enabled: st.laneHeightScale < 2) { st.laneHeightScale = min(2, st.laneHeightScale + 0.25) }
            }
            .padding(3)
            .neuInset(palette.well, corner: 9, depth: 1.5)
            StepPageStrip(mainID: mainID, pages: pages, density: pageDensity(rows, settings: s, pages: pages)) { p in
                scroll.show(step: p * BeatSequencer.stepsPerBar)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
        .background(NeuBar(fill: palette.panel))
    }

    /// On/Off rotates the whole lane (every value with its step); another mode rotates that mode alone.
    private func rotate(_ row: Track, _ mode: StepEditMode, _ k: Int) {
        if mode == .onOff { session.rotateSequencer(mainID: mainID, rowID: row.id, by: k) } else { session.rotateSubrow(mainID: mainID, rowID: row.id, mode: mode, by: k) }
    }

    /// How full each page is (lit steps over all the lanes' steps on it).
    private func pageDensity(_ rows: [Track], settings s: BeatSequencer, pages: Int) -> [Double] {
        guard !rows.isEmpty else { return Array(repeating: 0, count: pages) }
        var lit = Array(repeating: 0, count: pages)
        for row in rows {
            for (i, st) in laneSteps(row, settings: s).enumerated() where st.on && i < pages * BeatSequencer.stepsPerBar { lit[i / BeatSequencer.stepsPerBar] += 1 }
        }
        return lit.map { Double($0) / Double(rows.count * BeatSequencer.stepsPerBar) }
    }

    // MARK: Ruler

    private func ruler(settings s: BeatSequencer, rows: [Track], view: BeatViewport, paint: BeatPaint) -> some View {
        let span = hopSpan
        let hint = view.barsShown == 4 ? "SHRINK THE WINDOW FOR 2 BARS"
            : (view.contentWidth > view.width + 0.5 ? "STRETCH THE WINDOW FOR 4 BARS · 2 FINGERS SIDEWAYS FOR BARS 3–4" : "STRETCH THE WINDOW FOR 4 BARS")
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(view.barsShown) BARS SHOWN · \(view.barsText) · \(s.steps) STEPS\(s.halfTime ? " · HALF TIME" : "")")
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(paint.dim).lineLimit(1)
                Text(hint)
                    .font(.system(size: ShellType.floor, weight: .medium)).foregroundStyle(paint.dim.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .padding(.leading, 12)
            .frame(width: Self.headerWidth, alignment: .leading)
            TransportReader(clock.position) { t in
                let at = BeatGrid.position(songBeat: t.positionBeats, start: span.start, end: span.end, steps: s.steps,
                                           stepBeats: s.playedStepBeats)
                Canvas { ctx, size in
                    for i in view.visibleSteps where i % 4 == 0 {
                        let x = view.x(ofStep: i) + 3
                        let barN = i / 16 + 1, beat = (i % 16) / 4 + 1
                        let label = beat == 1 ? "\(barN)" : "\(barN).\(beat)"
                        let past = i >= s.steps
                        ctx.draw(Text(label).font(.system(size: beat == 1 ? 13 : 11, weight: beat == 1 ? .bold : .medium))
                                    .foregroundColor(past ? paint.dim.opacity(0.5) : (beat == 1 ? paint.text : paint.dim)),
                                 at: CGPoint(x: x, y: 11), anchor: .leading)
                    }
                    let track = CGRect(x: 0, y: size.height - 6, width: size.width, height: 4)
                    ctx.fill(Path(roundedRect: track, cornerRadius: 2), with: .color(paint.well))
                    if let at {
                        let w = min(size.width, CGFloat(at) * view.keyWidth - view.scroll)
                        if w > 0 { ctx.fill(Path(roundedRect: CGRect(x: 0, y: track.minY, width: w, height: track.height), cornerRadius: 2), with: .color(BeatLook.red)) }
                    }
                }
                .clipped()
            }
            .frame(width: view.width, height: Self.rulerHeight)
            Spacer(minLength: 0)
        }
        .frame(height: Self.rulerHeight)
        .accessibilityHidden(true)
    }

    // MARK: A lane

    /// The keys a lane shows (64, empty past the pattern's length).
    private func laneSteps(_ row: Track, settings s: BeatSequencer) -> [BeatStep] {
        let cells = session.sequencerCells(row, settings: s)
        return (0..<BeatSequencer.maxSteps).map { i in i < cells.count ? cells[i].step : BeatStep() }
    }

    private func lane(_ row: Track, settings s: BeatSequencer, available: CGFloat, paint: BeatPaint) -> some View {
        let steps = laneSteps(row, settings: s)
        let selected = session.selectedChannelID == row.id
        let targeted = dropLane == row.id
        let color = row.color.color
        let source = laneSource(row)
        let mode = session.stepSeq.mode
        let h = rowHeight
        return HStack(spacing: 0) {
            laneHeader(row, selected: selected, color: color, source: source)
                .frame(width: Self.headerWidth, height: h)
            Group {
                if mode == .onOff {
                    laneKeys(row, steps: steps, settings: s, available: available, height: h, color: color, paint: paint,
                             hops: source.playsSteps && !s.stepsOff)
                } else {
                    valueKeys(row, mode: mode, steps: steps, settings: s, available: available, height: h - 6, color: color, paint: paint)
                }
            }
            .frame(width: available, height: h - 6)
            // Step Input's cursor: the step the next key goes into.
            .overlay { if session.stepInputOn { StepCursorColumn(box: session.stepInput, scroll: scroll, mainID: mainID, available: available) } }
            .neuInset(paint.well, corner: 8, depth: 2)
            .clipped()
            .frame(height: h)
            .accessibilityElement()
            .accessibilityLabel("\(row.name) steps, \(mode.title)")
            .accessibilityValue(steps.prefix(s.steps).enumerated().filter { $0.element.on }.map { "\($0.offset + 1)" }.joined(separator: ", "))
            laneSide(row)
                .frame(width: Self.sideWidth, height: h)
            Spacer(minLength: 0)
        }
        .frame(height: h)
        .background(targeted ? color.opacity(0.25) : Color.clear)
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

    /// A lane's keys: the only part of the lane a sideways scroll redraws (BeatScrolled).
    private func laneKeys(_ row: Track, steps: [BeatStep], settings s: BeatSequencer, available: CGFloat, height: CGFloat,
                          color: Color, paint: BeatPaint, hops: Bool) -> some View {
        let span: (start: Double, end: Double)? = hops ? hopSpan : nil
        // A lane with its own length, rate or direction: its own playhead (the pattern's hops
        // would light the wrong step).
        let ticks: [StepRender.Tick]? = span != nil && BeatGrid.needsRender(row.seqLane, settings: s) ? rowTicks(row, settings: s) : nil
        let st = session.stepSeq
        return BeatScrolled(scroll: scroll, available: available) { view in
            BeatLaneKeys(steps: steps, view: view, patternSteps: Project.rowSteps(row.seqLane, s), height: height, color: color, paint: paint, fingers: scroll,
                         onPaint: { idx, on in
                             st.pick(row.id, idx)
                             if on, let last = idx.max(), last >= Project.rowSteps(row.seqLane, s) {
                                 // A step past the end grows the pattern to fit it.
                                 session.setSequencerSteps(mainID: mainID, rowID: row.id, steps: idx, on: on, velocity: session.noteVelocity, live: true)
                             } else {
                                 // Through the edit modes: a lit step takes its waiting velocity; Mono clears the other pitched lanes.
                                 session.setStepValues(mainID: mainID, rowID: row.id, mode: .onOff,
                                                       Dictionary(uniqueKeysWithValues: idx.map { ($0, on ? 1 : 0) }), live: true)
                             }
                         },
                         onRepeats: { step, n in session.setSequencerRepeats(mainID: mainID, rowID: row.id, step: step, repeats: n, live: true) },
                         onAudition: { if st.auditionEdits { session.auditionAddedStep(row.id) } },
                         onEnd: { label in session.commitSequencerGesture(label) },
                         onTakeBack: { session.cancelLiveEdit() })
            // The lit steps hop as the playhead plays them (only where the lane plays its steps).
            .overlay {
                if let span, let ticks {
                    StepRowPlayhead(position: clock.position, ticks: ticks, spanStart: span.start, view: view, color: paint.text)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                } else if let span {
                    BeatLaneHops(position: clock.position, steps: steps, view: view, settings: s, span: span, color: color, paint: paint)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    /// The steps a lane plays across the audition span, as the render plays them (same seed).
    private func rowTicks(_ row: Track, settings s: BeatSequencer) -> [StepRender.Tick] {
        let span = hopSpan
        let lane = row.seqLane
        return StepRender.ticks(rowSteps: s.steps, row: lane?.row ?? BeatRowSettings(), meta: lane?.meta ?? [:],
                                pattern: BeatGrid.renderSettings(s, keyShift: 0), length: span.end - span.start, seed: StepRender.seed(row.id))
    }

    /// A lane (or subrow) in any mode but On/Off: its values as bars, dots or names.
    private func valueKeys(_ row: Track, mode: StepEditMode, steps: [BeatStep], settings s: BeatSequencer, available: CGFloat,
                           height: CGFloat, color: Color, paint: BeatPaint) -> some View {
        let values = session.project.stepValues(row.id, mode: mode)
        let lit = steps.map(\.on)
        let st = session.stepSeq
        return BeatScrolled(scroll: scroll, available: available) { view in
            StepValueKeys(mode: mode, values: values, lit: lit, view: view, patternSteps: Project.rowSteps(row.seqLane, s),
                          color: color, paint: paint, fingers: scroll, height: height,
                          onSet: { v in session.setStepValues(mainID: mainID, rowID: row.id, mode: mode, v, live: true) },
                          onEnd: { label in session.commitSequencerGesture(label) },
                          onTakeBack: { session.cancelLiveEdit() },
                          onPick: { k in st.pick(row.id, [k]) })
        }
    }

    /// Where the sequencer loops in the song (the cycle, else bar 1 to the song's end): the
    /// ruler's line and the hops read the pattern position from it.
    private var hopSpan: (start: Double, end: Double) {
        let tr = session.project.transport
        return BeatGrid.auditionSpan(cycleOn: tr.loopEnabled, cycleStart: tr.loopStartBeats, cycleEnd: tr.loopEndBeats,
                                     songEnd: session.project.songEndBeats)
    }

    /// A tap on a lane's name bar or pad: pick the lane and hear its sound.
    private func pickAndHear(_ row: Track) {
        session.select(row.id)
        session.auditionSequencerRow(row.id)
    }

    /// Where the lane's track plays from right now (Model/PlaybackModes.swift): its steps, its
    /// clips in the arrangement (the lane bypassed), its steps over them, or nothing.
    private func laneSource(_ row: Track) -> LaneSource {
        BeatGrid.laneSource(row.seqLane, hasClips: BeatGrid.hasClips(row.regions), mode: session.project.editLaneMode(mainID))
    }

    /// The lane's header, left to right: the lamp (the lane on / off), the chevron (its subrows),
    /// its track's icon, its name with its sound (or why it is bypassed) under it, M and S, VOL /
    /// PAN, ROLL and the lane menu. Tap the name to pick the lane and hear it. The picked lane
    /// takes an accent outline; nothing else changes.
    private func laneHeader(_ row: Track, selected: Bool, color: Color, source: LaneSource) -> some View {
        let expanded = row.seqLane?.expanded == true
        return HStack(spacing: 4) {
            BeatLaneLamp(rowID: row.id, name: row.name, source: source)
            Button { session.toggleRowExpanded(row.id) } label: {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 22, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(expanded ? "Hide subrows" : "Show subrows")
            .accessibilityLabel(expanded ? "Hide \(row.name)'s subrows" : "Show \(row.name)'s subrows")
            Button { pickAndHear(row) } label: {
                HStack(spacing: 6) {
                    Image(systemName: AltTrackIcon.name(row)).font(.system(size: 13, weight: .regular))
                        .foregroundStyle(color)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.name).font(.system(size: 12, weight: .bold)).foregroundStyle(palette.textPrimary)
                            .lineLimit(1).minimumScaleFactor(0.7)
                        Text(source.reason ?? row.seqLane?.sound ?? "Tap to hear").font(.system(size: 9, weight: .medium))
                            .foregroundStyle(source == .override ? BeatLook.amber : palette.textSecondary)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(row.name)
            .accessibilityLabel("\(row.name), \(row.seqLane?.sound ?? "no sound"), select and hear")
            .accessibilityValue(source.reason ?? "")
            BeatLaneStrip(live: session.live(row.id), rowID: row.id)
            rollKeys(row)
            Menu { laneMenu(row) } label: {
                Image(systemName: "ellipsis").font(.system(size: 13, weight: .bold)).foregroundStyle(palette.textSecondary)
                    .frame(width: 24, height: 40)
                    .contentShape(Rectangle())
            }
            .help("Lane menu")
            .accessibilityLabel("\(row.name) lane menu")
        }
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity)
        .background(
            NeuSurface(style: .raised, fill: palette.control, corner: 10, depth: 2)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.accent, lineWidth: selected ? 2 : 0))
                .padding(.vertical, 5).padding(.horizontal, 6)
        )
    }

    /// The lane's PIANO ROLL place, one fixed slot so every lane's knobs line up: ROLL (hand the
    /// steps over as a clip), or UPDATE + NEW once the lane is back on with a clip out.
    private func rollKeys(_ row: Track) -> some View {
        HStack(spacing: 4) {
            switch row.seqLane?.keys(regions: row.regions, mode: session.project.editLaneMode(mainID)) ?? .roll {
            case .roll:
                rollKey("pianokeys", "ROLL", name: "Make \(row.name)'s clip and open it in the piano roll") {
                    session.placeSequencerClips(mainID: mainID, rowID: row.id)
                }
            case .updateOrNew:
                rollKey("arrow.triangle.2.circlepath", "UPDATE", name: "Update \(row.name)'s clip from the steps") {
                    session.updateSequencerClip(mainID: mainID, rowID: row.id)
                }
                rollKey("plus", "NEW", name: "Make a new clip of \(row.name)'s steps") {
                    session.placeSequencerClips(mainID: mainID, rowID: row.id)
                }
            }
        }
        .frame(width: Self.rollSlotWidth, alignment: .trailing)
    }

    static let rollKeyWidth: CGFloat = 34
    static let rollSlotWidth: CGFloat = 2 * rollKeyWidth + 4

    private func rollKey(_ icon: String, _ title: String, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: ShellType.floor, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(palette.textPrimary)
            .frame(width: Self.rollKeyWidth, height: 34)
            .neuRaised(palette.control, corner: 7, depth: 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }

    /// Dice (a new part for the lane) and ✕ (clear it), stacked at the lane's end.
    private func laneSide(_ row: Track) -> some View {
        VStack(spacing: 6) {
            sideKey("die.face.5", name: "New random part for \(row.name)") { session.randomizeSequencerLane(mainID: mainID, rowID: row.id) }
            sideKey("xmark", name: "Clear \(row.name)") { session.clearSequencerRow(mainID: mainID, rowID: row.id) }
        }
    }

    private func sideKey(_ icon: String, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.textPrimary)
                .frame(width: 32, height: 24)
                .neuRaised(palette.control, corner: 6, depth: 1.5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }

    // MARK: Subrows

    /// A lane's subrows: one per edit mode it shows (never two of one mode), each with its mode
    /// menu (swap to a mode not shown), rotate, reset and remove; then Add Subrow.
    private func subrows(_ row: Track, settings s: BeatSequencer, available: CGFloat, paint: BeatPaint) -> some View {
        let modes = row.seqLane?.subrows ?? []
        let color = row.color.color
        let steps = laneSteps(row, settings: s)
        let spare = StepEditMode.subrowModes.filter { !modes.contains($0) }
        return VStack(spacing: 0) {
            ForEach(modes) { m in
                HStack(spacing: 0) {
                    subrowHeader(row, mode: m, shown: modes)
                        .frame(width: Self.headerWidth, height: Self.subrowHeight)
                    valueKeys(row, mode: m, steps: steps, settings: s, available: available, height: Self.subrowHeight - 6, color: color, paint: paint)
                        .frame(width: available, height: Self.subrowHeight - 6)
                        .neuInset(paint.well, corner: 7, depth: 1.5)
                        .clipped()
                        .frame(height: Self.subrowHeight)
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("\(row.name) \(m.title)")
                    Color.clear.frame(width: Self.sideWidth, height: Self.subrowHeight)
                    Spacer(minLength: 0)
                }
            }
            if !spare.isEmpty {
                HStack {
                    Menu {
                        ForEach(spare) { m in
                            Button { session.setSubrow(row.id, mode: m, shown: true) } label: { Label(m.title, systemImage: m.icon) }
                        }
                    } label: {
                        Label("Add Subrow", systemImage: "plus").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.textSecondary)
                            .padding(.horizontal, 10).frame(height: 28)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Add a subrow to \(row.name)")
                    Spacer(minLength: 0)
                }
                .padding(.leading, 60)
                .frame(height: 32)
            }
        }
    }

    private func subrowHeader(_ row: Track, mode m: StepEditMode, shown: [StepEditMode]) -> some View {
        HStack(spacing: 4) {
            Menu {
                ForEach(StepEditMode.subrowModes) { other in
                    Button { session.replaceSubrow(row.id, from: m, to: other) } label: {
                        if other == m { MenuCheckedLabel(other.title) } else { Label(other.title, systemImage: other.icon) }
                    }
                    .disabled(other != m && shown.contains(other))
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: m.icon).font(.system(size: 11, weight: .semibold)).frame(width: 18)
                    Text(m.title).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(palette.textSecondary)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(palette.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("\(row.name) subrow, \(m.title)")
            subKey("arrow.left", "Rotate \(m.title) left") { session.rotateSubrow(mainID: mainID, rowID: row.id, mode: m, by: -1) }
            subKey("arrow.right", "Rotate \(m.title) right") { session.rotateSubrow(mainID: mainID, rowID: row.id, mode: m, by: 1) }
            subKey("arrow.counterclockwise", "Reset \(m.title)") { session.resetSteps(mainID: mainID, rowID: row.id, mode: m) }
            subKey("minus.circle", "Remove the \(m.title) subrow") { session.setSubrow(row.id, mode: m, shown: false) }
        }
        .padding(.leading, 58).padding(.trailing, 12)
    }

    private func subKey(_ icon: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.textPrimary)
                .frame(width: 30, height: 30)
                .neuRaised(palette.control, corner: 6, depth: 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }

    // MARK: Automation rows

    /// Automation rows: each moves one target on one lane's track (a controller to its instrument,
    /// or a mixer, instrument or plug-in parameter), step by step, held or sliding. Add Automation
    /// lists every lane and its targets.
    private func autoRows(settings s: BeatSequencer, rows: [Track], available: CGFloat, paint: BeatPaint) -> some View {
        let autos = s.autoRows ?? []
        return VStack(spacing: 0) {
            ForEach(autos) { a in autoRow(a, settings: s, available: available, paint: paint) }
            if !rows.isEmpty {
                HStack {
                    Menu {
                        ForEach(rows) { r in
                            Menu(r.name) {
                                let targets = session.autoTargets(for: r.id)
                                ForEach(targets.indices, id: \.self) { i in
                                    Button(targets[i].name) {
                                        session.addAutoRow(mainID: mainID, trackID: r.id, target: targets[i].target, name: targets[i].name)
                                    }
                                }
                            }
                        }
                    } label: {
                        Label("Add Automation Row", systemImage: "waveform.path.ecg").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.textSecondary)
                            .padding(.horizontal, 10).frame(height: 28)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Add an automation row")
                    Spacer(minLength: 0)
                }
                .padding(.leading, 14)
                .frame(height: 34)
            }
        }
    }

    private func autoRow(_ a: BeatAutoRow, settings s: BeatSequencer, available: CGFloat, paint: BeatPaint) -> some View {
        let lane = session.project.track(a.trackID)
        let color = lane?.color.color ?? palette.accent
        let n = a.row.length ?? s.steps
        return HStack(spacing: 0) {
            HStack(spacing: 6) {
                Button { session.changeAutoRow(mainID: mainID, rowID: a.id, label: a.on ? "Automation row off" : "Automation row on") { $0.on.toggle() } } label: {
                    NeuCircle(style: a.on ? .inset : .raised, fill: a.on ? BeatLook.green : palette.control, depth: 1.5)
                        .frame(width: 12, height: 12)
                        .frame(width: 24, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(a.name) on")
                .accessibilityValue(a.on ? "On" : "Off")
                Image(systemName: "waveform.path.ecg").font(.system(size: 12)).foregroundStyle(color).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.name).font(.system(size: 11, weight: .bold)).foregroundStyle(palette.textPrimary).lineLimit(1).minimumScaleFactor(0.7)
                    Text(lane?.name ?? "No lane").font(.system(size: 9, weight: .medium)).foregroundStyle(palette.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Menu {
                    Button { session.changeAutoRow(mainID: mainID, rowID: a.id, label: "Slide every step") { $0.slides = Set(0..<n) } } label: {
                        Label("Slide Every Step", systemImage: "chart.line.uptrend.xyaxis")
                    }
                    Button { session.changeAutoRow(mainID: mainID, rowID: a.id, label: "Hold every step") { $0.slides = [] } } label: {
                        Label("Hold Every Step", systemImage: "stairs")
                    }
                    Button { session.changeAutoRow(mainID: mainID, rowID: a.id, label: "Clear automation row") { $0.values = [:]; $0.slides = [] } } label: {
                        Label("Clear Row", systemImage: "eraser")
                    }
                    Divider()
                    Button(role: .destructive) { session.removeAutoRow(mainID: mainID, rowID: a.id) } label: { Label("Remove Row", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 13, weight: .bold)).foregroundStyle(palette.textSecondary)
                        .frame(width: 28, height: 36).contentShape(Rectangle())
                }
                .accessibilityLabel("\(a.name) menu")
            }
            .padding(.horizontal, 14)
            .frame(width: Self.headerWidth, height: Self.autoRowHeight)
            BeatScrolled(scroll: scroll, available: available) { view in
                StepAutoKeys(values: a.values, slides: a.slides, view: view, patternSteps: n, color: color, paint: paint, fingers: scroll,
                             height: Self.autoRowHeight - 6,
                             onSet: { v in session.setAutoValues(mainID: mainID, rowID: a.id, v, live: true) },
                             onEnd: { session.commitSequencerGesture("Automation") },
                             onTakeBack: { session.cancelLiveEdit() })
            }
            .frame(width: available, height: Self.autoRowHeight - 6)
            .neuInset(paint.well, corner: 7, depth: 1.5)
            .clipped()
            .accessibilityElement()
            .accessibilityLabel("\(a.name) automation, \(lane?.name ?? "")")
            Color.clear.frame(width: Self.sideWidth, height: Self.autoRowHeight)
            Spacer(minLength: 0)
        }
        .frame(height: Self.autoRowHeight)
    }

    @ViewBuilder
    private func laneMenu(_ row: Track) -> some View {
        Group {
            Button { session.fillSequencerLane(mainID: mainID, rowID: row.id, every: 1) } label: { Label("Fill Every Step", systemImage: "square.grid.4x3.fill") }
            Button { session.fillSequencerLane(mainID: mainID, rowID: row.id, every: 2) } label: { Label("Fill Every 2 Steps", systemImage: "square.grid.3x3") }
            Button { session.fillSequencerLane(mainID: mainID, rowID: row.id, every: 4) } label: { Label("Fill Every 4 Steps", systemImage: "square.grid.2x2") }
            Divider()
            Button { session.randomizeSequencerLane(mainID: mainID, rowID: row.id) } label: { Label("Randomize Lane", systemImage: "die.face.5") }
            Button { session.randomizeSequencerVelocities(mainID: mainID, rowID: row.id) } label: { Label("Randomize Velocity", systemImage: "chart.bar.fill") }
            Button { session.humanizeSequencer(mainID: mainID, rowID: row.id) } label: { Label("Humanize Lane", systemImage: "waveform.path") }
            Button { session.quantizeSequencer(mainID: mainID, rowID: row.id) } label: { Label("Quantize Lane", systemImage: "metronome") }
            Button { session.clearSequencerRow(mainID: mainID, rowID: row.id) } label: { Label("Clear Lane", systemImage: "eraser") }
        }
        Group {
            Divider()
            switch laneSource(row) {
            case .arrangement:
                Button { session.toggleSequencerLane(row.id) } label: { Label("Play Pattern Over Arrangement", systemImage: "play.circle") }
            case .override:
                Button { session.toggleSequencerLane(row.id) } label: { Label("Back to Arrangement (This Lane)", systemImage: "arrow.uturn.backward.circle") }
            case .pattern, .off:
                EmptyView()
            }
            if row.seqLane?.keys(regions: row.regions, mode: session.project.editLaneMode(mainID)) == .updateOrNew {
                Button { session.updateSequencerClip(mainID: mainID, rowID: row.id) } label: { Label("Update Clip", systemImage: "arrow.triangle.2.circlepath") }
                Button { session.placeSequencerClips(mainID: mainID, rowID: row.id) } label: { Label("New Clip", systemImage: "plus") }
            } else {
                Button { session.placeSequencerClips(mainID: mainID, rowID: row.id) } label: { Label("Make Clip and Open in Piano Roll", systemImage: "pianokeys") }
            }
            Button { importRow = row.id; importing = true } label: { Label("Replace Sound from Files…", systemImage: "folder") }
            Button { session.openRack(row.id) } label: { Label("Audio FX…", systemImage: "slider.horizontal.3") }
        }
        Group {
            Divider()
            Button { session.duplicateSequencerRow(row.id) } label: { Label("Duplicate Lane", systemImage: "plus.square.on.square") }
            Button { session.moveSequencerRow(row.id, by: -1) } label: { Label("Move Lane Up", systemImage: "arrow.up") }
            Button { session.moveSequencerRow(row.id, by: 1) } label: { Label("Move Lane Down", systemImage: "arrow.down") }
            Menu {
                ForEach(StepRowSort.allCases, id: \.self) { key in
                    Button(key.rawValue.capitalized) { session.sortSequencerRows(mainID: mainID, by: key, ascending: true) }
                }
            } label: { Label("Sort Lanes By", systemImage: "arrow.up.arrow.down") }
            Button { session.removeUnusedSequencerRows(mainID: mainID) } label: { Label("Remove Unused Lanes", systemImage: "square.dashed") }
            Menu {
                Button("One Octave Up from This Note") { addRange(row, octaves: 1) }
                Button("Two Octaves Up from This Note") { addRange(row, octaves: 2) }
            } label: { Label("Add Lanes for a Note Range", systemImage: "pianokeys.inverse") }
            Button { session.copyRowSettings(row.id) } label: { Label("Copy Row Settings", systemImage: "doc.on.doc") }
            Button { session.pasteRowSettings(mainID: mainID, rowID: row.id) } label: { Label("Paste Row Settings", systemImage: "doc.on.clipboard") }
            if !midiClips(row).isEmpty {
                Menu {
                    ForEach(midiClips(row)) { c in
                        Button(c.name.isEmpty ? "Clip at bar \(Int(c.startBeats / 4) + 1)" : c.name) {
                            session.convertClipToPattern(mainID: mainID, rowID: row.id, regionID: c.id)
                        }
                    }
                } label: { Label("Convert Clip to Pattern", systemImage: "arrow.triangle.merge") }
            }
            Divider()
            Button(role: .destructive) { session.removeSequencerRow(row.id) } label: { Label("Remove Lane", systemImage: "trash") }
        }
    }

    /// The lane's MIDI clips in the arrangement (Convert Clip to Pattern reads one back into steps).
    private func midiClips(_ row: Track) -> [Region] { row.regions.filter { $0.kind == .midi && !$0.notes.isEmpty } }

    /// Lanes for every semitone from the lane's note up `octaves` octaves (pitched lanes).
    private func addRange(_ row: Track, octaves: Int) {
        guard let s = session.project.track(mainID)?.sequencer else { return }
        let low = BeatGrid.lanePitch(Project.lanePattern(row, settings: s), home: Session.laneRoot(row))
        session.addNoteRangeRows(mainID: mainID, from: row.id, low: min(127, low + 1), high: min(127, low + 12 * octaves))
    }

    /// The last row: where more sounds go. ADD LANE lists the loaded kit's sounds that have no
    /// lane (a pattern only gets lanes for the sounds it plays); the rest picks sounds in Files.
    private func dropRow(empty: Bool) -> some View {
        let spare = session.kitSoundsWithoutLane(mainID: mainID)
        return HStack(spacing: 8) {
            if !spare.isEmpty { addLaneMenu(spare) }
            filesRow(empty: empty)
        }
        .padding(.horizontal, 10).padding(.vertical, 10)
    }

    /// ADD LANE: one of the kit's unused sounds becomes a lane at the bottom (Session.addKitLane).
    private func addLaneMenu(_ sounds: [DrumKit.Sound]) -> some View {
        Menu {
            ForEach(sounds, id: \.pad) { sound in
                Button("\(DrumPad(rawValue: sound.pad)?.title ?? "PAD \(sound.pad + 1)") · \(sound.name)") {
                    session.addKitLane(mainID: mainID, pad: sound.pad)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 13, weight: .bold))
                Text("ADD LANE").font(.system(size: 11, weight: .bold)).kerning(1)
                Text("\(sounds.count)").font(.system(size: 10, weight: .bold)).monospacedDigit()
                    .foregroundStyle(palette.textSecondary)
            }
            .foregroundStyle(palette.textPrimary)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .neuRaised(palette.control, corner: 9, depth: 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Add a lane for one of the kit's \(sounds.count) unused sounds")
    }

    private func filesRow(empty: Bool) -> some View {
        Button { importRow = nil; importing = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus.square.dashed").font(.system(size: 16, weight: .medium))
                Text(empty ? "PICK A KIT ABOVE, DROP SOUNDS HERE, OR TAP TO ADD SOUNDS FROM FILES"
                           : "DROP SOUNDS OR A FOLDER HERE, OR TAP TO ADD SOUNDS FROM FILES")
                    .font(.system(size: 11, weight: .semibold)).kerning(1).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(palette.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 9).strokeBorder(palette.textSecondary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add sounds from the Files app")
    }

    // MARK: The velocity lane

    /// The lane the velocity lane shows: the picked lane, else the first.
    private func velocityRow(_ rows: [Track]) -> Track? {
        rows.first { $0.id == session.selectedChannelID } ?? rows.first
    }

    /// The one shared velocity lane, docked under the lanes: the picked lane's velocities in its
    /// colour. "Unlit steps too" draws every step, so a step can be given its velocity before it
    /// lights. The chevron folds it down to its title.
    private func velocityLane(_ row: Track, settings s: BeatSequencer, available: CGFloat, paint: BeatPaint) -> some View {
        let color = row.color.color
        let steps = laneSteps(row, settings: s)
        let st = session.stepSeq
        let open = st.velocityOpen
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Button { withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.9)) { st.velocityOpen.toggle() } } label: {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .foregroundStyle(palette.textSecondary)
                            .frame(width: 22, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(open ? "Fold the velocity lane" : "Open the velocity lane")
                    Capsule().fill(color).frame(width: 5, height: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Velocity").font(.system(size: 11, weight: .bold)).foregroundStyle(palette.textSecondary)
                        Text(row.name).font(.system(size: 12, weight: .bold)).foregroundStyle(palette.textPrimary).lineLimit(1)
                    }
                }
                if open {
                    HStack(spacing: 6) {
                        Button { session.randomizeSequencerVelocities(mainID: mainID, rowID: row.id) } label: {
                            Image(systemName: "die.face.5").font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                                .frame(width: 34, height: 30)
                                .neuRaised(palette.control, corner: 8, depth: 2)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Randomize velocities")
                        .accessibilityLabel("Randomize \(row.name)'s velocities")
                        Toggle(isOn: Binding(get: { st.velocityInactive }, set: { st.velocityInactive = $0 })) {
                            Text("Unlit steps too").font(.system(size: 10, weight: .semibold)).foregroundStyle(palette.textPrimary)
                        }
                        .toggleStyle(.button)
                        .tint(palette.accent)
                        .help("Set the velocity of steps that are not lit yet")
                    }
                }
            }
            .padding(.horizontal, 12)
            .frame(width: Self.headerWidth, alignment: .leading)
            if open {
                Group {
                    if st.velocityInactive {
                        unlitVelocityKeys(row, steps: steps, settings: s, available: available, color: color, paint: paint)
                    } else {
                        velocityKeys(row, steps: steps, settings: s, available: available, color: color, paint: paint)
                    }
                }
                .frame(width: available, height: Self.velocityHeight - 12)
                .neuInset(paint.well, corner: 8, depth: 2)
                .clipped()
                .accessibilityElement()
                .accessibilityLabel("\(row.name) velocities")
            }
            Spacer(minLength: 0)
        }
        .frame(height: open ? Self.velocityHeight : 40)
        .background(NeuBar(fill: palette.panel))
    }

    /// Every step's velocity: a lit step's own, an unlit step's waiting velocity (or the velocity
    /// new steps get), drawn fainter.
    private func unlitVelocityKeys(_ row: Track, steps: [BeatStep], settings s: BeatSequencer, available: CGFloat,
                                   color: Color, paint: BeatPaint) -> some View {
        let meta = row.seqLane?.meta ?? [:]
        let fallback = session.noteVelocity
        let values: [Int?] = steps.enumerated().map { i, st in st.on ? st.velocity : (meta[i]?.pendingVelocity ?? fallback) }
        return BeatScrolled(scroll: scroll, available: available) { view in
            StepValueKeys(mode: .velocity, values: values, lit: steps.map(\.on), view: view, patternSteps: Project.rowSteps(row.seqLane, s),
                          color: color, paint: paint, fingers: scroll, height: Self.velocityHeight - 12, editsUnlit: true,
                          onSet: { v in session.setStepValues(mainID: mainID, rowID: row.id, mode: .velocity, v, live: true) },
                          onEnd: { _ in session.commitSequencerGesture("Step velocity") },
                          onTakeBack: { session.cancelLiveEdit() })
        }
    }

    /// The velocity bars: with the ruler and the keys, the only part a sideways scroll redraws.
    private func velocityKeys(_ row: Track, steps: [BeatStep], settings s: BeatSequencer, available: CGFloat,
                              color: Color, paint: BeatPaint) -> some View {
        BeatScrolled(scroll: scroll, available: available) { view in
            BeatVelocityKeys(steps: steps, view: view, patternSteps: s.steps, height: Self.velocityHeight - 12,
                             color: color, paint: paint, fingers: scroll,
                             onSet: { values in session.setSequencerVelocities(mainID: mainID, rowID: row.id, values, live: true) },
                             onEnd: { session.commitSequencerGesture("Step velocity") },
                             onTakeBack: { session.cancelLiveEdit() })
        }
    }
}

// MARK: - A lane's VOL / PAN knobs and lamp

/// Watches only the lane's channel box, so turning a knob redraws just this.
struct BeatLaneStrip: View {
    @ObservedObject var live: ChannelLive
    let rowID: UUID
    @EnvironmentObject var session: Session
    @PaletteWatch() private var palette: ColorPalette

    /// The VOL knob's position for a level: 0.71 = 0 dB, the top = +6 dB, the bottom = silent.
    static func knob(fromDecibels db: Double) -> Double { db <= -119 ? 0 : min(1, sqrt(pow(10, db / 20) / 2)) }
    static func decibels(fromKnob v: Double) -> Double { v <= 0.001 ? -120 : max(-120, 20 * log10(2 * v * v)) }

    var body: some View {
        HStack(spacing: 4) {
            // The lane's track Mute and Solo: the same switches as its track header and mixer strip
            // (Session.setMute / setSolo, one undo each), so they read the same everywhere.
            VStack(spacing: 4) {
                switchKey("M", lit: live.mute, color: Analog.audioBlue, name: "Mute", flashing: live.implicitMute && !live.mute) { session.setMute(rowID, !live.mute) }
                switchKey("S", lit: live.solo, color: Analog.vocalAmber, name: "Solo", safe: live.soloSafe) { session.pressSolo(rowID) }
            }
            ColorKnob(value: Binding(get: { Self.knob(fromDecibels: live.faderDecibels) },
                                     set: { session.setFader(rowID, decibels: Self.decibels(fromKnob: $0)) }),
                      color: palette.textSecondary, size: 26, bipolar: false,
                      onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Volume") },
                      defaultValue: Self.knob(fromDecibels: 0), name: "\(live.name) volume",
                      format: { v in PanReadout.decibels(Self.decibels(fromKnob: v)) })
            ColorKnob(value: Binding(get: { (live.pan + 1) / 2 }, set: { session.setPan(rowID, $0 * 2 - 1) }),
                      color: palette.textSecondary, size: 26, bipolar: true,
                      onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Pan") },
                      defaultValue: 0.5, name: "\(live.name) pan",
                      format: { v in PanReadout.signed(v * 2 - 1) })
        }
    }

    static let switchKeySize: CGFloat = 24

    /// M or S: drawn 24 pt, answering a touch 32 × 28 pt around it (the two never overlap).
    /// `flashing`: silenced by another lane's solo (implicit mute); `safe`: Solo Safe's slash.
    private func switchKey(_ title: String, lit: Bool, color: Color, name: String, flashing: Bool = false, safe: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            IlluminatedKey(title: title, lit: lit, litColor: color, width: Self.switchKeySize, height: Self.switchKeySize, dark: false)
                .implicitMute(flashing, color: color, corner: 4)
                .soloSafeMark(safe, color: Hardware.textPrimary)
                .frame(width: 32, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(live.name) \(name.lowercased())")
        .accessibilityValue(lit ? "On" : "Off")
        .accessibilityAddTraits(lit ? .isSelected : [])
    }
}

// MARK: - A lane's lamp

/// The lamp: the lane's own on / off in the sequencer (never the track's mute), and where its
/// track plays from (Model/PlaybackModes.swift): green = its steps; amber = its steps over its
/// clips in the arrangement; grey = bypassed, the arrangement plays (tap: play the pattern over
/// it); dark = off. First in the lane's header.
struct BeatLaneLamp: View {
    let rowID: UUID
    let name: String
    let source: LaneSource
    @EnvironmentObject var session: Session
    @PaletteWatch() private var palette: ColorPalette

    private var lampStyle: NeuStyle { source == .off ? .raised : .inset }

    private var lampFill: Color {
        switch source {
        case .pattern: return BeatLook.green
        case .override: return BeatLook.amber
        case .arrangement: return palette.textSecondary.opacity(0.55)
        case .off: return palette.control
        }
    }

    private var lampValue: String {
        switch source {
        case .pattern: return "On"
        case .override: return "Pattern plays over the arrangement"
        case .arrangement: return "Bypassed, the arrangement plays this track. Tap to play the pattern"
        case .off: return "Off"
        }
    }

    var body: some View {
        Button { session.toggleSequencerLane(rowID) } label: {
            NeuCircle(style: lampStyle, fill: lampFill, depth: 1.5)
                .frame(width: 13, height: 13)
                .frame(width: 24, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(lampValue)
        .accessibilityLabel("\(name) on")
        .accessibilityValue(lampValue)
    }
}

// MARK: - A lane's step keys

/// The keys of a lane, in one Canvas, with one drag for every edit. Tap: on / off. Drag along the
/// lane: paint (the first key decides on or off). Pull DOWN on a key: note repeats (an unlit key
/// lights first); push up: fewer.
struct BeatLaneKeys: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    let steps: [BeatStep]
    let view: BeatViewport
    /// The pattern's length in steps: keys past it draw dimmed (they show empty).
    var patternSteps: Int = BeatSequencer.maxSteps
    let height: CGFloat
    /// The lane's colour: lit keys take it.
    let color: Color
    let paint: BeatPaint
    /// Two fingers on the grid (read when a step comes, never watched): a drag in progress is
    /// taken back and nothing new starts.
    let fingers: BeatScroll
    let onPaint: ([Int], Bool) -> Void
    let onRepeats: (Int, Int) -> Void
    let onAudition: () -> Void
    let onEnd: (String) -> Void
    /// Put back what a drag changed (it turned into a two-finger scroll).
    var onTakeBack: () -> Void = {}

    private enum Mode { case undecided, paint(Bool), repeats(start: Int, step: Int) }
    @State private var mode: Mode? = nil
    @State private var startIndex = 0
    @State private var touched: Set<Int> = []
    @State private var lastRepeats = 0
    @State private var takenBack = false

    var body: some View {
        Canvas { ctx, size in
            let cell = view.keyWidth
            for i in view.visibleSteps where steps.indices.contains(i) {
                let x = view.x(ofStep: i)
                var ctx = ctx
                if i >= patternSteps { ctx.opacity = 0.4 }
                BeatLaneKeys.drawKey(ctx, rect: CGRect(x: x + 2.5, y: 6, width: max(2, cell - 5), height: size.height - 12),
                                     step: i < patternSteps ? steps[i] : BeatStep(), lightGroup: (i / 4) % 2 == 0, color: color, paint: paint)
                if i % 16 == 0 && i > 0 {
                    ctx.fill(Path(CGRect(x: x - 0.5, y: 4, width: 1, height: size.height - 8)), with: .color(paint.dim.opacity(0.35)))
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    guard pressGate.admit(g.startLocation) else { return }
                    guard !takenBack else { return }
                    if twoFingers { takeBack(); return }
                    changed(g)
                }
                .onEnded { g in
                    guard pressGate.end(g.startLocation) else { return }
                    if takenBack || twoFingers { takenBack = false; mode = nil; touched = []; return }
                    ended(g)
                }
        )
    }

    /// Two fingers on the grid or a second touch since the first went down: a scroll, not an edit.
    private var twoFingers: Bool { fingers.twoFingers || PressDown.multiTouched }

    private func takeBack() {
        switch mode {
        case .paint?, .repeats?: onTakeBack()
        default: break
        }
        mode = nil
        touched = []
        takenBack = true
    }

    /// One key. Off: a soft raised pad (every other beat a shade apart) with a dark lamp. Lit:
    /// pressed in and filled with the lane's colour (brighter the louder; faint for a step that
    /// only sometimes plays), its lamp lit. Note repeats split the key into that many slices.
    static func drawKey(_ ctx: GraphicsContext, rect: CGRect, step st: BeatStep, lightGroup: Bool, color: Color, paint: BeatPaint) {
        let corner = min(6, rect.width / 3)
        let lampW = min(rect.width - 6, 22), lampH: CGFloat = 4
        let lamp = Path(roundedRect: CGRect(x: rect.midX - lampW / 2, y: rect.minY + 6, width: lampW, height: lampH), cornerRadius: 2)
        guard st.on else {
            paint.raised(ctx, rect, corner: corner, face: paint.key)
            if !lightGroup { ctx.fill(Path(roundedRect: rect, cornerRadius: corner), with: .color(paint.groupShade)) }
            ctx.fill(lamp, with: .color(paint.well))
            return
        }
        let level = 0.45 + 0.55 * Double(st.velocity) / 127
        paint.pressed(ctx, rect, corner: corner, face: color.opacity(level * (0.4 + 0.6 * st.chance)))
        ctx.fill(lamp, with: .color(Color.white.opacity(0.55 + 0.4 * st.chance)))
        if st.repeats > 1 {
            // The repeats: that many slices stacked down the key, like a roll.
            let n = min(BeatGrid.maxRepeats, st.repeats)
            let top = rect.minY + 14, bottom = rect.maxY - 5
            let gap: CGFloat = 1.5
            let h = max(1, (bottom - top - gap * CGFloat(n - 1)) / CGFloat(n))
            for d in 0..<n {
                let slice = CGRect(x: rect.minX + 3, y: top + CGFloat(d) * (h + gap), width: rect.width - 6, height: h)
                ctx.fill(Path(roundedRect: slice, cornerRadius: 1.5), with: .color(Color.white.opacity(0.7)))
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

// MARK: - Hops

/// The lit keys the playhead just played, each lifted out of its well and settling back
/// (BeatHop: up in 80 ms, down by 260 ms, in time with the sound, swing included). Drawn over
/// the lane's keys in one small Canvas: the well where the key sat, a soft shade under it, the
/// key itself higher up. Reduce Motion: the key brightens instead of moving. Only this Canvas
/// watches the song position, and only while playing does it draw anything.
struct BeatLaneHops: View {
    @ObservedObject var position: TransportPositionBox
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let steps: [BeatStep]
    let view: BeatViewport
    let settings: BeatSequencer
    let span: (start: Double, end: Double)
    let color: Color
    let paint: BeatPaint

    /// The steps in the air now, and how long ago each played (none while stopped).
    private func hopping(_ t: TransportTelemetry) -> [(step: Int, ago: Double)] {
        let s = settings
        guard t.playing,
              let at = BeatGrid.position(songBeat: t.positionBeats, start: span.start, end: span.end,
                                         steps: s.steps, stepBeats: s.playedStepBeats) else { return [] }
        return BeatHop.hops(at: at, sinceStart: t.positionBeats - span.start, steps: s.steps, stepBeats: s.playedStepBeats,
                            swing: s.activeSwing, tempo: t.tempo, lit: { i in steps.indices.contains(i) && steps[i].on })
    }

    var body: some View {
        let hops = hopping(position.value)
        Canvas { ctx, size in
            for hop in hops where view.visibleSteps.contains(hop.step) {
                let lift = CGFloat(BeatHop.lift(hop.ago))
                guard lift > 0.001 else { continue }
                let x = view.x(ofStep: hop.step)
                let rect = CGRect(x: x + 2.5, y: 6, width: max(2, view.keyWidth - 5), height: size.height - 12)
                let corner = min(6, rect.width / 3)
                let up = reduceMotion ? rect : rect.offsetBy(dx: 0, dy: -lift * CGFloat(BeatHop.maxLift))
                if !reduceMotion {
                    // The empty well where the key sat, and its shade on it, softer the higher it goes.
                    ctx.fill(Path(roundedRect: rect.insetBy(dx: -1, dy: -1), cornerRadius: corner + 1), with: .color(paint.well))
                    ctx.fill(Path(roundedRect: rect.insetBy(dx: 2 * lift, dy: 0).offsetBy(dx: 0, dy: 2), cornerRadius: corner),
                             with: .color(paint.dark.opacity(0.5 * Double(lift))))
                }
                BeatLaneKeys.drawKey(ctx, rect: up, step: steps[hop.step], lightGroup: (hop.step / 4) % 2 == 0, color: color, paint: paint)
                ctx.fill(Path(roundedRect: up, cornerRadius: corner), with: .color(Color.white.opacity(0.22 * Double(lift))))
            }
        }
    }
}

// MARK: - The velocity lane's bars

/// A bar per lit step, as tall as its velocity, under the same keys as the lanes. Touch or drag
/// (up / down, or across to draw a line through several steps) to set them; the touched step's
/// value shows while the finger is down.
struct BeatVelocityKeys: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    let steps: [BeatStep]
    let view: BeatViewport
    var patternSteps: Int = BeatSequencer.maxSteps
    let height: CGFloat
    let color: Color
    let paint: BeatPaint
    let fingers: BeatScroll
    let onSet: ([Int: Int]) -> Void
    let onEnd: () -> Void
    var onTakeBack: () -> Void = {}

    @State private var last: (step: Int, velocity: Int)? = nil
    @State private var changed = false
    @State private var takenBack = false

    /// The bars' top and bottom inside the lane.
    private static let pad: CGFloat = 6

    var body: some View {
        Canvas { ctx, size in
            let cell = view.keyWidth
            let top = Self.pad, bottom = size.height - Self.pad
            for i in view.visibleSteps where steps.indices.contains(i) {
                let x = view.x(ofStep: i)
                let column = CGRect(x: x + 2.5, y: top, width: max(2, cell - 5), height: bottom - top)
                let corner = min(4, column.width / 3)
                guard i < patternSteps, steps[i].on else {
                    ctx.fill(Path(roundedRect: CGRect(x: column.minX, y: bottom - 2, width: column.width, height: 2), cornerRadius: 1),
                             with: .color(paint.dim.opacity(i < patternSteps ? 0.25 : 0.1)))
                    continue
                }
                let h = max(4, column.height * CGFloat(steps[i].velocity) / 127)
                let bar = CGRect(x: column.minX, y: bottom - h, width: column.width, height: h)
                paint.raised(ctx, bar, corner: corner, face: color.opacity(0.85))
                ctx.fill(Path(roundedRect: CGRect(x: bar.minX + 1, y: bar.minY + 1, width: bar.width - 2, height: 2), cornerRadius: 1),
                         with: .color(Color.white.opacity(0.6)))
                if let last, last.step == i {
                    ctx.draw(Text("\(steps[i].velocity)").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundColor(paint.text),
                             at: CGPoint(x: column.midX, y: max(top + 6, bar.minY - 7)), anchor: .center)
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    guard pressGate.admit(g.startLocation) else { return }
                    guard !takenBack else { return }
                    if twoFingers { takeBack(); return }
                    draw(at: g.location)
                }
                .onEnded { pressStep in
                    guard pressGate.end(pressStep.startLocation) else { return }
                    if !takenBack && !twoFingers && changed { onEnd() }
                    takenBack = false; changed = false; last = nil
                }
        )
    }

    /// Two fingers on the grid or a second touch since the first went down: a scroll, not an edit.
    private var twoFingers: Bool { fingers.twoFingers || PressDown.multiTouched }

    private func takeBack() {
        if changed { onTakeBack() }
        changed = false
        last = nil
        takenBack = true
    }

    private func draw(at p: CGPoint) {
        let x = min(max(0, p.x), view.width - 0.5)
        guard let k = view.step(at: x) else { return }
        let span = max(1, height - 2 * Self.pad)
        let v = BeatGrid.velocity(fraction: Double((height - Self.pad - p.y) / span))
        var values: [Int: Int] = [k: v]
        // Across several steps in one move: a straight line between them.
        if let l = last, abs(l.step - k) > 1 {
            let lo = min(l.step, k), hi = max(l.step, k)
            for i in (lo + 1)..<hi {
                let t = Double(i - l.step) / Double(k - l.step)
                values[i] = Int((Double(l.velocity) + t * Double(v - l.velocity)).rounded())
            }
        }
        last = (k, v)
        let lit = values.filter { $0.key < patternSteps && steps.indices.contains($0.key) && steps[$0.key].on }
        guard !lit.isEmpty else { return }
        changed = true
        onSet(lit)
    }
}
