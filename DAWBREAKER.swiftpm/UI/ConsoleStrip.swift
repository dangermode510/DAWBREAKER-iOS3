// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Slim E-series console strip (handoff state 04)
//
// Name plate · clip preview tile (tap = open that region's editor) · plug-in slots (MIDI FX,
// instrument, Audio FX: UI/MixerPluginSlots.swift) · RACK / EFX RACK n/8 ·
// input trim · HPF · dynamics (COMP knob, COMP/GATE lamps; DYN opens the full DESK face bound
// to this channel's console) · HF/HMF/LMF/LF gain (red/green/blue/copper) with frequency knobs ·
// AUX 1 / AUX 2 · pan · automation mode · M S R · long fader with meter and the exact level.
// The EQ/dynamics here are the channel's BUILT-IN console (same DSP as DESK), placed after the
// trim and before the eight inserts. Every control writes the same channel state as the track
// header and the Fader dock.

struct ConsoleStripView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    /// The strip as laid out (before the mixer scales it).
    static let naturalWidth: CGFloat = 104
    /// The mixer draws every strip (and the master) at this scale, so a strip is exactly as wide
    /// as an empty effect slot and its labels, knobs and faders grow with it (user's call).
    static let mixerScale: CGFloat = RackDrawerView.emptySlotWidth / naturalWidth
    /// Hides trim → automation mode on every strip (user's call), giving the fader that room.
    static let collapsedKey = "DAWBREAKER.MixerStripsCollapsed.v1"
    /// Fader travel with the channel section open, and with it collapsed: the collapsed fader
    /// takes the height the hidden section used, so the strip keeps its overall height.
    static let openFaderHeight: CGFloat = 150
    static let collapsedFaderHeight: CGFloat = 530
    static func faderHeight(collapsed: Bool) -> CGFloat { collapsed ? collapsedFaderHeight : openFaderHeight }
    let channelID: UUID
    /// The MIDI FX / instrument / Audio FX slot rows every strip in this mixer shows.
    var slotRows: PluginSlotRows = PluginSlotRows(midi: nil, audio: 1)
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    var body: some View {
        if session.project.track(channelID) != nil {
            ConsoleStripBody(channelID: channelID, slotRows: slotRows, live: session.live(channelID), meter: clock.meter(channelID))
        }
    }
}

