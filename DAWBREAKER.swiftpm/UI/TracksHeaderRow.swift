// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Track header

struct TrackHeaderRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let index: Int
    @ObservedObject var live: ChannelLive
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    /// Expanded (≥ 300 pt) is the platinum channel header; narrower is the compact header.
    private var expanded: Bool { session.headerWidth >= 300 }

    var body: some View {
        let selected = session.isTrackSelected(track.id)
        let focused = session.isTrackFocused(track.id)
        HStack(spacing: 0) {
            // Inside a stack: a bracket in each stack's colour, outermost first (indent).
            ForEach(Array(stackBrackets.enumerated()), id: \.offset) { _, color in
                Rectangle().fill(color.color).frame(width: 6)
                    .overlay(alignment: .trailing) { Rectangle().fill(Hardware.shade(0.35)).frame(width: 1) }
            }
            // Number column in the track colour.
            ZStack(alignment: .topLeading) {
                track.color.color
                Text("\(index + 1)").font(.system(size: 18, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 2)   // 1,000 tracks: four digits shrink, never wrap
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: expanded && !ShellTheme.isAlternate ? 46 : 0)
            .clipped()
            if ShellTheme.isAlternate { altBody(selected: selected, focused: focused) } else if expanded { expandedBody } else { compactBody }
        }
        // The focused track's edge is full accent, the other selected tracks' a dimmer one.
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(ShellTheme.isAlternate ? Color.clear : FocusInk.edge(selected: selected, focused: focused, accent: Hardware.accent), lineWidth: 2))
        .contentShape(Rectangle())
        // Tap: this track; Shift-tap: a range of tracks, or a selected one out (TrackSelection).
        .onTapGesture { session.tapTrackHeader(track.id) }
        // Two-finger tap, right-click or two-finger trackpad click: the track menu, on every
        // selected track. One finger held on a header never opens it.
        .dawContextMenu { TrackMenu(track: track) }
    }

    // MARK: Expanded: name, M S R, input, horizontal fader with scale, pan, meter, RACK n/8

    private var expandedBody: some View {
        ZStack(alignment: .leading) {
            DAWPlatinumPlate(corner: 0)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        if showsPower { powerLight(22) }
                        TrackIconMenu(track: track) {
                            Image(systemName: trackIcon).font(.system(size: 13, weight: .bold)).foregroundStyle(track.color.color).opacity(dim)
                        }
                        Text(live.name).font(.system(size: 15, weight: .bold)).foregroundStyle(Analog.engraving).lineLimit(1).minimumScaleFactor(0.7).opacity(dim)
                    }
                    HStack(spacing: 4) {
                        if session.headerButtons.contains(.mute) { key("M", live.mute, Analog.audioBlue) { session.setMute(track.id, !live.mute) } }
                        if session.headerButtons.contains(.solo) { key("S", live.solo, Analog.vocalAmber) { session.setSolo(track.id, !live.solo) } }
                        if track.kind == .audio && session.headerButtons.contains(.input) {
                            MonitorKeyClassic(channelID: track.id, name: track.name, state: session.monitorKeyState(track), hold: session.monitorHold, width: 32, height: 28)
                        }
                        if (track.kind == .audio || track.kind == .midi) && session.headerButtons.contains(.record) {
                            Button { session.select(track.id); session.toggleRecord() } label: {
                                IlluminatedKey(title: "R", lit: live.armed || (track.kind == .midi && session.recordArmed && session.selectedChannelID == track.id),
                                               litColor: Analog.recordRed, width: 32, height: 28)
                                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Analog.recordRed.opacity(0.8), lineWidth: 1.5))
                            }.buttonStyle(.plain)
                        }
                        if track.stackKind == .summing && session.headerButtons.contains(.record) { stackArmKey(w: 32, h: 28) }
                        if (track.kind == .audio || track.kind == .midi) && session.headerButtons.contains(.freeze) {
                            freezeKey(w: 32, h: 28)
                        }
                    }
                    .opacity(dim)
                    Group { expandedSourceLabel }.opacity(dim)
                }
                .frame(width: 110, alignment: .leading)
                expandedMix
                if track.isStackMain { stackChevron }
            }
            .padding(.horizontal, 12)
            // The name and every key stay pinned to the left edge whatever the width (user's call).
            .frame(maxWidth: .infinity, alignment: .leading)
            // Shorter tracks: the controls shrink to fit the row, so every header resizes with its lane.
            .fitRowHeight(84)
        }
        .clipped().contentShape(Rectangle())
    }

    /// Expanded: the input menu (audio), the stack kind (a stack's main) or the instrument name.
    @ViewBuilder private var expandedSourceLabel: some View {
            if track.kind == .audio {
                Menu {
                    // Input monitoring (Model/InputMonitoring.swift): AUTO = while armed.
                    ForEach(MonitorMode.allCases, id: \.self) { mode in
                        Button { session.setMonitor(track.id, mode) } label: {
                            MenuCheckedRowLabel(checked: live.monitor == mode) { Text("Input Monitoring \(mode.title)") }
                        }
                    }
                } label: {
                    HStack { Text("IN \(index + 1)").font(.system(size: 11, weight: .semibold)); Spacer(); Image(systemName: "arrowtriangle.down.fill").font(.system(size: 7)) }
                        .foregroundStyle(Hardware.textPrimary).padding(.horizontal, 8).frame(width: 104, height: 22)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.panel))
                        // 44 pt of touch over a 22 pt drawn menu; the layout keeps 22 pt.
                        .padding(.vertical, 11).contentShape(Rectangle()).padding(.vertical, -11)
                }
            } else if let kind = track.stackKind {
                Text(kind.title.uppercased()).font(.system(size: 9, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                    .padding(.horizontal, 8).frame(width: 104, height: 22, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.panel))
            } else {
                // A long instrument name takes two lines (and shrinks a little) rather than being cut.
                Text(live.instrumentName ?? "NO INSTRUMENT").font(.system(size: 9, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                    .lineLimit(2).minimumScaleFactor(0.85).lineSpacing(-1)
                    .padding(.horizontal, 8).frame(width: 104, height: 22, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.panel))
            }
    }

    /// Expanded: fader with scale, pan, meter and RACK n/8 (dimmed while the track is off).
    @ViewBuilder private var expandedMix: some View {
        // Horizontal fader with scale
        VStack(spacing: 2) {
            HStack { Text("-∞"); Spacer(); Text("-12"); Spacer(); Text("0"); Spacer(); Text("+12") }
                .font(.system(size: 8, weight: .medium)).foregroundStyle(Analog.engraving)
            HorizontalFader(decibels: Binding(get: { live.faderDecibels }, set: { session.setFader(track.id, decibels: $0) }),
                            onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Volume") })
                .frame(height: 30)
        }
        .frame(minWidth: 90, maxWidth: 150)
        .opacity(dim)
        // Pan knob in the track colour
        VStack(spacing: 0) {
            PanValueText(pan: live.pan, size: 8)
            ColorKnob(value: Binding(get: { (live.pan + 1) / 2 }, set: { session.setPan(track.id, $0 * 2 - 1) }),
                      color: panColor, size: 34, onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Pan") },
                      name: "Pan", format: { PanReadout.text($0 * 2 - 1) })
            HStack { Text("L"); Spacer(); Text("R") }.font(.system(size: 7)).foregroundStyle(Analog.engraving).frame(width: 40)
        }
        .opacity(dim)
        HeaderMeter(meter: clock.meter(track.id)).frame(width: 16).padding(.vertical, 8).opacity(dim)
        if track.canHostPlugins { rackKey.opacity(dim) } else {
            // A Folder Stack's main hosts no plug-ins: the key's space stays, so every
            // header's controls line up.
            Color.clear.frame(width: 56, height: 50)
        }
    }

    /// RACK n/8: opens the track's rack in the Plug-ins dock.
    private var rackKey: some View {
        Button { session.openRack(track.id) } label: {
            VStack(spacing: 2) {
                Text("RACK").font(.system(size: 10, weight: .bold))
                Text("\(live.rackCount)/\(Rack.slotCount)").font(.system(size: 12, weight: .semibold, design: .monospaced))
            }
            .foregroundStyle(Hardware.textPrimary).frame(width: 56, height: 50)
            .neuRaised(Hardware.panel, corner: 6, depth: 2)
        }.buttonStyle(.plain).accessibilityLabel("Rack, audio effects \(live.rackCount) of 8")
    }

    // MARK: Alternate layout (UI/ShellTheme.swift): icon, name, M S R, Volume and Pan knobs, FX

    private func altBody(selected: Bool, focused: Bool) -> some View {
        let wide = session.headerWidth >= 300
        // Narrow header with five keys (M S I R ❄): 24 pt keys and closer spacing, so the keys
        // and the name both fit beside the icon (every row the same, so the keys line up).
        let tight = !wide && keyCount >= 5
        let k: CGFloat = tight ? 24 : 26
        return HStack(spacing: tight ? 6 : 8) {
            // The selected track: an accent bar on the leading edge and a lifted row (dimmer on
            // the selected tracks that are not the focused one).
            Rectangle().fill(FocusInk.edge(selected: selected, focused: focused, accent: Hardware.accent)).frame(width: 4)
            altIconColumn(wide: wide)
            Text(live.name).font(.system(size: 17, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                // A long name takes a second line where the row is tall enough, else shrinks.
                .lineLimit(track.laneHeight >= 56 ? 2 : 1).minimumScaleFactor(0.75)
                .frame(maxWidth: wide ? 160 : .infinity, alignment: .leading)
                .opacity(dim)
            HStack(spacing: tight ? 3 : 4) {
                if session.headerButtons.contains(.mute) { altKey("M", on: live.mute, color: Analog.audioBlue, name: "Mute", size: k) { session.setMute(track.id, !live.mute) } }
                if session.headerButtons.contains(.solo) { altKey("S", on: live.solo, color: Analog.vocalAmber, name: "Solo", size: k) { session.setSolo(track.id, !live.solo) } }
                if track.kind == .audio && session.headerButtons.contains(.input) {
                    MonitorKeyAlt(channelID: track.id, name: track.name, state: session.monitorKeyState(track), hold: session.monitorHold, width: k, height: k)
                }
                if (track.kind == .audio || track.kind == .midi) && session.headerButtons.contains(.record) {
                    altKey("R", on: live.armed || (track.kind == .midi && session.recordArmed && session.selectedChannelID == track.id), color: Analog.recordRed, name: "Record arm", size: k) {
                        session.select(track.id); session.toggleRecord()
                    }
                    // A clear gap round R: a touch that misses S or M never arms recording.
                    .padding(.horizontal, 4)
                }
                if track.stackKind == .summing && session.headerButtons.contains(.record) {
                    altKey("R", on: session.stackArmed(track.id), color: Analog.recordRed, name: "Arm every track in \(track.name)", size: k) { session.toggleStackArm(track.id) }
                        .padding(.horizontal, 4)
                }
                if (track.kind == .audio || track.kind == .midi) && session.headerButtons.contains(.freeze) {
                    altKey("F", on: track.frozenClipID != nil, color: Analog.audioBlue, name: track.frozenClipID != nil ? "Unfreeze \(track.name)" : "Freeze \(track.name)", size: k, symbol: "snowflake") { session.toggleFreeze(track.id) }
                }
            }
            .opacity(dim)
            if wide {
                // Volume and Pan: two knobs, each with its value on a fixed line under it
                // (2026-11-14). Volume turns on the same fader law as every fader.
                let lane = CGFloat(track.laneHeight)
                HeaderMixKnob(title: "VOL", normalized: LongFader.position(forDecibels: live.faderDecibels), origin: 0,
                              defaultNormalized: LongFader.position(forDecibels: 0),
                              valueText: HeaderMixKnob.volumeText(live.faderDecibels), fill: AltShell.sendGreen, lane: lane,
                              onChange: { session.setFader(track.id, decibels: LongFader.decibels(forPosition: $0)) },
                              onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Volume") })
                    .opacity(dim)
                HeaderMixKnob(title: "PAN", normalized: (live.pan + 1) / 2, origin: 0.5, defaultNormalized: 0.5,
                              valueText: PanReadout.text(live.pan), fill: Hardware.accent, lane: lane,
                              onChange: { session.setPan(track.id, min(1, max(0, $0)) * 2 - 1) },
                              onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Pan") })
                    .opacity(dim)
                if track.canHostPlugins {
                    Button { session.openRack(track.id) } label: {
                        AltKeyFace(lit: session.openRackChannelID == track.id, width: 40, height: 30, corner: 6) {
                            Text("FX").font(.system(size: 13, weight: .semibold))
                        }
                    }
                    .shellKeyPress()
                    .accessibilityLabel("FX rack, \(live.rackCount) of 8")
                    .opacity(dim)
                }
            }
            if track.isStackMain { stackChevron }
            Spacer(minLength: 0)
        }
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(selected ? Hardware.control.opacity(focused ? 0.55 : 0.3) : Hardware.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1) }
        .clipped().contentShape(Rectangle())
    }

    /// Alternate: the track icon, with the power light. Wide headers: the light beside the icon.
    /// Narrow headers have no width to spare (the keys fill the row), so the light sits under the
    /// icon in the same 30 pt column when the row is tall enough, and takes the icon's place when
    /// it is not; every row's name and keys stay where they were.
    @ViewBuilder private func altIconColumn(wide: Bool) -> some View {
        if !showsPower {
            icon(20).frame(width: 30)
        } else if wide {
            powerLight(24)
            icon(20).frame(width: 30)
        } else if track.laneHeight >= 56 {
            VStack(spacing: 4) {
                icon(17)
                powerLight(20)
            }
            .frame(width: 30)
        } else {
            powerLight(22).frame(width: 30)
        }
    }

    /// Alternate: the icon opens the track menu, or Select Track in a one-track view
    /// (UI/TrackFocusViews.swift).
    private func icon(_ size: CGFloat) -> some View {
        TrackIconMenu(track: track) {
            Image(systemName: AltTrackIcon.name(track)).font(.system(size: size, weight: .regular))
                .foregroundStyle(Hardware.textPrimary).opacity(dim)
        }
    }

    private func altKey(_ t: String, on: Bool, color: Color, name: String, size: CGFloat = 26, symbol: String? = nil, action: @escaping () -> Void) -> some View {
        AltSwitchKey(title: t, on: on, color: color, name: name, size: size, symbol: symbol, action: action)
    }

    // MARK: Track On/Off (Model/TrackPower.swift)

    /// Configure Track Header › Track On/Off is ticked (every header shows the light).
    private var showsPower: Bool { session.headerButtons.contains(.power) }

    /// The keys in the M S I R ❄ row (the power light sits beside the name, not in that row).
    private var keyCount: Int { session.headerButtons.subtracting([.power]).count }

    /// Everything but the power light shows dimmed while the track is off (its own switch, or a
    /// stack it sits in switched off).
    private var dim: Double { TrackPowerDim.of(session.project.trackIsOff(track.id)) }

    private func powerLight(_ size: CGFloat) -> some View {
        TrackPowerLight(trackID: track.id, name: track.name, on: !track.trackOff, size: size)
    }

    // MARK: Track stacks (Model/TrackStacks.swift)

    /// The colours of the stacks this track sits in, outermost first.
    private var stackBrackets: [TrackColor] {
        let p = session.project
        return p.stackAncestorIDs(of: track.id).reversed().compactMap { id in p.tracks.first { $0.id == id }?.color }
    }

    /// The chevron on a stack's main: collapse / expand its subtracks.
    private var stackChevron: some View {
        // The subtracks drop down from under the main and slide back up into it, the chevron
        // turning with them (UI/Motion.swift).
        Button { Motion.run(.folder) { session.toggleStackCollapsed(track.id) } } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                .rotationEffect(.degrees(track.stackCollapsed ? 0 : 90))
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.panel))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(track.stackCollapsed ? "Expand \(track.name)" : "Collapse \(track.name)")
    }

    /// R on a Summing Stack's main: arms every subtrack.
    private func stackArmKey(w: CGFloat, h: CGFloat) -> some View {
        Button { session.toggleStackArm(track.id) } label: {
            IlluminatedKey(title: "R", lit: session.stackArmed(track.id), litColor: Analog.recordRed, width: w, height: h)
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Analog.recordRed.opacity(0.8), lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Arm every track in \(track.name)")
    }

    // MARK: Compact: number box, name, type well, M S R, meter

    private var compactBody: some View {
        ZStack(alignment: .leading) {
            DAWPlatinumPlate(corner: 0)
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text("\(index + 1)").font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                            .lineLimit(1).minimumScaleFactor(0.6)   // four digits shrink to fit, never "1…"
                            .frame(width: 24, height: 22).background(RoundedRectangle(cornerRadius: 3).fill(Hardware.panel))
                        if showsPower { powerLight(20) }
                        Text(live.name).font(.system(size: 14, weight: .bold)).foregroundStyle(Analog.engraving).lineLimit(1).opacity(dim)
                    }
                    HStack(spacing: 3) {
                        // Type well: waveform for audio, notes for MIDI, in the track colour.
                        TrackIconMenu(track: track) {
                            Image(systemName: trackIcon).font(.system(size: 12, weight: .bold))
                                .foregroundStyle(track.color.color).frame(width: 34, height: 26)
                                .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.surround))
                        }
                        if session.headerWidth >= 150 {
                            // Five keys (M S I R ❄) fit the narrow header at 22 pt; every row uses
                            // the same size so the keys line up down the column.
                            let k: CGFloat = keyCount >= 5 ? 22 : 24
                            if session.headerButtons.contains(.mute) { key("M", live.mute, Analog.audioBlue, w: k, h: 24) { session.setMute(track.id, !live.mute) } }
                            if session.headerButtons.contains(.solo) { key("S", live.solo, Analog.vocalAmber, w: k, h: 24) { session.setSolo(track.id, !live.solo) } }
                            if track.kind == .audio && session.headerButtons.contains(.input) {
                                MonitorKeyClassic(channelID: track.id, name: track.name, state: session.monitorKeyState(track), hold: session.monitorHold, width: k, height: 24)
                            }
                            if track.kind != .bus && session.headerButtons.contains(.record) {
                                Button { session.select(track.id); session.toggleRecord() } label: {
                                    IlluminatedKey(title: "R", lit: live.armed, litColor: Analog.recordRed, width: k, height: 24, dark: false)
                                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Analog.recordRed.opacity(0.7), lineWidth: 1))
                                }.buttonStyle(.plain)
                            }
                            if track.stackKind == .summing && session.headerButtons.contains(.record) { stackArmKey(w: k, h: 24) }
                            if track.kind != .bus && session.headerButtons.contains(.freeze) { freezeKey(w: k, h: 24) }
                        }
                    }
                    .opacity(dim)
                }
                Spacer(minLength: 0)
                if track.isStackMain { stackChevron }
                if session.headerWidth >= 170 { HeaderMeter(meter: clock.meter(track.id)).frame(width: 18).padding(.vertical, 6).opacity(dim) }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Shorter tracks: the controls shrink to fit the row, so every header resizes with its lane.
            .fitRowHeight(58)
        }
        .clipped().contentShape(Rectangle())
    }

    /// Change Icon: the track's own icon, else waveform (audio) / keys (MIDI).
    private var trackIcon: String { track.icon ?? (track.stackKind == .folder ? "folder" : track.stackKind == .summing ? "sum" : track.kind == .midi ? "pianokeys" : "waveform") }

    /// Freeze (❄): lit while the track plays its render.
    private func freezeKey(w: CGFloat, h: CGFloat) -> some View {
        Button { session.toggleFreeze(track.id) } label: {
            IlluminatedKey(title: "❄", lit: track.frozenClipID != nil, litColor: Analog.audioBlue, width: w, height: h)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(track.frozenClipID != nil ? "Unfreeze \(track.name)" : "Freeze \(track.name)")
    }

    private var panColor: Color {
        switch track.color {
        case .green, .teal: return Analog.midiGreen
        case .amber, .orange: return Analog.lf
        case .spectrum(let n):
            // Auto Assign shades: greens and cyans, then ambers and yellows, as the named colours.
            let h = TrackSpectrum.hue(n)
            return (120..<210).contains(h) ? Analog.midiGreen : (40..<120).contains(h) ? Analog.lf : Analog.hf
        default: return Analog.hf
        }
    }

    private func key(_ t: String, _ on: Bool, _ c: Color, w: CGFloat = 32, h: CGFloat = 28, action: @escaping () -> Void) -> some View {
        Button(action: action) { IlluminatedKey(title: t, lit: on, litColor: c, width: w, height: h) }.buttonStyle(.plain)
    }
}

