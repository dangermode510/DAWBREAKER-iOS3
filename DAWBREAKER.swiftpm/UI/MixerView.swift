// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - MIXER (Classic theme)
//
// The console from the approved mockup (Design/Reference/01-mixer-per-track-rack-drawer.jpg):
// one strip per track (UI/ConsoleStrip.swift), the aux returns after a divider, NEW TRACK closing
// the row, the master on the right in its own up / down scroll. The rack drawer opens ABOVE the
// strips. This view watches the session and builds the mixer's `MixerLayout` (Model/MixerModel.swift);
// each strip redraws only when its own state changes (UI/MixerStripParts.swift).

struct MixerView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    /// The channel section (trim → automation mode) on a strip that was never collapsed or opened
    /// on its own; each strip keeps its own with the song (Track.consoleOpen). The header's
    /// switch sets every strip at once and this default for new tracks.
    @AppStorage(ConsoleStripView.collapsedKey) private var collapsedDefault = false
    /// The folder bands over the strips (UI/MixerFolderRail.swift).
    static let rail = MixerRailStyle(level: 6, gap: 3, bridge: 1.5 * ConsoleStripView.mixerScale)

    var body: some View {
        let layout = session.mixerLayout(.all)
        let k = ConsoleStripView.mixerScale
        let master = session.project.master
        // The header switch reads COLLAPSE while any strip shows its channel section.
        let anyOpen = layout.strips.contains { !collapsed($0) }
        VStack(spacing: 0) {
            // Each strip's RACK key docks that track's Efx Rack in the Plug-ins window above the Mixer.
            HStack(spacing: 8) {
                Text("METERS").font(.system(size: ShellType.floor, weight: .bold)).foregroundStyle(Hardware.textSecondary)
                SquareSwitch(title: "PRE", isOn: session.meterPoint == .pre, onColor: Hardware.accent, width: 40, height: 18) { session.meterPoint = .pre }
                SquareSwitch(title: "POST", isOn: session.meterPoint == .post, onColor: Hardware.accent, width: 44, height: 18) { session.meterPoint = .post }
                SquareSwitch(title: anyOpen ? "▲ COLLAPSE" : "▼ CHANNEL", isOn: !anyOpen, onColor: Hardware.accent, width: 84, height: 18) {
                    setAll(collapsed: anyOpen, layout)
                }
                Spacer()
                HardwareKey(title: "+ AUX", height: 20, tint: Hardware.capBlue) { session.addSendBus() }
            }
            .padding(.horizontal, 8).frame(height: 24)
            .background(Analog.graphiteDeep)
            // Strips keep their full size, each as wide as an effect slot (drawn scaled, ScaledContent:
            // right on its first frame), and the mixer scrolls: sideways for many tracks, up and down
            // when the dock is shorter than a strip. The master scrolls up and down on its own.
            HStack(alignment: .top, spacing: 0) {
                MixerStripScroller(layout: layout, stripWidth: ConsoleStripView.naturalWidth * k, spacing: 3 * k, alignment: .bottom,
                                   rail: MixerView.rail, scale: k,
                                   edges: { i in MixerRowEdges.classic(index: i, layout: layout) }) { s, meter in
                    ScaledContent(scale: k) {
                        ConsoleStripView(state: s, slotRows: layout.slotRows, collapsed: collapsed(s), live: session.live(s.id), meter: meter,
                                         toggleCollapsed: { toggle(s) })
                            .equatable()
                    }
                } empty: {
                    ScaledContent(scale: k) { AddTrackStrip() }
                }
                MixerMasterScroll(railHeight: MixerView.rail.height(depth: layout.depth)) {
                    ScaledContent(scale: k) {
                        MasterConsoleStrip(state: session.mixerStrip(master), slotRows: PluginSlotRows(midi: nil, audio: master.rack.quickLoaded.count + 1),
                                           monoCheck: session.monoCheck, live: session.live(master.id), meter: clock.meter(master.id))
                            .equatable()
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Analog.graphiteDeep)
        }
        .onAppear { clock.wake() }
    }

    private func collapsed(_ s: MixerStripState) -> Bool { s.consoleOpen.map { !$0 } ?? collapsedDefault }

    /// One strip's COLLAPSE / CHANNEL key: that strip only.
    private func toggle(_ s: MixerStripState) {
        let open = collapsed(s)
        Motion.run(.folder) { session.setConsoleOpen(open, tracks: [s.id]) }
    }

    /// The header's switch: every strip at once, and new tracks after it.
    private func setAll(collapsed: Bool, _ layout: MixerLayout) {
        collapsedDefault = collapsed
        Motion.run(.folder) { session.setConsoleOpen(!collapsed, tracks: layout.strips.map(\.id)) }
    }
}

// MARK: - Add track

private struct AddTrackStrip: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @SessionRef private var session: Session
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
                // Knob beside the MONITOR keys when the panel is wide enough, above them when
                // it is narrow (the note wraps under both): the body never lays out wider than
                // the Inspector it sits in.
                VStack(alignment: .leading, spacing: 6) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 18) { trimKnob; monitorKeys }
                        VStack(alignment: .leading, spacing: 10) { trimKnob; monitorKeys }
                    }
                    Text("AUTO hears the input while the track is armed; ON always; OFF never. The input plays through the track's plug-ins, sends and fader.")
                        .font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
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
                        .fixedSize(horizontal: false, vertical: true)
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
            .padding(.horizontal, 12).padding(.vertical, 16)
            // Takes the Inspector's width (no fixed width: a fixed 320 pt body made the whole
            // Inspector lay out wider than its panel, centred and cut off on both sides).
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Hardware.panel)
        }

        private var trimKnob: some View {
            HardwareKnob(
                value: Binding(get: { live.trimDecibels }, set: { session.setTrim(channelID, decibels: $0) }),
                spec: TrackInspectorView.trimSpec, cap: Hardware.capBlack, diameter: 40,
                onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Input trim") }
            )
        }

        private var monitorKeys: some View {
            VStack(alignment: .leading, spacing: 4) {
                EngravedLabel(text: "MONITOR", size: 8)
                HStack(spacing: 3) {
                    ForEach(MonitorMode.allCases, id: \.self) { mode in
                        SquareSwitch(title: mode.rawValue, isOn: live.monitor == mode, onColor: Hardware.capGreen, width: 40) {
                            session.setMonitor(channelID, mode)
                        }
                    }
                }
            }
        }

        private func pushTone() {
            guard toneOn else { return }
            session.setTestSignalLive(channelID, TestSignal(frequencyHz: toneHz, levelDecibels: toneDB))
        }
    }
}


/// The divider before the aux returns and the NEW TRACK strip after the last strip, carried by
/// the strip beside them so they are exactly as tall as it (a lazy row can't stretch a lone
/// divider to its neighbours' height). 3 points (scaled) either side.
struct MixerRowEdges: ViewModifier {
    let scale: CGFloat
    let dividerBefore: Bool
    let dividerAfter: Bool
    let addAfter: Bool

    static let none = MixerRowEdges(scale: 1, dividerBefore: false, dividerAfter: false, addAfter: false)

    /// The Classic row: a divider before the first return and after the last track, NEW TRACK last.
    static func classic(index i: Int, layout: MixerLayout) -> MixerRowEdges {
        let last = i == layout.strips.count - 1
        return MixerRowEdges(scale: ConsoleStripView.mixerScale,
                             dividerBefore: layout.strips[i].isReturn && i == layout.trackCount,
                             dividerAfter: last && !layout.strips[i].isReturn && layout.trackCount > 0,
                             addAfter: last)
    }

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

