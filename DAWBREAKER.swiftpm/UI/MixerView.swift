// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - MIXER
//
// The console from the approved mockup (Design/Reference/01-mixer-per-track-rack-drawer.jpg):
// one strip per track with name, RACK n/8, PAN, SEND A/B/C, M/S/R, LED meter and long
// fader; buses after the tracks; the master at the right with two VUs, MONITOR and its
// fader. The rack drawer opens ABOVE the strips; the strips stay pinned to the bottom. Tap a track's name
// for the inspector: input trim, monitor mode, rename, TEST SIGNAL.

struct MixerView: View {
    /// Strips built so far (MixerWarm: every strip exists before it is scrolled to).
    @State private var builtStrips = 0
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    /// Collapses trim → automation mode on every strip so the faders run long (user's call).
    @AppStorage(ConsoleStripView.collapsedKey) private var collapsed = false
    /// The folder bands over the strips (UI/MixerFolderRail.swift): one band's height and the gap under it.
    static let folderLevel: CGFloat = 6
    static let folderGap: CGFloat = 3

    var body: some View {
        // Watching `structureVersion` (via the session) lays out strips again only when a
        // track is added, removed or renamed; fader moves never reach this view.
        let _ = session.structureVersion
        // Every strip gets the same plug-in slot rows (the most any strip needs), so the
        // faders and keys under them line up across the mixer.
        let slotRows = session.pluginSlotRows(for: session.project.tracks.map(\.id) + session.project.buses.map(\.id))
        VStack(spacing: 0) {
            // Tracks and faders only (user): each strip's RACK key docks that track's Efx Rack
            // in the Plug-ins window directly above the Mixer (no floating window).
            HStack(spacing: 8) {
                Text("METERS").font(.system(size: 8, weight: .bold)).foregroundStyle(Hardware.textSecondary)
                SquareSwitch(title: "PRE", isOn: session.meterPoint == .pre, onColor: Hardware.accent, width: 40, height: 18) { session.meterPoint = .pre }
                SquareSwitch(title: "POST", isOn: session.meterPoint == .post, onColor: Hardware.accent, width: 44, height: 18) { session.meterPoint = .post }
                SquareSwitch(title: collapsed ? "▼ CHANNEL" : "▲ COLLAPSE", isOn: collapsed, onColor: Hardware.accent, width: 84, height: 18) {
                    Motion.run(.folder) { collapsed.toggle() }
                }
                Spacer()
                HardwareKey(title: "+ AUX", height: 20, tint: Hardware.capBlue) { session.addSendBus() }
            }
            .padding(.horizontal, 8).frame(height: 24)
            .background(Analog.graphiteDeep)
            // Strips keep their full size, each as wide as an effect slot, and the mixer scrolls:
            // sideways for many tracks, up and down when the dock is shorter than a strip
            // (user's call; replaces the old shrink-to-fit). The master scrolls up and down
            // on its own and stays pinned on the right.
            GeometryReader { geo in
                HStack(alignment: .top, spacing: 0) {
                    // A 2-D ScrollView centres content smaller than itself; the min frame pins
                    // track 1 to the left edge (and the strips to the top) instead (user's call).
                    GeometryReader { viewport in
                        ScrollView([.horizontal, .vertical], showsIndicators: true) {
                            // Every strip is built before it is scrolled to (MixerWarm: the ones on
                            // screen at once, the rest one by one just after the mixer opens), so a
                            // sideways scroll never stops to build one; a very big mixer stays
                            // lazy. Each strip is scaled on its own
                            // (ScaledContent: no measuring pass, so a strip scrolled in is the
                            // right size on its first frame).
                            let k = ConsoleStripView.mixerScale
                            // Track stacks are folders here too (Model/MixerFolders.swift): a closed
                            // folder hides its subtracks' strips, as in the Tracks area.
                            let tracks = session.project.mixerTracks, buses = session.project.buses
                            let entries = tracks.map { MixerEntry(id: $0.id, isBus: false) } + buses.map { MixerEntry(id: $0.id, isBus: true) }
                            let folderRows = session.project.mixerFolderRows
                            let folders = MixerFolders.layout(folderRows)
                            let folderBands: [UUID: [MixerFolderBand]] = folders.bands
                            let folderDepth: Int = folders.depth
                            let eager = MixerWarm.eager(count: entries.count)
                            MixerStripRow(eager: eager, alignment: .bottom, spacing: 3 * k) {
                                ForEach(Array(entries.enumerated()), id: \.element.id) { i, entry in
                                    VStack(spacing: 0) {
                                        // The folder bands over the strip (every strip the same height).
                                        MixerFolderRail(bands: folderBands[entry.id] ?? [], depth: folderDepth, width: ConsoleStripView.naturalWidth * k,
                                                        level: MixerView.folderLevel, gap: MixerView.folderGap, bridge: 1.5 * k)
                                        if !eager || i < builtStrips {
                                            ScaledContent(scale: k) {
                                                ConsoleStripView(channelID: entry.id, slotRows: slotRows)
                                            }
                                        } else {
                                            // Built in a moment (MixerWarm); holds the strip's place until then.
                                            Color.clear.frame(width: ConsoleStripView.naturalWidth * k, height: 1)
                                        }
                                    }
                                    // Hold a track's strip, then drag sideways: it moves (Logic).
                                    .modifier(MixerStripReorder(id: entry.id, on: !entry.isBus, box: session.trackReorder, scale: k))
                                    // A Shift-dragged plug-in or channel strip let go here lands on it.
                                    .trackDropTarget(entry.id, in: session.trackTargets)
                                    // SEND 1 / SEND 2 … aux returns sit after a divider, immediately
                                    // left of the master; NEW TRACK closes the row.
                                    .modifier(MixerRowEdges(scale: k,
                                                            dividerBefore: entry.isBus && i == tracks.count,
                                                            dividerAfter: i == entries.count - 1 && !entry.isBus && !tracks.isEmpty,
                                                            addAfter: i == entries.count - 1))
                                }
                                if entries.isEmpty {
                                    ScaledContent(scale: k) { AddTrackStrip() }
                                }
                            }
                            .padding(6)
                            .frame(minWidth: viewport.size.width, minHeight: viewport.size.height, alignment: .topLeading)
                            .modifier(MixerWarmup(count: entries.count, viewportWidth: viewport.size.width,
                                                  stripWidth: (ConsoleStripView.naturalWidth + 3) * k, built: $builtStrips))
                            // Up / down or left / right, never diagonal: each drag keeps
                            // to the axis it starts on until it and its coast are over.
                            .scrollLockedToOneAxis()
                            // Dragging a strip to the mixer's left / right edge scrolls it.
                            .mixerReorderScrollHost(session.trackReorder, scale: ConsoleStripView.mixerScale)
                        }
                        .scrollHeldDuringTrackReorder(session.trackReorder)
                    }
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(spacing: 0) {
                            // As tall as the strips' folder rail, so the master lines up with them.
                            Color.clear.frame(height: MixerFolderRail.height(depth: MixerFolders.depth(session.project.mixerFolderRows),
                                                                            level: MixerView.folderLevel, gap: MixerView.folderGap))
                            FixedScale(scale: ConsoleStripView.mixerScale) {
                                MasterConsoleStrip(channelID: session.project.master.id)
                            }
                        }
                        .padding(6)
                        .stillWhileKnobsTurn()
                        .reportsScrollMotion()
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Analog.graphiteDeep)
        }
        .onAppear { clock.wake() }
    }
}

// MARK: - A channel strip

struct ChannelStripView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var showInspector = false

