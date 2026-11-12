import SwiftUI

/// The Inspector (I): Logic's left-panel track inspector, General and More sections. Every row
/// edits the project; the playback rows (Delay, Transpose, Velocity, limits, No Transpose,
/// No Reset) shape how a MIDI track's notes play (Model/TrackPlayback.swift).
struct TrackInspectorPanel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var generalOpen = true
    @State private var moreOpen = false
    @State private var inputAnalysisOpen = true
    @State private var nameDraft = ""
    @State private var editingName = false

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        VStack(spacing: 0) {
            header
            if !ShellTheme.isAlternate { Rectangle().fill(Hardware.hairline).frame(height: 1) }
            if let id = session.selectedChannelID, let track = session.project.track(id) {
                ScrollView {
                    VStack(spacing: 0) {
                        section("General", open: $generalOpen) { general(track) }
                        section("More", open: $moreOpen) { more(track) }
                        if track.kind == .audio {
                            section("Input Pitch and Tempo", open: $inputAnalysisOpen) {
                                InputAnalysisReadout(analyzer: session.liveAnalyzer)
                            }
                        }
                        section("Channel strip (fader)", open: $session.inspectorFaderOpen) {
                            TrackInspectorView(channelID: id)
                        }
                    }
                    .padding(.horizontal, ShellTheme.isAlternate ? LibraryLook.inset : 10).padding(.top, 6)
                    .padding(.bottom, ShellTheme.isAlternate ? 12 : 0)
                    .stillWhileKnobsTurn()
                }
            } else {
                Text("Select a track.").font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background { ShellTheme.isAlternate ? Hardware.panel : Hardware.rail }
        .overlay(alignment: .trailing) { if ShellTheme.isAlternate { Rectangle().fill(Hardware.hairline).frame(width: 1) } }
    }

    private var header: some View {
        // Several tracks selected: the Inspector edits only the focused one (the first picked).
        let focused = session.selectedChannelID.flatMap { session.project.track($0)?.name } ?? "—"
        let many = session.selectedTrackIDs.count
        let name = many > 1 ? "\(focused) · focused of \(many) selected" : focused
        return HStack(spacing: 10) {
            Button { session.inspectorOpen = false } label: {
                Image(systemName: "arrow.up.left").font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text("Track").font(.system(size: ShellTheme.isAlternate ? 22 : 16, weight: ShellTheme.isAlternate ? .bold : .semibold)).foregroundStyle(Hardware.textPrimary)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                }
                Text(name).font(.system(size: 12)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            }
            Spacer()
            Image(systemName: "pin").font(.system(size: 14)).foregroundStyle(Hardware.textSecondary)
        }
        .padding(.horizontal, ShellTheme.isAlternate ? 14 : 12).frame(height: ShellTheme.isAlternate ? 58 : 56)
    }

    // MARK: General

    @ViewBuilder
    private func general(_ track: Track) -> some View {
        row("Name") {
            if editingName {
                TextField("Name", text: $nameDraft, onCommit: { session.rename(track.id, nameDraft); editingName = false })
                    .textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    .font(.system(size: 15)).foregroundStyle(Hardware.textPrimary).frame(minWidth: 60, maxWidth: 150)
            } else {
                Button { nameDraft = track.name; editingName = true } label: {
                    Text(track.name).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary)
                }.buttonStyle(.plain)
            }
        }
        row("Color") {
            Menu {
                ForEach(TrackColor.allCases, id: \.self) { c in
                    Button(c.rawValue.capitalized) { session.setColor(track.id, c) }
                }
            } label: {
                RoundedRectangle(cornerRadius: 6).fill(track.color.color).frame(width: 110, height: 30)
            }
        }
        row("Icon") {
            Image(systemName: track.kind == .midi ? "pianokeys" : "waveform")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.black.opacity(0.85))
                .frame(width: 30, height: 26)
                .background(RoundedRectangle(cornerRadius: 5).fill(track.kind == .midi ? Hardware.capGreen : track.color.color))
        }
        row("Default Region Type") { value(track.kind == .midi ? "MIDI" : "Audio") }
        if track.kind == .audio {
            // The Input panel: device, Autoselect, Input 1-2 / 1 / 2, Input Monitoring.
            row("Input") {
                InspectorInputKey(trackID: track.id) { text in AnyView(pickerKey(text, lit: false)) }
            }
        }
        if track.kind != .audio {
            // An audio track has no MIDI rows (like Logic's): its Input row is above.
            row("MIDI Input") { midiInputDevice(track) }
            row("Internal MIDI In") { internalMidiIn(track) }
            row("MIDI In Channel") { midiInputChannel(track) }
            row("MIDI Out Channel") { midiOutChannel(track) }
            row("Record MIDI") { midiRecordPoint(track) }
        }
        row("Delay") {
            playbackRow(track) { pb in
                InspectorValueKey(value: Int(pb.delayMs.rounded()), range: -500...500, defaultValue: 0,
                                  text: { $0 == 0 ? "0 ms" : String(format: "%+d ms", $0) },
                                  set: { v, live in session.setTrackPlayback(track.id, "Delay", live: live) { $0.delayMs = Double(v) } },
                                  pointsPerStep: 2, minWidth: 80)
            }
        }
    }

    /// Internal MIDI In (Model/InternalMIDI.swift): Off (the keyboards) or another MIDI track,
    /// whose MIDI after its MIDI FX this track plays. Tracks that would make a loop aren't offered.
    @ViewBuilder
    private func internalMidiIn(_ track: Track) -> some View {
        if track.kind == .midi {
            let choices = InternalMIDI.choices(for: track.id, in: session.project.tracks)
            let current = track.internalMidiIn.flatMap { id in choices.first { $0.id == id } }
            Menu {
                Button { session.setInternalMidiIn(track.id, source: nil) } label: {
                    if current == nil { Label("Off", systemImage: "checkmark") } else { Text("Off") }
                }
                if !choices.isEmpty { Divider() }
                ForEach(choices) { c in
                    Button { session.setInternalMidiIn(track.id, source: c.id) } label: {
                        if current?.id == c.id { Label(c.name, systemImage: "checkmark") } else { Text(c.name) }
                    }
                }
            } label: {
                pickerKey(current?.name ?? "Off", lit: current != nil)
            }
        } else {
            value("—")
        }
    }

    /// MIDI Input (Model/MIDIInputRouting.swift): All (every keyboard, merged) or one device;
    /// the list follows devices as they are plugged in and out.
    @ViewBuilder
    private func midiInputDevice(_ track: Track) -> some View {
        if track.kind == .midi {
            MIDIInputDeviceMenu(midi: session.engine.midiInput, track: track) { text, lit in AnyView(pickerKey(text, lit: lit)) }
        } else {
            value("—")
        }
    }

    /// MIDI In Channel: All or 1–16 (the iPad's own keys always play).
    @ViewBuilder
    private func midiInputChannel(_ track: Track) -> some View {
        if track.kind == .midi {
            Menu {
                Button { session.setMidiInputChannel(track.id, channel: nil) } label: {
                    if track.midiInputChannel == nil { Label("All", systemImage: "checkmark") } else { Text("All") }
                }
                Divider()
                ForEach(1...16, id: \.self) { ch in
                    Button { session.setMidiInputChannel(track.id, channel: ch) } label: {
                        if track.midiInputChannel == ch { Label("\(ch)", systemImage: "checkmark") } else { Text("\(ch)") }
                    }
                }
            } label: {
                pickerKey(MIDIInputRouting.channelLabel(track.midiInputChannel), lit: track.midiInputChannel != nil)
            }
        } else {
            value("—")
        }
    }

    /// MIDI Out Channel: All (each message keeps its channel) or 1–16.
    @ViewBuilder
    private func midiOutChannel(_ track: Track) -> some View {
        if track.kind == .midi {
            Menu {
                Button { session.setMidiOutChannel(track.id, channel: nil) } label: {
                    if track.midiOutChannel == nil { Label("All", systemImage: "checkmark") } else { Text("All") }
                }
                Divider()
                ForEach(1...16, id: \.self) { ch in
                    Button { session.setMidiOutChannel(track.id, channel: ch) } label: {
                        if track.midiOutChannel == ch { Label("\(ch)", systemImage: "checkmark") } else { Text("\(ch)") }
                    }
                }
            } label: {
                pickerKey(InternalMIDI.channelLabel(track.midiOutChannel), lit: track.midiOutChannel != nil)
            }
        } else {
            value("—")
        }
    }

    /// Record MIDI (Logic's Record MIDI to Track Here, Model/Session+MidiRecordPoint.swift): the
    /// track records at its input, or what one of its MIDI FX puts out.
    @ViewBuilder
    private func midiRecordPoint(_ track: Track) -> some View {
        if track.kind == .midi && track.supportsInstrument {
            let point = track.midiRack.recordPoint
            Menu {
                ForEach(Array(track.midiRack.recordChoices.enumerated()), id: \.offset) { _, c in
                    Button { session.setMidiRecordPoint(channelID: track.id, after: c.id) } label: {
                        if point == c.id { Label(c.title, systemImage: "checkmark") } else { Text(c.title) }
                    }
                }
            } label: {
                pickerKey(track.midiRack.recordPointTitle, lit: point != nil)
            }
        } else {
            value("—")
        }
    }

    /// A soft raised key holding a pop-up's value (pressed in and lit when set).
    private func pickerKey(_ text: String, lit: Bool) -> some View {
        HStack(spacing: 4) {
            Text(text).font(.system(size: 15)).lineLimit(1)
                .foregroundStyle(lit ? Hardware.onAccent : Hardware.textPrimary)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9))
                .foregroundStyle(lit ? Hardware.onAccent : Hardware.textSecondary)
        }
        .padding(.horizontal, 10)
        .frame(minWidth: 64, maxWidth: 170, minHeight: 30)
        .neuKey(on: lit, fill: Hardware.panel, onFill: Hardware.accent, corner: 6, depth: 2)
        .contentShape(RoundedRectangle(cornerRadius: 6))
    }

    // MARK: More

    @ViewBuilder
    private func more(_ track: Track) -> some View {
        row("Transpose") {
            playbackRow(track) { pb in
                InspectorValueKey(value: pb.transpose, range: TrackPlayback.transposeRange, defaultValue: 0, text: TrackPlayback.signed,
                                  set: { v, live in session.setTrackPlayback(track.id, "Transpose", live: live) { $0.transpose = v } })
            }
        }
        row("Velocity") {
            playbackRow(track) { pb in
                InspectorValueKey(value: pb.velocity, range: TrackPlayback.velocityRange, defaultValue: 0, text: TrackPlayback.signed,
                                  set: { v, live in session.setTrackPlayback(track.id, "Velocity Offset", live: live) { $0.velocity = v } },
                                  pointsPerStep: 4)
            }
        }
        row("Key Limit") {
            playbackRow(track) { pb in
                InspectorRangeKeys(low: pb.keyLow, high: pb.keyHigh, range: 0...127, text: NoteName.of,
                                   setLow: { v, live in session.setTrackPlayback(track.id, "Key Limit", live: live) { $0.setKeyLimit(low: v) } },
                                   setHigh: { v, live in session.setTrackPlayback(track.id, "Key Limit", live: live) { $0.setKeyLimit(high: v) } })
            }
        }
        row("Velocity Limit") {
            playbackRow(track) { pb in
                InspectorRangeKeys(low: pb.velocityLow, high: pb.velocityHigh, range: 1...127, text: { "\($0)" },
                                   setLow: { v, live in session.setTrackPlayback(track.id, "Velocity Limit", live: live) { $0.setVelocityLimit(low: v) } },
                                   setHigh: { v, live in session.setTrackPlayback(track.id, "Velocity Limit", live: live) { $0.setVelocityLimit(high: v) } })
            }
        }
        // Logic's Freeze Mode (Model/TrackFreeze.swift): Pre Fader or Source Only, locked while
        // frozen; the Freeze row's ❄ key freezes / unfreezes (the header key does the same).
        row("Freeze Mode") {
            if track.kind == .audio || track.kind == .midi {
                let through = track.freezeCommitPosition != nil
                Menu {
                    ForEach(FreezeMode.allCases, id: \.self) { mode in
                        Button { session.setFreezeMode(track.id, mode) } label: {
                            MenuCheckedRowLabel(checked: !through && track.freezeMode == mode) { Text(mode.rawValue) }
                        }
                    }
                    // Commit Through This Effect: rendered up to and including that Audio FX.
                    if !track.rack.quickLoaded.isEmpty || !track.rack.efxLoaded.isEmpty {
                        Divider()
                        ForEach(track.rack.processingOrder.compactMap { track.rack.slots[$0] }, id: \.instanceID) { slot in
                            Button { session.setFreezeThrough(track.id, instance: slot.instanceID) } label: {
                                MenuCheckedRowLabel(checked: track.freezeThrough == slot.instanceID && through) { Text("Through \(slot.displayName)") }
                            }
                        }
                    }
                } label: {
                    pickerKey(track.freezeModeTitle, lit: through)
                }
                .disabled(track.frozenClipID != nil)
                .accessibilityHint(track.freezeCommitPosition != nil ? "Rendered through this plug-in; the Audio FX after it stay live" : track.freezeMode.detail)
            } else {
                value("—")
            }
        }
        row("Freeze") {
            if track.kind == .audio || track.kind == .midi {
                Button { session.toggleFreeze(track.id, alone: true) } label: {
                    HStack(spacing: 6) {
                        Text("❄").font(.system(size: 14, weight: .semibold))
                        Text(track.frozenClipID != nil ? "Frozen" : "Off").font(.system(size: 15)).lineLimit(1)
                    }
                    .foregroundStyle(track.frozenClipID != nil ? Hardware.onAccent : Hardware.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(minWidth: 64, minHeight: 30)
                    .neuKey(on: track.frozenClipID != nil, fill: Hardware.panel, onFill: Analog.audioBlue, corner: 6, depth: 2)
                    .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .disabled(session.renderJob != nil)
                .accessibilityLabel(track.frozenClipID != nil ? "Unfreeze \(track.name)" : "Freeze \(track.name)")
            } else {
                value("—")
            }
        }
        // No Transpose: the Song Transpose (Settings › Project › Tuning) passes this track by;
        // Step Sequencer rows always do (they play pads).
        row("No Transpose") {
            playbackRow(track) { pb in
                let row = session.ignoresSongTranspose(track.id)
                checkKey(pb.noTranspose || row) { session.setTrackPlayback(track.id, "No Transpose") { $0.noTranspose.toggle() } }
                    .disabled(row)
                    .accessibilityHint(row ? "Step Sequencer rows are never transposed by the song" : "Song Transpose leaves this track alone")
            }
        }
        // No Reset: stop and locate leave the pedal, bend and pressure as the regions left them.
        row("No Reset") {
            playbackRow(track) { pb in
                checkKey(pb.noReset) { session.setTrackPlayback(track.id, "No Reset") { $0.noReset.toggle() } }
                    .accessibilityHint("Stop leaves the sustain pedal, pitch bend and pressure as they are")
            }
        }
    }

    /// A playback row's control on a MIDI track; "—" elsewhere (they shape notes).
    @ViewBuilder
    private func playbackRow<Content: View>(_ track: Track, @ViewBuilder _ content: (TrackPlayback) -> Content) -> some View {
        if track.kind == .midi { content(track.playback) } else { value("—") }
    }

    /// A tick box key (lit when on).
    private func checkKey(_ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "checkmark")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Hardware.onAccent)
                .opacity(on ? 1 : 0)
                .frame(width: 34, height: 30)
                .neuKey(on: on, fill: Hardware.panel, onFill: Hardware.accent, corner: 6, depth: 2)
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityValue(on ? "On" : "Off")
    }

    // MARK: Pieces

    private func section<Content: View>(_ title: String, open: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        // Every section is a folder: its rows drop down from under the header and slide back
        // up into it, the chevron turning with them (UI/Motion.swift).
        VStack(spacing: 0) {
            if ShellTheme.isAlternate {
                // The Library's look (UI/LibraryLook.swift): a rounded folder header, the rows
                // on a soft plate under it.
                Button { Motion.run(.folder) { open.wrappedValue.toggle() } } label: {
                    LibraryFolderHeader(title: title, open: open.wrappedValue)
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
                .zIndex(1)
                DropDown(open: open.wrappedValue) {
                    VStack(spacing: 0) { content() }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .neuRaised(paletteWatch.panelRaised, corner: 10, depth: 2)
                        .padding(.top, 8)
                }
            } else {
            Button { Motion.run(.folder) { open.wrappedValue.toggle() } } label: {
                HStack {
                    Text(title).font(.system(size: 18, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                    Spacer()
                    FolderChevron(open: open.wrappedValue)
                }
                .padding(.horizontal, 4).frame(height: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .zIndex(1)
            DropDown(open: open.wrappedValue) {
                VStack(spacing: 0) { content() }
                    .background(RoundedRectangle(cornerRadius: 8).fill(Hardware.panel))
            }
            Rectangle().fill(Hardware.hairline).frame(height: 1).padding(.top, 8)
            }
        }
    }

    /// Label left, control right; when the Inspector is too narrow for both on one line the
    /// control drops under its label, so no row lays out wider than the panel.
    private func row<Content: View>(_ label: String, @ViewBuilder trailing: () -> Content) -> some View {
        let control = trailing()
        let title = Text(label).font(.system(size: 15)).foregroundStyle(Hardware.textSecondary)
        return ViewThatFits(in: .horizontal) {
            HStack {
                title
                Spacer()
                control
            }
            VStack(alignment: .leading, spacing: 6) {
                title
                control
            }
            .padding(.vertical, 8)
        }
        .padding(.horizontal, 12).frame(minHeight: 46)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1).padding(.leading, 12) }
    }

    private func value(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
        }
    }
}

/// Live pitch, note and tempo of the incoming audio (mic or interface). Watches only the
/// analyzer, so the inspector doesn't redraw 20 times a second.
struct InputAnalysisReadout: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var analyzer: LiveInputAnalyzer
    @EnvironmentObject var session: Session

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Detect").font(.system(size: 15)).foregroundStyle(Hardware.textSecondary)
                Spacer()
                Button { analyzer.toggle() } label: {
                    Text(analyzer.running ? "ON" : "OFF")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(analyzer.running ? Hardware.onAccent : Hardware.textPrimary)
                        .frame(width: 56, height: 28)
                        .background(RoundedRectangle(cornerRadius: 5).fill(analyzer.running ? Hardware.accent : Hardware.rail))
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 12).frame(minHeight: 46)
            if analyzer.running {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(analyzer.heldNote).font(.system(size: 34, weight: .semibold, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                        .frame(minWidth: 90, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(analyzer.pitch.map { String(format: "%+.0f ¢", $0.cents) } ?? "—")
                            .font(.system(size: 15, weight: .medium, design: .monospaced))
                            .foregroundStyle(abs(analyzer.pitch?.cents ?? 99) <= 5 ? Hardware.capGreen : Hardware.amber)
                        Text(analyzer.pitch.map { String(format: "%.1f Hz", $0.hz) } ?? "no pitch")
                            .font(.system(size: 12, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                HStack {
                    Text("Tempo").font(.system(size: 15)).foregroundStyle(Hardware.textSecondary)
                    Spacer()
                    Text(analyzer.tempo.map { Session.tempoText($0.bpm) } ?? "listening…")
                        .font(.system(size: 15, weight: .medium, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                    if let t = analyzer.tempo {
                        Button("SET") { session.setTempo(t.bpm) }
                            .font(.system(size: 12, weight: .bold)).buttonStyle(.bordered)
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: 46)
            }
        }
    }
}

/// Track Inspector › Input (audio tracks): "iPad Microphone · Input 1"; tap for the Input panel.
private struct InspectorInputKey: View {
    let trackID: UUID
    let face: (String) -> AnyView
    @EnvironmentObject var session: Session
    @State private var open = false

    var body: some View {
        let _ = session.settingsVersion
        let input = session.project.track(trackID).map { session.inputSummary($0) }
        Button { open = true } label: { face(input.map { "\($0.device) · \($0.channels)" } ?? "—") }
            .buttonStyle(.plain)
            .audioTrackInputPopover($open, trackID: trackID, session: session)
    }
}

/// Track Inspector › MIDI Input: watches the MIDI input so devices plugged in or out show at once.
private struct MIDIInputDeviceMenu: View {
    @EnvironmentObject var session: Session
    @ObservedObject var midi: MIDIInput
    let track: Track
    let key: (String, Bool) -> AnyView

    var body: some View {
        let choices = MIDIInputRouting.deviceChoices(connected: midi.sourceNames, current: track.midiInputDevice)
        Menu {
            Button { session.setMidiInputDevice(track.id, device: nil) } label: {
                if track.midiInputDevice == nil { Label("All", systemImage: "checkmark") } else { Text("All") }
            }
            if !choices.isEmpty { Divider() }
            ForEach(choices) { c in
                Button { session.setMidiInputDevice(track.id, device: c.name) } label: {
                    if track.midiInputDevice == c.name { Label(c.label, systemImage: "checkmark") } else { Text(c.label) }
                }
            }
        } label: {
            key(MIDIInputRouting.deviceLabel(track.midiInputDevice), track.midiInputDevice != nil)
        }
    }
}
