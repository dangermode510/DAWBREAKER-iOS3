// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers

// MARK: - The Step Sequencer face (rebuilt 2026-11-09; flat face from the approved design 2026-12-23)
//
// Lives in its pop-up window (UI/BeatSequencerWindow.swift). Every lane is a Q-Sampler track
// whose steps are notes kept in the lane (Model/BeatGrid.swift); MIDI clips are made only by
// PIANO ROLL. The face is flat and dark: rounded chips, grouped keys in dark trays, lanes as rows
// of flat cells in each lane's track colour. Parts: Editors/StepSequencerParts.swift.
//
//   tool row   ✎ ▾ new-step velocity · sliders ▾ groove (swing, humanize, quantize, half time) ·
//              lanes ▾ (steps on / off, add lanes, sort, piano roll, clear) · ⓘ inspector ·
//              MIDI IN (live record) · MIDI OUT (hear edits) · ◎ learn · ● record · ▶ play ·
//              − zoom + (lane height)
//   strip row  kit ◀ ▾ ▶ · pattern ◀ ▾ ▶ · Steps ▾ · rate ▾ · direction ▾ · beat grouping ▾ ·
//              ↻ rotate (count since the window opened) · ⏭ start offset · mini map · … pages
//   mode row   the edit modes in one tray; the picked one a blue pill with its name
//   ruler      bar pills 1–4 with a tick per step (taller at each beat); the playhead line
//   a lane     power (the sequencer's own on / off, never the track's mute) · chevron (subrows) ·
//              icon · name · M · S · ↻ new random part in the edit mode · − + the row's note
//   subrows    remove · ⋮⋮ move · the mode; values in the lane's colour
//   automation power · icon · name and lane · Auto ▾; a line through the step values
//   values     the shared step-value editor, docked under the lanes; Velocity and open by default
//   inspector  Pattern · Row · Step tabs at the right edge (ⓘ hides it)
//   bottom bar user patterns ▾ · save pattern · import kit · copy · paste · duplicate lane · undo ·
//              templates ▾ · … the picked lane's menu
//
// Every edit is one undo step (a drag too). Nothing sits over anything else: each row is its own
// row; one Canvas draws a lane's cells.

/// The sequencer's lamp colour for a lane playing its pattern over its clips in the
/// arrangement (Model/PlaybackModes.swift).
enum BeatLook {
    static let amber = PlaybackModeLook.amber
}

/// The palette's colours, resolved once a redraw for the Canvases (cells, ruler, velocity bars).
struct BeatPaint {
    let key: Color
    let well: Color
    let text: Color
    let dim: Color

