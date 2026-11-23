// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Optional clip auroras
//
// Visual only: reads the clip's existing waveform peaks or played MIDI notes. The audio
// graph, plug-ins, clip editing and cursor handling are unchanged. All work is on the UI
// side; nothing is installed on the realtime audio thread.

/// A cursor sweep stores the direction and speed of the pointer, so the luminous
/// ribbons move *away* from its path rather than only changing opacity.
struct ClipAuroraSweep {
    let point: CGPoint
    let time: TimeInterval
    let velocity: CGSize

    init(point: CGPoint, time: TimeInterval, velocity: CGSize = .zero) {
        self.point = point
        self.time = time
        self.velocity = velocity
    }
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

/// Cursor response is pure geometry: no particles, timers, audio-thread work or
/// additional input recognizers. These also give the self-test deterministic rules.
enum ClipAuroraMotion {
    static let trailSeconds: TimeInterval = 1.2

    @inline(__always) static func speed(_ velocity: CGSize) -> CGFloat {
        min(1, (velocity.width * velocity.width + velocity.height * velocity.height).squareRoot() / 460)
    }

    @inline(__always) static func influence(distance: CGFloat, radius: CGFloat) -> CGFloat {
        let t = max(0, 1 - abs(distance) / max(1, radius))
        return t * t * (3 - 2 * t)
    }

