// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - SHAPESHIFT's face (rose)
//
// Header: MODE (LIVE · MIX), TRANSFORM, FOLLOW PROJECT KEY with KEY and SCALE (dimmed while the
// song's key is followed); the status line gives the sung note and the delay at the session's rate.
// The screen is the voice map: across, where each voice sits left to right; up and down, how far
// it sings from the voice coming in (the key's notes drawn as lines, the sung note in the middle).
// LEAD, the two doubles and each harmony are dots, their size the level; a harmony's dot shows
// the note it sings. Below: LEAD (PITCH, FINE, FORMANT, LEVEL, PAN), DOUBLE (amount, DETUNE,
// SPREAD, WIDTH), MOTION (HARMONY counted in SCALE steps or SEMITONES, VOICE range, SMOOTH,
// HUMANIZE), the four harmony VOICEs (each its own latch, INTERVAL, FORMANT, LEVEL, PAN) and
// OUTPUT (INPUT, MIX, OUTPUT). Follows the shell's palette and theme; the screen is dark glass.

extension FaceAccent {
    /// Rose: no other stock plug-in uses it.
    static let shapeshift = FaceAccent(light: Color(red: 0.70, green: 0.16, blue: 0.40), dark: Color(red: 1.00, green: 0.42, blue: 0.66))
}

extension InstrumentFaces {
    @MainActor static func shapeshift(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .shapeshift, design: CGSize(width: 1020, height: 760)) { ShapeshiftFace(instance: i) })
    }
}

/// What an INTERVAL reads as: scale steps as the interval they make ("3rd up"), semitones as
/// themselves.
enum ShapeshiftNames {
    static func interval(_ steps: Int, scaleSteps: Bool) -> String {
        guard steps != 0 else { return "UNISON" }
        let dir = steps > 0 ? "UP" : "DOWN"
        guard scaleSteps else { return "\(abs(steps)) ST \(dir)" }
        let n = abs(steps)
        let octaves = n / 7, step = n % 7
        let names = ["OCTAVE", "2ND", "3RD", "4TH", "5TH", "6TH", "7TH"]
        if step == 0 { return (octaves == 1 ? "OCTAVE" : "\(octaves) OCTAVES") + " " + dir }
        return names[step] + (octaves > 0 ? " +\(octaves) OCT" : "") + " " + dir
    }
}

