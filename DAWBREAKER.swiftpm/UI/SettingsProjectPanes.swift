// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVKit
import CoreAudioKit
import SwiftUI
import UIKit

// MARK: - Project Settings › General

struct ProjectGeneralPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    let close: () -> Void
    @State private var showingManual = false
    var body: some View {
        let _ = session.settingsVersion
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(header: "When Opening Project",
                            footer: "Tracks with nothing to play (no regions, not armed) and frozen tracks load their plug-ins only when you select them, arm them or give them a region, so big projects open faster and use less memory.") {
                SettingsRow(title: "Only load plug-ins needed for project playback", last: true) {
                    SettingsSwitch(isOn: session.projectBinding(\.onlyLoadNeededPlugins))
                }
            }
            SettingsSection(header: "Project", footer: "Projects are saved in Files › On My iPad › DAWBREAKER.") {
                SettingsRow(title: session.project.name, last: true) {
                    HStack(spacing: 8) {
                        HardwareKey(title: "NEW", icon: "doc", height: 30) { session.newProject(); close() }
                        Menu {
                            let urls = session.store.listProjects()
                            if urls.isEmpty { Text("No saved projects") }
                            ForEach(urls, id: \.self) { url in
                                Button(url.deletingPathExtension().lastPathComponent) { session.open(url); close() }
                            }
                        } label: { HardwareKeyLabel(title: "OPEN…", icon: "folder", height: 30) }
                    }
                }
            }
            SettingsSection(header: "Help") {
                SettingsRow(title: "DAWBREAKER User Manual", subtitle: "Offline PDF", last: true) {
                    HardwareKey(title: "READ", icon: "book", height: 44) { showingManual = true }
                        .accessibilityLabel("Read DAWBREAKER User Manual")
                }
            }
        }
        .fullScreenCover(isPresented: $showingManual) { UserManualReader() }
    }
}

// MARK: - Project Settings › Audio

struct ProjectAudioPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    // Watches the display clock's small box only (UI/DisplayClock.swift), so only this view redraws.
    var body: some View { HealthReader(clock.engineHealth) { _ in clockedBody } }

    @ViewBuilder private var clockedBody: some View {
        let _ = session.settingsVersion
        let wanted = session.project.settings.sampleRate
        let actual = clock.health.sampleRate
        SettingsSection(footer: abs(actual - wanted.hz) > 1 && actual > 0
                        ? "This audio device runs at \(SampleRateChoice.label(hz: actual)), so DAWBREAKER plays at that rate; the project asks for \(wanted.label) again whenever a device can run it."
                        : "The rate the project records and plays at. Changing it rebuilds the audio engine (every plug-in is prepared again).") {
            SettingsRow(title: "Sample Rate", last: true) {
                SettingsChoice(options: SampleRateChoice.allCases, selected: wanted, label: \.label) { r in session.updateSettings { $0.sampleRate = r } }
            }
        }
    }
}

// MARK: - Project Settings › Recording

struct ProjectRecordingPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    var body: some View {
        let _ = session.settingsVersion
        SettingsSection(footer: "Clicks before recording starts (the COUNT IN key in the top bar turns it off and on). Bars follow the time signature; 1/4 … 16/4 count that many beats.") {
            SettingsRow(title: "Count-in", last: true) {
                SettingsChoice(options: [CountIn.none] + CountIn.barChoices + CountIn.beatChoices, selected: session.countIn, label: \.label) { session.setCountIn($0) }
            }
        }
    }
}

// MARK: - Project Settings › Flex

struct ProjectFlexPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    var body: some View {
        let _ = session.settingsVersion
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(footer: flexFooter(session.project.settings.flexMode)) {
                SettingsRow(title: "Flex & Smart Tempo", last: true) {
                    SettingsChoice(options: FlexMode.allCases, selected: session.project.settings.flexMode, label: \.rawValue) { m in
                        session.updateSettings { $0.flexMode = m }
                    }
                }
            }
            SettingsSection(footer: "Adapt: Flashback Capture sets the project tempo to the tempo you played at (MIDI played while stopped, or the first capture in an empty project), and the capture lands on the new grid. Keep: the tempo never changes.") {
                SettingsRow(title: "Project Tempo Mode", last: true) {
                    SettingsChoice(options: ProjectTempoMode.allCases, selected: session.project.settings.projectTempoMode, label: \.rawValue) { m in
                        session.updateSettings { $0.projectTempoMode = m }
                    }
                }
            }
            SettingsSection(footer: "Set the start of new regions to the first downbeat.") {
                SettingsRow(title: "Trim Start of New Regions", last: true) { SettingsSwitch(isOn: session.projectBinding(\.trimStartOfNewRegions)) }
            }
        }
    }

    private func flexFooter(_ m: FlexMode) -> String {
        switch m {
        case .flexOff: return "No time-stretching: audio always plays at its own speed and Match Track Tempo is unavailable."
        case .flexOnSmartTempoOff: return "Imported audio is analysed (tempo, key, scale) but stays as it comes in; use Match Track Tempo on a region to fit it to the project."
        case .flexOnSmartTempoOn: return "Imported audio is analysed (tempo, key, scale) and follows the project tempo. The project tempo never changes by itself: use Track Match on a region for that. One-shots stay as they are."
        case .alignBars: return "Imported audio is stretched to the project tempo, then its start is put on the nearest bar."
        case .alignBarsAndBeats: return "Imported audio is trimmed to its first downbeat, stretched to the project tempo, then put on the nearest bar."
        }
    }
}

