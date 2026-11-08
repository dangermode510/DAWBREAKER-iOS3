// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Binaural render (immersive mixes on headphones)
//
// The 7.1.4 monitoring render played through eleven virtual speakers (the LFE goes to both ears
// at −6 dB). Each speaker reaches each ear through a structural model of the head and outer ear
// (Brown & Duda, "A Structural Model for Binaural Sound Synthesis", 1998):
//   • interaural time difference: a sphere of radius 8.75 cm (Woodworth's path around the head),
//   • head shadow: a one-pole / one-zero filter whose high-frequency gain follows the angle
//     between the source and the ear (+6 dB facing the ear, about −20 dB behind it),
//   • the outer ear: five short echoes whose delays move with elevation (the pinna notches that
//     tell up from down and front from back).
// The model works for any direction, so head tracking (AirPods, Engine/HeadTracking.swift) just
// turns every speaker the other way round the head before the block is drawn. Delays glide
// across each block and the angles are smoothed, so a moving head never clicks.
// Pure Swift, no allocation after `init`: it runs on the audio thread and in tools/immersive on Linux.

final class BinauralRenderer {
    static let speakerCount = 12
    private static let headRadius = 0.0875          // metres
    private static let speedOfSound = 343.0          // m/s
    /// Brown & Duda's pinna echoes: gain ρ, A, B (samples at 44.1 kHz), D.
    private static let pinna: [(rho: Float, a: Double, b: Double, d: Double)] = [
        (0.5, 1, 2, 1), (-1, 5, 4, 0.5), (0.5, 5, 7, 0.5), (-0.25, 5, 11, 0.5), (0.25, 5, 13, 0.5)
    ]
    private static let ringSize = 8192              // a block (4096) + the longest delay at 192 kHz; a power of two
    private static let ringMask = ringSize - 1

    /// One speaker × one ear: where it reads, and its head-shadow filter.
    private struct Path {
        var delay: Double = 0          // samples (ITD)
        var targetDelay: Double = 0
        var echo: (Double, Double, Double, Double, Double) = (0, 0, 0, 0, 0)
        var targetEcho: (Double, Double, Double, Double, Double) = (0, 0, 0, 0, 0)
        var b0: Float = 1, b1: Float = 0, a1: Float = 0
        var x1: Float = 0, y1: Float = 0
    }

    private let rings: UnsafeMutablePointer<Float>         // speakerCount × ringSize
    private var write = 0
    private var paths: [Path]                               // speaker * 2 + ear (0 left, 1 right)
    private(set) var sampleRate: Double = 48000
    private var prepared = false
    /// Head orientation (radians): yaw + = turned left, pitch + = looking up, roll + = tilted right ear down.
    private var yaw = 0.0, pitch = 0.0, roll = 0.0
    private var targetYaw = 0.0, targetPitch = 0.0, targetRoll = 0.0
    private var headChanged = true

    init() {
        rings = .allocate(capacity: BinauralRenderer.speakerCount * BinauralRenderer.ringSize)
        rings.initialize(repeating: 0, count: BinauralRenderer.speakerCount * BinauralRenderer.ringSize)
        paths = Array(repeating: Path(), count: BinauralRenderer.speakerCount * 2)
    }

    deinit { rings.deallocate() }

    /// Audio thread safe (no allocation): new rate, silence, paths worked out again.
    func prepare(sampleRate rate: Double) {
        sampleRate = max(rate, 8000)
        reset()
        updatePaths(snap: true)
        prepared = true
    }

    func reset() {
        rings.update(repeating: 0, count: BinauralRenderer.speakerCount * BinauralRenderer.ringSize)
        write = 0
        for i in paths.indices { paths[i].x1 = 0; paths[i].y1 = 0 }
        for i in quiet.indices { quiet[i] = Int.max / 2 }
    }

    /// The listener's head (radians). Smoothed over the next blocks.
    func setHead(yaw y: Double, pitch p: Double, roll r: Double) {
        if y != targetYaw || p != targetPitch || r != targetRoll {
            targetYaw = y; targetPitch = p; targetRoll = r
            headChanged = true
        }
    }