    var body: some View {
        let live = session.live(channelID)
        let meter = clock.meter(channelID)
        StripBody(channelID: channelID, live: live, meter: meter, showInspector: $showInspector)
    }
}

private struct StripBody: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    @ObservedObject var live: ChannelLive
    let meter: ChannelMeter   // handed to the meter views only (they watch it)
    @Binding var showInspector: Bool
    @EnvironmentObject var session: Session

    private var isSelected: Bool { session.isTrackSelected(channelID) }
    private var rackOpen: Bool { session.openRackChannelID == channelID }

    private static let panSpec = ParameterSpec(id: "track.pan", label: "PAN", minimum: -1, maximum: 1, defaultValue: 0, unit: .pan)
    private static let sendSpec = ParameterSpec(id: "track.send", label: "SEND", minimum: 0, maximum: 1, defaultValue: 0, unit: .percent)

    var body: some View {
        VStack(spacing: 6) {
            // Name (tap for the inspector)
            Button { showInspector = true } label: {
                Text(live.name)
                    .font(Hardware.label(11))
                    .foregroundStyle(live.testSignalOn ? Hardware.amberInk : Hardware.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity)
                    .frame(height: 20)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showInspector) {
                TrackInspectorView(channelID: channelID)
                    .environmentObject(session)
                    .paletteScene()
            }

            // Green: MIDI FX (before the instrument), shown in Quick Track. Blue: the Efx Rack,
            // Audio FX only (the eight inserts).
            if live.kind == .audio || live.kind == .midi {
                HardwareKey(title: "MIDI FX \(live.midiCount)/\(MidiRack.slotCount)", highlighted: session.midiFXShowing(channelID),
                            width: 100, height: 24, tint: Hardware.capGreen) {
                    session.toggleMidiFX(channelID)
                }
                .accessibilityHint("Shows this track's MIDI effects and instrument in Quick Track")
            } else {
                Spacer().frame(height: 24)
            }
            HardwareKey(title: "EFX RACK \(live.rackCount)/\(Rack.slotCount)", highlighted: rackOpen,
                        width: 100, height: 24, tint: Hardware.capBlue) {
                session.toggleRack(channelID)
            }
            .accessibilityHint("Opens this track's Efx Rack: eight 500-series bays")

            // PAN
            HardwareKnob(
                value: Binding(get: { live.pan }, set: { session.setPan(channelID, $0) }),
                spec: StripBody.panSpec, cap: Hardware.capRed, diameter: 30,
                onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Pan") }
            )

            // SENDS
            if live.kind != .bus {
                VStack(spacing: 1) {
                    EngravedLabel(text: "SEND", size: 7)
                    HStack(spacing: 2) {
                        // The first four aux sends on the strip; all eight are in Plug-ins → Sends.
                        ForEach(0..<min(session.project.buses.count, 4), id: \.self) { i in
                            VStack(spacing: 0) {
                                HardwareKnob(
                                    value: Binding(get: { live.sends.count > i ? live.sends[i] : 0 },
                                                   set: { session.setSend(channelID, index: i, level: $0) }),
                                    spec: StripBody.sendSpec, cap: Hardware.capBlue, diameter: 20, showLabel: false,
                                    onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Send") }
                                )
                                HStack(spacing: 1) {
                                    SendModeButton(channelID: channelID, bus: i, size: 7, hit: 12)
                                    EngravedLabel(text: "\(i + 1)", size: 7)
                                }
                            }
                        }
                    }
                }
            } else {
                Spacer().frame(height: 46)
            }

            // M S R
            HStack(spacing: 3) {
                SquareSwitch(title: "M", isOn: live.mute, onColor: Hardware.capRed) { session.setMute(channelID, !live.mute) }
                SquareSwitch(title: "S", isOn: live.solo, onColor: Hardware.capAmber) { session.setSolo(channelID, !live.solo) }
                if live.kind == .audio || live.kind == .midi {
                    SquareSwitch(title: "R", isOn: live.armed, onColor: Hardware.capRed) { session.setArmed(channelID, !live.armed) }
                } else {
                    SquareSwitch(title: "·", isOn: false, onColor: Hardware.capRed) {}.opacity(0.3).disabled(true)
                }
            }

            // Meter + fader
            HStack(alignment: .top, spacing: 6) {
                LEDMeterView(meter: meter, height: 166, stereo: true)
                    .padding(.top, 2)
                LongFader(
                    decibels: Binding(get: { live.faderDecibels }, set: { session.setFader(channelID, decibels: $0) }),
                    height: 170,
                    onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Fader") }
                )
            }
            EngravedLabel(text: live.faderDecibels <= -119 ? "-inf" : String(format: "%+.1f", live.faderDecibels), size: 8, color: Hardware.textSecondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(width: 122)
        .background(
            PanelBackground(fill: Hardware.strip)
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(isSelected ? Hardware.accent.opacity(0.9) : .clear, lineWidth: 1.5)
                )
        )
        .contentShape(Rectangle())
        .onTapGesture { session.clickStrip(channelID) }   // Shift-click: several tracks
    }
}

