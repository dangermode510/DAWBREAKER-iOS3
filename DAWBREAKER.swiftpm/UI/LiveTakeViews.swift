// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The take being recorded, drawn while it comes in (Model/LiveTake.swift)
//
// Tracks area: on each track a take records onto, the clip grows from where the take starts —
// audio with its waveform as the sound arrives, MIDI to the playhead with every held key as a
// note growing with it. Mixer: an armed audio track's clip tile shows the take's waveform.
// Piano roll: the held keys of the track recording appear as notes as they are played.
// Each view watches only `Session.liveTake` (and, for the MIDI parts, the song position while
// there is something to grow), so a take redraws these few views and nothing else.

/// The growing clip on one lane (drawn over the lane's clips, takes no touches).
struct LiveTakeLane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.displayScale) private var displayScale
    let track: Track
    let startBeat: Double
    let pointsPerBeat: Double
    let width: CGFloat
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    var body: some View { Watching(session.liveTake) { live } }

    @ViewBuilder private var live: some View {
        let box = session.liveTake
        if track.kind == .audio, box.wave.active, box.audioTracks.contains(track.id) {
            audioClip(box.wave, tempo: session.project.tempo)
        } else if track.kind == .midi, box.midiTrack == track.id {
            let region = session.recordRegionID.flatMap { session.project.track(track.id)?.region($0) }
            let tint = (AppSettings.shared.regionColor == .asTrackColor ? track.color : (region?.color ?? track.color)).color
            TransportReader(clock.position) { t in
                midiClip(start: box.midiStart, head: t.positionBeats, held: box.held, region: region, noteColor: tint.lighter(0.55))
            }
        }
    }

    private func x(_ beat: Double) -> CGFloat { CGFloat((beat - startBeat) * pointsPerBeat) }

    /// The red recording clip from `a` to `b` (lane x), cut to the lane, with its label.
    private func band(_ ctx: inout GraphicsContext, from a: CGFloat, to b: CGFloat, height h: CGFloat, fill: Double) {
        let lo = max(-4, a), hi = min(width + 4, max(b, a + 2))
        guard hi > lo else { return }
        let r = CGRect(x: lo, y: 0.5, width: hi - lo, height: h - 1)
        let shape = Path(roundedRect: r, cornerRadius: min(RegionView.cornerRadius, r.width / 4))
        ctx.fill(shape, with: .color(Analog.recordRed.opacity(fill)))
        ctx.stroke(shape, with: .color(Analog.recordRed), lineWidth: 1.5)
        ctx.draw(Text("● REC").font(.system(size: 10, weight: .bold)).foregroundColor(.white),
                 at: CGPoint(x: max(a, 0) + 4, y: 2), anchor: .topLeading)
    }

    private func audioClip(_ wave: LiveTakeWave, tempo: Double) -> some View {
        let x0 = x(wave.startBeat(tempo: tempo)), x1 = x0 + CGFloat(wave.lengthBeats(tempo: tempo) * pointsPerBeat)
        return ZStack {
            Canvas { ctx, size in
                guard x1 >= 0, x0 <= size.width else { return }
                band(&ctx, from: x0, to: x1, height: size.height, fill: 0.55)
            }
            // The waveform under the label, like a finished clip's (RegionWaveformView), drawn by
            // the GPU (Graphics/MetalCanvas.swift): it grows every frame while the take records.
            MetalDrawing { size in liveWave(wave, tempo: tempo, from: x0, to: x1, size: size) }
        }
        .frame(width: width)
    }

    private func liveWave(_ wave: LiveTakeWave, tempo: Double, from x0: CGFloat, to x1: CGFloat, size: CGSize) -> DrawList<Color> {
        var list = DrawList<Color>()
        guard x1 >= 0, x0 <= size.width else { return list }
        let top: CGFloat = 12, h = size.height - top
        guard h > 4, wave.frames > 0 else { return list }
        let channels = LiveTakeLanes.channels(input: track.audioInput, stereo: wave.stereo, height: Double(h),
                                              splitHeight: Double(RegionWaveformView.splitHeight))
        let laneH = h / CGFloat(channels.count)
        let framesPerPoint = wave.sampleRate * 60 / max(tempo, 1) / pointsPerBeat
        // One column per device pixel, like the finished clip (2026-11-14: full detail while
        // it records), heights through the same detail curve, clip marks at the edges.
        let px = 1 / max(displayScale, 1)
        let from = max(0, x0), to = min(size.width, x1)
        let n = Int(((to - from) / px).rounded(.up))
        guard n > 0 else { return list }
        let mark = max(px * 2, 1.5)
        var path = DrawLayer(Color.white.opacity(0.92)), centre = DrawLayer(Color.white.opacity(0.35)), clips = DrawLayer(WaveformPainter.clipRed)
        path.rects.reserveCapacity(n * channels.count)
        for (i, ch) in channels.enumerated() {
            let mid = top + laneH * (CGFloat(i) + 0.5), half = laneH / 2 - 1
            centre.rects.append(CGRect(x: from, y: mid - px / 2, width: to - from, height: px))
            for c in 0..<n {
                let cx = from + CGFloat(c) * px
                let a = Int((Double(cx - x0) * framesPerPoint).rounded(.down))
                let b = max(a + 1, Int((Double(cx + px - x0) * framesPerPoint).rounded(.down)))
                let s = wave.column(channel: ch, from: a, to: b)
                guard !s.isEmpty else { continue }
                let yTop = mid - min(half, max(-half, CGFloat(WaveLayout.display(s.hi)) * half))
                let yBot = mid - min(half, max(-half, CGFloat(WaveLayout.display(s.lo)) * half))
                path.rects.append(CGRect(x: cx, y: min(yTop, yBot), width: px, height: max(px, abs(yBot - yTop))))
                if max(s.hi, -s.lo) >= WaveLayout.clipLevel {
                    clips.rects.append(CGRect(x: cx, y: mid - half, width: px, height: mark))
                    clips.rects.append(CGRect(x: cx, y: mid + half - mark, width: px, height: mark))
                }
            }
        }
        list.add(centre)
        list.add(path)
        list.add(clips)
        return list
    }

    /// The MIDI clip from its first bar to the playhead, and the held keys growing with it, on
    /// the rows the clip's written notes use (Model/LiveTake.swift › LiveMidiTake.pitchRange).
    private func midiClip(start: Double, head: Double, held: [LiveHeldNote], region: Region?, noteColor: Color) -> some View {
        Canvas { ctx, size in
            guard head > start else { return }      // the count-in: nothing recorded yet
            band(&ctx, from: x(start), to: x(head), height: size.height, fill: 0.22)
            guard !held.isEmpty else { return }
            let pitches = held.map(\.pitch) + (region?.playbackNotes.map(\.pitch) ?? [])
            guard let range = LiveMidiTake.pitchRange(pitches) else { return }
            let rowH = (size.height - 14) / CGFloat(range.hi - range.lo)
            var notes = Path()
            for n in held {
                let a = x(n.startBeat), b = x(LiveMidiTake.heldEnd(start: n.startBeat, head: head))
                guard b >= 0, a <= size.width else { continue }
                notes.addRect(CGRect(x: a, y: 12 + CGFloat(range.hi - 1 - n.pitch) * rowH, width: max(1, b - a), height: max(1, rowH - 1)))
            }
            ctx.fill(notes, with: .color(noteColor))
        }
        .frame(width: width)
    }
}

