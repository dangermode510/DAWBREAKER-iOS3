// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Alternate layout's mixer (Spatial and Precision Dark; UI/ShellTheme.swift)
//
// The root dock bar owns the Mixer title and window controls. The toolbar below contains only
// the Tracks / Returns selector and mixer actions. One rounded strip per channel: the track's
// icon and name on a plate edged in its colour (hold it for the strip menu), the plug-in slots
// (MIDI FX, instrument, Audio FX), Efx Rack (tap: the 500-series bays; hold: Efx Rack / MIDI FX), S1 / S2 sends, pan (a virtual knob), M S, the long fader beside
// a segmented meter with its scale, and the level. The master section on the right: L and R arc
// VUs with PRE / POST, MASTER (fader, meter, level), MON (MONO, DIM, the monitor level).
// Every control writes the same channel state as the track headers and the Fader window.

enum MixerSectionFit {
    static func inlineMinimum(stripWidth: CGFloat, masterWidth: CGFloat, vcaWidth: CGFloat) -> CGFloat {
        // One complete strip with a scrollbar and edge insets, plus adjacent columns and gaps.
        stripWidth + 36 + masterWidth + vcaWidth + (vcaWidth > 0 ? 20 : 10)
    }
}

struct AltMixerView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    /// Tracks or Returns (the aux buses), kept on this iPad.
    @AppStorage("DAWBREAKER.AltMixerTab.v1") private var tab = "Tracks"
    @AppStorage(MIDIPreviewColors.mixerKey) private var multibandMIDI = true
    @AppStorage(MIDIPreviewColors.mixerAudioKey) private var multibandAudio = true
    @State private var swipeTargets = MixerSwipeTargets()
    private enum CompactPage: Equatable { case strips, vcas, master }
    @State private var compactPage: CompactPage = .strips
    static let stripWidth: CGFloat = MixerStripMetrics.width
    /// The folder bands over the strips (UI/MixerFolderRail.swift).
    static let rail = MixerRailStyle(level: 8, gap: 4, bridge: 0, inset: 8)

    var body: some View {
        let _ = LagFinder.hit(.mixer)
        // Track stacks are folders here too (Model/MixerFolders.swift): a closed folder hides its
        // subtracks' strips, as in the Tracks area. Returns has no folders.
        let returns = tab == "Returns"
        let layout = session.mixerLayout(returns ? .returns : .tracks)
        let _ = swipeTargets.configure(ids: layout.strips.map(\.id), width: Self.stripWidth, spacing: 0)
        let railHeight = AltMixerView.rail.height(depth: layout.depth)
        let master = session.project.master
        let masterRows = PluginSlotRows(midi: nil, audio: master.rack.quickLoaded.count + 1)
        let vcas: [MixGroup] = returns ? [] : session.project.mixGroups.filter(\.vca)
        let masterWidth = AltMasterSection.width + 12 + ShownScrollBar.room
        let vcaWidth = vcas.isEmpty ? 0 : MixerVCAStrips.width(count: vcas.count) + 12 + ShownScrollBar.room
        GeometryReader { viewport in
            // A pinned master (plus VCAs) must not consume the entire strip viewport.
            // Use one explicit page on narrow hosts instead of squeezing strips or clipping VUs.
            let paged = viewport.size.width < MixerSectionFit.inlineMinimum(stripWidth: Self.stripWidth, masterWidth: masterWidth, vcaWidth: vcaWidth)
            let activePage: CompactPage = compactPage == .vcas && vcas.isEmpty ? .strips : compactPage
            VStack(spacing: 0) {
                if paged || viewport.size.width < 880 {
                    compactHeader(width: viewport.size.width, paged: paged, active: activePage, hasVCAs: !vcas.isEmpty)
                } else {
                    header
                }
                GeometryReader { geo in
                    let slotHeight = CGFloat(PluginSlotMetrics.standard.totalHeight(layout.slotRows)) + 10
                    let stripHeight = max(AltStrip.minimumHeight + slotHeight, geo.size.height - 12 - railHeight - ShownScrollBar.room)
                    let masterHeight = max(AltMasterSection.minimumHeight + CGFloat(PluginSlotMetrics.standard.totalHeight(masterRows)) + 10,
                                           geo.size.height - 12 - railHeight - ShownScrollBar.room)
                    HStack(alignment: .top, spacing: 10) {
                        if !paged || activePage == .strips {
                            MixerStripScroller(layout: layout, stripWidth: AltMixerView.stripWidth, spacing: 0, alignment: .top,
                                               rail: AltMixerView.rail, placeholderHeight: stripHeight) { s, meter in
                                AltStrip(state: s, slotRows: layout.slotRows, hasClipRow: layout.hasClipRow, live: session.live(s.id), meter: meter,
                                         swipeTargets: swipeTargets)
                                    .equatable()
                                    .frame(height: stripHeight)
                            } empty: {
                                Text(returns ? "No returns yet. + Add Track › Aux Return makes one." : "No tracks yet.")
                                    .font(.system(size: 15)).foregroundStyle(paletteWatch.textSecondary)
                                    .padding(30)
                            }
                            // The panel stays put behind the scrollable, independently built strips.
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous).inset(by: 6))
                            .background(
                                NeuSurface(style: .raised, fill: paletteWatch.panel, corner: 12, depth: Neu.panelDepth)
                                    .padding(6)
                            )
                        }
                        if !vcas.isEmpty && (!paged || activePage == .vcas) {
                            let columnWidth = paged ? min(vcaWidth, max(0, geo.size.width)) : vcaWidth
                            MixerMasterScroll(railHeight: railHeight) {
                                MixerVCAStrips(groups: vcas, height: stripHeight,
                                               availableWidth: max(0, columnWidth - 12 - ShownScrollBar.room))
                            }
                            .frame(width: columnWidth)
                        }
                        if !paged || activePage == .master {
                            if paged && geo.size.width < masterWidth {
                                // Preserve the calibrated master/VU artwork; pan its column rather
                                // than scaling the controls until they're too small to use.
                                ScrollView(.horizontal, showsIndicators: true) {
                                    masterSection(master: master, rows: masterRows, railHeight: railHeight, height: masterHeight)
                                        .frame(width: masterWidth, height: geo.size.height)
                                }
                            } else {
                                masterSection(master: master, rows: masterRows, railHeight: railHeight, height: masterHeight)
                                    .frame(width: masterWidth)
                            }
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                }
            }
        }
        // The root mixer dock paints one MenuGlass under this view and its drag bar.
        .onAppear { clock.wake() }
    }

    private func masterSection(master: Track, rows: PluginSlotRows, railHeight: CGFloat, height: CGFloat) -> some View {
        MixerMasterScroll(railHeight: railHeight) {
            AltMasterSection(state: session.mixerStrip(master), slotRows: rows, monoCheck: session.monoCheck,
                             meterPoint: session.meterPoint, live: session.live(master.id), meter: clock.meter(master.id))
                .equatable()
                .frame(height: height)
        }
    }

    private func compactHeader(width: CGFloat, paged: Bool, active: CompactPage, hasVCAs: Bool) -> some View {
        let current = paged && active == .master ? "Master" : (paged && active == .vcas ? "VCAs" : tab)
        let symbol = current == "Master" ? "speaker.wave.2" : (current == "Returns" ? "arrow.triangle.branch" : "slider.horizontal.3")
        return HStack(spacing: 4) {
            // This page picker and Add remain pinned. All other existing toolbar actions may
            // scroll sideways; they never push either of the primary keys beyond the viewport.
            Menu {
                Button { tab = "Tracks"; compactPage = .strips } label: {
                    Label("Tracks", systemImage: current == "Tracks" ? "checkmark" : "slider.horizontal.3")
                }
                Button { tab = "Returns"; compactPage = .strips } label: {
                    Label("Returns", systemImage: current == "Returns" ? "checkmark" : "arrow.triangle.branch")
                }
                if paged {
                    if hasVCAs {
                        Button { compactPage = .vcas } label: {
                            Label("VCAs", systemImage: current == "VCAs" ? "checkmark" : "slider.horizontal.3")
                        }
                    }
                    Button { compactPage = .master } label: {
                        Label("Master", systemImage: current == "Master" ? "checkmark" : "speaker.wave.2")
                    }
                }
            } label: {
                AltKeyFace(lit: true, width: width < 340 ? 44 : nil, height: 44) {
                    HStack(spacing: 4) {
                        Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                        if width >= 340 { Text(current).font(.system(size: ShellType.body, weight: .medium)) }
                    }
                }
            }
            .accessibilityLabel("Mixer section")
            .accessibilityValue(current)
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 8) {
                    HelpButton(window: "Mixer")
                    MixGroupsKey()
                    MixSnapshotsMenu()
                    previewMenu
                }
                .padding(.horizontal, 4)
            }
            addTrackMenu(compact: true)
        }
        .padding(.horizontal, 6)
        .frame(height: 58)
    }

    private var previewMenu: some View {
        Menu {
            Toggle("Multiband MIDI Previews", isOn: $multibandMIDI)
            Toggle("Multiband Audio Previews", isOn: $multibandAudio)
        } label: {
            AltKeyFace(height: 40) {
                Image(systemName: "paintpalette")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle((multibandMIDI || multibandAudio) ? Hardware.accent : Hardware.textSecondary)
            }
        }
        .accessibilityLabel("Mixer clip preview options")
    }

    private func addTrackMenu(compact: Bool = false) -> some View {
        Menu {
            Button { session.addTrack(kind: .audio); if compact { tab = "Tracks" }; compactPage = .strips } label: { Label("Audio Track", systemImage: "waveform") }
            Button { session.addTrack(kind: .midi); if compact { tab = "Tracks" }; compactPage = .strips } label: { Label("MIDI Track", systemImage: "pianokeys") }
            Button { session.addSendBus(); tab = "Returns"; compactPage = .strips } label: { Label("Aux Return", systemImage: "arrow.triangle.branch") }
        } label: {
            AltKeyFace(width: compact ? 44 : nil, height: compact ? 44 : 40) {
                HStack(spacing: 8) {
                    Image(systemName: "plus").font(.system(size: 17, weight: .medium))
                    if !compact { Text("Add Track").font(.system(size: 16, weight: .medium)) }
                }
            }
        }
        .accessibilityLabel("Add Track")
    }

    /// Only actions here: RootView's DockDragBar already names this window and owns
    /// resize, maximize and close. Don't repeat its title (or its separator) here.
    private var header: some View {
        HStack(spacing: 14) {
            AltSegmented(options: ["Tracks", "Returns"], selected: tab, segmentWidth: 124, height: 38) { tab = $0 }
            Spacer()
            HelpButton(window: "Mixer")
            // Mixer groups (links and VCA faders) and saved mixes (Model/MixGroups.swift).
            MixGroupsKey()
            MixSnapshotsMenu()
            previewMenu
            addTrackMenu()
        }
        .padding(.horizontal, 16)
        .frame(height: 58)
    }
}

