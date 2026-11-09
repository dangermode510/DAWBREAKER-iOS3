// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Alternate theme's mixer (UI/ShellTheme.swift)
//
// Header: Mixer · Tracks / Returns · + Add Track. One rounded strip per channel: the track's
// icon and name on a plate edged in its colour (hold it for the strip menu), the plug-in slots
// (MIDI FX, instrument, Audio FX), Efx Rack (tap: the 500-series bays; hold: Efx Rack / MIDI FX), S1 / S2 sends, pan (a virtual knob), M S, the long fader beside
// a segmented meter with its scale, and the level. The master section on the right: L and R arc
// VUs with PRE / POST, MASTER (fader, meter, level), MON (MONO, DIM, the monitor level).
// Every control writes the same channel state as the Classic strips and the track headers.

struct AltMixerView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    /// Tracks or Returns (the aux buses), kept on this iPad.
    @AppStorage("DAWBREAKER.AltMixerTab.v1") private var tab = "Tracks"
    /// Strips built so far (MixerWarm: every strip exists before it is scrolled to).
    @State private var builtStrips = 0
    /// The Console E channel section shown or folded away on every strip (kept on this iPad).
    @AppStorage(AltStrip.consoleKey) private var consoleOpen = true

    static let stripWidth: CGFloat = 164
    /// The folder bands over the strips (UI/MixerFolderRail.swift): one band's height and the gap under it.
    static let folderLevel: CGFloat = 8
    static let folderGap: CGFloat = 4
    /// The folder rail's height on this tab (Returns has no folders).
    static func folderRailHeight(_ project: Project, returns: Bool) -> CGFloat {
        if returns { return 0 }
        let depth: Int = MixerFolders.depth(project.mixerFolderRows)
        return MixerFolderRail.height(depth: depth, level: folderLevel, gap: folderGap)
    }

    var body: some View {
        let _ = session.structureVersion
        VStack(spacing: 0) {
            header
            GeometryReader { geo in
                HStack(alignment: .top, spacing: 10) {
                    GeometryReader { viewport in
                        ScrollView([.horizontal, .vertical], showsIndicators: true) {
                            // Every strip is built before it is scrolled to (MixerWarm: the ones on
                            // screen at once, the rest one by one just after the mixer opens; each
                            // carries a full Console E section, too much to build mid-scroll).
                            // A very big mixer stays lazy.
                            // Track stacks are folders here too (Model/MixerFolders.swift): a closed
                            // folder hides its subtracks' strips, as in the Tracks area.
                            let returns = tab == "Returns"
                            let channels = returns ? session.project.buses : session.project.mixerTracks
                            // Every strip gets the same plug-in slot rows, so the faders line up.
                            let slotRows = session.pluginSlotRows(for: channels.map(\.id))
                            let slotHeight = CGFloat(PluginSlotMetrics.alternate.totalHeight(slotRows)) + 10
                            let folderRows: [MixerFolderRow] = returns ? [] : session.project.mixerFolderRows
                            let folders = MixerFolders.layout(folderRows)
                            let folderBands: [UUID: [MixerFolderBand]] = folders.bands
                            let folderDepth: Int = folders.depth
                            let railHeight: CGFloat = MixerFolderRail.height(depth: folderDepth, level: AltMixerView.folderLevel, gap: AltMixerView.folderGap)
                            let stripHeight: CGFloat = max(AltStrip.minimumHeight(console: consoleOpen) + slotHeight, viewport.size.height - 12 - railHeight)
                            let eager = MixerWarm.eager(count: channels.count)
                            MixerStripRow(eager: eager, alignment: .top, spacing: 0) {
                                ForEach(Array(channels.enumerated()), id: \.element.id) { i, t in
                                    VStack(spacing: 0) {
                                        // The folder bands over the strip (every strip the same height).
                                        MixerFolderRail(bands: folderBands[t.id] ?? [], depth: folderDepth, width: AltMixerView.stripWidth,
                                                        level: AltMixerView.folderLevel, gap: AltMixerView.folderGap, bridge: 0, inset: 8)
                                        if !eager || i < builtStrips {
                                            AltStrip(channelID: t.id, slotRows: slotRows, live: session.live(t.id), meter: clock.meter(t.id))
                                                .frame(height: stripHeight)
                                        } else {
                                            // Built in a moment (MixerWarm); holds the strip's place until then.
                                            Color.clear.frame(width: AltMixerView.stripWidth, height: stripHeight)
                                        }
                                    }
                                    // A Shift-dragged plug-in or channel strip let go here lands on it.
                                    .trackDropTarget(t.id, in: session.trackTargets)
                                    // Hold a track's name plate, then drag sideways: it moves (Logic).
                                    .trackReorderRow(t.id, axis: .horizontal, box: session.trackReorder)
                                }
                                if channels.isEmpty {
                                    Text(tab == "Returns" ? "No returns yet. + Add Track › Aux Return makes one." : "No tracks yet.")
                                        .font(.system(size: 15)).foregroundStyle(paletteWatch.textSecondary)
                                        .padding(30)
                                }
                            }
                            .padding(6)
                            .frame(minWidth: viewport.size.width, minHeight: viewport.size.height, alignment: .topLeading)
                            .modifier(MixerWarmup(count: channels.count, viewportWidth: viewport.size.width,
                                                  stripWidth: AltMixerView.stripWidth, built: $builtStrips))
                            .scrollLockedToOneAxis()
                            // Dragging a strip to the mixer's left / right edge scrolls it.
                            .mixerReorderScrollHost(session.trackReorder)
                        }
                        .scrollHeldDuringTrackReorder(session.trackReorder)
                        // The soft panel stays put behind the strips, the size of the view, and the
                        // strips scroll across it inside its edge. (Drawn on the scrolled content
                        // it was one soft shape as wide as every strip together, redrawn while
                        // the meters moved.)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous).inset(by: 6))
                        .background(
                            NeuSurface(style: .raised, fill: paletteWatch.panel, corner: 12, depth: Neu.panelDepth)
                                .padding(6)
                        )
                    }
                    ScrollView(.vertical, showsIndicators: true) {
                        let masterRows = AltMasterSection.rows(for: session.project.master)
                        // As tall as the strips' folder rail, so the master lines up with them.
                        let masterRail: CGFloat = AltMixerView.folderRailHeight(session.project, returns: tab == "Returns")
                        VStack(spacing: 0) {
                            Color.clear.frame(height: masterRail)
                            AltMasterSection(channelID: session.project.master.id, slotRows: masterRows, live: session.live(session.project.master.id),
                                             meter: clock.meter(session.project.master.id))
                                .frame(height: max(AltMasterSection.minimumHeight + CGFloat(PluginSlotMetrics.alternate.totalHeight(masterRows)) + 10, geo.size.height - 12 - masterRail))
                        }
                        .padding(6)
                        .stillWhileKnobsTurn()
                        .reportsScrollMotion()
                    }
                    .frame(width: AltMasterSection.width + 12)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
        .background(paletteWatch.canvas)
        .onAppear { clock.wake() }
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

private struct AltStrip: View {
    /// M S I R share the strip's width: 4 × 32 + 3 × 4 = 140 of its 144 pt inside.
    static let keyWidth: CGFloat = 32
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    /// The MIDI FX / instrument / Audio FX slot rows every strip in this mixer shows.
    let slotRows: PluginSlotRows
    @ObservedObject var live: ChannelLive
    /// Not observed here (the Alternate lag, 2026-11-06): the meter ticks every frame, and
    /// observing it rebuilt the whole strip (name plate, sends, every Console E knob) per tick.
    /// Only the meter views that read it observe it (AltSegmentMeter, AltGRMeters).
    let meter: ChannelMeter
    @EnvironmentObject var session: Session
    @State private var stripPrompt: MixerStripPrompt? = nil
    @AppStorage(AltStrip.consoleKey) private var consoleOpen = true

    static let consoleKey = "DAWBREAKER.AltMixerConsoleE.v1"
    /// With the Console E section open the strip is taller and the mixer scrolls up / down.
    static func minimumHeight(console: Bool) -> CGFloat { console ? 1590 : 710 }   // +30: the GR meters
    private var track: Track? { session.project.track(channelID) }
    private var isSelected: Bool { session.isTrackSelected(channelID) }

    var body: some View {
        VStack(spacing: 10) {
            namePlate
            // The clip preview (tap: open it in its editor), as on the Classic strip.
            if live.kind != .bus && track?.stackKind == nil {
                ClipTile(track: track).frame(height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            // Logic's plug-in slots: MIDI FX, the instrument, Audio FX (UI/MixerPluginSlots.swift),
            // then the 500-series Efx Rack key (those bays play after the Audio FX).
            MixerPluginSlots(channelID: channelID, rows: slotRows, theme: .alternate)
            fxKey
            sends
            // CONSOLE E (show / fold the section) and the console ON / OFF key beside it
            // (Model/ChannelConsole.swift): off skips the console's DSP entirely.
            // The section is a folder: it drops down under its key and slides back up into it
            // (UI/Motion.swift); the 10 pt gap rides inside, so closed adds nothing.
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    consoleToggle
                    ConsolePowerKeyAlt(channelID: channelID, width: 46, height: 28)
                }
                .zIndex(1)
                DropDown(open: consoleOpen && track?.stackKind != .folder) {
                    AltConsoleESection(channelID: channelID, live: live, meter: meter)
                        .modifier(ConsoleOffDim(live: session.live(instance: channelID, parameter: ChannelConsole.offID)))
                        .padding(.top, 10)
                }
            }
            Rectangle().fill(paletteWatch.divider).frame(height: 1).padding(.horizontal, 2)
            VStack(spacing: 2) {
                if live.immersivePlaced {
                    ImmersivePuck(channelID: channelID, live: live, size: 46)
                } else {
                    ColorKnob(value: Binding(get: { (live.pan + 1) / 2 }, set: { session.setPan(channelID, $0 * 2 - 1) }),
                              color: paletteWatch.control, size: 46, onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Pan") },
                              name: "Pan", format: { PanReadout.text($0 * 2 - 1) })
                }
                HStack { Text("L"); Spacer(); Text("R") }
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(paletteWatch.textPrimary).frame(width: 96)
            }
            automationMenu
            // M S I R: four equal places on every strip (an empty place where a channel has no I
            // or R), so the keys line up across the mixer.
            HStack(spacing: 4) {
                key("M", on: live.mute, color: Analog.audioBlue, name: "Mute") { session.setMute(channelID, !live.mute) }
                key("S", on: live.solo, color: Analog.vocalAmber, name: "Solo") { session.setSolo(channelID, !live.solo) }
                if live.kind == .audio && track?.stackKind == nil {
                    MonitorKeyAlt(channelID: channelID, live: live, width: AltStrip.keyWidth, height: 36, corner: AltShell.corner, fontSize: 16)
                } else {
                    Color.clear.frame(width: AltStrip.keyWidth, height: 36)
                }
                if live.kind == .audio || live.kind == .midi {
                    key("R", on: live.armed, color: Analog.recordRed, name: "Record arm") { session.select(channelID); session.toggleRecord() }
                } else {
                    Color.clear.frame(width: AltStrip.keyWidth, height: 36)
                }
            }
            HStack(alignment: .top, spacing: 8) {
                AltFader(decibels: Binding(get: { live.faderDecibels }, set: { session.setFader(channelID, decibels: $0) }),
                         onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Volume") }, name: "\(live.name) volume")
                AltSegmentMeter(meter: meter)
            }
            .frame(maxHeight: .infinity)
            Text(live.faderDecibels <= -119 ? "-∞ dB" : String(format: "%.1f dB", live.faderDecibels))
                .font(.system(size: 20, weight: .medium).monospacedDigit()).foregroundStyle(paletteWatch.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(height: 28)
                .contentShape(Rectangle())
                // The foot moves the track too (Logic's name tile is at the bottom).
                .trackReorderHandle(channelID, axis: .horizontal) {
                    session.mixerReorderRows(stripLength: Double(AltMixerView.stripWidth))
                }
                .dawContextMenu { MixerStripMenu(channelID: channelID, prompt: $stripPrompt) }
        }
        .padding(.horizontal, 10).padding(.vertical, 10)
        .frame(width: AltMixerView.stripWidth)
        .overlay(alignment: .trailing) { Rectangle().fill(paletteWatch.divider).frame(width: 1) }
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isSelected ? paletteWatch.accent : Color.clear, lineWidth: 2).padding(1).allowsHitTesting(false))
        .contentShape(Rectangle())
        .onTapGesture { session.clickStrip(channelID) }   // Shift-click: several tracks
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .mixerStripPrompts($stripPrompt, channelID: channelID)
    }

    /// Automation mode (Off / Read / Touch / Latch …), as on the Classic strip.
    @ViewBuilder private var automationMenu: some View {
        if let t = track, live.kind != .master {
            Menu {
                ForEach(AutomationMode.allCases, id: \.self) { m in
                    Button { session.setAutomationMode(channelID, m) } label: {
                        if t.automationMode == m { MenuCheckedLabel(m.rawValue) } else { Text(m.rawValue) }
                    }
                }
            } label: {
                let lit = t.automationMode == .latch || t.automationMode == .read
                AltKeyFace(lit: lit, tint: t.automationMode == .latch ? Analog.recordRed : AltShell.playGreen.darker(0.2), width: 120, height: 30, corner: 6, whiteInk: true) {
                    HStack(spacing: 6) {
                        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").font(.system(size: 11, weight: .semibold))
                        Text(t.automationMode.rawValue).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    }
                }
            }
            .accessibilityLabel("Automation mode, \(t.automationMode.rawValue)")
        }
    }

    /// Shows or folds the Console E channel section on every strip.
    private var consoleToggle: some View {
        Button { Motion.run(.folder) { consoleOpen.toggle() } } label: {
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
            Rectangle().fill(track?.color.color ?? paletteWatch.accent).frame(width: 4)
            // A track stack's main: the folder's disclosure arrow (Model/MixerFolders.swift).
            if let t = track, t.isStackMain {
                MixerFolderArrow(mainID: channelID, collapsed: t.stackCollapsed, size: 15, hit: 44, ink: paletteWatch.textPrimary)
                    .padding(.horizontal, -10)
            }
            Image(systemName: track.map(AltTrackIcon.name) ?? "waveform").font(.system(size: 20, weight: .regular))
            Text(live.name).font(.system(size: 18, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6)
            Spacer(minLength: 0)
        }
        .foregroundStyle(live.testSignalOn ? Hardware.amberInk : paletteWatch.textPrimary)
        .frame(height: 56)
        .neuKey(on: isSelected, fill: paletteWatch.panelRaised, onFill: paletteWatch.control, corner: 8, depth: 2)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        // Touch and hold, then drag sideways to move the track (returns aren't in the track list).
        .trackReorderHandle(channelID, axis: .horizontal) {
            session.mixerReorderRows(stripLength: Double(AltMixerView.stripWidth))
        }
        .dawContextMenu { MixerStripMenu(channelID: channelID, prompt: $stripPrompt) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(live.name)
    }

    /// Efx Rack: tap opens the 500-series bays; hold picks the Efx Rack or MIDI FX in Quick Track
    /// (tracks that take an instrument; MIDI FX never go in the FX rack). The regular Audio FX
    /// and MIDI FX are the slots above it.
    @ViewBuilder private var fxKey: some View {
        if track?.canHostPlugins == false {
            Text("No Plug-ins").font(.system(size: 13)).foregroundStyle(paletteWatch.textSecondary).frame(height: 36)
        } else {
            let open = session.openRackChannelID == channelID
            Menu {
                Button { session.openRack(channelID) } label: { Label("Efx Rack (\(live.rackCount)/\(Rack.slotCount))", systemImage: "dial.medium") }
                if live.kind == .audio || live.kind == .midi {
                    Button { session.showMidiFX(channelID) } label: { Label("MIDI FX (\(live.midiCount)/\(MidiRack.slotCount))", systemImage: "arrow.triangle.branch") }
                }
            } label: {
                AltKeyFace(lit: open, width: 144, height: 36) {
                    Text("Efx Rack \(live.rackCount)/\(Rack.slotCount)").font(.system(size: 15, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                }
            } primaryAction: { session.toggleRack(channelID) }
            .accessibilityLabel("Efx Rack, \(live.rackCount) of 8 modules")
        }
    }

    /// S1 / S2: the first two aux sends (all eight are in Plug-ins › Sends).
    @ViewBuilder private var sends: some View {
        if live.kind != .bus || track?.stackKind == .summing {
            VStack(spacing: 6) {
                ForEach(0..<2, id: \.self) { i in
                    let exists = i < session.project.buses.count
                    HStack(spacing: 8) {
                        Text("S\(i + 1)").font(.system(size: 15, weight: .medium)).foregroundStyle(paletteWatch.textPrimary).frame(width: 26, alignment: .leading)
                        AltHSlider(value: live.sends.count > i ? live.sends[i] : 0,
                                   onChange: { session.setSend(channelID, index: i, level: $0) },
                                   name: "Send \(i + 1)",
                                   onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Send \(i + 1)") })
                            .disabled(!exists)
                            .opacity(exists ? 1 : 0.4)
                        // The send's mode ring: green Post Pan, blue Post Fader, blue with a line
                        // Pre Fader. Tap it for the mode menu.
                        if exists {
                            SendModeButton(channelID: channelID, bus: i, size: 14, hit: 26, dim: (live.sends.count > i ? live.sends[i] : 0) <= 0)
                        } else {
                            Color.clear.frame(width: 26, height: 26)
                        }
                    }
                    .accessibilityHint(exists ? "" : "Add an aux return to use this send")
                }
            }
        } else {
            // A return: where it is fed from, in the sends' space so every strip lines up.
            VStack(spacing: 4) {
                Text("Return").font(.system(size: 13, weight: .semibold)).foregroundStyle(paletteWatch.textSecondary)
                Text("Send \((session.project.buses.firstIndex { $0.id == channelID } ?? 0) + 1)")
                    .font(.system(size: 15, weight: .medium)).foregroundStyle(paletteWatch.textPrimary)
            }
            .frame(height: 62)
        }
    }

    private func key(_ t: String, on: Bool, color: Color, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            AltKeyFace(lit: on, tint: color, width: AltStrip.keyWidth, height: 36, whiteInk: true) {
                Text(t).font(.system(size: 16, weight: .semibold))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(on ? "On" : "Off")
    }
}

// MARK: - Master and monitor

private struct AltMasterSection: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    /// The Stereo Out's Audio FX slot rows.
    let slotRows: PluginSlotRows
    @ObservedObject var live: ChannelLive
    /// Not observed here: only the VUs and ladders redraw with it, never the faders and keys.
    let meter: ChannelMeter
    @EnvironmentObject var session: Session
    @State private var monitor: Double = 0.9
    @State private var dim = false
    @State private var stripPrompt: MixerStripPrompt? = nil

    static let width: CGFloat = 380
    static let minimumHeight: CGFloat = 620
    /// The master takes Audio FX only (no MIDI FX or instrument).
    static func rows(for master: Track) -> PluginSlotRows { PluginSlotRows(midi: nil, audio: master.rack.quickLoaded.count + 1) }

    var body: some View {
        VStack(spacing: 12) {
            // L / R arc VUs and the meter point.
            VStack(spacing: 6) {
                AltArcVU(meter: meter, caption: "L").frame(height: 96)
                AltArcVU(meter: meter, caption: "R").frame(height: 96)
                HStack(spacing: 4) {
                    pointKey("PRE", on: session.meterPoint == .pre) { session.meterPoint = .pre }
                    pointKey("POST", on: session.meterPoint == .post) { session.meterPoint = .post }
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
        .mixerStripPrompts($stripPrompt, channelID: channelID)
        .onAppear { monitor = session.project.monitorLevel }
    }

    private var masterColumn: some View {
        VStack(spacing: 10) {
            Text("MASTER").font(.system(size: 19, weight: .bold)).foregroundStyle(paletteWatch.textPrimary)
                .frame(height: 30)
                .contentShape(Rectangle())
                .dawContextMenu { MixerStripMenu(channelID: channelID, prompt: $stripPrompt) }
            Button { session.toggleRack(channelID) } label: {
                AltKeyFace(lit: session.openRackChannelID == channelID, width: 76, height: 30, corner: 6) {
                    Text("FX \(live.rackCount)/\(Rack.slotCount)").font(.system(size: 12, weight: .semibold))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Master FX, \(live.rackCount) of 8")
            // The Stereo Out's Audio FX slots.
            MixerPluginSlots(channelID: channelID, rows: slotRows, theme: .alternate)
                .padding(.horizontal, 6)
            HStack(alignment: .top, spacing: 8) {
                AltFader(decibels: Binding(get: { live.faderDecibels }, set: { session.setFader(channelID, decibels: $0) }),
                         onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Master") }, name: "Master volume")
                AltSegmentMeter(meter: meter)
            }
            .frame(maxHeight: .infinity)
            Text(live.faderDecibels <= -119 ? "-∞ dB" : String(format: "%+.1f dB", live.faderDecibels))
                .font(.system(size: 20, weight: .medium).monospacedDigit()).foregroundStyle(paletteWatch.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7).frame(height: 28)
        }
        .frame(maxWidth: .infinity)
    }

    /// The monitor level: what you hear, after the master (MONO folds it, DIM drops it 20 dB).
    private var monitorDecibels: Double { monitor <= 0.0001 ? -120 : 20 * log10(monitor) }

    private var monitorColumn: some View {
        VStack(spacing: 10) {
            Text("MON").font(.system(size: 19, weight: .bold)).foregroundStyle(paletteWatch.textPrimary).frame(height: 30)
            HStack(spacing: 8) {
                Button { session.setMonoCheck(!session.monoCheck) } label: {
                    AltKeyFace(lit: session.monoCheck, width: 66, height: 30, corner: 6) { Text("MONO").font(.system(size: 12, weight: .semibold)) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Mono check")
                .accessibilityValue(session.monoCheck ? "On" : "Off")
                Button { dim.toggle(); session.setMonitorLevel(dim ? monitor * 0.1 : monitor) } label: {
                    AltKeyFace(lit: dim, width: 56, height: 30, corner: 6) { Text("DIM").font(.system(size: 12, weight: .semibold)) }
                }
                .buttonStyle(.plain)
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
            Text(monitorDecibels <= -119 ? "-∞ dB" : String(format: "%.1f dB", monitorDecibels + (dim ? -20 : 0)))
                .font(.system(size: 20, weight: .medium).monospacedDigit()).foregroundStyle(paletteWatch.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7).frame(height: 28)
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
        .buttonStyle(.plain)
        .accessibilityLabel("Meters \(t.lowercased())-fader")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}
