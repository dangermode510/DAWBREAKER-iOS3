// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - PITCHLINE's face (crimson)
//
// Header (STYLE keys: MODERN, CLASSIC; MODE keys: LIVE, LOW LATENCY, HIGH QUALITY, dimmed in
// CLASSIC, which always runs LIVE; the status line starts with the delay at the session's sample
// rate) · ONE screen with two views, switched by LIVE · NOTES on its glass:
//   LIVE   the last four seconds coming in: the waveform, the notes of the key as rows, the
//          pitch that was sung and the pitch that comes out, the note it is pulled to.
//   NOTES  the track's recordings as notes, edited right there (Editors/TuneNoteEditorView
//          .swift, its face look); while the song plays the pitch coming out is drawn over the
//          notes behind the playhead, so the correction is seen on the notes it corrects.
// The screen follows the work: recording on the track turns it to LIVE, the take landing turns
// it to NOTES; the switch picks either at any time. Beside it KEY (key, scale, SONG KEY, an
// octave of piano keys: lit = in the key, tap = leave that note alone, the note being sung
// glows) and VOICE; under it the correction knobs and FORMANT (FLEX TUNE and FORMANT are MODERN
// only and dim in CLASSIC). The plates follow the shell's theme (Spatial glass by default); the
// screen is dark glass in every theme.
//
// Frame budget: nothing here redraws the face. The screen pulls the DSP's history inside its
// own display-synced redraw (`RestingTimeline`, which rests in silence); the readouts (status,
// note, keys, the glass's backlight) come from `PitchLineMeters`, 15 times a second and only
// when a shown value changed, to the small views that show them.

extension FaceAccent {
    /// Crimson: no other stock plug-in uses it.
    static let pitchLine = FaceAccent(light: Color(red: 0.78, green: 0.07, blue: 0.16), dark: Color(red: 1.0, green: 0.28, blue: 0.34))
}

extension InstrumentFaces {
    @MainActor static func pitchLine(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .pitchLine) { PitchLineFace(instance: i) })
    }
}

/// What PITCHLINE's screen shows.
enum PitchLineView: String, CaseIterable, Identifiable {
    case live = "LIVE", notes = "NOTES"
    var id: String { rawValue }

    /// The view the screen turns to by itself: LIVE while this track records, NOTES once it
    /// has a recording (R PITCHLINE SCREEN).
    static func follow(recording: Bool, hasRecordings: Bool, current: PitchLineView) -> PitchLineView {
        if recording { return .live }
        return hasRecordings ? .notes : current
    }
}

private struct PitchLineFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    // Held, not watched: the face's body never runs for a new reading or a new frame.
    @State private var meters: PitchLineMeters
    @State private var feed: PitchLineFeed
    @State private var view: PitchLineView = .live

    init(instance: KitInstance) {
        self.instance = instance
        _meters = State(wrappedValue: PitchLineMeters(instance))
        _feed = State(wrappedValue: PitchLineFeed(instance))
    }

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            PitchLineHeader(instance: instance, meters: meters, classic: classic)
            HStack(spacing: KitFaceLayout.gap) {
                PitchLineStage(instance: instance, meters: meters, feed: feed, view: $view)
                VStack(spacing: KitFaceLayout.gap) {
                    keyPlate
                    voicePlate
                }
                .frame(width: 238)
            }
            .frame(height: 404)
            knobs
        }
        .onAppear { meters.start() }
        .onDisappear { meters.stop() }
    }

    private var classic: Bool { face.index("pitchline.style") == 1 }

    private var keyPlate: some View {
        FacePlate("KEY", line: true, titleSize: 15, padding: 10) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    FaceMenu("pitchline.root", width: 78) { NoteName.letters[min(max($0, 0), 11)] }
                    FaceMenu("pitchline.scale", width: 131) { MusicScale.all[min(max($0, 0), MusicScale.all.count - 1)].name }
                }
                // On: KEY and SCALE are the project's and change with it; picking either turns it off.
                FaceLatch("pitchline.songkey", title: "FOLLOW PROJECT KEY", width: 216)
                PitchLineKeys(meters: meters).frame(width: 216, height: 92)
            }
        }
    }

    private var voicePlate: some View {
        FacePlate("VOICE", line: true, titleSize: 15, padding: 10) {
            VStack(spacing: 6) {
                HStack(spacing: 6) { PitchLineVoiceKey(index: 0); PitchLineVoiceKey(index: 1) }
                HStack(spacing: 6) { PitchLineVoiceKey(index: 2); PitchLineVoiceKey(index: 3) }
                PitchLineLearnKey(meters: meters)
            }
            .frame(width: 216)
        }
        .frame(maxHeight: .infinity)
    }

    private var knobs: some View {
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
}

