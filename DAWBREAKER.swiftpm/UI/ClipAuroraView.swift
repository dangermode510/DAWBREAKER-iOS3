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
    // The note reveal stays attached to the actual pointer, never to its trail.
    // A cursor-disturbed patch of smoke is slightly larger than the reveal itself.
    static let revealRadius: CGFloat = 13
    static let pushRadius: CGFloat = 24
    static let trailSeconds: TimeInterval = 0.7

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

    @inline(__always) static func displacement(dx: CGFloat, dy: CGFloat,
                                                radius: CGFloat, speed: CGFloat) -> CGFloat {
        influence(distance: dx, radius: radius) *
            influence(distance: dy, radius: radius) * (2.5 + 5.5 * speed)
    }
}

/// An optional, *volumetric-looking* light-smoke overlay. There are NO outline strokes,
/// strand paths, dust particles or opaque background layers: luminous fog is made from
/// wide, feathered shapes and overlapping radial density fields. Its input is only
/// existing clip audio/MIDI analysis and the track's existing meter.
///
/// The MIDI notes underneath are separately masked by the true pointer location in
/// RegionView. This cloud can never disclose note data by itself.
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
    let pointer: CGPoint?
    let sweeps: [ClipAuroraSweep]
    @EnvironmentObject private var clock: DisplayClock

    init(region: Region, trackID: UUID, color: Color, silent: Bool, buffer: ClipBuffer?,
         tempo: Double, sampleRate: Double, fullWidth: CGFloat, from: CGFloat,
         pointer: CGPoint?, sweeps: [ClipAuroraSweep]) {
        self.region = region
        self.trackID = trackID
        self.color = color
        self.silent = silent
        self.buffer = buffer
        self.tempo = tempo
        self.sampleRate = sampleRate
        self.fullWidth = fullWidth
        self.from = from
        self.pointer = pointer
        self.sweeps = sweeps
    }

    var body: some View {
        PlayStateReader(clock.state) { state in
            TimelineView(.animation(
                minimumInterval: pointer != nil ? 1.0 / 60 : 1.0 / 30,
                paused: (!state.playing || silent) && pointer == nil && sweeps.isEmpty
            )) { timeline in
                Canvas(opaque: false, rendersAsynchronously: true) { context, size in
                    draw(context, size: size, at: timeline.date.timeIntervalSinceReferenceDate,
                         playing: state.playing)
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

    private var bufferIdentity: ObjectIdentifier? {
        buffer.map { ObjectIdentifier($0) }
    }

    private func updateEnvelope() {
        envelope = ClipAuroraEnergy.make(region: region, buffer: buffer, tempo: tempo,
                                         sampleRate: sampleRate)
    }

    /// The outer veil stays one connected, flowing volume, not a stack of waves.
    /// Soft edges dissolve into the clip face; it is never a black mask.
    private func veil(size: CGSize, phase: Double, energy: CGFloat, wake: [Wake]) -> Path {
        let steps = max(20, min(56, Int(size.width / 10)))
        let strideX = size.width / CGFloat(steps)
        var high: [CGPoint] = []
        var low: [CGPoint] = []
        high.reserveCapacity(steps + 1)
        low.reserveCapacity(steps + 1)
        for i in 0...steps {
            let x = CGFloat(i) * strideX
            let u = Double((x + from) / max(1, fullWidth))
            let locally = CGFloat(ClipAuroraEnergy.at(envelope, position: u))
            let flow = CGFloat(sin(u * 9.2 + phase * 0.54) * 0.7 +
                               sin(u * 5.7 - phase * 0.36) * 0.3)
            var y = size.height * 0.50 + flow * size.height *
                (0.065 + 0.075 * locally + 0.04 * energy)
            var depth = size.height * (0.25 + 0.035 * locally + 0.045 * energy)
            for w in wake {
                let d = ClipAuroraMotion.displacement(dx: x - w.point.x, dy: y - w.point.y,
                                                       radius: w.radius, speed: w.speed) * w.life
                y += (y < w.point.y ? -1 : 1) * d
                depth -= d * 0.35
            }
            high.append(CGPoint(x: x, y: y - depth))
            low.append(CGPoint(x: x, y: y + depth))
        }
        var p = Path()
        for (i, point) in high.enumerated() {
            if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
        }
        for point in low.reversed() { p.addLine(to: point) }
        p.closeSubpath()
        return p
    }

    private struct Wake {
        let point: CGPoint
        let life: CGFloat
        let speed: CGFloat
        let radius: CGFloat
        let direction: CGSize
    }

    private func draw(_ graphics: GraphicsContext, size: CGSize,
                      at now: TimeInterval, playing: Bool) {
        guard size.width > 2, size.height > 12 else { return }
        let beat = clock.transport.positionBeats
        let active = playing && !silent &&
            beat >= region.startBeats && beat < region.endBeats
        let position = min(1, max(0, (beat - region.startBeats) /
                                   max(0.001, region.lengthBeats)))
        let clipLevel = active ? ClipAuroraEnergy.at(envelope, position: position) : 0
        let db = active ? clock.meter(trackID).vuDecibels : -90
        let trackLevel = active ? min(1, max(0, (db + 55) / 55)) : 0
        let level = CGFloat(max(clipLevel, trackLevel))
        // Flow is anchored to clip coordinates. Sound controls movement, brightness and
        // thickness, while silence gives a calm, still colored cloud.
        let phase = active ? now * (0.8 + Double(level) * 2.8) : 0
        let wake: [Wake] = sweeps.suffix(5).compactMap { sweep in
            let life = ClipAuroraMotion.life(age: now - sweep.time)
            guard life > 0 else { return nil }
            let speed = ClipAuroraMotion.speed(sweep.velocity)
            return Wake(point: sweep.point, life: life, speed: speed,
                        radius: ClipAuroraMotion.pushRadius,
                        direction: sweep.velocity)
        }

        let fog = veil(size: size, phase: phase, energy: level, wake: wake)
        graphics.drawLayer { surface in
            // A single soft-edged outer volume: no dark backing behind the smoke.
            surface.drawLayer { glow in
                glow.addFilter(.blur(radius: 7))
                glow.fill(fog, with: .color(color.opacity(0.42 + Double(level) * 0.12)))
            }

            // The center of the cloud has depth, without any line strokes. The
            // three wide levels of the gradient make it feel luminous and airy.
            let middle = Gradient(stops: [
                .init(color: color.opacity(0.06), location: 0),
                .init(color: color.opacity(0.26), location: 0.16),
                .init(color: color.opacity(0.62 + Double(level) * 0.13), location: 0.44),
                .init(color: color.opacity(0.70 + Double(level) * 0.12), location: 0.56),
                .init(color: color.opacity(0.29), location: 0.82),
                .init(color: color.opacity(0.05), location: 1)
            ])
            surface.fill(fog, with: .linearGradient(
                middle, startPoint: CGPoint(x: 0, y: size.height * 0.14),
                endPoint: CGPoint(x: 0, y: size.height * 0.86)))

            // Broad luminous smoke billows. Each is a stretched Gaussian-like
            // light volume, NOT a particle or strand. Overlapping fields blend
            // into one continuous cloud. Cap the draw count for large sessions.
            let billows = max(4, min(9, Int(size.width / 58)))
            let spacing = size.width / CGFloat(billows - 1)
            for i in 0..<billows {
                let x = CGFloat(i) * spacing
                let u = Double((x + from) / max(1, fullWidth))
                let source = CGFloat(ClipAuroraEnergy.at(envelope, position: u))
                let swelling = CGFloat(sin(u * 10.4 - phase * 0.75 +
                                            Double(i % 3) * 0.35))
                let drifting = CGFloat(sin(u * 6.2 + phase * 0.42))
                var center = CGPoint(
                    x: x,
                    y: size.height * (0.50 + 0.11 * drifting + 0.055 * swelling)
                )
                let baseRadius = max(spacing * 1.55, size.height * 0.52)
                for w in wake {
                    let dx = center.x - w.point.x
                    let dy = center.y - w.point.y
                    let push = ClipAuroraMotion.displacement(
                        dx: dx, dy: dy, radius: w.radius, speed: w.speed) * w.life
                    if push > 0 {
                        // A local, vortex-like curl caused by the pointer.
                        center.x += (dx < 0 ? -1 : 1) * push * 0.40
                        center.y += (dy < 0 ? -1 : 1) * push
                        center.y += max(-1, min(1, w.direction.height / 460)) *
                            push * 0.24
                    }
                }

                let radiusX = baseRadius * (0.78 + 0.16 * source + 0.14 * level)
                let radiusY = size.height * (0.24 + 0.055 * source + 0.05 * level)
                // Transform a round radial falloff into a wide oval *before*
                // evaluating the gradient. The smoke fades to zero at ALL its
                // edges, avoiding the hard oval borders of a clipped circle.
                var puff = surface
                puff.translateBy(x: center.x, y: center.y)
                puff.scaleBy(x: radiusX, y: radiusY)
                puff.fill(Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2)),
                          with: .radialGradient(
                              Gradient(stops: [
                                  .init(color: Color.white.opacity(0.12 + Double(level) * 0.08), location: 0),
                                  .init(color: color.opacity(0.28 + Double(source) * 0.17), location: 0.25),
                                  .init(color: color.opacity(0.18), location: 0.55),
                                  .init(color: .clear, location: 1)
                              ]),
                              center: .zero, startRadius: 0, endRadius: 1))
            }

            // Only the smoke is pushed aside here. The MIDI notes themselves
            // are NEVER drawn unless the live pointer-only reveal is present.
            if let pointer {
                surface.blendMode = .destinationOut
                let radius = ClipAuroraMotion.revealRadius
                surface.fill(Path(ellipseIn: CGRect(
                    x: pointer.x - radius, y: pointer.y - radius,
                    width: radius * 2, height: radius * 2)),
                    with: .radialGradient(
                        Gradient(colors: [.white, .white.opacity(0.82), .clear]),
                        center: pointer, startRadius: radius * 0.24,
                        endRadius: radius))
            }
        }
    }
}

/// Deliberately a single live-pointer aperture, not a history of translucent
/// trails. A MIDI clip with no pointer renders NO MIDI-note layer at all.
struct ClipAuroraRevealMask: View {
    let pointer: CGPoint

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: true) { context, _ in
            let radius = ClipAuroraMotion.revealRadius
            context.fill(Path(ellipseIn: CGRect(
                x: pointer.x - radius, y: pointer.y - radius,
                width: radius * 2, height: radius * 2)),
                with: .radialGradient(
                    Gradient(colors: [.white, .white.opacity(0.88), .clear]),
                    center: pointer, startRadius: radius * 0.18,
                    endRadius: radius))
        }
        .allowsHitTesting(false)
    }
}
