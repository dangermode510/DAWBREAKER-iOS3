// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Alternate layout's mixer (Spatial and Precision Dark; UI/ShellTheme.swift)
//
// Header: Mixer · Tracks / Returns · + Add Track. One rounded strip per channel: the track's
// icon and name on a plate edged in its colour (hold it for the strip menu), the plug-in slots
// (MIDI FX, instrument, Audio FX), Efx Rack (tap: the 500-series bays; hold: Efx Rack / MIDI FX), S1 / S2 sends, pan (a virtual knob), M S, the long fader beside
// a segmented meter with its scale, and the level. The master section on the right: L and R arc
// VUs with PRE / POST, MASTER (fader, meter, level), MON (MONO, DIM, the monitor level).
// Every control writes the same channel state as the track headers and the Fader window.

struct AltMixerView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    /// Tracks or Returns (the aux buses), kept on this iPad.
    @AppStorage("DAWBREAKER.AltMixerTab.v1") private var tab = "Tracks"
    /// The Console E section on a strip that was never opened or folded on its own (each strip
    /// keeps its own fold with the song, Track.consoleOpen). Folded: a strip without it is less
    /// than half as tall.
    @AppStorage(AltStrip.consoleKey) private var consoleDefault = false

    static let stripWidth: CGFloat = 164
    /// The folder bands over the strips (UI/MixerFolderRail.swift).
    static let rail = MixerRailStyle(level: 8, gap: 4, bridge: 0, inset: 8)

    var body: some View {
        let _ = LagFinder.hit(.mixer)
        // Track stacks are folders here too (Model/MixerFolders.swift): a closed folder hides its
        // subtracks' strips, as in the Tracks area. Returns has no folders.
        let returns = tab == "Returns"
        let layout = session.mixerLayout(returns ? .returns : .tracks)
        let railHeight = AltMixerView.rail.height(depth: layout.depth)
        let master = session.project.master
        let masterRows = PluginSlotRows(midi: nil, audio: master.rack.quickLoaded.count + 1)
        VStack(spacing: 0) {
            header
            GeometryReader { geo in
                HStack(alignment: .top, spacing: 10) {
                    // Every strip gets the same plug-in slot rows, so the faders line up; strips
                    // fill the mixer's height (taller with the Console E section open: it scrolls).
                    let slotHeight = CGFloat(PluginSlotMetrics.standard.totalHeight(layout.slotRows)) + 10
                    // One height for every strip (the faders line up): tall enough for any strip
                    // whose Console E is open.
                    let anyOpen = layout.strips.contains { $0.consoleOn && ($0.consoleOpen ?? consoleDefault) }
                    let stripHeight: CGFloat = max(AltStrip.minimumHeight(console: anyOpen) + slotHeight, geo.size.height - 12 - railHeight - ShownScrollBar.room)
                    MixerStripScroller(layout: layout, stripWidth: AltMixerView.stripWidth, spacing: 0, alignment: .top,
                                       rail: AltMixerView.rail, placeholderHeight: stripHeight) { s, meter in
                        AltStrip(state: s, slotRows: layout.slotRows, consoleOpen: s.consoleOpen ?? consoleDefault, live: session.live(s.id), meter: meter,
                                 toggleConsole: { toggleConsole(s) })
                            .equatable()
                            .frame(height: stripHeight)
                    } empty: {
                        Text(returns ? "No returns yet. + Add Track › Aux Return makes one." : "No tracks yet.")
                            .font(.system(size: 15)).foregroundStyle(paletteWatch.textSecondary)
                            .padding(30)
                    }
                    // The soft panel stays put behind the strips, the size of the view, and the
                    // strips scroll across it inside its edge (never one soft shape as wide as
                    // every strip, redrawn while the meters move).
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous).inset(by: 6))
                    .background(
                        NeuSurface(style: .raised, fill: paletteWatch.panel, corner: 12, depth: Neu.panelDepth)
                            .padding(6)
                    )
                    MixerMasterScroll(railHeight: railHeight) {
                        AltMasterSection(state: session.mixerStrip(master), slotRows: masterRows, monoCheck: session.monoCheck,
                                         meterPoint: session.meterPoint, live: session.live(master.id), meter: clock.meter(master.id))
                            .equatable()
                            .frame(height: max(AltMasterSection.minimumHeight + CGFloat(PluginSlotMetrics.standard.totalHeight(masterRows)) + 10, geo.size.height - 12 - railHeight - ShownScrollBar.room))
                    }
                    .frame(width: AltMasterSection.width + 12 + ShownScrollBar.room)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
        .background(Hardware.workspace)
        .onAppear { clock.wake() }
    }

    /// CONSOLE E on one strip: shows or folds that strip's section only.
    private func toggleConsole(_ s: MixerStripState) {
        let open = !(s.consoleOpen ?? consoleDefault)
        Motion.run(.folder) { session.setConsoleOpen(open, tracks: [s.id]) }
    }

    private var header: some View {
        HStack(spacing: 14) {
            AltWindowTitle(title: "Mixer")
            AltRule()
            AltSegmented(options: ["Tracks", "Returns"], selected: tab, segmentWidth: 124, height: 38) { tab = $0 }
            Spacer()
            Menu {
                Button { session.addTrack(kind: .audio) } label: { Label("Audio Track", systemImage: "waveform") }
                Button { session.addTrack(kind: .midi) } label: { Label("MIDI Track", systemImage: "pianokeys") }
                Button { session.addSendBus(); tab = "Returns" } label: { Label("Aux Return", systemImage: "arrow.triangle.branch") }
            } label: {
                AltKeyFace(height: 40) {
                    HStack(spacing: 8) {
                        Image(systemName: "plus").font(.system(size: 17, weight: .medium))
                        Text("Add Track").font(.system(size: 16, weight: .medium))
                    }
                }
            }
            .accessibilityLabel("Add Track")
        }
        .padding(.horizontal, 16)
        .frame(height: 58)
    }
}

