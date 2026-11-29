// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - KARATE SAMPLER: the face
//
// Soft (neumorphic) face on the stock plug-in kit's pieces, with its own lime accent.
//   Header    KARATE SAMPLER, what it is doing (loading, splitting, shifting), IMPORT LINK, IMPORT AUDIO.
//   Info      the sound's BPM (½× / 2×), its KEY and KEY SHIFT (‹ › and MATCH KEY to the song),
//             SYNC with SPEED, and the stems' state.
//   Waveform  the shown bank's source (the whole sound, or its stem) coloured by where its energy
//             sits (lows red … highs blue), the bank's cues numbered 1 … 16, the selected pad's
//             chop lit with START / END handles, the playheads. Tap to cue the selected pad
//             there; drag a handle to trim; ← / → move its cut by the Snap. Takes Library drops.
//             Beside it PLAY / STOP (the shown bank's sound from the view's left edge, its head
//             drawn), − / + and FIT with the zoom (Engine/Kit/ChopZoom.swift): pinch with fingers
//             or on the trackpad and ⌥-scroll zoom too; zoomed, a two-finger swipe or a drag away
//             from the handles moves through the sound.
//   Stems     STEMS, then VOCALS, MELODY, BASS, DRUMS: each a switch and a level.
//   Banks     BANK 1 … 4 ([ / ] on the typing keyboard), each named by what it plays, and the
//             shown bank's SOURCE (MIX, VOCALS, MELODY, BASS, DRUMS).
//   Pads      the shown bank's 16 pads (4 × 4, pad 1 bottom left, each with its typing key:
//             Z X C V / A S D F / Q W E R / 1 2 3 4), each coloured like its chop and lit while it
//             plays; touch plays it (and selects it). The selected pad's LEVEL, FILTER, ATTACK,
//             RELEASE, PITCH, REVERSE and OUTPUT beside them.
//   Chop      FIND (how many), RANDOM, SLICER (SLICES, SLICE LENGTH), CLEAR (all on the shown
//             bank); MODE (PADS / KEYS)
//             with the pad KEYS plays, PLAY (TRIGGER / GATE / LOOP), CHOKE, VOLUME.
//   Outputs   OUT 2 … OUT 5, each to an aux of the song.
//   Keyboard  the shown bank's keys tinted.
// Every value sits in its own fixed slot; nothing is drawn over anything else. Knobs are the
// kit's virtual knobs. Nothing here takes the trackpad's two-finger scroll.

enum ChopFaces {
    static let canvas = CGSize(width: 1020, height: 868)
    @MainActor static func face(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .chop, design: canvas) { ChopFace(instance: i) })
    }
}

extension FaceAccent {
    static let chop = FaceAccent(light: ChopWork.accentLight, dark: ChopWork.accentDark)
}

/// The playheads and pad lights, polled 30 times a second (publishes only on change).
private final class ChopMeterPoll: ObservableObject {
    @Published private(set) var heads: [Float] = []
    /// PLAY's place in the sound (nil = not playing).
    @Published private(set) var preview: Double?
    /// PLAY shows STOP: playing, or just asked to (the voice starts within a block or two).
    @Published private(set) var playing = false
    private var askedAt: TimeInterval = 0
    /// The shown bank's 16 pads.
    @Published private(set) var pads: [Float] = Array(repeating: 0, count: Chop.bankSize)
    private weak var instance: KitInstance?
    private var timer: Timer?

    init(_ instance: KitInstance) {
        self.instance = instance
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    deinit { timer?.invalidate() }

    private func tick() {
        guard let m = instance?.mailbox.meters else { return }
        let h = (0..<ChopMeters.headCount).map { m[ChopMeters.heads + $0] }.filter { $0 >= 0 }.map { ($0 * 2000).rounded() / 2000 }
        let p = (0..<Chop.bankSize).map { (m[ChopMeters.pads + $0] * 10).rounded() / 10 }
        if h != heads { heads = h }
        if p != pads { pads = p }
        let raw = m[ChopMeters.preview]
        let head: Double? = raw >= 0 ? (Double(raw) * 4000).rounded() / 4000 : nil
        if head != preview { preview = head }
        let on = head != nil || ProcessInfo.processInfo.systemUptime - askedAt < 0.3
        if on != playing { playing = on }
    }

    /// PLAY was pressed (true) or STOP (false): the key changes now, not a poll later.
    func asked(_ play: Bool) {
        askedAt = play ? ProcessInfo.processInfo.systemUptime : 0
        if playing != play { playing = play }
        if !play && preview != nil { preview = nil }
    }
}

private struct ChopFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @ObservedObject private var work: ChopWork
    @StateObject private var meters: ChopMeterPoll
    @State private var importing = false
    @State private var linking = false
    /// The waveform's zoom (a new sound starts unzoomed).
    @State private var zoom = ChopZoom()

    init(instance: KitInstance) {
        self.instance = instance
        _work = ObservedObject(wrappedValue: ChopWork.of(instance))
        _meters = StateObject(wrappedValue: ChopMeterPoll(instance))
    }

