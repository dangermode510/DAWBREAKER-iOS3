// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Shift-M: the Modulation window
//
// Built like Strip Silence (UI/StripSilenceWindow.swift): the same glass, title bar, ✕, move and
// resize, remembered place (Session.modulationFrame). It shows the focused track's modulators
// (Model/Modulation.swift) and follows the focus. ADD puts in a source; each source is a card
// with a live meter, its own settings, CONNECT (then move any control on the track to wire it)
// and its routes: the control it moves, DEPTH, ± (both ways round the value) or + (one way),
// INVERT, CURVE and ✕. Every change is one undo step (a slider drag too); the engine hears a
// slider as it moves. The meters read the engine's plan 30 times a second, only while the
// window is open. Rules: Model/ModulationRules.swift; the work: Model/Session+Modulation.swift
// and Model/Session+ModulationWindow.swift.

/// Draws the window while it is open; takes no touches outside the window itself.
struct ModulationLayer: View {
    @EnvironmentObject var session: Session

    var body: some View {
        GeometryReader { geo in
            if session.modulationOpen && !session.popUpsHidden {
                ModulationWindow(session: session, bounds: geo.size)
                    .transition(.popUpWindow(edge: .trailing))
            }
        }
        .motion(.window, open: session.modulationOpen)
        .motion(.window, open: !session.popUpsHidden)
    }
}

struct ModulationWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var session: Session
    /// A slider drag changes the song without publishing it; this redraws the window per step.
    @ObservedObject private var edits: ModulationEdits
    let bounds: CGSize

    init(session: Session, bounds: CGSize) {
        self.session = session
        self.bounds = bounds
        _edits = ObservedObject(wrappedValue: session.modulationEdits)
    }

    private typealias G = ModulationWindowGeometry

    private var saved: CGRect {
        G.clamp(session.modulationFrame ?? G.defaultFrame(in: bounds), in: bounds)
    }

    var body: some View {
        FloatingWindowFrame(frame: saved,
                            handles: WindowHandles(titleHeight: G.titleHeight, edge: G.edge, bottom: G.edge,
                                                   grip: .soft, name: "Modulation"),
                            dragged: { G.dragged($0, handle: $1, by: $2, in: bounds) },
                            ended: { session.modulationFrame = $0 }) { f, mover in
            window(f, mover)
        }
        .onChange(of: bounds) { _ in
            if let r = session.modulationFrame {
                let c = G.clamp(r, in: bounds)
                if c != r { session.modulationFrame = c }
            }
        }
    }

    private func window(_ f: CGRect, _ mover: WindowMover) -> some View {
        let corner: CGFloat = 12
        return VStack(spacing: 0) {
            titleBar(mover)
            Group {
                if let id = session.modulationTrackID, let track = session.project.track(id) {
                    ScrollView(.vertical) { ModulationRackView(session: session, channel: id, track: track) }
                } else {
                    Text("Focus a track, an aux or the master to modulate it.")
                        .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped().dawMenuClip().contentShape(Rectangle())
            .padding(.horizontal, G.edge)
            .padding(.bottom, G.edge)
        }
        .frame(width: f.width, height: f.height)
        .windowBody(corner: corner)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Neu.rim(paletteWatch), lineWidth: 1).allowsHitTesting(false))
        .shieldsGestures()
        .floatingWindow(.window(.modulation))
        .windowShade(corner: corner, opacity: 0.5, radius: 18, y: 8)
    }

    private func titleBar(_ mover: WindowMover) -> some View {
        let name = session.modulationTrackID.flatMap { session.project.track($0)?.name } ?? ""
        return HStack(alignment: .center, spacing: 8) {
            Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
            Text("Modulation").font(.system(size: 15, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(Hardware.textSecondary)
                .lineLimit(1).truncationMode(.middle)
            HelpButton(window: "Modulation")
            Spacer(minLength: 4)
            Button { session.closeModulationWindow() } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(paletteWatch.textPrimary)
                    .frame(width: 44, height: 28)
                    .neuRaised(paletteWatch.control, corner: 6, depth: 1.5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close the Modulation window")
        }
        .padding(.horizontal, 12)
        .frame(height: G.titleHeight)
        .background(NeuBar(fill: paletteWatch.panel))
        .contentShape(Rectangle())
        .gesture(mover.gesture(.move))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Modulation window. Drag to move")
    }
}

/// The track's sources, each with its routes, and the ADD menu.
private struct ModulationRackView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let session: Session
    let channel: UUID
    let track: Track

    var body: some View {
        VStack(alignment: .leading, spacing: ModulationWindowGeometry.gap) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(ModSourceKind.allCases, id: \.self) { kind in
                        Button(kind.label) { _ = session.addModSource(channel, kind) }
                    }
                } label: {
                    Label("ADD", systemImage: "plus").font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Hardware.onAccent)
                        .padding(.horizontal, 12).frame(minHeight: 30)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(paletteWatch.accent))
                }
                .disabled(track.modulation.sources.count >= ModRack.maxSources)
                .accessibilityLabel("Add a modulator")
                Text("\(track.modulation.sources.count) of \(ModRack.maxSources) · \(track.modulation.routes.count) routes")
                    .font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(Hardware.textSecondary)
                Spacer(minLength: 0)
            }
            if track.modulation.sources.isEmpty {
                Text("ADD a modulator, then press its CONNECT and move a control on this channel, or drag its name onto a knob.")
                    .font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(track.modulation.sources) { source in
                ModSourceCard(session: session, channel: channel, track: track, source: source)
            }
        }
        .padding(.top, ModulationWindowGeometry.gap)
    }
}

