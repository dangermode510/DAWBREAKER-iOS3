// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - SUBLINE, GRAND, HORNLINE and CHAMBER faces
//
// The modelled instruments, laid out after their approved face designs. Each screen draws the
// newest note from its onset as it plays (a pluck's decay, a piano note's hammer and ring, a
// horn's attack and articulation) over the patch's own note as a ghost. HORNLINE's screen has
// no writing on it: the articulation shows on its keys below. CHAMBER's screen writes the
// articulation playing now over the section's strings, drawn as ribbons from the live sound.

extension InstrumentFaces {
    @MainActor static func subline(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .subline) { SublineFace(instance: i) })
    }
    @MainActor static func grand(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .grand) { GrandFace(instance: i) })
    }
    @MainActor static func hornline(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .hornline) { HornlineFace(instance: i) })
    }
    @MainActor static func chamber(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .chamber) { ChamberFace(instance: i) })
    }
}

extension FaceAccent {
    static let chamber = FaceAccent(light: Color(red: 0.30, green: 0.55, blue: 0.35), dark: Color(red: 0.55, green: 0.80, blue: 0.58))
}

// MARK: SUBLINE

private struct SublineFace: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @StateObject private var meters: FaceMeterPoll

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterPoll(instance))
    }

    private var style: String { Subline.styles[min(max(face.index("subline.style"), 0), Subline.styles.count - 1)] }

    var body: some View {
        let playing = meters.voices > 0
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("SUBLINE", "Modelled bass",
                       status: "LIVE: \(playing ? "PLAYING" : "READY")   |   VOICES \(face.index("subline.voices"))   |   MODE \(style)",
                       lamp: playing, rule: false)
            FacePlate(padding: 10, fit: false) {
                VStack(spacing: 10) {
                    FaceStrikeScreen(instance: instance, right: "\(style)  ·  PHYSICAL MODEL", note: 40, seconds: 2, hold: 1.2)
                    HStack(spacing: 14) {
                        FaceTitle("STYLE", size: 19).frame(width: 110, alignment: .leading)
                        Rectangle().fill(palette.textPrimary.opacity(0.2)).frame(width: 1, height: 26)
                        FaceKeys("subline.style", height: 34, fontSize: 13.5)
                    }
                    .frame(height: 38)
                }
            }
            .frame(height: 232)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("TONE", titleSize: 19, padding: 10) {
                    HStack(spacing: 10) {
                        KitFaceKnob("subline.tone", size: 96, label: "TONE", inside: true)
                        FaceDivider()
                        KitFaceKnob("subline.pickup", size: 74, label: "PICKUP", inside: true).frame(maxWidth: .infinity)
                        KitFaceKnob("subline.position", size: 74, label: "PLUCK POSITION", inside: true).frame(maxWidth: .infinity)
                        KitFaceKnob("subline.amp", size: 74, label: "AMP", inside: true).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 494)
                FacePlate("PLAYING", titleSize: 19, padding: 10) {
                    HStack(spacing: 8) {
                        KitFaceKnob("subline.sustain", size: 80, label: "SUSTAIN", inside: true).frame(maxWidth: .infinity)
                        KitFaceKnob("subline.noise", size: 80, label: "FINGER NOISE", inside: true).frame(maxWidth: .infinity)
                        KitFaceKnob("subline.velocity", size: 80, label: "VELOCITY", inside: true).frame(maxWidth: .infinity)
                        KitFaceKnob("subline.release", size: 80, label: "RELEASE", inside: true, format: .seconds).frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 150)
            FacePlate(padding: 10) {
                HStack(spacing: 16) {
                    FaceTitle("VOICE", size: 22).frame(width: 110, alignment: .leading)
                    FaceVoiceControls("subline", legato: .keys, knob: 70, volume: 80, inside: true, voicesUnit: "voices", spacing: 16)
                }
            }
            .frame(height: 104)
            FacePiano(instance: instance, lowest: 24, whites: 36)
        }
    }
}

// MARK: GRAND