// MARK: - Master

struct MasterStripView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var showInspector = false

    var body: some View {
        MasterBody(channelID: channelID, live: session.live(channelID), meter: clock.meter(channelID), showInspector: $showInspector)
    }
}

private struct MasterBody: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    @ObservedObject var live: ChannelLive
    let meter: ChannelMeter   // handed to the meter views only (they watch it)
    @Binding var showInspector: Bool
    @EnvironmentObject var session: Session
    @State private var monitorLevel: Double = 0.9

    private static let monitorSpec = ParameterSpec(id: "master.monitor", label: "MONITOR", minimum: 0, maximum: 1, defaultValue: 0.9, unit: .percent)
    private var rackOpen: Bool { session.openRackChannelID == channelID }

    var body: some View {
        VStack(spacing: 8) {
            Text("MASTER").font(Hardware.label(11)).foregroundStyle(Hardware.textPrimary).frame(height: 20)
            HStack(spacing: 6) {
                VUMeterView(meter: meter, caption: "L").frame(width: 92, height: 62)
                VUMeterView(meter: meter, caption: "R").frame(width: 92, height: 62)
            }
            .padding(.bottom, 10)
            HardwareKey(title: "EFX RACK \(live.rackCount)/\(Rack.slotCount)", highlighted: rackOpen, width: 120, height: 26, tint: Hardware.capBlue) {
                session.toggleRack(channelID)
            }
            HardwareKnob(
                value: Binding(get: { monitorLevel }, set: { monitorLevel = $0; session.setMonitorLevel($0) }),
                spec: MasterBody.monitorSpec, cap: Hardware.capGreen, diameter: 40
            )
            HStack(alignment: .top, spacing: 10) {
                LEDMeterView(meter: meter, height: 150, stereo: true).padding(.top, 2)
                LongFader(
                    decibels: Binding(get: { live.faderDecibels }, set: { session.setFader(channelID, decibels: $0) }),
                    height: 154,
                    onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Master fader") }
                )
            }
            EngravedLabel(text: live.faderDecibels <= -119 ? "-inf" : String(format: "%+.1f", live.faderDecibels), size: 8, color: Hardware.textSecondary)
        }
        .padding(10)
        .frame(width: 220)
        .background(PanelBackground(fill: Hardware.strip))
        .onAppear { monitorLevel = session.project.monitorLevel }
    }
}