// MARK: - A strip

private struct AltStrip: View, Equatable {
    /// Four controls fit the compact strip without widening its layout.
    static let keyWidth: CGFloat = 23
    static let keyHeight: CGFloat = 36
    static let keyTouchHeight: CGFloat = 44
    // The touch width fills one fourth of the inset strip, never a neighbouring switch.
    static var keyTouchWidth: CGFloat { MixerStripMetrics.switchTouchWidth }
    static let minimumHeight: CGFloat = 678
    let state: MixerStripState
    /// The MIDI FX / instrument / Audio FX slot rows every strip in this mixer shows.
    let slotRows: PluginSlotRows
    let hasClipRow: Bool
    /// Handed to the leaves only: the fader, pan, sends and readouts watch it.
    let live: ChannelLive
    /// Not observed here: the meter ticks every frame; only AltSegmentMeter watches it.
    let meter: ChannelMeter
    let swipeTargets: MixerSwipeTargets
    @PaletteWatch() private var paletteWatch: ColorPalette
    @SessionRef private var session: Session
    @State private var stripPrompt: MixerStripPrompt? = nil

    static func == (a: AltStrip, b: AltStrip) -> Bool {
        a.state == b.state && a.slotRows == b.slotRows && a.hasClipRow == b.hasClipRow && a.live === b.live && a.meter === b.meter
            && a.swipeTargets === b.swipeTargets
    }

