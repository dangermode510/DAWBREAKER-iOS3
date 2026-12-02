// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - FRACTURE's face (ultraviolet)
//
// Header: PATTERN keys A–D (switch live; automate PATTERN to switch on the grid); the status line
// names the pattern, how many steps hold a move, and the step playing. Below: the MOVE keys (the
// brush: — erases), CLEAR and RANDOM for the pattern on show. The step screen has three lanes,
// STEPS wide (steps past STEPS are dimmed): MOVE (tap or drag across to paint the brush; tapping a
// step that already holds the brush clears it), CHANCE (drag up and down, or across, to set each
// step's probability) and RATCHET (tap to step 1 → 2 → 3 → 4). The step playing is lit. Every
// tap or drag is one undo step and saves with the song. Plates: SEQUENCE (GRID, STEPS, VARIATION),
// MOVES (REPEAT, PITCH, FILTER, RESONANCE, SCRATCH) and OUTPUT (SMOOTH, MIX, OUTPUT). Follows the
// shell's palette and theme; the screen is dark glass.

extension FaceAccent {
    /// Ultraviolet: no other stock plug-in uses it.
    static let fracture = FaceAccent(light: Color(red: 0.52, green: 0.12, blue: 0.78), dark: Color(red: 0.80, green: 0.35, blue: 1.0))
}

extension InstrumentFaces {
    @MainActor static func fracture(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .fracture, design: CGSize(width: 1020, height: 660)) { FractureFace(instance: i) })
    }
}

/// The moves as the step cells print them.
private let fractureShort = ["", "RPT", "STUT", "REV", "SCR", "STOP", "UP", "DOWN", "FILT"]

/// The pattern on show (its own, or the factory one).
private func fractureSteps(_ face: FaceState, _ pattern: Int) -> [Fracture.Step] {
    Fracture.steps(face.model.extras.numbers[Fracture.patternKey(pattern)], pattern: pattern)
}

/// One edit of a pattern: saved in the song, one undo step (or part of the drag's one).
private func fractureEdit(_ face: FaceState, _ pattern: Int, _ label: String, _ change: (inout [Fracture.Step]) -> Void) {
    var steps = fractureSteps(face, pattern)
    change(&steps)
    let numbers = Fracture.numbers(steps)
    face.model.setMany(label) { _, extras in extras.numbers[Fracture.patternKey(pattern)] = numbers }
}

