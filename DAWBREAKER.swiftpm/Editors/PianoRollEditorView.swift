// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Piano Roll Editor
//
// CPTP's approved face inside DAWBREAKER's Editors pane, control for control: the tool row,
// the clip tabs, the roll, the lanes, the right panel (SCALE, CHORD STAMPS, GENERATE,
// EXPRESSION) and the bottom bar, laid out in CPTP's 1448 × 1086 design space and scaled to
// the pane. The one difference is the top bar: CPTP's own transport, HOST SYNC and logo are
// replaced by an editor header, because the DAW's transport drives the roll (the roll is
// always in "host sync" here). Musical typing has a TYPING key: on, the Magic Keyboard plays
// the roll (A–' white keys, W E T Y U O P black keys, Z/X octave, C/V velocity) and the DAW's
// single-letter shortcuts stand aside; off, the DAW's keys work.

struct PianoRollEditorView: View {
    let trackName: String
    @ObservedObject var c: RollController

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / Face.width, geo.size.height / Face.height)
            ZStack {
                Face.background
                face
                    .frame(width: Face.width, height: Face.height)
                    .scaleEffect(scale, anchor: .center)
                    .frame(width: Face.width * scale, height: Face.height * scale)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
        }
    }

    private var face: some View {
        ZStack(alignment: .topLeading) {
            Face.background
            header
            toolRow
            clipRow
            RollGridView(c: c)
            laneBar
            LaneView(c: c)
            RightPanel(c: c)
            bottomBar
            Group {
                notice
                panels
                TypingKeys(c: c).frame(width: 0, height: 0)
            }
        }
        .frame(width: Face.width, height: Face.height)
        .clipped()
    }

    // MARK: Editor header (replaces CPTP's transport bar)

    private var header: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Face.divider).at(0, 84, Face.width, 2)
            Group {
                VStack(alignment: .leading, spacing: 0) {
                    Text("PIANO ROLL EDITOR").font(Face.font(13, .bold)).tracking(1.5).foregroundColor(Face.textDim)
                    Text(trackName).font(Face.font(34, .heavy)).tracking(1).foregroundColor(Face.text).lineLimit(1).minimumScaleFactor(0.5).padding(.top, -2)
                    Text("CAN'T PLAY THE PIANO · DANGER AUDIO").font(Face.font(10, .bold)).tracking(1.4).foregroundColor(Face.textDim).padding(.top, -4)
                }
                .at(20, 10, 400, 72)
            }
            // Record arm (R) and musical typing
            Group {
                RoundedRectangle(cornerRadius: 6).fill(Face.well).at(432, 15, 300, 53)
                Button { c.toggleRecord() } label: {
                    HStack(spacing: 10) {
                        Circle().fill(Face.red).frame(width: 18, height: 18)
                            .shadow(color: Face.red.opacity(c.isRecording || c.recordArmed ? 0.9 : 0), radius: 6)
                            .opacity(c.isRecording || c.recordArmed ? 1 : 0.6)
                        Text(c.isRecording ? "RECORDING" : (c.recordArmed ? "ARMED" : "RECORD")).font(Face.font(14, .semibold)).foregroundColor(Face.text)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(c.isRecording ? Face.redDark : Color.clear)
                }
                .buttonStyle(PressStyle())
                .at(432, 15, 150, 53)
                Rectangle().fill(Face.buttonEdge.opacity(0.5)).at(582, 24, 1, 35)
                Button { c.typingEnabled.toggle() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "keyboard").font(.system(size: 16, weight: .semibold))
                            .foregroundColor(c.typingEnabled ? Face.red : Face.textDim)
                        Text("TYPING").font(Face.font(14, .semibold)).foregroundColor(Face.text)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(c.typingEnabled ? Face.redDark : Color.clear)
                }
                .buttonStyle(PressStyle())
                .at(583, 15, 149, 53)
                Text(c.typingEnabled ? "A–' KEYS PLAY · Z/X OCTAVE \(c.typingOctave) · C/V VELOCITY \(c.typingVelocity)" : "DAW KEYS ACTIVE")
                    .font(Face.font(10, .semibold)).tracking(1).foregroundColor(Face.textDim)
                    .at(432, 69, 300, 14)
            }
            // Tempo / signature readout (the DAW's)
            Group {
                RoundedRectangle(cornerRadius: 6).fill(Face.well).overlay(RoundedRectangle(cornerRadius: 6).stroke(Face.buttonEdge.opacity(0.6), lineWidth: 1)).at(752, 15, 260, 53)
                HStack(spacing: 10) {
                    Circle().fill(c.hostSeen ? Face.red : Face.buttonEdge).frame(width: 12, height: 12)
                        .shadow(color: Face.red.opacity(c.hostSeen ? 0.9 : 0), radius: 4)
                    Text("DAW SYNC").font(Face.font(14, .semibold)).foregroundColor(Face.text)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .at(752, 15, 125, 53)
                Rectangle().fill(Face.buttonEdge.opacity(0.5)).at(877, 24, 1, 35)
                Text(String(format: "%.1f", c.hostTempo)).font(Face.font(16, .semibold)).foregroundColor(Face.text)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).at(877, 15, 70, 53)
                Rectangle().fill(Face.buttonEdge.opacity(0.5)).at(947, 24, 1, 35)
                Text("\(c.state.timeSigNum)/\(c.state.timeSigDen)").font(Face.font(16, .semibold)).foregroundColor(Face.text)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).at(947, 15, 65, 53)
            }
            // DRAG MIDI, EXPORT, undo / redo (note edits)
            Group {
                HStack(spacing: 10) {
                    Image(systemName: "circle.grid.3x3.fill").font(.system(size: 15)).foregroundColor(Face.red)
                    Text("DRAG MIDI").font(Face.font(16, .bold)).tracking(0.5).foregroundColor(Face.red)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 6).fill(Face.redDark))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Face.red, lineWidth: 2))
                .overlay(DragSource(title: "\(c.loopBars) BARS · .MID", file: { c.dragFile() },
                                    tapped: { c.notice = "Hold DRAG MIDI and drop it on Files or another app." }))
                .at(1030, 15, 163, 53)
                Text("\(c.loopBars) BARS · .MID").font(Face.font(11, .semibold)).tracking(1).foregroundColor(Face.textDim)
                    .at(1030, 69, 163, 14)
                FaceButton(title: "EXPORT", size: 14, weight: .bold) { _ = c.exportMIDI() }.at(1212, 15, 93, 53)
                FaceButton(title: "", icon: "arrow.uturn.backward", size: 18, enabled: c.canUndo) { c.undo() }.at(1326, 15, 49, 53)
                FaceButton(title: "", icon: "arrow.uturn.forward", size: 18, enabled: c.canRedo) { c.redo() }.at(1384, 15, 49, 53)
            }
        }
    }

    // MARK: Tool row (CPTP, unchanged)

    private var toolRow: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Face.surface).at(0, 86, Face.width, 64)
            Rectangle().fill(Face.divider).at(0, 150, Face.width, 2)
            let widths: [CGFloat] = [94, 86, 93, 91, 92, 91, 93]
            let xs: [CGFloat] = [18, 112, 198, 291, 382, 474, 565]
            ForEach(Array(Tool.allCases.enumerated()), id: \.element.id) { i, tool in
                FaceButton(title: tool.title, icon: tool.symbol, active: c.state.tool == tool, size: 15, iconSize: 14) {
                    c.set { $0.tool = tool }
                }
                .at(xs[i], 97, widths[i], 43)
            }
            Rectangle().fill(Face.buttonEdge.opacity(0.5)).at(679, 102, 1, 33)
            HStack(spacing: 8) {
                Text("Snap").font(Face.font(14)).foregroundColor(Face.text)
                DropMenu(value: c.state.snap.title, size: 14) {
                    ForEach(SnapValue.allCases) { s in Button(s.title) { c.set { $0.snap = s } } }
                }
            }
            .at(700, 97, 135, 43)
            HStack(spacing: 8) {
                Text("Length").font(Face.font(14)).foregroundColor(Face.text)
                DropMenu(value: c.state.noteLength.title, size: 14) {
                    ForEach(SnapValue.lengths) { s in Button(s.title) { c.set { $0.noteLength = s } } }
                }
            }
            .at(843, 97, 142, 43)
            FaceButton(title: "", icon: "minus", size: 16) { c.zoom(1) }.keyboardShortcut("-", modifiers: .command).at(1007, 97, 45, 43)
            FaceButton(title: "", icon: "plus", size: 16) { c.zoom(-1) }.keyboardShortcut("=", modifiers: .command).at(1062, 97, 46, 43)
        }
    }

    // MARK: Clip tabs, ghosts, colour

    private var clipRow: some View {
        ZStack(alignment: .topLeading) {
            let xs: [CGFloat] = [16, 131, 249], ws: [CGFloat] = [115, 118, 117]
            ForEach(0..<3, id: \.self) { i in
                FaceButton(title: c.state.clips[i].name, active: c.state.activeClip == i, size: 15) { c.setActiveClip(i) }
                    .at(xs[i], 160, ws[i], 35)
            }
            FaceToggle(isOn: Binding(get: { c.state.ghosts }, set: { v in c.set { $0.ghosts = v } })).at(777, 164, 44, 26)
            Text("Ghosts").font(Face.font(15)).foregroundColor(Face.text).at(830, 160, 80, 35)
            Text("Color:").font(Face.font(15)).foregroundColor(Face.text).at(918, 160, 50, 35)
            DropMenu(value: c.state.colorMode.title, size: 14) {
                ForEach(ColorMode.allCases) { m in Button(m.title) { c.set { $0.colorMode = m } } }
            }
            .at(969, 160, 148, 35)
        }
    }

    // MARK: Lane tabs and lane tools

    private var laneBar: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Face.divider).at(0, 798, 1130, 2)
            let xs: [CGFloat] = [20, 133, 248, 342, 437], ws: [CGFloat] = [113, 115, 94, 95, 95]
            ForEach(Array(LaneKind.allCases.enumerated()), id: \.element.id) { i, k in
                FaceButton(title: k.title, active: c.state.laneKind == k, size: 15) { c.set { $0.laneKind = k } }
                    .at(xs[i], 806, ws[i], 40)
            }
            FaceButton(title: "Draw", icon: "pencil", style: c.state.laneTool == .draw ? .filled : .plain, size: 14, iconSize: 13) { c.set { $0.laneTool = .draw } }
                .at(900, 806, 87, 40)
            FaceButton(title: "Ramp", icon: "line.diagonal", style: c.state.laneTool == .ramp ? .filled : .plain, size: 14, iconSize: 13) { c.set { $0.laneTool = .ramp } }
                .at(987, 806, 91, 40)
            Menu {
                Button("Clear this lane") { c.clearLane(c.state.laneKind) }
                Menu("Mod lane controller") {
                    ForEach([1, 2, 7, 10, 11, 71, 74, 91, 93], id: \.self) { cc in Button("CC \(cc)") { c.setLaneController(cc) } }
                }
                Button("Select all notes") { c.selectAll() }
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold)).foregroundColor(Face.text)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Face.button))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Face.buttonEdge, lineWidth: 1))
            }
            .menuStyle(.borderlessButton)
            .at(1078, 806, 40, 40)
        }
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        ZStack(alignment: .topLeading) {
            Group {
                Rectangle().fill(Face.bottom).at(0, 1010, Face.width, 76)
                Rectangle().fill(Face.divider).at(0, 1010, Face.width, 2)
                Text("Transpose").font(Face.font(15)).foregroundColor(Face.text).at(28, 1028, 80, 40)
                MinusPlus(minus: { c.transpose(-1, scaleSteps: true) }, plus: { c.transpose(1, scaleSteps: true) }).at(105, 1028, 80, 40)
                Text("Octave").font(Face.font(15)).foregroundColor(Face.text).at(212, 1028, 60, 40)
                MinusPlus(minus: { c.transpose(-12, scaleSteps: false) }, plus: { c.transpose(12, scaleSteps: false) }).at(268, 1028, 82, 40)
                Text("Stretch").font(Face.font(15)).foregroundColor(Face.text).at(367, 1028, 60, 40)
                DropMenu(value: "100 %", size: 14) {
                    ForEach([50, 67, 75, 150, 133, 200], id: \.self) { p in Button("\(p) %") { c.stretch(percent: p) } }
                }
                .at(423, 1028, 97, 40)
            }
            Group {
                FaceToggle(isOn: Binding(get: { c.state.timeHandles }, set: { v in c.set { $0.timeHandles = v } })).at(540, 1035, 44, 26)
                Text("Time Handles").font(Face.font(15)).foregroundColor(Face.text).at(598, 1028, 120, 40)
                Rectangle().fill(Face.buttonEdge.opacity(0.4)).at(730, 1032, 1, 32)
                Text(status).font(Face.font(13, .semibold)).tracking(2).foregroundColor(Face.textDim).at(760, 1028, 280, 40)
                FaceButton(title: "Clips", icon: "folder", size: 15, iconSize: 14) { c.panel = .clips }.at(1066, 1028, 104, 40)
                FaceButton(title: "Presets", icon: "list.bullet", size: 15, iconSize: 14) { c.panel = .presets }.at(1182, 1028, 116, 40)
                FaceButton(title: "Settings", icon: "gearshape", size: 15, iconSize: 14) { c.panel = .settings }.at(1310, 1028, 122, 40)
            }
        }
    }

    private var status: String {
        let key = "\(MusicScale.noteNames[c.state.scaleRoot]) \(c.state.scaleName)".uppercased()
        if c.countIn > 0 { return "COUNT-IN \(c.countIn)" }
        if c.state.chordMode { return "CHORD MODE  ·  \(key)" }
        if c.isRecording { return "RECORDING  ·  \(key)" }
        return "\(key)  ·  \(c.loopBars) BARS"
    }

    // MARK: Notice and panels

    private var notice: some View {
        Group {
            if let text = c.notice {
                Text(text).font(Face.font(14)).foregroundColor(Face.text)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Face.well))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Face.red.opacity(0.7), lineWidth: 1))
                    .position(x: 600, y: 770)
                    .transition(.opacity)
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { if c.notice == text { c.notice = nil } }
                    }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: c.notice)
    }

    @ViewBuilder private var panels: some View {
        switch c.panel {
        case .clips: ClipsPanel(c: c)
        case .presets: PresetsPanel(c: c)
        case .settings: SettingsPanel(c: c)
        case nil: EmptyView()
        }
    }
}

