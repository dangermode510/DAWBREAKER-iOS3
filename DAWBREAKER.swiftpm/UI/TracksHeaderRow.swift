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

    var body: some View {
        let _ = LagFinder.hit(.trackHeader)
        let selected = session.isTrackSelected(track.id)
        let focused = session.isTrackFocused(track.id)
        HStack(spacing: 0) {
            // Inside a stack: a bracket in each stack's colour, outermost first (indent).
            ForEach(Array(stackBrackets.enumerated()), id: \.offset) { _, color in
                Rectangle().fill(color.color).frame(width: 6)
                    .overlay(alignment: .trailing) { Rectangle().fill(Hardware.shade(0.35)).frame(width: 1) }
            }
            altBody(selected: selected, focused: focused)
        }
        .contentShape(Rectangle())
        // Tap: this track; Shift-tap: a range of tracks, or a selected one out (TrackSelection).
        .onTapGesture { session.tapTrackHeader(track.id) }
        // Two-finger tap, right-click or two-finger trackpad click: the track menu, on every
        // selected track. One finger held on a header never opens it.
        .dawContextMenu { TrackMenu(track: track) }
    }

    // MARK: The header (UI/ShellTheme.swift): icon, name, M S R, Volume and Pan knobs

    private func altBody(selected: Bool, focused: Bool) -> some View {
        let wide = session.headerWidth >= 300
        // Narrow header with five keys (M S I R ❄): 24 pt keys and closer spacing, so the keys
        // and the name both fit beside the icon (every row the same, so the keys line up).
        let tight = !wide && keyCount >= 5
        // Keys and selecting kept apart (Model/HeaderHitZones.swift): a short row draws its keys
        // smaller and their touch stops short of the row's edges, so a band of plain header
        // above and below them always selects the track.
        let row = Double(track.laneHeight)
        let k = CGFloat(HeaderHit.keySize(tight ? 24 : 26, row: row))
        let touch = CGFloat(HeaderHit.touchHeight(key: Double(k), row: row))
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
                if session.headerButtons.contains(.mute) {
                    altKey("M", on: live.mute, color: Analog.audioBlue, name: "Mute", size: k, touch: touch) {
                        if session.switchTapAllowed(track.id, kind: .mute) { session.setMute(track.id, !live.mute) }
                    }
                        .implicitMute(live.implicitMute && !live.mute, color: Analog.audioBlue, corner: 5)
                        // Slide up or down from here: every track passed takes the same mute.
                        .switchSwipe(.mute, channel: track.id)
                        .momentaryHold(.mute, channel: track.id)
                }
                if session.headerButtons.contains(.solo) {
                    altKey("S", on: live.solo, color: Analog.vocalAmber, name: "Solo", size: k, touch: touch) {
                        if session.switchTapAllowed(track.id, kind: .solo) { session.pressSolo(track.id) }
                    }
                        .soloSafeMark(live.soloSafe, color: Hardware.textPrimary)
                        .switchSwipe(.solo, channel: track.id)
                        .momentaryHold(.solo, channel: track.id)
                }
                if track.kind == .audio && session.headerButtons.contains(.input) {
                    MonitorKeyAlt(channelID: track.id, name: track.name, state: session.monitorKeyState(track), hold: session.monitorHold, width: k, height: k,
                                  touchHeight: touch, mayAct: { PressDown.headerKeyMayAct })
                }
                if (track.kind == .audio || track.kind == .midi) && session.headerButtons.contains(.record) {
                    altKey("R", on: live.armed || (track.kind == .midi && session.recordArmed && session.selectedChannelID == track.id), color: Analog.recordRed, name: "Record arm", size: k, touch: touch) {
                        if session.switchTapAllowed(track.id, kind: .arm) { session.select(track.id); session.toggleRecord() }
                    }
                    // A clear gap round R: a touch that misses S or M never arms recording.
                    .padding(.horizontal, 4)
                    // Audio tracks: slide from here to arm (or disarm) every audio track passed.
                    .switchSwipe(.arm, channel: track.id)
                }
                if track.stackKind == .summing && session.headerButtons.contains(.record) {
                    altKey("R", on: session.stackArmed(track.id), color: Analog.recordRed, name: "Arm every track in \(track.name)", size: k, touch: touch) { session.toggleStackArm(track.id) }
                        .padding(.horizontal, 4)
                }
                if (track.kind == .audio || track.kind == .midi) && session.headerButtons.contains(.freeze) {
                    altKey("F", on: track.frozenClipID != nil, color: Analog.audioBlue, name: track.frozenClipID != nil ? "Unfreeze \(track.name)" : "Freeze \(track.name)", size: k, touch: touch, symbol: "snowflake") { session.toggleFreeze(track.id) }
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
                              onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Volume") },
                              modulation: FaceModulation(session: session, channel: track.id, target: .volume),
                              position: { LongFader.position(forDecibels: $0) })
                    .opacity(dim)
                HeaderMixKnob(title: "PAN", normalized: (live.pan + 1) / 2, origin: 0.5, defaultNormalized: 0.5,
                              valueText: PanReadout.text(live.pan), fill: Hardware.accent, lane: lane,
                              onChange: { session.setPan(track.id, min(1, max(0, $0)) * 2 - 1) },
                              onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Pan") },
                              modulation: FaceModulation(session: session, channel: track.id, target: .pan))
                    .opacity(dim)
            }
            if track.isStackMain { stackChevron }
            Spacer(minLength: 0)
        }
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            if paletteWatch.spatial {
                // A glass plate on the thin frost (2026-12-08), like the Library rows: the frost's
                // light, a sheen and the rim. A selected track is highlighted: a step lighter, an
                // accent wash across the whole plate and an accent outline (FocusInk).
                let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                let fill = selected ? Hardware.control : Hardware.panel
                shape.fill(SpatialLook.frost(fill, opacity: SpatialLook.plateOpacity(paletteWatch) + (selected ? 0.12 : 0)))
                    .overlay { shape.fill(FocusInk.wash(selected: selected, focused: focused, accent: Hardware.accent)) }
                    .overlay { shape.fill(SpatialLook.glow(paletteWatch)) }
                    .overlay { shape.fill(SpatialLook.sheen(paletteWatch)) }
                    .overlay { shape.strokeBorder(SpatialLook.rim(paletteWatch), lineWidth: 1) }
                    .overlay { shape.strokeBorder(FocusInk.outline(selected: selected, focused: focused, accent: Hardware.accent), lineWidth: 1.5) }
                    .padding(.vertical, 1)
                    .allowsHitTesting(false)
            } else {
                // Precision Dark: the selected row lifts and takes the same accent wash; an accent
                // line inside its top and bottom edges keeps neighbouring selected rows apart.
                (selected ? Hardware.control.opacity(focused ? 0.55 : 0.3) : Hardware.panel)
                    .overlay { FocusInk.wash(selected: selected, focused: focused, accent: Hardware.accent) }
                    .overlay { Rectangle().strokeBorder(FocusInk.outline(selected: selected, focused: focused, accent: Hardware.accent), lineWidth: 1) }
                    .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1) }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: paletteWatch.spatial ? 10 : 0, style: .continuous))
        .contentShape(Rectangle())
    }

    /// The track icon, with the power light. Wide headers: the light beside the icon.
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

    /// The icon opens the track menu, or Select Track in a one-track view
    /// (UI/TrackFocusViews.swift).
    private func icon(_ size: CGFloat) -> some View {
        TrackIconMenu(track: track) {
            Image(systemName: AltTrackIcon.name(track)).font(.system(size: size, weight: .regular))
                .foregroundStyle(Hardware.textPrimary).opacity(dim)
        }
    }

    /// A header key. It never acts on a pinch resizing the tracks or a two-finger scroll that
    /// happened to start on it (Model/HeaderHitZones.swift).
    private func altKey(_ t: String, on: Bool, color: Color, name: String, size: CGFloat, touch: CGFloat, symbol: String? = nil, action: @escaping () -> Void) -> some View {
        AltSwitchKey(title: t, on: on, color: color, name: name, size: size, touch: touch, symbol: symbol) {
            if PressDown.headerKeyMayAct { action() }
        }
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

}

