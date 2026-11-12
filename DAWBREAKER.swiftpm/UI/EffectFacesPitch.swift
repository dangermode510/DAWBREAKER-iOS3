// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - PITCHLINE's face (crimson)
//
// Header (STYLE keys: MODERN, CLASSIC; MODE keys: LIVE, LOW LATENCY, HIGH QUALITY, dimmed in
// CLASSIC, which always runs LIVE; the status line starts with the delay at the session's sample rate) · the PITCH screen (the last four seconds: the waveform, the notes of the key as rows,
// the pitch that was sung and the pitch that comes out, the note it is pulled to; redrawn 60
// times a second from the DSP's decision history, about 190 points a second) · KEY (key, scale,
// SONG KEY, and an octave of piano keys: lit = in the key, tap = leave that note alone, the
// note being sung glows) and VOICE · the correction knobs and FORMANT (keep the timbre, shift
// it; FLEX TUNE and FORMANT are MODERN only and dim in CLASSIC). Neumorphic like every stock face,
// following the shell's palette; the screen is dark glass in every theme.

extension FaceAccent {
    /// Crimson: no other stock plug-in uses it.
    static let pitchLine = FaceAccent(light: Color(red: 0.78, green: 0.07, blue: 0.16), dark: Color(red: 1.0, green: 0.28, blue: 0.34))
}

extension InstrumentFaces {
    @MainActor static func pitchLine(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .pitchLine) { PitchLineFace(instance: i) })
    }
}

