// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Stock MIDI FX faces that make notes: ARPEGGIATOR, CHORD, REPEAT, GROOVE
//
// Each one: the header (name, a live status line, its latch), its keys and knobs in fixed
// places, a preview that redraws as the controls move (from the same helpers the engine
// plays with, so the preview is what you hear), and the LIVE screen (UI/MidiStockFaces.swift).
//   ARPEGGIATOR  RATE · MODE · OCTAVES · GATE, LATCH; PATTERN (16 steps of a C–G–E chord) + LIVE notes.
//   CHORD        CHORD (11 shapes) · VOICING · IN KEY; the chord one key plays + LIVE notes + keyboard.
//   REPEAT       RATE · REPEATS · DECAY; EACH NOTE (the hit and its repeats, as loud as they play)
//                + LIVE velocities.
//   GROOVE       TIMING · VELOCITY · CHANCE · PITCH ±; SPREAD (where 24 notes land) + LIVE notes.

// MARK: ARPEGGIATOR

struct ArpStockFace: View {
    @EnvironmentObject var ctx: MidiFaceContext

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            MidiFaceHeader(status: status, lamp: ctx.on("arp.latch")) { MidiLatch(id: "arp.latch") }
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("RATE", rule: true) { MidiKeys(id: "arp.rate") }
                FacePlate("MODE", rule: true) { MidiKeys(id: "arp.mode") }
            }
            .frame(height: 108)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("OCTAVES", rule: true) { MidiKeys(id: "arp.octaves") }
                FacePlate("GATE", rule: true) { MidiKnob(id: "arp.gate", size: 72, label: "") }
                    .frame(width: 240)
            }
            .frame(height: 128)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("PATTERN", rule: true, fit: false) { ArpPatternStrip() }
                    .frame(width: 420)
                MidiLiveScreen(trace: .notes, hint: "HOLD A CHORD")
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var status: String {
        let octaves = ctx.index("arp.octaves") + 1
        return [ctx.spec("arp.mode").formatted(ctx.value("arp.mode")), ctx.spec("arp.rate").formatted(ctx.value("arp.rate")),
                octaves == 1 ? "1 OCTAVE" : "\(octaves) OCTAVES", "GATE " + ctx.spec("arp.gate").formatted(ctx.value("arp.gate"))]
            .joined(separator: "  ·  ")
    }
}

/// The first 16 steps for a C–G–E chord at the current MODE and OCTAVES; each bar is as long
/// as the GATE and sits as high as its note. RANDOM shows that there is no fixed order.
private struct ArpPatternStrip: View {
    @EnvironmentObject var ctx: MidiFaceContext
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    static let steps = 16
    static let chord = [0, 7, 4]           // C, G, E as played

    var body: some View {
        let octaves = ctx.index("arp.octaves") + 1
        let pitches = ArpModule.pattern(mode: ctx.index("arp.mode"), octaves: octaves, played: Self.chord, steps: Self.steps)
        let top = Double(12 * octaves - 1)
        let gate = ctx.spec("arp.gate")
        let gateFraction = CGFloat(min(max(ctx.value("arp.gate") / max(gate.maximum, 1), 0.05), 1))
        GeometryReader { g in
            let cell = g.size.width / CGFloat(Self.steps)
            let barH: CGFloat = 12
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.well)
                ForEach(0..<Self.steps, id: \.self) { s in
                    Rectangle().fill(palette.textPrimary.opacity(s % 4 == 0 ? 0.22 : 0.08))
                        .frame(width: 1, height: g.size.height)
                        .offset(x: CGFloat(s) * cell)
                }
                if let pitches {
                    ForEach(Array(pitches.enumerated()), id: \.offset) { s, p in
                        let y = (g.size.height - barH - 12) * CGFloat(1 - Double(p) / max(top, 1)) + 6
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(accent)
                            .frame(width: max(4, (cell - 4) * gateFraction), height: barH)
                            .offset(x: CGFloat(s) * cell + 2, y: y)
                    }
                } else {
                    Text("RANDOM: EACH STEP PICKS ANY HELD NOTE")
                        .font(.system(size: 13, weight: .heavy))
                        .kerning(1.2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(palette.textSecondary)
                        .frame(width: g.size.width, height: g.size.height)
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.78), value: pitches ?? [])
            .animation(.easeOut(duration: 0.15), value: gateFraction)
        }
        .accessibilityElement()
        .accessibilityLabel("Pattern preview")
    }
}

// MARK: CHORD

struct ChordStockFace: View {
    @EnvironmentObject var ctx: MidiFaceContext
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    /// The key the preview plays the chord from (C3).
    static let previewRoot = 48

