// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

/// The built-in instrument's native Face 1. PadView still owns every hit, hold, release
/// and file drop. The controller still owns every parameter, kit, pattern and transport event.
struct BreaKingGraphFace: View {
    @PaletteWatch() private var palette: ColorPalette
    @ObservedObject var controller: KnockController
    let edit: (Int) -> Void
    let export: () -> Void
    let menu: () -> Void
    let savePreset: () -> Void
    let saveKit: () -> Void
    @State private var selected = 0
    @State private var hud: HUD?
    private enum HUD { case sound, fx }
    private var panel: Color { palette.crayon ? CrayonFaceArt.paper : Color(white: 0.15) }
    private var ink: Color { palette.crayon ? CrayonFaceArt.ink : Color(white: 0.94) }
    private var muted: Color { palette.crayon ? CrayonFaceArt.ink.opacity(0.7) : Color(white: 0.67) }
    private var accent: Color {
        if palette.crayon { return BBCrayonMaterial.pigment(controller.faceKey) }
        switch controller.mode {
        case .modern: return controller.platinumFace ? Color(bkHex: 0xFF6737) : Color(bkHex: 0xFF4553)
        case .vintage: return Color(bkHex: 0xFFB520)
        case .texture: return Color(bkHex: 0x00CFE8)
        }
    }
    private static let keys = BreaKingPadKeys.letters.map { String($0).uppercased() }
    static let padRows = BreaKingPadKeys.graphRows
    private static let colors: [TrackColor] = [.orange, .red, .spectrum(84), .violet, .teal, .teal, .green, .amber, .blue, .orange, .violet, .amber]

    var body: some View {
        FaceCanvas(design: CGSize(width: 1020, height: 600)) {
            VStack(spacing: 9) {
                toolbar
                HStack(spacing: 10) {
                    pads.frame(maxWidth: .infinity)
                        .layoutPriority(2)
                    VStack(spacing: 10) {
                        scope
                        transport
                    }
                    .frame(width: 350)
                }
                .frame(maxHeight: .infinity)
                if let hud { parameterHUD(hud) } else { selectedPanel }
                footer
            }
            .padding(10)
        }
        .background { if palette.crayon { CrayonFacePaper() } else { Color(white: 0.105) } }
        .foregroundStyle(ink)
        .environment(\.faceAccent, accent)
    }

    private var toolbar: some View {
        HStack(spacing: 5) {
            key("Modern", controller.mode == .modern) { controller.selectMode(.modern) }
            key("Vintage", controller.mode == .vintage) { controller.selectMode(.vintage) }
            key("Texture", controller.mode == .texture) { controller.selectMode(.texture) }
            key("One Shot", controller.playMode == .oneShot) { controller.selectPlayMode(.oneShot) }
            key("Loop", controller.playMode == .loop) { controller.selectPlayMode(.loop) }
            if !BBFaceplateView.snapshotMode {
                browser(controller.loadingKit ? "Loading…" : controller.kitDisplayName)
                    .bbHardwareMenu(title: "Kits", finish: controller.faceKey) {
                        KitBrowserPanel(controller: controller, audition: true, saveAs: saveKit, allowDelete: true)
                    }
                    .frame(width: 126)
                    .accessibilityLabel("Kit: \(controller.kitDisplayName)")
                browser(controller.state.presetName)
                    .bbHardwareMenu(title: "Patterns", finish: controller.faceKey) {
                        PatternBrowserPanel(controller: controller, showInit: true, allowDelete: true)
                    }
                    .frame(width: 126)
                    .accessibilityLabel("Pattern: \(controller.state.presetName)")
            }
            key("Dice") { controller.dice() }
            key("Save", action: savePreset)
            key("Export", action: export)
            key("•••", action: menu).accessibilityLabel("Menu")
        }
    }