private struct PitchLineFace: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @StateObject private var feed: PitchLineFeed

    init(instance: KitInstance) {
        self.instance = instance
        _feed = StateObject(wrappedValue: PitchLineFeed(instance))
    }

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("PITCHLINE", "Pitch correction", status: status, lamp: feed.picture.targetNow >= 0) {
                HStack(spacing: 10) {
                    // STYLE: MODERN (clean, every mode) · CLASSIC (hard tune, always LIVE).
                    FaceKeys("pitchline.style", height: 30, fontSize: 10.5, look: .solid).frame(width: 190)
                    // MODE: LIVE (under 1 ms) · LOW LATENCY · HIGH QUALITY.
                    FaceKeys("pitchline.mode", height: 30, fontSize: 10.5, look: .solid).frame(width: 340)
                        .modernOnly(classic)
                    if let open = instance.openNotes { notesKey(open) }
                }
            }
            PitchLineScreen(picture: feed.picture)
                .frame(height: 240)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("KEY", line: true, titleSize: 17, padding: 10) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 7) {
                                FaceMenu("pitchline.root", width: 64) { NoteName.letters[min(max($0, 0), 11)] }
                                FaceMenu("pitchline.scale", width: 150) { MusicScale.all[min(max($0, 0), MusicScale.all.count - 1)].name }
                            }
                            FaceLatch("pitchline.songkey", title: "SONG KEY", width: 221)
                        }
                        .fixedSize()
                        FaceDivider()
                        PitchLineKeys(mask: feed.picture.mask, singing: feed.picture.targetNow)
                    }
                }
                .frame(width: 600)
                FacePlate("VOICE", line: true, titleSize: 17, padding: 10) {
                    VStack(spacing: 6) {
                        HStack(spacing: 6) {
                            voiceKey(0)
                            voiceKey(1)
                        }
                        HStack(spacing: 6) {
                            voiceKey(2)
                            voiceKey(3)
                        }
                        learnKey
                    }
                }
            }
            .frame(height: 150)
            FacePlate(padding: 10) {
                HStack(alignment: .top, spacing: 6) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("pitchline.speed", size: 84, top: true, labelSize: 11).frame(maxWidth: .infinity)
                        KitFaceKnob("pitchline.amount", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                    FaceDivider()
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("pitchline.humanize", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("pitchline.flex", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                            .modernOnly(classic)
                        KitFaceKnob("pitchline.vibrato", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                    FaceDivider()
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("pitchline.detune", size: 70, top: true, format: .cents, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("pitchline.transpose", size: 70, top: true, format: .semitones, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("pitchline.mix", size: 70, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                    }
                    FaceDivider()
                    formant
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var classic: Bool { face.index("pitchline.style") == 1 }

    /// FORMANT: on = the singer's formants stay put while the pitch moves (keeps the timbre);
    /// SHIFT moves them on their own, down for a bigger voice, up for a smaller one.
    private var formant: some View {
        VStack(spacing: 8) {
            FaceLatch("pitchline.formanton", title: "FORMANT", width: 104)
            KitFaceKnob("pitchline.formant", size: 58, label: "SHIFT", top: true, format: .semitones, labelSize: 10.5)
                .opacity(face.on("pitchline.formanton") ? 1 : 0.45)
        }
        .frame(width: 112)
        .modernOnly(classic)
    }

    private var status: String {
        let p = feed.picture
        let key: String
        if face.on("pitchline.songkey") && p.songKey {
            key = "SONG KEY"
        } else {
            let scale = MusicScale.all[min(max(face.index("pitchline.scale"), 0), MusicScale.all.count - 1)]
            key = "\(NoteName.letters[min(max(face.index("pitchline.root"), 0), 11)]) \(scale.name.uppercased())"
        }
        let mode = PitchLine.path(mode: face.index("pitchline.mode"), classic: classic)
        let rate = instance.sampleRate
        let ms = Double(PitchLine.latency(mode: mode, sampleRate: rate)) / rate * 1000
        let delay = (ms < 10 ? String(format: "%.2f ms", ms) : String(format: "%.0f ms", ms)) + (classic ? " CLASSIC" : "")
        guard p.sungNow > 0 else { return "\(delay)  ·  \(key)  ·  LISTENING" }
        let nearest = Int(p.sungNow.rounded())
        let off = Int(((p.sungNow - Float(nearest)) * 100).rounded())
        return "\(delay)  ·  \(key)  ·  \(NoteName.of(nearest)) \(off >= 0 ? "+" : "")\(off) ct"
    }

    /// NOTES: the track's recordings as notes on PITCHLINE's own piano roll (FACE on the window
    /// bar comes back here).
    private func notesKey(_ open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 5) {
                Image(systemName: "pianokeys").font(.system(size: 11, weight: .bold))
                Text("NOTES").font(.system(size: 10.5, weight: .bold))
            }
            .foregroundStyle(Color.white)
            .frame(width: 96, height: 30)
            .faceKey(on: true, accent: accent, look: .solid)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Notes")
        .accessibilityHint("Opens the note editor for this track's recordings")
    }

    /// LEARN: listens to about three seconds of singing (play the vocal), then picks the range
    /// itself and turns off. Tap again to stop listening.
    private var learnKey: some View {
        let on = face.on("pitchline.learn")
        let heard = feed.picture.learnHeard
        let title = on ? "LISTENING \(Int((heard * 100).rounded())) %" : "LEARN VOICE"
        return Button { face.tap("pitchline.learn", on ? 0 : 1) } label: {
            HStack(spacing: 5) {
                Image(systemName: on ? "ear.fill" : "ear").font(.system(size: 10.5, weight: .bold))
                Text(title).font(.system(size: 10.5, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(on ? Color.white : palette.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 30)
            .faceKey(on: on, accent: accent, look: .solid)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "Learning the voice range" : "Learn the voice range")
        .accessibilityHint("Play the vocal: it listens for a few seconds and picks the range")
        .onChange(of: feed.picture.learned) { picked in
            // The DSP has heard enough: take its pick and stop listening (one undo step each).
            guard picked >= 0, face.on("pitchline.learn") else { return }
            face.tap("pitchline.range", Double(picked))
            face.tap("pitchline.learn", 0)
        }
    }

    private func voiceKey(_ i: Int) -> some View {
        let on = face.index("pitchline.range") == i
        return Button { face.tap("pitchline.range", Double(i)) } label: {
            Text(PitchLine.voices[i])
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(on ? Color.white : palette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, minHeight: 30)
                .faceKey(on: on, accent: accent, look: .solid)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Voice \(PitchLine.voices[i].lowercased())")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private extension View {
    /// FLEX TUNE, FORMANT and the slower MODEs belong to MODERN: dimmed and out of reach in CLASSIC.
    func modernOnly(_ classic: Bool) -> some View {
        opacity(classic ? 0.35 : 1).disabled(classic)
    }
}

// MARK: Piano keys

/// One octave: lit keys are the notes voices are pulled to; a key tapped off is left alone
/// (per-note bypass); the note being sung right now glows.
private struct PitchLineKeys: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let mask: UInt16
    let singing: Int
    private static let whites = [0, 2, 4, 5, 7, 9, 11]
    private static let blacks: [(Int, CGFloat)] = [(1, 1), (3, 2), (6, 4), (8, 5), (10, 6)]

    var body: some View {
        GeometryReader { g in
            let w = g.size.width / 7, h = g.size.height
            ZStack(alignment: .topLeading) {
                ForEach(Array(PitchLineKeys.whites.enumerated()), id: \.offset) { i, pc in
                    key(pc, black: false).frame(width: w - 4, height: h).offset(x: CGFloat(i) * w + 2)
                }
                ForEach(0..<PitchLineKeys.blacks.count, id: \.self) { k in
                    let (pc, slot) = PitchLineKeys.blacks[k]
                    key(pc, black: true).frame(width: w * 0.62, height: h * 0.58).offset(x: slot * w - w * 0.31)
                }
            }
        }
        .frame(minWidth: 280, maxWidth: .infinity, minHeight: 96)
    }

    private func key(_ pc: Int, black: Bool) -> some View {
        let id = "pitchline.bypass\(pc)"
        let bypassed = face.on(id)
        let inKey = mask & (1 << UInt16(pc)) != 0
        let sung = singing >= 0 && singing % 12 == pc
        let blackFill = Color(white: palette.isLight ? 0.22 : 0.10)
        let ink: Color = black ? Color(white: 0.9) : palette.textPrimary
        return Button { face.tap(id, bypassed ? 0 : 1) } label: {
            ZStack(alignment: .bottom) {
                if black {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(blackFill)
                } else {
                    // Soft white keys: raised, pressed in while left alone.
                    NeuSurface(style: bypassed ? .inset : .raised, fill: bypassed ? palette.well : palette.control, corner: 6, depth: 2)
                }
                if inKey && !bypassed {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(accent.opacity(sung ? 0.85 : 0.28))
                        .animation(.easeOut(duration: 0.12), value: sung)
                }
                if sung {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(accent, lineWidth: 2)
                        .shadow(color: accent.opacity(0.8), radius: 6)
                }
                VStack(spacing: 1) {
                    if bypassed {
                        Text("OFF").font(.system(size: 8.5, weight: .heavy)).foregroundStyle(ink.opacity(0.7))
                    }
                    Text(NoteName.letters[pc])
                        .font(.system(size: black ? 9 : 11, weight: .bold))
                        .foregroundStyle(sung ? Color.white : ink.opacity(bypassed ? 0.45 : 1))
                }
                .padding(.bottom, 6)
            }
            .shadow(color: Color.black.opacity(black ? (palette.isLight ? 0.25 : 0.5) : 0), radius: 2, x: 1, y: 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(NoteName.letters[pc]): \(bypassed ? "left alone" : (inKey ? "corrected to" : "not in the key"))")
        .accessibilityHint("Double-tap to \(bypassed ? "correct" : "leave alone") this note")
    }
}

// MARK: The PITCH screen

/// The newest four seconds as the screen draws them.
struct PitchLinePicture: Equatable {
    /// Per decision, oldest first: sung pitch, pitch out (MIDI numbers with cents, 0 = none),
    /// the note it is pulled to (−1 = none).
    var sung: [Float] = []
    var out: [Float] = []
    var targets: [Float] = []
    /// Min / max pairs of the sound out, oldest first, one per half decision.
    var wave: [Float] = []
    /// The pitch at the middle of the screen (eased toward the singing).
    var centre: Float = 64
    var sungNow: Float = 0
    /// The note being pulled to now (−1 = none).
    var targetNow: Int = -1
    var mask: UInt16 = 0
    var songKey = false
    /// 0…1: the level now (the glass glows with it).
    var energy: Float = 0
    /// LEARN: how much singing it has heard (0…1) and the range it picked (−1 = not yet).
    var learnHeard: Float = 0
    var learned: Int = -1
}

/// Polls PITCHLINE's decision history and its sound 60 times a second.
final class PitchLineFeed: ObservableObject {
    @Published private(set) var picture = PitchLinePicture()
    private weak var instance: KitInstance?
    private var timer: Timer?
    private var lastWritten = -1
    private var scopeMark = -1
    /// Min / max pairs in a ring (`column` is the next to write).
    private var columns: [Float] = []
    private var column = 0
    private var lo: Float = 0, hi: Float = 0, inColumn = 0
    private var centre: Float = 64
    /// Decisions shown: four seconds (one decision every 5.3 ms at every rate).
    static let records = 750
    /// Waveform columns across the screen: two per decision.
    static let columnCount = records * 2
    /// Samples per waveform column (128 at 48 kHz: the screen spans four seconds at every rate).
    private let columnSamples: Int

    init(_ instance: KitInstance) {
        self.instance = instance
        columnSamples = max(1, Int((instance.sampleRate * 128 / 48_000).rounded()))
        columns = [Float](repeating: 0, count: PitchLineFeed.columnCount * 2)
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    deinit { timer?.invalidate() }

    private func tick() {
        guard let instance, let dsp = instance.processor?.dsp as? PitchLineDSP else { return }
        let ring = dsp.history
        let m = instance.mailbox.meters
        // The waveform: new samples into min / max columns.
        let fresh = instance.mailbox.scope.readNew(since: &scopeMark)
        for x in fresh {
            if inColumn == 0 { lo = x; hi = x } else { lo = min(lo, x); hi = max(hi, x) }
            inColumn += 1
            if inColumn == columnSamples {
                columns[2 * column] = lo; columns[2 * column + 1] = hi
                column = (column + 1) % PitchLineFeed.columnCount
                inColumn = 0
            }
        }
        guard ring.written != lastWritten || !fresh.isEmpty else { return }
        lastWritten = ring.written
        let records = ring.read(PitchLineFeed.records)
        var p = PitchLinePicture()
        p.sung = records.map(\.sung)
        p.out = records.map(\.out)
        p.targets = records.map(\.target)
        p.wave = Array(columns[(2 * column)...] + columns[..<(2 * column)])
        // The view follows the voice: the middle eases toward the last half second's singing.
        let recent = records.suffix(95).map(\.sung).filter { $0 > 0 }
        if !recent.isEmpty {
            let mean = recent.reduce(0, +) / Float(recent.count)
            centre += (mean - centre) * 0.08
        }
        p.centre = centre
        p.sungNow = m[PitchLine.Meter.sung]
        p.targetNow = Int(m[PitchLine.Meter.target])
        p.mask = UInt16(max(0, min(4095, Int(m[PitchLine.Meter.mask]))))
        p.songKey = dsp.songMask != 0
        p.energy = min(1, m[PitchLine.Meter.level] * 2)
        p.learnHeard = m[PitchLine.Meter.learnHeard]
        p.learned = Int(m[PitchLine.Meter.learned])
        if p != picture { picture = p }
    }
}

private struct PitchLineScreen: View {
    @Environment(\.faceAccent) private var accent
    let picture: PitchLinePicture
    /// Semitones shown top to bottom.
    private static let span: Float = 15
    private static let gutter: CGFloat = 46

    var body: some View {
        let p = picture
        let color = accent
        FaceScreen(glow: p.energy) {
            ZStack {
                Canvas { ctx, size in draw(ctx, size, p, color) }
                readout(p, color)
            }
        }
    }

    private func readout(_ p: PitchLinePicture, _ color: Color) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            if p.sungNow > 0 {
                let nearest = Int(p.sungNow.rounded())
                Text(NoteName.of(p.targetNow >= 0 ? p.targetNow : nearest))
                    .font(.system(size: 34, weight: .black, design: .rounded))
                    .foregroundStyle(FaceGlass.ink)
                Text(p.targetNow >= 0 ? String(format: "%+.0f ct  →  0", Double(p.sungNow - Float(p.targetNow)) * 100) : "LEFT AS SUNG")
                    .font(.system(size: 12, weight: .bold)).monospacedDigit()
                    .foregroundStyle(color)
            } else {
                Text("—").font(.system(size: 34, weight: .black, design: .rounded)).foregroundStyle(FaceGlass.ink.opacity(0.5))
                Text("SING OR PLAY").font(.system(size: 11, weight: .bold)).kerning(1.4).foregroundStyle(FaceGlass.ink.opacity(0.6))
            }
        }
        .padding(.trailing, 18).padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ p: PitchLinePicture, _ color: Color) {
        let ink = FaceGlass.ink
        let r = CGRect(x: PitchLineScreen.gutter, y: 10, width: size.width - PitchLineScreen.gutter - 10, height: size.height - 20)
        let span = PitchLineScreen.span
        let low = p.centre - span / 2
        func y(_ midi: Float) -> CGFloat { r.maxY - CGFloat((midi - low) / span) * r.height }
        let rowH = r.height / CGFloat(span)
        // Note rows: notes of the key lighter, C named with its octave, the rest by letter.
        var first = Int(low.rounded(.down))
        while Float(first) < low + span + 1 {
            let yy = y(Float(first))
            let inKey = p.mask & (1 << UInt16(((first % 12) + 12) % 12)) != 0
            if inKey {
                ctx.fill(Path(CGRect(x: r.minX, y: yy - rowH / 2, width: r.width, height: rowH)), with: .color(ink.opacity(0.045)))
            }
            var line = Path()
            line.move(to: CGPoint(x: r.minX, y: yy)); line.addLine(to: CGPoint(x: r.maxX, y: yy))
            ctx.stroke(line, with: .color(ink.opacity(first % 12 == 0 ? 0.16 : 0.06)), lineWidth: 1)
            if yy > r.minY - 2 && yy < r.maxY + 2 {
                let name = first % 12 == 0 ? NoteName.of(first) : NoteName.letters[((first % 12) + 12) % 12]
                ctx.draw(Text(name).font(.system(size: 9.5, weight: first % 12 == 0 ? .heavy : .semibold))
                            .foregroundColor(ink.opacity(inKey ? 0.85 : 0.4)),
                         at: CGPoint(x: r.minX - 8, y: yy), anchor: .trailing)
            }
            first += 1
        }
        var clipped = ctx
        clipped.clip(to: Path(r))
        // The waveform: the sound out, mirrored around the middle, faint under the pitch lines.
        let columns = p.wave.count / 2
        if columns > 1 {
            let dx = r.width / CGFloat(columns - 1)
            var wave = Path()
            let mid = r.midY, amp = r.height * 0.42
            for c in 0..<columns {
                let x = r.minX + CGFloat(c) * dx
                wave.move(to: CGPoint(x: x, y: mid - CGFloat(p.wave[2 * c + 1]) * amp))
                wave.addLine(to: CGPoint(x: x, y: mid - CGFloat(p.wave[2 * c]) * amp + 0.5))
            }
            clipped.stroke(wave, with: .color(color.opacity(0.22)), lineWidth: max(1, dx))
        }
        let n = p.sung.count
        guard n > 1 else { return }
        let dx = r.width / CGFloat(PitchLineFeed.records - 1)
        let x0 = r.maxX - CGFloat(n - 1) * dx
        // The notes it pulls to: soft bars.
        var bars = Path()
        var start = 0
        for i in 1...n {
            if i == n || p.targets[i] != p.targets[start] {
                if p.targets[start] >= 0 {
                    let yy = y(p.targets[start])
                    bars.addRoundedRect(in: CGRect(x: x0 + CGFloat(start) * dx, y: yy - rowH * 0.32, width: CGFloat(i - start) * dx, height: rowH * 0.64),
                                        cornerSize: CGSize(width: 4, height: 4))
                }
                start = i
            }
        }
        clipped.fill(bars, with: .color(color.opacity(0.2)))
        // Sung (thin, white) and out (the accent, glowing).
        func line(_ v: [Float]) -> Path {
            var path = Path()
            var down = false
            for i in 0..<n {
                guard v[i] > 0 else { down = false; continue }
                let pt = CGPoint(x: x0 + CGFloat(i) * dx, y: y(v[i]))
                if down { path.addLine(to: pt) } else { path.move(to: pt); down = true }
            }
            return path
        }
        let sung = line(p.sung), out = line(p.out)
        clipped.stroke(sung, with: .color(ink.opacity(0.55)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round, dash: [3, 3]))
        clipped.stroke(out, with: .color(color.opacity(0.28)), style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
        clipped.stroke(out, with: .color(color), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
        // Now: a dot at the newest pitch out.
        if let last = p.out.last, last > 0 {
            let pt = CGPoint(x: r.maxX, y: y(last))
            clipped.fill(Path(ellipseIn: CGRect(x: pt.x - 9, y: pt.y - 9, width: 18, height: 18)), with: .color(color.opacity(0.3)))
            clipped.fill(Path(ellipseIn: CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8)), with: .color(color))
        }
        // Legend.
        ctx.draw(Text("PITCH").font(.system(size: 11.5, weight: .bold)).kerning(1.2).foregroundColor(ink),
                 at: CGPoint(x: r.minX + 8, y: r.minY + 8), anchor: .topLeading)
        ctx.draw(Text("- - sung     ━ corrected").font(.system(size: 10, weight: .semibold)).foregroundColor(ink.opacity(0.75)),
                 at: CGPoint(x: r.minX + 64, y: r.minY + 9), anchor: .topLeading)
    }
}