private struct ConsoleStripBody: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    let slotRows: PluginSlotRows
    @ObservedObject var live: ChannelLive
    /// Passed down only: the fader's meter, the GR lamps and the readouts watch it themselves,
    /// so a meter tick never rebuilds the strip's knobs, slots and keys.
    let meter: ChannelMeter
    @EnvironmentObject var session: Session
    @State private var showDynamics = false
    @State private var stripPrompt: MixerStripPrompt? = nil
    @AppStorage(ConsoleStripView.collapsedKey) private var collapsed = false

    private var track: Track? { session.project.track(channelID) }

    /// One AUX send row (knob, mode ring or dash). Its own function so the strip's body type-checks quickly.
    @ViewBuilder private func auxRow(_ i: Int) -> some View {
        let level: Double = live.sends.count > i ? live.sends[i] : 0
        HStack(spacing: 2) {
            Text("AUX \(i + 1)").font(.system(size: 7, weight: .bold)).foregroundStyle(Analog.engraving).frame(width: 26, alignment: .leading)
            ColorKnob(value: Binding(get: { live.sends.count > i ? live.sends[i] : 0 }, set: { session.setSend(channelID, index: i, level: $0) }),
                      color: Analog.aux, size: 24, onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Aux \(i + 1)") }, defaultValue: 0,
                      name: "Aux \(i + 1)")
            if i < session.project.buses.count {
                // The send's mode ring (tap: Post Pan · Post Fader · Pre Fader).
                SendModeButton(channelID: channelID, bus: i, size: 10, hit: 20, dim: level <= 0)
            } else {
                Text("—").font(.system(size: 6)).foregroundStyle(Analog.engraving)
            }
            Spacer(minLength: 0)
        }
    }
    /// The channel section (trim → automation mode) under COLLAPSE / CHANNEL. Its own view so
    /// the strip's body type-checks quickly and the whole section drops down as one.
    @ViewBuilder private var channelSection: some View {
        VStack(spacing: 5) {
            // Input trim
            VStack(spacing: 1) {
                HStack(spacing: 2) {
                    Text("-20").font(.system(size: 6)); Spacer()
                    ColorKnob(value: Binding(get: { (live.trimDecibels + 20) / 40 }, set: { session.setTrim(channelID, decibels: $0 * 40 - 20) }),
                              color: Analog.cream, size: 30, onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Trim") },
                              name: "Trim", format: { String(format: "%+.1f dB", $0 * 40 - 20) })
                    Spacer(); Text("+20").font(.system(size: 6))
                }.foregroundStyle(Analog.engraving)
                ValueWindow(text: String(format: "%.1f", live.trimDecibels), width: 38)
            }
            // The console section (HPF → LF) dims while the console ON key is off.
            VStack(spacing: 5) {
                row("HPF", consoleKnob("desk.hpf", color: Hardware.popover, size: 20), value: hzText("desk.hpf", off: 20))
                // Dynamics: COMP knob + COMP / GATE lamps; DYN opens the full DESK face.
                HStack(spacing: 4) {
                    VStack(spacing: 0) {
                        Text("COMP").font(.system(size: 6, weight: .bold)).foregroundStyle(Analog.engraving)
                        ColorKnob(value: Binding(get: { compAmount }, set: { setComp($0) }), color: Hardware.popover, size: 22,
                                  onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Comp") }, defaultValue: 0, name: "Comp")
                    }
                    ConsoleGRLamp(label: "COMP", on: consoleIn && consoleValue("desk.comp.in") >= 0.5, meter: meter)
                    ConsoleGRLamp(label: "GATE", on: consoleIn && consoleValue("desk.gate.in") >= 0.5, meter: meter)
                    Button { showDynamics = true } label: {
                        Text("DYN").font(.system(size: 7, weight: .bold)).foregroundStyle(Hardware.textPrimary).frame(width: 22, height: 18)
                            .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.panel))
                    }.buttonStyle(.plain).accessibilityLabel("Dynamics detail")
                }
                eqRow("HF", gain: "desk.hf.gain", freq: "desk.hf.freq", color: Analog.hf)
                eqRow("HMF", gain: "desk.hmf.gain", freq: "desk.hmf.freq", color: Analog.hmf)
                eqRow("LMF", gain: "desk.lmf.gain", freq: "desk.lmf.freq", color: Analog.lmf)
                eqRow("LF", gain: "desk.lf.gain", freq: "desk.lf.freq", color: Analog.lf)
            }
            .modifier(ConsoleOffDim(live: session.live(instance: channelID, parameter: ChannelConsole.offID)))
            // AUX 1 / AUX 2 (a Summing Stack's main sends like a track)
            if !isBus || track?.stackKind == .summing {
                ForEach(0..<2, id: \.self) { (i: Int) in auxRow(i) }
            }
            HStack(spacing: 2) {
                Text(live.immersivePlaced ? "3D" : "PAN").font(.system(size: 7, weight: .bold)).foregroundStyle(Analog.engraving).frame(width: 26, alignment: .leading)
                if live.immersivePlaced {
                    ImmersivePuck(channelID: channelID, live: live, size: 24)
                    Text(ImmersiveAxis.x.text(live.immersive.x)).font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Analog.engraving).frame(minWidth: 24)
                } else {
                    ColorKnob(value: Binding(get: { (live.pan + 1) / 2 }, set: { session.setPan(channelID, $0 * 2 - 1) }),
                              color: Hardware.popover, size: 24, onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Pan") },
                              name: "Pan", format: { PanReadout.text($0 * 2 - 1) })
                    PanValueText(pan: live.pan, size: 8)
                }
                Spacer(minLength: 0)
            }
            // Automation mode
            if let t = track, live.kind != .master {
                Menu {
                    ForEach(AutomationMode.allCases, id: \.self) { m in Button(m.rawValue) { session.setAutomationMode(channelID, m) } }
                } label: {
                    HStack { Text(t.automationMode.rawValue).font(.system(size: 10, weight: .bold)); Spacer(); Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)) }
                        .foregroundStyle(Hardware.textPrimary).padding(.horizontal, 6).frame(height: 20)
                        .background(RoundedRectangle(cornerRadius: 2).fill(t.automationMode == .latch ? Analog.recordRed : (t.automationMode == .read ? Analog.midiGreen.darker(0.2) : Color.gray.opacity(0.5))))
                }
            }
        }
    }

    private var isSelected: Bool { session.isTrackSelected(channelID) }
    private var isBus: Bool { live.kind == .bus }

    /// The name, after the folder arrow on a track stack's main.
    @ViewBuilder private var namePlate: some View {
        let nameText = Text(live.name).font(.system(size: 12, weight: .bold)).foregroundStyle(Hardware.textPrimary)
        if let t = track, t.isStackMain {
            HStack(spacing: 0) {
                MixerFolderArrow(mainID: channelID, collapsed: t.stackCollapsed, size: 10, hit: 22, ink: Hardware.textPrimary)
                nameText.lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 4)
            }
        } else {
            nameText.lineLimit(1).minimumScaleFactor(0.7)
        }
    }
    private var busIndex: Int? { session.project.buses.firstIndex { $0.id == channelID } }

    var body: some View {
        VStack(spacing: 5) {
            // Name plate (a track stack's main: the folder's disclosure arrow first, Model/MixerFolders.swift)
            namePlate
                .frame(maxWidth: .infinity).frame(height: 22)
                .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.surround))
                .contentShape(Rectangle())
                // A track's name plate: touch and hold, then drag sideways to move the track
                // (the mixer is drawn scaled, so the drag is converted back to strip widths).
                // (Returns aren't in the track list, so holding theirs does nothing.)
                .trackReorderHandle(channelID, axis: .horizontal, scale: ConsoleStripView.mixerScale) {
                    session.mixerReorderRows(stripLength: Double(ConsoleStripView.naturalWidth + 3))
                }
                .dawContextMenu { MixerStripMenu(channelID: channelID, prompt: $stripPrompt) }
            // Clip preview / aux routing tile
            if let kind = track?.stackKind {
                // A track stack's main (Model/TrackStacks.swift): what it sums.
                VStack(spacing: 1) {
                    Text(kind.title.uppercased()).font(.system(size: 8, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                    Text("\(session.project.stackDescendantIDs(of: channelID).count) TRACKS → ST OUT").font(.system(size: 7)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity).frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.shade(0.85)))
            } else if isBus {
                VStack(spacing: 1) {
                    Text("AUX → \(track?.rack.loaded.first?.displayName ?? "EMPTY")").font(.system(size: 8, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                    Text("SEND \((busIndex ?? 0) + 1)").font(.system(size: 7)).foregroundStyle(Hardware.textSecondary)
                }
                .frame(maxWidth: .infinity).frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.shade(0.85)))
            } else {
                ClipTile(track: track).frame(height: 34)
            }
            // Logic's plug-in slots: MIDI FX, the instrument, Audio FX (UI/MixerPluginSlots.swift).
            MixerPluginSlots(channelID: channelID, rows: slotRows, theme: .classic, scale: ConsoleStripView.mixerScale)
            // RACK / EFX RACK n/8: the 500-series bays, after the Audio FX (a Folder Stack's
            // main hosts no plug-ins: same-size plate)
            if track?.canHostPlugins == false {
                Text("NO PLUG-INS").font(.system(size: 8, weight: .bold)).foregroundStyle(Hardware.textSecondary)
                    .frame(maxWidth: .infinity).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.panel.opacity(0.5)))
            } else {
                Button { session.toggleRack(channelID) } label: {
                    VStack(spacing: 0) {
                        Text("RACK /").font(.system(size: 8, weight: .bold))
                        Text("EFX RACK \(live.rackCount)/\(Rack.slotCount)").font(.system(size: 8, weight: .bold))
                    }
                    .foregroundStyle(session.openRackChannelID == channelID ? Color.black : Hardware.ink)
                    .frame(maxWidth: .infinity).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 2).fill(session.openRackChannelID == channelID ? Hardware.accent : Hardware.panel))
                }.buttonStyle(.plain).accessibilityLabel("Rack, audio effects \(live.rackCount) of 8")
            }

            // Collapse / expand the channel section (trim → automation mode) on every strip, and
            // the console ON key beside it (Model/ChannelConsole.swift): off skips the built-in
            // DESK and Console E DSP, open or collapsed.
            // The channel section is a folder: it drops down under its key and slides back up
            // into it (UI/Motion.swift); the 5 pt gap rides inside, so closed adds nothing.
            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    Button { Motion.run(.folder) { collapsed.toggle() } } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
                                .rotationEffect(.degrees(collapsed ? 0 : 180))
                            Text(collapsed ? "CHANNEL" : "COLLAPSE").font(.system(size: 7, weight: .bold))
                        }
                        .foregroundStyle(Analog.engraving)
                        .frame(maxWidth: .infinity).frame(height: 16)
                        .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.shade(0.12)))
                    }.buttonStyle(.plain).accessibilityLabel(collapsed ? "Show channel section" : "Collapse channel section")
                    ConsolePowerKeyClassic(channelID: channelID, width: 30, height: 16)
                }
                .zIndex(1)
                DropDown(open: !collapsed) { channelSection.padding(.top, 5) }
            }
            // M S I R: four equal places on every strip (an empty place where a channel has no I
            // or R), so the keys line up across the mixer.
            HStack(spacing: 2) {
                Button { session.setMute(channelID, !live.mute) } label: { IlluminatedKey(title: "M", lit: live.mute, litColor: Analog.audioBlue, width: 21, height: 22, dark: false) }.buttonStyle(.plain)
                Button { session.setSolo(channelID, !live.solo) } label: { IlluminatedKey(title: "S", lit: live.solo, litColor: Analog.vocalAmber, width: 21, height: 22, dark: false) }.buttonStyle(.plain)
                if live.kind == .audio && track?.stackKind == nil {
                    MonitorKeyClassic(channelID: channelID, live: live, width: 21, height: 22)
                } else {
                    Color.clear.frame(width: 21, height: 22)
                }
                if !isBus {
                    Button { session.select(channelID); session.toggleRecord() } label: {
                        IlluminatedKey(title: "R", lit: live.armed, litColor: Analog.recordRed, width: 21, height: 22, dark: false)
                            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Analog.recordRed.opacity(0.7)))
                    }.buttonStyle(.plain)
                } else {
                    Color.clear.frame(width: 21, height: 22)
                }
            }
            // Long fader; the meters and the live signal sit INSIDE its track, on its scale lines.
            MeteredStripFader(decibels: Binding(get: { live.faderDecibels }, set: { session.setFader(channelID, decibels: $0) }),
                              meter: meter, tint: track?.color.color ?? Analog.audioBlue,
                              onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Volume") })
                .frame(width: 84, height: ConsoleStripView.faderHeight(collapsed: collapsed))
            // The strip's foot (Logic's name plate is at the bottom): same menu as the top plate.
            ValueWindow(text: live.faderDecibels <= -119 ? "-∞" : String(format: "%.1f", live.faderDecibels), width: 70)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                // The foot moves the track too (Logic's name tile is at the bottom).
                .trackReorderHandle(channelID, axis: .horizontal, scale: ConsoleStripView.mixerScale) {
                    session.mixerReorderRows(stripLength: Double(ConsoleStripView.naturalWidth + 3))
                }
                .dawContextMenu { MixerStripMenu(channelID: channelID, prompt: $stripPrompt) }
        }
        .padding(6)
        .frame(width: ConsoleStripView.naturalWidth)
        .background(DAWPlatinumPlate(corner: 2))
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(isSelected ? Hardware.accent : .clear, lineWidth: 2))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onTapGesture { session.clickStrip(channelID) }   // Shift-click: several tracks
        .mixerStripPrompts($stripPrompt, channelID: channelID)
        .sheet(isPresented: $showDynamics) {
            VStack(spacing: 10) {
                Text("\(live.name) — CONSOLE CHANNEL (DESK)").font(Hardware.label(11)).foregroundStyle(Hardware.textPrimary)
                if let layout = ApprovedFaces.layout(for: "danger.desk") {
                    ApprovedFaceView(instanceID: channelID, layout: layout, descriptor: DeskModule.descriptor, height: 620)
                        .pluginFace()
                }
                Text("Built-in: after the input trim, before the eight Audio FX inserts.").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                Button("Done") { showDynamics = false }.font(Hardware.label(11)).foregroundStyle(Hardware.accent).frame(minHeight: 44)
            }
            .padding(20)
            .background(Hardware.popover)
            .environmentObject(session)
            .paletteScene()
        }
    }

    // MARK: Helpers

    private func consoleValue(_ id: ParameterID) -> Double {
        session.live(instance: channelID, parameter: id).value
    }

    /// The strip's console ON key is on (Model/ChannelConsole.swift).
    private var consoleIn: Bool { consoleValue(ChannelConsole.offID) <= 0.5 }

    private func consoleKnob(_ id: ParameterID, color: Color, size: CGFloat) -> some View {
        let spec = DeskModule.descriptor.spec(id)!
        let live = session.live(instance: channelID, parameter: id)
        return ConsoleKnob(live: live, spec: spec, color: color, size: size) { session.setParameter(instance: channelID, id, value: $0) }
    }

    private func hzText(_ id: ParameterID, off: Double? = nil) -> String {
        let v = consoleValue(id)
        if let off, v <= off + 0.5 { return "OFF" }
        return v >= 1000 ? String(format: "%.1fk", v / 1000) : String(format: "%.0f", v)
    }

    private func row(_ label: String, _ knob: some View, value: String) -> some View {
        HStack(spacing: 3) {
            Text(label).font(.system(size: 7, weight: .bold)).foregroundStyle(Analog.engraving).frame(width: 22, alignment: .leading)
            knob
            ValueWindow(text: value, width: 38)
        }
    }

    private func eqRow(_ label: String, gain: ParameterID, freq: ParameterID, color: Color) -> some View {
        HStack(spacing: 2) {
            Text(label).font(.system(size: 7, weight: .bold)).foregroundStyle(Analog.engraving).frame(width: 20, alignment: .leading)
            consoleKnob(gain, color: color, size: 24)
            VStack(spacing: 1) {
                consoleKnob(freq, color: Hardware.popover, size: 18)
                ValueWindow(text: hzText(freq), width: 32)
            }
        }
    }

    /// COMP knob: 0 = compressor out; turning it up switches it in and lowers the threshold.
    private var compAmount: Double {
        consoleValue("desk.comp.in") < 0.5 ? 0 : min(1, max(0, -consoleValue("desk.comp.thresh") / 40))
    }
    private func setComp(_ v: Double) {
        session.setParameter(instance: channelID, "desk.comp.in", value: v > 0.01 ? 1 : 0)
        session.setParameter(instance: channelID, "desk.comp.thresh", value: -v * 40)
    }
}