// MARK: - The Editors pane
//
// E opens it for the selected track. The section is named for the track: Piano Roll Editor
// on MIDI tracks; the Audio Editor on audio tracks arrives with recording (Milestone 4).

struct EditorPaneView: View {
    @EnvironmentObject var session: Session

    var body: some View {
        let _ = session.structureVersion
        if let id = session.selectedChannelID, let track = session.project.track(id) {
            switch track.kind {
            case .midi:
                if let bb = session.breakBoss(on: id) {
                    VStack(spacing: 0) {
                        editorSwitch(id)
                        if session.stepSequencerTracks.contains(id) {
                            SequencerView(controller: bb.controller, loop: bb.controller.screenPattern)
                                .id(id)
                        } else if let c = session.rollController(for: id) {
                            PianoRollEditorView(trackName: track.name, c: c)
                        }
                    }
                } else if let c = session.rollController(for: id) {
                    PianoRollEditorView(trackName: track.name, c: c)
                } else {
                    placeholder("PIANO ROLL EDITOR", "Opening…")
                }
            case .audio:
                placeholder("AUDIO EDITOR", "The audio editor (waveform cuts, fades, stretch, pitch) arrives with recording in Milestone 4. Press E to go back.")
            case .bus, .master:
                placeholder("EDITOR", "Buses and the master have no editor. Select a track and press E.")
            }
        } else {
            placeholder("EDITOR", "Select a track and press E.")
        }
    }

