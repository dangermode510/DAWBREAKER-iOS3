// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - KITROOM and PULSE faces
//
// The two drum instruments, laid out after their approved face designs. A pad plays its piece
// when pressed (and picks it: the SELECTED plate edits the picked piece); a pad also lights
// when its piece is played from MIDI. PULSE's pads each show their own hit, rendered offline
// with the pad's settings (it redraws when a pad's knobs move), and its screen draws the newest
// hit as it plays over the picked pad's own shape.

extension InstrumentFaces {
    @MainActor static func kitRoom(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .kitRoom) { KitRoomFace(instance: i) })
    }
    @MainActor static func pulse(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .pulse) { PulseFace(instance: i) })
    }
}

/// One drum pad: soft key, the piece's name, a small picture or bar, pressed = plays.
private struct KitDrumPad<Picture: View>: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    let prefix: String
    let index: Int
    let name: String
    let note: Int
    let lit: Bool
    let picture: () -> Picture
    @State private var down = false

    init(instance: KitInstance, prefix: String, index: Int, name: String, note: Int, lit: Bool,
         @ViewBuilder picture: @escaping () -> Picture) {
        self.instance = instance
        self.prefix = prefix
        self.index = index
        self.name = name
        self.note = note
        self.lit = lit
        self.picture = picture
    }

    var body: some View {
        let selected = face.index("\(prefix).selected") == index + 1
        VStack(spacing: 6) {
            Text(name)
                .font(.system(size: 14, weight: .heavy))
                .foregroundStyle(palette.textPrimary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            picture()
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DrumPadSurface(on: down || lit, selected: selected, accent: accent))
        // A hit pushes the pad in and springs it back.
        .scaleEffect(down || lit ? 0.95 : 1)
        .animation(.spring(response: 0.18, dampingFraction: 0.55), value: down || lit)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { pressStep in
                guard pressGate.admit(pressStep.startLocation) else { return }
                guard !down else { return }
                down = true
                if !selected { face.tap("\(prefix).selected", Double(index + 1)) }
                instance.noteOn(note, velocity: 110)
            }
            .onEnded { pressStep in
                guard pressGate.end(pressStep.startLocation) else { return }
                instance.noteOff(note)
                down = false
            })
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction {
            face.tap("\(prefix).selected", Double(index + 1))
            instance.noteOn(note, velocity: 110)
            instance.noteOff(note)
        }
    }
}

/// A pad's surface: raised; pressed in while it plays; the picked pad tinted with an accent edge.
private struct DrumPadSurface: View {
    @PaletteWatch() private var palette: ColorPalette
    let on: Bool
    let selected: Bool
    let accent: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        ZStack {
            NeuSurface(style: on ? .inset : .raised, fill: on ? palette.well : palette.control, corner: 12, depth: 2.5)
            if selected || on {
                shape.fill(accent.opacity(on ? 0.3 : 0.14))
            }
            if selected {
                shape.strokeBorder(accent, lineWidth: 2)
            }
        }
    }
}

// MARK: KITROOM