// MARK: - Project Settings › Synchronization

struct ProjectSyncPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var tab = "General"
    var body: some View {
        let _ = session.settingsVersion
        VStack(alignment: .leading, spacing: 22) {
            SettingsSegments(options: ["General", "MIDI", "MIDI Clock"], selected: tab) { tab = $0 }
            switch tab {
            case "General": general
            case "MIDI": ClockDestinationsTable(clock: session.engine.midiClock)
            default: midiClock
            }
        }
    }

    @ViewBuilder private var general: some View {
        let s = session.project.settings
        let external = s.syncMode == .midiClock
        SettingsSection(footer: "Internal: DAWBREAKER runs its own clock. External MIDI Clock: Start, Stop, Continue, Song Position and the tempo come from a drum machine, sequencer or another app on the MIDI ports turned on in App Settings › MIDI. The song starts on the clock's first tick and stays locked to it, with the output latency made up.") {
            SettingsRow(title: "Sync Mode", last: !external) {
                SettingsChoice(options: SyncMode.allCases, selected: s.syncMode, label: \.rawValue) { m in
                    session.updateSettings { $0.syncMode = m }
                }
            }
            if external {
                SettingsRow(title: "Offset [ms]", subtitle: "− plays earlier, + later than the incoming clock", last: true) {
                    SettingsNumber(value: Int(s.clockOffsetMilliseconds.rounded()),
                                   range: Int(ProjectSettings.clockOffsetRange.lowerBound)...Int(ProjectSettings.clockOffsetRange.upperBound),
                                   width: 46) { v in session.updateSettings { $0.clockOffsetMilliseconds = Double(v) } }
                }
            }
        }
    }

    @ViewBuilder private var midiClock: some View {
        let s = session.project.settings
        let bpb = session.project.timeSignature.beatsPerBar
        SettingsSection(header: "Clock", footer: s.clockMode.footer) {
            SettingsRow(title: "Mode") {
                SettingsChoice(options: ClockMode.allCases, selected: s.clockMode, label: \.rawValue) { m in session.updateSettings { $0.clockMode = m } }
            }
            SettingsRow(title: "Clock While Stopped", subtitle: "Ticks at the tempo while stopped, for arpeggiators, LFOs and delays", last: true) {
                SettingsSwitch(isOn: Binding(get: { s.clockWhileStopped }, set: { v in session.updateSettings { $0.clockWhileStopped = v } }))
            }
        }
        SettingsSection(header: "Clock Start", footer: "Where MIDI clock starts (bar, beat, division, tick). Receivers count their first beat from here; Start is sent when the playhead reaches it.") {
            let p = s.clockStart
            SettingsRow(title: "Bar Position", subtitle: String(format: "%04d %02d %d %03d", p.bar, p.beat, p.division, p.tick), last: true) {
                HStack(spacing: 4) {
                    SettingsNumber(value: p.bar, range: 1...9999, width: 46, format: .padded(4)) { v in setStart { $0.bar = v } }
                    SettingsNumber(value: p.beat, range: 1...max(1, bpb), width: 26, format: .padded(2)) { v in setStart { $0.beat = v } }
                    SettingsNumber(value: p.division, range: 1...BarPosition.divisionsPerBeat, width: 20) { v in setStart { $0.division = v } }
                    SettingsNumber(value: p.tick, range: 1...BarPosition.ticksPerDivision, width: 34, format: .padded(3)) { v in setStart { $0.tick = v } }
                }
            }
        }
        syncPulse
    }

    @ViewBuilder private var syncPulse: some View {
        let p = session.project.settings.syncPulse
        let outputs = max(2, AudioDevices.outputChannels)
        let options = Array(0...max(outputs, p.output))
        SettingsSection(header: "Sync Pulse", footer: "A short full-scale pulse on one output for gear that syncs to pulses on an audio input. It plays only while the song plays, from the Clock Start, and lines up with what you hear. The output carries only the pulse: on Output 1 or 2 it takes that side of the mix.") {
            SettingsRow(title: "Output") {
                SettingsChoice(options: options, selected: p.output, label: { $0 == 0 ? "Off" : "Output \($0)" },
                               disabled: Array(options.filter { $0 > outputs })) { o in session.updateSettings { $0.syncPulse.output = o } }
            }
            SettingsRow(title: "Rate") {
                SettingsChoice(options: SyncPulse.PulseRate.allCases, selected: p.perBeat, label: \.title) { r in session.updateSettings { $0.syncPulse.perBeat = r } }
            }
            SettingsRow(title: "Pulse Length [ms]", last: true) {
                SettingsNumber(value: Int(p.milliseconds.rounded()),
                               range: Int(SyncPulse.millisecondsRange.lowerBound)...Int(SyncPulse.millisecondsRange.upperBound),
                               width: 46) { v in session.updateSettings { $0.syncPulse.milliseconds = Double(v) } }
            }
        }
    }

    private func setStart(_ change: @escaping (inout BarPosition) -> Void) {
        let bpb = session.project.timeSignature.beatsPerBar
        session.updateSettings { s in
            var p = s.clockStart
            change(&p)
            s.clockStart = p.clamped(beatsPerBar: bpb)
        }
    }
}