    private var id: UUID { state.id }

    var body: some View {
        let _ = LagFinder.hit(.mixerStrip)
        VStack(spacing: 10) {
            namePlate
            // The clip preview (tap: open it in its editor).
            if hasClipRow {
                if state.hasClipTile {
                    ClipTile(trackID: id, kind: state.kind, color: state.color, clip: state.clip,
                             armedAudio: state.armed && state.kind == .audio,
                             midiPlaybackSpans: state.midiPlaybackSpans, midiPlaybackEnabled: state.midiPlaybackEnabled)
                        .frame(height: MixerStripMetrics.clipHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    // Auxes and stack mains have no clips; do not shift their controls up.
                    Color.clear.frame(height: MixerStripMetrics.clipHeight)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            // The plug-in slots: MIDI FX, the instrument, Audio FX (UI/MixerPluginSlots.swift),
            // then the 500-series Efx Rack key (those bays play after the Audio FX).
            MixerPluginSlots(state: state, rows: slotRows)
                .disabled(state.trackOff)
            sends
            Rectangle().fill(paletteWatch.divider).frame(height: 1).padding(.horizontal, 2)
            Watching(live) {
                VStack(spacing: 2) {
                    Group {
                        if live.immersivePlaced {
                            ImmersivePuck(channelID: id, live: live, size: 46)
                        } else if live.panMode == .stereoPan {
                            FaderStereoPan(
                                pan: Binding(get: { live.pan }, set: { session.setPan(id, $0) }),
                                width: Binding(get: { live.stereoWidth }, set: { session.setStereoWidth(id, $0) }),
                                showsReadout: false,
                                modulation: FaceModulation(session: session, channel: id, target: .pan),
                                onBegin: { session.beginGesture() },
                                onEnd: { session.endGesture(label: "Stereo Pan") }
                            )
                            .id(id)
                        } else {
                            ColorKnob(value: Binding(get: { (live.pan + 1) / 2 }, set: { session.setPan(id, $0 * 2 - 1) }),
                                      color: paletteWatch.control, size: CGFloat(HeaderMixKnobFit.standard), onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Pan") },
                                      name: "Pan", format: { PanReadout.text($0 * 2 - 1) })
                                // Modulation (UI/ModulationRing.swift): the ring, the Modulate menu, dropped modulators.
                                .overlay { ModulationRing(session: session, channel: id, target: .pan, diameter: CGFloat(HeaderMixKnobFit.standard), tint: paletteWatch.accent) }
                                .modifier(KnobModulation(modulation: FaceModulation(session: session, channel: id, target: .pan)))
                        }
                    }
                    .frame(height: MixerStripMetrics.panHeight)
                    HStack {
                        if live.panMode == .stereoPan && !live.immersivePlaced {
                            Text(PanReadout.text(live.pan))
                            Spacer(minLength: 4)
                            Text("\(Int((FaderStereoPanArc.clampedWidth(live.stereoWidth) * 100).rounded()))%")
                        } else {
                            Text("L")
                            Spacer()
                            Text("R")
                        }
                    }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(paletteWatch.textPrimary)
                    .lineLimit(1).frame(width: 96)
                    .accessibilityHidden(true) // the panner itself exposes both adjustable values
                }
            }
            automationMenu
            // M S I R: four equal places on every strip (an empty place where a channel has no I
            // or R), so the keys line up across the mixer.
            HStack(spacing: 0) {
                key("M", on: state.mute, color: Analog.audioBlue, name: "Mute",
                    implicitMute: state.implicitMute && !state.mute) {
                    if session.switchTapAllowed(id, kind: .mute) { session.setMute(id, !state.mute) }
                }
                    .mixerSwitchSwipe(.mute, channel: id, targets: swipeTargets)
                    .momentaryHold(.mute, channel: id)
                key("S", on: state.solo, color: Analog.vocalAmber, name: "Solo",
                    soloSafe: state.soloSafe) {
                    if session.switchTapAllowed(id, kind: .solo) { session.pressSolo(id) }
                }
                    .mixerSwitchSwipe(.solo, channel: id, targets: swipeTargets)
                    .momentaryHold(.solo, channel: id)
                if state.hasMonitorKey {
                    MonitorKeyAlt(channelID: id, name: state.name, state: state.monitorKey, hold: state.monitorHold,
                                  width: AltStrip.keyWidth, height: AltStrip.keyHeight,
                                  corner: AltShell.corner, fontSize: 16,
                                  touchHeight: AltStrip.keyTouchHeight, touchWidth: AltStrip.keyTouchWidth)
                        .frame(width: AltStrip.keyTouchWidth, height: AltStrip.keyTouchHeight)
                } else {
                    Color.clear.frame(width: AltStrip.keyTouchWidth, height: AltStrip.keyTouchHeight)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                if state.hasRecordKey {
                    key("R", on: state.armed, color: Analog.recordRed, name: "Record arm") {
                        if session.switchTapAllowed(id, kind: .arm) { session.select(id); session.toggleRecord() }
                    }
                        .mixerSwitchSwipe(.arm, channel: id, targets: swipeTargets)
                } else {
                    Color.clear.frame(width: AltStrip.keyTouchWidth, height: AltStrip.keyTouchHeight)
                        .allowsHitTesting(false).accessibilityHidden(true)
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
        .padding(.horizontal, MixerStripMetrics.sideInset).padding(.vertical, 10)
        .frame(width: AltMixerView.stripWidth)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.045)))
        .overlay(alignment: .trailing) { Rectangle().fill(paletteWatch.divider).frame(width: 1) }
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(FocusInk.edge(selected: state.selected, focused: state.focused, accent: paletteWatch.accent), lineWidth: 2).padding(1).allowsHitTesting(false))
        // A bounced source stays visible for later reactivation, but every
        // control on its strip (MIDI FX, Audio FX and rack included)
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
                MixerAutomationFace(mode: mode, stripWidth: AltMixerView.stripWidth,
                                    inset: MixerStripMetrics.sideInset)
            }
            .accessibilityLabel("Automation mode, \(mode.rawValue)")
        }
    }

    /// Icon and name on a plate with the track's colour down its leading edge.
    private var namePlate: some View {
        HStack(spacing: 10) {
            Rectangle().fill(state.color.color).frame(width: 4)
            // A track stack's main: the folder's fold key glyph (Model/MixerFolders.swift).
            if state.isStackMain {
                MixerFolderArrow(mainID: id, collapsed: state.stackCollapsed, size: 16, hit: 44, ink: paletteWatch.textPrimary)
                    .padding(.horizontal, -10)
            }
            Image(systemName: state.icon).font(.system(size: 20, weight: .regular))
            VStack(alignment: .leading, spacing: 1) {
                Text(state.name).font(.system(size: 18, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6)
                // The mixer group, in its colour (a fixed line, so every strip's name sits alike).
                Text(state.group.isEmpty ? " " : state.group.uppercased())
                    .font(.system(size: 10, weight: .semibold)).kerning(0.8).lineLimit(1)
                    .foregroundStyle(state.groupColor?.color ?? paletteWatch.textSecondary)
            }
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
        .accessibilityLabel(state.group.isEmpty ? state.name : "\(state.name), group \(state.group)")
    }

    /// The first two send slots, each to any aux (every send is in Quick Track and Plug-ins › Sends).
    @ViewBuilder private var sends: some View {
        if state.hasSends {
            VStack(spacing: MixerStripMetrics.sendGap) {
                ForEach(0..<MixerSend.rows, id: \.self) { (i: Int) in
                    sendRow(i).frame(height: MixerStripMetrics.sendHeight)
                }
            }
            .frame(height: MixerStripMetrics.sendSectionHeight)
        } else {
            // No sends: reserve exactly the same height as two populated rows.
            Color.clear.frame(height: MixerStripMetrics.sendSectionHeight)
                .allowsHitTesting(false).accessibilityHidden(true)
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
                        .lineLimit(1).minimumScaleFactor(0.6).frame(width: 28, alignment: .leading)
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
                .frame(height: MixerStripMetrics.sendHeight)
                .contentShape(Rectangle())
            }
        }
    }

    private func key(_ t: String, on: Bool, color: Color, name: String,
                     implicitMute: Bool = false, soloSafe: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            AltKeyFace(lit: on, tint: color, width: AltStrip.keyWidth, height: AltStrip.keyHeight, whiteInk: true) {
                Text(t).font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(on ? SwitchInk.on(color) : paletteWatch.textPrimary)
            }
            // Keep lamp artwork at its original dimensions; fill only the allocated cell.
            .implicitMute(implicitMute, color: color, corner: AltShell.corner)
            .soloSafeMark(soloSafe, color: paletteWatch.textPrimary)
            .frame(width: AltStrip.keyTouchWidth, height: AltStrip.keyTouchHeight)
            .contentShape(Rectangle())
        }
        .shellKeyPress()
        .accessibilityLabel("\(name), \(state.name)")
        .accessibilityValue(implicitMute ? "Silenced by solo" : (on ? "On" : "Off"))
        .accessibilityHint(soloSafe ? "Solo Safe" : "")
    }
}

/// Shared compact automation label for track, return and VCA strips.
struct MixerAutomationFace: View {
    let mode: AutomationMode
    let stripWidth: CGFloat
    let inset: CGFloat