    var body: some View {
        let chord = ChordModule.chord(root: Self.previewRoot, type: ctx.index("chord.type"), voicing: ctx.index("chord.voicing"), mask: mask)
        VStack(spacing: KitFaceLayout.gap) {
            MidiFaceHeader(status: status, lamp: ctx.on("chord.scale")) { MidiLatch(id: "chord.scale", title: "IN KEY") }
            FacePlate("CHORD", rule: true) { MidiKeys(id: "chord.type", height: 40, fontSize: 12.5) }
                .frame(height: 84)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("VOICING", rule: true) { MidiKeys(id: "chord.voicing") }
                    .frame(width: 440)
                FacePlate("C3 PLAYS", rule: true) {
                    HStack(spacing: 10) {
                        ForEach(Array(chord.enumerated()), id: \.offset) { _, p in
                            Text(NoteName.of(p))
                                .font(.system(size: 20, weight: .black))
                                .monospacedDigit()
                                .foregroundStyle(palette.textPrimary)
                                .frame(minWidth: 56)
                                .padding(.vertical, 6)
                                .faceKey(on: true, accent: accent)
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                        Spacer(minLength: 0)
                    }
                    .animation(.spring(response: 0.3, dampingFraction: 0.75), value: chord)
                }
            }
            .frame(height: 100)
            MidiLiveScreen(trace: .notes, hint: "PLAY A KEY")
                .frame(maxHeight: .infinity)
            FacePlate(padding: 8) {
                MidiKeyboard(low: 36, octaves: 4, preview: Set(chord))
                    .frame(height: 96)
            }
            .frame(height: 112)
        }
    }

    private var mask: UInt16 { ctx.on("chord.scale") ? ctx.keyMask : 0 }

    private var status: String {
        let type = ctx.spec("chord.type").formatted(ctx.value("chord.type"))
        let voicing = ctx.spec("chord.voicing").formatted(ctx.value("chord.voicing"))
        let key = ctx.on("chord.scale") && ctx.keyMask != 0 ? "IN " + ctx.keyLabel : "AS SHAPED"
        return [type, voicing, key].joined(separator: "  ·  ")
    }
}

// MARK: REPEAT

struct RepeatStockFace: View {
    @EnvironmentObject var ctx: MidiFaceContext

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            MidiFaceHeader(status: status)
            FacePlate("RATE", rule: true) { MidiKeys(id: "repeat.rate") }
                .frame(height: 100)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("REPEATS", rule: true) {
                    HStack(alignment: .top, spacing: 6) {
                        MidiKnob(id: "repeat.count", size: 84, format: .count(""))
                        MidiKnob(id: "repeat.decay", size: 84)
                    }
                }
                .frame(width: 330)
                FacePlate("EACH NOTE", rule: true, fit: false) { RepeatPreview() }
            }
            .frame(height: 186)
            MidiLiveScreen(trace: .velocity, caption: "LIVE · VELOCITY", hint: "PLAY NOTES")
                .frame(maxHeight: .infinity)
        }
    }

    private var status: String {
        let n = ctx.index("repeat.count")
        return [ctx.spec("repeat.rate").formatted(ctx.value("repeat.rate")), n == 1 ? "1 REPEAT" : "\(n) REPEATS",
                "DECAY " + ctx.spec("repeat.decay").formatted(ctx.value("repeat.decay"))].joined(separator: "  ·  ")
    }
}

/// The played note and its repeats on a beat ruler, each as tall as it plays (DECAY), the way
/// RepeatModule spaces and fades them.
private struct RepeatPreview: View {
    @EnvironmentObject var ctx: MidiFaceContext
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    static let firstVelocity: UInt8 = 112

    var body: some View {
        let division = RepeatModule.divisions[max(0, min(ctx.index("repeat.rate"), RepeatModule.divisions.count - 1))]
        let count = max(1, ctx.index("repeat.count"))
        let decay = Float(ctx.value("repeat.decay"))
        let velocities = (0...count).reduce(into: [UInt8]()) { v, i in
            v.append(i == 0 ? Self.firstVelocity : RepeatModule.decayed(v[i - 1], decay: decay))
        }
        let beats = max(1, (Double(count) * division).rounded(.up))
        GeometryReader { g in
            let w = g.size.width - 16, h = g.size.height - 16
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.well)
                ForEach(0...Int(beats), id: \.self) { b in
                    Rectangle().fill(palette.textPrimary.opacity(0.18))
                        .frame(width: 1, height: g.size.height)
                        .offset(x: 8 + w * CGFloat(Double(b) / beats))
                }
                ForEach(Array(velocities.enumerated()), id: \.offset) { i, v in
                    let height = max(4, h * CGFloat(v) / 127)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(accent.opacity(i == 0 ? 1 : 0.4 + 0.6 * Double(v) / 127))
                        .frame(width: 7, height: height)
                        .offset(x: 8 + w * CGFloat(Double(i) * division / beats) - 3.5, y: -8)
                }
            }
            .animation(.spring(response: 0.34, dampingFraction: 0.8), value: velocities)
            .animation(.spring(response: 0.34, dampingFraction: 0.8), value: division)
        }
        .accessibilityElement()
        .accessibilityLabel("Each note and its repeats")
    }
}