// MARK: - A strip

private struct AltStrip: View, Equatable {
    /// M S I R share the strip's width: 4 × 32 + 3 × 4 = 140 of its 144 pt inside.
    static let keyWidth: CGFloat = 32
    /// v2: starts folded (v1 started open), so every iPad starts with it folded once.
    static let consoleKey = "DAWBREAKER.AltMixerConsoleE.v2"
    /// With the Console E section open the strip is taller and the mixer scrolls up / down.
    static func minimumHeight(console: Bool) -> CGFloat { console ? 1590 : 710 }   // +30: the GR meters

    let state: MixerStripState
    /// The MIDI FX / instrument / Audio FX slot rows every strip in this mixer shows.
    let slotRows: PluginSlotRows
    let consoleOpen: Bool
    /// Handed to the leaves only: the fader, pan, sends and readouts watch it.
    let live: ChannelLive
    /// Not observed here: the meter ticks every frame; only AltSegmentMeter and AltGRMeters watch it.
    let meter: ChannelMeter
    /// CONSOLE E: show / fold this strip's section (saved with the song).
    let toggleConsole: () -> Void
    @PaletteWatch() private var paletteWatch: ColorPalette
    @SessionRef private var session: Session
    @State private var stripPrompt: MixerStripPrompt? = nil

    static func == (a: AltStrip, b: AltStrip) -> Bool {
        a.state == b.state && a.slotRows == b.slotRows && a.consoleOpen == b.consoleOpen && a.live === b.live && a.meter === b.meter
    }

    private var id: UUID { state.id }