private struct FractureFace: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    /// Step, move and transport only: the face redraws once a step, never per audio block.
    @StateObject private var meters: FaceMeterRow
    @State private var brush = Fracture.Move.repeatSlice.rawValue

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<3, step: 0.5))
    }

    var body: some View {
        let m = meters.values
        let pattern = face.index("fr.pattern")
        let steps = fractureSteps(face, pattern)
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("FRACTURE", "Glitch sequencer · locked to the song", status: status(m, pattern, steps),
                       lamp: m.count > Fracture.Meter.move && m[Fracture.Meter.move] > 0.5) {
                HStack(spacing: 10) {
                    FaceTitle("PATTERN", size: 13)
                    FaceKeys("fr.pattern", height: 30, fontSize: 13, look: .solid).frame(width: 220)
                }
            }
            HStack(spacing: 6) {
                ForEach(0..<Fracture.moves.count, id: \.self) { k in
                    Button { brush = k } label: {
                        Text(k == 0 ? "ERASE" : Fracture.moves[k])
                            .font(.system(size: 10.5, weight: .heavy))
                            .foregroundStyle(brush == k ? Color.white : palette.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 30, maxHeight: 30)
                            .faceKey(on: brush == k, accent: accent, look: .solid)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(k == 0 ? "Erase brush" : "\(Fracture.moves[k].lowercased()) brush")
                    .accessibilityAddTraits(brush == k ? .isSelected : [])
                }
                Spacer(minLength: 10)
                FaceActionKey(title: "CLEAR", width: 86) {
                    fractureEdit(face, pattern, "clear pattern") { s in s = [Fracture.Step](repeating: Fracture.Step(), count: Fracture.maxSteps) }
                }
                FaceActionKey(title: "RANDOM", symbol: "dice", width: 120) {
                    fractureEdit(face, pattern, "random pattern") { s in s = FractureFace.random() }
                }
            }
            FractureGrid(pattern: pattern, steps: steps, count: face.index("fr.steps"), brush: brush,
                         playing: m.count > Fracture.Meter.step ? Int(m[Fracture.Meter.step].rounded()) : -1)
                .frame(maxHeight: .infinity)
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                FacePlate("SEQUENCE", titleSize: 15, padding: 8) {
                    HStack(alignment: .top, spacing: 6) {
                        VStack(spacing: 4) {
                            FaceSelector("fr.grid", width: 112, height: 34, arrows: true, fontSize: 12)
                            Text("GRID").font(.system(size: 10.5, weight: .bold)).foregroundStyle(palette.textSecondary)
                        }
                        KitFaceKnob("fr.steps", size: 54, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("fr.variation", size: 54, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 330)
                FacePlate("MOVES", titleSize: 15, padding: 8) {
                    HStack(alignment: .top, spacing: 6) {
                        VStack(spacing: 4) {
                            FaceSelector("fr.repeat", width: 96, height: 34, arrows: true, fontSize: 12)
                            Text("REPEAT").font(.system(size: 10.5, weight: .bold)).foregroundStyle(palette.textSecondary)
                        }
                        KitFaceKnob("fr.pitch", size: 50, top: true, format: .units(0, "st"), labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("fr.filter", size: 50, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("fr.res", size: 50, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("fr.scratch", size: 50, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                FacePlate("OUTPUT", titleSize: 15, padding: 8) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("fr.smooth", size: 50, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("fr.mix", size: 60, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("fr.output", size: 50, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 250)
            }
            .frame(height: 140)
        }
    }

    /// PATTERN A · 6 MOVES · STEP 5 REVERSE.
    private func status(_ m: [Float], _ pattern: Int, _ steps: [Fracture.Step]) -> String {
        let count = min(max(face.index("fr.steps"), 1), Fracture.maxSteps)
        let written = steps.prefix(count).filter { $0.move != 0 }.count
        var text = "PATTERN \(Fracture.patternNames[min(max(pattern, 0), 3)])  ·  \(written) MOVE\(written == 1 ? "" : "S") IN \(count) STEPS"
        if m.count > Fracture.Meter.move, m[Fracture.Meter.step] >= 0 {
            let move = min(max(Int(m[Fracture.Meter.move].rounded()), 0), Fracture.moves.count - 1)
            text += "  ·  STEP \(Int(m[Fracture.Meter.step].rounded()) + 1)" + (move == 0 ? "" : " \(Fracture.moves[move])")
        }
        return text
    }

    /// A playable random pattern: about four in ten steps move, the last step of each beat more often.
    static func random() -> [Fracture.Step] {
        (0..<Fracture.maxSteps).map { i in
            let odds = i % 4 == 3 ? 0.65 : 0.3
            guard Double.random(in: 0..<1) < odds else { return Fracture.Step() }
            return Fracture.Step(move: Int.random(in: 1..<Fracture.moves.count),
                                 chance: [100, 100, 80, 60].randomElement()!,
                                 ratchet: [1, 1, 1, 2, 2, 3, 4].randomElement()!)
        }
    }
}

/// Which lane a press began in.
private enum FractureLane { case move, chance, ratchet }

/// The step screen: MOVE, CHANCE and RATCHET lanes.
private struct FractureGrid: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @State private var lane: FractureLane? = nil
    /// What this drag paints in MOVE (the brush, or nothing when it began on the brush's own step).
    @State private var paint = 0
    @State private var lastStep = -1
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let pattern: Int
    let steps: [Fracture.Step]
    let count: Int
    let brush: Int
    let playing: Int

    var body: some View {
        let color = accent
        GeometryReader { g in
            FaceScreen(glow: playing >= 0 ? 0.25 : 0.08) {
                Canvas { ctx, size in
                    let ink = FaceGlass.ink
                    let lanes = FractureGrid.lanes(size)
                    let w = lanes.move.width / CGFloat(Fracture.maxSteps)
                    for (name, r) in [("MOVE", lanes.move), ("CHANCE", lanes.chance), ("RATCHET", lanes.ratchet)] {
                        ctx.draw(Text(name).font(.system(size: 9.5, weight: .heavy)).kerning(1.2).foregroundColor(ink.opacity(0.55)),
                                 at: CGPoint(x: r.minX - 8, y: r.midY), anchor: .trailing)
                    }
                    for i in 0..<Fracture.maxSteps {
                        let s = steps.indices.contains(i) ? steps[i] : Fracture.Step()
                        let inside = i < count
                        let dim: Double = inside ? 1 : 0.3
                        let x = lanes.move.minX + CGFloat(i) * w
                        let lit = i == playing
                        // MOVE.
                        let cell = CGRect(x: x + 2, y: lanes.move.minY, width: w - 4, height: lanes.move.height)
                        let shape = Path(roundedRect: cell, cornerRadius: 6)
                        if s.move != 0 {
                            ctx.fill(shape, with: .color(color.opacity((lit ? 0.95 : 0.6) * dim)))
                            ctx.draw(Text(fractureShort[min(s.move, fractureShort.count - 1)]).font(.system(size: 11, weight: .heavy))
                                        .foregroundColor(.white.opacity(dim)), at: CGPoint(x: cell.midX, y: cell.midY))
                        } else {
                            ctx.fill(shape, with: .color(ink.opacity((lit ? 0.22 : 0.06) * dim)))
                        }
                        ctx.stroke(shape, with: .color(lit ? ink.opacity(0.9) : ink.opacity((i % 4 == 0 ? 0.28 : 0.14) * dim)), lineWidth: lit ? 2 : 1)
                        // CHANCE.
                        let c = lanes.chance
                        let h = c.height * CGFloat(s.chance / 100)
                        ctx.fill(Path(CGRect(x: x + 4, y: c.minY, width: w - 8, height: c.height)), with: .color(ink.opacity(0.05 * dim)))
                        ctx.fill(Path(CGRect(x: x + 4, y: c.maxY - h, width: w - 8, height: h)),
                                 with: .color((s.move != 0 ? color : ink).opacity((s.move != 0 ? 0.75 : 0.25) * dim)))
                        if s.chance < 100 {
                            ctx.draw(Text("\(Int(s.chance))").font(.system(size: 9, weight: .bold).monospacedDigit()).foregroundColor(ink.opacity(0.75 * dim)),
                                     at: CGPoint(x: x + w / 2, y: c.minY + 7))
                        }
                        // RATCHET: one dot a repeat.
                        let rr = lanes.ratchet
                        for k in 0..<s.ratchet {
                            let dx = (CGFloat(k) - CGFloat(s.ratchet - 1) / 2) * 8
                            ctx.fill(Path(ellipseIn: CGRect(x: x + w / 2 + dx - 2.5, y: rr.midY - 2.5, width: 5, height: 5)),
                                     with: .color((s.ratchet > 1 ? color : ink).opacity((s.ratchet > 1 ? 0.95 : 0.35) * dim)))
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { gs in
                    guard pressGate.admit(gs.startLocation) else { return }
                    touch(gs.startLocation, gs.location, g.size)
                }
                .onEnded { gs in
                    guard pressGate.end(gs.startLocation) else { return }
                    if lane == nil { touch(gs.startLocation, gs.location, g.size) }   // a tap seen only as it lifted
                    if lane != nil { face.end() }
                    lane = nil
                    lastStep = -1
                })
            .accessibilityElement()
            .accessibilityLabel("Pattern steps")
            .accessibilityValue(steps.prefix(count).enumerated().map { i, s in
                "step \(i + 1) " + (s.move == 0 ? "empty" : Fracture.moves[s.move].lowercased())
            }.joined(separator: ", "))
        }
    }

    /// One step of a press or drag: the lane it began in decides what it edits.
    private func touch(_ start: CGPoint, _ at: CGPoint, _ size: CGSize) {
        let lanes = FractureGrid.lanes(size)
        let w = lanes.move.width / CGFloat(Fracture.maxSteps)
        let step = min(max(Int((at.x - lanes.move.minX) / max(w, 1)), 0), Fracture.maxSteps - 1)
        if lane == nil {
            if start.y < lanes.move.maxY + 4 { lane = .move }
            else if start.y < lanes.chance.maxY + 4 { lane = .chance }
            else { lane = .ratchet }
            face.begin()
            if lane == .move {
                let first = min(max(Int((start.x - lanes.move.minX) / max(w, 1)), 0), Fracture.maxSteps - 1)
                paint = steps.indices.contains(first) && steps[first].move == brush ? 0 : brush
            }
        }
        switch lane {
        case .move:
            guard step != lastStep else { return }
            lastStep = step
            let move = paint
            fractureEdit(face, pattern, "paint steps") { s in
                s[step].move = move
                if move != 0 && s[step].chance <= 0 { s[step].chance = 100 }
            }
        case .chance:
            let y = (lanes.chance.maxY - at.y) / max(lanes.chance.height, 1)
            let value = (Double(min(max(y, 0), 1)) * 20).rounded() * 5
            fractureEdit(face, pattern, "step chance") { s in s[step].chance = value }
        case .ratchet:
            guard step != lastStep else { return }
            lastStep = step
            fractureEdit(face, pattern, "step ratchet") { s in s[step].ratchet = s[step].ratchet % 4 + 1 }
        case nil:
            break
        }
    }

    /// The three lanes inside the glass (room on the left for their names).
    static func lanes(_ size: CGSize) -> (move: CGRect, chance: CGRect, ratchet: CGRect) {
        let left: CGFloat = 76, top: CGFloat = 12
        let width = max(1, size.width - left - 12)
        let usable = max(60, size.height - top - 12)
        let move = CGRect(x: left, y: top, width: width, height: usable * 0.42)
        let chance = CGRect(x: left, y: move.maxY + 10, width: width, height: usable * 0.38)
        let ratchet = CGRect(x: left, y: chance.maxY + 6, width: width, height: max(14, usable * 0.2 - 16))
        return (move, chance, ratchet)
    }
}