// MARK: GROOVE

struct GrooveStockFace: View {
    @EnvironmentObject var ctx: MidiFaceContext

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            MidiFaceHeader(status: status)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("HUMANIZE", rule: true) {
                    HStack(alignment: .top, spacing: 6) {
                        MidiKnob(id: "groove.timing", size: 76)
                        MidiKnob(id: "groove.velocity", size: 76)
                        MidiKnob(id: "groove.chance", size: 76)
                        MidiKnob(id: "groove.pitch", size: 76, format: .count("st"))
                    }
                }
                .frame(width: 520)
                FacePlate("SPREAD", rule: true, fit: false) { GrooveSpread() }
            }
            .frame(height: 210)
            MidiLiveScreen(trace: .notes, hint: "PLAY NOTES: GHOSTS ARE WHAT CAME IN")
                .frame(maxHeight: .infinity)
        }
    }

    private var status: String {
        ["LATE UP TO " + ctx.spec("groove.timing").formatted(ctx.value("groove.timing")),
         "VELOCITY ± " + ctx.spec("groove.velocity").formatted(ctx.value("groove.velocity")),
         ctx.spec("groove.chance").formatted(ctx.value("groove.chance")) + " PLAY",
         "PITCH ± \(ctx.index("groove.pitch"))"].joined(separator: "  ·  ")
    }
}

/// Where 24 evenly played notes land with these settings: later to the right (TIMING), up and
/// down (PITCH ±), larger and brighter as loud (VELOCITY), hollow when CHANCE drops them. The
/// same rolls every time, so turning a knob moves the dots instead of reshuffling them.
private struct GrooveSpread: View {
    @EnvironmentObject var ctx: MidiFaceContext
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    static let count = 24
    /// Fixed rolls per dot: timing, velocity, chance, pitch (0…1 each).
    static let rolls: [(Double, Double, Double, Double)] = {
        var rng = AudioRandom(seed: 0x6A0F)
        return (0..<count).map { _ in
            (Double.random(in: 0...1, using: &rng), Double.random(in: 0...1, using: &rng),
             Double.random(in: 0...1, using: &rng), Double.random(in: 0...1, using: &rng))
        }
    }()

    var body: some View {
        let timing = ctx.value("groove.timing"), maxTiming = ctx.spec("groove.timing").maximum
        let velocity = ctx.value("groove.velocity") / 100, chance = ctx.value("groove.chance") / 100
        let pitch = Double(ctx.index("groove.pitch"))
        GeometryReader { g in
            let slot = (g.size.width - 24) / CGFloat(Self.count)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.well)
                Rectangle().fill(palette.textPrimary.opacity(0.18))
                    .frame(height: 1).offset(y: g.size.height / 2)
                ForEach(0..<Self.count, id: \.self) { i in
                    let r = Self.rolls[i]
                    let late = CGFloat(timing / max(maxTiming, 1) * r.0) * slot * 2.5
                    let up = CGFloat(pitch * (r.3 * 2 - 1) / 12) * (g.size.height / 2 - 14)
                    let loud = max(0.15, min(1, 0.7 + (r.1 * 2 - 1) * velocity * 0.5))
                    let plays = r.2 < chance
                    let d = CGFloat(6 + 8 * loud)
                    Circle()
                        .fill(plays ? accent.opacity(0.35 + 0.65 * loud) : Color.clear)
                        .overlay(Circle().stroke(accent.opacity(plays ? 0 : 0.6), lineWidth: 1.5))
                        .frame(width: d, height: d)
                        .offset(x: 12 + CGFloat(i) * slot + late - d / 2, y: g.size.height / 2 - up - d / 2)
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.72), value: [timing, velocity, chance, pitch])
        }
        .accessibilityElement()
        .accessibilityLabel("Where notes land")
    }
}
