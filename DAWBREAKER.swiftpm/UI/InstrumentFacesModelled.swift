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
    static let hornline = FaceAccent(light: Color(red: 0.75, green: 0.55, blue: 0.18), dark: Color(red: 0.95, green: 0.75, blue: 0.35))
    static let chamber = FaceAccent(light: Color(red: 0.30, green: 0.55, blue: 0.35), dark: Color(red: 0.55, green: 0.80, blue: 0.58))
}

// MARK: HORNLINE

private struct HornlineFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance

    private static let sections: [FaceHUDSection] = [
        FaceHUDSection("Instrument", [
            .choice("hornline.instrument", "Instrument"), .choice("hornline.artic", "Articulation"),
            .ring("hornline.players", "Players", .count("")), .ring("hornline.spread", "Tuning spread"),
            .toggle("hornline.keyswitch", "Keyswitch C1")]),
        FaceHUDSection("Tone", [.ring("hornline.brightness", "Brightness"), .ring("hornline.breath", "Breath"),
                                .ring("hornline.growl", "Growl"), .toggle("hornline.mute", "Mute")]),
        FaceHUDSection("Expression", [.choice("hornline.dynSource", "Dynamics"), .ring("hornline.scoop", "Scoop"),
                                      .ring("hornline.vibrato", "Vibrato")]),
        FaceHUDSection("Envelope", [.ring("hornline.attack", "Attack", .seconds), .ring("hornline.release", "Release", .seconds)]),
        FaceHUDSection("Space", [.ring("hornline.room", "Room")]),
        .voice("hornline", voicesUnit: "voices"),
    ]

    var body: some View {
        let switching = face.on("hornline.keyswitch")
        FaceHUDLayout(sections: Self.sections) {
            // The display carries no title or writing: only the sound.
            FacePlate(padding: 8, fit: false) {
                FaceStrikeScreen(instance: instance, note: 60, seconds: 2.5, hold: 1.4, columns: 340)
            }
        } below: {
            FacePiano(instance: instance, lowest: 24, whites: 36,
                      tinted: switching ? KitKeyswitch.first..<(KitKeyswitch.first + Hornline.articulations.count) : nil)
                .frame(height: 116)
        }
    }
}

// MARK: CHAMBER

private struct ChamberFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterPoll

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterPoll(instance))
    }

    /// The articulation playing now (picked here or by a keyswitch).
    private var current: Int {
        let playing = meters.playingArticulation
        let i = playing >= 0 ? playing : face.index("chamber.artic")
        return min(max(i, 0), Chamber.articulations.count - 1)
    }

    private static let sections: [FaceHUDSection] = [
        FaceHUDSection("Section", [.choice("chamber.section", "Section"), .choice("chamber.artic", "Articulation"),
                                   .toggle("chamber.keyswitch", "Keyswitch C1")]),
        FaceHUDSection("Players", [.ring("chamber.players", "Players", .count("")), .ring("chamber.spread", "Spread"),
                                   .ring("chamber.width", "Width")]),
        FaceHUDSection("Expression", [.choice("chamber.dynSource", "Dynamics"), .ring("chamber.vibrato", "Vibrato"),
                                      .ring("chamber.vibRate", "Rate")]),
        FaceHUDSection("Tone", [.ring("chamber.bow", "Bow noise"), .ring("chamber.body", "Body")]),
        FaceHUDSection("Envelope", [.ring("chamber.attack", "Attack", .seconds), .ring("chamber.release", "Release", .seconds)]),
        FaceHUDSection("Space", [.ring("chamber.room", "Room")]),
        .voice("chamber", voicesUnit: "voices"),
    ]

    var body: some View {
        let switching = face.on("chamber.keyswitch")
        FaceHUDLayout(sections: Self.sections) {
            FacePlate(padding: 8, fit: false) {
                ChamberScreen(instance: instance, articulation: Chamber.articulations[current], switching: switching)
            }
        } below: {
            FacePiano(instance: instance, lowest: 24, whites: 36,
                      tinted: switching ? KitKeyswitch.first..<(KitKeyswitch.first + Chamber.articulations.count) : nil)
                .frame(height: 116)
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
    let switching: Bool

    init(instance: KitInstance, articulation: String, switching: Bool) {
        _feed = StateObject(wrappedValue: FaceWaveFeed(instance: instance, mode: .scope(window: 1024)))
        self.articulation = articulation
        self.switching = switching
    }

    var body: some View {
        let pic = feed.picture
        let color = accent
        FaceScreen(glow: pic.energy) {
            ZStack {
                Canvas { ctx, size in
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
                    if switching {
                        Text("KEYSWITCHES C1 – F1")
                            .font(.system(size: 10.5, weight: .bold))
                            .tracking(1.5)
                            .foregroundStyle(color)
                            .transition(.opacity)
                    }
                }
                .animation(.spring(response: 0.28, dampingFraction: 0.72), value: articulation)
                .animation(.easeOut(duration: 0.2), value: switching)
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
