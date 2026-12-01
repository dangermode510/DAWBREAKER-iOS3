// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - DUST's face (sand)
//
// Header: SOURCE (INPUT · SAMPLE), FREEZE, IMPORT AUDIO; the status line gives what the grains
// read and how many are sounding. The screen is the span POSITION covers: on INPUT the last four
// seconds (now on the left), on SAMPLE the sound itself. POSITION is the bright line (it moves
// with MOTION PLAY and SCAN), POS SCATTER the band round it, every sounding grain a dot where it
// reads. Drag on the screen to move POSITION; drop a sound from the Library on it to load it.
// Below: GRAINS (SIZE, DENSITY or SYNC with GRID, SHAPE), PITCH (PITCH, FINE, PITCH SCATTER with
// SNAP, VOICES with CHORD), SCATTER (POS SCATTER, JITTER, REVERSE, SPREAD, CHAOS), MOTION (OFF ·
// RECORD · PLAY, LENGTH) and OUTPUT (FEEDBACK, TONE, MIX, OUTPUT). Follows the shell's palette
// and theme; the screen is dark glass.

extension FaceAccent {
    /// Sand: no other stock plug-in uses it.
    static let dust = FaceAccent(light: Color(red: 0.55, green: 0.45, blue: 0.20), dark: Color(red: 0.92, green: 0.82, blue: 0.56))
}

extension InstrumentFaces {
    @MainActor static func dust(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .dust, design: CGSize(width: 1020, height: 700)) { DustFace(instance: i) })
    }
}