/// A console knob bound to a ParameterLive through the parameter map's own taper.
private struct ConsoleKnob: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var live: ParameterLive
    let spec: ParameterSpec
    let color: Color
    let size: CGFloat
    let set: (Double) -> Void
    @EnvironmentObject var session: Session
    var body: some View {
        ColorKnob(value: Binding(get: { spec.normalized(live.value) }, set: { set(spec.denormalized($0)) }),
                  color: color, size: size, onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: spec.label) },
                  defaultValue: spec.normalized(spec.defaultValue), name: spec.label,
                  format: { spec.formatted(spec.denormalized($0)) })
    }
}

/// The selected / last region's preview; tap opens it in the matching editor. Hold, then drag
/// it onto another strip's tile to copy the clip to that track (UI/MixerClipDrag.swift).
struct ClipTile: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track?
    @EnvironmentObject var session: Session
    @ObservedObject private var drag = MixerClipDrag.shared
    var body: some View {
        let region = track.flatMap { t in t.region(session.selectedRegionID ?? UUID()) ?? t.sortedRegions.last }
        let state = MixerClipTileState.of(track: track?.id, kind: track?.kind, source: drag.sourceTrack,
                                          sourceKind: drag.sourceKind, target: drag.targetTrack)
        Button {
            guard !MixerClipDrag.shared.tapBlocked, let t = track, let r = region else { return }
            session.select(t.id); session.selectedRegionID = r.id
            session.showEditor()
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 2).fill(Hardware.shade(0.88))
                // A clip drag: the held tile and the tile under the finger show it on their own edge.
                switch state {
                case .idle: EmptyView()
                case .lifted: RoundedRectangle(cornerRadius: 2).strokeBorder(Hardware.accent, lineWidth: 2)
                case .accepts: RoundedRectangle(cornerRadius: 2).strokeBorder(Analog.midiGreen, lineWidth: 2)
                case .refuses: RoundedRectangle(cornerRadius: 2).strokeBorder(Analog.recordRed, lineWidth: 2)
                }
                if case .refuses(let why) = state {
                    Text(why).font(.system(size: 7, weight: .bold)).foregroundStyle(Analog.recordRed)
                } else if state == .accepts && region == nil {
                    Text("COPY HERE").font(.system(size: 7, weight: .bold)).foregroundStyle(Analog.midiGreen)
                } else if let r = region, let t = track {
                    Canvas { ctx, size in
                        let c = t.color.color
                        if r.kind == .midi {
                            let notes = r.notes.prefix(60)
                            let lo = notes.map(\.pitch).min() ?? 48, hi = max((notes.map(\.pitch).max() ?? 72) + 1, lo + 8)
                            for n in notes {
                                let x = CGFloat(n.startBeats / max(r.lengthBeats, 0.25)) * size.width
                                let y = size.height - CGFloat(n.pitch - lo + 1) / CGFloat(hi - lo + 1) * size.height
                                ctx.fill(Path(CGRect(x: x, y: y, width: max(3, CGFloat(n.lengthBeats / max(r.lengthBeats, 0.25)) * size.width), height: 2)), with: .color(c))
                            }
                        } else {
                            // Audio: a waveform silhouette from the clip buffer when loaded.
                            if r.kind == .audio, let buf = session.engine.playBuffer(for: r), buf.frames > 0 {
                                let cols = Int(size.width)
                                let step = max(1, buf.frames / max(cols, 1))
                                var path = Path()
                                for x in 0..<cols {
                                    var pk: Float = 0
                                    let s0 = x * step
                                    var i = s0
                                    while i < min(buf.frames, s0 + step) { pk = max(pk, abs(buf.left[i])); i += max(1, step / 16) }
                                    let h = CGFloat(min(1, pk)) * size.height * 0.48
                                    path.addRect(CGRect(x: CGFloat(x), y: size.height / 2 - h, width: 1, height: h * 2))
                                }
                                ctx.fill(path, with: .color(c))
                            }
                        }
                    }
                    .padding(3)
                } else {
                    Text("NO CLIP").font(.system(size: 7, weight: .bold)).foregroundStyle(Hardware.textSecondary)
                }
            }
        }
        .buttonStyle(.plain)
        .opacity(state == .lifted ? 0.7 : 1)
        .mixerClipDrag(track: track, region: region)
        .accessibilityLabel(region.map { "Open \($0.name) in its editor" } ?? "No clip on this track")
        .accessibilityHint(region == nil ? "" : "Touch and hold, then drag onto another track's clip to copy it there")
    }
}

