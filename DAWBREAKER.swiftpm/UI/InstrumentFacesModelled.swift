// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - HORNLINE and CHAMBER faces
//
// The modelled instruments, laid out after their approved face designs. Each screen draws the
// newest note from its onset as it plays (a pluck's decay, a piano note's hammer and ring, a
// horn's attack and articulation) over the patch's own note as a ghost. HORNLINE's screen has
// no writing on it: the articulation shows on its keys below. CHAMBER's screen writes the
// articulation playing now over the section's strings, drawn as ribbons from the live sound.

/// The instruments' own faces, by plug-in (Stock/Kit/KitInstruments.swift sets `face`).
enum InstrumentFaces {
    @MainActor static func hornline(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .hornline) { HornlineFace(instance: i) })
    }
    @MainActor static func chamber(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .chamber) { ChamberFace(instance: i) })
    }
}

extension FaceAccent {
    static let hornline = FaceAccent(light: Color(red: 0.75, green: 0.48, blue: 0.04), dark: Color(red: 1.0, green: 0.73, blue: 0.08))
    static let chamber = FaceAccent(light: Color(red: 0.0, green: 0.55, blue: 0.34), dark: Color(red: 0.03, green: 0.85, blue: 0.53))
}

// MARK: - Modelled instrument control surface

private struct HornlineFace: View {
    let instance: KitInstance
    var body: some View {
        ModelledInstrumentFace(instance: instance, prefix: "hornline", picker: "Instrument",
                               patchID: "hornline.instrument", articulations: Hornline.articulations,
                               sections: [
            FaceHUDSection("Players", [.ring("hornline.players", "Players", .count("")), .ring("hornline.spread", "Spread")]),
            FaceHUDSection("Tone / Expression", [.ring("hornline.brightness", "Brightness"), .ring("hornline.breath", "Breath"),
                .ring("hornline.growl", "Growl"), .ring("hornline.scoop", "Scoop"), .ring("hornline.vibrato", "Vibrato"), .toggle("hornline.mute", "Mute")]),
            FaceHUDSection("Voice / Space", [.ring("hornline.attack", "Attack", .seconds), .ring("hornline.release", "Release", .seconds),
                .ring("hornline.room", "Room")] + FaceHUDSection.voice("hornline", voicesUnit: "voices").items)
        ]) { _ in
            FaceStrikeScreen(instance: instance, note: 60, seconds: 2.5, hold: 1.4, columns: 340)
        }
    }
}

private struct ChamberFace: View {
    let instance: KitInstance
    var body: some View {
        ModelledInstrumentFace(instance: instance, prefix: "chamber", picker: "Section",
                               patchID: "chamber.section", articulations: Chamber.articulations,
                               sections: [
            FaceHUDSection("Players", [.ring("chamber.players", "Players", .count("")), .ring("chamber.spread", "Spread"), .ring("chamber.width", "Width")]),
            FaceHUDSection("Tone / Expression", [.ring("chamber.vibrato", "Vibrato"), .ring("chamber.vibRate", "Rate"),
                .ring("chamber.bow", "Bow noise"), .ring("chamber.body", "Body")]),
            FaceHUDSection("Voice / Space", [.ring("chamber.attack", "Attack", .seconds), .ring("chamber.release", "Release", .seconds),
                .ring("chamber.room", "Room")] + FaceHUDSection.voice("chamber", voicesUnit: "voices").items)
        ]) { articulation in
            ChamberScreen(instance: instance, articulation: articulation)
        }
    }
}

