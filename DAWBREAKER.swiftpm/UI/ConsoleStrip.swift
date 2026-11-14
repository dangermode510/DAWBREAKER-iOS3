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
//
// The strip draws its `MixerStripState` (Model/MixerModel.swift) and never watches the session:
// it redraws only when its state changes. Moving values are leaves: each fader, knob and readout
// watches its own ChannelLive / ParameterLive, and only the meters watch the meter.

struct ConsoleStripView: View, Equatable {
    /// The strip as laid out (before the mixer scales it).
    static let naturalWidth: CGFloat = 104
    /// The mixer draws every strip (and the master) at this scale, so a strip is exactly as wide
    /// as an empty effect slot and its labels, knobs and faders grow with it.
    static let mixerScale: CGFloat = RackDrawerView.emptySlotWidth / naturalWidth
    /// Hides trim → automation mode on every strip, giving the fader that room.
    static let collapsedKey = "DAWBREAKER.MixerStripsCollapsed.v1"
    /// Fader travel with the channel section open, and with it collapsed: the collapsed fader
    /// takes the height the hidden section used, so the strip keeps its overall height.
    static let openFaderHeight: CGFloat = 150
    static let collapsedFaderHeight: CGFloat = 530
    static func faderHeight(collapsed: Bool) -> CGFloat { collapsed ? collapsedFaderHeight : openFaderHeight }

    let state: MixerStripState
    /// The MIDI FX / instrument / Audio FX slot rows every strip in this mixer shows.
    let slotRows: PluginSlotRows
    let collapsed: Bool
    /// Handed to the leaves only (they watch them).
    let live: ChannelLive
    let meter: ChannelMeter
    /// COLLAPSE / CHANNEL: this strip's channel section only (saved with the song).
    let toggleCollapsed: () -> Void
    @PaletteWatch() private var paletteWatch: ColorPalette
    @SessionRef private var session: Session
    @State private var showDynamics = false
    @State private var stripPrompt: MixerStripPrompt? = nil

    static func == (a: ConsoleStripView, b: ConsoleStripView) -> Bool {
        a.state == b.state && a.slotRows == b.slotRows && a.collapsed == b.collapsed && a.live === b.live && a.meter === b.meter
    }

    private var id: UUID { state.id }
    private func param(_ p: ParameterID) -> ParameterLive { session.live(instance: id, parameter: p) }