    var body: some View {
        let width = MixerStripMetrics.automationWidth(stripWidth: stripWidth, inset: inset)
        AltKeyFace(lit: mode != .off, tint: mode.records ? Analog.recordRed : AltShell.playGreen.darker(0.2),
                   width: width, height: MixerStripMetrics.automationHeight, corner: 6, whiteInk: true) {
            HStack(spacing: 4) {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                    .font(.system(size: 10, weight: .semibold))
                Text(mode.rawValue)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.75)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .padding(.horizontal, 5)
        }
        // Keep the usual menu hit area without extending into neighboring strips.
        .frame(width: width, height: 30)
        .contentShape(Rectangle())
    }
}

/// The level under an Alternate fader.
private struct AltLevelText: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let text: String
    var body: some View {
        Text(text)
            .font(PrecisionHUD.digits(10)).foregroundStyle(paletteWatch.textPrimary)
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(height: 14)
            // Reclaim the readout's unused spacing for the flexible fader and meter above.
            .padding(.top, -4)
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
    @State private var showSpaces = false
    @ObservedObject private var spacesSettings = AppSettings.shared
    @State private var stripPrompt: MixerStripPrompt? = nil

    static let width: CGFloat = 380
    static let vuHeight: CGFloat = 96 * 1.2
    static let minimumHeight: CGFloat = 620 + 2 * (vuHeight - 96)

    static func == (a: AltMasterSection, b: AltMasterSection) -> Bool {
        a.state == b.state && a.slotRows == b.slotRows && a.monoCheck == b.monoCheck && a.meterPoint == b.meterPoint
            && a.live === b.live && a.meter === b.meter
    }

    var body: some View {
        VStack(spacing: 12) {
            // L / R arc VUs and the meter point.
            VStack(spacing: 6) {
                AltArcVU(meter: meter, caption: "L").frame(height: Self.vuHeight)
                AltArcVU(meter: meter, caption: "R").frame(height: Self.vuHeight)
                HStack(spacing: 4) {
                    pointKey("PRE", on: meterPoint == .pre) { session.meterPoint = .pre }
                    pointKey("POST", on: meterPoint == .post) { session.meterPoint = .post }
                }
                .padding(.bottom, 4)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(paletteWatch.panel.opacity(paletteWatch.spatial ? SpatialLook.plateOpacity(paletteWatch) : 1)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(paletteWatch.divider, lineWidth: 1).allowsHitTesting(false))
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
            Button {
                if let instanceID = session.masterSpacesInstanceID { session.openPluginWindow(instanceID) }
                else { showSpaces = true }
            } label: {
                AltKeyFace(lit: session.masterSpacesInstanceID != nil || spacesSettings.spaces.enabled, width: 130, height: 30, corner: 6) {
                    Text("SPACES").font(.system(size: 12, weight: .semibold))
                }
            }
            .shellKeyPress()
            .accessibilityLabel("Open Spaces monitoring")
            .sheet(isPresented: $showSpaces) { SpacesPanel().environmentObject(session) }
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