/// Uses the existing parameter model for all changes and the instrument's actual meter and
/// articulation mailbox. The engine supplies one peak channel, so do not duplicate it as stereo.
private struct ModelledInstrumentFace<Display: View>: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    @StateObject private var meters: FaceMeterPoll
    @State private var hud: Int?
    let instance: KitInstance
    let prefix: String
    let picker: String
    let patchID: String
    let articulations: [String]
    let sections: [FaceHUDSection]
    let display: (String) -> Display

    init(instance: KitInstance, prefix: String, picker: String, patchID: String, articulations: [String],
         sections: [FaceHUDSection], @ViewBuilder display: @escaping (String) -> Display) {
        self.instance = instance; self.prefix = prefix; self.picker = picker; self.patchID = patchID
        self.articulations = articulations; self.sections = sections; self.display = display
        _meters = StateObject(wrappedValue: FaceMeterPoll(instance))
    }

    private var current: Int {
        let index = meters.playingArticulation >= 0 ? meters.playingArticulation : face.index(prefix + ".artic")
        return min(max(index, 0), articulations.count - 1)
    }
    private var switching: Bool { face.on(prefix + ".keyswitch") }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                FaceHUDChoice(id: patchID, label: picker)
                ForEach(articulations.indices, id: \.self) { i in
                    key(articulations[i].capitalized, selected: i == current) { face.tap(prefix + ".artic", Double(i)) }
                }
                FaceHUDChoice(id: prefix + ".dynSource", label: "Dynamics")
                key("Keyswitch C1", selected: switching) { face.tap(prefix + ".keyswitch", switching ? 0 : 1) }
            }
            .frame(minHeight: 44)
            HStack(spacing: 8) {
                FacePlate(padding: 6, fit: false) { display(articulations[current]) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                ModelledOutputMeter(instance: instance)
                    .frame(width: 62)
            }
            if let hud, sections.indices.contains(hud) {
                parameterHUD(sections[hud])
            }
            HStack(spacing: 6) {
                Text(switching ? "C1–F1 · Articulation keyswitches" : "Keyswitches off")
                    .font(.system(size: 12)).foregroundStyle(switching ? accent : palette.textSecondary)
                Spacer()
                ForEach(sections.indices, id: \.self) { i in
                    key(sections[i].title, selected: hud == i) { hud = hud == i ? nil : i }
                        .frame(maxWidth: 154)
                }
            }
            FacePiano(instance: instance, lowest: 24, whites: 36,
                      tinted: switching ? KitKeyswitch.first..<(KitKeyswitch.first + articulations.count) : nil)
                .frame(height: 116)
        }
        .environment(\.faceFlatDial, true)
    }

    private func key(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: selected ? .semibold : .medium))
                .lineLimit(1).minimumScaleFactor(0.65)
                .foregroundStyle(selected ? palette.textPrimary : palette.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(RoundedRectangle(cornerRadius: 7).fill(palette.textPrimary.opacity(selected ? 0.12 : 0.055)))
                .overlay(alignment: .bottom) {
                    if selected { Capsule().fill(accent).frame(height: 2).padding(.horizontal, 6) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func parameterHUD(_ section: FaceHUDSection) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text(section.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.textPrimary)
                Spacer()
                Button { hud = nil } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 32).foregroundStyle(palette.textSecondary)
                }.buttonStyle(.plain).accessibilityLabel("Close controls")
            }
            Divider()
            HStack(spacing: 2) {
                ForEach(section.items.indices, id: \.self) { i in
                    let item = section.items[i]
                    if item.isContinuous { hudCell(item).frame(maxWidth: .infinity) }
                }
            }
            HStack {
                ForEach(section.items.indices, id: \.self) { i in
                    let item = section.items[i]
                    if !item.isContinuous { hudCell(item) }
                }
                Spacer()
            }
        }
        .padding(10)
        .modifier(FaceHUDGlass())
    }

    @ViewBuilder private func hudCell(_ item: FaceHUDItem) -> some View {
        switch item {
        case .ring(let id, let label, let format):
            KitFaceKnob(id, size: 58, label: label, top: true, format: format, labelSize: 12)
        case .slider(let id, let label, let format):
            KitFaceKnob(id, size: 58, label: label, top: true, format: format, labelSize: 12)
        case .toggle(let id, let label):
            FaceHUDSwitch(id: id, label: id.hasSuffix(".mono") ? "Mono" : label)
        case .choice(let id, let label, let names):
            FaceHUDChoice(id: id, label: label, names: names)
        case .either:
            EmptyView()
        }
    }
}

private struct ModelledOutputMeter: View {
    let instance: KitInstance
    @Environment(\.faceAccent) private var accent
    @PaletteWatch() private var palette: ColorPalette
    @State private var db = -60.0