    var body: some View {
        VStack(spacing: 5) {
            // Name plate (a track stack's main: the folder's disclosure arrow first, Model/MixerFolders.swift)
            namePlate
                .frame(maxWidth: .infinity).frame(height: 22)
                .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.surround))
                .contentShape(Rectangle())
                .modifier(StripHandle(id: id, prompt: $stripPrompt))
            tile
            // The plug-in slots: MIDI FX, the instrument, Audio FX (UI/MixerPluginSlots.swift).
            MixerPluginSlots(state: state, rows: slotRows, theme: .classic, scale: ConsoleStripView.mixerScale)
            rackKey
            // Collapse / expand this strip's channel section (trim → automation mode), and
            // the console ON key beside it (Model/ChannelConsole.swift): off skips the built-in
            // DESK and Console E DSP, open or collapsed. The section is a folder: it drops down
            // under its key and slides back up into it (UI/Motion.swift).
            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    Button(action: toggleCollapsed) {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
                                .rotationEffect(.degrees(collapsed ? 0 : 180))
                            Text(collapsed ? "CHANNEL" : "COLLAPSE").font(.system(size: 7, weight: .bold))
                        }
                        .foregroundStyle(Analog.engraving)
                        .frame(maxWidth: .infinity).frame(height: 16)
                        .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.shade(0.12)))
                    }.buttonStyle(.plain).accessibilityLabel(collapsed ? "Show channel section" : "Collapse channel section")
                    ConsolePowerKeyClassic(channelID: id, live: param(ChannelConsole.offID), width: 30, height: 16)
                }
                .zIndex(1)
                DropDown(open: !collapsed) { channelSection.padding(.top, 5) }
            }
            keys
            // Long fader; the meters and the live signal sit INSIDE its track, on its scale lines.
            Watching(live) {
                MeteredStripFader(decibels: Binding(get: { live.faderDecibels }, set: { session.setFader(id, decibels: $0) }),
                                  meter: meter, tint: state.color.color,
                                  onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Volume") })
            }
            .frame(width: 84, height: ConsoleStripView.faderHeight(collapsed: collapsed))
            // The strip's foot (name plate is at the bottom): moves the track, same menu.
            Watching(live) { ValueWindow(text: StripLevel.text(live.faderDecibels), width: 70) }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .modifier(StripHandle(id: id, prompt: $stripPrompt))
        }
        .padding(6)
        .frame(width: ConsoleStripView.naturalWidth)
        .background(DAWPlatinumPlate(corner: 2))
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(FocusInk.edge(selected: state.selected, focused: state.focused, accent: Hardware.accent), lineWidth: 2))
        .accessibilityAddTraits(state.selected ? .isSelected : [])
        .onTapGesture { session.clickStrip(id) }   // Shift-click: several tracks
        .mixerStripPrompts($stripPrompt, state: state)
        .sheet(isPresented: $showDynamics) {
            VStack(spacing: 10) {
                Text("\(state.name) — CONSOLE CHANNEL (DESK)").font(Hardware.label(11)).foregroundStyle(Hardware.textPrimary)
                if let layout = ApprovedFaces.layout(for: "danger.desk") {
                    ApprovedFaceView(instanceID: id, layout: layout, descriptor: DeskModule.descriptor, height: 620)
                        .pluginFace()
                }
                Text("Built-in: after the input trim, before the eight Audio FX inserts.").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                Button("Done") { showDynamics = false }.font(Hardware.label(11)).foregroundStyle(Hardware.accent).frame(minHeight: 44)
            }
            .padding(20)
            .background(Hardware.popover)
            .sessionScene(session)
            .paletteScene()
        }
    }

    // MARK: Parts

    /// The name, after the folder arrow on a track stack's main.
    @ViewBuilder private var namePlate: some View {
        let nameText = Text(state.name).font(.system(size: 12, weight: .bold)).foregroundStyle(Hardware.textPrimary)
        if state.isStackMain {
            HStack(spacing: 0) {
                MixerFolderArrow(mainID: id, collapsed: state.stackCollapsed, size: 10, hit: 22, ink: Hardware.textPrimary)
                nameText.lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 4)
            }
        } else {
            nameText.lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    /// Clip preview, a stack main's sum, or a return's routing.
    @ViewBuilder private var tile: some View {
        if let kind = state.stackKind {
            plate(kind.title.uppercased(), "\(state.stackTrackCount) TRACKS → ST OUT")
        } else if state.isBus {
            plate("AUX → \(state.returnPlugin ?? "EMPTY")", "SEND \((state.busIndex ?? 0) + 1)")
        } else {
            ClipTile(trackID: id, kind: state.kind, color: state.color, clip: state.clip, armedAudio: state.armed && state.kind == .audio).frame(height: 34)
        }
    }

    private func plate(_ top: String, _ bottom: String) -> some View {
        VStack(spacing: 1) {
            Text(top).font(.system(size: 8, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
            Text(bottom).font(.system(size: 7)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity).frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.shade(0.85)))
    }

    /// RACK / EFX RACK n/8: the 500-series bays, after the Audio FX (a Folder Stack's main hosts
    /// no plug-ins: same-size plate).
    @ViewBuilder private var rackKey: some View {
        if !state.canHostPlugins {
            Text("NO PLUG-INS").font(.system(size: 8, weight: .bold)).foregroundStyle(Hardware.textSecondary)
                .frame(maxWidth: .infinity).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.panel.opacity(0.5)))
        } else {
            Button { session.toggleRack(id) } label: {
                VStack(spacing: 0) {
                    Text("RACK /").font(.system(size: 8, weight: .bold))
                    Text("EFX RACK \(state.rackCount)/\(Rack.slotCount)").font(.system(size: 8, weight: .bold))
                }
                .foregroundStyle(state.rackOpen ? Color.black : Hardware.ink)
                .frame(maxWidth: .infinity).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 2).fill(state.rackOpen ? Hardware.accent : Hardware.panel))
            }.buttonStyle(.plain).accessibilityLabel("Rack, audio effects \(state.rackCount) of 8")
        }
    }

    /// M S I R: four equal places on every strip (an empty place where a channel has no I or R),
    /// so the keys line up across the mixer.
    private var keys: some View {
        HStack(spacing: 2) {
            Button { session.setMute(id, !state.mute) } label: { IlluminatedKey(title: "M", lit: state.mute, litColor: Analog.audioBlue, width: 21, height: 22, dark: false) }.buttonStyle(.plain)
            Button { session.setSolo(id, !state.solo) } label: { IlluminatedKey(title: "S", lit: state.solo, litColor: Analog.vocalAmber, width: 21, height: 22, dark: false) }.buttonStyle(.plain)
            if state.hasMonitorKey {
                MonitorKeyClassic(channelID: id, name: state.name, state: state.monitorKey, hold: state.monitorHold, width: 21, height: 22)
            } else {
                Color.clear.frame(width: 21, height: 22)
            }
            if !state.isBus {
                Button { session.select(id); session.toggleRecord() } label: {
                    IlluminatedKey(title: "R", lit: state.armed, litColor: Analog.recordRed, width: 21, height: 22, dark: false)
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Analog.recordRed.opacity(0.7)))
                }.buttonStyle(.plain)
            } else {
                Color.clear.frame(width: 21, height: 22)
            }
        }
    }

    /// The channel section (trim → automation mode) under COLLAPSE / CHANNEL.
    private var channelSection: some View {
        VStack(spacing: 5) {
            // Input trim
            Watching(live) {
                VStack(spacing: 1) {
                    HStack(spacing: 2) {
                        Text("-20").font(.system(size: 6)); Spacer()
                        ColorKnob(value: Binding(get: { (live.trimDecibels + 20) / 40 }, set: { session.setTrim(id, decibels: $0 * 40 - 20) }),
                                  color: Analog.cream, size: 30, onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Trim") },
                                  name: "Trim", format: { String(format: "%+.1f dB", $0 * 40 - 20) })
                        Spacer(); Text("+20").font(.system(size: 6))
                    }.foregroundStyle(Analog.engraving)
                    ValueWindow(text: String(format: "%.1f", live.trimDecibels), width: 38)
                }
            }
            // The console section (HPF → LF): built only while the console ON key is on.
            if state.consoleOn {
                VStack(spacing: 5) {
                    HStack(spacing: 3) {
                        caption("HPF", width: 22)
                        ConsoleKnob(channelID: id, live: param("desk.hpf"), spec: DeskModule.descriptor.spec("desk.hpf")!, color: Hardware.popover, size: 20)
                        ParamWindow(live: param("desk.hpf"), width: 38) { ConsoleStripView.hzText($0, off: 20) }
                    }
                    dynamics
                    eqRow("HF", gain: "desk.hf.gain", freq: "desk.hf.freq", color: Analog.hf)
                    eqRow("HMF", gain: "desk.hmf.gain", freq: "desk.hmf.freq", color: Analog.hmf)
                    eqRow("LMF", gain: "desk.lmf.gain", freq: "desk.lmf.freq", color: Analog.lmf)
                    eqRow("LF", gain: "desk.lf.gain", freq: "desk.lf.freq", color: Analog.lf)
                }
            }
            // AUX 1 / AUX 2 (a Summing Stack's main sends like a track)
            if state.hasSends {
                ForEach(0..<MixerSend.rows, id: \.self) { (i: Int) in auxRow(i) }
            }
            Watching(live) {
                HStack(spacing: 2) {
                    Text(live.immersivePlaced ? "3D" : "PAN").font(.system(size: 7, weight: .bold)).foregroundStyle(Analog.engraving).frame(width: 26, alignment: .leading)
                    if live.immersivePlaced {
                        ImmersivePuck(channelID: id, live: live, size: 24)
                        Text(ImmersiveAxis.x.text(live.immersive.x)).font(.system(size: 8, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Analog.engraving).frame(minWidth: 24)
                    } else {
                        ColorKnob(value: Binding(get: { (live.pan + 1) / 2 }, set: { session.setPan(id, $0 * 2 - 1) }),
                                  color: Hardware.popover, size: 24, onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Pan") },
                                  name: "Pan", format: { PanReadout.text($0 * 2 - 1) })
                        PanValueText(pan: live.pan, size: 8)
                    }
                    Spacer(minLength: 0)
                }
            }
            automationMenu
        }
    }

    /// Dynamics: COMP knob + COMP / GATE lamps; DYN opens the full DESK face.
    private var dynamics: some View {
        let off = param(ChannelConsole.offID), compIn = param("desk.comp.in"), thresh = param("desk.comp.thresh"), gateIn = param("desk.gate.in")
        return HStack(spacing: 4) {
            VStack(spacing: 0) {
                Text("COMP").font(.system(size: 6, weight: .bold)).foregroundStyle(Analog.engraving)
                // 0 = compressor out; turning it up switches it in and lowers the threshold.
                Watching(compIn) {
                    Watching(thresh) {
                        ColorKnob(value: Binding(get: { compIn.value < 0.5 ? 0 : min(1, max(0, -thresh.value / 40)) }, set: { setComp($0) }),
                                  color: Hardware.popover, size: 22,
                                  onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Comp") }, defaultValue: 0, name: "Comp")
                    }
                }
            }
            Watching(off) {
                Watching(compIn) { MeterGate(meter) { ConsoleGRLamp(label: "COMP", on: off.value <= 0.5 && compIn.value >= 0.5, meter: $0) } }
            }
            Watching(off) {
                Watching(gateIn) { MeterGate(meter) { ConsoleGRLamp(label: "GATE", on: off.value <= 0.5 && gateIn.value >= 0.5, meter: $0) } }
            }
            Button { showDynamics = true } label: {
                Text("DYN").font(.system(size: 7, weight: .bold)).foregroundStyle(Hardware.textPrimary).frame(width: 22, height: 18)
                    .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.panel))
            }.buttonStyle(.plain).accessibilityLabel("Dynamics detail")
        }
    }

    private func setComp(_ v: Double) {
        session.setParameter(instance: id, "desk.comp.in", value: v > 0.01 ? 1 : 0)
        session.setParameter(instance: id, "desk.comp.thresh", value: -v * 40)
    }

    /// One send slot row: the aux it feeds (any aux), its knob and mode ring; an empty slot
    /// offers the auxes to send to.
    @ViewBuilder private func auxRow(_ i: Int) -> some View {
        if let send = state.send(i) {
            let b = send.bus
            Watching(live) {
                let level: Double = live.sends.count > b ? live.sends[b] : 0
                HStack(spacing: 2) {
                    Text("BUS \(b + 1)").font(.system(size: 7, weight: .bold)).foregroundStyle(Analog.engraving)
                        .lineLimit(1).minimumScaleFactor(0.6).frame(width: 26, alignment: .leading)
                    ColorKnob(value: Binding(get: { live.sends.count > b ? live.sends[b] : 0 }, set: { session.setSend(id, index: b, level: $0) }),
                              color: Analog.aux, size: 24, onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Send") }, defaultValue: 0,
                              name: "Send to Bus \(b + 1)", format: SendLevel.text)
                    // The send's mode ring (tap: Post Pan · Post Fader · Pre Fader).
                    SendModeButton(channelID: id, bus: b, mode: send.mode, size: 10, hit: 20, dim: level <= 0)
                    Spacer(minLength: 0)
                }
            }
        } else {
            SendAssignMenu(channelID: id) {
                Text("+ SEND").font(.system(size: 7, weight: .bold)).foregroundStyle(Analog.engraving)
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                    .contentShape(Rectangle())
            }
        }
    }

    @ViewBuilder private var automationMenu: some View {
        if !state.isMaster {
            let mode = state.automationMode
            Menu {
                ForEach(AutomationMode.allCases, id: \.self) { m in Button(m.rawValue) { session.setAutomationMode(id, m) } }
            } label: {
                HStack { Text(mode.rawValue).font(.system(size: 10, weight: .bold)); Spacer(); Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)) }
                    .foregroundStyle(Hardware.textPrimary).padding(.horizontal, 6).frame(height: 20)
                    .background(RoundedRectangle(cornerRadius: 2).fill(mode == .latch ? Analog.recordRed : (mode == .read ? Analog.midiGreen.darker(0.2) : Color.gray.opacity(0.5))))
            }
        }
    }

    private func eqRow(_ label: String, gain: ParameterID, freq: ParameterID, color: Color) -> some View {
        HStack(spacing: 2) {
            caption(label, width: 20)
            ConsoleKnob(channelID: id, live: param(gain), spec: DeskModule.descriptor.spec(gain)!, color: color, size: 24)
            VStack(spacing: 1) {
                ConsoleKnob(channelID: id, live: param(freq), spec: DeskModule.descriptor.spec(freq)!, color: Hardware.popover, size: 18)
                ParamWindow(live: param(freq), width: 32) { ConsoleStripView.hzText($0) }
            }
        }
    }

    private func caption(_ t: String, width: CGFloat) -> some View {
        Text(t).font(.system(size: 7, weight: .bold)).foregroundStyle(Analog.engraving).frame(width: width, alignment: .leading)
    }

    static func hzText(_ v: Double, off: Double? = nil) -> String {
        if let off, v <= off + 0.5 { return "OFF" }
        return v >= 1000 ? String(format: "%.1fk", v / 1000) : String(format: "%.0f", v)
    }
}