    private func browser(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 1)
            Image(systemName: "chevron.down").font(.system(size: 10))
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 8).frame(height: 38)
        .background { if palette.crayon { BBCrayonPlate(corner: 7) } else { RoundedRectangle(cornerRadius: 7).fill(panel) } }
    }

    private func key(_ title: String, _ selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: selected ? .semibold : .medium))
                .lineLimit(1).minimumScaleFactor(0.65)
                .foregroundStyle(selected ? ink : muted)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background { if palette.crayon { BBCrayonPlate(tint: selected ? accent.opacity(0.18) : .clear) } else { RoundedRectangle(cornerRadius: 6).fill(selected ? Color(white: 0.22) : panel) } }
                .overlay(alignment: .bottom) {
                    if selected { Capsule().fill(accent).frame(height: 2).padding(.horizontal, 7) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var pads: some View {
        VStack(spacing: 6) {
            ForEach(Self.padRows.indices, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(Self.padRows[row], id: \.self) { pad in padCell(pad) }
                }
            }
        }
    }

    private func padTitle(_ pad: Int) -> String {
        if controller.playMode == .loop, controller.loops.indices.contains(pad) {
            return controller.loops[pad].name
        }
        return Pad(rawValue: pad)?.label.capitalized ?? "Pad \(pad + 1)"
    }

    private func padCell(_ pad: Int) -> some View {
        let hue = Self.colors[pad].color
        let isSelected = selected == pad
        return GeometryReader { g in
            ZStack {
                if palette.crayon { BBCrayonPlate(corner: 8, tint: isSelected ? hue.opacity(0.15) : .clear) } else { RoundedRectangle(cornerRadius: 8).fill(isSelected ? hue.opacity(0.27) : panel) }
                RoundedRectangle(cornerRadius: 8).strokeBorder(isSelected ? hue : (palette.crayon ? ink.opacity(0.35) : Color.white.opacity(0.13)), lineWidth: isSelected ? 2 : 1)
                HStack(spacing: 5) {
                    Capsule().fill(hue).frame(width: 4)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(String(format: "%02d", pad + 1) + " · " + String(Self.keys[pad]))
                            Spacer(minLength: 2)
                            Text(BBMusicScale.noteName(Pad.firstNote + pad))
                        }
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(muted)
                        Spacer(minLength: 1)
                        Text(padTitle(pad)).font(.system(size: 17, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.62)
                        Spacer(minLength: 1)
                        if controller.mutedPads[pad] || controller.soloPads[pad] {
                            Text(controller.mutedPads[pad] ? "MUTE" : "SOLO").font(.system(size: 10, weight: .bold)).foregroundStyle(palette.crayon ? ink : hue)
                        }
                    }
                }
                .padding(8)
                .allowsHitTesting(false)
                PadView(controller: controller, pad: pad,
                        rect: [0, 0, Double(g.size.width), Double(g.size.height)], scale: 1,
                        cornerRadius: 8, pressedChanged: { down in if down { selected = pad } }) { _ in
                    selected = pad
                    edit(pad)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(padTitle(pad))
    }

    private var scope: some View {
        ZStack(alignment: .top) {
            if palette.crayon { BBCrayonPlate(corner: 8) } else { RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.10)) }
            GraphGrid().padding(5)
            ScopeView(controller: controller, scale: 1, graphStyle: true).padding(.top, 21)
            HStack {
                Text("OUTPUT").font(.system(size: 11, weight: .semibold)).foregroundStyle(muted)
                Spacer()
                TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !controller.scopeActive)) { _ in
                    let peak = Double(controller.meters.scopePeak)
                    Text(peak > 0.00001 ? String(format: "%.1f dBFS", 20 * log10(peak)) : "−∞ dBFS")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                }
            }.padding(9)
        }
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder((palette.crayon ? ink.opacity(0.46) : Color.white.opacity(0.12))))
        .frame(maxHeight: .infinity)
    }

    private var transport: some View {
        VStack(spacing: 5) {
            HStack(spacing: 5) {
                key(controller.playLight ? "Stop" : "Play", controller.playLight) { controller.playPressed() }
                key(controller.countingIn ? "\(controller.countInBeatsLeft)" : "Record", controller.recording) { controller.toggleRecordPads() }
                BreaKingTempo(controller: controller)
                key("Tempo Sync", controller.value(.tempoSync) >= 0.5) { controller.toggle(.tempoSync) }
            }
            HStack(spacing: 5) {
                key("Follow DAW", controller.value(.followDAW) >= 0.5) { controller.toggle(.followDAW) }
                key("Sound", hud == .sound) { hud = hud == .sound ? nil : .sound }
                key(controller.mode.title.capitalized + " FX", hud == .fx) { hud = hud == .fx ? nil : .fx }
            }
            HStack(spacing: 5) {
                key("Power", controller.powerOn) { controller.togglePower() }
                key("Metronome", controller.metronome) { controller.setMetronome(!controller.metronome) }
            }
        }
        .padding(7).background { if palette.crayon { BBCrayonPlate(corner: 8) } else { RoundedRectangle(cornerRadius: 8).fill(panel) } }
    }

    private var selectedPanel: some View {
        let settings = controller.state.pads[selected]
        let sample = controller.playedSample(selected)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("PAD " + String(format: "%02d", selected + 1) + " / " + controller.padName(selected))
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(accent)
                    .lineLimit(1)
                Spacer()
                Text("Hold to edit · Drop audio onto pads").font(.system(size: 11)).foregroundStyle(muted)
            }
            HStack(spacing: 12) {
                ZStack {
                    if palette.crayon { BBCrayonPlate(corner: 6) } else { RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.10)) }
                    GraphGrid()
                    BreaKingSampleTrace(points: sample?.overview ?? [], reverse: settings.reverse, accent: accent)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("PAD OUTPUT").font(.system(size: 10, weight: .medium)).foregroundStyle(muted)
                    Text(PadOutputs.name(settings.outputBus, in: controller.hostAuxes)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text("MIDI · " + BBMusicScale.noteName(Pad.firstNote + selected) + " · " + String(Self.keys[selected]))
                        .font(.system(size: 11, weight: .medium))
                    if controller.midiMap != .standard {
                        let mapped = controller.midiPadNotes[selected]
                        Text("Input: " + (mapped < 0 ? "Unassigned" : BBMusicScale.noteName(mapped)))
                            .font(.system(size: 10)).foregroundStyle(muted)
                    }
                    HStack(spacing: 4) {
                        key("M", controller.mutedPads[selected]) { controller.toggleMute(selected) }.accessibilityLabel("Mute selected pad")
                        key("S", controller.soloPads[selected]) { controller.toggleSolo(selected) }.accessibilityLabel("Solo selected pad")
                        key("Edit") { edit(selected) }
                    }
                }.frame(width: 204)
            }
        }
        .padding(10).frame(height: 128)
        .background { if palette.crayon { BBCrayonPlate(corner: 9) } else { RoundedRectangle(cornerRadius: 9).fill(panel) } }
    }

    private func parameterHUD(_ selection: HUD) -> some View {
        let params: [KParam] = selection == .sound ? [.pitch, .tune, .bounce, .velocity, .filter, .clipDrive, .output] : TrackFX.params(controller.mode)
        return VStack(spacing: 3) {
            HStack {
                Text(selection == .sound ? "Sound" : controller.mode.title.capitalized + " FX").font(.system(size: 15, weight: .semibold))
                Spacer()
                Button { hud = nil } label: { Image(systemName: "xmark").frame(width: 44, height: 26) }
                    .buttonStyle(.plain).accessibilityLabel("Close controls")
            }
            Divider()
            HStack {
                ForEach(params, id: \.rawValue) { param in
                    BreaKingValueRing(title: SequencerView.fxLabel(param), value: controller.value(param),
                        readout: param.text(controller.value(param)), accent: accent,
                        change: { controller.set(param, $0) }, reset: { controller.resetKnob(param) })
                        .frame(maxWidth: .infinity)
                }
            }
            if selection == .sound {
                HStack {
                    key("Clipper", controller.value(.clipper) >= 0.5) { controller.toggle(.clipper) }.frame(width: 120)
                    Spacer()
                }
            }
        }
        .padding(10)
        .modifier(FaceHUDGlass(corner: 10, darkFace: true))
    }

    private var footer: some View {
        HStack {
            Text("12 pads · C3–B3 · ZXCV / ASDF / QWER").font(.system(size: 11)).foregroundStyle(muted)
            Spacer()
            Text("808 pitched range C4–C7").font(.system(size: 11)).foregroundStyle(muted)
            key("All Notes & Loops Off") { controller.panic() }.frame(width: 180)
        }
    }
}