struct ClockDestinationsTable: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject var clock: MIDIClockOutput
    var body: some View {
        let _ = session.settingsVersion
        let rows = clock.destinationNames
        SettingsSection(header: "Destination", footer: "Clock: this destination gets MIDI clock (and Song Position / Start / Stop). Delay moves its clock earlier (−) or later (+) in milliseconds. PDC also delays it by the output latency, so it lines up with what you hear.") {
            TableHeader(columns: [("Port Name", nil), ("Clock", 64), ("Delay [ms]", 140), ("PDC", 64)])
            ForEach(Array(rows.enumerated()), id: \.offset) { i, name in
                let d = session.project.settings.clockDestinations[name] ?? ClockDestination()
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text(name).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary).lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        SettingsSwitch(isOn: Binding(get: { d.clock }, set: { v in set(name) { $0.clock = v } })).frame(width: 64)
                        SettingsNumber(value: Int(d.delayMilliseconds.rounded()), range: -500...500, width: 46) { v in set(name) { $0.delayMilliseconds = Double(v) } }
                            .frame(width: 140)
                        SettingsSwitch(isOn: Binding(get: { d.pdc }, set: { v in set(name) { $0.pdc = v } })).frame(width: 64)
                    }
                    .padding(.horizontal, 14).frame(minHeight: 46)
                    if i < rows.count - 1 { Rectangle().fill(Hardware.hairline.opacity(0.6)).frame(height: 1).padding(.leading, 14) }
                }
            }
        }
    }
    private func set(_ name: String, _ change: @escaping (inout ClockDestination) -> Void) {
        session.updateSettings { s in
            var d = s.clockDestinations[name] ?? ClockDestination()
            change(&d)
            s.clockDestinations[name] = d
        }
    }
}

// MARK: - Project Settings › Metronome