// MARK: - Add track

private struct AddTrackStrip: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    var body: some View {
        VStack(spacing: 10) {
            EngravedLabel(text: "NEW TRACK", size: 9)
            HardwareKey(title: "AUDIO", icon: "plus", width: 96) { session.addTrack(kind: .audio) }
            HardwareKey(title: "MIDI", icon: "plus", width: 96) { session.addTrack(kind: .midi) }
            Spacer()
        }
        .padding(10)
        .frame(width: 122)
        .background(PanelBackground(fill: Hardware.panel.opacity(0.6)))
    }
}

// MARK: - Track inspector (tap the name)

struct TrackInspectorView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    @EnvironmentObject var session: Session
    @State private var name = ""
    @State private var toneOn = false
    @State private var toneHz = 220.0
    @State private var toneDB = -18.0

    private static let trimSpec = ParameterSpec(id: "track.trim", label: "INPUT TRIM", minimum: -24, maximum: 24, defaultValue: 0, unit: .decibels)
    private static let hzSpec = ParameterSpec(id: "test.hz", label: "FREQ", minimum: 20, maximum: 20000, defaultValue: 220, unit: .hertz, taper: .logarithmic)
    private static let dbSpec = ParameterSpec(id: "test.level", label: "LEVEL", minimum: -60, maximum: 0, defaultValue: -18, unit: .decibels)

    var body: some View {
        let live = session.live(channelID)
        InspectorBody(channelID: channelID, live: live, name: $name, toneOn: $toneOn, toneHz: $toneHz, toneDB: $toneDB)
            .onAppear {
                if let t = session.project.track(channelID) {
                    name = t.name
                    toneOn = t.testSignal != nil
                    toneHz = t.testSignal?.frequencyHz ?? 220
                    toneDB = t.testSignal?.levelDecibels ?? -18
                }
            }
    }

    private struct InspectorBody: View {
        @PaletteWatch() private var paletteWatch: ColorPalette
        let channelID: UUID
        @ObservedObject var live: ChannelLive
        @Binding var name: String
        @Binding var toneOn: Bool
        @Binding var toneHz: Double
        @Binding var toneDB: Double
        @EnvironmentObject var session: Session

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    EngravedLabel(text: "TRACK", size: 9, color: Hardware.textSecondary)
                    TextField("Name", text: $name, onCommit: { session.rename(channelID, name) })
                        .font(Hardware.readout(14))
                        .foregroundStyle(Hardware.textPrimary)
                        .textFieldStyle(.plain)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.glass))
                }
                HStack(spacing: 18) {
                    HardwareKnob(
                        value: Binding(get: { live.trimDecibels }, set: { session.setTrim(channelID, decibels: $0) }),
                        spec: TrackInspectorView.trimSpec, cap: Hardware.capBlack, diameter: 40,
                        onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Input trim") }
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        EngravedLabel(text: "MONITOR", size: 8)
                        HStack(spacing: 3) {
                            ForEach(MonitorMode.allCases, id: \.self) { mode in
                                SquareSwitch(title: mode.rawValue, isOn: live.monitor == mode, onColor: Hardware.capGreen, width: 40) {
                                    session.setMonitor(channelID, mode)
                                }
                            }
                        }
                        Text("AUTO hears the input while the track is armed; ON always; OFF never. The input plays through the track's plug-ins, sends and fader.")
                            .font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider().background(Hardware.hairline)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        EngravedLabel(text: "TEST SIGNAL", size: 9, color: toneOn ? Hardware.amberInk : Hardware.textPrimary)
                        Spacer()
                        SquareSwitch(title: toneOn ? "ON" : "OFF", isOn: toneOn, onColor: Hardware.capAmber, width: 44) {
                            toneOn.toggle()
                            session.setTestSignal(channelID, toneOn ? TestSignal(frequencyHz: toneHz, levelDecibels: toneDB) : nil)
                        }
                    }
                    Text("A labelled sine for checking the signal path before recording exists. It is not a sound source for your mix and is saved as a test signal, nothing else.")
                        .font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                    HStack(spacing: 18) {
                        HardwareKnob(value: Binding(get: { toneHz }, set: { toneHz = $0; pushTone() }), spec: TrackInspectorView.hzSpec, cap: Hardware.capAmber, diameter: 34,
                                     onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Test signal") })
                        HardwareKnob(value: Binding(get: { toneDB }, set: { toneDB = $0; pushTone() }), spec: TrackInspectorView.dbSpec, cap: Hardware.capAmber, diameter: 34,
                                     onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Test signal") })
                    }
                    .disabled(!toneOn)
                    .opacity(toneOn ? 1 : 0.5)
                }
                if live.kind == .audio || live.kind == .midi {
                    Divider().background(Hardware.hairline)
                    HardwareKey(title: "REMOVE TRACK", icon: "trash") {
                        session.removeTrack(channelID)
                    }
                }
            }
            .padding(16)
            .frame(width: 320)
            .background(Hardware.panel)
        }

        private func pushTone() {
            guard toneOn else { return }
            session.setTestSignalLive(channelID, TestSignal(frequencyHz: toneHz, levelDecibels: toneDB))
        }
    }
}