private struct DustFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow
    @State private var importing = false

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<(Dust.Meter.grains + Dust.maxGrains), step: 0.002))
    }

    var body: some View {
        let m = meters.values
        let sync = face.on("dust.sync")
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("DUST", "Granular texture · clouds, freeze, chords, motion", status: status(m),
                       lamp: m.indices.contains(Dust.Meter.grainCount) && m[Dust.Meter.grainCount] > 0) {
                HStack(spacing: 8) {
                    FaceKeys("dust.source", height: 30, fontSize: 10.5, look: .solid).frame(width: 150)
                    FaceLatch("dust.freeze", title: "FREEZE", width: 96)
                    FaceActionKey(title: "IMPORT AUDIO", symbol: "square.and.arrow.up", width: 170) { importing = true }
                }
            }
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                DustScreen(instance: instance, meters: m)
                    .modifier(SampleDrop(instance: instance))
                FacePlate("PLACE", titleSize: 15, padding: 8) {
                    VStack(spacing: 6) {
                        KitFaceKnob("dust.position", size: 70, top: true, labelSize: 11)
                        KitFaceKnob("dust.scan", size: 48, top: true, labelSize: 10)
                            .opacity(face.on("dust.freeze") || face.index("dust.source") == 1 ? 1 : 0.42)
                    }
                    .frame(maxWidth: .infinity)
                }
                .frame(width: 130)
            }
            .frame(height: 210)
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                FacePlate("GRAINS", titleSize: 15, padding: 8) {
                    VStack(spacing: 6) {
                        HStack(alignment: .top, spacing: 4) {
                            KitFaceKnob("dust.size", size: 58, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                            KitFaceKnob("dust.density", size: 58, top: true, labelSize: 10.5, format: .units(1, "/s")).frame(maxWidth: .infinity)
                                .opacity(sync ? 0.42 : 1)
                        }
                        HStack(spacing: 6) {
                            FaceLatch("dust.sync", title: "SYNC", width: 70, height: 30)
                            FaceSelector("dust.rate", width: 96, height: 34, arrows: true, fontSize: 11).opacity(sync ? 1 : 0.42)
                        }
                        FaceSelector("dust.shape", width: 172, height: 34, arrows: true, fontSize: 10.5)
                    }
                }
                .frame(width: 210)
                FacePlate("PITCH", titleSize: 15, padding: 8) {
                    VStack(spacing: 6) {
                        HStack(alignment: .top, spacing: 4) {
                            KitFaceKnob("dust.pitch", size: 58, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                            KitFaceKnob("dust.fine", size: 44, top: true, labelSize: 10).frame(maxWidth: .infinity)
                            KitFaceKnob("dust.pscatter", size: 44, label: "SCATTER", top: true, labelSize: 10, format: .units(1, "st")).frame(maxWidth: .infinity)
                        }
                        FaceKeys("dust.pquant", height: 26, fontSize: 9.5)
                    }
                }
                .frame(width: 270)
                FacePlate("VOICES", titleSize: 15, padding: 8) {
                    VStack(spacing: 6) {
                        KitFaceKnob("dust.voices", size: 50, top: true, labelSize: 10.5)
                        FaceSelector("dust.chord", width: 128, height: 34, arrows: true, fontSize: 10.5)
                            .opacity(face.index("dust.voices") > 1 ? 1 : 0.42)
                    }
                    .frame(maxWidth: .infinity)
                }
                .frame(width: 150)
                FacePlate("SCATTER", titleSize: 15, padding: 8) {
                    HStack(alignment: .top, spacing: 4) {
                        KitFaceKnob("dust.pscat", size: 46, label: "PLACE", top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("dust.jitter", size: 46, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("dust.reverse", size: 46, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("dust.spread", size: 46, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("dust.chaos", size: 46, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
            }
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                FacePlate("MOTION", titleSize: 15, padding: 8) {
                    VStack(spacing: 6) {
                        FaceKeys("dust.motion", height: 30, fontSize: 10.5)
                        HStack(spacing: 8) {
                            FaceSelector("dust.motionLen", width: 120, height: 34, arrows: true, fontSize: 10.5)
                            Text(motionNote(m)).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(FaceGlass.ink.opacity(0.7))
                                .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(width: 380)
                FacePlate("OUTPUT", titleSize: 15, padding: 8) {
                    HStack(alignment: .top, spacing: 4) {
                        KitFaceKnob("dust.feedback", size: 48, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("dust.tone", size: 48, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("dust.mix", size: 62, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("dust.output", size: 48, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
        .modifier(SampleImport(instance: instance, importing: $importing))
    }

    /// What the grains read · how many sound.
    private func status(_ m: [Float]) -> String {
        let grains = m.indices.contains(Dust.Meter.grainCount) ? Int(m[Dust.Meter.grainCount].rounded()) : 0
        let sampleWanted = face.index("dust.source") == 1
        let name = face.model.extras.strings["name"] ?? ""
        let what: String
        if sampleWanted {
            if name.isEmpty { what = "NO SOUND · READING THE INPUT" }
            else { what = (face.model.status ?? name).uppercased() }
        } else {
            what = face.on("dust.freeze") ? "INPUT · FROZEN" : "INPUT · LAST 4 S"
        }
        return what + "  ·  \(grains) GRAIN\(grains == 1 ? "" : "S")"
    }

    private func motionNote(_ m: [Float]) -> String {
        let held = m.indices.contains(Dust.Meter.hasMotion) && m[Dust.Meter.hasMotion] > 0.5
        switch face.index("dust.motion") {
        case 1: return "RECORDING POSITION · TURN IT"
        case 2: return held ? "PLAYING THE LOOP" : "NOTHING RECORDED YET"
        default: return held || face.model.extras.numbers["motion"] != nil ? "A LOOP IS SAVED" : "RECORD TURNS OF POSITION"
        }
    }
}

/// The span POSITION covers, POSITION and its scatter, the grains, and the MOTION loop's place.
private struct DustScreen: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @State private var dragging = false
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    let meters: [Float]

    var body: some View {
        let color = accent
        let sample = meters.indices.contains(Dust.Meter.sample) && meters[Dust.Meter.sample] > 0.5
        let overview = sample ? (instance.cache["overview"] as? [Float] ?? []) : []
        let played = meters.indices.contains(Dust.Meter.position) ? Double(meters[Dust.Meter.position]) : face.value("dust.position") / 100
        let scatter = face.value("dust.pscat") / 100
        let phase = meters.indices.contains(Dust.Meter.motionPhase) ? Double(meters[Dust.Meter.motionPhase]) : -1
        let grains: [Float] = meters.count >= Dust.Meter.grains + Dust.maxGrains
            ? Array(meters[Dust.Meter.grains..<(Dust.Meter.grains + Dust.maxGrains)]) : []
        let frozen = face.on("dust.freeze")
        GeometryReader { g in
            FaceScreen(glow: grains.contains { $0 >= 0 } ? 0.35 : 0.08) {
                Canvas { ctx, size in
                    let r = DustScreen.area(size)
                    let ink = FaceGlass.ink
                    // The sound (SAMPLE) or a time line (INPUT).
                    if !overview.isEmpty {
                        let peak = max(overview.max() ?? 1, 0.01)
                        let w = r.width / CGFloat(overview.count)
                        for (i, v) in overview.enumerated() {
                            let h = CGFloat(v / peak) * r.height * 0.45
                            ctx.fill(Path(CGRect(x: r.minX + CGFloat(i) * w, y: r.midY - h, width: max(1, w - 0.5), height: h * 2)),
                                     with: .color(ink.opacity(0.22)))
                        }
                    } else {
                        for s in 0...4 {
                            let x = r.minX + CGFloat(s) / 4 * r.width
                            var tick = Path(); tick.move(to: CGPoint(x: x, y: r.minY)); tick.addLine(to: CGPoint(x: x, y: r.maxY))
                            ctx.stroke(tick, with: .color(ink.opacity(0.1)), lineWidth: 0.8)
                            ctx.draw(Text(s == 0 ? "NOW" : "\(s) S").font(.system(size: 9.5, weight: .bold)).foregroundColor(ink.opacity(0.55)),
                                     at: CGPoint(x: x, y: r.maxY + 9))
                        }
                    }
                    // POSITION and its scatter.
                    let px = r.minX + CGFloat(min(1, max(0, played))) * r.width
                    let half = CGFloat(scatter / 2) * r.width
                    ctx.fill(Path(CGRect(x: max(r.minX, px - half), y: r.minY, width: min(r.maxX, px + half) - max(r.minX, px - half), height: r.height)),
                             with: .color(color.opacity(0.12)))
                    var line = Path(); line.move(to: CGPoint(x: px, y: r.minY)); line.addLine(to: CGPoint(x: px, y: r.maxY))
                    ctx.stroke(line, with: .color(color), lineWidth: 2)
                    // The grains.
                    for (k, at) in grains.enumerated() where at >= 0 {
                        let x = r.minX + CGFloat(at) * r.width
                        let y = r.minY + r.height * (0.15 + 0.7 * CGFloat((k * 37) % 32) / 31)
                        ctx.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)), with: .color(color.opacity(0.85)))
                    }
                    // MOTION's place in its loop.
                    if phase >= 0 {
                        let mx = r.minX + CGFloat(phase) * r.width
                        ctx.fill(Path(CGRect(x: mx - 1, y: r.maxY - 6, width: 2, height: 6)), with: .color(ink.opacity(0.8)))
                    }
                    if frozen {
                        ctx.draw(Text("FROZEN").font(.system(size: 11, weight: .heavy)).kerning(1.6).foregroundColor(color),
                                 at: CGPoint(x: r.maxX - 4, y: r.minY + 8), anchor: .trailing)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { gs in
                    guard pressGate.admit(gs.startLocation) else { return }
                    let r = DustScreen.area(g.size)
                    if !dragging { dragging = true; face.begin() }
                    face.set("dust.position", Double(min(max((gs.location.x - r.minX) / max(r.width, 1), 0), 1)) * 100)
                }
                .onEnded { gs in
                    guard pressGate.end(gs.startLocation) else { return }
                    if dragging { face.end() }
                    dragging = false
                })
            .accessibilityElement()
            .accessibilityLabel(sample ? "The sound, with where the grains read" : "The last four seconds, with where the grains read")
            .accessibilityValue("Position \(Int(played * 100)) percent")
        }
    }

    /// The drawing area inside the glass (room for the time labels underneath).
    static func area(_ size: CGSize) -> CGRect { CGRect(x: 14, y: 14, width: max(1, size.width - 28), height: max(1, size.height - 40)) }
}