    var body: some View {
        let _ = LagFinder.hit(.mixerStrip)
        VStack(spacing: 10) {
            namePlate
            // The clip preview (tap: open it in its editor).
            if state.hasClipTile {
                ClipTile(trackID: id, kind: state.kind, color: state.color, clip: state.clip, armedAudio: state.armed && state.kind == .audio).frame(height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            // The plug-in slots: MIDI FX, the instrument, Audio FX (UI/MixerPluginSlots.swift),
            // then the 500-series Efx Rack key (those bays play after the Audio FX).
            MixerPluginSlots(state: state, rows: slotRows)
                .disabled(state.trackOff)
            fxKey.disabled(state.trackOff)
            sends
            // CONSOLE E (show / fold the section) and the console ON / OFF key beside it
            // (Model/ChannelConsole.swift): off skips the console's DSP entirely. The section is a
            // folder: it drops down under its key and slides back up into it (UI/Motion.swift).
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    consoleToggle
                    ConsolePowerKeyAlt(channelID: id, live: session.live(instance: id, parameter: ChannelConsole.offID), width: 46, height: 28)
                }
                .zIndex(1)
                // Built only while the console is ON and the section is open: a strip with its
                // console off carries no Console E knobs or meters at all.
                DropDown(open: consoleOpen && state.consoleOn && state.stackKind != .folder) {
                    AltConsoleESection(channelID: id, live: live, meter: meter)
                        .padding(.top, 10)
                }
            }
            .disabled(state.trackOff)
            Rectangle().fill(paletteWatch.divider).frame(height: 1).padding(.horizontal, 2)
            Watching(live) {
                VStack(spacing: 2) {
                    if live.immersivePlaced {
                        ImmersivePuck(channelID: id, live: live, size: 46)
                    } else {
                        ColorKnob(value: Binding(get: { (live.pan + 1) / 2 }, set: { session.setPan(id, $0 * 2 - 1) }),
                                  color: paletteWatch.control, size: 46, onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Pan") },
                                  name: "Pan", format: { PanReadout.text($0 * 2 - 1) })
                    }
                    HStack { Text("L"); Spacer(); Text("R") }
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(paletteWatch.textPrimary).frame(width: 96)
                }
            }
            automationMenu
            // M S I R: four equal places on every strip (an empty place where a channel has no I
            // or R), so the keys line up across the mixer.
            HStack(spacing: 4) {
                key("M", on: state.mute, color: Analog.audioBlue, name: "Mute") { session.setMute(id, !state.mute) }
                key("S", on: state.solo, color: Analog.vocalAmber, name: "Solo") { session.setSolo(id, !state.solo) }
                if state.hasMonitorKey {
                    MonitorKeyAlt(channelID: id, name: state.name, state: state.monitorKey, hold: state.monitorHold,
                                  width: AltStrip.keyWidth, height: 36, corner: AltShell.corner, fontSize: 16)
                } else {
                    Color.clear.frame(width: AltStrip.keyWidth, height: 36)
                }
                if state.hasRecordKey {
                    key("R", on: state.armed, color: Analog.recordRed, name: "Record arm") { session.select(id); session.toggleRecord() }
                } else {
                    Color.clear.frame(width: AltStrip.keyWidth, height: 36)
                }
            }
            HStack(alignment: .top, spacing: 8) {
                Watching(live) {
                    AltFader(decibels: Binding(get: { live.faderDecibels }, set: { session.setFader(id, decibels: $0) }),
                             onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Volume") }, name: "\(state.name) volume")
                }
                MeterGate(meter) { AltSegmentMeter(meter: $0) }
            }
            .frame(maxHeight: .infinity)
            Watching(live) { AltLevelText(text: StripLevel.text(live.faderDecibels) + " dB") }
                .contentShape(Rectangle())
                // The foot moves the track too (name tile is at the bottom).
                .modifier(AltStripHandle(id: id, prompt: $stripPrompt))
        }
        .padding(.horizontal, 10).padding(.vertical, 10)
        .frame(width: AltMixerView.stripWidth)
        .overlay(alignment: .trailing) { Rectangle().fill(paletteWatch.divider).frame(width: 1) }
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(FocusInk.edge(selected: state.selected, focused: state.focused, accent: paletteWatch.accent), lineWidth: 2).padding(1).allowsHitTesting(false))
        // A bounced source stays visible for later reactivation, but every
        // control on its strip (Console E, MIDI FX, Audio FX and rack included)
        // looks disabled, matching the header and clips in the Tracks area.
        // The actual engine shutdown is Project.trackOff, not this opacity.
        .opacity(TrackPowerDim.of(state.trackOff))
        .contentShape(Rectangle())
        .onTapGesture { session.clickStrip(id) }   // Shift-click: several tracks
        .accessibilityAddTraits(state.selected ? .isSelected : [])
        .mixerStripPrompts($stripPrompt, state: state)
    }