/// Long-throw vertical fader with an ivory cap in a black slot.
struct StripFader: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var decibels: Double
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}
    @State private var start: Double? = nil
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height, capH: CGFloat = 36
            let pos = CGFloat(LongFader.position(forDecibels: decibels))
            ZStack(alignment: .top) {
                Capsule().fill(Hardware.edge).frame(width: 5).padding(.vertical, capH / 2)
                IvoryCap(width: 28, height: capH).offset(y: (h - capH) * (1 - pos))
            }
            .frame(width: geo.size.width)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    if start == nil { start = LongFader.position(forDecibels: decibels); onBegin() }
                    decibels = LongFader.decibels(forPosition: min(1, max(0, (start ?? 0) - Double(g.translation.height / max(h - capH, 1)))))
                }
                .onEnded { _ in start = nil; onEnd() })
            .onTapGesture(count: 2) { onBegin(); decibels = 0; onEnd() }
        }
    }
}

/// A long fader whose recessed track carries the channel's L/R meters and a live signal trail,
/// drawn on the same dB scale as the fader's own lines (user's call: meters and signal INSIDE
/// the fader, between the lines). A level therefore reads against the very line the cap uses.
///
/// The fader itself never watches the meter: only `StripFaderMeters` (the trail and the two
/// bars) redraws on a meter tick, so the cap, the gestures and the printed scale stay put.
struct MeteredStripFader: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var decibels: Double
    let meter: ChannelMeter
    var tint: Color = Analog.audioBlue
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}
    @State private var start: Double? = nil

    static let capHeight: CGFloat = 36
    /// The printed scale lines, dB.
    static let marks: [Double] = [6, 0, -6, -12, -24, -36, -60]

    /// Where a dB value sits in a fader `height` tall: the travel of the cap's centre line.
    static func y(forDecibels dB: Double, height: CGFloat) -> CGFloat {
        let travel = max(height - capHeight, 1)
        return capHeight / 2 + travel * CGFloat(1 - LongFader.position(forDecibels: dB))
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3).fill(Hardware.shade(0.88))
                StripFaderMeters(meter: meter, tint: tint)
                IvoryCap(width: min(30, w * 0.4), height: Self.capHeight)
                    .position(x: w / 2, y: Self.y(forDecibels: decibels, height: h))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    if start == nil { start = LongFader.position(forDecibels: decibels); onBegin() }
                    decibels = LongFader.decibels(forPosition: min(1, max(0, (start ?? 0) - Double(g.translation.height / max(h - Self.capHeight, 1)))))
                }
                .onEnded { _ in start = nil; onEnd() })
            .onTapGesture(count: 2) { onBegin(); decibels = 0; onEnd() }
        }
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue(decibels <= -119 ? "minus infinity" : String(format: "%.1f dB", decibels))
    }
}