    init(_ p: ColorPalette) {
        key = p.control
        well = p.well
        text = p.textPrimary
        dim = p.textSecondary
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

/// A grid leaf reads the current project after every live-edit revision, not the Track / note
/// arrays captured when the scroll view or the gesture was created. The same read drives its
/// Canvas and its gesture hit tests. Watching this box also keeps the other visible rows and
/// the shared velocity lane in sync during an edit, without publishing on Session.
struct BeatEdited<Content: View>: View {
    @ObservedObject var gesture: GestureBox
    @ViewBuilder let content: () -> Content

    var body: some View {
        let _ = gesture.live
        content()
    }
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
    /// The tool and strip rows' sideways scroll, for their always-shown bar (only the bar watches it).
    @State private var toolbarBar = ScrollSpanBox()
    /// The Files picker: open, and what it fills (sounds into a lane or new lanes, or a kit folder).
    @State private var importing = false
    @State private var importKind: ImportKind = .sounds(nil)
    /// The lane a sound is being dragged over (it lights).
    @State private var dropLane: UUID? = nil
    /// Save Pattern / Save as Template / Save Kit: the name being typed.
    @State private var naming: Naming? = nil
    @State private var nameText = ""
    @State private var folderText = ""
    @State private var fullName: String? = nil

    private enum ImportKind: Equatable { case sounds(UUID?), kitFolder }
    private enum Naming { case pattern, template, kit }

    static let headerWidth: CGFloat = 300
    /// The room after the keys (they never touch the panel's edge).
    static let sideWidth: CGFloat = 6
    /// Every lane is one row: power, chevron, icon, name, M, S, ↻, − +, then its cells.
    /// Subrows and automation rows sit under it at their own height.
    static let laneRowHeight: CGFloat = 42
    static let laneHeight: CGFloat = laneRowHeight
    static let subrowHeight: CGFloat = 36
    static let autoRowHeight: CGFloat = 56
    static let rulerHeight: CGFloat = 34
    static let velocityHeight: CGFloat = 92
    static let inspectorWidth: CGFloat = 264
    /// The gap before the inspector (the window's own margins frame the face).
    static let pad: CGFloat = 10
    static let rowHeight: CGFloat = 44
    /// Everything across the face that isn't keys: with the inspector showing, and without.
    static let chromeWidth: CGFloat = narrowChromeWidth + inspectorWidth + pad
    static let narrowChromeWidth: CGFloat = headerWidth + sideWidth

    static func inspectorFits(width: CGFloat) -> Bool {
        width >= chromeWidth + BeatViewport.twoBarMinimum
    }

    /// A lane's height with the window's vertical zoom (− zoom + on the tool row).
    private var laneRow: CGFloat { max(40, (Self.laneRowHeight * CGFloat(session.stepSeq.laneHeightScale)).rounded()) }

    // Redraws on drag steps too (Model/GestureBox.swift), and on the window's edit state.
    var body: some View { Watching(session.gesture) { Watching(session.stepSeq) { gestureBody } } }

    @ViewBuilder private var gestureBody: some View {
        let _ = session.structureVersion
        let p = session.project
        if let main = p.track(mainID), let s = main.sequencer {
            let rows = p.sequencerRows(mainID)
            GeometryReader { geometry in
                // Reserve inspector width only when a complete two-bar grid still fits.
                // On compact windows the same inspector is a trailing overlay with a close key.
                let docked = Self.inspectorFits(width: geometry.size.width)
                let show = session.stepSeq.inspectorShown
                ZStack(alignment: .topTrailing) {
                    let width = max(0, geometry.size.width - (show && docked ? Self.inspectorWidth + Self.pad : 0))
                    let minimum = minimumEditorHeight()
                    Group {
                        if geometry.size.height < minimum {
                            // An unusually short landscape/floating window may scroll the chrome,
                            // not crush the editable area or crop the bottom velocity controls.
                            ScrollView(.vertical) {
                                editor(settings: s, rows: rows, width: width)
                                    .frame(height: minimum)
                            }
                        } else {
                            editor(settings: s, rows: rows, width: width)
                        }
                    }
                    .padding(.trailing, show && docked ? Self.inspectorWidth + Self.pad : 0)
                    .accessibilityHidden(show && !docked)
                    if show {
                        if !docked {
                            Color.black.opacity(0.18)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                        session.stepSeq.inspectorShown = false
                                    }
                                }
                                .accessibilityHidden(true)
                        }
                        StepInspector(mainID: mainID, settings: s, rows: rows, state: session.stepSeq,
                                      dismissible: !docked)
                            .frame(width: min(Self.inspectorWidth, geometry.size.width))
                            .frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .clipped()
            }
            .padding(.top, 6)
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
            .fileImporter(isPresented: $importing, allowedContentTypes: importKind == .kitFolder ? [.folder] : [.audio],
                          allowsMultipleSelection: importKind != .kitFolder) { result in
                guard case .success(let urls) = result else { return }
                switch importKind {
                case .sounds(let row): session.importSequencerFiles(urls, mainID: mainID, rowID: row)
                case .kitFolder: importKitFolder(urls.first)
                }
            }
            .alert(namingTitle, isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
                TextField("Name", text: $nameText)
                if naming != .kit { TextField("Folder (optional)", text: $folderText) }
                Button("Save") { save(settings: s) }
                Button("Cancel", role: .cancel) { naming = nil }
            }
            .alert("Lane Name", isPresented: Binding(get: { fullName != nil }, set: { if !$0 { fullName = nil } })) {
                Button("Done", role: .cancel) { fullName = nil }
            } message: {
                Text(fullName ?? "")
            }
        } else {
            Text("This stack has no step sequencer.").font(.system(size: 12)).foregroundStyle(palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(palette.panel)
        }
    }

    private func minimumEditorHeight() -> CGFloat {
        // Two toolbar rows + scrollbar, modes, bottom bar, ruler, one lane, shared editor and spacing.
        let input: CGFloat = session.stepInputShows(.sequencer(mainID: mainID, rowID: mainID)) ? StepInputBar.height + 8 : 0
        return 2 * Self.rowHeight + 8 + ShownScrollBar.room + 40 + Self.rowHeight + Self.rulerHeight +
            laneRow + (session.stepSeq.velocityOpen ? Self.velocityHeight : 40) + 44 + input
    }

    private func editor(settings s: BeatSequencer, rows: [Track], width: CGFloat) -> some View {
        VStack(spacing: 8) {
            toolbar(settings: s, rows: rows)
            if session.stepInputShows(.sequencer(mainID: mainID, rowID: mainID)) {
                ScrollView(.horizontal, showsIndicators: false) {
                    StepInputBar(box: session.stepInput).frame(minWidth: width)
                }
                .frame(height: StepInputBar.height)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                StepModeBar(state: session.stepSeq)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 40)
            if width < Self.narrowChromeWidth + 60 {
                // Min-width fallback: a scrollable header alongside an editable note viewport.
                // The ordinary grid's own two-finger scroll still moves through note steps.
                ScrollView(.horizontal, showsIndicators: true) {
                    grid(settings: s, rows: rows)
                        .frame(width: Self.narrowChromeWidth + 60)
                }
            } else {
                grid(settings: s, rows: rows)
            }
            ScrollView(.horizontal, showsIndicators: true) {
                bottomBar(settings: s, rows: rows).frame(minWidth: width)
            }
            .frame(height: Self.rowHeight)
        }
    }

    private var namingTitle: String {
        switch naming {
        case .kit?: return "Save Kit"
        case .template?: return "Save as Template"
        case .pattern?, nil: return "Save Pattern"
        }
    }

    private func save(settings s: BeatSequencer) {
        switch naming {
        case .kit?: session.saveStepKit(mainID: mainID, name: nameText)
        case .template?: session.saveStepPattern(mainID: mainID, name: nameText, category: folderText, template: true)
        case .pattern?: session.saveStepPattern(mainID: mainID, name: nameText, category: folderText, template: false)
        case nil: break
        }
        naming = nil
    }

    private func ask(_ n: Naming, name: String = "") {
        nameText = name
        folderText = ""
        naming = n
    }

    private func pickFiles(_ kind: ImportKind) {
        importKind = kind
        importing = true
    }

    /// Import kit…: a folder of sounds joins the kits under Imported Folders (Sample Folders).
    private func importKitFolder(_ url: URL?) {
        guard let url else { return }
        if SampleFolders.addFolder(url) {
            session.flash("KIT FOLDER ADDED · \(url.lastPathComponent.uppercased())")
            session.objectWillChange.send()
        } else {
            session.flash("THAT FOLDER CAN'T BE LINKED")
        }
    }

    private func grid(settings s: BeatSequencer, rows: [Track]) -> some View {
        let paint = BeatPaint(palette)
        return GeometryReader { geo in
            let available = max(60, geo.size.width - Self.headerWidth - Self.sideWidth)
            let _ = scroll.noteAvailable(available)
            VStack(spacing: 6) {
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
                .reportsScrollMotion(.sequencer)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.well))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(StepFace.hairline(palette), lineWidth: 1))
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

    // MARK: Tool row and strip row

    /// The tool row and the strip row scroll sideways together (two fingers, trackpad, mouse
    /// wheel) when the window is too narrow for them, with an always-shown scroll bar under them
    /// (UI/ShownScrollBar.swift). A scroll moves the rows alone; only the bar redraws.
    private func toolbar(settings s: BeatSequencer, rows: [Track]) -> some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        toolRow(settings: s, rows: rows)
                        stripRow(settings: s, rows: rows)
                    }
                    .frame(minWidth: geo.size.width, alignment: .leading)
                    .feedsScrollBars(x: toolbarBar, y: nil)
                }
                .reportsScrollMotion(.sequencer)
            }
            .frame(height: 2 * Self.rowHeight + 8)
            ShownScrollBar(box: toolbarBar, axis: .horizontal)
                .padding(.horizontal, 12)
                .frame(height: ShownScrollBar.room)
        }
    }

    private func toolRow(settings s: BeatSequencer, rows: [Track]) -> some View {
        let st = session.stepSeq
        return HStack(spacing: 10) {
            velocityMenu
            grooveMenu(settings: s)
            lanesMenu(settings: s, rows: rows)
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.9)) { st.inspectorShown.toggle() }
            } label: { StepIconLabel(icon: "info.circle", lit: st.inspectorShown, width: 52) }
            .buttonStyle(.plain)
            .help("Pattern, Row and Step inspector")
            .accessibilityLabel("Inspector")
            .accessibilityValue(st.inspectorShown ? "Shown" : "Hidden")
            midiKeys
            learnMenu
            transportKeys
            zoomControl
            Spacer(minLength: 0)
        }
        .frame(height: Self.rowHeight)
    }

    /// ✎ ▾: the velocity new steps get.
    private var velocityMenu: some View {
        Menu {
            Section("New steps") {
                ForEach(NoteVelocity.menu, id: \.self) { v in
                    Button { session.noteVelocity = v } label: {
                        if session.noteVelocity == v { MenuCheckedLabel("Velocity \(MIDIValueDisplay.current.text(v))") } else { Text("Velocity \(MIDIValueDisplay.current.text(v))") }
                    }
                }
            }
        } label: { StepIconLabel(icon: "pencil", menu: true, width: 66) }
        .help("Velocity of new steps: \(MIDIValueDisplay.current.text(session.noteVelocity))")
        .accessibilityLabel("Velocity of new steps")
        .accessibilityValue(MIDIValueDisplay.current.text(session.noteVelocity))
    }

    /// Sliders ▾: the groove. Swing (played by the regions), humanize (written into the notes),
    /// quantize and half time. The amounts are in the inspector's Pattern tab.
    private func grooveMenu(settings s: BeatSequencer) -> some View {
        Menu {
            Button { session.toggleSequencerSwing(mainID: mainID) } label: {
                if s.swingOn { MenuCheckedLabel("Swing") } else { Label("Swing", systemImage: "metronome") }
            }
            Button { session.toggleSequencerHalfTime(mainID: mainID) } label: {
                if s.halfTime { MenuCheckedLabel("Half Time") } else { Label("Half Time", systemImage: "tortoise") }
            }
            Divider()
            Button { session.humanizeSequencer(mainID: mainID) } label: { Label("Humanize Every Lane", systemImage: "water.waves") }
            Button { session.quantizeSequencer(mainID: mainID) } label: { Label("Quantize Every Lane to 1/16", systemImage: "squares.below.rectangle") }
        } label: { StepIconLabel(icon: "slider.vertical.3", menu: true, lit: s.swingOn || s.halfTime, width: 66) }
        .help("Groove: swing, half time, humanize, quantize")
        .accessibilityLabel("Groove")
    }

    /// Lanes ▾: the steps on / off (off: the arrangement's clips play), lanes and the whole pattern.
    private func lanesMenu(settings s: BeatSequencer, rows: [Track]) -> some View {
        let spare = session.kitSoundsWithoutLane(mainID: mainID)
        return Menu {
            Button { session.toggleSequencerPower(mainID: mainID) } label: {
                if !s.stepsOff { MenuCheckedLabel("Steps Play (off: the arrangement's clips play)") } else { Text("Steps Play (off: the arrangement's clips play)") }
            }
            Divider()
            if !spare.isEmpty {
                Menu("Add a Lane from the Kit") {
                    ForEach(spare, id: \.pad) { sound in
                        Button("\(DrumPad(rawValue: sound.pad)?.title ?? "PAD \(sound.pad + 1)") · \(sound.name)") { session.addKitLane(mainID: mainID, pad: sound.pad) }
                    }
                }
            }
            Button { pickFiles(.sounds(nil)) } label: { Label("Add Sounds from Files…", systemImage: "folder") }
            Menu {
                ForEach(StepRowSort.allCases, id: \.self) { key in
                    Button(key.rawValue.capitalized) { session.sortSequencerRows(mainID: mainID, by: key, ascending: true) }
                }
            } label: { Label("Sort Lanes By", systemImage: "arrow.up.arrow.down") }
            Button { session.removeUnusedSequencerRows(mainID: mainID) } label: { Label("Remove Unused Lanes", systemImage: "square.dashed") }
            Divider()
            Button { session.placeSequencerClips(mainID: mainID, focus: velocityRow(rows)?.id) } label: {
                Label("Make Clips and Open in Piano Roll", systemImage: "pianokeys")
            }
            Button(role: .destructive) { session.clearSequencerPattern(mainID: mainID) } label: { Label("Clear Every Lane", systemImage: "eraser") }
        } label: { StepIconLabel(icon: "rectangle.grid.2x2", menu: true, lit: s.stepsOff, width: 66) }
        .help(s.stepsOff ? "Lanes (the steps are off: the arrangement plays)" : "Lanes")
        .accessibilityLabel("Lanes")
        .accessibilityValue(s.stepsOff ? "Steps off" : "Steps on")
    }

    /// MIDI IN (live record into the picked lane while playing) and MIDI OUT (hear steps as they
    /// are edited), each with its lamp.
    private var midiKeys: some View {
        let st = session.stepSeq
        return HStack(spacing: 10) {
            Button { session.setSequencerLiveRecord(!st.liveRecord) } label: { lampChip("MIDI IN", on: st.liveRecord) }
                .buttonStyle(.plain)
                .help("Live record into the picked lane while playing")
                .accessibilityLabel("MIDI in, live record")
                .accessibilityValue(st.liveRecord ? "On" : "Off")
                .dawContextMenu {
                    Button { st.quantizeRecording.toggle() } label: {
                        if st.quantizeRecording { MenuCheckedLabel("Quantize to Steps") } else { Text("Quantize to Steps") }
                    }
                }
            Button { st.auditionEdits.toggle() } label: { lampChip("MIDI OUT", on: st.auditionEdits) }
                .buttonStyle(.plain)
                .help("Hear steps as they are edited")
                .accessibilityLabel("MIDI out, hear edits")
                .accessibilityValue(st.auditionEdits ? "On" : "Off")
        }
    }

    private func lampChip(_ title: String, on: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "pianokeys").font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.textPrimary)
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.textPrimary).lineLimit(1)
            Circle().fill(on ? StepFace.go : palette.textSecondary.opacity(0.3)).frame(width: 9, height: 9)
        }
        .padding(.horizontal, 12)
        .frame(height: StepFace.chipHeight)
        .stepChip(palette)
        .contentShape(Rectangle())
    }

    /// ◎: LEARN (new notes add lanes, or a note sets the picked lane; moved controls add automation rows).
    private var learnMenu: some View {
        let st = session.stepSeq
        return Menu {
            ForEach(StepLearn.allCases, id: \.self) { l in
                Button { st.learn = l } label: {
                    let title = l == .off ? "Learn Off" : (l == .add ? "Learn Add: new notes add lanes" : "Learn Assign: a note sets the picked lane")
                    if st.learn == l { MenuCheckedLabel(title) } else { Text(title) }
                }
            }
        } label: { StepIconLabel(icon: "scope", lit: st.learn != .off, width: 52) }
        .help("Learn")
        .accessibilityLabel("Learn")
        .accessibilityValue(st.learn.rawValue)
    }

    /// ● record and ▶ play: the song's own transport.
    private var transportKeys: some View {
        HStack(spacing: 10) {
            Button { session.toggleRecord() } label: {
                Image(systemName: "circle.fill").font(.system(size: 17)).foregroundStyle(StepFace.rec)
                    .frame(width: 52, height: StepFace.chipHeight)
                    .stepChip(palette, lit: session.recordArmed, tint: StepFace.rec.opacity(0.28))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Record")
            .accessibilityLabel("Record")
            .accessibilityValue(session.recordArmed ? "Armed" : "Off")
            PlayStateReader(clock.state) { play in
                Button { session.togglePlay() } label: {
                    Image(systemName: play.playing ? "stop.fill" : "play.fill").font(.system(size: 17)).foregroundStyle(StepFace.go)
                        .frame(width: 52, height: StepFace.chipHeight)
                        .stepChip(palette, lit: play.playing, tint: StepFace.go.opacity(0.22))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(play.playing ? "Stop" : "Play")
                .accessibilityLabel(play.playing ? "Stop" : "Play")
            }
        }
    }

    /// − zoom +: the lanes' height.
    private var zoomControl: some View {
        let st = session.stepSeq
        return HStack(spacing: 8) {
            Button { st.laneHeightScale = max(0.75, st.laneHeightScale - 0.25) } label: {
                Image(systemName: "minus").font(.system(size: 14, weight: .bold)).foregroundStyle(palette.textPrimary)
                    .frame(width: 34, height: StepFace.chipHeight).stepChip(palette).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Shorter lanes")
            Slider(value: Binding(get: { st.laneHeightScale }, set: { st.laneHeightScale = $0 }), in: 0.75...2)
                .tint(palette.accent)
                .frame(width: 110)
                .accessibilityLabel("Lane height")
            Button { st.laneHeightScale = min(2, st.laneHeightScale + 0.25) } label: {
                Image(systemName: "plus").font(.system(size: 14, weight: .bold)).foregroundStyle(palette.textPrimary)
                    .frame(width: 34, height: StepFace.chipHeight).stepChip(palette).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Taller lanes")
        }
    }

    private func stripRow(settings s: BeatSequencer, rows: [Track]) -> some View {
        let row = velocityRow(rows)
        return HStack(spacing: 8) {
            StepKitPatternStrip(mainID: mainID, settings: s, onImportKit: { pickFiles(.kitFolder) },
                                onSavePattern: { ask(.pattern, name: s.patternName ?? "") })
            lengthMenu(settings: s)
            rateMenu(settings: s)
            directionMenu(settings: s)
            groupMenu(settings: s)
            if let row {
                rotateMenu(row)
                startMenu(row, settings: s)
            }
            miniMap(settings: s, rows: rows)
            pageMenu(settings: s)
            Spacer(minLength: 0)
        }
        .frame(height: Self.rowHeight)
    }

    /// The mini map, outlining the steps on screen: it watches the scroll (a BeatScrolled leaf),
    /// so a sideways scroll moves its outline and redraws nothing else of the strip.
    private func miniMap(settings s: BeatSequencer, rows: [Track]) -> some View {
        let available = scroll.available
        return BeatScrolled(scroll: scroll, available: available) { view in
            BeatEdited(gesture: session.gesture) {
                let current = session.project.track(mainID)?.sequencer ?? s
                let liveRows = session.project.sequencerRows(mainID)
                let lanes = liveRows.map { StepMiniLane(color: $0.color.color, lit: laneSteps($0, settings: current).map(\.on)) }
                StepMiniMap(lanes: lanes, steps: current.steps, shown: view.visibleSteps) { step in scroll.show(step: step) }
            }
        }
    }

    /// Steps ▾: a length from the 3-, 4-, 5- and 7-step families (1 … 64), the beat grouping's
    /// family first, or one step shorter / longer.
    private func lengthMenu(settings s: BeatSequencer) -> some View {
        let group = s.stepGroup ?? 4
        let all = BeatSequencer.lengthFamilies
        let families = all.filter { $0.title == "\(group)" } + all.filter { $0.title != "\(group)" }
        return Menu {
            Button { session.setPatternLength(mainID: mainID, steps: s.steps - 1) } label: { Label("One Step Shorter", systemImage: "minus") }
                .disabled(s.steps <= 1)
            Button { session.setPatternLength(mainID: mainID, steps: s.steps + 1) } label: { Label("One Step Longer", systemImage: "plus") }
                .disabled(s.steps >= BeatSequencer.maxSteps)
            ForEach(families, id: \.title) { family in
                Section("\(family.title)-step lengths") {
                    ForEach(family.steps, id: \.self) { n in
                        Button { session.setPatternLength(mainID: mainID, steps: n) } label: {
                            if n == s.steps { MenuCheckedLabel("\(n) Steps") } else { Text("\(n) Steps") }
                        }
                    }
                }
            }
        } label: { StepDropChip(value: "\(s.steps) Steps") }
        .help("Pattern length")
        .accessibilityLabel("Pattern length, \(s.steps) steps")
    }

    /// Rate ▾: any straight, dotted or triplet note value.
    private func rateMenu(settings s: BeatSequencer) -> some View {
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
        } label: { StepDropChip(icon: "music.note", value: s.stepRate.label) }
        .help("Step rate")
        .accessibilityLabel("Step rate, \(s.stepRate.label)")
    }

    /// Direction ▾: seven ways through the steps.
    private func directionMenu(settings s: BeatSequencer) -> some View {
        let d = s.direction ?? .forward
        return Menu {
            ForEach(StepDirection.allCases) { x in
                Button {
                    session.setPatternSettings(mainID: mainID, label: "Pattern direction") { $0.direction = x == .forward ? nil : x }
                } label: {
                    if x == d { MenuCheckedLabel(x.title) } else { Label(x.title, systemImage: x.icon) }
                }
            }
        } label: { StepDropChip(icon: d.icon, value: d.title) }
        .help("Direction")
        .accessibilityLabel("Direction, \(d.title)")
    }

    static let stepGroups = [3, 4, 5, 7]

    /// 4/4 ▾: how the ruler and keys group the steps (3, 4, 5 or 7 a beat). Only the drawing.
    private func groupMenu(settings s: BeatSequencer) -> some View {
        let g = s.stepGroup ?? 4
        return Menu {
            ForEach(Self.stepGroups, id: \.self) { n in
                Button {
                    session.setPatternSettings(mainID: mainID, label: "Beat grouping") { $0.stepGroup = n == 4 ? nil : n }
                } label: {
                    if n == g { MenuCheckedLabel("\(n)/4 · \(n) steps a beat") } else { Text("\(n)/4 · \(n) steps a beat") }
                }
            }
        } label: { StepDropChip(value: "\(g)/4") }
        .help("Beat grouping of the ruler and keys")
        .accessibilityLabel("Beat grouping, \(g) steps a beat")
    }

    private func rotationKey(_ row: Track, _ mode: StepEditMode) -> String { "\(row.id.uuidString)/\(mode.rawValue)" }

    /// ↻ N ▾: rotate the picked lane in the edit mode (On/Off moves every value with its step;
    /// another mode moves that mode alone). N counts the net steps since the window opened.
    private func rotateMenu(_ row: Track) -> some View {
        let mode = session.stepSeq.mode
        let n = session.stepSeq.rotations[rotationKey(row, mode)] ?? 0
        return Menu {
            Section("\(row.name) · \(mode.title)") {
                Button { rotate(row, mode, -1) } label: { Label("Rotate Left One Step", systemImage: "arrow.left") }
                Button { rotate(row, mode, 1) } label: { Label("Rotate Right One Step", systemImage: "arrow.right") }
                Button { rotate(row, mode, -n) } label: { Label("Rotate Back to Start", systemImage: "arrow.uturn.backward") }
                    .disabled(n == 0)
                if mode != .onOff {
                    Button { session.resetSteps(mainID: mainID, rowID: row.id, mode: mode) } label: { Label("Reset \(mode.title)", systemImage: "arrow.counterclockwise") }
                }
            }
        } label: { StepDropChip(icon: "arrow.clockwise", value: n > 0 ? "+\(n)" : "\(n)") }
        .help("Rotate \(row.name)'s \(mode.title)")
        .accessibilityLabel("Rotate \(row.name)")
        .accessibilityValue("\(n) steps")
    }

    private func rotate(_ row: Track, _ mode: StepEditMode, _ k: Int) {
        guard k != 0 else { return }
        if mode == .onOff { session.rotateSequencer(mainID: mainID, rowID: row.id, by: k) } else { session.rotateSubrow(mainID: mainID, rowID: row.id, mode: mode, by: k) }
        session.stepSeq.rotations[rotationKey(row, mode), default: 0] += k
    }

    /// ⏭ N ▾: the step the picked lane starts on (it starts late by N steps).
    private func startMenu(_ row: Track, settings s: BeatSequencer) -> some View {
        let r = row.seqLane?.row ?? BeatRowSettings()
        let now = r.startOffset ?? 0
        let n = Project.rowSteps(row.seqLane, s)
        return Menu {
            Section("\(row.name) starts on") {
                ForEach(0..<min(16, n), id: \.self) { k in
                    Button {
                        session.setRowSettings(mainID: mainID, rowID: row.id, label: "Start offset") { $0.startOffset = k == 0 ? nil : k }
                    } label: {
                        if k == now { MenuCheckedLabel("Step \(k + 1)") } else { Text("Step \(k + 1)") }
                    }
                }
            }
        } label: { StepDropChip(icon: "forward.end", value: "\(now)") }
        .help("\(row.name)'s start offset")
        .accessibilityLabel("\(row.name) start offset")
        .accessibilityValue("\(now) steps")
    }

    /// …: cut, copy, paste or clear a page (16 steps) on every lane.
    private func pageMenu(settings s: BeatSequencer) -> some View {
        let pages = max(1, (s.steps + BeatSequencer.stepsPerBar - 1) / BeatSequencer.stepsPerBar)
        return Menu {
            ForEach(0..<pages, id: \.self) { p in
                Menu("Bar \(p + 1), Every Lane") {
                    Button { session.pageEdit(mainID: mainID, page: p, action: .cut) } label: { Label("Cut", systemImage: "scissors") }
                    Button { session.pageEdit(mainID: mainID, page: p, action: .copy) } label: { Label("Copy", systemImage: "doc.on.doc") }
                    Button { session.pageEdit(mainID: mainID, page: p, action: .paste) } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                    Button(role: .destructive) { session.pageEdit(mainID: mainID, page: p, action: .clear) } label: { Label("Clear", systemImage: "eraser") }
                }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).foregroundStyle(palette.textPrimary)
                .frame(width: 44, height: StepFace.chipHeight).stepChip(palette).contentShape(Rectangle())
        }
        .help("Bars: cut, copy, paste or clear a bar on every lane")
        .accessibilityLabel("Bar edits")
    }

    // MARK: Ruler

    /// Bar pills 1–4 with a tick per step (taller at each beat of the grouping), and the playhead.
    private func ruler(settings s: BeatSequencer, rows: [Track], view: BeatViewport, paint: BeatPaint) -> some View {
        let span = hopSpan
        let group = s.stepGroup ?? 4
        let more = view.contentWidth > view.width + 0.5
        return HStack(spacing: 0) {
            Text(more ? "TWO FINGERS SIDEWAYS FOR BARS 3–4" : (s.halfTime ? "HALF TIME" : ""))
                .font(.system(size: ShellType.floor, weight: .medium)).foregroundStyle(paint.dim.opacity(0.8))
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.leading, 12)
                .frame(width: Self.headerWidth, alignment: .leading)
            TransportReader(clock.position) { t in
                let at = BeatGrid.position(songBeat: t.positionBeats, start: span.start, end: span.end, steps: s.steps,
                                           stepBeats: s.playedStepBeats)
                Canvas { ctx, size in
                    let pill: CGFloat = 20
                    for bar in 0..<(BeatSequencer.maxSteps / BeatSequencer.stepsPerBar) {
                        let a = view.x(ofStep: bar * BeatSequencer.stepsPerBar), b = view.x(ofStep: (bar + 1) * BeatSequencer.stepsPerBar)
                        guard b > 0, a < size.width else { continue }
                        let past = bar * BeatSequencer.stepsPerBar >= s.steps
                        let r = CGRect(x: a + 1, y: 1, width: b - a - 2, height: pill)
                        ctx.fill(Path(roundedRect: r, cornerRadius: 6), with: .color(paint.key.opacity(past ? 0.45 : 1)))
                        ctx.draw(Text("\(bar + 1)").font(.system(size: 12, weight: .semibold)).foregroundColor(past ? paint.dim : paint.text),
                                 at: CGPoint(x: r.minX + 9, y: r.midY), anchor: .leading)
                    }
                    for i in view.visibleSteps {
                        let x = view.x(ofStep: i) + view.keyWidth / 2
                        let beat = i % group == 0
                        let h: CGFloat = beat ? 8 : 4
                        ctx.fill(Path(CGRect(x: x - 0.5, y: size.height - h - 1, width: 1, height: h)),
                                 with: .color(paint.dim.opacity(i >= s.steps ? 0.25 : (beat ? 0.8 : 0.45))))
                    }
                    if let at {
                        let x = CGFloat(at) * view.keyWidth - view.scroll
                        if x >= 0 && x <= size.width {
                            ctx.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(palette.accent))
                        }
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
        BeatGrid.cells(Project.lanePattern(row, settings: s), count: BeatSequencer.maxSteps).map(\.step)
    }

    private func lane(_ row: Track, settings s: BeatSequencer, available: CGFloat, paint: BeatPaint) -> some View {
        let selected = session.selectedChannelID == row.id
        let color = row.color.color
        let source = laneSource(row)
        let mode = session.stepSeq.mode
        let h = laneRow
        return HStack(spacing: 0) {
            laneHeader(row, settings: s, selected: selected, color: color, source: source)
                .frame(width: Self.headerWidth, height: h)
            Group {
                if mode == .onOff {
                    laneKeys(row, settings: s, available: available, height: h, color: color, paint: paint)
                } else {
                    valueKeys(row, mode: mode, settings: s, available: available, height: h, color: color, paint: paint)
                }
            }
            .frame(width: available, height: h)
            // Step Input's cursor: the step the next key goes into.
            .overlay { if session.stepInputOn { StepCursorColumn(box: session.stepInput, scroll: scroll, mainID: mainID, available: available) } }
            .clipped()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(row.name) steps, \(mode.title)")
            Color.clear.frame(width: Self.sideWidth, height: h)
        }
        .frame(height: h)
        .background(dropLane == row.id ? color.opacity(0.2) : Color.clear)
        .overlay(alignment: .bottom) { rowLine }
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

    /// The hairline under every row of the lanes panel.
    private var rowLine: some View { Rectangle().fill(StepFace.hairline(palette)).frame(height: 1) }

    /// A lane's keys: the only part of the lane a sideways scroll redraws (BeatScrolled).
    private func laneKeys(_ row: Track, settings s: BeatSequencer, available: CGFloat, height: CGFloat,
                          color: Color, paint: BeatPaint) -> some View {
        let st = session.stepSeq
        return BeatScrolled(scroll: scroll, available: available) { view in
            BeatEdited(gesture: session.gesture) {
                let current = session.project.track(mainID)?.sequencer ?? s
                let liveRow = session.project.track(row.id) ?? row
                let liveSteps = laneSteps(liveRow, settings: current)
                // During a screen-only edit the engine is still playing the committed notes.
                // Read their actual onset schedule, but draw the current cells under the finger.
                let playRow = session.liveEditBase?.track(row.id) ?? liveRow
                let playSettings = session.liveEditBase?.track(mainID)?.sequencer ?? current
                let enabled = laneSource(liveRow).playsSteps && !current.stepsOff &&
                    !liveRow.mute && !session.live(row.id).implicitMute
                let span: (start: Double, end: Double)? = enabled ? hopSpan : nil
                // A lane with its own length, rate or direction: the same ticks as its renderer.
                let ticks: [StepRender.Tick]? = span != nil && BeatGrid.needsRender(playRow.seqLane, settings: playSettings)
                    ? rowTicks(playRow, settings: playSettings) : nil
                let starts = BeatHop.Starts(notes: span == nil ? [] : Project.lanePattern(playRow, settings: playSettings),
                                            count: span == nil ? 0 : (playRow.seqLane?.row?.length ?? playSettings.steps))
                BeatLaneKeys(steps: liveSteps, view: view, patternSteps: Project.rowSteps(liveRow.seqLane, current),
                             group: current.stepGroup ?? 4, height: height, color: color, paint: paint, fingers: scroll,
                         onPaint: { idx, on in
                             st.pick(row.id, idx)
                             if on, let last = idx.max(), last >= Project.rowSteps(session.project.track(row.id)?.seqLane,
                                                                                    session.project.track(mainID)?.sequencer ?? current) {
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
            // The lit steps flash as the playhead plays them (only where the lane plays its steps).
            .overlay {
                if let span {
                    BeatLaneHops(position: clock.position, steps: liveSteps, starts: starts, view: view,
                                 settings: playSettings, ticks: ticks, meta: playRow.seqLane?.meta ?? [:],
                                 delayMs: playRow.playback.delayMs, span: span, color: color, paint: paint)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    if let ticks {
                        StepRowPlayhead(position: clock.position, ticks: ticks, spanStart: span.start, view: view, color: paint.text)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            }
            }
        }
    }

    /// The steps a lane plays across the audition span, as the render plays them (same seed).
    private func rowTicks(_ row: Track, settings s: BeatSequencer) -> [StepRender.Tick] {
        let span = hopSpan
        let lane = row.seqLane
        return StepRender.ticks(rowSteps: s.steps, row: lane?.row ?? BeatRowSettings(), meta: lane?.meta ?? [:],
                                pattern: BeatGrid.renderSettings(s, keyShift: 0),
                                length: max(span.end - span.start, s.patternLengthBeats), seed: StepRender.seed(row.id))
    }

    /// A lane (or subrow) in any mode but On/Off: its values as bars, dots or names.
    private func valueKeys(_ row: Track, mode: StepEditMode, settings s: BeatSequencer, available: CGFloat,
                           height: CGFloat, color: Color, paint: BeatPaint) -> some View {
        let st = session.stepSeq
        return BeatScrolled(scroll: scroll, available: available) { view in
            BeatEdited(gesture: session.gesture) {
                let current = session.project.track(mainID)?.sequencer ?? s
                let liveRow = session.project.track(row.id) ?? row
                let values = session.project.stepValues(row.id, mode: mode)
                let lit = laneSteps(liveRow, settings: current).map(\.on)
                let length = (mode == .loopStart || mode == .loopEnd) ? (liveRow.seqLane?.row?.length ?? current.steps)
                    : Project.rowSteps(liveRow.seqLane, current)
                StepValueKeys(mode: mode, values: values, lit: lit, view: view, patternSteps: length,
                          color: color, paint: paint, fingers: scroll, height: height,
                          onSet: { v in
                              let active = v.filter { $0.value != 0 }.map(\.key)
                              let rowCount = Project.rowSteps(session.project.track(row.id)?.seqLane,
                                                              session.project.track(mainID)?.sequencer ?? current)
                              if mode == .onOff, let last = active.max(), last >= rowCount {
                                  session.setSequencerSteps(mainID: mainID, rowID: row.id, steps: active, on: true,
                                                            velocity: session.noteVelocity, live: true)
                              } else {
                                  session.setStepValues(mainID: mainID, rowID: row.id, mode: mode, v, live: true)
                              }
                          },
                          onEnd: { label in session.commitSequencerGesture(label) },
                          onTakeBack: { session.cancelLiveEdit() },
                          onPick: { k in st.pick(row.id, [k]) },
                          onTapValue: { k, v in
                              session.setStepValues(mainID: mainID, rowID: row.id, mode: mode, [k: v])
                          },
                          onTapReset: { k in
                              guard let target = session.project.track(row.id),
                                    let value = mode.tapResetValue(home: Session.laneRoot(target)) else { return }
                              session.setStepValues(mainID: mainID, rowID: row.id, mode: mode, [k: value])
                          })
            }
        }
    }

    /// Where the sequencer loops in the song (the cycle, else bar 1 to the song's end): the
    /// ruler's line and the hops read the pattern position from it.
    private var hopSpan: (start: Double, end: Double) {
        let tr = session.project.transport
        return BeatGrid.auditionSpan(cycleOn: tr.loopEnabled, cycleStart: tr.loopStartBeats, cycleEnd: tr.loopEndBeats,
                                     songEnd: session.project.songEndBeats)
    }

    /// A tap on a lane's name: pick the lane and hear its sound.
    private func pickAndHear(_ row: Track) {
        session.select(row.id)
        session.auditionSequencerRow(row.id)
    }

    /// Where the lane's track plays from right now (Model/PlaybackModes.swift): its steps, its
    /// clips in the arrangement (the lane bypassed), its steps over them, or nothing.
    private func laneSource(_ row: Track) -> LaneSource {
        BeatGrid.laneSource(row.seqLane, hasClips: BeatGrid.hasClips(row.regions), mode: session.project.editLaneMode(mainID))
    }

    /// The lane's header, left to right: power (the lane on / off), the chevron (its subrows), its
    /// track's icon, its name (why it is bypassed under it, when it is), M and S, ↻ (a new random
    /// part in the edit mode) and − + (the row's note). Tap the name to pick the lane and hear it.
    /// The picked lane takes an accent outline; nothing else changes. Its menu is the lane's
    /// context menu (and … on the bottom bar).
    private func laneHeader(_ row: Track, settings s: BeatSequencer, selected: Bool, color: Color, source: LaneSource) -> some View {
        let expanded = row.seqLane?.expanded == true
        let mode = session.stepSeq.mode
        let pitch = BeatGrid.lanePitch(Project.lanePattern(row, settings: s), home: Session.laneRoot(row))
        return HStack(spacing: 2) {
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
                HStack(spacing: 7) {
                    Image(systemName: AltTrackIcon.name(row)).font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(color)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(row.name).font(.system(size: 14, weight: .medium)).foregroundStyle(palette.textPrimary)
                            .lineLimit(source.reason == nil ? 2 : 1).minimumScaleFactor(0.8)
                        if let reason = source.reason {
                            Text(reason).font(.system(size: ShellType.floor, weight: .semibold))
                                .foregroundStyle(source == .override ? BeatLook.amber : palette.textSecondary)
                                .lineLimit(1).minimumScaleFactor(0.6)
                        }
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(row.name) · \(row.seqLane?.sound ?? "no sound")")
            .accessibilityLabel("\(row.name), \(row.seqLane?.sound ?? "no sound"), select and hear")
            .accessibilityValue(source.reason ?? "")
            .accessibilityAction(named: Text("Show full name")) { fullName = row.name }
            BeatLaneStrip(live: session.live(row.id), rowID: row.id)
            headerKey("arrow.triangle.2.circlepath", name: "New random \(mode.title) for \(row.name)") { regenerate(row, mode) }
            HStack(spacing: 0) {
                headerKey("minus", name: "\(row.name)'s note down (\(StepEdit.noteName(pitch)))") {
                    session.setRowNote(mainID: mainID, rowID: row.id, pitch: max(0, pitch - 1))
                }
                headerKey("plus", name: "\(row.name)'s note up (\(StepEdit.noteName(pitch)))") {
                    session.setRowNote(mainID: mainID, rowID: row.id, pitch: min(127, pitch + 1))
                }
            }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.control))
        }
        .padding(.leading, 4).padding(.trailing, 8)
        .frame(maxHeight: .infinity)
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(palette.accent, lineWidth: selected ? 1.5 : 0).padding(2))
    }

    /// ↻: On/Off gives the lane a new random part; another mode new random values for its lit steps.
    private func regenerate(_ row: Track, _ mode: StepEditMode) {
        if mode == .onOff { session.randomizeSequencerLane(mainID: mainID, rowID: row.id) } else { session.randomizeSteps(mainID: mainID, rowID: row.id, mode: mode) }
    }

    private func headerKey(_ icon: String, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.textPrimary)
                .frame(width: 28, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }

    // MARK: Subrows

    /// A lane's subrows: one per edit mode it shows (never two of one mode), each with remove,
    /// its handle (move up / down, rotate, reset) and its mode (swap to a mode not shown); then Add Subrow.
    private func subrows(_ row: Track, settings s: BeatSequencer, available: CGFloat, paint: BeatPaint) -> some View {
        let modes = row.seqLane?.subrows ?? []
        let color = row.color.color
        let spare = StepEditMode.subrowModes.filter { !modes.contains($0) }
        return VStack(spacing: 0) {
            ForEach(modes) { m in
                HStack(spacing: 0) {
                    subrowHeader(row, mode: m, shown: modes)
                        .frame(width: Self.headerWidth, height: Self.subrowHeight)
                    valueKeys(row, mode: m, settings: s, available: available, height: Self.subrowHeight, color: color, paint: paint)
                        .frame(width: available, height: Self.subrowHeight)
                        .clipped()
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("\(row.name) \(m.title)")
                    Color.clear.frame(width: Self.sideWidth, height: Self.subrowHeight)
                }
                .overlay(alignment: .bottom) { rowLine }
            }
            if !spare.isEmpty {
                HStack {
                    Menu {
                        ForEach(spare) { m in
                            Button { session.setSubrow(row.id, mode: m, shown: true) } label: { Label(m.title, systemImage: m.icon) }
                        }
                    } label: {
                        Label("Add Subrow", systemImage: "plus").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.textSecondary)
                            .padding(.horizontal, 10).frame(height: 28)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Add a subrow to \(row.name)")
                    Spacer(minLength: 0)
                }
                .padding(.leading, 76)
                .frame(height: 32)
                .overlay(alignment: .bottom) { rowLine }
            }
        }
    }

    private func subrowHeader(_ row: Track, mode m: StepEditMode, shown: [StepEditMode]) -> some View {
        let i = shown.firstIndex(of: m) ?? 0
        return HStack(spacing: 4) {
            Button { session.setSubrow(row.id, mode: m, shown: false) } label: {
                Image(systemName: "minus").font(.system(size: 11, weight: .bold)).foregroundStyle(palette.textSecondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(palette.control))
                    .frame(width: 30, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Remove the \(m.title) subrow")
            .accessibilityLabel("Remove \(row.name)'s \(m.title) subrow")
            Menu {
                Button { session.moveSubrow(row.id, mode: m, by: -1) } label: { Label("Move Up", systemImage: "arrow.up") }
                    .disabled(i == 0)
                Button { session.moveSubrow(row.id, mode: m, by: 1) } label: { Label("Move Down", systemImage: "arrow.down") }
                    .disabled(i == shown.count - 1)
                Divider()
                Button { rotate(row, m, -1) } label: { Label("Rotate \(m.title) Left", systemImage: "arrow.left") }
                Button { rotate(row, m, 1) } label: { Label("Rotate \(m.title) Right", systemImage: "arrow.right") }
                Button { session.resetSteps(mainID: mainID, rowID: row.id, mode: m) } label: { Label("Reset \(m.title)", systemImage: "arrow.counterclockwise") }
            } label: {
                Image(systemName: "circle.grid.2x3.fill").font(.system(size: 10)).foregroundStyle(palette.textSecondary)
                    .frame(width: 30, height: 32).contentShape(Rectangle())
            }
            .help("Move, rotate or reset the \(m.title) subrow")
            .accessibilityLabel("\(row.name)'s \(m.title) subrow: move, rotate, reset")
            Menu {
                ForEach(StepEditMode.subrowModes) { other in
                    Button { session.replaceSubrow(row.id, from: m, to: other) } label: {
                        if other == m { MenuCheckedLabel(other.title) } else { Label(other.title, systemImage: other.icon) }
                    }
                    .disabled(other != m && shown.contains(other))
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: m.icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(row.color.color).frame(width: 18)
                    Text(m.title).font(.system(size: 13, weight: .medium)).foregroundStyle(palette.textPrimary).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.textSecondary)
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 28)
                .stepChip(palette, corner: 7)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("\(row.name) subrow, \(m.title)")
        }
        .padding(.leading, 4).padding(.trailing, 10)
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
                        Label("Add Automation Row", systemImage: "chart.xyaxis.line").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.textSecondary)
                            .padding(.horizontal, 10).frame(height: 28)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Add an automation row")
                    Spacer(minLength: 0)
                }
                .padding(.leading, 34)
                .frame(height: 36)
            }
        }
    }

    private func autoRow(_ a: BeatAutoRow, settings s: BeatSequencer, available: CGFloat, paint: BeatPaint) -> some View {
        let lane = session.project.track(a.trackID)
        let color = lane?.color.color ?? palette.accent
        let n = a.row.length ?? s.steps
        return HStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { session.changeAutoRow(mainID: mainID, rowID: a.id, label: a.on ? "Automation row off" : "Automation row on") { $0.on.toggle() } } label: {
                    BeatPowerDot(on: a.on, fill: a.on ? palette.accent : palette.control)
                }
                .buttonStyle(.plain)
                .help(a.on ? "Automation row on" : "Automation row off")
                .accessibilityLabel("\(a.name) on")
                .accessibilityValue(a.on ? "On" : "Off")
                Image(systemName: "chart.xyaxis.line").font(.system(size: 14, weight: .semibold)).foregroundStyle(color)
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.control))
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.name).font(.system(size: 14, weight: .medium)).foregroundStyle(palette.textPrimary).lineLimit(1).minimumScaleFactor(0.7)
                    Text(lane?.name ?? "No lane").font(.system(size: 11)).foregroundStyle(palette.textSecondary).lineLimit(1)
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
                } label: { StepDropChip(value: autoShape(a, steps: n), width: 84) }
                .accessibilityLabel("\(a.name) shape")
            }
            .padding(.leading, 4).padding(.trailing, 10)
            .frame(width: Self.headerWidth, height: Self.autoRowHeight)
            BeatScrolled(scroll: scroll, available: available) { view in
                BeatEdited(gesture: session.gesture) {
                    let current = session.project.track(mainID)?.sequencer ?? s
                    let latest = current.autoRows?.first(where: { $0.id == a.id }) ?? a
                    StepAutoKeys(values: latest.values, slides: latest.slides, view: view, patternSteps: latest.row.length ?? current.steps,
                                 color: color, paint: paint, fingers: scroll,
                             height: Self.autoRowHeight,
                             onSet: { v in session.setAutoValues(mainID: mainID, rowID: a.id, v, live: true) },
                             onEnd: { session.commitSequencerGesture("Automation") },
                             onTakeBack: { session.cancelLiveEdit() })
                }
            }
            .frame(width: available, height: Self.autoRowHeight)
            .clipped()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(a.name) automation, \(lane?.name ?? "")")
            Color.clear.frame(width: Self.sideWidth, height: Self.autoRowHeight)
        }
        .frame(height: Self.autoRowHeight)
        .overlay(alignment: .bottom) { rowLine }
    }

    /// The row's shape on its chip: Slide (every step slides), Hold (none) or Auto (some).
    private func autoShape(_ a: BeatAutoRow, steps n: Int) -> String {
        a.slides.isEmpty ? "Hold" : (a.slides.count >= n ? "Slide" : "Auto")
    }

    @ViewBuilder
    private func laneMenu(_ row: Track) -> some View {
        Button { fullName = row.name } label: { Label("Show Full Name…", systemImage: "text.alignleft") }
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
            Button { pickFiles(.sounds(row.id)) } label: { Label("Replace Sound from Files…", systemImage: "folder") }
            Button { session.openRack(row.id) } label: { Label("Audio FX…", systemImage: "slider.horizontal.3") }
        }
        Group {
            Divider()
            Button { session.duplicateSequencerRow(row.id) } label: { Label("Duplicate Lane", systemImage: "plus.square.on.square") }
            Button { session.moveSequencerRow(row.id, by: -1) } label: { Label("Move Lane Up", systemImage: "arrow.up") }
            Button { session.moveSequencerRow(row.id, by: 1) } label: { Label("Move Lane Down", systemImage: "arrow.down") }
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
                Text("Add Lane").font(.system(size: 13, weight: .semibold))
                Text("\(sounds.count)").font(.system(size: 11, weight: .bold)).monospacedDigit()
                    .foregroundStyle(palette.textSecondary)
            }
            .foregroundStyle(palette.textPrimary)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .stepChip(palette)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Add a lane for one of the kit's \(sounds.count) unused sounds")
    }

    private func filesRow(empty: Bool) -> some View {
        Button { pickFiles(.sounds(nil)) } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus.square.dashed").font(.system(size: 16, weight: .medium))
                Text(empty ? "Pick a kit above, drop sounds here, or tap to add sounds from Files"
                           : "Drop sounds or a folder here, or tap to add sounds from Files")
                    .font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(palette.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 9).strokeBorder(palette.textSecondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add sounds from the Files app")
    }

    // MARK: The velocity lane

    /// The lane the velocity lane, the strip's ↻ / ⏭ and the bottom bar act on: the picked lane, else the first.
    private func velocityRow(_ rows: [Track]) -> Track? {
        rows.first { $0.id == session.selectedChannelID } ?? rows.first
    }

    /// The one shared step-value editor, docked under the lanes in the picked track's colour.
    /// Its menu chooses an actual edit mode without changing the upper grid. Velocity keeps its
    /// original bars and optional waiting-velocity edit; every other mode reuses the live value keys.
    private func velocityLane(_ row: Track, settings s: BeatSequencer, available: CGFloat, paint: BeatPaint) -> some View {
        let color = row.color.color
        let st = session.stepSeq
        let open = st.velocityOpen
        let mode = st.sharedEditMode
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Button { withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.9)) { st.velocityOpen.toggle() } } label: {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .foregroundStyle(palette.textSecondary)
                            .frame(width: 24, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(open ? "Fold the step value lane" : "Open the step value lane")
                    Menu {
                        ForEach(StepEditMode.allCases) { choice in
                            Button {
                                st.sharedEditMode = choice
                                st.velocityOpen = true
                            } label: {
                                if choice == mode { MenuCheckedLabel(choice.title) }
                                else { Label(choice.title, systemImage: choice.icon) }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: mode.icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(color).frame(width: 22)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(mode.title).font(.system(size: 14, weight: .medium)).foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)
                                Text(row.name).font(.system(size: 11)).foregroundStyle(palette.textSecondary).lineLimit(1)
                            }
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(palette.textSecondary)
                        }
                        .padding(.trailing, 8)
                        .frame(minHeight: 28)
                        .contentShape(Rectangle())
                    }
                    .help("Choose the parameter to edit or randomize")
                    .accessibilityLabel("Step value edit mode, \(row.name)")
                    .accessibilityValue(mode.title)
                }
                if open {
                    HStack(spacing: 6) {
                        Button { session.randomizeSharedEditor(mainID: mainID, rowID: row.id, mode: mode) } label: {
                            Image(systemName: "die.face.5").font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                                .frame(width: 36, height: 30)
                                .stepChip(palette, corner: 7)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Randomize \(mode.title)")
                        .accessibilityLabel("Randomize \(row.name)'s \(mode.title)")
                        if mode == .velocity {
                            Toggle(isOn: Binding(get: { st.velocityInactive }, set: { st.velocityInactive = $0 })) {
                                Text("Unlit steps too").font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.textPrimary)
                            }
                            .toggleStyle(.button)
                            .tint(palette.accent)
                            .help("Set the velocity of steps that are not lit yet")
                        }
                    }
                    .padding(.leading, 30)
                }
            }
            .padding(.horizontal, 6)
            .frame(width: Self.headerWidth, alignment: .leading)
            if open {
                Group {
                    if mode == .velocity {
                        if st.velocityInactive {
                            unlitVelocityKeys(row, settings: s, available: available, color: color, paint: paint)
                        } else {
                            velocityKeys(row, settings: s, available: available, color: color, paint: paint)
                        }
                    } else {
                        valueKeys(row, mode: mode, settings: s, available: available, height: Self.velocityHeight - 12,
                                  color: color, paint: paint)
                    }
                }
                .id("\(row.id.uuidString)/\(mode.rawValue)")
                .frame(width: available, height: Self.velocityHeight - 12)
                .clipped()
                .accessibilityElement(children: .contain)
                .accessibilityLabel("\(row.name) \(mode.title)")
            }
            Spacer(minLength: 0)
        }
        .frame(height: open ? Self.velocityHeight : 40)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.well))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(StepFace.hairline(palette), lineWidth: 1))
    }

    /// Every step's velocity: a lit step's own, an unlit step's waiting velocity (or the velocity
    /// new steps get), drawn fainter.
    private func unlitVelocityKeys(_ row: Track, settings s: BeatSequencer, available: CGFloat,
                                   color: Color, paint: BeatPaint) -> some View {
        return BeatScrolled(scroll: scroll, available: available) { view in
            BeatEdited(gesture: session.gesture) {
                let current = session.project.track(mainID)?.sequencer ?? s
                let liveRow = session.project.track(row.id) ?? row
                let liveSteps = laneSteps(liveRow, settings: current)
                let meta = liveRow.seqLane?.meta ?? [:]
                let fallback = session.noteVelocity
                let values: [Int?] = liveSteps.enumerated().map { i, st in st.on ? st.velocity : (meta[i]?.pendingVelocity ?? fallback) }
                StepValueKeys(mode: .velocity, values: values, lit: liveSteps.map(\.on), view: view,
                              patternSteps: Project.rowSteps(liveRow.seqLane, current),
                          color: color, paint: paint, fingers: scroll, height: Self.velocityHeight - 12, editsUnlit: true,
                          onSet: { v in session.setStepValues(mainID: mainID, rowID: row.id, mode: .velocity, v, live: true) },
                          onEnd: { _ in session.commitSequencerGesture("Step velocity") },
                          onTakeBack: { session.cancelLiveEdit() })
            }
        }
    }

    /// The velocity bars: with the ruler and the keys, the only part a sideways scroll redraws.
    private func velocityKeys(_ row: Track, settings s: BeatSequencer, available: CGFloat,
                              color: Color, paint: BeatPaint) -> some View {
        BeatScrolled(scroll: scroll, available: available) { view in
            BeatEdited(gesture: session.gesture) {
                let current = session.project.track(mainID)?.sequencer ?? s
                let liveRow = session.project.track(row.id) ?? row
                BeatVelocityKeys(steps: laneSteps(liveRow, settings: current), view: view,
                                 patternSteps: Project.rowSteps(liveRow.seqLane, current), height: Self.velocityHeight - 12,
                             color: color, paint: paint, fingers: scroll,
                             onSet: { values in session.setSequencerVelocities(mainID: mainID, rowID: row.id, values, live: true) },
                             onEnd: { session.commitSequencerGesture("Step velocity") },
                             onTakeBack: { session.cancelLiveEdit() })
            }
        }
    }

    // MARK: Bottom bar

    /// User patterns ▾ · save pattern · import kit | copy · paste · duplicate lane · undo ·
    /// templates ▾ | … the picked lane's menu.
    private func bottomBar(settings s: BeatSequencer, rows: [Track]) -> some View {
        let row = velocityRow(rows)
        let store = StepPatternStore.shared
        return HStack(spacing: 10) {
            Group {
                Menu {
                    let loose = store.patterns.filter { !$0.isTemplate && $0.category.isEmpty }
                    ForEach(store.userFolders, id: \.self) { folder in
                        Menu(folder) {
                            ForEach(store.patterns.filter { !$0.isTemplate && $0.category == folder }) { u in savedItem(u) }
                        }
                    }
                    ForEach(loose) { u in savedItem(u) }
                    if loose.isEmpty && store.userFolders.isEmpty { Text("No saved patterns yet") }
                    Divider()
                    Button { ask(.kit) } label: { Label("Save Kit…", systemImage: "square.and.arrow.down.on.square") }
                } label: { StepIconLabel(icon: "folder", menu: true, width: 76) }
                .help("Your patterns")
                .accessibilityLabel("Your patterns")
                barKey("square.and.arrow.down", "Save Pattern…") { ask(.pattern, name: s.patternName ?? "") }
                barKey("tray.and.arrow.down", "Import Kit…") { pickFiles(.kitFolder) }
                barDivider
            }
            Group {
                barKey("doc.on.doc", "Copy the picked steps (or the whole lane)", enabled: row != nil) { if let row { copy(row, settings: s) } }
                barKey("doc.on.clipboard", "Paste at the first picked step", enabled: row != nil) {
                    if let row { session.pasteSteps(mainID: mainID, rowID: row.id, at: session.stepSeq.picked(row.id).first ?? 0) }
                }
                barKey("plus.square.on.square", "Duplicate Lane", enabled: row != nil) { if let row { session.duplicateSequencerRow(row.id) } }
                barKey("arrow.uturn.backward", "Undo") { session.undo() }
                templatesMenu(store)
            }
            Spacer(minLength: 0)
            barDivider
            Menu { if let row { laneMenu(row) } } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).foregroundStyle(palette.textPrimary)
                    .frame(width: 52, height: StepFace.chipHeight).stepChip(palette).contentShape(Rectangle())
            }
            .disabled(row == nil)
            .help(row.map { "\($0.name) lane menu" } ?? "Lane menu")
            .accessibilityLabel("Lane menu")
        }
        .frame(height: Self.rowHeight)
    }

    /// A saved pattern or template: load it, make a template the one new sequencers start from,
    /// or delete it.
    private func savedItem(_ u: UserStepPattern) -> some View {
        let store = StepPatternStore.shared
        let isDefault = store.defaultTemplateID == u.id
        return Menu(isDefault ? "\(u.name) (default)" : u.name) {
            Button { session.loadStepPattern(mainID: mainID, .user(u.id)) } label: { Label("Load", systemImage: "square.and.arrow.up") }
            if u.isTemplate {
                Button { session.setDefaultStepTemplate(isDefault ? nil : u.id); session.objectWillChange.send() } label: {
                    if isDefault { MenuCheckedLabel("New Sequencers Start from This") } else { Text("New Sequencers Start from This") }
                }
            }
            Button(role: .destructive) { store.delete(u.id); session.objectWillChange.send() } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private func templatesMenu(_ store: StepPatternStore) -> some View {
        Menu {
            let templates = store.patterns.filter(\.isTemplate)
            if templates.isEmpty { Text("No templates yet") }
            ForEach(templates) { u in savedItem(u) }
            Divider()
            Button { ask(.template) } label: { Label("Save as Template…", systemImage: "doc.badge.plus") }
        } label: { StepIconLabel(icon: "cube", menu: true, width: 96) }
        .help("Templates: settings and rows, no steps")
        .accessibilityLabel("Templates")
    }

    /// Copy: the picked steps, or every step of the lane when none is picked.
    private func copy(_ row: Track, settings s: BeatSequencer) {
        let picked = session.stepSeq.picked(row.id)
        let range = picked.isEmpty ? 0...(Project.rowSteps(row.seqLane, s) - 1) : picked[0]...picked[picked.count - 1]
        session.copySteps(mainID: mainID, rowID: row.id, steps: range)
    }

    private var barDivider: some View { Rectangle().fill(StepFace.hairline(palette)).frame(width: 1, height: 26).padding(.horizontal, 4) }

    private func barKey(_ icon: String, _ name: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(enabled ? palette.textPrimary : palette.textDisabled)
                .frame(width: 64, height: StepFace.chipHeight)
                .stepChip(palette)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(name)
        .accessibilityLabel(name)
    }
}

// MARK: - A lane's M / S

/// Watches only the lane's channel box, so a mute or solo redraws just this.
struct BeatLaneStrip: View {
    @ObservedObject var live: ChannelLive
    let rowID: UUID
    @EnvironmentObject var session: Session

    var body: some View {
        // The lane's track Mute and Solo: the same switches as its track header and mixer strip
        // (Session.setMute / setSolo, one undo each), so they read the same everywhere.
        HStack(spacing: 0) {
            switchKey("M", lit: live.mute, color: Analog.audioBlue, name: "Mute", flashing: live.implicitMute && !live.mute) { session.setMute(rowID, !live.mute) }
            switchKey("S", lit: live.solo, color: Analog.vocalAmber, name: "Solo", safe: live.soloSafe) { session.pressSolo(rowID) }
        }
    }

    static let switchKeySize: CGFloat = 24

    /// M or S: drawn 24 pt, answering a touch 32 × 40 pt around it (the two never overlap).
    /// `flashing`: silenced by another lane's solo (implicit mute); `safe`: Solo Safe's slash.
    private func switchKey(_ title: String, lit: Bool, color: Color, name: String, flashing: Bool = false, safe: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            IlluminatedKey(title: title, lit: lit, litColor: color, width: Self.switchKeySize, height: Self.switchKeySize, dark: false)
                .implicitMute(flashing, color: color, corner: 4)
                .soloSafeMark(safe, color: Hardware.textPrimary)
                .frame(width: 32, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(live.name) \(name.lowercased())")
        .accessibilityValue(lit ? "On" : "Off")
        .accessibilityAddTraits(lit ? .isSelected : [])
    }
}

// MARK: - A lane's power key

/// A round power key: filled when on (the lane's and an automation row's).
struct BeatPowerDot: View {
    let on: Bool
    let fill: Color
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        Image(systemName: "power").font(.system(size: 11, weight: .bold))
            .foregroundStyle(on ? .white : palette.textSecondary)
            .frame(width: 24, height: 24)
            .background(Circle().fill(fill))
            .frame(width: 32, height: 40)
            .contentShape(Rectangle())
    }
}

/// The lane's power key: its own on / off in the sequencer (never the track's mute), and where
/// its track plays from (Model/PlaybackModes.swift): blue = its steps; amber = its steps over its
/// clips in the arrangement; grey = bypassed, the arrangement plays (tap: play the pattern over
/// it); dark = off. First in the lane's header.
struct BeatLaneLamp: View {
    let rowID: UUID
    let name: String
    let source: LaneSource
    @EnvironmentObject var session: Session
    @PaletteWatch() private var palette: ColorPalette

    private var lampFill: Color {
        switch source {
        case .pattern: return palette.accent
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
            BeatPowerDot(on: source != .off, fill: lampFill)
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
    /// Steps a beat (the pattern's grouping): each beat's first cell is a shade brighter.
    var group: Int = 4
    let height: CGFloat
    /// The lane's colour: lit keys take it, unlit keys a dim tint of it.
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

    /// A step's cell in a row `height` tall: the key's width less a 1 pt gap each side, 3 pt in
    /// from the row's top and bottom (every row of the face draws its cells here).
    static func cellRect(step i: Int, view: BeatViewport, height: CGFloat) -> CGRect {
        CGRect(x: view.x(ofStep: i) + 1, y: 3, width: max(2, view.keyWidth - 2), height: max(2, height - 6))
    }

    var body: some View {
        Canvas { ctx, size in
            for i in view.visibleSteps where steps.indices.contains(i) {
                var ctx = ctx
                if i >= patternSteps { ctx.opacity = 0.4 }
                let rect = BeatLaneKeys.cellRect(step: i, view: view, height: size.height)
                let key = i < patternSteps ? steps[i] : BeatStep()
                BeatLaneKeys.drawKey(ctx, rect: rect, step: key, beatStart: i % max(1, group) == 0, color: color)
                if case .repeats(_, let selected)? = mode, selected == i, key.on {
                    // A live count on the dragged note; narrower cells retain the segmented mark.
                    if rect.width >= 12 {
                        ctx.draw(Text("\(key.repeats)").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(paint.text),
                                 at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
                    }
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
                    if twoFingers && !takenBack { takeBack() }
                    if takenBack { takenBack = false; mode = nil; touched = []; return }
                    ended(g)
                }
        )
        .accessibilityChildren {
            StepAccessibleCells(view: view) { i in
                if steps.indices.contains(i) {
                    let on = isOn(i)
                    Button {
                        if !on { onAudition() }
                        onPaint([i], !on)
                        onEnd(on ? "Clear step" : "Add step")
                    } label: { Text("Step \(i + 1)") }
                    .accessibilityValue(on ? "On, \(steps[i].repeats) repeats" : (i < patternSteps ? "Off" : "Off, extends pattern"))
                    .accessibilityAction(named: Text("Increase note repeat")) {
                        guard on else { return }
                        let next = min(BeatGrid.maxRepeats, steps[i].repeats + 1)
                        guard next != steps[i].repeats else { return }
                        onRepeats(i, next)
                        onEnd("Note repeat")
                    }
                    .accessibilityAction(named: Text("Decrease note repeat")) {
                        guard on else { return }
                        let next = max(1, steps[i].repeats - 1)
                        guard next != steps[i].repeats else { return }
                        onRepeats(i, next)
                        onEnd("Note repeat")
                    }
                }
            }
        }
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

    /// One flat cell. Unlit: a dim tint of the lane's colour (a beat's first cell a shade
    /// brighter). Lit: the lane's colour (a little brighter the louder; faint for a step that only
    /// sometimes plays). Note repeats split the cell into that many slices.
    static func drawKey(_ ctx: GraphicsContext, rect: CGRect, step st: BeatStep, beatStart: Bool, color: Color) {
        let corner = min(4, rect.width / 4)
        let body = Path(roundedRect: rect, cornerRadius: corner)
        guard st.on else {
            ctx.fill(body, with: .color(color.opacity(beatStart ? 0.24 : 0.16)))
            return
        }
        let level = 0.7 + 0.3 * Double(st.velocity) / 127
        ctx.fill(body, with: .color(color.opacity(level * (0.35 + 0.65 * st.chance))))
        if st.repeats > 1 {
            // The repeats: that many slices down the cell, like a roll.
            let n = min(BeatGrid.maxRepeats, st.repeats)
            let layout = BeatGrid.repeatSlices(height: rect.height, count: n)
            var cut = ctx
            cut.blendMode = .destinationOut
            for d in 1..<n {
                let y = rect.minY + CGFloat(d) * layout.height + CGFloat(d - 1) * layout.gap
                cut.fill(Path(CGRect(x: rect.minX, y: y, width: rect.width, height: layout.gap)), with: .color(.black))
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

/// The playing keys lift briefly up out of their wells and settle back (BeatHop, 260 ms).
/// Driven by the existing transport clock and scheduled note onsets, not a timer or a
/// layout animation; Reduce Motion replaces the jump with an in-place flash.
struct BeatLaneHops: View {
    @ObservedObject var position: TransportPositionBox
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let steps: [BeatStep]
    let starts: BeatHop.Starts
    let view: BeatViewport
    let settings: BeatSequencer
    let ticks: [StepRender.Tick]?
    let meta: [Int: BeatStepMeta]
    let delayMs: Double
    let span: (start: Double, end: Double)
    let color: Color
    let paint: BeatPaint

    private func hopping(_ t: TransportTelemetry) -> [(step: Int, ago: Double)] {
        let s = settings, relative = t.positionBeats - span.start
        guard t.playing, relative >= 0, t.positionBeats < span.end else { return [] }
        // The track's Inspector Delay is added by MidiPlan after its swing law.
        let beat = relative - delayMs / 1000 * t.tempo / 60
        if let ticks {
            return BeatHop.scheduled(at: beat, length: max(span.end - span.start, s.patternLengthBeats),
                                     ticks: ticks, meta: meta, pattern: BeatGrid.renderSettings(s, keyShift: 0),
                                     tempo: t.tempo, starts: starts)
        }
        return BeatHop.scheduled(at: beat, steps: s.steps, stepBeats: s.playedStepBeats,
                                 swing: s.activeSwing, tempo: t.tempo, spanStart: span.start, starts: starts)
    }

    var body: some View {
        let hops = hopping(position.value)
        Canvas { ctx, size in
            for hop in hops where view.visibleSteps.contains(hop.step) && steps.indices.contains(hop.step) && steps[hop.step].on {
                let lift = BeatHop.lift(hop.ago)
                guard lift > 0.001 else { continue }
                let rect = BeatLaneKeys.cellRect(step: hop.step, view: view, height: size.height)
                let corner = min(4, rect.width / 4)
                if reduceMotion {
                    ctx.fill(Path(roundedRect: rect, cornerRadius: corner), with: .color(Color.white.opacity(0.45 * lift)))
                    continue
                }
                // Cover the original key before drawing its raised copy. The old shape must
                // not leave a ghost beneath the jumping one; only the unlit well remains.
                ctx.fill(Path(roundedRect: rect, cornerRadius: corner), with: .color(paint.well))
                BeatLaneKeys.drawKey(ctx, rect: rect, step: BeatStep(),
                                     beatStart: hop.step % max(1, settings.stepGroup ?? 4) == 0, color: color)
                let rise = min(rect.minY, CGFloat(BeatHop.maxLift * lift))
                let lifted = CGRect(x: rect.minX, y: rect.minY - rise, width: rect.width,
                                    height: max(2, rect.height - 2 * CGFloat(lift)))
                // A local layer isolates destinationOut repeat divisions from the well.
                ctx.drawLayer { layer in
                    BeatLaneKeys.drawKey(layer, rect: lifted, step: steps[hop.step], beatStart: false,
                                         color: color.lighter(0.10 * lift))
                }
                if steps[hop.step].repeats > 1 && lifted.width >= 12 {
                    ctx.draw(Text("\(steps[hop.step].repeats)")
                        .font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(paint.text),
                        at: CGPoint(x: lifted.midX, y: lifted.midY), anchor: .center)
                }
            }
        }
    }
}

// MARK: - The velocity lane's bars

/// A bar per lit step, as tall as its velocity, under the same cells as the lanes. Touch or drag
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
            let top = Self.pad, bottom = size.height - Self.pad
            for i in view.visibleSteps where steps.indices.contains(i) {
                let cell = BeatLaneKeys.cellRect(step: i, view: view, height: size.height)
                let column = CGRect(x: cell.minX, y: top, width: cell.width, height: bottom - top)
                let corner = min(3, column.width / 4)
                ctx.fill(Path(roundedRect: column, cornerRadius: corner), with: .color(color.opacity(i < patternSteps ? 0.1 : 0.04)))
                guard i < patternSteps, steps[i].on else { continue }
                let h = max(3, column.height * CGFloat(steps[i].velocity) / 127)
                let bar = CGRect(x: column.minX, y: bottom - h, width: column.width, height: h)
                ctx.fill(Path(roundedRect: bar, cornerRadius: corner), with: .color(color.opacity(0.9)))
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
                    if twoFingers && !takenBack { takeBack() }
                    if !takenBack && changed { onEnd() }
                    takenBack = false; changed = false; last = nil
                }
        )
        .accessibilityChildren {
            StepAccessibleCells(view: view) { i in
                if steps.indices.contains(i), i < patternSteps, steps[i].on {
                    Text("Step \(i + 1), Velocity")
                        .accessibilityValue("\(steps[i].velocity)")
                        .accessibilityAdjustableAction { direction in
                            let delta: Int
                            switch direction {
                            case .increment: delta = 1
                            case .decrement: delta = -1
                            @unknown default: return
                            }
                            let v = min(127, max(1, steps[i].velocity + delta))
                            guard v != steps[i].velocity else { return }
                            onSet([i: v])
                            onEnd()
                        }
                } else {
                    Text("Step \(i + 1), Off")
                }
            }
        }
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