/// The header's stereo LED meter, from the channel's real telemetry. Layer-drawn
/// (UI/LayerMeters.swift): a meter tick never redraws the header or SwiftUI.
struct HeaderMeter: View {
    let meter: ChannelMeter
    var body: some View {
        HStack(spacing: 1) {
            MeterLEDLadder(meter: meter, side: .left, segments: 10, width: 4)
            MeterLEDLadder(meter: meter, side: .right, segments: 10, width: 4)
        }
    }
}

/// Horizontal ivory-cap fader on a recessed slot (track headers).
struct HorizontalFader: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var decibels: Double
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let capW: CGFloat = 26
            let pos = LongFader.position(forDecibels: decibels)
            ZStack(alignment: .leading) {
                Capsule().fill(Hardware.edge).frame(height: 7).padding(.horizontal, capW / 2)
                IvoryCap(width: capW, height: 30, horizontal: true).offset(x: (w - capW) * CGFloat(pos))
            }
            .contentShape(Rectangle())
            .sliderDrag(position: pos, run: w - capW, defaultPosition: LongFader.position(forDecibels: 0), onBegin: onBegin,
                        onChange: { decibels = LongFader.decibels(forPosition: $0) }, onEnd: onEnd)
        }
    }
}

/// Lays its content out at `design` points tall at least and, in a shorter row, scales all of it
/// down evenly to fit (anchored top-left, full width), so a track header always fits its lane:
/// nothing is cut off or hangs over the next track.
private struct FitRowHeight: ViewModifier {
    let design: CGFloat
    func body(content: Content) -> some View {
        GeometryReader { g in
            let s = HeaderFit.scale(rowHeight: Double(g.size.height), design: Double(design))
            content
                .frame(width: g.size.width / CGFloat(s), height: g.size.height / CGFloat(s))
                .scaleEffect(CGFloat(s), anchor: .topLeading)
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
    }
}

extension View {
    func fitRowHeight(_ design: CGFloat) -> some View { modifier(FitRowHeight(design: design)) }
}

/// The Alternate theme's square switch key (M, S, R, I on headers; the Tracks area's Solo All).
struct AltSwitchKey: View {
    let title: String
    let on: Bool
    let color: Color
    let name: String
    var size: CGFloat = 26
    /// A drawn symbol in place of the letter (Freeze's snowflake).
    var symbol: String? = nil
    let action: () -> Void
    /// The touch reaches 44 pt tall whatever the key's drawn size (DESIGN_RULES: 44 pt
    /// targets); the layout keeps the drawn size, so short rows do not grow.
    private var reach: CGFloat { max(0, (44 - size) / 2) }
    var body: some View {
        Button(action: action) {
            Group {
                if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)) }
                else { Text(title).font(.system(size: 13, weight: .semibold)) }
            }
                .foregroundStyle(on ? SwitchInk.on(color) : Hardware.textPrimary)
                .frame(width: size, height: size)
                .neuKey(on: on, fill: Hardware.control, onFill: color, corner: 5, depth: 1.5)
                .padding(.vertical, reach)
                .contentShape(Rectangle())
                .padding(.vertical, -reach)
        }
        .shellKeyPress()
        .accessibilityLabel(name)
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// The global Solo button, in the Tracks area's header bar beside + (both themes): lit
/// amber while any track, bus or the master is soloed; a tap turns solo off everywhere (one
/// undo step). With nothing soloed it is dim and does nothing.
struct SoloAllKey: View {
    let anySolo: Bool
    let height: CGFloat
    let action: () -> Void
    var body: some View {
        GlobalSwitchKey(title: "S", lit: anySolo, color: Analog.vocalAmber, name: "Solo Off All",
                        active: anySolo, height: height, action: action)
    }
}

