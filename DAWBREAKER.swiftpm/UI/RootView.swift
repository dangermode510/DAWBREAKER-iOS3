// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The workstation shell
//
// Top bar: brand, transport (stop / play / record), position, BPM, key, SAVE, EXPORT, ⚙.
// Bottom rail: ARRANGE, MIXER, PIANO ROLL, STEP, CLIPS, LIBRARY. RACK is never a page.
// Milestone 1 builds MIXER for real; the other five show what they will hold and their
// milestone, with no imitation controls.

enum WorkspacePage: String, CaseIterable {
    case arrange = "ARRANGE", mixer = "MIXER", pianoRoll = "PIANO ROLL", step = "STEP", clips = "CLIPS", library = "LIBRARY"
}

struct RootView: View {
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var page: WorkspacePage = .mixer
    @State private var showSettings = false
    @State private var showInspector = false
    @State private var showOpen = false

    var body: some View {
        VStack(spacing: 0) {
            TransportBar(showSettings: $showSettings)
            Rectangle().fill(Hardware.seam).frame(height: 2)
            HStack(spacing: 0) {
                if session.browserVisible {
                    BrowserPanel(registry: session.plugins)
                        .transition(.move(edge: .leading))
                }
                Group {
                    if session.editorOpen {
                        EditorPaneView()
                    } else {
                        switch page {
                        case .mixer: MixerView()
                        case .arrange: PageShell(page: .arrange)
                        case .pianoRoll: EditorPaneView()
                        case .step: PageShell(page: .step)
                        case .clips: PageShell(page: .clips)
                        case .library: PageShell(page: .library)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rectangle().fill(Hardware.seam).frame(height: 2)
            NavigationRail(page: $page)
        }
        .background(Hardware.surround.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .overlay(alignment: .bottom) {
            if let m = session.transientMessage {
                Text(m).font(Hardware.label(10)).kerning(1).foregroundStyle(Color.black.opacity(0.9))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.capAmber))
                    .padding(.bottom, 64)
                    .transition(.opacity)
            }
        }
        .background(ShortcutLayer(page: $page, showSettings: $showSettings, showInspector: $showInspector, showOpen: $showOpen))
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showInspector) {
            if let id = session.selectedChannelID {
                TrackInspectorView(channelID: id).environmentObject(session)
            }
        }
        .sheet(item: Binding(get: { session.openPluginWindows.last.map { PluginWindowID(id: $0) } },
                             set: { if $0 == nil, let last = session.openPluginWindows.last { session.closePluginWindow(last) } })) { item in
            PluginWindowView(instanceID: item.id).environmentObject(session)
        }
        .confirmationDialog("Open project", isPresented: $showOpen) {
            ForEach(session.store.listProjects(), id: \.self) { url in
                Button(url.deletingPathExtension().lastPathComponent) { session.open(url) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Recover unsaved work?", isPresented: Binding(get: { session.recoveryOffer != nil }, set: { if !$0 { session.declineRecovery() } })) {
            Button("Recover") { session.acceptRecovery() }
            Button("Start fresh", role: .cancel) { session.declineRecovery() }
        } message: {
            Text("An autosave from a previous session was found (\(session.recoveryOffer?.name ?? "")).")
        }
        .onAppear { clock.start() }
    }
}

private struct PluginWindowID: Identifiable {
    let id: UUID
}

// MARK: - Transport bar

private struct TransportBar: View {
    @Binding var showSettings: Bool
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var showTempo = false
    @State private var tempoEntry = ""

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                Text("DAWBREAKER").font(.system(size: 18, weight: .black, design: .monospaced)).kerning(3).foregroundStyle(Hardware.cream)
                Text("BY DANGER AUDIO").font(Hardware.label(9)).kerning(2).foregroundStyle(Hardware.dim)
            }
            .padding(.leading, 14)

            Spacer()

            TransportButtons()

            PositionReadout()

            SquareSwitch(title: "CLICK", isOn: session.metronomeOn, onColor: Hardware.capAmber, width: 54, height: 30) { session.toggleMetronome() }
                .accessibilityLabel("Metronome (K)")
            SquareSwitch(title: "EDITOR", isOn: session.editorOpen, onColor: Hardware.capGreen, width: 64, height: 30) { session.editorOpen.toggle() }
                .accessibilityLabel("Editor (E)")

            Button { tempoEntry = String(format: "%.0f", session.project.tempo); showTempo = true } label: {
                readoutBox(String(format: "%.0f BPM", session.project.tempo), width: 120)
            }
            .buttonStyle(.plain)
            .alert("Tempo", isPresented: $showTempo) {
                TextField("BPM", text: $tempoEntry).keyboardType(.decimalPad)
                Button("Set") { if let t = Double(tempoEntry) { session.setTempo(t) } }
                Button("Cancel", role: .cancel) {}
            }

            Menu {
                ForEach(0..<12, id: \.self) { root in
                    Menu(MusicalKey.noteNames[root]) {
                        Button("\(MusicalKey.noteNames[root]) MAJ") { session.setKey(root: root, minor: false) }
                        Button("\(MusicalKey.noteNames[root]) MIN") { session.setKey(root: root, minor: true) }
                    }
                }
            } label: {
                readoutBox(session.project.key.label, width: 100)
            }

            Spacer()

            Group {
                HardwareKey(title: "BROWSER", icon: "sidebar.left", highlighted: session.browserVisible, height: 30) { session.browserVisible.toggle() }
                    .accessibilityHint("Instruments, MIDI FX and audio FX on this iPad (Y)")
                UndoRedoKeys(history: session.history)
                HardwareKey(title: "SAVE", icon: "square.and.arrow.down", height: 30) { session.save() }
                HardwareKey(title: "EXPORT", icon: "square.and.arrow.up", height: 30) {}
                    .disabled(true).opacity(0.4)
                    .accessibilityHint("Export arrives with rendering in Milestone 4")
                Button { showSettings = true } label: {
                    Image(systemName: "gearshape.fill").font(.system(size: 16)).foregroundStyle(Hardware.cream)
                        .frame(width: 34, height: 30)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.panelLight))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 14)
            }
        }
        .frame(height: 54)
        .background(Hardware.rail)
        .overlay(alignment: .bottomLeading) {
            if let e = session.lastSaveError {
                Text(e).font(.system(size: 9)).foregroundStyle(Hardware.capRed).padding(.leading, 14).offset(y: 10)
            }
        }
    }

    private func readoutBox(_ text: String, width: CGFloat) -> some View {
        HStack {
            Text(text).font(Hardware.readout(13)).foregroundStyle(Hardware.cream).kerning(1)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.dim)
        }
        .frame(width: width, height: 30)
        .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.glass).overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Hardware.bevel)))
    }
}

