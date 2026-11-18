// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Faces: WIRETAP (signal pink), SWINGSHIFT (cyan)
//
// WIRETAP: header (SIDECHAIN menu, lit while a key arrives, dim unless CARRIER is SIDECHAIN;
// CARRIER keys) · the screen: one bar per band, as loud as the voice is in it, with the band's
// centre under it; the pitch heard (SYNTH), the key's state (SIDECHAIN) or NOISE written at the top
// right · CARRIER (WAVE, TRANSPOSE, dim unless SYNTH), BANDS (BANDS, LOW, HIGH, Q), VOICE
// (FORMANT, ATTACK, RELEASE, UNVOICED), OUTPUT (SPREAD, MIX, OUTPUT).
// SWINGSHIFT: header (GRID keys) · the screen: one pair of steps, IN straight on top and OUT
// swung under it, lines joining where each step starts; the place in the pair lit as it plays,
// the delay now and the SWING written large. Drag sideways on the screen to set SWING (one undo)
// · SWING, MODE + GRAIN (GRAIN dim on TAPE), MIX.
// Each follows the shell's palette and theme like every stock face; screens stay dark glass.

extension FaceAccent {
    static let wiretap = FaceAccent(light: Color(red: 0.74, green: 0.10, blue: 0.38), dark: Color(red: 1.0, green: 0.32, blue: 0.62))
    static let swingShift = FaceAccent(light: Color(red: 0.0, green: 0.48, blue: 0.62), dark: Color(red: 0.30, green: 0.86, blue: 1.0))
}

extension InstrumentFaces {
    @MainActor static func wiretap(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .wiretap) { WiretapFace(instance: i) })
    }
    @MainActor static func swingShift(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .swingShift) { SwingShiftFace(instance: i) })
    }
}

/// "A3" for a pitch in Hz, "–" for none.
private func noteText(_ hz: Double) -> String {
    hz > 0 ? NoteName.of(Int((69 + 12 * log2(hz / 440)).rounded())) : "–"
}

/// "120", "1.2k": a band centre short enough to sit under its bar.
private func shortHz(_ hz: Double) -> String {
    hz >= 1000 ? String(format: hz >= 9950 ? "%.0fk" : "%.1fk", hz / 1000) : String(format: "%.0f", hz)
}

// MARK: WIRETAP