struct ProjectMetronomePane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    var body: some View {
        let _ = session.settingsVersion
        let m = session.project.settings.metronome
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(header: "Source", footer: "Define the subdivisions of the metronome. Bar clicks the first beat of each bar, Group the first beat of each beat group (beat 3 in 4/4, beat 4 in 6/8), Beat every beat and Division every 16th. Note sets each click's pitch, Velocity its level.") {
                TableHeader(columns: [("Use", 64), ("Note Event", nil), ("Note", 140), ("Velocity", 140)])
                eventRow("Bar", m.bar, \.bar)
                eventRow("Group", m.group, \.group)
                eventRow("Beat", m.beat, \.beat)
                eventRow("Division", m.division, \.division, last: true)
            }
            SettingsSection {
                sliderRow("Tone", value: m.tone) { v in session.updateSettings { $0.metronome.tone = v } }
                sliderRow("Volume", value: m.volume) { v in session.updateSettings { $0.metronome.volume = v } }
                SettingsRow(title: "Output", last: true) {
                    let pairs = max(1, AudioDevices.outputChannels / 2)
                    SettingsChoice(options: Array(0..<max(pairs, m.outputPair + 1)), selected: m.outputPair,
                                   label: { "Output \($0 * 2 + 1)-\($0 * 2 + 2)" }, disabled: Array(pairs..<max(pairs, m.outputPair + 1))) { p in
                        session.updateSettings { $0.metronome.outputPair = p }
                    }
                }
            }
        }
    }

    private func eventRow(_ name: String, _ e: MetronomeEvent, _ kp: WritableKeyPath<MetronomeSettings, MetronomeEvent>, last: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SettingsSwitch(isOn: Binding(get: { e.on }, set: { v in session.updateSettings { $0.metronome[keyPath: kp].on = v } })).frame(width: 64)
                Text(name).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary).frame(maxWidth: .infinity, alignment: .leading)
                SettingsNumber(value: e.note, range: 0...127, width: 44, format: .note) { v in
                    session.updateSettings { $0.metronome[keyPath: kp].note = v }
                }
                .frame(width: 140)
                SettingsNumber(value: e.velocity, range: 1...127, width: 44, format: .midiValue) { v in
                    session.updateSettings { $0.metronome[keyPath: kp].velocity = v }
                }
                .frame(width: 140)
            }
            .padding(.horizontal, 14).frame(minHeight: 46)
            .opacity(e.on ? 1 : 0.6)
            if !last { Rectangle().fill(Hardware.hairline.opacity(0.6)).frame(height: 1).padding(.leading, 14) }
        }
    }

    private func sliderRow(_ title: String, value: Int, set: @escaping (Int) -> Void) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(title).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary).frame(width: 80, alignment: .leading)
                Slider(value: Binding(get: { Double(value) }, set: { set(Int($0.rounded())) }), in: 0...100, step: 1).tint(Hardware.accent)
                Text("\(value)").font(Hardware.readout(13)).foregroundStyle(Hardware.textPrimary).frame(width: 40, alignment: .trailing)
            }
            .padding(.horizontal, 14).frame(minHeight: 50)
            Rectangle().fill(Hardware.hairline.opacity(0.6)).frame(height: 1).padding(.leading, 14)
        }
    }
}

// MARK: - Project Settings › Tuning

struct ProjectTuningPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    var body: some View {
        let _ = session.settingsVersion
        let t = session.project.settings.tuning
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(header: "Software Instrument Pitch", footer: "Tunes every software instrument from −50 to +50 cents around A = 440 Hz (double-tap the value for 0).") {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Text("Tune").font(.system(size: 15)).foregroundStyle(Hardware.textPrimary).frame(width: 60, alignment: .leading)
                        Slider(value: Binding(get: { t.cents }, set: { v in session.updateSettings { $0.tuning.cents = (v * 10).rounded() / 10 } }),
                               in: -50...50).tint(Hardware.accent)
                        Text(String(format: "%.1f ct (%.1f Hz)", t.cents, t.referenceHz)).font(Hardware.readout(13)).foregroundStyle(Hardware.textPrimary)
                            .frame(width: 150, alignment: .trailing)
                            .onTapGesture(count: 2) { session.updateSettings { $0.tuning.cents = 0 } }
                    }
                    .padding(.horizontal, 14).frame(minHeight: 50)
                }
            }
            SettingsSection(header: "Song Transpose", footer: "Plays every MIDI track up or down, −48 to +48 semitones (double-tap the value for 0). The notes stay as they are. Tracks with No Transpose ticked in the Track Inspector and Step Sequencer rows are left alone; this is the MIDI-only transpose. Master Pitch in the arrangement toolbar also transposes pitched audio and samples. An undo step.") {
                SettingsRow(title: "Transpose", last: true) {
                    InspectorValueKey(value: session.project.songTranspose, range: -48...48, defaultValue: 0, text: TrackPlayback.signed,
                                      set: { v, live in session.setSongTranspose(v, live: live) })
                }
            }
            SettingsSection(footer: "Equal Tempered, or a historical temperament built on the project key (\(MusicalKey.noteNames[max(0, min(11, session.project.key.root))])). The built-in preview voice plays the scale exactly; iOS gives a host no per-note tuning for other apps' instruments, so AUv3 and stock instruments follow Tune but keep their own scale.") {
                SettingsRow(title: "Software Instrument Scale", last: true) {
                    SettingsChoice(options: InstrumentScale.allCases, selected: t.scale, label: \.rawValue) { s in session.updateSettings { $0.tuning.scale = s } }
                }
            }
        }
    }
}