private struct UndoRedoKeys: View {
    @ObservedObject var history: UndoHistory
    @EnvironmentObject var session: Session
    var body: some View {
        HStack(spacing: 14) {
            HardwareKey(title: "UNDO", icon: "arrow.uturn.backward", height: 30) { session.undo() }
                .disabled(!history.canUndo).opacity(history.canUndo ? 1 : 0.4)
                .accessibilityHint(history.undoLabel)
            HardwareKey(title: "REDO", icon: "arrow.uturn.forward", height: 30) { session.redo() }
                .disabled(!history.canRedo).opacity(history.canRedo ? 1 : 0.4)
                .accessibilityHint(history.redoLabel)
        }
    }
}

private struct TransportButtons: View {
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    var body: some View {
        HStack(spacing: 2) {
            transportKey("stop.fill", color: Hardware.ivory, lit: !clock.transport.playing) { session.stop(); session.returnToStart() }
            transportKey("play.fill", color: Hardware.ledGreen, lit: clock.transport.playing) { session.togglePlay(isPlaying: clock.transport.playing) }
            transportKey("record.circle", color: Hardware.ledRed, lit: false) { session.toggleRecord() }   // R: the selected MIDI track's roll
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.rail).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Hardware.bevel)))
    }

    private func transportKey(_ icon: String, color: Color, lit: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .bold))
                .foregroundStyle(lit ? color : color.opacity(0.55))
                .frame(width: 58, height: 34)
                .background(RoundedRectangle(cornerRadius: 3).fill(lit ? Hardware.panelLight : Hardware.panel))
        }
        .buttonStyle(.plain)
    }
}