    private var file: String { face.model.extras.strings["file"] ?? "" }

    private var status: String {
        if let busy = work.busy { return busy }
        if file.isEmpty { return "NO SOUND LOADED" }
        return (face.model.extras.strings["name"] ?? "").uppercased()
    }

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("KARATE SAMPLER", "Stem sampler", status: status, lamp: !file.isEmpty) {
                HStack(spacing: 10) {
                    FaceActionKey(title: "IMPORT LINK", symbol: "link", width: 160) { linking = true }
                    FaceActionKey(title: "IMPORT AUDIO", symbol: "square.and.arrow.up", width: 178) { importing = true }
                }
            }
            ChopInfoStrip(instance: instance, work: work)
                .frame(height: 74)
            HStack(spacing: KitFaceLayout.gap) {
                ChopWave(instance: instance, work: work, heads: meters.heads, preview: meters.preview, zoom: $zoom)
                    .modifier(SampleDrop(instance: instance))
                ChopWaveKeys(playing: meters.playing, zoom: zoom, frames: work.frames,
                             play: { play() }, zoomBy: { zoomKeys($0) }, fit: { zoom = ChopZoom() })
                    .frame(width: 96)
                    .disabled(file.isEmpty)
            }
            .frame(height: 150)
            ChopStemsRow()
                .frame(height: 76)
            HStack(spacing: KitFaceLayout.gap) {
                ChopBankColumn(instance: instance, work: work)
                    .frame(width: 150)
                ChopPadGrid(instance: instance, work: work, lights: meters.pads)
                    .frame(width: 400)
                ChopPadPanel()
            }
            .frame(height: 230)
            // Tall enough for the FIND / PAD steppers and the slice-length menu at full size
            // (drawn smaller, their touch areas shrank to ~20 pt).
            ChopToolsRow(instance: instance, work: work)
                .frame(height: 84)
            ChopOutputsRow(instance: instance)
                .frame(height: 50)
            FacePiano(instance: instance, lowest: 36, whites: 36, tinted: shownKeys)
        }
        .modifier(SampleImport(instance: instance, importing: $importing))
        .sheet(isPresented: $linking) { ChopLinkImport(instance: instance).paletteScene() }
        .onChange(of: file) { _ in zoom = ChopZoom(); stop() }
        .onChange(of: meters.preview) { head in if let head { zoom.follow(head) } }
        .onDisappear { stop() }
    }

    /// PLAY / STOP: the shown bank's sound from the view's left edge (the start, unzoomed).
    private func play() {
        if meters.playing { stop(); return }
        meters.asked(true)
        work.preview(instance, from: zoom.lo)
    }

    private func stop() {
        guard meters.playing else { return }
        meters.asked(false)
        work.preview(instance, from: nil)
    }

    /// − / +: around PLAY's head when it is in view, else the middle.
    private func zoomKeys(_ scale: Double) {
        zoom.zoom(by: scale, around: zoom.keyAnchor(head: meters.preview), frames: work.frames)
    }

    /// The shown bank's notes.
    private var shownKeys: Range<Int> {
        let pads = Chop.pads(ofBank: face.index("chop.bank") - 1)
        return (Chop.rootNote + pads.lowerBound)..<(Chop.rootNote + pads.upperBound)
    }
}

// MARK: Info strip