/// One strip in the mixer's row: a track or an aux return.
private struct MixerEntry { let id: UUID; let isBus: Bool }

/// A track strip slides while a track is dragged sideways; aux returns don't (they aren't in the
/// track order).
private struct MixerStripReorder: ViewModifier {
    let id: UUID
    let on: Bool
    let box: TrackReorderBox
    let scale: CGFloat
    func body(content: Content) -> some View {
        if on { content.trackReorderRow(id, axis: .horizontal, box: box, scale: scale) } else { content }
    }
}

/// The divider before the aux returns and the NEW TRACK strip after the last strip, carried by
/// the strip beside them so they are exactly as tall as it (a lazy row can't stretch a lone
/// divider to its neighbours' height). Same spacing as before: 3 points (scaled) either side.
private struct MixerRowEdges: ViewModifier {
    let scale: CGFloat
    let dividerBefore: Bool
    let dividerAfter: Bool
    let addAfter: Bool

    func body(content: Content) -> some View {
        let gap = 3 * scale
        let addWidth = 122 * scale
        let trailing = (dividerAfter ? gap * 2 : 0) + (addAfter ? gap + addWidth : 0)
        content
            .padding(.leading, dividerBefore ? gap * 2 : 0)
            .padding(.trailing, trailing)
            .overlay(alignment: .leading) {
                if dividerBefore { Rectangle().fill(Hardware.edge).frame(width: gap) }
            }
            .overlay(alignment: .trailing) {
                HStack(spacing: gap) {
                    if dividerAfter { Rectangle().fill(Hardware.edge).frame(width: gap) }
                    if addAfter {
                        ScaledFill(scale: scale) { AddTrackStrip() }
                            .frame(width: addWidth)
                    }
                }
            }
    }
}