private struct GrandFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterPoll

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterPoll(instance))
    }

    var body: some View {
        let playing = meters.voices > 0
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("GRAND", "Modelled grand piano",
                       status: "LIVE   |   VOICES \(face.index("grand.voices"))   |   LEGATO \(face.on("grand.mono") ? "ON" : "OFF")",
                       lamp: playing)
            FaceStrikeScreen(instance: instance, center: "HAMMERS  ·  STRINGS  ·  ROOM", note: 60, seconds: 3, hold: 2, columns: 360, strings: true)
                .frame(height: 136)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("TONE", line: true, titleSize: 20, padding: 10) {
                    VStack(spacing: 6) {
                        KitFaceKnob("grand.tone", size: 92, label: "TONE", inside: true)
                        HStack(alignment: .top, spacing: 4) {
                            KitFaceKnob("grand.hammer", size: 50, label: "HAMMER", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                            KitFaceKnob("grand.lid", size: 50, label: "LID", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                            KitFaceKnob("grand.stretch", size: 50, label: "STRETCH", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                            KitFaceKnob("grand.unison", size: 50, label: "STRING DETUNE", top: true, format: .plain(1), labelSize: 9.5)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                .frame(width: 350)
                FacePlate("PLAYING", line: true, titleSize: 20, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("grand.dynamics", size: 66, label: "DYNAMICS", top: true).frame(maxWidth: .infinity)
                        KitFaceKnob("grand.sustain", size: 66, label: "SUSTAIN", top: true).frame(maxWidth: .infinity)
                        KitFaceKnob("grand.release", size: 66, label: "RELEASE", top: true, format: .seconds).frame(maxWidth: .infinity)
                        KitFaceKnob("grand.noise", size: 66, label: "MECHANICS", top: true).frame(maxWidth: .infinity)
                    }
                    .padding(.top, 18)
                }
                .frame(width: 364)
                FacePlate("SPACE", line: true, titleSize: 20, padding: 10) {
                    HStack(alignment: .center, spacing: 8) {
                        KitFaceKnob("grand.width", size: 70, label: "WIDTH", top: true).frame(maxWidth: .infinity)
                        KitFaceKnob("grand.room", size: 112, label: "ROOM", top: true).frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 232)
            FacePlate(padding: 10) {
                HStack(spacing: 16) {
                    FaceTitle("VOICE", size: 22).frame(width: 110, alignment: .leading)
                    FaceVoiceControls("grand", legato: .keys, knob: 62, volume: 70, top: true, voicesUnit: "voices", spacing: 16, glide: false)
                }
            }
            .frame(height: 112)
            FacePiano(instance: instance, lowest: 36, whites: 36)
        }
    }
}

// MARK: HORNLINE

private struct HornlineFace: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @StateObject private var meters: FaceMeterPoll

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterPoll(instance))
    }

    var body: some View {
        let horn = Hornline.instruments[min(max(face.index("hornline.instrument"), 0), Hornline.instruments.count - 1)]
        let switching = face.on("hornline.keyswitch")
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("HORNLINE", "Brass & sax", status: "LIVE:  \(horn)   •   VOICES \(face.index("hornline.voices"))",
                       lamp: meters.voices > 0)
            HStack(spacing: KitFaceLayout.gap) {
                // The display carries no title or writing: only the sound.
                FacePlate(padding: 8, fit: false) {
                    FaceStrikeScreen(instance: instance, note: 60, seconds: 2.5, hold: 1.4, columns: 340)
                }
                .frame(width: 562)
                FacePlate("INSTRUMENT", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(spacing: 4) {
                            FaceLabel("INSTRUMENT", size: 10.5)
                            FaceSelector("hornline.instrument", width: 170, height: 84, arrows: true, fontSize: 13)
                        }
                        FaceDivider()
                        KitFaceKnob("hornline.players", size: 56, label: "PLAYERS", caption: "1 – 6", top: true, format: .count(""))
                        FaceDivider()
                        KitFaceKnob("hornline.spread", size: 56, label: "TUNING SPREAD", caption: "0 – 30", top: true, format: .plain(0))
                    }
                }
            }
            .frame(height: 140)
            FacePlate(padding: 10) {
                HStack(spacing: 12) {
                    FaceTitle("ARTICULATION", size: 16).frame(width: 140, alignment: .leading)
                    articulations
                    FaceDivider()
                    VStack(spacing: 4) {
                        FaceLabel("KEYSWITCH C1", size: 10.5)
                        FaceOnOff("hornline.keyswitch", look: .solid, height: 26, lamp: false).frame(width: 150)
                    }
                }
            }
            .frame(height: 62)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("TONE", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("hornline.brightness", size: 56, label: "BRIGHTNESS", top: true).frame(maxWidth: .infinity)
                        KitFaceKnob("hornline.breath", size: 56, label: "BREATH", top: true).frame(maxWidth: .infinity)
                        KitFaceKnob("hornline.growl", size: 56, label: "GROWL", top: true).frame(maxWidth: .infinity)
                        FaceDivider()
                        VStack(spacing: 6) {
                            FaceLabel("MUTE", size: 10)
                            FaceOnOff("hornline.mute", vertical: true, look: .solid, height: 26, lamp: false).frame(width: 64)
                        }
                    }
                }
                .frame(width: 364)
                FacePlate("EXPRESSION", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        VStack(spacing: 6) {
                            FaceLabel("DYNAMICS", size: 10)
                            FaceKeys("hornline.dynSource", height: 26, fontSize: 10.5, vertical: true, look: .solid, lamp: false)
                                .frame(width: 112)
                        }
                        FaceDivider()
                        KitFaceKnob("hornline.scoop", size: 56, label: "SCOOP", top: true).frame(maxWidth: .infinity)
                        KitFaceKnob("hornline.vibrato", size: 56, label: "VIBRATO", top: true).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 300)
                FacePlate("ENVELOPE", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("hornline.attack", size: 56, label: "ATTACK", top: true, format: .seconds).frame(maxWidth: .infinity)
                        KitFaceKnob("hornline.release", size: 56, label: "RELEASE", top: true, format: .seconds).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 186)
                FacePlate("SPACE", titleSize: 17, padding: 10) {
                    KitFaceKnob("hornline.room", size: 56, label: "ROOM", top: true)
                }
            }
            .frame(height: 142)
            FacePlate(padding: 10) {
                HStack(spacing: 16) {
                    FaceTitle("VOICE", size: 20).frame(width: 96, alignment: .leading)
                    FaceVoiceControls("hornline", legato: .keysVertical, knob: 58, volume: 64, top: true, voicesUnit: "voices", spacing: 16)
                }
            }
            .frame(height: 112)
            FacePiano(instance: instance, lowest: 24, whites: 36,
                      tinted: switching ? KitKeyswitch.first..<(KitKeyswitch.first + Hornline.articulations.count) : nil)
        }
    }

    /// One key per articulation; the lit one is what plays now (picked here or by a keyswitch).
    private var articulations: some View {
        let playing = meters.playingArticulation
        let current = playing >= 0 ? playing : face.index("hornline.artic")
        return HStack(spacing: 7) {
            ForEach(Array(Hornline.articulations.enumerated()), id: \.offset) { i, name in
                Button { face.tap("hornline.artic", Double(i)) } label: {
                    Text(name)
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(i == current ? Color.white : palette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .faceKey(on: i == current, accent: accent, look: .solid)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .accessibilityAddTraits(i == current ? .isSelected : [])
            }
        }
    }
}

// MARK: CHAMBER

private struct ChamberFace: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @StateObject private var meters: FaceMeterPoll

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterPoll(instance))
    }

    private var current: Int {
        let playing = meters.playingArticulation
        let i = playing >= 0 ? playing : face.index("chamber.artic")
        return min(max(i, 0), Chamber.articulations.count - 1)
    }

    var body: some View {
        let section = Chamber.sections[min(max(face.index("chamber.section"), 0), Chamber.sections.count - 1)]
        let switching = face.on("chamber.keyswitch")
        let artic = Chamber.articulations[current]
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("CHAMBER", "String ensemble",
                       status: "PLAYING:  \(artic)   |   SECTION:  \(section)   |   VOICES  \(face.index("chamber.voices"))",
                       lamp: meters.voices > 0)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate(padding: 8, fit: false) {
                    ChamberScreen(instance: instance, articulation: artic, switching: switching)
                }
                .frame(width: 562)
                FacePlate("SECTION", titleSize: 17, padding: 10) {
                    VStack(spacing: 10) {
                        FaceKeys("chamber.section", height: 34, fontSize: 11.5, look: .solid, lamp: false)
                        HStack(spacing: 8) {
                            KitFaceLamp(on: meters.voices > 0, size: 9)
                            Text(meters.voices > 0 ? "\(section)  ·  \(meters.voices) PLAYING" : "\(section)  ·  READY")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(palette.textSecondary)
                                .lineLimit(1)
                                .contentTransition(.numericText())
                                .animation(.easeOut(duration: 0.15), value: meters.voices)
                        }
                    }
                }
            }
            .frame(height: 140)
            FacePlate(padding: 10) {
                HStack(spacing: 12) {
                    FaceTitle("ARTICULATION", size: 16).frame(width: 140, alignment: .leading)
                    articulations
                    FaceDivider()
                    VStack(spacing: 4) {
                        FaceLabel("KEYSWITCH C1", size: 10.5)
                        FaceOnOff("chamber.keyswitch", look: .solid, height: 26, lamp: false).frame(width: 150)
                    }
                }
            }
            .frame(height: 62)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("PLAYERS", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("chamber.players", size: 52, label: "PLAYERS", caption: "1 – \(Chamber.maxPlayers)", top: true, format: .count(""))
                            .frame(maxWidth: .infinity)
                        KitFaceKnob("chamber.spread", size: 52, label: "SPREAD", caption: "0 – 30", top: true, format: .plain(0))
                            .frame(maxWidth: .infinity)
                        KitFaceKnob("chamber.width", size: 52, label: "WIDTH", top: true).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 232)
                FacePlate("EXPRESSION", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        VStack(spacing: 6) {
                            FaceLabel("DYNAMICS", size: 10)
                            FaceKeys("chamber.dynSource", height: 26, fontSize: 10.5, vertical: true, look: .solid, lamp: false)
                                .frame(width: 104)
                        }
                        FaceDivider()
                        KitFaceKnob("chamber.vibrato", size: 52, label: "VIBRATO", top: true).frame(maxWidth: .infinity)
                        KitFaceKnob("chamber.vibRate", size: 52, label: "RATE", top: true).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 290)
                FacePlate("TONE", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("chamber.bow", size: 52, label: "BOW NOISE", top: true).frame(maxWidth: .infinity)
                        KitFaceKnob("chamber.body", size: 52, label: "BODY", top: true).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 166)
                FacePlate("ENVELOPE", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("chamber.attack", size: 52, label: "ATTACK", top: true, format: .seconds).frame(maxWidth: .infinity)
                        KitFaceKnob("chamber.release", size: 52, label: "RELEASE", top: true, format: .seconds).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 166)
                FacePlate("SPACE", titleSize: 17, padding: 10) {
                    KitFaceKnob("chamber.room", size: 52, label: "ROOM", top: true)
                }
            }
            .frame(height: 142)
            FacePlate(padding: 10) {
                HStack(spacing: 16) {
                    FaceTitle("VOICE", size: 20).frame(width: 96, alignment: .leading)
                    FaceVoiceControls("chamber", legato: .keys, knob: 58, volume: 64, top: true, voicesUnit: "voices", spacing: 16)
                }
            }
            .frame(height: 112)
            FacePiano(instance: instance, lowest: 24, whites: 36,
                      tinted: switching ? KitKeyswitch.first..<(KitKeyswitch.first + Chamber.articulations.count) : nil)
        }
    }

    /// One key per articulation; the lit one is what plays now (picked here or by a keyswitch).
    private var articulations: some View {
        let lit = current
        return HStack(spacing: 7) {
            ForEach(Array(Chamber.articulations.enumerated()), id: \.offset) { i, name in
                Button { face.tap("chamber.artic", Double(i)) } label: {
                    Text(name)
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(i == lit ? Color.white : palette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .faceKey(on: i == lit, accent: accent, look: .solid)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .accessibilityAddTraits(i == lit ? .isSelected : [])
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