private struct ChopInfoStrip: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.sessionHandle) private var handle
    let instance: KitInstance
    @ObservedObject var work: ChopWork

    private var bpmText: String {
        let b = work.bpm(instance)
        return b > 0 ? String(format: "%.1f", b) : "—"
    }

    private var keyText: String {
        guard let k = work.key else { return "—" }
        let shift = face.index("chop.key")
        let from = "\(MusicalKey.noteNames[k.root]) \(k.minor ? "MIN" : "MAJ")"
        guard shift != 0 else { return from }
        let to = "\(MusicalKey.noteNames[((k.root + shift) % 12 + 12) % 12]) \(k.minor ? "MIN" : "MAJ")"
        return "\(from) → \(to)"
    }

    private var stemsText: String {
        switch work.stems {
        case .none: return "—"
        case .splitting(let f): return f >= 1 ? "READING…" : "SPLITTING \(Int(f * 100)) %"
        case .ready(let model): return model ? "READY · AI" : "READY"
        case .failed: return "COULDN'T SPLIT"
        }
    }

    var body: some View {
        FacePlate(padding: 10, fit: false) {
            HStack(spacing: 14) {
                readout("BPM", bpmText, width: 84)
                VStack(spacing: 4) {
                    small("½×") { work.scaleBPM(instance, by: 0.5) }
                    small("2×") { work.scaleBPM(instance, by: 2) }
                }
                FaceDivider()
                keySection
                FaceDivider()
                HStack(spacing: 14) {
                    VStack(spacing: 4) {
                        FaceLabel("SYNC", size: 9.5)
                        FaceSwitch("chop.sync")
                    }
                    FaceKeys("chop.speed", height: 28, fontSize: 11)
                        .frame(width: 150)
                }
                FaceDivider()
                stemsSection
            }
        }
    }

    /// STEMS: the split's state, or STEM SEPARATION while the sound has no stems (nothing is
    /// split until it is pressed).
    @ViewBuilder private var stemsSection: some View {
        if work.canSeparate {
            VStack(alignment: .leading, spacing: 2) {
                FaceLabel(work.stems == .failed ? "COULDN'T SPLIT" : "STEMS", size: 9.5, secondary: true)
                small(work.stems == .failed ? "TRY AGAIN" : "STEM SEPARATION", width: 128) { work.separateStems(instance) }
            }
            .frame(width: 128, alignment: .leading)
        } else {
            readout("STEMS", stemsText, width: 128)
        }
    }

    /// The sound's KEY, KEY SHIFT and MATCH KEY.
    private var keySection: some View {
        HStack(spacing: 14) {
            readout("KEY", keyText, width: 150)
            VStack(alignment: .leading, spacing: 3) {
                FaceLabel("KEY SHIFT", size: 9.5)
                FaceStepper(text: signed(face.index("chop.key")),
                            back: { face.tap("chop.key", Double(face.index("chop.key") - 1)) },
                            next: { face.tap("chop.key", Double(face.index("chop.key") + 1)) })
            }
            small("MATCH KEY", width: 92) {
                if let song = handle.session?.project.key { work.matchKey(instance, song: song) }
            }
        }
    }

    private func signed(_ n: Int) -> String { n > 0 ? "+\(n)" : "\(n)" }

    private func readout(_ title: String, _ value: String, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            FaceLabel(title, size: 9.5, secondary: true)
            Text(value)
                .font(.system(size: 17, weight: .heavy))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(width: width, alignment: .leading)
    }

    private func small(_ title: String, width: CGFloat = 40, _ action: @escaping () -> Void) -> some View {
        ChopSmallKey(title: title, width: width, action: action)
    }
}

/// A small soft key that runs an action.
private struct ChopSmallKey: View {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.isEnabled) private var enabled
    let title: String
    var width: CGFloat = 40
    var height: CGFloat = 24
    var fontSize: CGFloat = 10.5
    /// What VoiceOver says (the title when nil).
    var spoken: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: fontSize, weight: .bold))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: width, height: height)
                .stockHybridPlate(palette.control, corner: 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(spoken ?? title)
    }
}

// MARK: Waveform