/// The level readout under a fader: "-∞" at the bottom.
enum StripLevel {
    static func text(_ dB: Double, signed: Bool = false) -> String {
        dB <= -119 ? "-∞" : String(format: signed ? "%+.1f" : "%.1f", dB)
    }
}

/// A name plate or foot: hold, then drag sideways to move the track (the mixer is drawn scaled,
/// so the drag is converted back to strip widths); right-click / two-finger tap for the strip menu.
/// Returns aren't in the track list, so holding theirs does nothing.
private struct StripHandle: ViewModifier {
    let id: UUID
    @Binding var prompt: MixerStripPrompt?
    @SessionRef private var session: Session
    func body(content: Content) -> some View {
        content
            .trackReorderHandle(id, axis: .horizontal, scale: ConsoleStripView.mixerScale) {
                session.mixerReorderRows(stripLength: Double(ConsoleStripView.naturalWidth + 3))
            }
            .dawContextMenu { MixerStripMenu(channelID: id, prompt: $prompt) }
    }
}

/// A console knob bound to a ParameterLive through the parameter map's own taper.
private struct ConsoleKnob: View {
    let channelID: UUID
    @ObservedObject var live: ParameterLive
    let spec: ParameterSpec
    let color: Color
    let size: CGFloat
    @SessionRef private var session: Session
    var body: some View {
        ColorKnob(value: Binding(get: { spec.normalized(live.value) }, set: { session.setParameter(instance: channelID, spec.id, value: spec.denormalized($0)) }),
                  color: color, size: size, onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: spec.label) },
                  defaultValue: spec.normalized(spec.defaultValue), name: spec.label,
                  format: { spec.formatted(spec.denormalized($0)) })
    }
}