/// One source: its name, meter, CONNECT, settings and routes.
private struct ModSourceCard: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let session: Session
    let channel: UUID
    let track: Track
    let source: ModSource

    private var picking: Bool { session.modulationPick == ModulationPick(channel: channel, source: source.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            ModSourceSettingsView(session: session, channel: channel, source: source)
            let routes = track.modulation.routes(from: source.id)
            if !routes.isEmpty {
                Text("MOVES").font(.system(size: 10, weight: .semibold)).kerning(1.4).foregroundStyle(Hardware.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(routes) { route in
                    ModRouteRow(session: session, channel: channel, track: track, route: route)
                }
            }
            addRouteMenu(routes)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Hardware.windowPlate))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(picking ? paletteWatch.accent : .clear, lineWidth: 1.5).allowsHitTesting(false))
    }

    private var header: some View {
        HStack(spacing: 8) {
            // The name is the drag handle: drop it on a knob of this channel to connect.
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal").font(.system(size: 10, weight: .bold)).foregroundStyle(Hardware.textSecondary)
                Text(source.name).font(.system(size: 13, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(minWidth: 70, minHeight: 28, alignment: .leading)
            .contentShape(Rectangle())
            .onDrag { NSItemProvider(object: ModulationDrag.payload(channel: channel, source: source.id) as NSString) }
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint("Drag onto a knob of this channel to connect")
            ModSourceMeter(session: session, channel: channel, source: source.id, fill: paletteWatch.accent)
                .frame(height: 8)
            Button { session.toggleModulationPick(channel: channel, source: source.id) } label: {
                Text(picking ? "MOVE A CONTROL" : "CONNECT").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(picking ? Hardware.onAccent : Hardware.textPrimary)
                    .lineLimit(1)
                    .padding(.horizontal, 10).frame(minHeight: 28)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(picking ? paletteWatch.accent : paletteWatch.control))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(picking ? "Connecting: move a control on this track, or press to stop" : "Connect \(source.name) to a control")
            Button { session.removeModSource(channel, source.id) } label: {
                Image(systemName: "trash").font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                    .frame(width: 32, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(source.name)")
        }
    }

    /// Every control of the track this source doesn't move yet.
    private func addRouteMenu(_ routes: [ModRoute]) -> some View {
        let taken = Set(routes.map(\.target))
        let targets = session.modulatableTargets(channel).filter {
            !taken.contains($0) && track.modulation.allows(source: source.id, target: $0, instrumentInstance: track.instrument?.instanceID)
        }
        return Menu {
            ForEach(targets, id: \.self) { t in
                Button(session.automationLabel(t, in: track)) { _ = session.connectModulation(channel, source: source.id, to: t) }
            }
        } label: {
            Label("Route to…", systemImage: "arrow.turn.down.right").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Hardware.textSecondary).frame(minHeight: 26)
        }
        .disabled(targets.isEmpty || track.modulation.routes.count >= ModRack.maxRoutes)
        .accessibilityLabel("Route \(source.name) to a control")
    }
}

/// The source's value now, 0…1, read from the engine 30 times a second.
private struct ModSourceMeter: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let session: Session
    let channel: UUID
    let source: UUID
    let fill: Color
    @State private var motion = ModulationMotion()

    var body: some View {
        let (s, c, id, m) = (session, channel, source, motion)
        RestingTimeline(minimumInterval: 1.0 / 30, moving: { m.moved(s.modSourceValue(c, id)) }) { _ in
            let v = session.modSourceValue(channel, source)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(paletteWatch.well)
                    Capsule().fill(v == nil ? Hardware.textSecondary.opacity(0.4) : fill)
                        .frame(width: max(4, geo.size.width * CGFloat(v ?? 0)))
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Level")
        .accessibilityValue(session.modSourceValue(channel, source).map { "\(Int($0 * 100)) percent" } ?? "Not routed")
    }
}

/// A source's own settings, by kind.
private struct ModSourceSettingsView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let session: Session
    let channel: UUID
    let source: ModSource

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if source.kind.isTimed { timing }
            switch source.kind {
            case .lfo:
                choiceRow("Wave", ModWave.allCases.map { ($0.label, $0) }, source.wave) { w in
                    session.updateModSource(channel, source.id, "Wave") { $0.wave = w }
                }
            case .random:
                switchRow("Glide", source.smoothRandom) { on in session.updateModSource(channel, source.id, "Random Glide") { $0.smoothRandom = on } }
            case .steps:
                ModStepsEditor(session: session, channel: channel, source: source, fill: paletteWatch.accent)
                    .frame(height: 56)
                choiceRow("Steps", (1...16).map { ("\($0)", $0) }, source.stepCount) { n in
                    session.updateModSource(channel, source.id, "Steps") { $0.stepCount = n }
                }
                slider("Glide", source.glide, ModSliderLaw.linear(0, 1), "Glide") { s, v in s.glide = v }
            case .shape:
                ModShapeEditor(session: session, channel: channel, source: source, fill: paletteWatch.accent)
                    .frame(height: 64)
                switchRow("Loop", source.loops) { on in session.updateModSource(channel, source.id, on ? "Shape Loops" : "Shape Once per Note") { $0.loops = on } }
            case .envelope:
                slider("Attack", source.attack, ModSliderLaw.seconds, "Attack") { s, v in s.attack = v }
                slider("Decay", source.decay, ModSliderLaw.seconds, "Decay") { s, v in s.decay = v }
                slider("Sustain", source.sustain, ModSliderLaw.linear(0, 1), "Sustain") { s, v in s.sustain = v }
                slider("Release", source.release, ModSliderLaw.seconds, "Release") { s, v in s.release = v }
            case .follower:
                slider("Attack", source.attack, ModSliderLaw.seconds, "Attack") { s, v in s.attack = v }
                slider("Release", source.release, ModSliderLaw.seconds, "Release") { s, v in s.release = v }
            case .sidechain:
                // KEY: another track or an aux (its sound after its plug-ins, before its fader).
                let keys: [(String, UUID?)] = [("None", nil)]
                    + (session.project.tracks + session.project.buses).filter { $0.id != channel && $0.id != session.project.master.id }.map { ($0.name, $0.id) }
                choiceRow("Key", keys, source.keySource) { k in
                    session.updateModSource(channel, source.id, "Sidechain Key") { $0.keySource = k }
                }
                slider("Attack", source.attack, ModSliderLaw.seconds, "Attack") { s, v in s.attack = v }
                slider("Release", source.release, ModSliderLaw.seconds, "Release") { s, v in s.release = v }
            case .macro:
                macro
            case .velocity, .pitch, .pressure:
                Text(source.kind == .velocity ? "Each note's velocity." : source.kind == .pitch ? "Each note's pitch, low to high." : "Key and channel pressure.")
                    .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
            }
            slider("Smooth", source.smoothing, ModSliderLaw.smoothing, "Smoothing") { s, v in s.smoothing = v }
        }
    }

    @ViewBuilder private var timing: some View {
        switchRow("Sync", source.sync) { on in session.updateModSource(channel, source.id, on ? "Sync to Tempo" : "Free Rate") { $0.sync = on } }
        if source.sync {
            choiceRow("Rate", ModSliderLaw.noteLengths.map { ($0.label, $0.beats) }, source.syncBeats) { b in
                session.updateModSource(channel, source.id, "Rate") { $0.syncBeats = b }
            }
        } else {
            slider("Rate", source.rateHz, ModSliderLaw.hertz, "Rate") { s, v in s.rateHz = v }
        }
        slider("Phase", source.phase, ModSliderLaw.phase, "Phase") { s, v in s.phase = v }
    }

    private var macro: some View {
        row("Value") { ModMacroSlider(session: session, channel: channel, source: source, fill: paletteWatch.accent) }
    }

    // MARK: Rows

    private func row<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.85)
                .frame(width: 64, alignment: .leading)
            content()
        }
    }

    private func slider(_ label: String, _ value: Double, _ law: ModSliderLaw, _ undo: String,
                        _ set: @escaping (inout ModSource, Double) -> Void) -> some View {
        let id = source.id
        return row(label) {
            AltHSlider(value: law.position(value),
                       onChange: { p in
                           let v = law.value(p)
                           session.moveModulation(channel) { rack in
                               if let i = rack.sources.firstIndex(where: { $0.id == id }) { set(&rack.sources[i], v) }
                           }
                       },
                       fill: paletteWatch.accent, defaultValue: law.position(law.defaultValue), thumb: 18, name: label,
                       valueText: { law.text(law.value($0)) },
                       onBegin: { session.beginModulationDrag() },
                       onEnd: { session.endModulationDrag(undo) })
                .frame(height: 28)
            Text(law.text(value)).font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(Hardware.textSecondary)
                .lineLimit(1).frame(width: 58, alignment: .trailing)
        }
    }

    private func switchRow(_ label: String, _ on: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        row(label) {
            Button { set(!on) } label: {
                Text(on ? "On" : "Off").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(on ? Hardware.onAccent : Hardware.textPrimary)
                    .frame(width: 48, height: 26)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? paletteWatch.accent : paletteWatch.control))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityValue(on ? "On" : "Off")
            Spacer(minLength: 0)
        }
    }

    private func choiceRow<T: Equatable>(_ label: String, _ choices: [(String, T)], _ current: T, _ pick: @escaping (T) -> Void) -> some View {
        row(label) {
            Menu {
                ForEach(Array(choices.enumerated()), id: \.offset) { _, c in
                    Button { pick(c.1) } label: {
                        if c.1 == current { Label(c.0, systemImage: "checkmark") } else { Text(c.0) }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(choices.first { $0.1 == current }?.0 ?? "—").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Hardware.textPrimary).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8)).foregroundStyle(Hardware.textSecondary)
                }
                .padding(.horizontal, 10).frame(minHeight: 26)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(paletteWatch.control))
            }
            .accessibilityLabel(label)
            Spacer(minLength: 0)
        }
    }
}