    @inline(__always) static func life(age: TimeInterval) -> CGFloat {
        CGFloat(max(0, 1 - max(0, age) / trailSeconds))
    }
}

/// An airy, *filled* aurora sheet. No thin strands, particles or black backing:
/// the clip's existing waveform / MIDI notes remain visible under broad light ribbons.
/// Source-specific audio RMS or note velocity shapes the sheets; only the active clip's
/// live level gives them extra movement. Cursor impulses push and separate the sheets,
/// leaving a short clear trail through the ribbons (not through the clip underneath).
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
            // At rest the ribbons are still. Pointer movement gets a faster visual
            // cadence while it is happening; ordinary playback uses the lighter cadence.
            TimelineView(.animation(minimumInterval: sweeps.isEmpty ? 1.0 / 30.0 : 1.0 / 60.0,
                                    paused: (!state.playing || silent) && sweeps.isEmpty)) { timeline in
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

    /// A ribbon has width; all layers fill these broad bands instead of stroking thin paths.
    private struct Ribbon {
        var middle: [CGFloat] = []
        var halfWidth: [CGFloat] = []
        let step: CGFloat

        func path(expansion: CGFloat) -> Path {
            var p = Path()
            for i in middle.indices {
                let point = CGPoint(x: CGFloat(i) * step,
                                    y: middle[i] - halfWidth[i] * expansion)
                if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
            }
            for i in middle.indices.reversed() {
                p.addLine(to: CGPoint(x: CGFloat(i) * step,
                                      y: middle[i] + halfWidth[i] * expansion))
            }
            p.closeSubpath()
            return p
        }
    }

    private struct Impulse {
        let point: CGPoint
        let life: CGFloat
        let speed: CGFloat
        let up: CGFloat
        let radius: CGFloat
    }

    private func draw(_ graphics: GraphicsContext, size: CGSize, now: TimeInterval, playing: Bool) {
        guard size.width > 2, size.height > 12 else { return }
        let beat = clock.transport.positionBeats
        let active = playing && beat >= region.startBeats && beat < region.endBeats && !silent
        let position = min(1, max(0, (beat - region.startBeats) / max(0.001, region.lengthBeats)))
        let source = active ? ClipAuroraEnergy.at(envelope, position: position) : 0
        let db = active ? clock.meter(trackID).vuDecibels : -90
        let meter = active ? min(1, max(0, (db + 55) / 55)) : 0
        let signal = max(source, meter)
        let phase = active ? now * (2.2 + signal * 3.2) : 0
        let h = size.height
        let width = max(1, fullWidth)
        // Limited work per clip/frame: three bands, <= 72 samples each and only the
        // six latest cursor impulses. No view-wide blur, particle simulation or DSP.
        let count = max(24, min(72, Int(size.width / 7)))
        let step = size.width / CGFloat(count)
        let impulses: [Impulse] = sweeps.suffix(6).compactMap { sweep in
            let life = ClipAuroraMotion.life(age: now - sweep.time)
            guard life > 0 else { return nil }
            let speed = ClipAuroraMotion.speed(sweep.velocity)
            let vertical = max(-1, min(1, sweep.velocity.height / 480))
            return Impulse(point: sweep.point, life: life, speed: speed,
                           up: vertical, radius: 38 + speed * 38)
        }

        var bands: [Ribbon] = []
        for band in 0..<3 {
            var ribbon = Ribbon(step: step)
            for k in 0...count {
                let x = CGFloat(k) * step
                let u = min(1, max(0, Double((x + from) / width)))
                let energy = CGFloat(ClipAuroraEnergy.at(envelope, position: u))
                let live = CGFloat(signal)
                let a = u * Double.pi * 3.6 + phase * 0.72 + Double(band) * 0.28
                let b = u * Double.pi * 1.7 - phase * 0.36 + Double(band) * 0.62
                let wave = CGFloat(sin(a) * 0.64 + sin(b) * 0.36)
                let offset = CGFloat(band - 1) * 0.075
                let amount = h * (0.11 + energy * 0.10 + live * 0.09)
                var y = h * (0.50 + offset) + wave * amount

                for impulse in impulses {
                    let weight = ClipAuroraMotion.influence(distance: x - impulse.point.x, radius: impulse.radius) * impulse.life
                    if weight == 0 { continue }
                    // Physically part the broad sheets above / below the passing
                    // pointer, with the strength determined by cursor velocity.
                    let away: CGFloat = y >= impulse.point.y ? 1 : -1
                    y += away * h * (0.10 + 0.19 * impulse.speed) * weight
                    y += h * 0.075 * impulse.up * weight
                }

                ribbon.middle.append(y)
                ribbon.halfWidth.append(h * (0.070 + 0.040 * energy + 0.030 * live)
                                        * (band == 1 ? 1.18 : 1))
            }
            bands.append(ribbon)
        }

        graphics.drawLayer { surface in
            // A soft GPU glow for the whole set, rather than shadowing every strand.
            // Blurring is restricted to this single bounded layer.
            surface.drawLayer { glow in
                glow.addFilter(.blur(radius: 3.5))
                for band in bands {
                    glow.fill(band.path(expansion: 2.0),
                              with: .color(color.opacity(0.25 + signal * 0.15)))
                }
            }
            for (i, band) in bands.enumerated() {
                // Broad translucent light sheets with luminous centers and feathery
                // transparent borders; the original clip art remains readable.
                let body = band.path(expansion: 1)
                let peak = band.path(expansion: 0.40)
                let startY = h * (0.15 + CGFloat(i) * 0.035)
                let endY = h * (0.87 + CGFloat(i) * 0.020)
                let light = Gradient(stops: [
                    .init(color: color.opacity(0.08), location: 0),
                    .init(color: color.opacity(0.44 + signal * 0.20), location: 0.35),
                    .init(color: color.opacity(0.54 + signal * 0.25), location: 0.62),
                    .init(color: color.opacity(0.06), location: 1)
                ])
                surface.fill(body, with: .linearGradient(light,
                    startPoint: CGPoint(x: 0, y: startY), endPoint: CGPoint(x: 0, y: endY)))
                surface.fill(peak, with: .color(Color.white.opacity(0.11 + signal * 0.16)))
            }

            // Clear only the generated ribbons along the moving cursor's track.
            // This never erases the waveform, MIDI notes or original clip color.
            surface.blendMode = .destinationOut
            for impulse in impulses {
                let radius = 15 + impulse.speed * 20
                let hole = Path(ellipseIn: CGRect(x: impulse.point.x - radius,
                                                   y: impulse.point.y - radius,
                                                   width: radius * 2, height: radius * 2))
                surface.fill(hole, with: .radialGradient(
                    Gradient(colors: [
                        Color.white.opacity(Double(impulse.life) * 0.85),
                        Color.white.opacity(Double(impulse.life) * 0.60),
                        .clear
                    ]),
                    center: impulse.point, startRadius: 3, endRadius: radius))
            }
        }
    }
}