/// The trail and the L / R bars inside a MeteredStripFader: the only part of the strip that
/// watches the meter. The printed scale between them is its own view with no inputs, so a tick
/// redraws two small canvases and nothing else.
private struct StripFaderMeters: View {
    @ObservedObject var meter: ChannelMeter
    let tint: Color
    @State private var trail = SignalTrailBox()

    var body: some View {
        // The trail moves on as the left level does (as it always has).
        let points = trail.advance(left: meter.leftDecibels, right: meter.rightDecibels)
        let l = meter.leftDecibels, r = meter.rightDecibels, hl = meter.holdLeft, hr = meter.holdRight
        ZStack {
            Canvas { ctx, size in StripFaderMeters.drawTrail(ctx, size, points: points, tint: tint) }
            StripFaderScale()
            Canvas { ctx, size in
                let mid = size.width / 2
                StripFaderMeters.bar(ctx, x: mid - 13, width: 5, decibels: l, hold: hl, height: size.height)
                StripFaderMeters.bar(ctx, x: mid + 8, width: 5, decibels: r, hold: hr, height: size.height)
            }
        }
        .allowsHitTesting(false)
    }

    /// Live signal trail: a mirrored waveform scrolling up from the bottom, oldest at the top.
    static func drawTrail(_ ctx: GraphicsContext, _ size: CGSize, points: [Double], tint: Color) {
        guard points.count > 1 else { return }
        let mid = size.width / 2
        let top = MeteredStripFader.capHeight / 2, bottom = size.height - MeteredStripFader.capHeight / 2
        let span = bottom - top
        let step = span / CGFloat(SignalTrail.capacity - 1)
        var path = Path()
        for (i, dB) in points.enumerated() {
            let y = bottom - CGFloat(points.count - 1 - i) * step
            let amp = CGFloat(min(1, pow(10, max(-90, dB) / 20)))
            let half = max(0.5, amp * (mid - 3))
            path.addRect(CGRect(x: mid - half, y: y - step / 2, width: half * 2, height: max(1, step)))
        }
        ctx.fill(path, with: .color(tint.opacity(0.35)))
    }