/// One route: the control it moves and how.
private struct ModRouteRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let session: Session
    let channel: UUID
    let track: Track
    let route: ModRoute

    var body: some View {
        let id = route.id
        let depth = ModSliderLaw.depth, curve = ModSliderLaw.curve
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(session.automationLabel(route.target, in: track)).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Hardware.textPrimary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                key(route.bipolar ? "±" : "+", lit: route.bipolar, name: route.bipolar ? "Both ways round the value" : "One way from the value") {
                    session.updateModRoute(channel, id, route.bipolar ? "Modulate One Way" : "Modulate Both Ways") { $0.bipolar.toggle() }
                }
                key("INV", lit: route.invert, name: "Invert") {
                    session.updateModRoute(channel, id, "Invert Modulation") { $0.invert.toggle() }
                }
                Button { session.removeModRoute(channel, id) } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(Hardware.textSecondary)
                        .frame(width: 30, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove this route")
            }
            routeSlider("Depth", depth, route.depth, undo: "Modulation Depth") { r, v in r.depth = v }
            routeSlider("Curve", curve, route.curve, undo: "Modulation Curve") { r, v in r.curve = v }
        }
        .padding(.vertical, 4).padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(paletteWatch.well.opacity(0.6)))
    }

    private func routeSlider(_ label: String, _ law: ModSliderLaw, _ value: Double, undo: String,
                             _ set: @escaping (inout ModRoute, Double) -> Void) -> some View {
        let id = route.id
        return HStack(spacing: 8) {
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(Hardware.textSecondary)
                .frame(width: 44, alignment: .leading)
            AltHSlider(value: law.position(value),
                       onChange: { p in
                           let v = law.value(p)
                           session.moveModulation(channel) { rack in
                               if let i = rack.routes.firstIndex(where: { $0.id == id }) { set(&rack.routes[i], v) }
                           }
                       },
                       fill: paletteWatch.accent, defaultValue: law.position(law.defaultValue), thumb: 16, name: label,
                       valueText: { law.text(law.value($0)) },
                       onBegin: { session.beginModulationDrag() },
                       onEnd: { session.endModulationDrag(undo) })
                .frame(height: 24)
            Text(law.text(value)).font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(Hardware.textSecondary)
                .lineLimit(1).frame(width: 52, alignment: .trailing)
        }
    }

    private func key(_ title: String, lit: Bool, name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .bold))
                .foregroundStyle(lit ? Hardware.onAccent : Hardware.textPrimary)
                .frame(minWidth: 34, minHeight: 26)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(lit ? paletteWatch.accent : paletteWatch.control))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(lit ? .isSelected : [])
    }
}