    /// The ear-relative geometry of one direction (unit vector, x front, y left, z up) for `ear`
    /// (0 left, 1 right): ITD delay (samples), head-shadow α, and the echo delays (samples).
    static func earPath(direction d: (Double, Double, Double), ear: Int, sampleRate: Double)
        -> (delay: Double, alpha: Double, echoes: (Double, Double, Double, Double, Double)) {
        let side = ear == 0 ? 1.0 : -1.0
        // Angle between the source and the ear's axis (0 = straight at the ear).
        let cosTheta = min(max(d.1 * side, -1), 1)
        let theta = acos(cosTheta)
        let ac = headRadius / speedOfSound
        let t = theta < Double.pi / 2 ? -ac * cos(theta) : ac * (theta - Double.pi / 2)
        let delay = (ac + t) * sampleRate
        let thetaMin = 150.0 * Double.pi / 180, alphaMin = 0.1
        let alpha = (1 + alphaMin / 2) + (1 - alphaMin / 2) * cos(min(theta / thetaMin, 1) * Double.pi)
        // The pinna: elevation φ and the azimuth measured from the front for this ear.
        let elevation = asin(min(max(d.2, -1), 1)) * 180 / Double.pi
        let azimuth = atan2(d.1 * side, d.0)                  // + = towards this ear
        let scale = sampleRate / 44_100
        // No arrays here: this runs on the audio thread whenever the head moves.
        @inline(__always) func tau(_ k: Int) -> Double {
            let p = pinna[k]
            return max(0, p.a * cos(azimuth / 2) * sin(p.d * (90 - elevation) * Double.pi / 180) + p.b) * scale
        }
        return (delay, alpha, (tau(0), tau(1), tau(2), tau(3), tau(4)))
    }

    /// The speakers' directions after turning them against the head (head tracking).
    private func direction(speaker s: Int) -> (Double, Double, Double) {
        let dir = ImmersiveChannels.monitorDirections[s]
        let az = dir.azimuth * Double.pi / 180, el = dir.elevation * Double.pi / 180
        var v = (cos(el) * cos(az), cos(el) * sin(az), sin(el))
        // Inverse head rotation: undo yaw (about z), then pitch (about y), then roll (about x).
        let cy = cos(-yaw), sy = sin(-yaw)
        v = (cy * v.0 - sy * v.1, sy * v.0 + cy * v.1, v.2)
        let cp = cos(pitch), sp = sin(pitch)                   // looking up lowers what is in front
        v = (cp * v.0 + sp * v.2, v.1, -sp * v.0 + cp * v.2)
        let cr = cos(-roll), sr = sin(-roll)
        v = (v.0, cr * v.1 - sr * v.2, sr * v.1 + cr * v.2)
        return v
    }

    private func updatePaths(snap: Bool) {
        let fs2 = 2 * sampleRate
        let beta = 2 * BinauralRenderer.speedOfSound / BinauralRenderer.headRadius
        for s in 0..<BinauralRenderer.speakerCount where s != ImmersiveChannels.lfe {
            let d = direction(speaker: s)
            for ear in 0..<2 {
                let g = BinauralRenderer.earPath(direction: d, ear: ear, sampleRate: sampleRate)
                let i = s * 2 + ear
                paths[i].targetDelay = g.delay
                paths[i].targetEcho = g.echoes
                let norm = beta + fs2
                paths[i].b0 = Float((beta + fs2 * g.alpha) / norm)
                paths[i].b1 = Float((beta - fs2 * g.alpha) / norm)
                paths[i].a1 = Float((beta - fs2) / norm)
                if snap { paths[i].delay = g.delay; paths[i].echo = g.echoes }
            }
        }
    }

    /// The sample `back` samples (fractional) before absolute ring position `now`, linearly interpolated.
    @inline(__always) private static func read(_ ring: UnsafeMutablePointer<Float>, now: Int, back: Double) -> Float {
        let p = max(back, 0)
        let whole = Int(p)
        let frac = Float(p - Double(whole))
        let a = ring[(now - whole) & ringMask]
        let b = ring[(now - whole - 1) & ringMask]
        return a + (b - a) * frac
    }

    /// Samples of silence after which a speaker's paths have nothing left to say (longer than the
    /// longest delay plus echo at 192 kHz).
    private static let quietLimit = 1024
    private var quiet = [Int](repeating: Int.max / 2, count: BinauralRenderer.speakerCount)