private extension View {
    /// FLEX TUNE, FORMANT and the slower MODEs belong to MODERN: dimmed and out of reach in CLASSIC.
    func modernOnly(_ classic: Bool) -> some View {
        opacity(classic ? 0.35 : 1).disabled(classic)
    }
}

// MARK: Header

/// The name, the status line (delay · key · the note heard) and the STYLE and MODE keys. Only
/// this redraws when the note heard changes.
private struct PitchLineHeader: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @ObservedObject var meters: PitchLineMeters
    let classic: Bool

    var body: some View {
        FaceHeader("PITCHLINE", "Pitch correction", status: status, lamp: meters.reading.target >= 0) {
            HStack(spacing: 10) {
                // STYLE: MODERN (clean, every mode) · CLASSIC (hard tune, always LIVE).
                FaceKeys("pitchline.style", height: 30, fontSize: 10.5, look: .solid).frame(width: 190)
                // MODE: LIVE (under 1 ms) · LOW LATENCY · HIGH QUALITY.
                FaceKeys("pitchline.mode", height: 30, fontSize: 10.5, look: .solid).frame(width: 340)
                    .modernOnly(classic)
            }
        }
    }

    private var status: String {
        let r = meters.reading
        // KEY and SCALE hold the project's key while it follows (Model/ProjectKeyFollow.swift).
        let scale = MusicScale.all[min(max(face.index("pitchline.scale"), 0), MusicScale.all.count - 1)]
        let key = "\(NoteName.letters[min(max(face.index("pitchline.root"), 0), 11)]) \(scale.name.uppercased())"
        let mode = PitchLine.path(mode: face.index("pitchline.mode"), classic: classic)
        let rate = instance.sampleRate
        let ms = Double(PitchLine.latency(mode: mode, sampleRate: rate)) / rate * 1000
        let delay = (ms < 10 ? String(format: "%.2f ms", ms) : String(format: "%.0f ms", ms)) + (classic ? " CLASSIC" : "")
        guard r.sung > 0 else { return "\(delay)  ·  \(key)  ·  LISTENING" }
        return "\(delay)  ·  \(key)  ·  \(PitchLineReading.noteText(r.sung))"
    }
}

// MARK: Keys