    /// Drum tracks get both editors, like Logic's Piano Roll / Step Sequencer tabs.
    private func editorSwitch(_ id: UUID) -> some View {
        let step = session.stepSequencerTracks.contains(id)
        return HStack(spacing: 3) {
            SquareSwitch(title: "PIANO ROLL", isOn: !step, onColor: Hardware.capAmber, width: 96) { session.stepSequencerTracks.remove(id) }
            SquareSwitch(title: "STEP SEQUENCER", isOn: step, onColor: Hardware.capGreen, width: 124) { session.stepSequencerTracks.insert(id) }
            Spacer()
            Button { if let inst = session.project.track(id)?.instrument { session.openPluginWindow(inst.instanceID) } } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.forward.square").font(.system(size: 11, weight: .semibold))
                    Text("OPEN BREAKBOSS").font(.system(size: 10, weight: .bold, design: .monospaced)).kerning(1)
                }
                .foregroundStyle(Hardware.cream).padding(.horizontal, 10).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.panelLight))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(Hardware.surround)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1) }
    }

    private func placeholder(_ title: String, _ text: String) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Text(title).font(.system(size: 24, weight: .black, design: .monospaced)).kerning(3).foregroundStyle(Hardware.cream)
            Text(text).font(.system(size: 12)).foregroundStyle(Hardware.dim).multilineTextAlignment(.center).frame(maxWidth: 480)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Hardware.surround)
    }
}