private struct ChopWave: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @ObservedObject var work: ChopWork
    let heads: [Float]
    let preview: Double?
    @Binding var zoom: ChopZoom
    /// The handle being dragged and its value when the drag began (put back if a second finger lands).
    @State private var dragging: (id: String, from: Double)?
    @State private var moved = false
    /// A drag away from the handles while zoomed moves through the sound: the view when it began.
    @State private var panFrom: ChopZoom?
    /// Two fingers came down: this touch zooms / scrolls, it never cues or trims.
    @State private var touchPinched = false
    @State private var dragActive = false
    /// Trackpad pinch: the last scale, the pointer (the zoom's anchor), who owns the pinch.
    @State private var trackpadScale: CGFloat?
    @State private var pointer = PointerSpot()
    @State private var pinchOwner = PinchOwner()

    /// The drawing area inside the well.
    static func area(_ size: CGSize) -> CGRect { CGRect(x: 10, y: 22, width: size.width - 20, height: size.height - 30) }

    private var selected: Int { min(max(face.index("chop.pad") - 1, 0), Chop.padCount - 1) }

    var body: some View {
        let values = face.model.values
        let pad = selected
        let bank = Chop.shownBank(values)
        let first = Chop.pads(ofBank: bank).lowerBound
        // The shown bank's cues, numbered 1 … 16 like its pads.
        let cues = Chop.pads(ofBank: bank).compactMap { p -> (Int, Double, Double)? in
            Chop.isSet(values, pad: p) ? (p - first, values[Chop.padIndex(p, .start)], values[Chop.padIndex(p, .end)]) : nil
        }
        GeometryReader { g in
            let r = ChopWave.area(g.size)
            let picture = ChopWavePicture(overview: work.bankOverview(bank, values),
                                          detail: work.bankDetail(bank, values, zoom: zoom, columns: max(1, Int(r.width))),
                                          zoom: zoom, cues: cues, selected: pad - first, heads: heads, preview: preview,
                                          accent: accent, ink: palette.textPrimary)
            let buffer = work.bankSpectralBuffer(bank, values)
            SpectralWaveHost(buffer: buffer, sampleRate: instance.sampleRate) { mode, spectrum in
                Canvas { ctx, size in picture.draw(ctx, size, mode: mode, spectrum: spectrum, frames: buffer?.frames ?? 0) }
            }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { gs in guard pressGate.admit(gs.startLocation) else { return }; drag(gs, size: g.size) }
                    .onEnded { gs in guard pressGate.end(gs.startLocation) else { return }; end(gs, size: g.size) })
                // Two fingers, as in the Q-Sampler and the editors (Editors/TwoFingerGestures.swift):
                // a pinch zooms around the fingers, a two-finger swipe moves through the sound;
                // trackpad scroll moves, ⌥-scroll zooms, a trackpad pinch zooms around the pointer.
                .overlay(RollGestures(onPinch: { scale, horizontal, anchor in
                    guard horizontal else { return }
                    zoomBy(scale, atX: anchor.x, size: g.size)
                }, onPan: { dx, _ in
                    guard dx != 0, r.width > 0 else { return }
                    zoom.pan(byViewFraction: -Double(dx / r.width))
                }, onTwoFingers: { twoFingers($0) }, pinchOwner: pinchOwner, wheelScrollsSideways: true))
                .simultaneousGesture(MagnificationGesture()
                    .onChanged { value in
                        let last = trackpadScale ?? 1
                        trackpadScale = value
                        guard !touchPinched, pinchOwner.claim(.swiftUI) else { return }
                        zoomBy(Double(value / max(last, 0.0001)), atX: pointer.at?.x ?? r.midX, size: g.size)
                    }
                    .onEnded { _ in trackpadScale = nil; pinchOwner.release(.swiftUI) })
                .onContinuousHover { pointer.follow($0) }
                .accessibilityElement()
                .accessibilityLabel("Waveform with the pads' cues")
                .accessibilityValue("Pad \(pad + 1) selected, zoom \(zoom.label)")
        }
        .padding(4)
        .stockHybridWell(palette.well, corner: 14)
        // Another pad picked, or ← / → moved its cut out of view: the view goes to it (not while a
        // handle is dragged, so the view never moves under the finger).
        .onChange(of: ChopCut(start: values[Chop.padIndex(pad, .start)], end: values[Chop.padIndex(pad, .end)])) { cut in
            guard dragging == nil else { return }
            zoom.reveal(start: cut.start, end: cut.end)
        }
    }

    private func zoomBy(_ scale: Double, atX x: CGFloat, size: CGSize) {
        let r = ChopWave.area(size)
        guard r.width > 0 else { return }
        zoom.zoom(by: scale, around: Double((x - r.minX) / r.width), frames: work.frames)
    }

    private func fraction(_ x: CGFloat, _ size: CGSize) -> Double {
        let r = ChopWave.area(size)
        return zoom.fraction(atX: Double(x), minX: Double(r.minX), width: Double(r.width))
    }

    private func screenX(_ f: Double, _ r: CGRect) -> CGFloat {
        CGFloat(zoom.x(f, minX: Double(r.minX), width: Double(r.width)))
    }

    private func drag(_ gs: DragGesture.Value, size: CGSize) {
        dragActive = true
        guard !touchPinched else { return }
        let r = ChopWave.area(size)
        let pad = selected
        let values = face.model.values
        if dragging == nil && panFrom == nil && !moved {
            moved = true
            if Chop.isSet(values, pad: pad) {
                let xs = screenX(values[Chop.padIndex(pad, .start)], r)
                let xe = screenX(values[Chop.padIndex(pad, .end)], r)
                let x = gs.startLocation.x
                let id: String?
                if abs(x - xs) < 16 && abs(x - xs) <= abs(x - xe) { id = Chop.padID(pad, .start) }
                else if abs(x - xe) < 16 { id = Chop.padID(pad, .end) }
                else { id = nil }
                if let id {
                    dragging = (id, values[Chop.padIndex(pad, id.hasSuffix(".start") ? .start : .end)])
                    face.begin()
                }
            }
            if dragging == nil && zoom.isZoomed { panFrom = zoom }
        }
        if let from = panFrom {
            // Moves through the sound with the finger (what was under it stays under it).
            var z = from
            z.pan(byViewFraction: -Double(gs.translation.width / max(r.width, 1)))
            zoom = z
            return
        }
        guard let id = dragging?.id else { return }
        let f = fraction(gs.location.x, size)
        // START stays before END.
        let other = id.hasSuffix(".start") ? values[Chop.padIndex(pad, .end)] : values[Chop.padIndex(pad, .start)]
        let v = id.hasSuffix(".start") ? min(f, other - 0.0005) : max(f, other + 0.0005)
        face.set(id, v)
    }

    private func end(_ gs: DragGesture.Value, size: CGSize) {
        if dragging != nil {
            face.end()
        } else if !touchPinched && abs(gs.translation.width) < 6 && abs(gs.translation.height) < 6 {
            // A tap cues the selected pad here.
            work.setCue(instance, pad: selected, at: fraction(gs.location.x, size))
        }
        dragging = nil
        panFrom = nil
        moved = false
        dragActive = false
        touchPinched = false
    }

    /// Two fingers: whatever the first finger began is taken back.
    private func twoFingers(_ on: Bool) {
        if on {
            touchPinched = true
            if let d = dragging {
                face.set(d.id, d.from)
                face.end()
            }
            dragging = nil
            panFrom = nil
        } else if !dragActive {
            touchPinched = false
        }
    }
}