    /// Automation mode (Off / Read / Touch / Latch …).
    @ViewBuilder private var automationMenu: some View {
        if !state.isMaster {
            let mode = state.automationMode
            Menu {
                ForEach(AutomationMode.allCases, id: \.self) { m in
                    Button { session.setAutomationMode(id, m) } label: {
                        if mode == m { MenuCheckedLabel(m.rawValue) } else { Text(m.rawValue) }
                    }
                }
            } label: {
                let lit = mode == .latch || mode == .read
                AltKeyFace(lit: lit, tint: mode == .latch ? Analog.recordRed : AltShell.playGreen.darker(0.2), width: 120, height: 30, corner: 6, whiteInk: true) {
                    HStack(spacing: 6) {
                        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").font(.system(size: 11, weight: .semibold))
                        Text(mode.rawValue).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    }
                }
            }
            .accessibilityLabel("Automation mode, \(mode.rawValue)")
        }
    }

    /// Shows or folds this strip's Console E channel section.
    private var consoleToggle: some View {
        Button(action: toggleConsole) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                    .rotationEffect(.degrees(consoleOpen ? 180 : 0))
                Text("CONSOLE E").font(.system(size: 12, weight: .bold)).kerning(0.5)
                Spacer(minLength: 0)
            }
            .foregroundStyle(paletteWatch.textPrimary)
            .padding(.horizontal, 10).frame(height: 28)
            .neuRaised(paletteWatch.control, corner: 6, depth: 1.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(consoleOpen ? "Hide the Console E channel" : "Show the Console E channel")
    }

