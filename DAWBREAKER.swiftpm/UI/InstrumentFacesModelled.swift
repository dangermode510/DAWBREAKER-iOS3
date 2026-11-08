// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - SUBLINE, GRAND and HORNLINE faces
//
// The modelled instruments, laid out after their approved face designs. Each screen draws the
// newest note from its onset as it plays (a pluck's decay, a piano note's hammer and ring, a
// horn's attack and articulation) over the patch's own note as a ghost. HORNLINE's screen has
// no writing on it: the articulation shows on its keys below.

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
                    FaceVoiceControls("grand", legato: .keys, knob: 62, volume: 70, top: true, voicesUnit: "voices", spacing: 16)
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
                        FaceLabel("KEYSWITCH C0", size: 10.5)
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
