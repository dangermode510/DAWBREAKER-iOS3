// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Optional clip auroras
//
// Visual only: reads the clip's existing waveform peaks or played MIDI notes. The audio
// graph, plug-ins, clip editing and cursor handling are unchanged. All work is on the UI
// side; nothing is installed on the realtime audio thread.

struct ClipAuroraSweep {
    let point: CGPoint
    let time: TimeInterval
}

/// One small, fixed envelope per region. Audio uses the clip's cached RMS, MIDI uses the
/// actual unrolled, trimmed notes and velocities. This is made outside the display tick.
enum ClipAuroraEnergy {
    static let bins = 64

    static func make(region: Region, buffer: ClipBuffer?, tempo: Double, sampleRate: Double) -> [Float] {
        var values = [Float](repeating: 0, count: bins)
        guard region.lengthBeats > 0 else { return values }

        if region.kind == .audio, let buffer, buffer.frames > 0 {
            let framesPerBeat = max(1, sampleRate) * 60 / max(1, tempo)
            let span = max(16, Int((region.lengthBeats * framesPerBeat / Double(bins)).rounded()))
            for i in 0..<bins {
                let beat = region.offsetBeats + (Double(i) + 0.5) * region.lengthBeats / Double(bins)
                let frame = Int((beat * framesPerBeat).rounded())
                let index = region.looped ? ((frame % buffer.frames) + buffer.frames) % buffer.frames : frame
                guard index >= 0, index < buffer.frames else { continue }
                let power = max(0, buffer.span(channel: -1, from: index, to: min(buffer.frames, index + span)).rms)
                values[i] = min(1, power.squareRoot() * 1.55)
            }
        } else if region.kind == .midi {
            for note in region.playedNotes() where !note.isMuted {
                let first = max(0, min(bins - 1, Int(floor((note.startBeats - region.startBeats) / region.lengthBeats * Double(bins)))))
                let end = max(first + 1, min(bins, Int(ceil((note.endBeats - region.startBeats) / region.lengthBeats * Double(bins)))))
                let velocity = Float(max(0, min(127, note.velocity))) / 127
                for i in first..<end { values[i] = min(1, values[i] + velocity * 0.32) }
            }
        }
        return values
    }

    @inline(__always) static func at(_ values: [Float], position: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let x = min(0.999999, max(0, position))
        return Double(values[min(values.count - 1, Int(x * Double(values.count)))])
    }
}

/// Fine luminous threads with a few vertical particles, clipped to the region's existing
/// rounded rectangle. The source dynamics change the waves across each clip; the live
/// channel meter adds movement at this clip's playhead. Nothing intercepts pointer/touch.
struct ClipAuroraView: View {
    let region: Region
    let trackID: UUID
    let color: Color
    let silent: Bool
    let buffer: ClipBuffer?
    let tempo: Double
    let sampleRate: Double
    @State private var envelope: [Float] = []
    let fullWidth: CGFloat
    let from: CGFloat
    let sweeps: [ClipAuroraSweep]
    @EnvironmentObject private var clock: DisplayClock

    init(region: Region, trackID: UUID, color: Color, silent: Bool, buffer: ClipBuffer?,
         tempo: Double, sampleRate: Double, fullWidth: CGFloat, from: CGFloat,
         sweeps: [ClipAuroraSweep]) {
        self.region = region
        self.trackID = trackID
        self.color = color
        self.silent = silent
        self.buffer = buffer
        self.tempo = tempo
        self.sampleRate = sampleRate
        self.fullWidth = fullWidth
        self.from = from
        self.sweeps = sweeps
    }