/// Draws `content` at its natural (ideal) size times `scale`, and takes that scaled size in
/// layout. A Layout, not a measured @State size, so it is right on the very first frame (a
/// strip a lazy row brings in never jumps) and costs no geometry reader per scroll step.
struct ScaledContent<Content: View>: View {
    let scale: CGFloat
    @ViewBuilder let content: Content
    var body: some View {
        ScaledContentLayout(scale: scale) { content.scaleEffect(scale, anchor: .topLeading) }
    }
}

private struct ScaledContentLayout: Layout {
    let scale: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let s = subviews.first else { return .zero }
        let n = s.sizeThatFits(.unspecified)
        return CGSize(width: n.width * scale, height: n.height * scale)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let s = subviews.first else { return }
        let n = s.sizeThatFits(.unspecified)
        s.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(n))
    }
}

/// Fills whatever it is given, drawing `content` laid out at that size divided by `scale` and
/// scaled up to fit (the NEW TRACK strip, as tall as the strip beside it).
struct ScaledFill<Content: View>: View {
    let scale: CGFloat
    @ViewBuilder let content: Content
    var body: some View {
        ScaledFillLayout(scale: scale) { content.scaleEffect(scale, anchor: .topLeading) }
    }
}

private struct ScaledFillLayout: Layout {
    let scale: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let s = subviews.first, scale > 0 else { return }
        s.place(at: bounds.origin, anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width / scale, height: bounds.height / scale))
    }
}

/// Shows `content` at its natural size, scaled down (never up) to fit `available` height.
/// Layout takes the scaled size, so neighbours and scroll views see the real footprint.
/// Scales its content down (never up) so its full natural height fits `available`: every
/// fader, meter and label stays on screen and keeps animating, just smaller.
/// The natural size is read straight from a GeometryReader (onAppear / onChange). The old
/// preference-key version didn't update inside the mixer's ScrollView, so the size stayed
/// zero, and a zero-size frame pushed the strips down under the bottom toolbar. There's no
/// lower limit now (it used to stop at 40 %, which let tall content spill out).
struct FitToHeight<Content: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let available: CGFloat
    @ViewBuilder let content: Content
    @State private var natural: CGSize = .zero

    static func scale(natural: CGFloat, available: CGFloat) -> CGFloat {
        natural > 0 && available > 0 ? min(1, available / natural) : 1
    }

    var body: some View {
        let scale = Self.scale(natural: natural.height, available: available)
        content
            .fixedSize()
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { natural = g.size }
                    .onChange(of: g.size) { natural = $0 }
            })
            .scaleEffect(scale, anchor: .topLeading)
            // Until it has been measured, don't squeeze it into a zero-size box.
            .frame(width: natural.width > 0 ? natural.width * scale : nil,
                   height: natural.height > 0 ? natural.height * scale : nil, alignment: .topLeading)
    }
}

/// Draws its content at a fixed scale (labels, knobs, faders and meters all grow together)
/// and takes the scaled size in layout, so scroll views scroll the real footprint.
struct FixedScale<Content: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let scale: CGFloat
    @ViewBuilder let content: Content
    @State private var natural: CGSize = .zero

    var body: some View {
        content
            .fixedSize()
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { natural = g.size }
                    .onChange(of: g.size) { natural = $0 }
            })
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: natural.width > 0 ? natural.width * scale : nil,
                   height: natural.height > 0 ? natural.height * scale : nil, alignment: .topLeading)
    }
}

private struct NaturalSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}