private struct GraphGrid: View {
    @PaletteWatch() private var palette: ColorPalette
    var body: some View {
        Canvas { c, size in
            var grid = Path()
            for i in 1..<10 {
                let x = size.width * CGFloat(i) / 10
                grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height))
            }
            for i in 1..<6 {
                let y = size.height * CGFloat(i) / 6
                grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            c.stroke(grid, with: .color(palette.crayon ? CrayonFaceArt.ink.opacity(0.20) : .white.opacity(0.08)), lineWidth: 1)
        }.allowsHitTesting(false)
    }
}

private struct BreaKingSampleTrace: View {
    @Environment(\.bbCrayon) private var crayon
    let points: [Float]
    let reverse: Bool
    let accent: Color
    var body: some View {
        Canvas { c, size in
            guard points.count > 1 else { return }
            let peak = max(points.max() ?? 0, 0.00001)
            var trace = Path()
            for i in points.indices {
                let p = points[reverse ? points.count - 1 - i : i]
                let x = CGFloat(i) * size.width / CGFloat(points.count - 1)
                let h = CGFloat(p / peak) * size.height * 0.43
                trace.move(to: CGPoint(x: x, y: size.height / 2 - h))
                trace.addLine(to: CGPoint(x: x, y: size.height / 2 + h))
            }
            if crayon { c.stroke(trace, with: .color(accent.opacity(0.27)), style: StrokeStyle(lineWidth: 2.7, lineCap: .round)) }
            c.stroke(trace, with: .color(accent), style: StrokeStyle(lineWidth: 1.3, lineCap: crayon ? .round : .butt))
        }
        .accessibilityLabel("Selected sample waveform")
    }
}