/// The waveform's drawing, made from plain values (no view state).
private struct ChopWavePicture {
    let overview: ChopSlicer.Overview
    /// The zoomed view's own columns from the sound (nil = drawn from the overview).
    let detail: ChopSlicer.Overview?
    let zoom: ChopZoom
    let cues: [(Int, Double, Double)]
    let selected: Int
    let heads: [Float]
    let preview: Double?
    let accent: Color
    let ink: Color
    static let buckets = 24

    private func x(_ f: Double, _ r: CGRect) -> CGFloat { CGFloat(zoom.x(f, minX: Double(r.minX), width: Double(r.width))) }

    func draw(_ ctx: GraphicsContext, _ size: CGSize, mode: ClipSpectralMode, spectrum: ClipSpectralData?, frames: Int) {
        let r = ChopWave.area(size)
        var mid = Path()
        mid.move(to: CGPoint(x: r.minX, y: r.midY)); mid.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        ctx.stroke(mid, with: .color(ink.opacity(0.25)), lineWidth: 1)
        if overview.isEmpty {
            let note = Text("IMPORT A SONG OR A LOOP, OR DROP ONE FROM THE LIBRARY").font(.system(size: 12, weight: .bold)).kerning(1.6)
            ctx.draw(note.foregroundColor(ink.opacity(0.6)), at: CGPoint(x: r.midX, y: r.midY + 20))
        } else {
            drawWave(ctx, r, mode: mode, spectrum: spectrum, frames: frames)
        }
        // Cues, tags and heads stay inside the well (a cue scrolled out of view isn't drawn).
        var inside = ctx
        inside.clip(to: Path(CGRect(x: r.minX - 10, y: 0, width: r.width + 20, height: size.height)))
        drawCues(inside, r)
        for h in heads {
            let hx = x(Double(h), r)
            guard hx >= r.minX, hx <= r.maxX else { continue }
            var p = Path()
            p.move(to: CGPoint(x: hx, y: r.minY)); p.addLine(to: CGPoint(x: hx, y: r.maxY))
            inside.stroke(p, with: .color(ink.opacity(0.85)), lineWidth: 1.5)
        }
        if let preview {
            let px = x(preview, r)
            if px >= r.minX, px <= r.maxX {
                var p = Path()
                p.move(to: CGPoint(x: px, y: r.minY)); p.addLine(to: CGPoint(x: px, y: r.maxY))
                inside.stroke(p, with: .color(accent), lineWidth: 2)
                var cap = Path()
                cap.move(to: CGPoint(x: px - 5, y: r.maxY + 6)); cap.addLine(to: CGPoint(x: px + 5, y: r.maxY + 6))
                cap.addLine(to: CGPoint(x: px, y: r.maxY)); cap.closeSubpath()
                inside.fill(cap, with: .color(accent))
            }
        }
    }

    /// One bar per point across, coloured by its hue; bars of one colour are filled together.
    private func drawWave(_ ctx: GraphicsContext, _ r: CGRect, mode: ClipSpectralMode, spectrum: ClipSpectralData?, frames: Int) {
        let columns = max(1, Int(r.width))
        let fine = detail.flatMap { $0.peaks.count == columns ? $0 : nil }
        let own = fine != nil
        let src = fine ?? overview
        let n = src.peaks.count
        // Heights against the whole sound's loudest point, so zooming never changes them.
        let peak = max(overview.peaks.max() ?? 1, 0.01)
        var paths = [Path](repeating: Path(), count: ChopWavePicture.buckets)
        for c in 0..<columns {
            let range = own ? c..<(c + 1) : zoom.overviewRange(column: c, of: columns, n: n)
            var pk: Float = 0, hue: Float = 0, w: Float = 0
            for i in range {
                pk = max(pk, src.peaks[i])
                hue += src.hues[i] * src.peaks[i]
                w += src.peaks[i]
            }
            let h = CGFloat(min(pk / peak, 1)) * (r.height / 2 - 2)
            let hv = w > 0 ? hue / w : (range.isEmpty ? 0 : src.hues[range.lowerBound])
            let f0 = Int((zoom.lo + zoom.span * Double(c) / Double(columns)) * Double(frames))
            let f1 = Int((zoom.lo + zoom.span * Double(c + 1) / Double(columns)) * Double(frames))
            let mix = mode == .classic ? nil : spectrum?.mix(from: f0, to: f1)
            let x = r.minX + CGFloat(c), y = r.midY - h, height = max(1, h * 2)
            if mode == .multiband, let mix {
                let l = height * CGFloat(mix.low), m = height * CGFloat(mix.mid)
                if l > 0 { paths[0].addRect(CGRect(x: x, y: y, width: 1, height: l)) }
                if m > 0 { paths[11].addRect(CGRect(x: x, y: y + l, width: 1, height: m)) }
                if mix.high > 0 { paths[23].addRect(CGRect(x: x, y: y + l + m, width: 1, height: height * CGFloat(mix.high))) }
            } else {
                let hue = mix?.hue ?? hv
                let bucket = min(max(Int(hue * Float(ChopWavePicture.buckets)), 0), ChopWavePicture.buckets - 1)
                paths[bucket].addRect(CGRect(x: x, y: y, width: 1, height: height))
            }
        }
        for (k, p) in paths.enumerated() where !p.isEmpty {
            let rgb = ChopSlicer.rgb((Float(k) + 0.5) / Float(ChopWavePicture.buckets))
            ctx.fill(p, with: .color(Color(red: rgb.0, green: rgb.1, blue: rgb.2)))
        }
    }