private struct WiretapFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<(Wiretap.maxBands + 2), step: 0.02))
    }

    var body: some View {
        let carrier = face.index("wiretap.carrier")
        let m = meters.values
        let keyLive = m.count > Wiretap.Meter.keyLive && m[Wiretap.Meter.keyLive] > 0.5
        let speaking = m.prefix(Wiretap.maxBands).contains { $0 > 0.04 }
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("WIRETAP", "Vocoder", status: status(carrier, keyLive: keyLive), lamp: speaking) {
                HStack(spacing: 10) {
                    if let slot = instance.slotInstanceID {
                        WiretapSidechainMenu(instanceID: slot, keyLive: keyLive)
                            .opacity(carrier == 1 ? 1 : 0.45)
                    }
                    FaceKeys("wiretap.carrier", height: 32, fontSize: 12, look: .solid).frame(width: 330)
                }
            }
            WiretapScreen(meters: m, carrier: carrier, keyLive: keyLive,
                          count: face.index("wiretap.bands"), low: face.value("wiretap.low"), high: face.value("wiretap.high"),
                          formant: face.value("wiretap.formant"))
                .frame(maxHeight: .infinity)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("CARRIER", titleSize: 17, padding: 10) {
                    VStack(spacing: 8) {
                        FaceKeys("wiretap.wave", height: 30, fontSize: 11, look: .solid)
                        KitFaceKnob("wiretap.transpose", size: 58, top: true, format: .semitones, labelSize: 10)
                    }
                    .opacity(carrier == 0 ? 1 : 0.4)
                }
                .frame(width: 170)
                FacePlate("BANDS", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("wiretap.bands", size: 70, top: true, format: .count(""), labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("wiretap.low", size: 58, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("wiretap.high", size: 58, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("wiretap.q", size: 58, top: true, format: .plain(1), labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
                FacePlate("VOICE", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("wiretap.formant", size: 70, top: true, format: .semitones, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("wiretap.attack", size: 58, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("wiretap.release", size: 58, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("wiretap.unvoiced", size: 58, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
                FacePlate("OUTPUT", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("wiretap.spread", size: 58, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("wiretap.mix", size: 58, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("wiretap.output", size: 58, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 230)
            }
            .frame(height: 176)
        }
    }

    private func status(_ carrier: Int, keyLive: Bool) -> String {
        switch carrier {
        case 0: return "SYNTH CARRIER FOLLOWS THE VOICE"
        case 1: return keyLive ? "SIDECHAIN CARRIER PLAYING" : "PICK A SIDECHAIN TO SPEAK THROUGH"
        default: return "NOISE CARRIER: A WHISPER"
        }
    }
}

/// The SIDECHAIN menu: None, the device inputs, then every other track and aux (one undo).
private struct WiretapSidechainMenu: View {
    @EnvironmentObject private var session: Session
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instanceID: UUID
    let keyLive: Bool

    var body: some View {
        let source = session.sidechainSource(instance: instanceID)
        let input = session.sidechainInput(instance: instanceID)
        let name = input?.title ?? source.flatMap { id in session.project.allChannels.first { $0.id == id }?.name }
        Menu {
            Button("None") { session.setSidechainSource(instance: instanceID, nil) }
            Divider()
            ForEach(InputChannels.allCases, id: \.self) { i in
                Button(i.title) { session.setSidechainInput(instance: instanceID, i) }
            }
            let choices = session.sidechainChoices(instance: instanceID)
            if !choices.isEmpty { Divider() }
            ForEach(choices, id: \.id) { c in
                Button(c.name) { session.setSidechainSource(instance: instanceID, c.id) }
            }
        } label: {
            HStack(spacing: 8) {
                Circle().fill(keyLive ? accent : palette.textPrimary.opacity(0.2)).frame(width: 8, height: 8)
                Text(name.map { "KEY: \($0.uppercased())" } ?? "SIDECHAIN: NONE")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .heavy)).foregroundStyle(palette.textPrimary)
            }
            .padding(.horizontal, 10)
            .frame(width: 210, height: 32)
            .neuRaised(palette.control, corner: 7, depth: 2)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Sidechain")
        .accessibilityValue(name ?? "None")
    }
}

/// One bar per band, as loud as the voice is in it; the band centres under them.
private struct WiretapScreen: View {
    @Environment(\.faceAccent) private var accent
    let meters: [Float]
    let carrier: Int
    let keyLive: Bool
    let count: Int
    let low: Double
    let high: Double
    let formant: Double

    var body: some View {
        let bands = min(max(count, 5), Wiretap.maxBands)
        let pitch = meters.count > Wiretap.Meter.pitch ? Double(meters[Wiretap.Meter.pitch]) : 0
        let loudest = meters.prefix(bands).max() ?? 0
        FaceScreen(glow: min(loudest, 1) * 0.6) {
            Canvas { ctx, size in
                let ink = FaceGlass.ink
                let r = CGRect(x: 18, y: 40, width: size.width - 36, height: size.height - 72)
                let slot = r.width / CGFloat(bands)
                let barW = max(slot - 6, 3)
                for b in 0..<bands {
                    let level = CGFloat(b < meters.count ? min(max(meters[b], 0), 1) : 0)
                    let x = r.minX + CGFloat(b) * slot + (slot - barW) / 2
                    ctx.fill(Path(roundedRect: CGRect(x: x, y: r.minY, width: barW, height: r.height), cornerRadius: 3),
                             with: .color(ink.opacity(0.07)))
                    let h = max(level * r.height, 2)
                    ctx.fill(Path(roundedRect: CGRect(x: x, y: r.maxY - h, width: barW, height: h), cornerRadius: 3),
                             with: .color(accent.opacity(0.35 + 0.65 * Double(level))))
                    // Every band's centre on short screens would crowd: label every other one past 12.
                    if bands <= 12 || b % 2 == 0 || b == bands - 1 {
                        let hz = Wiretap.centre(b, count: bands, low: low, high: high)
                        ctx.draw(Text(shortHz(hz)).font(.system(size: 10, weight: .bold)).monospacedDigit().foregroundColor(ink.opacity(0.6)),
                                 at: CGPoint(x: x + barW / 2, y: r.maxY + 14))
                    }
                }
                let formantText = abs(formant) < 0.05 ? "" : String(format: "  ·  FORMANT %+.0f st", formant)
                ctx.draw(Text("VOICE IN \(bands) BANDS\(formantText)").font(.system(size: 11, weight: .heavy)).foregroundColor(accent),
                         at: CGPoint(x: 18, y: 18), anchor: .leading)
                let right: Text
                switch carrier {
                case 0:
                    right = pitch > 0
                        ? Text("HEARD \(noteText(pitch))  ·  \(Int(pitch.rounded())) Hz").foregroundColor(accent)
                        : Text("NO PITCH: NOISE").foregroundColor(ink.opacity(0.6))
                case 1:
                    right = keyLive ? Text("KEY ARRIVING").foregroundColor(accent) : Text("NO KEY: SILENT").foregroundColor(Hardware.ledRed)
                default:
                    right = Text("NOISE CARRIER").foregroundColor(ink.opacity(0.6))
                }
                ctx.draw(right.font(.system(size: 12, weight: .heavy)).monospacedDigit(), at: CGPoint(x: size.width - 18, y: 18), anchor: .trailing)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Vocoder bands")
        .accessibilityValue(pitch > 0 ? "Voice heard at \(noteText(pitch))" : "No pitch")
    }
}

// MARK: SWINGSHIFT

private struct SwingShiftFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @StateObject private var meters: FaceMeterRow

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<2, step: 0.01))
    }

    var body: some View {
        let swing = face.value("swing.amount")
        let tape = face.index("swing.mode") == 1
        let grid = SwingShift.grids[min(max(face.index("swing.grid"), 0), SwingShift.grids.count - 1)]
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("SWINGSHIFT", "Swing for audio", status: status(swing, grid: grid, tape: tape), lamp: swing > 50.5) {
                FaceKeys("swing.grid", height: 32, fontSize: 12, look: .solid).frame(width: 200)
            }
            SwingShiftScreen(meters: meters.values, swing: swing, grid: grid)
                .frame(maxHeight: .infinity)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("SWING", titleSize: 17, padding: 10) {
                    KitFaceKnob("swing.amount", size: 96, top: true, format: .units(1, "%"), labelSize: 11).frame(maxWidth: .infinity)
                }
                FacePlate("MODE", titleSize: 17, padding: 10) {
                    HStack(alignment: .center, spacing: 14) {
                        FaceKeys("swing.mode", height: 34, fontSize: 12, look: .solid).frame(maxWidth: .infinity)
                        KitFaceKnob("swing.grain", size: 70, top: true, labelSize: 10.5)
                            .frame(width: 110)
                            .opacity(tape ? 0.4 : 1)
                    }
                }
                .frame(width: 430)
                FacePlate("OUTPUT", titleSize: 17, padding: 10) {
                    KitFaceKnob("swing.mix", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                }
                .frame(width: 170)
            }
            .frame(height: 176)
        }
    }

    private func status(_ swing: Double, grid: String, tape: Bool) -> String {
        if swing < 50.5 { return "STRAIGHT: THE SOUND PASSES ON TIME" }
        return "\(grid) PAIRS LONG-SHORT  ·  " + (tape ? "TAPE: PITCH BENDS WITH THE TIMING" : "STRETCH: PITCH KEPT")
    }
}

/// One pair of steps: IN straight, OUT swung, joined where each step starts. Drag sideways to set SWING.
private struct SwingShiftScreen: View {
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let meters: [Float]
    let swing: Double
    let grid: String
    @State private var startSwing: Double?

    var body: some View {
        let place = Double(meters.count > SwingShift.Meter.place ? meters[SwingShift.Meter.place] : 0)
        let delay = Double(meters.first ?? 0)
        FaceScreen(glow: swing > 50.5 ? 0.4 : 0) {
            GeometryReader { g in
                Canvas { ctx, size in
                    let ink = FaceGlass.ink
                    let r = lanes(size)
                    let s = min(max(swing / 100, 0.5), 0.8)
                    func lane(_ y: CGFloat, _ split: CGFloat, _ label: String) {
                        let h: CGFloat = 46
                        let first = CGRect(x: r.minX, y: y, width: (split - r.minX) - 4, height: h)
                        let second = CGRect(x: split + 4, y: y, width: r.maxX - split - 4, height: h)
                        ctx.fill(Path(roundedRect: first, cornerRadius: 6), with: .color(accent.opacity(0.28)))
                        ctx.fill(Path(roundedRect: second, cornerRadius: 6), with: .color(accent.opacity(0.16)))
                        ctx.draw(Text("1").font(.system(size: 13, weight: .heavy)).foregroundColor(ink), at: CGPoint(x: first.minX + 14, y: y + h / 2))
                        ctx.draw(Text("2").font(.system(size: 13, weight: .heavy)).foregroundColor(ink), at: CGPoint(x: second.minX + 14, y: y + h / 2))
                        ctx.draw(Text(label).font(.system(size: 11, weight: .heavy)).foregroundColor(ink.opacity(0.65)),
                                 at: CGPoint(x: r.minX - 12, y: y + h / 2), anchor: .trailing)
                    }
                    let mid = r.minX + r.width / 2
                    let swung = r.minX + r.width * CGFloat(s)
                    lane(r.minY, mid, "IN")
                    lane(r.maxY - 46, swung, "OUT")
                    // Where each step starts: straight above, swung below.
                    for (a, b) in [(r.minX, r.minX), (mid, swung), (r.maxX, r.maxX)] {
                        var p = Path(); p.move(to: CGPoint(x: a, y: r.minY + 46)); p.addLine(to: CGPoint(x: b, y: r.maxY - 46))
                        ctx.stroke(p, with: .color(accent.opacity(0.8)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: a == b ? [4, 5] : []))
                    }
                    // The place in the pair now, on the OUT lane.
                    let x = r.minX + r.width * CGFloat(min(max(place, 0), 1))
                    var head = Path(); head.move(to: CGPoint(x: x, y: r.maxY - 52)); head.addLine(to: CGPoint(x: x, y: r.maxY + 6))
                    ctx.stroke(head, with: .color(ink.opacity(0.9)), lineWidth: 2)
                    ctx.draw(Text("SWING \(String(format: "%.1f", swing)) %").font(.system(size: 24, weight: .bold)).monospacedDigit().foregroundColor(accent),
                             at: CGPoint(x: 18, y: 22), anchor: .leading)
                    ctx.draw(Text("ONE PAIR OF \(grid) STEPS  ·  DELAY \(String(format: "%.1f", delay)) ms").font(.system(size: 11, weight: .heavy))
                                .monospacedDigit().foregroundColor(ink.opacity(0.7)),
                             at: CGPoint(x: size.width - 18, y: 22), anchor: .trailing)
                    ctx.draw(Text("DRAG SIDEWAYS TO SET SWING").font(.system(size: 10, weight: .bold)).foregroundColor(ink.opacity(0.45)),
                             at: CGPoint(x: size.width / 2, y: size.height - 12))
                }
                .contentShape(Rectangle())
                .gesture(drag(g.size))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Swing")
        .accessibilityValue(String(format: "%.1f percent", swing))
        .accessibilityAdjustableAction { direction in
            face.begin()
            face.set("swing.amount", swing + (direction == .increment ? 1 : -1))
            face.end()
        }
    }

    /// The two lanes' area: room on the left for IN / OUT, the header text above and the hint below.
    private func lanes(_ size: CGSize) -> CGRect {
        CGRect(x: 64, y: 50, width: max(size.width - 92, 40), height: max(size.height - 82, 100))
    }

    /// Sideways moves SWING across the lanes' width (straight at the middle, 80 % at 0.8); one undo.
    private func drag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { g in
                guard pressGate.admit(g.startLocation) else { return }
                if startSwing == nil { startSwing = swing; face.begin() }
                guard let start = startSwing else { return }
                let r = lanes(size)
                face.set("swing.amount", start + Double(g.translation.width / r.width) * 100)
            }
            .onEnded { g in
                guard pressGate.end(g.startLocation) else { return }
                if startSwing != nil { face.end() }
                startSwing = nil
            }
    }
}
