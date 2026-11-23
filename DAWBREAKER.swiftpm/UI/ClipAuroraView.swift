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
    // Cursor-sized reveal, not a wide brush. A short after-image settles like mist.
    static let revealRadius: CGFloat = 16
    static let pushRadius: CGFloat = 24
    static let trailSeconds: TimeInterval = 0.65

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

    /// The center of the displacement stays under the pointer. A small directional
    /// water-like wake follows its speed, without moving other parts of the clip.
    @inline(__always) static func displacement(dx: CGFloat, dy: CGFloat, radius: CGFloat, speed: CGFloat) -> CGFloat {
        influence(distance: dx, radius: radius) * influence(distance: dy, radius: radius)
            * (2.5 + 5.5 * speed)
    }
}

/// Thick, layered clouds of colored light, like water in slow motion. The existing
/// audio engine and clip gestures are unaffected. MIDI notes are intentionally drawn
/// separately through a cursor-sized reveal mask, never unmasked under this cloud.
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

    /// Wide soft-sided fog volumes rather than hairline threads or particles.
    private struct Cloud {
        var top: [CGPoint] = []
        var bottom: [CGPoint] = []

        func outline() -> Path {
            var shape = Path()
            for (index, point) in top.enumerated() {
                if index == 0 { shape.move(to: point) } else { shape.addLine(to: point) }
            }
            for point in bottom.reversed() { shape.addLine(to: point) }
            shape.closeSubpath()
            return shape
        }
    }

    private struct Wake {
        let point: CGPoint
        let life: CGFloat
        let speed: CGFloat
        let radius: CGFloat
        let velocity: CGSize
    }

    private func draw(_ graphics: GraphicsContext, size: CGSize, now: TimeInterval, playing: Bool) {
        guard size.width > 2, size.height > 12 else { return }
        let beat = clock.transport.positionBeats
        let active = playing && beat >= region.startBeats && beat < region.endBeats && !silent
        let position = min(1, max(0, (beat - region.startBeats) / max(0.001, region.lengthBeats)))
        let source = active ? ClipAuroraEnergy.at(envelope, position: position) : 0
        let db = active ? clock.meter(trackID).vuDecibels : -90
        let meter = active ? min(1, max(0, (db + 55) / 55)) : 0
        let loudness = max(source, meter)
        let h = size.height
        let phase = active ? now * (1.2 + loudness * 2.6) : 0
        let width = max(1, fullWidth)
        // Keep this UI-only effect bounded when many clips are visible.
        let count = max(24, min(64, Int(size.width / 8)))
        let step = size.width / CGFloat(count)
        let wakes: [Wake] = sweeps.suffix(4).compactMap { sweep in
            let life = ClipAuroraMotion.life(age: now - sweep.time)
            guard life > 0 else { return nil }
            let speed = ClipAuroraMotion.speed(sweep.velocity)
            return Wake(point: sweep.point, life: life, speed: speed,
                        radius: ClipAuroraMotion.pushRadius + speed * 2,
                        velocity: sweep.velocity)
        }

        var clouds: [Cloud] = []
        for layer in 0..<3 {
            var cloud = Cloud()
            for index in 0...count {
                let x = CGFloat(index) * step
                let u = min(1, max(0, Double((x + from) / width)))
                let energy = CGFloat(ClipAuroraEnergy.at(envelope, position: u))
                let audio = CGFloat(loudness)
                let offset = CGFloat(layer - 1) * h * 0.065
                // Slower, rounded motion like illuminated smoke suspended in water.
                let slow = CGFloat(sin(u * 11.5 + phase * 0.53 + Double(layer) * 0.6))
                let curl = CGFloat(sin(u * 19.0 - phase * 0.38 + Double(layer) * 1.2))
                let wave = slow * 0.75 + curl * 0.25
                let turbulence = h * (0.030 + energy * 0.065 + audio * 0.070)
                var middle = h * 0.50 + offset + wave * turbulence
                var thick = h * (0.185 + energy * 0.040 + audio * 0.035)
                thick *= 0.88 + 0.12 * CGFloat(cos(u * 8 + Double(layer)))

                for wake in wakes {
                    let dx = x - wake.point.x
                    let dy = middle - wake.point.y
                    let motion = ClipAuroraMotion.displacement(dx: dx, dy: dy, radius: wake.radius, speed: wake.speed) * wake.life
                    if motion <= 0 { continue }
                    // Small cursor-sized vortex: squeeze open the mist and push the
                    // nearby fluid aside. The rest of the clip stays undisturbed.
                    let away: CGFloat = middle >= wake.point.y ? 1 : -1
                    middle += away * motion
                    middle += CGFloat(max(-1, min(1, wake.velocity.height / 460))) * motion * 0.18
                    thick -= motion * 0.27
                }
                cloud.top.append(CGPoint(x: x, y: middle - thick))
                cloud.bottom.append(CGPoint(x: x, y: middle + thick))
            }
            clouds.append(cloud)
        }

        graphics.drawLayer { surface in
            // A single bounded blur makes these actual soft clouds, not a black
            // rectangle, thin ribbons, animated strings or spray of particles.
            surface.drawLayer { haze in
                haze.addFilter(.blur(radius: 4))
                for cloud in clouds {
                    haze.fill(cloud.outline(), with: .color(color.opacity(0.45 + loudness * 0.10)))
                }
            }
            for (i, cloud) in clouds.enumerated() {
                let gradient = Gradient(stops: [
                    .init(color: color.opacity(0.08), location: 0),
                    .init(color: color.opacity(0.35 + loudness * 0.10), location: 0.19),
                    .init(color: color.opacity(0.61 + loudness * 0.14), location: 0.48),
                    .init(color: color.opacity(0.42 + loudness * 0.10), location: 0.76),
                    .init(color: color.opacity(0.06), location: 1)
                ])
                surface.fill(cloud.outline(), with: .linearGradient(gradient,
                     startPoint: CGPoint(x: 0, y: h * (0.12 + CGFloat(i) * 0.035)),
                     endPoint: CGPoint(x: 0, y: h * (0.91 + CGFloat(i) * 0.025))))
            }
            // The cloud parts only under the pointer, never across a large brush.
            // This cut applies to the cloud layer alone; notes are revealed separately.
            surface.blendMode = .destinationOut
            for wake in wakes {
                let radius = ClipAuroraMotion.revealRadius
                let hole = Path(ellipseIn: CGRect(x: wake.point.x - radius,
                                                  y: wake.point.y - radius,
                                                  width: radius * 2, height: radius * 2))
                surface.fill(hole, with: .radialGradient(
                    Gradient(colors: [
                        .white.opacity(Double(wake.life) * 0.96),
                        .white.opacity(Double(wake.life) * 0.65),
                        .clear
                    ]),
                    center: wake.point, startRadius: 2, endRadius: radius))
            }
        }
    }
}

/// The MIDI notes are not rendered anywhere outside this mask while Clip Aurora is
/// enabled. Only a cursor-sized aperture can show them, and it closes as the
/// transient wake settles. No touch handling, clip edits, or recording data changes.
struct ClipAuroraRevealMask: View {
    let sweeps: [ClipAuroraSweep]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: sweeps.isEmpty)) { timeline in
            Canvas(opaque: false, rendersAsynchronously: true) { ctx, _ in
                let now = timeline.date.timeIntervalSinceReferenceDate
                for sweep in sweeps.suffix(4) {
                    let life = ClipAuroraMotion.life(age: now - sweep.time)
                    guard life > 0 else { continue }
                    let radius = ClipAuroraMotion.revealRadius
                    let aperture = Path(ellipseIn: CGRect(x: sweep.point.x - radius,
                                                          y: sweep.point.y - radius,
                                                          width: radius * 2, height: radius * 2))
                    ctx.fill(aperture, with: .radialGradient(
                        Gradient(colors: [
                            .white.opacity(Double(life)),
                            .white.opacity(Double(life) * 0.86),
                            .clear
                        ]),
                        center: sweep.point, startRadius: 2, endRadius: radius))
                }
            }
        }
        .allowsHitTesting(false)
    }
}