private struct PositionReadout: View {
    @EnvironmentObject var clock: DisplayClock
    var body: some View {
        Text(clock.transport.barsBeatsTicks)
            .font(.system(size: 16, weight: .semibold, design: .monospaced))
            .foregroundStyle(Hardware.amber)
            .frame(width: 130, height: 30)
            .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.glass).overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Hardware.bevel)))
            .accessibilityLabel("Position \(clock.transport.barsBeatsTicks)")
    }
}

// MARK: - Bottom rail

private struct NavigationRail: View {
    @Binding var page: WorkspacePage
    var body: some View {
        HStack(spacing: 0) {
            ForEach(WorkspacePage.allCases, id: \.self) { p in
                Button { page = p } label: {
                    Text(p.rawValue)
                        .font(.system(size: 14, weight: .bold, design: .monospaced)).kerning(2)
                        .foregroundStyle(page == p ? Hardware.amber : Hardware.cream)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(page == p ? Hardware.panelLight : Hardware.rail)
                        .overlay(alignment: .top) {
                            Rectangle().fill(page == p ? Hardware.amber : .clear).frame(height: 3)
                        }
                }
                .buttonStyle(.plain)
                if p != WorkspacePage.allCases.last { Rectangle().fill(Hardware.seam).frame(width: 1) }
            }
        }
        .background(Hardware.rail)
    }
}

// MARK: - Pages not yet built

private struct PageShell: View {
    let page: WorkspacePage

    private var planned: (milestone: String, items: [String]) {
        switch page {
        case .arrange:
            return ("Milestone 4", ["Audio, MIDI and automation tracks on one timeline", "Regions: trim, split, duplicate, move, fades, clip gain", "Loop region, markers, tempo and meter changes", "Recording, punch, takes and comping", "Import, stereo bounce, stem and MIDI export"])
        case .pianoRoll:
            return ("Milestone 3", ["Draw, paint, select, move, resize, slice, join, transpose, mute", "Scale lock and fit-to-scale, chord tools and voicings", "Velocity, probability, pan and controller lanes", "Quantize and humanize", "Drag and export MIDI"])
        case .step:
            return ("Milestone 3", ["Channel rack and step sequencer, four-step shading", "Velocity lane, per-step probability and repeat", "Per-channel pan and volume, patterns and bars", "Sound browser with search, preview and drag/drop"])
        case .clips:
            return ("Milestone 4", ["Performance audio and MIDI clips", "Quantized launching and scene recall", "Same transport and project state as ARRANGE"])
        case .library:
            return ("Milestone 3", ["Stock instruments, effects, presets, loops, samples", "Search and favorites", "AUv3 instrument, effect and MIDI effect hosting"])
        case .mixer:
            return ("", [])
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Text(page.rawValue).font(.system(size: 28, weight: .black, design: .monospaced)).kerning(4).foregroundStyle(Hardware.cream)
            EngravedLabel(text: "NOT BUILT YET — \(planned.milestone.uppercased())", size: 10, color: Hardware.amber)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(planned.items, id: \.self) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Rectangle().fill(Hardware.dim).frame(width: 4, height: 4).padding(.top, 5)
                        Text(item).font(.system(size: 12)).foregroundStyle(Hardware.dim)
                    }
                }
            }
            .padding(16)
            .background(PanelBackground())
            .frame(maxWidth: 520)
            Text("This page is a placeholder on purpose: no imitation controls, no fake meters. The audio engine and every track's rack keep running while you are here.")
                .font(.system(size: 11)).foregroundStyle(Hardware.dim).multilineTextAlignment(.center).frame(maxWidth: 520)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Hardware.surround)
    }
}

// MARK: - Settings (audio status)

private struct SettingsView: View {
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @Environment(\.dismiss) private var dismiss
    @State private var bufferChoice = AudioEngine.defaultBufferFrames