/// The square switch key (M, S, R, I on headers; the Tracks area's Solo All).
struct AltSwitchKey: View {
    let title: String
    let on: Bool
    let color: Color
    let name: String
    var size: CGFloat = 26
    /// How tall the touch reaches: 44 pt by default (DESIGN_RULES: 44 pt targets); a track
    /// header passes less on short rows so the touch stays inside its row
    /// (Model/HeaderHitZones.swift). The layout keeps the drawn size, so rows do not grow.
    var touch: CGFloat = CGFloat(HeaderHit.reach)
    /// A drawn symbol in place of the letter (Freeze's snowflake).
    var symbol: String? = nil
    let action: () -> Void
    private var reach: CGFloat { max(0, (touch - size) / 2) }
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

/// Global Solo Clear / Recall: amber while solo is active; remains available after Clear
/// so the exact previously soloed channels can be recalled with the next press.
struct SoloAllKey: View {
    let anySolo: Bool
    let canRecall: Bool
    let height: CGFloat
    let action: () -> Void
    var body: some View {
        GlobalSwitchKey(title: "S", lit: anySolo, color: Analog.vocalAmber,
                        name: anySolo ? "Clear Solo" : "Recall Solo",
                        active: anySolo || canRecall, height: height, action: action)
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
        AltSwitchKey(title: title, on: lit, color: color, name: name, size: height, action: action)
        .disabled(!active)
        .opacity(active ? 1 : 0.45)
    }
}

/// A track header's Volume or Pan knob (wide headers): the knob, its value on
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
    /// Its target's modulation (UI/ModulationRing.swift): the ring, the Modulate menu, drops.
    var modulation: FaceModulation? = nil
    /// The knob's travel for a value (Volume: the fader law); nil = straight.
    var position: ((Double) -> Double)? = nil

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
                .overlay {
                    if let m = modulation {
                        ModulationRing(session: m.session, channel: m.channel, target: m.target,
                                       diameter: CGFloat(HeaderMixKnobFit.diameter(lane: Double(lane))), tint: fill, position: position)
                    }
                }
                .modifier(KnobModulation(modulation: modulation))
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