private struct KitRoomFace: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @StateObject private var hits: FaceHits

    init(instance: KitInstance) {
        self.instance = instance
        _hits = StateObject(wrappedValue: FaceHits(instance))
    }

    private var selected: Int { min(max(face.index("kitroom.selected"), 1), KitRoomKit.pieces.count) }

    private var status: String {
        let style = KitRoomKit.styles[min(max(face.index("kitroom.style"), 0), KitRoomKit.styles.count - 1)]
        return "\(hits.sounding ? "PLAYING" : "READY")  ·  KIT: \(style)  ·  PAD: \(KitRoomKit.pieces[selected - 1].name)"
    }

    /// The piece a note plays (any of its notes).
    private func piece(for note: Int) -> Int? { KitRoomKit.pieces.firstIndex { $0.notes.contains(note) } }

    var body: some View {
        let flashing = hits.flash.flatMap(piece(for:))
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("KITROOM", "Acoustic drum kit", status: status, lamp: true)
            FacePlate(padding: 10) {
                HStack(spacing: 14) {
                    FaceTitle("KIT", size: 19).frame(width: 110, alignment: .leading)
                    Rectangle().fill(palette.textPrimary.opacity(0.2)).frame(width: 1, height: 26)
                    FaceLabel("STYLE", size: 12)
                    FaceKeys("kitroom.style", height: 32, fontSize: 13, look: .solid)
                }
            }
            .frame(height: 56)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("PADS", titleSize: 19, padding: 12, fit: false) {
                    VStack(spacing: 10) {
                        ForEach(0..<3, id: \.self) { row in
                            HStack(spacing: 10) {
                                ForEach(0..<5, id: \.self) { col in
                                    let i = row * 5 + col
                                    if i < KitRoomKit.pieces.count {
                                        KitDrumPad(instance: instance, prefix: "kitroom", index: i,
                                                name: KitRoomKit.pieces[i].name.replacingOccurrences(of: " ", with: "\n"),
                                                note: KitRoomKit.pieces[i].notes[0], lit: flashing == i) {
                                            Capsule()
                                                .fill(face.index("kitroom.selected") == i + 1 ? accent : palette.textPrimary.opacity(0.18))
                                                .frame(width: 34, height: 4)
                                        }
                                    } else {
                                        Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(width: 658)
                FacePlate("SELECTED  ·  \(KitRoomKit.pieces[selected - 1].name)", rule: true, titleSize: 17, padding: 12) {
                    VStack(spacing: 12) {
                        HStack(alignment: .top, spacing: 8) {
                            KitFaceKnob("kitroom.tune\(selected)", size: 84, label: "TUNE", top: true, format: .semitones, labelSize: 12)
                                .frame(maxWidth: .infinity)
                            KitFaceKnob("kitroom.decay\(selected)", size: 84, label: "DECAY", top: true, labelSize: 12).frame(maxWidth: .infinity)
                        }
                        HStack(alignment: .top, spacing: 8) {
                            KitFaceKnob("kitroom.level\(selected)", size: 84, label: "LEVEL", top: true, labelSize: 12).frame(maxWidth: .infinity)
                            KitFaceKnob("kitroom.pan\(selected)", size: 84, label: "PAN", top: true, labelSize: 12).frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .frame(height: 360)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("SHELLS", rule: true, titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("kitroom.snares", size: 74, label: "SNARE WIRES", top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("kitroom.beater", size: 74, label: "BEATER", top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("kitroom.drive", size: 74, label: "DRIVE", top: true, labelSize: 11).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 364)
                FacePlate("MICS", rule: true, titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        KitFaceKnob("kitroom.overheads", size: 74, label: "OVERHEADS", top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("kitroom.room", size: 92, label: "ROOM", top: true, labelSize: 11).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 320)
                FacePlate("VOICE", rule: true, titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        KitFaceKnob("kitroom.voices", size: 74, label: "VOICES", top: true, format: .count("voices"), labelSize: 11)
                            .frame(maxWidth: .infinity)
                        KitFaceKnob("kitroom.volume", size: 84, label: "VOLUME", top: true, labelSize: 11).frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

// MARK: PULSE

/// Every PULSE pad's own hit, rendered offline with its settings (min / max columns).
final class FacePadPreviews: ObservableObject {
    @Published private(set) var waves: [[Float]] = []
    private static let queue = DispatchQueue(label: "DAWBREAKER.FacePadPreviews", qos: .utility)
    private var lastKey: [Double] = []
    private var generation = 0
    private var pending: DispatchWorkItem?

    /// `values` without the picked pad (picking a pad changes no sound).
    func request(_ make: @escaping () -> KitSynthDSP, values: [Double], skip: Int, notes: [Int], columns: Int = 56, seconds: Double = 0.4) {
        var key = values
        if key.indices.contains(skip) { key[skip] = 0 }
        guard key != lastKey else { return }
        lastKey = key
        generation += 1
        let generation = self.generation
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            FacePadPreviews.queue.async {
                let waves = notes.map { note -> [Float] in
                    let x = KitPreview.render(make, values: values, note: note, velocity: 110, seconds: seconds, hold: 0.08)
                    return KitPreview.envelope(x, columns: columns)
                }
                DispatchQueue.main.async {
                    guard let self, self.generation == generation else { return }
                    self.waves = waves
                }
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }
}

/// A pad's own hit: min / max bars from the left, faded towards the end.
private struct PadWave: View {
    @Environment(\.faceAccent) private var accent
    let pairs: [Float]
    var lit = false

    var body: some View {
        let color = accent
        let pairs = self.pairs
        let lit = self.lit
        Canvas { ctx, size in
            let n = pairs.count / 2
            guard n > 1 else { return }
            var peak: Float = 0.05
            for v in pairs { peak = max(peak, abs(v)) }
            let dx = size.width / CGFloat(n - 1)
            var p = Path()
            for i in 0..<n {
                let x = CGFloat(i) * dx
                let lo = size.height / 2 - CGFloat(pairs[i * 2] / peak) * size.height / 2
                let hi = size.height / 2 - CGFloat(pairs[i * 2 + 1] / peak) * size.height / 2
                p.move(to: CGPoint(x: x, y: hi)); p.addLine(to: CGPoint(x: x, y: max(lo, hi + 0.8)))
            }
            var mid = Path()
            mid.move(to: CGPoint(x: 0, y: size.height / 2)); mid.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            ctx.stroke(mid, with: .color(color.opacity(0.5)), lineWidth: 1)
            if lit { ctx.stroke(p, with: .color(color.opacity(0.35)), lineWidth: 4) }
            ctx.stroke(p, with: .color(color), lineWidth: lit ? 1.8 : 1.3)
        }
        .frame(height: 34)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct PulseFace: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @StateObject private var hits: FaceHits
    @StateObject private var previews = FacePadPreviews()

    init(instance: KitInstance) {
        self.instance = instance
        _hits = StateObject(wrappedValue: FaceHits(instance))
    }

    private var selected: Int { min(max(face.index("pulse.selected"), 1), Pulse.pads.count) }

    /// The pad a note plays.
    static func pad(for note: Int?) -> Int? {
        guard let note, note >= 0, note < 128 else { return nil }
        let i = Pulse.padForNote[note]
        return i >= 0 ? i : nil
    }

    var body: some View {
        let flashing = PulseFace.pad(for: hits.flash)
        let name = Pulse.pads[selected - 1].name
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("PULSE", "Synthesised drums", status: "\(name)  ·  SYNTH VOICE", rule: false)
            FacePlate("PADS", titleSize: 19, padding: 12, fit: false) {
                VStack(spacing: 10) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 10) {
                            ForEach(0..<6, id: \.self) { col in
                                let i = row * 6 + col
                                if i < Pulse.pads.count {
                                    KitDrumPad(instance: instance, prefix: "pulse", index: i, name: Pulse.pads[i].name,
                                            note: Pulse.pads[i].notes[0], lit: flashing == i) {
                                        PadWave(pairs: previews.waves.indices.contains(i) ? previews.waves[i] : [], lit: flashing == i)
                                    }
                                } else {
                                    Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                                }
                            }
                        }
                    }
                }
            }
            .frame(height: 248)
            FacePlate("SELECTED PAD  ·  \(name)", titleSize: 18, padding: 10) {
                HStack(alignment: .top, spacing: 8) {
                    KitFaceKnob("pulse.tune\(selected)", size: 74, label: "TUNE", top: true, format: .semitones, labelSize: 12).frame(maxWidth: .infinity)
                    KitFaceKnob("pulse.decay\(selected)", size: 74, label: "DECAY", top: true, labelSize: 12).frame(maxWidth: .infinity)
                    KitFaceKnob("pulse.tone\(selected)", size: 74, label: "TONE", top: true, labelSize: 12).frame(maxWidth: .infinity)
                    KitFaceKnob("pulse.snap\(selected)", size: 74, label: "SNAP", top: true, labelSize: 12).frame(maxWidth: .infinity)
                    KitFaceKnob("pulse.level\(selected)", size: 74, label: "LEVEL", top: true, labelSize: 12).frame(maxWidth: .infinity)
                    KitFaceKnob("pulse.pan\(selected)", size: 74, label: "PAN", top: true, labelSize: 12).frame(maxWidth: .infinity)
                }
            }
            .frame(height: 158)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("MASTER", titleSize: 18, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("pulse.drive", size: 72, label: "DRIVE", top: true, labelSize: 12).frame(maxWidth: .infinity)
                        KitFaceKnob("pulse.crush", size: 72, label: "CRUSH", top: true, labelSize: 12).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 270)
                FacePlate(padding: 8, fit: false) {
                    FaceStrikeScreen(instance: instance, note: Pulse.pads[selected - 1].notes[0], seconds: 0.8, hold: 0.08, columns: 360)
                }
                FacePlate("VOICE", titleSize: 18, padding: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        KitFaceKnob("pulse.voices", size: 72, label: "VOICES", top: true, format: .count("voices"), labelSize: 12).frame(maxWidth: .infinity)
                        KitFaceKnob("pulse.volume", size: 72, label: "VOLUME", top: true, labelSize: 12).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 270)
            }
            .frame(maxHeight: .infinity)
        }
        .onReceive(face.model.$values) { values in
            guard let make = face.definition.makeSynth else { return }
            previews.request(make, values: values, skip: Pulse.ix["pulse.selected"], notes: Pulse.pads.map { $0.notes[0] })
        }
    }
}