private struct PitchLineVoiceKey: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let index: Int

    var body: some View {
        let on = face.index("pitchline.range") == index
        Button { face.tap("pitchline.range", Double(index)) } label: {
            Text(PitchLine.voices[index])
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(on ? Color.white : palette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, minHeight: 30)
                .faceKey(on: on, accent: accent, look: .solid)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Voice \(PitchLine.voices[index].lowercased())")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// LEARN: listens to about three seconds of singing (play the vocal), then picks the range
/// itself and turns off. Tap again to stop listening.
private struct PitchLineLearnKey: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    @ObservedObject var meters: PitchLineMeters

    var body: some View {
        let on = face.on("pitchline.learn")
        let title = on ? "LISTENING \(Int((meters.reading.learnHeard * 100).rounded())) %" : "LEARN VOICE"
        Button { face.tap("pitchline.learn", on ? 0 : 1) } label: {
            HStack(spacing: 5) {
                Image(systemName: on ? "ear.fill" : "ear").font(.system(size: 10.5, weight: .bold))
                Text(title).font(.system(size: 10.5, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(on ? Color.white : palette.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 30)
            .faceKey(on: on, accent: accent, look: .solid)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "Learning the voice range" : "Learn the voice range")
        .accessibilityHint("Play the vocal: it listens for a few seconds and picks the range")
        .onChange(of: meters.reading.learned) { picked in
            // The DSP has heard enough: take its pick and stop listening (one undo step each).
            guard picked >= 0, face.on("pitchline.learn") else { return }
            face.tap("pitchline.range", Double(picked))
            face.tap("pitchline.learn", 0)
        }
    }
}

/// One octave: lit keys are the notes voices are pulled to; a key tapped off is left alone
/// (per-note bypass); the note being sung right now glows.
private struct PitchLineKeys: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    @ObservedObject var meters: PitchLineMeters
    private static let whites = [0, 2, 4, 5, 7, 9, 11]
    private static let blacks: [(Int, CGFloat)] = [(1, 1), (3, 2), (6, 4), (8, 5), (10, 6)]

    var body: some View {
        GeometryReader { g in
            let w = g.size.width / 7, h = g.size.height
            ZStack(alignment: .topLeading) {
                ForEach(Array(PitchLineKeys.whites.enumerated()), id: \.offset) { i, pc in
                    key(pc, black: false).frame(width: w - 3, height: h).offset(x: CGFloat(i) * w + 1.5)
                }
                ForEach(0..<PitchLineKeys.blacks.count, id: \.self) { k in
                    let (pc, slot) = PitchLineKeys.blacks[k]
                    key(pc, black: true).frame(width: w * 0.64, height: h * 0.58).offset(x: slot * w - w * 0.32)
                }
            }
        }
    }

    private func key(_ pc: Int, black: Bool) -> some View {
        let id = "pitchline.bypass\(pc)"
        let bypassed = face.on(id)
        let r = meters.reading
        let inKey = r.mask & (1 << UInt16(pc)) != 0
        let sung = r.target >= 0 && r.target % 12 == pc
        let blackFill = Color(white: palette.isLight ? 0.22 : 0.10)
        let ink: Color = black ? Color(white: 0.9) : palette.textPrimary
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        return Button { face.tap(id, bypassed ? 0 : 1) } label: {
            ZStack(alignment: .bottom) {
                if black {
                    shape.fill(blackFill)
                } else {
                    // The original keyboard geometry is unchanged; use a crisp glass key.
                    StockHybridSurface(fill: bypassed ? palette.well : palette.control,
                                       corner: 5, selected: !bypassed && inKey, accent: accent)
                }
                if inKey && !bypassed {
                    shape.fill(accent.opacity(0.28))
                }
                // The note being sung: the fill brightens and an edge lights. Opacity only (no
                // shadow to repaint), faded in and out by the compositor.
                shape.fill(accent.opacity(0.6)).opacity(sung && inKey && !bypassed ? 1 : 0)
                shape.strokeBorder(accent, lineWidth: 2).opacity(sung ? 1 : 0)
                VStack(spacing: 1) {
                    if bypassed {
                        Text("OFF").font(.system(size: 8, weight: .heavy)).foregroundStyle(ink.opacity(0.7))
                    }
                    Text(NoteName.letters[pc])
                        .font(.system(size: black ? 8.5 : 10.5, weight: .bold))
                        .foregroundStyle(sung ? Color.white : ink.opacity(bypassed ? 0.45 : 1))
                }
                .padding(.bottom, 5)
            }
            .animation(.easeOut(duration: 0.12), value: sung)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(NoteName.letters[pc]): \(bypassed ? "left alone" : (inKey ? "corrected to" : "not in the key"))")
        .accessibilityHint("Double-tap to \(bypassed ? "correct" : "leave alone") this note")
    }
}

// MARK: The screen

/// The one screen: LIVE (what comes in) and NOTES (the recordings, edited in place) on the same
/// glass, switched on the glass and by the work itself.
private struct PitchLineStage: View {
    @EnvironmentObject private var session: Session
    let instance: KitInstance
    let meters: PitchLineMeters
    let feed: PitchLineFeed
    @Binding var view: PitchLineView

    var body: some View {
        let trackID = instance.notesInstanceID.flatMap { session.noteTuneChannel($0)?.id }
        let takes = trackID.map { session.noteTuneRegions($0).count } ?? 0
        FaceScreen(glow: 0) {
            ZStack {
                PitchLineBacklight(meters: meters)
                if view == .live || instance.notesInstanceID == nil {
                    VStack(spacing: 0) {
                        HStack(spacing: 14) {
                            viewSwitch
                            PitchLineLegend()
                            Spacer(minLength: 8)
                            PitchLineReadout(meters: meters)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 44)
                        PitchLineLiveScreen(feed: feed)
                    }
                    .transition(.opacity)
                } else if let id = instance.notesInstanceID {
                    TuneNoteEditorView(instanceID: id, look: .face, leading: AnyView(viewSwitch)) { port in
                        AnyView(PitchLineTrace(feed: feed, port: port))
                    }
                    .transition(.opacity)
                }
                if let trackID {
                    PitchLineTakeWatcher(take: session.liveTake, trackID: trackID) { recording in
                        follow(recording: recording, takes: takes)
                    }
                }
            }
        }
        .onAppear { follow(recording: trackID.map { session.liveTake.audioTracks.contains($0) } ?? false, takes: takes) }
        .onChange(of: takes) { n in
            guard let trackID else { return }
            follow(recording: session.liveTake.audioTracks.contains(trackID), takes: n)
        }
    }

    private func follow(recording: Bool, takes: Int) {
        let next = PitchLineView.follow(recording: recording, hasRecordings: takes > 0, current: view)
        guard next != view else { return }
        withAnimation(.easeOut(duration: 0.2)) { view = next }
    }

    @ViewBuilder private var viewSwitch: some View {
        if instance.notesInstanceID != nil {
            PitchLineViewSwitch(view: $view)
        }
    }
}

/// LIVE · NOTES on the glass: a lit pill slides under the chosen word (a move, nothing laid out).
private struct PitchLineViewSwitch: View {
    @Environment(\.faceAccent) private var accent
    @Binding var view: PitchLineView
    private static let segment: CGFloat = 70

    var body: some View {
        let w = PitchLineViewSwitch.segment
        ZStack(alignment: .leading) {
            Capsule().fill(FaceGlass.ink.opacity(0.08))
            Capsule().strokeBorder(FaceGlass.ink.opacity(0.14), lineWidth: 1)
            Capsule().fill(accent)
                .frame(width: w - 4, height: 26)
                .offset(x: view == .notes ? w + 2 : 2)
            HStack(spacing: 0) {
                ForEach(PitchLineView.allCases) { v in
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { view = v }
                    } label: {
                        Text(v.rawValue)
                            .font(.system(size: 11, weight: .heavy)).kerning(1.2)
                            .foregroundStyle(view == v ? Color.white : FaceGlass.ink.opacity(0.7))
                            .frame(width: w, height: 30)
                            .contentShape(Rectangle().inset(by: -6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(v == .live ? "Live: the voice coming in" : "Notes: edit this track's recordings")
                    .accessibilityAddTraits(view == v ? .isSelected : [])
                }
            }
        }
        .frame(width: w * 2, height: 30)
    }
}

/// What the lines are.
private struct PitchLineLegend: View {
    @Environment(\.faceAccent) private var accent

    var body: some View {
        HStack(spacing: 12) {
            swatch("SUNG") {
                Path { p in p.move(to: CGPoint(x: 0, y: 5)); p.addLine(to: CGPoint(x: 18, y: 5)) }
                    .stroke(FaceGlass.ink.opacity(0.7), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [3, 3]))
            }
            swatch("CORRECTED") {
                Path { p in p.move(to: CGPoint(x: 0, y: 5)); p.addLine(to: CGPoint(x: 18, y: 5)) }
                    .stroke(accent, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            }
            swatch("PULLED TO") {
                RoundedRectangle(cornerRadius: 3).fill(accent.opacity(0.3)).frame(width: 18, height: 8)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func swatch<S: View>(_ title: String, @ViewBuilder _ mark: () -> S) -> some View {
        HStack(spacing: 5) {
            mark().frame(width: 18, height: 10)
            Text(title).font(.system(size: 9.5, weight: .bold)).kerning(0.8).foregroundStyle(FaceGlass.ink.opacity(0.75))
        }
    }
}

/// The note heard and how far it is pulled, in the screen's top strip (never over the lines).
private struct PitchLineReadout: View {
    @Environment(\.faceAccent) private var accent
    @ObservedObject var meters: PitchLineMeters

    var body: some View {
        let r = meters.reading
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if r.sung > 0 {
                Text(r.target >= 0 ? String(format: "%+.0f ct  →  0", Double(r.sung - Float(r.target)) * 100) : "LEFT AS SUNG")
                    .font(.system(size: 11, weight: .bold)).monospacedDigit()
                    .foregroundStyle(accent)
                Text(NoteName.of(r.target >= 0 ? r.target : Int(r.sung.rounded())))
                    .font(.system(size: 24, weight: .black, design: .rounded))
                    .foregroundStyle(FaceGlass.ink)
            } else {
                Text("SING OR PLAY").font(.system(size: 10, weight: .bold)).kerning(1.4).foregroundStyle(FaceGlass.ink.opacity(0.6))
                Text("—").font(.system(size: 24, weight: .black, design: .rounded)).foregroundStyle(FaceGlass.ink.opacity(0.5))
            }
        }
        .frame(minWidth: 150, alignment: .trailing)
        .accessibilityElement(children: .combine)
    }
}

/// The glass's backlight: follows the level, 15 times a second at most (a paint of the whole
/// glass, so never every frame).
private struct PitchLineBacklight: View {
    @Environment(\.faceAccent) private var accent
    @ObservedObject var meters: PitchLineMeters

    var body: some View {
        RadialGradient(colors: [accent.opacity(0.22), Color.clear], center: .center, startRadius: 4, endRadius: 420)
            .opacity(Double(meters.reading.glow))
            .allowsHitTesting(false)
    }
}

/// Watches the take being recorded: tells the screen when this track starts and stops recording.
private struct PitchLineTakeWatcher: View {
    @ObservedObject var take: LiveTakeBox
    let trackID: UUID
    let changed: (Bool) -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .onChange(of: take.audioTracks.contains(trackID)) { changed($0) }
    }
}

// MARK: Readings (15 a second, published only when a shown value changes)

/// The numbers the face's labels and keys show.
struct PitchLineReading: Equatable {
    /// The pitch sung (MIDI number, to the cent; 0 = none).
    var sung: Float = 0
    /// The note it is pulled to (−1 = none).
    var target = -1
    var mask: UInt16 = 0
    /// 0…1 in twentieths: the glass's backlight.
    var glow: Float = 0
    /// LEARN: how much singing it has heard (hundredths) and the range it picked (−1 = not yet).
    var learnHeard: Float = 0
    var learned = -1

    /// "A4 +12 ct".
    static func noteText(_ sung: Float) -> String {
        let nearest = Int(sung.rounded())
        let off = Int(((sung - Float(nearest)) * 100).rounded())
        return "\(NoteName.of(nearest)) \(off >= 0 ? "+" : "")\(off) ct"
    }

    /// The reading from the DSP's raw meters, rounded to what is shown.
    static func from(sung: Float, target: Float, mask: Float, level: Float, learnHeard: Float, learned: Float) -> PitchLineReading {
        var r = PitchLineReading()
        r.sung = sung > 0 ? (sung * 100).rounded() / 100 : 0
        r.target = Int(target)
        r.mask = UInt16(max(0, min(4095, Int(mask))))
        r.glow = (min(1, max(0, level * 2)) * 20).rounded() / 20
        r.learnHeard = (learnHeard * 100).rounded() / 100
        r.learned = Int(learned)
        return r
    }
}

final class PitchLineMeters: ObservableObject {
    @Published private(set) var reading = PitchLineReading()
    private weak var instance: KitInstance?
    private var timer: Timer?

    init(_ instance: KitInstance) { self.instance = instance }
    deinit { timer?.invalidate() }

    func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 15.0, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        poll()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func poll() {
        guard let instance, instance.processor?.dsp is PitchLineDSP else { return }
        let m = instance.mailbox.meters
        let r = PitchLineReading.from(sung: m[PitchLine.Meter.sung], target: m[PitchLine.Meter.target], mask: m[PitchLine.Meter.mask],
                                      level: m[PitchLine.Meter.level],
                                      learnHeard: m[PitchLine.Meter.learnHeard], learned: m[PitchLine.Meter.learned])
        if r != reading { reading = r }
    }
}

// MARK: The pitch history (pulled by the screen's own redraw)

/// PITCHLINE's decision history and its sound, read when the screen draws a frame. A reference
/// that never publishes: drawing it changes no view state.
final class PitchLineFeed {
    private weak var instance: KitInstance?
    private var scopeMark = -1
    /// Min / max pairs in a ring (`column` is the next to write).
    private var columns: [Float]
    private var column = 0
    private var lo: Float = 0, hi: Float = 0, inColumn = 0
    /// The newest records, oldest first (refilled when the DSP wrote more).
    private(set) var records: [PitchHistoryRing.Record] = []
    private var lastWritten = -1
    /// The pitch at the middle of the screen (eased toward the singing).
    private(set) var centre: Float = 64
    private var lastUpdate: CFTimeInterval = 0
    /// When the voice was last heard: the screen keeps moving until it has scrolled off.
    private var lastHeard: CFTimeInterval = -.infinity
    private(set) var mask: UInt16 = 0
    /// Decisions shown: four seconds (one decision every 5.3 ms at every rate).
    static let shown = 750
    /// Seconds per decision (256 samples at 48 kHz, the same time at every rate).
    static let recordSeconds = 256.0 / 48_000
    /// Waveform columns across the screen: two per decision.
    static let columnCount = shown * 2
    /// Samples per waveform column (128 at 48 kHz: the screen spans four seconds at every rate).
    private let columnSamples: Int

    init(_ instance: KitInstance) {
        self.instance = instance
        columnSamples = max(1, Int((instance.sampleRate * 128 / 48_000).rounded()))
        columns = [Float](repeating: 0, count: PitchLineFeed.columnCount * 2)
    }

    /// For `RestingTimeline`: something to draw (a voice heard in the last four seconds, so the
    /// trace scrolls all the way off before the screen rests). Cheap, allocates nothing.
    func moving() -> Bool {
        guard let instance else { return false }
        let now = CACurrentMediaTime()
        let m = instance.mailbox.meters
        if m[PitchLine.Meter.sung] > 0 || m[PitchLine.Meter.level] > 0.0005 { lastHeard = now }
        return now - lastHeard < Double(PitchLineFeed.shown) * PitchLineFeed.recordSeconds + 0.2
    }

    /// Takes in what the DSP wrote since the last frame. Several screens may ask in one frame:
    /// the later ones find nothing new.
    func update() {
        guard let instance, let dsp = instance.processor?.dsp as? PitchLineDSP else { return }
        let now = CACurrentMediaTime()
        let dt = lastUpdate > 0 ? min(0.25, now - lastUpdate) : 0
        lastUpdate = now
        mask = UInt16(max(0, min(4095, Int(instance.mailbox.meters[PitchLine.Meter.mask]))))
        // The waveform: new samples into min / max columns.
        for x in instance.mailbox.scope.readNew(since: &scopeMark) {
            if inColumn == 0 { lo = x; hi = x } else { lo = min(lo, x); hi = max(hi, x) }
            inColumn += 1
            if inColumn == columnSamples {
                columns[2 * column] = lo; columns[2 * column + 1] = hi
                column = (column + 1) % PitchLineFeed.columnCount
                inColumn = 0
            }
        }
        let ring = dsp.history
        if ring.written != lastWritten {
            lastWritten = ring.written
            records = ring.read(PitchLineFeed.shown)
        }
        // The view follows the voice: the middle eases toward the last half second's singing,
        // by time (the same glide at 60 and 120 frames a second).
        var sum: Float = 0, count: Float = 0
        for r in records.suffix(95) where r.sung > 0 { sum += r.sung; count += 1 }
        if count > 0 && dt > 0 {
            centre += (sum / count - centre) * Float(1 - exp(-dt / 0.2))
        }
    }

    /// Waveform column `i` across the screen (0 = oldest): (min, max).
    @inline(__always) func wave(_ i: Int) -> (Float, Float) {
        let j = (column + i) % PitchLineFeed.columnCount
        return (columns[2 * j], columns[2 * j + 1])
    }
}

/// LIVE: the newest four seconds, redrawn every display frame while there is a voice, at rest
/// (no frames at all) in silence.
private struct PitchLineLiveScreen: View {
    @Environment(\.faceAccent) private var accent
    let feed: PitchLineFeed
    /// Semitones shown top to bottom.
    private static let span: Float = 17
    private static let gutter: CGFloat = 40

    var body: some View {
        let color = accent
        RestingTimeline(moving: { feed.moving() }) { date in
            Canvas { ctx, size in
                _ = date
                feed.update()
                draw(ctx, size, color)
            }
        }
        .accessibilityLabel("The pitch sung and the pitch corrected, the last four seconds")
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ color: Color) {
        let ink = FaceGlass.ink
        let r = CGRect(x: PitchLineLiveScreen.gutter, y: 4, width: size.width - PitchLineLiveScreen.gutter - 14, height: size.height - 14)
        let span = PitchLineLiveScreen.span
        let low = feed.centre - span / 2
        func y(_ midi: Float) -> CGFloat { r.maxY - CGFloat((midi - low) / span) * r.height }
        let rowH = r.height / CGFloat(span)
        let mask = feed.mask
        // Note rows: notes of the key lighter, C named with its octave, the rest by letter.
        var rows = Path(), lines = Path(), cLines = Path()
        var first = Int(low.rounded(.down))
        while Float(first) < low + span + 1 {
            let yy = y(Float(first))
            let pc = ((first % 12) + 12) % 12
            let inKey = mask & (1 << UInt16(pc)) != 0
            if inKey { rows.addRect(CGRect(x: r.minX, y: yy - rowH / 2, width: r.width, height: rowH)) }
            var line = Path()
            line.move(to: CGPoint(x: r.minX, y: yy)); line.addLine(to: CGPoint(x: r.maxX, y: yy))
            if pc == 0 { cLines.addPath(line) } else { lines.addPath(line) }
            if yy > r.minY - 2 && yy < r.maxY + 2 {
                let name = pc == 0 ? NoteName.of(first) : NoteName.letters[pc]
                ctx.draw(Text(name).font(.system(size: 9.5, weight: pc == 0 ? .heavy : .semibold))
                            .foregroundColor(ink.opacity(inKey ? 0.85 : 0.4)),
                         at: CGPoint(x: r.minX - 7, y: yy), anchor: .trailing)
            }
            first += 1
        }
        var clipped = ctx
        clipped.clip(to: Path(r))
        clipped.fill(rows, with: .color(ink.opacity(0.045)))
        clipped.stroke(lines, with: .color(ink.opacity(0.06)), lineWidth: 1)
        clipped.stroke(cLines, with: .color(ink.opacity(0.16)), lineWidth: 1)
        // The waveform: the sound out, mirrored around the middle, faint under the pitch lines.
        let columns = PitchLineFeed.columnCount
        let cdx = r.width / CGFloat(columns - 1)
        let step = max(1, Int((1 / cdx).rounded(.down)))
        var wave = Path()
        let mid = r.midY, amp = r.height * 0.42
        var c = 0
        while c < columns {
            var lo: Float = 0, hi: Float = 0
            for k in c..<min(columns, c + step) {
                let (a, b) = feed.wave(k)
                lo = min(lo, a); hi = max(hi, b)
            }
            let x = r.minX + CGFloat(c) * cdx
            wave.move(to: CGPoint(x: x, y: mid - CGFloat(hi) * amp))
            wave.addLine(to: CGPoint(x: x, y: mid - CGFloat(lo) * amp + 0.5))
            c += step
        }
        clipped.stroke(wave, with: .color(color.opacity(0.22)), lineWidth: max(1, cdx * CGFloat(step)))
        let recs = feed.records
        let n = recs.count
        guard n > 1 else { return }
        let dx = r.width / CGFloat(PitchLineFeed.shown - 1)
        let x0 = r.maxX - CGFloat(n - 1) * dx
        PitchLineTraceDrawing.draw(clipped, recs, x: { x0 + CGFloat($0) * dx }, y: { y($0) }, bar: rowH * 0.64, color: color, bars: true)
        // Now: a dot at the newest pitch out.
        if let last = recs.last, last.out > 0 {
            PitchLineTraceDrawing.dot(clipped, CGPoint(x: r.maxX, y: y(last.out)), color: color)
        }
    }
}

/// The trace both views draw: the notes pulled to (soft bars), the pitch sung (dashed) and the
/// pitch out (the accent, glowing).
enum PitchLineTraceDrawing {
    static func draw(_ ctx: GraphicsContext, _ recs: [PitchHistoryRing.Record], from: Int = 0,
                     x: (Int) -> CGFloat, y: (Float) -> CGFloat, bar: CGFloat, color: Color, bars: Bool) {
        let n = recs.count
        guard n - from > 1 else { return }
        if bars {
            var path = Path()
            var start = from
            for i in (from + 1)...n {
                if i == n || recs[i].target != recs[start].target {
                    if recs[start].target >= 0 {
                        let yy = y(recs[start].target)
                        path.addRoundedRect(in: CGRect(x: x(start), y: yy - bar / 2, width: x(i) - x(start), height: bar),
                                            cornerSize: CGSize(width: 4, height: 4))
                    }
                    start = i
                }
            }
            ctx.fill(path, with: .color(color.opacity(0.2)))
        }
        var sung = Path(), out = Path()
        var sungDown = false, outDown = false
        for i in from..<n {
            let r = recs[i]
            if r.sung > 0 {
                let pt = CGPoint(x: x(i), y: y(r.sung))
                if sungDown { sung.addLine(to: pt) } else { sung.move(to: pt); sungDown = true }
            } else { sungDown = false }
            if r.out > 0 {
                let pt = CGPoint(x: x(i), y: y(r.out))
                if outDown { out.addLine(to: pt) } else { out.move(to: pt); outDown = true }
            } else { outDown = false }
        }
        ctx.stroke(sung, with: .color(FaceGlass.ink.opacity(0.55)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round, dash: [3, 3]))
        ctx.stroke(out, with: .color(color.opacity(0.28)), style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
        ctx.stroke(out, with: .color(color), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
    }

    static func dot(_ ctx: GraphicsContext, _ pt: CGPoint, color: Color) {
        ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 9, y: pt.y - 9, width: 18, height: 18)), with: .color(color.opacity(0.3)))
        ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8)), with: .color(color))
    }
}

/// NOTES: while the song plays, the pitch coming out is drawn over the notes, ending at the
/// playhead, so the live correction is seen on the recording it corrects. Touch-free.
private struct PitchLineTrace: View {
    @EnvironmentObject private var clock: DisplayClock
    @Environment(\.faceAccent) private var accent
    let feed: PitchLineFeed
    let port: NoteRollViewport

    var body: some View {
        let color = accent
        let box = clock.position
        RestingTimeline(moving: { box.value.playing && feed.moving() }) { date in
            Canvas { ctx, size in
                _ = date
                let t = box.value
                guard t.playing else { return }
                feed.update()
                let recs = feed.records
                let n = recs.count
                guard n > 1 else { return }
                let beatsPerRecord = PitchLineFeed.recordSeconds * max(t.tempo, 1) / 60
                let nowX = port.x(t.positionBeats)
                func x(_ i: Int) -> CGFloat { nowX - CGFloat(Double(n - 1 - i) * beatsPerRecord * port.pointsPerBeat) }
                // Only what is on screen.
                var from = 0
                while from < n - 1 && x(from) < -8 { from += 1 }
                PitchLineTraceDrawing.draw(ctx, recs, from: from, x: x, y: { port.y(Double($0)) },
                                           bar: CGFloat(port.rowHeight) * 0.5, color: color, bars: false)
                if let last = recs.last, last.out > 0, nowX >= 0, nowX <= size.width {
                    PitchLineTraceDrawing.dot(ctx, CGPoint(x: nowX, y: port.y(Double(last.out))), color: color)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