    private static let bands: [(lo: Double, hi: Double, color: Color)] = [
        (-120, -12, Color(red: 0.25, green: 0.85, blue: 0.3)),
        (-12, -3, Color(red: 0.95, green: 0.82, blue: 0.2)),
        (-3, 6, Analog.recordRed)
    ]

    static func bar(_ ctx: GraphicsContext, x: CGFloat, width: CGFloat, decibels dB: Double, hold: Double, height h: CGFloat) {
        let bottom = MeteredStripFader.y(forDecibels: -120, height: h), top = MeteredStripFader.y(forDecibels: 6, height: h)
        ctx.fill(Path(CGRect(x: x, y: top, width: width, height: bottom - top)), with: .color(Hardware.ink.opacity(0.06)))
        // Green to -12, yellow to -3, red above: each band filled up to the level.
        for band in bands where dB > band.lo {
            let y0 = MeteredStripFader.y(forDecibels: band.lo, height: h)
            let y1 = MeteredStripFader.y(forDecibels: min(dB, band.hi), height: h)
            ctx.fill(Path(CGRect(x: x, y: y1, width: width, height: max(0, y0 - y1))), with: .color(band.color))
        }
        if hold > -89 {
            let y = MeteredStripFader.y(forDecibels: min(hold, 6), height: h)
            ctx.fill(Path(CGRect(x: x, y: y - 0.75, width: width, height: 1.5)), with: .color(hold > -3 ? Analog.recordRed : .white))
        }
    }
}

/// MeteredStripFader's printed scale lines, numbers and slot. No inputs but the palette, so a
/// meter tick around it never redraws it.
private struct StripFaderScale: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height, mid = w / 2
            let top = MeteredStripFader.capHeight / 2, bottom = h - MeteredStripFader.capHeight / 2
            for m in MeteredStripFader.marks {
                let y = MeteredStripFader.y(forDecibels: m, height: h)
                ctx.fill(Path(CGRect(x: 2, y: y - 0.25, width: w - 4, height: 0.5)), with: .color(Hardware.ink.opacity(m == 0 ? 0.45 : 0.22)))
                let label = m > 0 ? "+\(Int(m))" : "\(Int(m))"
                ctx.draw(Text(label).font(.system(size: 6, weight: .semibold)).foregroundColor(Hardware.ink.opacity(0.6)),
                         at: CGPoint(x: 3, y: y - 1), anchor: .bottomLeading)
            }
            ctx.fill(Path(roundedRect: CGRect(x: mid - 2.5, y: top, width: 5, height: bottom - top), cornerRadius: 2.5), with: .color(.black))
            ctx.stroke(Path(roundedRect: CGRect(x: mid - 2.5, y: top, width: 5, height: bottom - top), cornerRadius: 2.5), with: .color(Hardware.ink.opacity(0.18)), lineWidth: 0.5)
        }
    }
}

/// Holds a SignalTrail across redraws without being a published state: it moves on when the
/// left level changes (one step per meter reading, as before) and is read in the same pass.
final class SignalTrailBox {
    private var trail = SignalTrail()
    private var lastLeft: Double? = nil
    func advance(left: Double, right: Double) -> [Double] {
        if lastLeft != left {
            lastLeft = left
            trail.push(max(left, right))
        }
        return trail.values
    }
}