    private func drawCues(_ ctx: GraphicsContext, _ r: CGRect) {
        for (p, s, e) in cues {
            let xs = x(s, r)
            let on = p == selected
            if on {
                let xe = x(e, r)
                let a = max(xs, r.minX), b = min(xe, r.maxX)
                if b > a {
                    ctx.fill(Path(CGRect(x: a, y: r.minY, width: b - a, height: r.height)), with: .color(accent.opacity(0.18)))
                }
                if xe >= r.minX - 1, xe <= r.maxX + 1 {
                    var end = Path()
                    end.move(to: CGPoint(x: xe, y: r.minY - 4)); end.addLine(to: CGPoint(x: xe, y: r.maxY))
                    ctx.stroke(end, with: .color(accent), lineWidth: 2)
                    ctx.fill(Path(roundedRect: CGRect(x: xe - 5, y: r.maxY - 10, width: 10, height: 10), cornerRadius: 2), with: .color(accent))
                }
                // The selected chop's start is out of view: an arrow at that edge points to it.
                if xs < r.minX - 1 || xs > r.maxX + 1 {
                    let left = xs < r.minX
                    let ax = left ? r.minX + 2 : r.maxX - 2, ay = r.minY - 13, d: CGFloat = left ? 1 : -1
                    var arrow = Path()
                    arrow.move(to: CGPoint(x: ax, y: ay)); arrow.addLine(to: CGPoint(x: ax + 8 * d, y: ay - 6))
                    arrow.addLine(to: CGPoint(x: ax + 8 * d, y: ay + 6)); arrow.closeSubpath()
                    ctx.fill(arrow, with: .color(accent))
                    continue
                }
            }
            guard xs >= r.minX - 1, xs <= r.maxX + 1 else { continue }
            var line = Path()
            line.move(to: CGPoint(x: xs, y: r.minY - 4)); line.addLine(to: CGPoint(x: xs, y: r.maxY))
            ctx.stroke(line, with: .color(on ? accent : ink.opacity(0.55)), lineWidth: on ? 2 : 1)
            let tag = CGRect(x: xs - 9, y: r.minY - 20, width: 18, height: 14)
            ctx.fill(Path(roundedRect: tag, cornerRadius: 4), with: .color(on ? accent : ink.opacity(0.18)))
            ctx.draw(Text("\(p + 1)").font(.system(size: 9, weight: .heavy)).foregroundColor(on ? .black : ink),
                     at: CGPoint(x: tag.midX, y: tag.midY))
        }
    }
}

/// Beside the waveform: PLAY / STOP, − / + and FIT with the zoom shown between them.
private struct ChopWaveKeys: View {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    @Environment(\.isEnabled) private var enabled
    let playing: Bool
    let zoom: ChopZoom
    let frames: Int
    let play: () -> Void
    let zoomBy: (Double) -> Void
    let fit: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Button(action: play) {
                VStack(spacing: 3) {
                    Image(systemName: playing ? "stop.fill" : "play.fill").font(.system(size: 17, weight: .bold))
                    Text(playing ? "STOP" : "PLAY").font(.system(size: 11, weight: .heavy)).kerning(1)
                }
                .foregroundStyle(playing ? accent : palette.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .faceKey(on: playing, accent: accent)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(enabled ? 1 : 0.4)
            .accessibilityLabel(playing ? "Stop" : "Play")
            .accessibilityHint("Plays the shown bank's sound from the waveform's left edge")
            HStack(spacing: 6) {
                ChopSmallKey(title: "−", width: 45, height: 40, fontSize: 18, spoken: "Zoom Out") { zoomBy(1 / ChopZoom.zoomStep) }
                    .disabled(!zoom.isZoomed)
                ChopSmallKey(title: "+", width: 45, height: 40, fontSize: 18, spoken: "Zoom In") { zoomBy(ChopZoom.zoomStep) }
                    .disabled(zoom.span <= ChopZoom.minSpan(frames: frames) + 1e-12)
            }
            HStack(spacing: 6) {
                Text(zoom.label)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: 45)
                ChopSmallKey(title: "FIT", width: 45, height: 30, spoken: "Show the whole sound", action: fit)
                    .disabled(!zoom.isZoomed)
            }
        }
    }
}

// MARK: Stems

private struct ChopStemsRow: View {
    @EnvironmentObject private var face: FaceState