private struct BreaKingTempo: View {
    @PaletteWatch() private var palette: ColorPalette
    @ObservedObject var controller: KnockController
    @State private var start: Double?
    var body: some View {
        Text(String(format: "%.1f", controller.liveTempo))
            .font(.system(size: 13, weight: .medium, design: .monospaced))
            .frame(width: 64, height: 38)
            .background(palette.crayon ? CrayonFaceArt.paper : Color(white: 0.19), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2).onChanged { g in
                guard PressDown.isDown, !controller.tempoIsExternal else { return }
                if start == nil { start = controller.state.bpm }
                controller.setBPM((start ?? controller.state.bpm) - Double(g.translation.height) / 5)
            }.onEnded { _ in start = nil })
            .onTapGesture(count: 2) { if !controller.tempoIsExternal { controller.setBPM(controller.kitDefinition.tempo) } }
            .accessibilityLabel("BPM")
            .accessibilityAdjustableAction { d in
                if !controller.tempoIsExternal { controller.setBPM(controller.state.bpm + (d == .increment ? 1 : -1)) }
            }
    }
}

/// Native graph HUD control retaining BreaKing's knob travel, reset and scroll gesture.
struct BreaKingValueRing: View {
    @PaletteWatch() private var palette: ColorPalette
    let title: String
    let value: Float
    let readout: String
    let accent: Color
    let change: (Float) -> Void
    let reset: () -> Void
    @State private var start: Float?
    @State private var lastTap: Date?

    var body: some View {
        VStack(spacing: 3) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.crayon ? CrayonFaceArt.ink : Color(white: 0.68)).lineLimit(1)
            ZStack {
                Circle().trim(from: 0, to: 0.75).stroke(palette.crayon ? CrayonFaceArt.ink.opacity(0.24) : Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle().trim(from: 0, to: CGFloat(max(0, min(1, value))) * 0.75)
                    .stroke(accent, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(135))
                Text(readout).font(.system(size: 14, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.55)
                    .padding(4)
            }
            .frame(width: 64, height: 64)
            .contentShape(Circle())
            .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { g in
                guard PressDown.isDown else { return }
                if start == nil { start = value }
                change(max(0, min(1, (start ?? value) + KnobFeel.delta(g.translation, travel: KnobFeel.face1))))
            }.onEnded { g in
                defer { start = nil }
                guard PressDown.pressedLately else { return }
                let tap = abs(g.translation.width) < 6 && abs(g.translation.height) < 6
                if tap, let lastTap, Date().timeIntervalSince(lastTap) < 0.35 { reset(); self.lastTap = nil }
                else { lastTap = tap ? Date() : nil }
            })
            .scrollTurn { t, ended in
                if start == nil { start = value }
                change(max(0, min(1, (start ?? value) + KnobFeel.delta(t, travel: KnobFeel.face1))))
                if ended { start = nil }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title).accessibilityValue(readout)
        .accessibilityAdjustableAction { d in change(max(0, min(1, value + (d == .increment ? 0.02 : -0.02)))) }
    }
}