    var body: some View {
        let h = clock.health
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("AUDIO").font(.system(size: 16, weight: .bold, design: .monospaced)).kerning(2).foregroundStyle(Hardware.cream)
                Spacer()
                Button("Done") { dismiss() }.font(Hardware.label(11)).foregroundStyle(Hardware.amber)
            }
            Group {
                statusRow("STATUS", h.statusText)
                statusRow("SAMPLE RATE", String(format: "%.0f Hz", h.sampleRate))
                statusRow("BUFFER (ACTUAL)", "\(h.bufferFrames) frames · \(String(format: "%.2f", h.bufferMilliseconds)) ms")
                statusRow("BUFFER (REQUESTED)", "\(h.requestedBufferFrames) frames")
                statusRow("RENDER OVERRUNS", "\(h.renderOverruns)")
                statusRow("DISPLAY DROPS", "\(clock.renderDrops)\(clock.reducedRate ? " · running at 30 Hz" : "")")
                statusRow("GRAPH GENERATION", "\(h.snapshotGeneration)")
            }
            Text("The buffer size is the audio I/O block, not the whole microphone-to-headphone delay. Round-trip latency is measured on the device in a later milestone and shown here when it is.")
                .font(.system(size: 10)).foregroundStyle(Hardware.dim)
            VStack(alignment: .leading, spacing: 6) {
                EngravedLabel(text: "REQUESTED BUFFER", size: 9)
                HStack(spacing: 4) {
                    ForEach(AudioEngine.bufferFrameChoices, id: \.self) { n in
                        SquareSwitch(title: "\(n)", isOn: bufferChoice == n, onColor: Hardware.capAmber, width: 54) {
                            bufferChoice = n
                            session.engine.preferredBufferFrames = n
                        }
                    }
                }
            }
            Group {
            Divider().background(Hardware.seam)
            EngravedLabel(text: "PROJECT", size: 9)
            HStack {
                HardwareKey(title: "NEW PROJECT", icon: "doc") { session.newProject(); dismiss() }
                Menu {
                    let urls = session.store.listProjects()
                    if urls.isEmpty { Text("No saved projects") }
                    ForEach(urls, id: \.self) { url in
                        Button(url.deletingPathExtension().lastPathComponent) { session.open(url); dismiss() }
                    }
                } label: {
                    HardwareKeyLabel(title: "OPEN…", icon: "folder")
                }
            }
            Text("Projects are saved in Files › On My iPad › DAWBREAKER.").font(.system(size: 10)).foregroundStyle(Hardware.dim)
            }
            Group {
            Divider().background(Hardware.seam)
            MIDIStatusRows(midi: session.engine.midiInput, registry: session.plugins)
            Divider().background(Hardware.seam)
            EngravedLabel(text: "KEYBOARD SHORTCUTS", size: 9)
            ScrollView { ShortcutListView() }
            }
        }
        .padding(20)
        .frame(width: 520)
        .background(Hardware.surround)
        .preferredColorScheme(.dark)
        .onAppear { bufferChoice = session.engine.preferredBufferFrames }
    }

    private struct MIDIStatusRows: View {
        @ObservedObject var midi: MIDIInput
        @ObservedObject var registry: PluginRegistry
        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    EngravedLabel(text: "MIDI INPUT", size: 9, color: Hardware.dim).frame(width: 150, alignment: .leading)
                    Text(midi.statusText).font(Hardware.readout(12)).foregroundStyle(Hardware.cream)
                    Spacer()
                }
                HStack {
                    EngravedLabel(text: "AUv3 ON THIS iPAD", size: 9, color: Hardware.dim).frame(width: 150, alignment: .leading)
                    Text("\(registry.totalCount) extensions · \(registry.instruments.count + registry.midiEffects.count + registry.audioEffects.count) company groups")
                        .font(Hardware.readout(12)).foregroundStyle(Hardware.cream)
                    Spacer()
                }
                Text("MIDI keyboards play the armed track's instrument, or the selected track's when none is armed.")
                    .font(.system(size: 10)).foregroundStyle(Hardware.dim)
            }
        }
    }

    private func statusRow(_ label: String, _ value: String) -> some View {
        HStack {
            EngravedLabel(text: label, size: 9, color: Hardware.dim).frame(width: 150, alignment: .leading)
            Text(value).font(Hardware.readout(12)).foregroundStyle(Hardware.cream)
            Spacer()
        }
    }
}