/// The recent peak levels behind MeteredStripFader's signal trail (a small fixed ring).
struct SignalTrail {
    static let capacity = 120
    private(set) var values: [Double] = []
    mutating func push(_ decibels: Double) {
        values.append(decibels.isFinite ? decibels : -90)
        if values.count > Self.capacity { values.removeFirst(values.count - Self.capacity) }
    }
}

/// Master: L/R VU meters, MASTER OUT peak meters, output readout, MONITOR, MONO / DIM, fader.
struct MasterConsoleStrip: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    var body: some View {
        MasterConsoleBody(channelID: channelID, live: session.live(channelID), meter: clock.meter(channelID))
    }
}

private struct MasterConsoleBody: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    @ObservedObject var live: ChannelLive
    /// Passed down only (see ConsoleStripBody): the VUs, ladders and readout watch it.
    let meter: ChannelMeter
    @EnvironmentObject var session: Session
    @State private var monitor: Double = 0.9
    @State private var dim = false
    @State private var dimStore: Double = 0.9
    @State private var stripPrompt: MixerStripPrompt? = nil

    var body: some View {
        VStack(spacing: 8) {
            Text("MASTER").font(.system(size: 13, weight: .bold)).foregroundStyle(Hardware.textPrimary).frame(maxWidth: .infinity).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.surround))
                .contentShape(Rectangle())
                .dawContextMenu { MixerStripMenu(channelID: channelID, prompt: $stripPrompt) }
            VUMeterView(meter: meter, caption: "L").frame(width: 140, height: 80)
            VUMeterView(meter: meter, caption: "R").frame(width: 140, height: 80)
            // The Stereo Out's Audio FX slots, then its 500-series Efx Rack.
            MixerPluginSlots(channelID: channelID, rows: PluginSlotRows(midi: nil, audio: (session.project.master.rack.quickLoaded.count) + 1),
                             theme: .classic, scale: ConsoleStripView.mixerScale)
            Button { session.toggleRack(channelID) } label: {
                Text("RACK / EFX RACK \(live.rackCount)/\(Rack.slotCount)").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                    .frame(maxWidth: .infinity).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 2).fill(session.openRackChannelID == channelID ? Hardware.accent : Hardware.panel))
            }.buttonStyle(.plain)
            Text("MASTER OUT").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.textPrimary)
            HStack(spacing: 3) {
                MeterLEDBar(meter: meter, side: .left, segments: 22, width: 8)
                VStack(spacing: 0) { ForEach(["+6", "+3", "0", "-3", "-6", "-10", "-20", "-36", "-60"], id: \.self) { Text($0).font(.system(size: 7)).foregroundStyle(Hardware.ink.opacity(0.8)).frame(height: 15) } }
                MeterLEDBar(meter: meter, side: .right, segments: 22, width: 8)
            }.frame(height: 140)
            Text("OUTPUT").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.textPrimary)
            MeterPeakWindow(meter: meter, width: 110)
            HStack(spacing: 4) {
                Button { session.setMonoCheck(!session.monoCheck) } label: { IlluminatedKey(title: "MONO", lit: session.monoCheck, litColor: Analog.vocalAmber, width: 50, height: 24, dark: false) }.buttonStyle(.plain)
                Button { dim.toggle(); session.setMonitorLevel(dim ? monitor * 0.1 : monitor) } label: { IlluminatedKey(title: "DIM", lit: dim, litColor: Analog.vocalAmber, width: 50, height: 24, dark: false) }.buttonStyle(.plain)
            }
            // Master output is a long fader (not a knob), with the monitor level on its own fader beside it.
            HStack(alignment: .bottom, spacing: 6) {
                VStack(spacing: 3) {
                    MeteredStripFader(decibels: Binding(get: { live.faderDecibels }, set: { session.setFader(channelID, decibels: $0) }),
                                      meter: meter, tint: Analog.vocalAmber,
                                      onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Master") })
                        .frame(width: 84, height: 220)
                    Text("MASTER").font(.system(size: 8, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                }
                VStack(spacing: 3) {
                    StripFader(decibels: Binding(get: { monitor <= 0.0001 ? -90 : 20 * log10(monitor) },
                                                 set: { db in monitor = min(1, db <= -89 ? 0 : pow(10, db / 20)); if !dim { session.setMonitorLevel(monitor) } }),
                               onBegin: {}, onEnd: {})
                        .frame(width: 26, height: 220)
                    Text("MON").font(.system(size: 8, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                }
            }
            ValueWindow(text: String(format: "%.1f", live.faderDecibels), width: 70)
        }
        .padding(8)
        .frame(width: 168)
        .background(GraphitePanel())
        .mixerStripPrompts($stripPrompt, channelID: channelID)
        .onAppear { monitor = session.project.monitorLevel }
    }
}


// MARK: - Mixer strip context menu (Model/ChannelStripActions.swift)

/// The text prompts the strip menu opens (Rename, Save Patch, confirm Delete).
enum MixerStripPrompt: Identifiable, Equatable {
    case rename, savePatch, delete
    var id: Self { self }
}

/// Right-click / touch-and-hold on a mixer strip's name plate or level window.
struct MixerStripMenu: View {
    let channelID: UUID
    @Binding var prompt: MixerStripPrompt?
    @EnvironmentObject var session: Session

    var body: some View {
        let t = session.project.track(channelID)
        let isMaster = session.project.master.id == channelID
        Button { prompt = .rename } label: { Label("Rename", systemImage: "pencil") }
            .disabled(isMaster)
        Divider()
        Button { session.copyChannelStrip(channelID) } label: { Label("Copy Channel Strip Setting", systemImage: "doc.on.doc") }
        Button { session.pasteChannelStrip(channelID) } label: { Label("Paste Channel Strip Setting", systemImage: "doc.on.clipboard") }
            .disabled(!session.canPasteChannelStrip)
        Button { prompt = .savePatch } label: { Label("Save Patch", systemImage: "square.and.arrow.down") }
        let patches = session.savedPatches
        Menu("Load Patch") {
            if patches.isEmpty {
                Text("No saved patches")
            } else {
                ForEach(patches, id: \.name) { patch in
                    Button(patch.name) { session.loadChannelPatch(patch, onto: channelID) }
                }
                Divider()
                Menu("Delete Patch") {
                    ForEach(patches, id: \.name) { patch in
                        Button(patch.name, role: .destructive) { session.deleteChannelPatch(patch) }
                    }
                }
            }
            // Whole stacks (Model/TrackStackPatches.swift) come in as a new stack below this strip.
            let stacks = session.savedStackPatches
            if !stacks.isEmpty {
                Divider()
                Menu("Track Stacks") {
                    ForEach(stacks, id: \.name) { patch in
                        Button(patch.name) { session.loadStackPatch(patch, below: channelID) }
                    }
                    Divider()
                    Menu("Delete Track Stack Patch") {
                        ForEach(stacks, id: \.name) { patch in
                            Button(patch.name, role: .destructive) { session.deleteStackPatch(patch) }
                        }
                    }
                }
            }
        }
        Divider()
        if t?.hasActiveEffectPlugins == false && (t?.effectPluginCount ?? 0) > 0 {
            Button { session.setAllEffectPlugins(channelID, on: true) } label: { Label("Switch On All Effect Plug-ins", systemImage: "power") }
        } else {
            Button { session.setAllEffectPlugins(channelID, on: false) } label: { Label("Switch Off All Effect Plug-ins", systemImage: "power") }
                .disabled((t?.effectPluginCount ?? 0) == 0)
        }
        Button { session.removeInactivePlugins(channelID) } label: { Label("Remove Inactive Plug-ins", systemImage: "minus.circle") }
            .disabled(t?.hasInactiveEffectPlugins != true)
        Button { session.removeAllEffectPlugins(channelID) } label: { Label("Remove All Effect Plug-ins", systemImage: "xmark.circle") }
            .disabled((t?.effectPluginCount ?? 0) == 0)
        Button { session.removeAllSends(channelID) } label: { Label("Remove All Sends", systemImage: "arrow.uturn.right.circle") }
            .disabled(t?.hasSends != true)
        Divider()
        Button(role: .destructive) { session.resetChannelStrip(channelID) } label: { Label("Reset Channel Strip", systemImage: "arrow.counterclockwise") }
        Button(role: .destructive) { prompt = .delete } label: { Label("Delete", systemImage: "trash") }
            .disabled(!session.canDeleteChannel(channelID))
    }
}

private struct MixerStripPrompts: ViewModifier {
    @Binding var prompt: MixerStripPrompt?
    let channelID: UUID
    @EnvironmentObject var session: Session
    @State private var text = ""

    func body(content: Content) -> some View {
        let name = session.project.track(channelID)?.name ?? ""
        content
            .alert("Rename channel", isPresented: Binding(get: { prompt == .rename }, set: { if !$0 { prompt = nil } })) {
                TextField("Name", text: $text)
                Button("Rename") { session.rename(channelID, text); prompt = nil }
                Button("Cancel", role: .cancel) { prompt = nil }
            }
            .alert("Save patch", isPresented: Binding(get: { prompt == .savePatch }, set: { if !$0 { prompt = nil } })) {
                TextField("Patch name", text: $text)
                Button("Save") { session.savePatch(channelID, name: text); prompt = nil }
                Button("Cancel", role: .cancel) { prompt = nil }
            } message: {
                Text(session.project.track(channelID)?.isStackMain == true
                     ? "Saves the whole stack as one track stack patch: the main and every subtrack with their instruments, MIDI FX, Audio FX, Efx Rack, console, sends, auxes and routing."
                     : "Saves this strip's instrument, MIDI FX, Audio FX and console settings.")
            }
            .alert("Delete \(name)?", isPresented: Binding(get: { prompt == .delete }, set: { if !$0 { prompt = nil } })) {
                Button("Delete", role: .destructive) { session.deleteChannel(channelID); prompt = nil }
                Button("Cancel", role: .cancel) { prompt = nil }
            } message: { Text("Undo brings it back.") }
            .onChange(of: prompt) { p in if p == .rename || p == .savePatch { text = name } }
    }
}

extension View {
    func mixerStripPrompts(_ prompt: Binding<MixerStripPrompt?>, channelID: UUID) -> some View {
        modifier(MixerStripPrompts(prompt: prompt, channelID: channelID))
    }
}