    /// Icon and name on a plate with the track's colour down its leading edge.
    private var namePlate: some View {
        HStack(spacing: 10) {
            Rectangle().fill(state.color.color).frame(width: 4)
            // A track stack's main: the folder's disclosure arrow (Model/MixerFolders.swift).
            if state.isStackMain {
                MixerFolderArrow(mainID: id, collapsed: state.stackCollapsed, size: 15, hit: 44, ink: paletteWatch.textPrimary)
                    .padding(.horizontal, -10)
            }
            Image(systemName: state.icon).font(.system(size: 20, weight: .regular))
            Text(state.name).font(.system(size: 18, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6)
            Spacer(minLength: 0)
        }
        .foregroundStyle(state.testSignalOn ? Hardware.amberInk : paletteWatch.textPrimary)
        .frame(height: 56)
        .neuKey(on: state.selected, fill: paletteWatch.panelRaised, onFill: paletteWatch.control, corner: 8, depth: 2)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        // Touch and hold, then drag sideways to move the track (returns aren't in the track list).
        .modifier(AltStripHandle(id: id, prompt: $stripPrompt))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(state.name)
    }

    /// Efx Rack: tap opens the 500-series bays; hold picks the Efx Rack or MIDI FX in Quick Track
    /// (tracks that take an instrument; MIDI FX never go in the FX rack). The regular Audio FX
    /// and MIDI FX are the slots above it.
    @ViewBuilder private var fxKey: some View {
        if !state.canHostPlugins {
            Text("No Plug-ins").font(.system(size: 13)).foregroundStyle(paletteWatch.textSecondary).frame(height: 36)
        } else {
            Menu {
                Button { session.openRack(id) } label: { Label("Efx Rack (\(state.rackCount)/\(Rack.slotCount))", systemImage: "dial.medium") }
                if state.supportsInstrument {
                    Button { session.showMidiFX(id) } label: { Label("MIDI FX (\(state.midiCount))", systemImage: "arrow.triangle.branch") }
                }
            } label: {
                AltKeyFace(lit: state.rackOpen, width: 144, height: 36) {
                    Text("Efx Rack \(state.rackCount)/\(Rack.slotCount)").font(.system(size: 15, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                }
            } primaryAction: { session.toggleRack(id) }
            .accessibilityLabel("Efx Rack, \(state.rackCount) of 8 modules")
        }
    }

    /// The first two send slots, each to any aux (every send is in Quick Track and Plug-ins › Sends).
    @ViewBuilder private var sends: some View {
        if state.hasSends {
            VStack(spacing: 6) {
                ForEach(0..<MixerSend.rows, id: \.self) { (i: Int) in sendRow(i) }
            }
        } else {
            // No sends (the master, a Folder Stack's main): the same space, so every strip lines up.
            Color.clear.frame(height: 62)
        }
    }

    /// One send slot row: the aux it feeds (any aux), its slider and mode ring; an empty slot
    /// offers the auxes to send to.
    @ViewBuilder private func sendRow(_ i: Int) -> some View {
        if let send = state.send(i) {
            let b = send.bus
            Watching(live) {
                let level: Double = live.sends.count > b ? live.sends[b] : 0
                HStack(spacing: 8) {
                    // The aux's own name (Bus n when it has none), not a bare B1.
                    Text(send.name.isEmpty ? "Bus \(b + 1)" : send.name).font(.system(size: 13, weight: .medium)).foregroundStyle(paletteWatch.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.6).frame(width: 52, alignment: .leading)
                    AltHSlider(value: level,
                               onChange: { session.setSend(id, index: b, level: $0) },
                               name: "Send to \(send.name.isEmpty ? "Bus \(b + 1)" : send.name)", valueText: SendLevel.text,
                               onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Send") })
                    // The send's mode ring: green Post Pan, blue Post Fader, blue with a line Pre
                    // Fader. Tap it for the mode menu.
                    SendModeButton(channelID: id, bus: b, mode: send.mode, size: 14, hit: 26, dim: level <= 0)
                }
            }
        } else {
            SendAssignMenu(channelID: id) {
                HStack(spacing: 8) {
                    Image(systemName: "plus").font(.system(size: 13, weight: .semibold))
                    Text("Send").font(.system(size: 15, weight: .medium))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(paletteWatch.textSecondary)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
        }
    }

    private func key(_ t: String, on: Bool, color: Color, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            AltKeyFace(lit: on, tint: color, width: AltStrip.keyWidth, height: 36, whiteInk: true) {
                Text(t).font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(on ? SwitchInk.on(color) : paletteWatch.textPrimary)
            }
        }
        .shellKeyPress()
        .accessibilityLabel(name)
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// The level under an Alternate fader.
private struct AltLevelText: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let text: String
    var body: some View {
        Text(text)
            .font(PrecisionHUD.digits(20)).foregroundStyle(paletteWatch.textPrimary)
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(height: 28)
    }
}

/// The name plate and foot: hold, then drag sideways to move the track; the strip menu.
private struct AltStripHandle: ViewModifier {
    let id: UUID
    @Binding var prompt: MixerStripPrompt?
    @SessionRef private var session: Session
    func body(content: Content) -> some View {
        content
            .trackReorderHandle(id, axis: .horizontal) {
                session.mixerReorderRows(stripLength: Double(AltMixerView.stripWidth))
            }
            .dawContextMenu { MixerStripMenu(channelID: id, prompt: $prompt) }
    }
}

// MARK: - Master and monitor

private struct AltMasterSection: View, Equatable {
    let state: MixerStripState
    /// The Stereo Out's Audio FX slot rows.
    let slotRows: PluginSlotRows
    let monoCheck: Bool
    let meterPoint: MeterPoint
    let live: ChannelLive
    /// Not observed here: only the VUs and ladders redraw with it, never the faders and keys.
    let meter: ChannelMeter
    @PaletteWatch() private var paletteWatch: ColorPalette
    @SessionRef private var session: Session
    @State private var monitor: Double = 0.9
    @State private var dim = false
    @State private var stripPrompt: MixerStripPrompt? = nil

    static let width: CGFloat = 380
    static let minimumHeight: CGFloat = 620

    static func == (a: AltMasterSection, b: AltMasterSection) -> Bool {
        a.state == b.state && a.slotRows == b.slotRows && a.monoCheck == b.monoCheck && a.meterPoint == b.meterPoint
            && a.live === b.live && a.meter === b.meter
    }

    var body: some View {
        VStack(spacing: 12) {
            // L / R arc VUs and the meter point.
            VStack(spacing: 6) {
                AltArcVU(meter: meter, caption: "L").frame(height: 96)
                AltArcVU(meter: meter, caption: "R").frame(height: 96)
                HStack(spacing: 4) {
                    pointKey("PRE", on: meterPoint == .pre) { session.meterPoint = .pre }
                    pointKey("POST", on: meterPoint == .post) { session.meterPoint = .post }
                }
                .padding(.bottom, 4)
            }
            .padding(10)
            .neuInset(paletteWatch.well, corner: 12)
            Rectangle().fill(paletteWatch.divider).frame(height: 1)
            HStack(alignment: .top, spacing: 0) {
                masterColumn
                Rectangle().fill(paletteWatch.divider).frame(width: 1).padding(.vertical, 8)
                monitorColumn
            }
            .frame(maxHeight: .infinity)
        }
        .padding(10)
        .frame(width: AltMasterSection.width)
        .neuRaised(paletteWatch.panel, corner: 12, depth: Neu.panelDepth)
        .mixerStripPrompts($stripPrompt, state: state)
        .onAppear { monitor = session.project.monitorLevel }
    }

    private var masterColumn: some View {
        VStack(spacing: 10) {
            Text("MASTER").font(.system(size: 19, weight: .bold)).foregroundStyle(paletteWatch.textPrimary)
                .frame(height: 30)
                .contentShape(Rectangle())
                .dawContextMenu { MixerStripMenu(channelID: state.id, prompt: $stripPrompt) }
            Button { session.toggleRack(state.id) } label: {
                AltKeyFace(lit: state.rackOpen, width: 76, height: 30, corner: 6) {
                    Text("FX \(state.rackCount)/\(Rack.slotCount)").font(.system(size: 12, weight: .semibold))
                }
            }
            .shellKeyPress()
            .accessibilityLabel("Master FX, \(state.rackCount) of 8")
            // The Stereo Out's Audio FX slots.
            MixerPluginSlots(state: state, rows: slotRows)
                .padding(.horizontal, 6)
            HStack(alignment: .top, spacing: 8) {
                Watching(live) {
                    AltFader(decibels: Binding(get: { live.faderDecibels }, set: { session.setFader(state.id, decibels: $0) }),
                             onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Master") }, name: "Master volume")
                }
                AltSegmentMeter(meter: meter)
            }
            .frame(maxHeight: .infinity)
            Watching(live) { AltLevelText(text: StripLevel.text(live.faderDecibels, signed: true) + " dB") }
        }
        .frame(maxWidth: .infinity)
    }

    /// The monitor level: what you hear, after the master (MONO folds it, DIM drops it 20 dB).
    private var monitorDecibels: Double { monitor <= 0.0001 ? -120 : 20 * log10(monitor) }

    private var monitorColumn: some View {
        VStack(spacing: 10) {
            Text("MON").font(.system(size: 19, weight: .bold)).foregroundStyle(paletteWatch.textPrimary).frame(height: 30)
            HStack(spacing: 8) {
                Button { session.setMonoCheck(!monoCheck) } label: {
                    AltKeyFace(lit: monoCheck, width: 66, height: 30, corner: 6) { Text("MONO").font(.system(size: 12, weight: .semibold)) }
                }
                .shellKeyPress()
                .accessibilityLabel("Mono check")
                .accessibilityValue(monoCheck ? "On" : "Off")
                Button { dim.toggle(); session.setMonitorLevel(dim ? monitor * 0.1 : monitor) } label: {
                    AltKeyFace(lit: dim, width: 56, height: 30, corner: 6) { Text("DIM").font(.system(size: 12, weight: .semibold)) }
                }
                .shellKeyPress()
                .accessibilityLabel("Dim")
                .accessibilityValue(dim ? "On" : "Off")
            }
            HStack(alignment: .top, spacing: 8) {
                AltFader(decibels: Binding(get: { min(0, monitorDecibels) },
                                           set: { db in
                                               monitor = min(1, db <= -119 ? 0 : pow(10, min(0, db) / 20))
                                               session.setMonitorLevel(dim ? monitor * 0.1 : monitor)
                                           }),
                         name: "Monitor level")
                AltSegmentMeter(meter: meter)
            }
            .frame(maxHeight: .infinity)
            AltLevelText(text: monitorDecibels <= -119 ? "-∞ dB" : String(format: "%.1f dB", monitorDecibels + (dim ? -20 : 0)))
        }
        .frame(maxWidth: .infinity)
    }

    private func pointKey(_ t: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.system(size: 16, weight: .medium))
                .foregroundStyle(on ? Color.white : paletteWatch.textPrimary)
                .frame(width: 104, height: 34)
                .neuKey(on: on, fill: paletteWatch.control, onFill: paletteWatch.accent, corner: 7, depth: 2)
                .contentShape(Rectangle())
        }
        .shellKeyPress()
        .accessibilityLabel("Meters \(t.lowercased())-fader")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}