    var body: some View {
        FacePlate(padding: 10, fit: false) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    FaceTitle("STEMS", size: 16, rule: true)
                    FaceSwitch("chop.stems")
                }
                .frame(width: 92, alignment: .leading)
                ForEach(Array(Chop.stemKeys.enumerated()), id: \.offset) { i, k in
                    FaceDivider()
                    HStack(spacing: 8) {
                        FaceLatch("chop.\(k)On", title: Chop.stemNames[i], width: 96)
                        KitFaceKnob("chop.\(k)", size: 46, label: "")
                    }
                    .opacity(face.on("chop.stems") ? 1 : 0.45)
                }
            }
        }
    }
}

// MARK: Banks

/// BANK 1 … 4, each named by what it plays, and the shown bank's SOURCE.
private struct ChopBankColumn: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @ObservedObject var work: ChopWork

    var body: some View {
        let values = face.model.values
        let shown = Chop.shownBank(values)
        FacePlate(padding: 8, fit: false) {
            VStack(alignment: .leading, spacing: 6) {
                FaceTitle("BANKS  [ ]", size: 13, rule: true)
                ForEach(0..<Chop.bankCount, id: \.self) { b in
                    ChopBankKey(title: "\(b + 1)  \(Chop.sources[Chop.stem(ofBank: b, values).map { $0 + 1 } ?? 0])", on: b == shown) {
                        work.showBank(instance, b)
                    }
                }
                FaceLabel("SOURCE", size: 9.5, secondary: true)
                FaceMenu("chop.b\(shown + 1).source", width: 134) { Chop.sources[min(max($0, 0), Chop.sources.count - 1)] }
                    .frame(height: 26)
            }
        }
    }
}

/// One bank key: lit when it is the bank shown.
private struct ChopBankKey: View {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(on ? accent : palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 26, maxHeight: 26, alignment: .leading)
                .background(StockHybridSurface(fill: palette.control, corner: 6, selected: on, accent: accent))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Bank \(title)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: Pads

private struct ChopPadGrid: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @ObservedObject var work: ChopWork
    let lights: [Float]

    var body: some View {
        let values = face.model.values
        let selected = face.index("chop.pad") - 1
        let bank = Chop.shownBank(values)
        let first = Chop.pads(ofBank: bank).lowerBound
        let overview = work.bankOverview(bank, values)
        FacePlate(padding: 8, fit: false) {
            VStack(spacing: 6) {
                ForEach(0..<4, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(0..<4, id: \.self) { col in
                            let k = (3 - row) * 4 + col          // pad 1 bottom left, like a pad controller
                            let p = first + k
                            ChopPad(number: k + 1, key: ChopKeys.padLetters[k], set: Chop.isSet(values, pad: p), selected: p == selected,
                                    light: k < lights.count ? lights[k] : 0,
                                    hue: work.hue(start: values[Chop.padIndex(p, .start)], end: values[Chop.padIndex(p, .end)], in: overview),
                                    press: { press(p) }, release: { instance.noteOff(Chop.rootNote + p) })
                        }
                    }
                }
            }
        }
    }

    private func press(_ p: Int) {
        if face.index("chop.pad") != p + 1 { face.tap("chop.pad", Double(p + 1)) }
        instance.noteOn(Chop.rootNote + p, velocity: 112)
    }
}

private struct ChopPad: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let number: Int
    /// The typing key that plays it.
    let key: String
    let set: Bool
    let selected: Bool
    let light: Float
    let hue: Float?
    let press: () -> Void
    let release: () -> Void
    @State private var down = false

    var body: some View {
        let tint: Color = hue.map { h in let c = ChopSlicer.rgb(h); return Color(red: c.0, green: c.1, blue: c.2) } ?? accent
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.clear)
                .background(StockHybridSurface(fill: palette.control, corner: 8, selected: down, accent: tint))
            if set {
                RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.22 + 0.6 * Double(light)))
                Rectangle().fill(tint).frame(height: 3).padding(.horizontal, 8).padding(.top, 5)
            }
            Text("\(number)")
                .font(.system(size: 12, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(set ? palette.textPrimary : palette.textDisabled)
                .padding(.leading, 8).padding(.top, 11)
            Text(key)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 8).padding(.bottom, 6)
            if selected {
                RoundedRectangle(cornerRadius: 8).strokeBorder(accent, lineWidth: 2)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { pressStep in
                guard pressGate.admit(pressStep.startLocation) else { return }
                guard !down else { return }
                down = true
                press()
            }
            .onEnded { pressStep in
                guard pressGate.end(pressStep.startLocation) else { return }
                down = false
                release()
            })
        .accessibilityElement()
        .accessibilityLabel("Pad \(number), key \(key)")
        .accessibilityValue(set ? (selected ? "Selected" : "Has a chop") : "Empty")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { press(); release() }
    }
}