/// An armed audio track's mixer clip tile while a take records: the take's waveform, the whole
/// take across the tile.
struct LiveTakeTile: View {
    let trackID: UUID
    let tint: Color
    @SessionRef private var session: Session

    var body: some View { Watching(session.liveTake) { tile } }

    @ViewBuilder private var tile: some View {
        let wave = session.liveTake.wave
        if wave.active, session.liveTake.audioTracks.contains(trackID), wave.frames > 0 {
            Canvas { ctx, size in
                ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 2), with: .color(Hardware.shade(0.88)))
                let inner = size.width - 6, mid = size.height / 2
                let cols = max(1, Int(inner))
                var path = Path()
                for c in 0..<cols {
                    let a = wave.frames * c / cols, b = max(a + 1, wave.frames * (c + 1) / cols)
                    let s = wave.column(channel: -1, from: a, to: b)
                    guard !s.isEmpty else { continue }
                    let pk = CGFloat(min(1, max(abs(s.lo), abs(s.hi))))
                    let h = pk * (size.height - 6) * 0.48
                    path.addRect(CGRect(x: 3 + CGFloat(c), y: mid - h, width: 1, height: max(1, h * 2)))
                }
                ctx.fill(path, with: .color(tint))
                ctx.stroke(Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 2),
                           with: .color(Analog.recordRed), lineWidth: 1)
            }
            .allowsHitTesting(false)
        }
    }
}

/// The piano roll: the keys held down on the track recording, as notes growing with the playhead
/// (written into the clip when each key comes up). Velocity colours like every roll note.
struct LiveRollNotes: View {
    let trackID: UUID
    let scrollBeats: Double
    let scrollRows: Double
    let ppb: Double
    let rowH: Double
    let rulerHeight: CGFloat
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    var body: some View { Watching(session.liveTake) { live } }

    @ViewBuilder private var live: some View {
        let box = session.liveTake
        if box.midiTrack == trackID, !box.held.isEmpty {
            let held = box.held
            TransportReader(clock.position) { t in
                Canvas { ctx, size in
                    for n in held {
                        let a = CGFloat((n.startBeat - scrollBeats) * ppb)
                        let b = CGFloat((LiveMidiTake.heldEnd(start: n.startBeat, head: t.positionBeats) - scrollBeats) * ppb)
                        let r = CGRect(x: a, y: CGFloat((scrollRows - Double(n.pitch)) * rowH) + rulerHeight + 1,
                                       width: max(3, b - a - 1), height: CGFloat(rowH) - 2)
                        guard r.maxX >= 0, r.minX <= size.width, r.maxY >= rulerHeight, r.minY <= size.height else { continue }
                        let shape = Path(roundedRect: r, cornerRadius: 2)
                        ctx.fill(shape, with: .color(VelocityPaint.note(n.velocity)))
                        ctx.stroke(shape, with: .color(.black.opacity(0.6)), lineWidth: 0.8)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}