/// MACRO: heard at once while it moves (no rebuild), saved as one undo step when it lets go.
private struct ModMacroSlider: View {
    let session: Session
    let channel: UUID
    let source: ModSource
    let fill: Color
    @State private var live: Double?

    var body: some View {
        let law = ModSliderLaw.linear(0, 1)
        HStack(spacing: 8) {
            AltHSlider(value: live ?? source.macroValue,
                       onChange: { v in live = v; session.setMacro(channel, source.id, v, commit: false) },
                       fill: fill, defaultValue: 0, thumb: 20, name: "\(source.name) value",
                       valueText: { law.text($0) },
                       onEnd: {
                           if let v = live { session.setMacro(channel, source.id, v, commit: true) }
                           live = nil
                       })
                .frame(height: 30)
            Text(law.text(live ?? source.macroValue)).font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(Hardware.textSecondary).lineLimit(1).frame(width: 58, alignment: .trailing)
        }
    }
}

/// STEPS: sixteen bars; a press or drag across them sets each bar it passes to the finger's height.
private struct ModStepsEditor: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let session: Session
    let channel: UUID
    let source: ModSource
    let fill: Color
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let n = 16
            let w = geo.size.width / CGFloat(n)
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(0..<n, id: \.self) { i in
                    let v = source.steps.indices.contains(i) ? source.steps[i] : 0
                    let on = i < source.stepCount
                    ZStack(alignment: .bottom) {
                        Rectangle().fill(paletteWatch.well)
                        Rectangle().fill(on ? fill : Hardware.textSecondary.opacity(0.35))
                            .frame(height: max(2, geo.size.height * CGFloat(v)))
                    }
                    .padding(.horizontal, 1)
                    .frame(width: w)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard PressDown.grabMayStart(started: dragging) else { return }
                        if !dragging { dragging = true; session.beginModulationDrag() }
                        let i = Int(g.location.x / max(w, 1))
                        guard (0..<n).contains(i) else { return }
                        let v = Double(1 - g.location.y / max(geo.size.height, 1))
                        let id = source.id
                        session.moveModulation(channel) { rack in
                            guard let k = rack.sources.firstIndex(where: { $0.id == id }) else { return }
                            while rack.sources[k].steps.count < 16 { rack.sources[k].steps.append(0) }
                            rack.sources[k].steps[i] = ModSliderLaw.clamp01(v)
                        }
                    }
                    .onEnded { _ in
                        guard dragging else { return }
                        dragging = false
                        session.endModulationDrag("Steps")
                    }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("Step values")
        .accessibilityValue(source.steps.prefix(source.stepCount).map { "\(Int($0 * 100))" }.joined(separator: ", "))
    }
}