    var body: some View {
        PlayStateReader(clock.state) { state in
            TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !state.playing && sweeps.isEmpty)) { timeline in
                Canvas(opaque: false, rendersAsynchronously: true) { graphics, size in
                    draw(graphics, size: size, now: timeline.date.timeIntervalSinceReferenceDate, playing: state.playing)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { updateEnvelope() }
        .onChange(of: region) { _ in updateEnvelope() }
        .onChange(of: tempo) { _ in updateEnvelope() }
        .onChange(of: sampleRate) { _ in updateEnvelope() }
        .onChange(of: bufferIdentity) { _ in updateEnvelope() }
    }

    private var bufferIdentity: ObjectIdentifier? { buffer.map { ObjectIdentifier($0) } }

    private func updateEnvelope() {
        envelope = ClipAuroraEnergy.make(region: region, buffer: buffer, tempo: tempo, sampleRate: sampleRate)
    }

    private func draw(_ graphics: GraphicsContext, size: CGSize, now: TimeInterval, playing: Bool) {
        guard size.width > 2, size.height > 12 else { return }
        let beat = clock.transport.positionBeats
        let active = playing && beat >= region.startBeats && beat < region.endBeats && !silent
        let at = min(1, max(0, (beat - region.startBeats) / max(0.001, region.lengthBeats)))
        let sound = active ? ClipAuroraEnergy.at(envelope, position: at) : 0
        // The track's actual level adds life to the source-specific amplitude, without a
        // new engine meter or a per-clip realtime processing pass.
        let db = active ? clock.meter(trackID).vuDecibels : -90
        let signal = active ? max(sound, min(1, max(0, (db + 55) / 55))) : 0
        let phase = active ? now * (1.35 + signal * 1.8) : 0
        let latest = sweeps.last?.point
        let width = max(1, fullWidth)

        graphics.drawLayer { layer in
            // The notes/waveform are underneath, not replaced. Brushing a hole in this
            // backing reveals them, while keeping the existing clip title and grabbers.
            layer.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.black.opacity(0.93)))

            let strands = 14
            let segments = 44
            for strand in 0..<strands {
                let strandFraction = Double(strand) / Double(strands - 1)
                var thread = Path()
                for k in 0...segments {
                    let x = size.width * CGFloat(k) / CGFloat(segments)
                    let u = min(1, max(0, Double((x + from) / width)))
                    let source = ClipAuroraEnergy.at(envelope, position: u)
                    let swell = 0.7 + source * 0.75 + signal * 0.38
                    let a = (u * 3.7 + strandFraction * 0.4) * Double.pi * 2
                    let ripple = sin(a + phase * 0.8) * 0.56 + sin(a * 0.48 - phase * 0.52) * 0.44
                    let ribbon = (strandFraction - 0.5) * (0.15 + 0.10 * source)
                    var y = size.height * CGFloat(0.52 + ribbon + ripple * 0.19 * swell)
                    if let latest {
                        let dx = Double(x - latest.x)
                        let influence = exp(-(dx * dx) / (2 * 42 * 42))
                        y += CGFloat(influence * sin(strandFraction * 12 + now * 4) * 5)
                    }
                    let point = CGPoint(x: x, y: min(size.height - 1, max(1, y)))
                    if k == 0 { thread.move(to: point) } else { thread.addLine(to: point) }
                }
                let bright = strand % 5 == 0
                layer.stroke(thread,
                             with: .color((bright ? Color.white : color).opacity(bright ? 0.38 : 0.25 + 0.20 * signal)),
                             style: StrokeStyle(lineWidth: bright ? 0.65 : 0.9, lineCap: .round, lineJoin: .round))
            }

            // Sparse fine vertical fibers: stronger over a louder part of this clip.
            for i in 0..<28 {
                let x = (CGFloat(i) + 0.5) * size.width / 28
                let u = min(1, max(0, Double((x + from) / width)))
                let level = ClipAuroraEnergy.at(envelope, position: u)
                guard level > 0.035 else { continue }
                let tip = CGFloat(0.22 * level + 0.08 * signal) * size.height
                var ray = Path()
                ray.move(to: CGPoint(x: x, y: size.height * 0.52 - tip * 0.35))
                ray.addLine(to: CGPoint(x: x, y: size.height * 0.52 + tip))
                layer.stroke(ray, with: .color(color.opacity(0.12 + level * 0.16)), lineWidth: 0.55)
            }

            // Destination-out operates only on this overlay layer. The clip's notes and
            // waveform remain untouched below it; a sweeping cursor clears a soft trail.
            layer.blendMode = .destinationOut
            for sweep in sweeps {
                let age = max(0, now - sweep.time)
                let opacity = max(0, 1 - age / 1.8)
                guard opacity > 0 else { continue }
                let radius: CGFloat = 40
                let glow = Path(ellipseIn: CGRect(x: sweep.point.x - radius, y: sweep.point.y - radius,
                                                   width: radius * 2, height: radius * 2))
                layer.fill(glow, with: .radialGradient(
                    Gradient(colors: [.white.opacity(opacity), .white.opacity(opacity * 0.85), .clear]),
                    center: sweep.point, startRadius: 4, endRadius: radius))
            }
        }
    }
}