/// A value window that watches one parameter.
private struct ParamWindow: View {
    @ObservedObject var live: ParameterLive
    let width: CGFloat
    let text: (Double) -> String
    var body: some View { ValueWindow(text: text(live.value), width: width) }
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
                    guard PressDown.grabMayStart(started: start != nil) else { return }
                    if start == nil { start = LongFader.position(forDecibels: decibels); onBegin() }
                    decibels = LongFader.decibels(forPosition: min(1, max(0, (start ?? 0) - Double(g.translation.height / max(h - capH, 1)))))
                }
                .onEnded { _ in if start != nil { start = nil; onEnd() } })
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
                MeterGate(meter) { StripFaderMeters(meter: $0, tint: tint) }
                IvoryCap(width: min(30, w * 0.4), height: Self.capHeight)
                    .position(x: w / 2, y: Self.y(forDecibels: decibels, height: h))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    guard PressDown.grabMayStart(started: start != nil) else { return }
                    if start == nil { start = LongFader.position(forDecibels: decibels); onBegin() }
                    decibels = LongFader.decibels(forPosition: min(1, max(0, (start ?? 0) - Double(g.translation.height / max(h - Self.capHeight, 1)))))
                }
                .onEnded { _ in if start != nil { start = nil; onEnd() } })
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
        // The trail moves on as the left level does (as it always has). The canvas reads the
        // ring in place: nothing is copied or allocated per meter tick.
        trail.advance(left: meter.leftDecibels, right: meter.rightDecibels)
        let ring = trail.trail
        let l = meter.leftDecibels, r = meter.rightDecibels, hl = meter.holdLeft, hr = meter.holdRight
        return ZStack {
            Canvas { ctx, size in StripFaderMeters.drawTrail(ctx, size, trail: ring, tint: tint) }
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
    static func drawTrail(_ ctx: GraphicsContext, _ size: CGSize, trail: SignalTrail, tint: Color) {
        let count = trail.count
        guard count > 1 else { return }
        let mid = size.width / 2
        let top = MeteredStripFader.capHeight / 2, bottom = size.height - MeteredStripFader.capHeight / 2
        let step = (bottom - top) / CGFloat(SignalTrail.capacity - 1)
        var path = Path()
        for i in 0..<count {
            let y = bottom - CGFloat(count - 1 - i) * step
            let half = max(0.5, CGFloat(trail.amplitude(i)) * (mid - 3))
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
    let trail = SignalTrail()
    private var lastLeft: Double? = nil
    func advance(left: Double, right: Double) {
        guard lastLeft != left else { return }
        lastLeft = left
        trail.push(max(left, right))
    }
}

/// The recent peak levels behind MeteredStripFader's signal trail: a fixed ring of amplitudes
/// (0…1), each worked out once when it arrives. Pushing never allocates or shifts memory, and
/// the trail canvas reads it where it is (every strip redraws its trail on each meter tick).
final class SignalTrail {
    static let capacity = 120
    private var ring = [Float](repeating: 0, count: SignalTrail.capacity)
    private var head = 0
    private(set) var count = 0

    func push(_ decibels: Double) {
        let dB = decibels.isFinite ? max(-90, decibels) : -90
        ring[head] = Float(min(1, pow(10, dB / 20)))
        head = head == Self.capacity - 1 ? 0 : head + 1
        if count < Self.capacity { count += 1 }
    }

    /// The `i`th oldest amplitude held (0 = oldest).
    func amplitude(_ i: Int) -> Float {
        let start = head - count
        let at = start + i
        return ring[at < 0 ? at + Self.capacity : at]
    }
}


/// Master: L/R VU meters, MASTER OUT peak meters, output readout, MONITOR, MONO / DIM, fader.
struct MasterConsoleStrip: View, Equatable {
    let state: MixerStripState
    let slotRows: PluginSlotRows
    let monoCheck: Bool
    let live: ChannelLive
    /// Handed down only: the VUs, ladders and readout watch it.
    let meter: ChannelMeter
    @PaletteWatch() private var paletteWatch: ColorPalette
    @SessionRef private var session: Session
    @State private var monitor: Double = 0.9
    @State private var dim = false
    @State private var stripPrompt: MixerStripPrompt? = nil

    static func == (a: MasterConsoleStrip, b: MasterConsoleStrip) -> Bool {
        a.state == b.state && a.slotRows == b.slotRows && a.monoCheck == b.monoCheck && a.live === b.live && a.meter === b.meter
    }

    var body: some View {
        let id = state.id
        VStack(spacing: 8) {
            Text("MASTER").font(.system(size: 13, weight: .bold)).foregroundStyle(Hardware.textPrimary).frame(maxWidth: .infinity).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.surround))
                .contentShape(Rectangle())
                .dawContextMenu { MixerStripMenu(channelID: id, prompt: $stripPrompt) }
            VUMeterView(meter: meter, caption: "L").frame(width: 140, height: 80)
            VUMeterView(meter: meter, caption: "R").frame(width: 140, height: 80)
            // The Stereo Out's Audio FX slots, then its 500-series Efx Rack.
            MixerPluginSlots(state: state, rows: slotRows, theme: .classic, scale: ConsoleStripView.mixerScale)
            Button { session.toggleRack(id) } label: {
                Text("RACK / EFX RACK \(state.rackCount)/\(Rack.slotCount)").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                    .frame(maxWidth: .infinity).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 2).fill(state.rackOpen ? Hardware.accent : Hardware.panel))
            }.buttonStyle(.plain)
            Text("MASTER OUT").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.textPrimary)
            // The labels sit exactly where the ladders light for them (EvenMeterScale.masterOut).
            HStack(spacing: 3) {
                MeterLEDBar(meter: meter, side: .left, segments: 22, width: 8, scale: .masterOut)
                MasterOutScaleLabels()
                MeterLEDBar(meter: meter, side: .right, segments: 22, width: 8, scale: .masterOut)
            }.frame(height: 140)
            Text("OUTPUT").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.textPrimary)
            MeterPeakWindow(meter: meter, width: 110)
            HStack(spacing: 4) {
                Button { session.setMonoCheck(!monoCheck) } label: { IlluminatedKey(title: "MONO", lit: monoCheck, litColor: Analog.vocalAmber, width: 50, height: 24, dark: false) }.buttonStyle(.plain)
                Button { dim.toggle(); session.setMonitorLevel(dim ? monitor * 0.1 : monitor) } label: { IlluminatedKey(title: "DIM", lit: dim, litColor: Analog.vocalAmber, width: 50, height: 24, dark: false) }.buttonStyle(.plain)
            }
            // Master output is a long fader (not a knob), with the monitor level on its own fader beside it.
            HStack(alignment: .bottom, spacing: 6) {
                VStack(spacing: 3) {
                    Watching(live) {
                        MeteredStripFader(decibels: Binding(get: { live.faderDecibels }, set: { session.setFader(id, decibels: $0) }),
                                          meter: meter, tint: Analog.vocalAmber,
                                          onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Master") })
                    }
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
            Watching(live) { ValueWindow(text: StripLevel.text(live.faderDecibels) + " dB", width: 70) }
        }
        .padding(8)
        .frame(width: 168)
        .background(GraphitePanel())
        .mixerStripPrompts($stripPrompt, state: state)
        .onAppear { monitor = session.project.monitorLevel }
    }
}