/// SHAPE: its points joined by straight lines; drag a point (between its neighbours) to move it.
private struct ModShapeEditor: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let session: Session
    let channel: UUID
    let source: ModSource
    let fill: Color
    @State private var grabbed: Int?

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let pts = source.points
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(paletteWatch.well)
                Path { p in
                    for (i, pt) in pts.enumerated() {
                        let q = CGPoint(x: size.width * CGFloat(pt.time), y: size.height * CGFloat(1 - pt.level))
                        if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                    }
                }
                .stroke(fill, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                ForEach(Array(pts.enumerated()), id: \.offset) { i, pt in
                    Circle().fill(grabbed == i ? fill : paletteWatch.control)
                        .overlay(Circle().strokeBorder(fill, lineWidth: 1.5))
                        .frame(width: 12, height: 12)
                        .position(x: size.width * CGFloat(pt.time), y: size.height * CGFloat(1 - pt.level))
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard PressDown.grabMayStart(started: grabbed != nil) else { return }
                        if grabbed == nil {
                            grabbed = ModShapeEdit.nearest(pts, to: (Double(g.startLocation.x / max(size.width, 1)), Double(1 - g.startLocation.y / max(size.height, 1))))
                            session.beginModulationDrag()
                        }
                        guard let i = grabbed else { return }
                        let t = Double(g.location.x / max(size.width, 1)), l = Double(1 - g.location.y / max(size.height, 1))
                        let id = source.id
                        session.moveModulation(channel) { rack in
                            guard let k = rack.sources.firstIndex(where: { $0.id == id }) else { return }
                            rack.sources[k].points = ModShapeEdit.moved(rack.sources[k].points, i, time: t, level: l)
                        }
                    }
                    .onEnded { _ in
                        guard grabbed != nil else { return }
                        grabbed = nil
                        session.endModulationDrag("Shape")
                    }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("Shape with \(source.points.count) points")
    }
}