private struct ShapeshiftFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<10, step: 0.05))
    }

    var body: some View {
        let m = meters.values
        let following = face.on("shape.songkey")
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("SHAPESHIFT", "Vocal transformer · pitch, formants, doubles, harmonies", status: status(m),
                       lamp: m.indices.contains(Shapeshift.Meter.sung) && m[Shapeshift.Meter.sung] > 0) {
                HStack(spacing: 8) {
                    FaceKeys("shape.mode", height: 30, fontSize: 10.5, look: .solid).frame(width: 130)
                    FaceSelector("shape.transform", width: 140, height: 40, arrows: true, fontSize: 10.5)
                    FaceLatch("shape.songkey", title: "FOLLOW KEY", width: 104)
                    HStack(spacing: 6) {
                        FaceSelector("shape.root", width: 70, height: 40, arrows: true, fontSize: 11)
                        FaceSelector("shape.scale", width: 150, height: 40, arrows: true, fontSize: 10)
                    }
                    .opacity(following ? 0.42 : 1)
                }
            }
            ShapeshiftScreen(meters: m)
                .frame(height: 196)
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                FacePlate("LEAD", titleSize: 15, padding: 8) {
                    HStack(alignment: .top, spacing: 4) {
                        KitFaceKnob("shape.pitch", size: 70, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("shape.fine", size: 50, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("shape.formant", size: 70, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("shape.lead", size: 50, label: "LEVEL", top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("shape.leadpan", size: 50, label: "PAN", top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 380)
                FacePlate("DOUBLE", titleSize: 15, padding: 8) {
                    HStack(alignment: .top, spacing: 4) {
                        KitFaceKnob("shape.double", size: 62, label: "AMOUNT", top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("shape.dbl.detune", size: 48, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("shape.dbl.delay", size: 48, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("shape.dbl.width", size: 48, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                    .opacity(face.value("shape.double") > 0 ? 1 : 0.42)
                }
                FacePlate("MOTION", titleSize: 15, padding: 8) {
                    VStack(spacing: 6) {
                        FaceKeys("shape.hmode", height: 26, fontSize: 10)
                        HStack(alignment: .top, spacing: 4) {
                            KitFaceKnob("shape.glide", size: 48, top: true, labelSize: 10).frame(maxWidth: .infinity)
                            KitFaceKnob("shape.humanize", size: 48, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        }
                        FaceSelector("shape.range", width: 150, height: 34, arrows: true, fontSize: 10)
                    }
                }
                .frame(width: 210)
            }
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                ForEach(1...Shapeshift.harmonies, id: \.self) { n in harmony(n) }
                FacePlate("OUTPUT", titleSize: 15, padding: 8) {
                    VStack(spacing: 4) {
                        KitFaceKnob("shape.mix", size: 56, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        HStack(alignment: .top, spacing: 4) {
                            KitFaceKnob("shape.input", size: 42, top: true, labelSize: 10).frame(maxWidth: .infinity)
                            KitFaceKnob("shape.output", size: 42, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        }
                    }
                }
                .frame(width: 150)
            }
            .frame(maxHeight: .infinity)
        }
    }

    /// One harmony voice: its latch in the title row, the interval named underneath.
    private func harmony(_ n: Int) -> some View {
        let p = "shape.h\(n)"
        let on = face.on(p + ".on")
        let steps = face.index(p + ".int")
        return FacePlate(nil, titleSize: 15, padding: 8) {
            VStack(spacing: 5) {
                FaceLatch(p + ".on", title: "VOICE \(n)", width: 150, height: 28)
                VStack(spacing: 5) {
                    KitFaceKnob(p + ".int", size: 56, label: "INTERVAL",
                                caption: ShapeshiftNames.interval(steps, scaleSteps: face.index("shape.hmode") == 0), top: true, labelSize: 10.5)
                    HStack(alignment: .top, spacing: 4) {
                        KitFaceKnob(p + ".formant", size: 40, label: "FORMANT", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                        KitFaceKnob(p + ".level", size: 40, label: "LEVEL", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                        KitFaceKnob(p + ".pan", size: 40, label: "PAN", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                    }
                }
                .opacity(on ? 1 : 0.42)
            }
        }
    }

    /// The sung note (with cents) · MODE and its delay at the session's rate.
    private func status(_ m: [Float]) -> String {
        let mode = face.index("shape.mode") == 1 ? 1 : 0
        let ms = String(format: "%.1f ms", Double(Shapeshift.latency(mode: mode, sampleRate: instance.sampleRate)) / max(instance.sampleRate, 1) * 1000)
        guard m.indices.contains(Shapeshift.Meter.sung), m[Shapeshift.Meter.sung] > 0 else { return "NO VOICE  ·  " + ms }
        return ShapeshiftScreen.noteName(m[Shapeshift.Meter.sung]) + "  ·  " + ms
    }
}

/// The voice map: pan across, interval up and down (±14 semitones around the sung note).
private struct ShapeshiftScreen: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let meters: [Float]

    static func noteName(_ midi: Float) -> String {
        let n = Int(midi.rounded())
        let c = Int(((midi - Float(n)) * 100).rounded())
        return NoteName.letters[((n % 12) + 12) % 12] + "\(n / 12 - 1)" + (c == 0 ? "" : String(format: " %+d", c))
    }

    var body: some View {
        let color = accent
        let sung = meters.indices.contains(Shapeshift.Meter.sung) ? meters[Shapeshift.Meter.sung] : 0
        let mask = UInt16(max(0, meters.indices.contains(Shapeshift.Meter.mask) ? meters[Shapeshift.Meter.mask] : 0))
        let dots = voices(sung: sung, mask: mask)
        FaceScreen(glow: sung > 0 ? 0.35 : 0.08) {
            Canvas { ctx, size in
                let r = CGRect(x: 40, y: 14, width: size.width - 56, height: size.height - 34)
                let ink = FaceGlass.ink
                let span: Float = 14
                func y(_ semis: Float) -> CGFloat { r.midY - CGFloat(semis / span) * r.height / 2 }
                func x(_ pan: Float) -> CGFloat { r.midX + CGFloat(pan) * r.width / 2 }
                // The key's notes around the sung one (lines), the sung note itself (brighter).
                let base = Int(sung.rounded())
                for s in -14...14 {
                    let note = base + s
                    let inKey = mask == 0 || mask & (1 << UInt16(((note % 12) + 12) % 12)) != 0
                    guard inKey else { continue }
                    var line = Path()
                    let yy = y(Float(note) - (sung > 0 ? sung : Float(base)))
                    line.move(to: CGPoint(x: r.minX, y: yy)); line.addLine(to: CGPoint(x: r.maxX, y: yy))
                    ctx.stroke(line, with: .color(ink.opacity(s == 0 ? 0.35 : 0.1)), lineWidth: s == 0 ? 1.2 : 0.8)
                }
                ctx.draw(Text("L").font(.system(size: 10, weight: .bold)).foregroundColor(ink.opacity(0.6)), at: CGPoint(x: r.minX, y: r.maxY + 10))
                ctx.draw(Text("R").font(.system(size: 10, weight: .bold)).foregroundColor(ink.opacity(0.6)), at: CGPoint(x: r.maxX, y: r.maxY + 10))
                ctx.draw(Text(sung > 0 ? ShapeshiftScreen.noteName(sung) : "—").font(.system(size: 11, weight: .bold)).foregroundColor(ink),
                         at: CGPoint(x: r.minX - 4, y: r.midY), anchor: .trailing)
                for d in dots {
                    let p = CGPoint(x: x(d.pan), y: y(max(-span, min(span, d.semis))))
                    let radius = CGFloat(5 + 9 * max(0, min(1, d.level)))
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)),
                             with: .color(color.opacity(d.lead ? 0.95 : 0.6)))
                    ctx.draw(Text(d.label).font(.system(size: 10, weight: .bold)).foregroundColor(ink),
                             at: CGPoint(x: p.x, y: p.y - radius - 3), anchor: .bottom)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Voice map: each voice's place left to right and its interval from the sung note")
    }

    private struct Dot { var pan: Float; var semis: Float; var level: Float; var label: String; var lead: Bool }

    private func voices(sung: Float, mask: UInt16) -> [Dot] {
        func level(_ db: Double) -> Float { db <= -59.9 ? 0 : Float(pow(10, db / 20)) }
        var out: [Dot] = []
        let lead = Float(face.index("shape.pitch")) + Float(face.value("shape.fine") / 100)
        out.append(Dot(pan: Float(face.value("shape.leadpan") / 100), semis: lead, level: level(face.value("shape.lead")), label: "LEAD", lead: true))
        let amount = Float(face.value("shape.double") / 100)
        if amount > 0 {
            let w = Float(face.value("shape.dbl.width") / 100), d = Float(face.value("shape.dbl.detune") / 100)
            out.append(Dot(pan: -w, semis: lead - d, level: amount * 0.8, label: "DBL", lead: false))
            out.append(Dot(pan: w, semis: lead + d, level: amount * 0.8, label: "DBL", lead: false))
        }
        for n in 1...Shapeshift.harmonies where face.on("shape.h\(n).on") {
            let p = "shape.h\(n)"
            let i = Shapeshift.Meter.harmony1 + n - 1
            let heard = meters.indices.contains(i) ? meters[i] : 0
            // While a voice is heard, the note it sings; else the interval as set.
            let steps = face.index(p + ".int")
            let set = face.index("shape.hmode") == 0 ? Float(Shapeshift.scaleStep(from: 60, steps: steps, mask: mask) - 60) : Float(steps)
            let semis = heard > 0 && sung > 0 ? heard - sung : set
            let label = heard > 0 ? ShapeshiftScreen.noteName(heard).components(separatedBy: " ").first ?? "\(n)" : "\(n)"
            out.append(Dot(pan: Float(face.value(p + ".pan") / 100), semis: semis, level: level(face.value(p + ".level")), label: label, lead: false))
        }
        return out
    }
}