    var body: some View {
        VStack(spacing: 6) {
            Text("OUT").font(.system(size: 11, weight: .semibold))
            GeometryReader { g in
                let ticks = 36
                VStack(spacing: 2) {
                    ForEach((0..<ticks).reversed(), id: \.self) { index in
                        let threshold = -60 + Double(index) * 60 / Double(ticks - 1)
                        Rectangle().fill(db >= threshold && db > -60 ? (threshold >= -15 ? Color.orange : accent) : palette.textPrimary.opacity(0.13))
                    }
                }
                .frame(width: 18, height: g.size.height)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .trailing) {
                    VStack {
                        ForEach([0, -15, -30, -45, -60], id: \.self) { tick in
                            Text("\(tick)").font(.system(size: 8, design: .monospaced))
                            if tick != -60 { Spacer(minLength: 0) }
                        }
                    }
                }
            }
            Text(db <= -60 ? "−∞" : String(format: "%.1f", db))
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
            Text("dBFS").font(.system(size: 9))
        }
        .foregroundStyle(palette.textSecondary)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(palette.textPrimary.opacity(0.055)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Output peak")
        .accessibilityValue(db <= -60 ? "Silence" : String(format: "%.1f dBFS", db))
        .task {
            while !Task.isCancelled {
                let peak = Double(instance.mailbox.meters[KitFaceMeters.level])
                let next = max(-60, 20 * log10(max(peak, 0.000001)))
                if abs(next - db) >= 0.2 || (next == -60 && db != -60) { db = next }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
    }
}

/// CHAMBER's screen: the articulation playing now, large, over the strings drawn as ribbons from
/// the live sound (one per desk, each a little later in the sound than the last, so the section
/// seems to move together). The ribbons swell and brighten with the level; silent, they lie flat.
private struct ChamberScreen: View {
    @StateObject private var feed: FaceWaveFeed
    @Environment(\.faceAccent) private var accent
    let articulation: String
    init(instance: KitInstance, articulation: String) {
        _feed = StateObject(wrappedValue: FaceWaveFeed(instance: instance, mode: .scope(window: 1024)))
        self.articulation = articulation
    }

    var body: some View {
        let pic = feed.picture
        let color = accent
        FaceScreen(glow: pic.energy) {
            ZStack(alignment: .top) {
                Canvas { ctx, size in
                    FaceWaveDraw.grid(ctx, in: CGRect(x: 2, y: 2, width: max(0, size.width - 4), height: max(0, size.height - 4)), color: FaceGlass.ink)
                    ChamberScreen.ribbons(ctx, size, pic, color)
                }
                VStack(spacing: 4) {
                    Text(articulation)
                        .font(.system(size: 30, weight: .heavy))
                        .tracking(3)
                        .foregroundStyle(FaceGlass.ink.opacity(0.92))
                        .shadow(color: color.opacity(0.35 + 0.5 * Double(pic.energy)), radius: 4 + 8 * CGFloat(pic.energy))
                        .id(articulation)
                        .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity),
                                                removal: .opacity))
                }
                .padding(.top, 10)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playing \(articulation)")
    }

    private static func ribbons(_ ctx: GraphicsContext, _ size: CGSize, _ pic: FaceWaveFeed.Picture, _ color: Color) {
        let desks = 4
        let w = size.width, mid = size.height / 2
        let pts = pic.scope
        let n = pts.count
        let lift = CGFloat(min(pic.energy * 1.5, 1))
        for d in 0..<desks {
            let offset = CGFloat(d - desks / 2) * 9 + 4
            let amp = size.height * (0.30 - 0.05 * CGFloat(d))
            var line = Path()
            if pic.live && n > 8 {
                let shift = d * max(n / 14, 1)
                let count = n - shift
                for j in 0..<count {
                    let x = CGFloat(j) / CGFloat(max(count - 1, 1)) * w
                    let y = mid + offset - CGFloat(pts[j + shift]) * amp
                    if j == 0 { line.move(to: CGPoint(x: x, y: y)) } else { line.addLine(to: CGPoint(x: x, y: y)) }
                }
            } else {
                line.move(to: CGPoint(x: 0, y: mid + offset)); line.addLine(to: CGPoint(x: w, y: mid + offset))
            }
            let a = 0.85 - 0.16 * Double(d)
            if lift > 0.02 {
                ctx.stroke(line, with: .color(color.opacity(a * 0.3 * Double(lift))), style: StrokeStyle(lineWidth: 5 + 6 * lift, lineJoin: .round))
            }
            ctx.stroke(line, with: .color(color.opacity(pic.live ? a : a * 0.35)), style: StrokeStyle(lineWidth: d == 0 ? 1.8 : 1.2, lineJoin: .round))
        }
    }
}