    /// Audio thread. `inputs`: the twelve 7.1.4 channels. Writes the two ears to `left` / `right`.
    func process(inputs: UnsafePointer<UnsafeMutablePointer<Float>>, frames: Int,
                 left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        if !prepared { prepare(sampleRate: sampleRate) }
        // The head moves smoothly (about 30 ms to settle), so a turn never clicks.
        if headChanged {
            let k = min(1, Double(frames) / max(sampleRate * 0.03, 1))
            yaw += (targetYaw - yaw) * k; pitch += (targetPitch - pitch) * k; roll += (targetRoll - roll) * k
            if abs(targetYaw - yaw) < 1e-5 && abs(targetPitch - pitch) < 1e-5 && abs(targetRoll - roll) < 1e-5 {
                yaw = targetYaw; pitch = targetPitch; roll = targetRoll
                headChanged = false
            }
            updatePaths(snap: false)
        }
        let lfe = inputs[ImmersiveChannels.lfe]
        for i in 0..<frames {
            let v = lfe[i] * 0.5
            left[i] = v
            right[i] = v
        }
        let n = Double(max(frames, 1))
        let size = BinauralRenderer.ringSize
        let mask = BinauralRenderer.ringMask
        let start = write
        let rho = (BinauralRenderer.pinna[0].rho, BinauralRenderer.pinna[1].rho, BinauralRenderer.pinna[2].rho,
                   BinauralRenderer.pinna[3].rho, BinauralRenderer.pinna[4].rho)
        for s in 0..<BinauralRenderer.speakerCount where s != ImmersiveChannels.lfe {
            let ring = rings + s * size
            let input = inputs[s]
            var signal = false
            for k in 0..<frames {
                let v = input[k]
                ring[(start + k) & mask] = v
                if v != 0 { signal = true }
            }
            quiet[s] = signal ? 0 : min(quiet[s] + frames, Int.max / 2)
            let atRest = paths[s * 2].y1 == 0 && paths[s * 2 + 1].y1 == 0
            if quiet[s] > BinauralRenderer.quietLimit && atRest {
                // Nothing in the delay lines, nothing in the filters: the speaker adds nothing.
                for ear in 0..<2 {
                    let pi = s * 2 + ear
                    paths[pi].delay = paths[pi].targetDelay; paths[pi].echo = paths[pi].targetEcho
                    paths[pi].x1 = 0
                }
                continue
            }
            for ear in 0..<2 {
                let pi = s * 2 + ear
                var p = paths[pi]
                let out = ear == 0 ? left : right
                let d0 = p.delay, dStep = (p.targetDelay - p.delay) / n
                let e0 = p.echo, t = p.targetEcho
                let eStep = ((t.0 - e0.0) / n, (t.1 - e0.1) / n, (t.2 - e0.2) / n, (t.3 - e0.3) / n, (t.4 - e0.4) / n)
                var x1 = p.x1, y1 = p.y1
                let b0 = p.b0, b1 = p.b1, a1 = p.a1
                for k in 0..<frames {
                    let fk = Double(k)
                    let now = start + k
                    let base = d0 + dStep * fk
                    var x = BinauralRenderer.read(ring, now: now, back: base)
                    x += rho.0 * BinauralRenderer.read(ring, now: now, back: base + e0.0 + eStep.0 * fk)
                    x += rho.1 * BinauralRenderer.read(ring, now: now, back: base + e0.1 + eStep.1 * fk)
                    x += rho.2 * BinauralRenderer.read(ring, now: now, back: base + e0.2 + eStep.2 * fk)
                    x += rho.3 * BinauralRenderer.read(ring, now: now, back: base + e0.3 + eStep.3 * fk)
                    x += rho.4 * BinauralRenderer.read(ring, now: now, back: base + e0.4 + eStep.4 * fk)
                    let y = b0 * x + b1 * x1 - a1 * y1
                    x1 = x; y1 = y
                    out[k] += y
                }
                if abs(y1) < 1e-15 && x1 == 0 { y1 = 0 }
                p.x1 = x1; p.y1 = y1
                p.delay = p.targetDelay; p.echo = p.targetEcho
                paths[pi] = p
            }
        }
        write = (start + frames) & mask
    }
}