/// The global Mute button, just left of Solo All (M then S, as on every header): lit blue while
/// any track, bus or the master is muted, and a tap then unmutes everything; unlit, a tap mutes
/// every track. One undo step either way. Dim only when the song has no tracks.
struct MuteAllKey: View {
    let anyMute: Bool
    let hasTracks: Bool
    let height: CGFloat
    let action: () -> Void
    var body: some View {
        GlobalSwitchKey(title: "M", lit: anyMute, color: Analog.audioBlue, name: anyMute ? "Unmute All" : "Mute All",
                        active: anyMute || hasTracks, height: height, action: action)
    }
}

/// The Tracks area header bar's global keys (Mute All, Solo All): the header M / S key's look in
/// every theme, at the bar's height; dim and inert while there is nothing to act on.
private struct GlobalSwitchKey: View {
    let title: String
    let lit: Bool
    let color: Color
    let name: String
    let active: Bool
    let height: CGFloat
    let action: () -> Void
    var body: some View {
        Group {
            if ShellTheme.isAlternate {
                AltSwitchKey(title: title, on: lit, color: color, name: name, size: height, action: action)
            } else {
                Button(action: action) {
                    IlluminatedKey(title: title, lit: lit, litColor: color, width: height + 4, height: height)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .accessibilityValue(lit ? "On" : "Off")
            }
        }
        .disabled(!active)
        .opacity(active ? 1 : 0.45)
    }
}

/// A track header's Volume or Pan knob (Alternate layout, wide headers): the knob, its value on
/// a fixed line under it (never a tag that moves), and its name over it when the track is tall
/// enough. Sized from the track's height, so nothing is cut off at any track height.
struct HeaderMixKnob: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    let normalized: Double
    let origin: Double
    let defaultNormalized: Double
    let valueText: String
    let fill: Color
    /// The track's height (32 … 200 pt).
    let lane: CGFloat
    let onChange: (Double) -> Void
    let onBegin: () -> Void
    let onEnd: () -> Void

    static let width: CGFloat = 54

    /// Volume's line: one decimal in dB, −∞ at the bottom.
    static func volumeText(_ decibels: Double) -> String {
        decibels <= -119 ? "-\u{221E} dB" : String(format: "%.1f dB", decibels)
    }

    var body: some View {
        let line = HeaderMixKnobFit.showsLine(lane: Double(lane))
        let titled = HeaderMixKnobFit.showsTitle(lane: Double(lane))
        VStack(spacing: 1) {
            if titled {
                Text(title).font(.system(size: ShellType.floor, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
                    .frame(height: 9)
            }
            VirtualKnob(normalized: normalized, onChange: onChange, valueText: valueText,
                        name: title == "VOL" ? "Volume" : "Pan", cap: paletteWatch.control, fill: fill,
                        diameter: CGFloat(HeaderMixKnobFit.diameter(lane: Double(lane))), origin: origin,
                        defaultNormalized: defaultNormalized, onBegin: onBegin, onEnd: onEnd, turningTag: !line)
            if line {
                Text(valueText)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(paletteWatch.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: HeaderMixKnob.width, height: 11)
            }
        }
        .frame(width: HeaderMixKnob.width)
    }
}