/// The selected pad's settings.
private struct ChopPadPanel: View {
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let pad = min(max(face.index("chop.pad") - 1, 0), Chop.padCount - 1)
        FacePlate("BANK \(Chop.bank(ofPad: pad) + 1) · PAD \(pad % Chop.bankSize + 1)", rule: true, titleSize: 16, padding: 10, fit: false) {
            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 6) {
                    KitFaceKnob(Chop.padID(pad, .level), size: 50, label: "LEVEL", top: true).frame(maxWidth: .infinity)
                    KitFaceKnob(Chop.padID(pad, .filter), size: 50, label: "FILTER", caption: "LP · HP", top: true).frame(maxWidth: .infinity)
                    KitFaceKnob(Chop.padID(pad, .attack), size: 50, label: "ATTACK", top: true).frame(maxWidth: .infinity)
                    KitFaceKnob(Chop.padID(pad, .release), size: 50, label: "RELEASE", top: true).frame(maxWidth: .infinity)
                    KitFaceKnob(Chop.padID(pad, .pitch), size: 50, label: "PITCH", top: true, format: .plain(0)).frame(maxWidth: .infinity)
                }
                HStack(spacing: 8) {
                    FaceLatch(Chop.padID(pad, .reverse), title: "REVERSE", width: 92)
                    FaceKeys(Chop.padID(pad, .output), names: ["MAIN", "2", "3", "4", "5"], height: 30, fontSize: 11, lamp: false)
                }
            }
        }
    }
}

// MARK: Chop tools, mode and voice

private struct ChopToolsRow: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @ObservedObject var work: ChopWork

    var body: some View {
        FacePlate(padding: 10, fit: false) {
            HStack(spacing: 12) {
                VStack(spacing: 4) {
                    FaceActionKey(title: "FIND", width: 82) { work.findSamples(instance) }
                    FaceStepper(text: "\(face.index("chop.find"))",
                                back: { face.tap("chop.find", Double(face.index("chop.find") - 1)) },
                                next: { face.tap("chop.find", Double(face.index("chop.find") + 1)) })
                        .frame(height: 28)
                }
                FaceActionKey(title: "RANDOM", width: 96) { work.randomChops(instance) }
                FaceDivider()
                FaceActionKey(title: "SLICER", width: 90) { work.slice(instance) }
                VStack(alignment: .leading, spacing: 3) {
                    FaceKeys("chop.slices", height: 22, fontSize: 10, lamp: false).frame(width: 150)
                    FaceMenu("chop.sliceLen", width: 150) { Chop.sliceLengths[min(max($0, 0), Chop.sliceLengths.count - 1)] }
                        .frame(height: 30)
                }
                ChopSmallKey(title: "CLEAR", width: 56, height: 30) { work.clearPads(instance) }
                FaceDivider()
                VStack(spacing: 4) {
                    FaceKeys("chop.mode", height: 24, fontSize: 10.5).frame(width: 120)
                    FaceStepper(text: "PAD \(face.index("chop.keysPad"))",
                                back: { face.tap("chop.keysPad", Double(face.index("chop.keysPad") - 1)) },
                                next: { face.tap("chop.keysPad", Double(face.index("chop.keysPad") + 1)) })
                        .frame(height: 28)
                        .opacity(face.index("chop.mode") == 1 ? 1 : 0.4)
                }
                VStack(spacing: 4) {
                    FaceKeys("chop.play", height: 24, fontSize: 10, lamp: false).frame(width: 190)
                    FaceLatch("chop.choke", width: 90)
                }
                KitFaceKnob("chop.volume", size: 52, label: "VOLUME", inside: true)
            }
        }
    }
}

// MARK: Outputs

private struct ChopOutputsRow: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.sessionHandle) private var handle
    let instance: KitInstance

    var body: some View {
        let routes = Chop.auxRoutes(face.model.extras)
        FacePlate(padding: 8, fit: false) {
            HStack(spacing: 12) {
                FaceTitle("OUTPUTS", size: 14, rule: true)
                ForEach(0..<Chop.auxOutputs, id: \.self) { k in
                    HStack(spacing: 6) {
                        FaceLabel("OUT \(k + 2)", size: 10)
                        menu(k, current: routes[k])
                    }
                }
            }
        }
    }

    private func name(_ id: String) -> String {
        guard !id.isEmpty else { return "OFF" }
        return handle.session?.project.buses.first { $0.id.uuidString == id }?.name ?? "OFF"
    }

    private func menu(_ k: Int, current: String) -> some View {
        Menu {
            Button { route(k, "") } label: { Text("Off") }
            ForEach(handle.session?.project.buses ?? [], id: \.id) { aux in
                Button { route(k, aux.id.uuidString) } label: {
                    if aux.id.uuidString == current { MenuCheckedLabel(aux.name) } else { Text(aux.name) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(name(current))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .heavy)).foregroundStyle(palette.textPrimary)
            }
            .padding(.horizontal, 8)
            .frame(width: 140, height: 28)
            .stockHybridPlate(palette.control, corner: 7)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Out \(k + 2) to")
        .accessibilityValue(name(current))
    }

    private func route(_ k: Int, _ id: String) {
        instance.model.setMany("Output \(k + 2)") { _, x in
            if id.isEmpty { x.strings.removeValue(forKey: "out\(k + 2)") } else { x.strings["out\(k + 2)"] = id }
        }
    }
}
