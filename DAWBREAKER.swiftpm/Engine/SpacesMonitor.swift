// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// A value-only render command. Keeping the twelve sections inline means replacing a command in
/// AudioEngine's bounded mailbox never releases a heap allocation on the real-time thread.
struct SpacesPlan {
    var enabled = false
    var crossfeed: Float = 0
    var trim: Float = 1
    var filters: (PrismSection, PrismSection, PrismSection, PrismSection, PrismSection,
                  PrismSection, PrismSection, PrismSection, PrismSection, PrismSection, PrismSection,
                  PrismSection)

    static let silent = SpacesPlan(filters: (.identity, .identity, .identity, .identity, .identity,
                                            .identity, .identity, .identity, .identity, .identity, .identity,
                                            .identity))

    func section(_ index: Int) -> PrismSection {
        switch index {
        case 0: return filters.0
        case 1: return filters.1
        case 2: return filters.2
        case 3: return filters.3
        case 4: return filters.4
        case 5: return filters.5
        case 6: return filters.6
        case 7: return filters.7
        case 8: return filters.8
        case 9: return filters.9
        case 10: return filters.10
        default: return filters.11
        }
    }

    /// All coefficient construction and measurement interpolation happens on the main thread.
    static func make(_ settings: SpacesSettings, sampleRate fs: Double) -> SpacesPlan {
        guard settings.enabled else { return .silent }
        let nyquist = fs * 0.5
        let maxHz = nyquist * 0.8
        var s = [PrismSection](repeating: .identity, count: 12)
        var crossfeed = 0.0
        func bell(_ i: Int, _ hz: Double, _ q: Double, _ dB: Double) {
            guard hz < maxHz else { return }
            if abs(dB) <= 0.005 { s[i] = .identity; return }
            s[i] = VintageAnalog.reciprocalBell(hz, q: q, gainDB: dB, sampleRate: fs)
        }
        switch settings.room {
        case .studio:
            s[0] = VintageAnalog.highPass2(28, q: 0.707, sampleRate: fs)
            bell(1, 125, 0.65, -0.8); bell(2, 2400, 0.8, 0.5)
            crossfeed = 0.08
        case .club:
            s[0] = VintageAnalog.highPass2(26, q: 0.707, sampleRate: fs)
            bell(1, 62, 0.65, 3.5); bell(2, 280, 0.75, -2.4)
            bell(3, 3500, 0.7, 1.1)
            crossfeed = 0.03
        case .car:
            s[0] = VintageAnalog.highPass2(37, q: 0.707, sampleRate: fs)
            bell(1, 115, 0.8, 3.0); bell(2, 420, 0.9, -1.4)
            bell(3, 2800, 1.0, 1.4)
            crossfeed = 0.11
        case .boombox:
            s[0] = VintageAnalog.highPass2(95, q: 0.707, sampleRate: fs)
            bell(1, 240, 0.75, 2.2); bell(2, 950, 0.8, -1.0)
            bell(3, 3600, 0.8, 1.5)
            if 10_500 < maxHz { s[4] = VintageAnalog.topRollOff(10_500, sampleRate: fs) }
            crossfeed = 0.15
        case .cellphone:
            s[0] = VintageAnalog.highPass2(310, q: 0.707, sampleRate: fs)
            bell(1, 900, 0.7, 2.2); bell(2, 2700, 0.8, 2.7)
            if 5_500 < maxHz { s[4] = VintageAnalog.topRollOff(5_500, sampleRate: fs) }
            crossfeed = 0.5
        case .humanLinear:
            break
        }
        if settings.selectedCatalogProfile != nil || settings.selectedMeasurement != nil {
            // Broad reciprocal EQ fits the measured magnitude difference. Its IIR phase follows
            // that EQ; the source catalog contains no independent measured phase to invert.
            let centers = [70.0, 170, 430, 1100, 2800, 7000]
            var gains = [Double](repeating: 0, count: centers.count)
            for _ in 0..<4 {
                for (i, hz) in centers.enumerated() where hz < maxHz {
                    let warped = tan(.pi * hz / fs)
                    let fitted = (5..<11).reduce(0.0) { $0 + s[$1].magnitudeDB(tanW: warped) }
                    let residual = settings.correction(at: hz) - fitted
                    gains[i] = min(12, max(-12, gains[i] + residual))
                    bell(i + 5, hz, 0.9, gains[i])
                }
            }
        }
        if 10_000 < maxHz {
            let bright = min(6, max(-6, settings.brightnessDB))
            s[11] = VintageAnalog.highShelf1(10_000, gainDB: bright, sampleRate: fs)
        }
        // Survey the actual cascade, so only positive response needs headroom. Offline, bounded
        // work on the control thread; a scene with cuts is not needlessly attenuated.
        var peakDB = 0.0
        for step in 0...120 {
            let hz = min(20 * pow(2, Double(step) / 12), nyquist * 0.95)
            let warped = tan(.pi * hz / fs)
            let response = s.reduce(0.0) { $0 + $1.magnitudeDB(tanW: warped) }
            peakDB = max(peakDB, response)
        }
        let trim = Float(pow(10, -peakDB / 20))
        return SpacesPlan(enabled: settings.enabled, crossfeed: Float(crossfeed), trim: trim,
                          filters: (s[0], s[1], s[2], s[3], s[4], s[5], s[6], s[7], s[8], s[9], s[10], s[11]))
    }
}

/// Runs only on the live device output. Both banks and scratch buffers are allocated at engine
/// construction; scene, calibration and bypass changes crossfade without locks or allocations.
final class SpacesMonitor {
    private let a = VintageChain(12), b = VintageChain(12)
    private let oldL = SampleBuffer(capacity: AudioEngine.maximumFrames)
    private let oldR = SampleBuffer(capacity: AudioEngine.maximumFrames)
    private let newL = SampleBuffer(capacity: AudioEngine.maximumFrames)
    private let newR = SampleBuffer(capacity: AudioEngine.maximumFrames)
    private var activeA = true
    private var current = SpacesPlan.silent
    private var target = SpacesPlan.silent
    private var pending: SpacesPlan?
    private var fadeLeft = 0
    private var fadeLength = 1

    func set(_ plan: SpacesPlan, sampleRate: Double) {
        if fadeLeft > 0 { pending = plan; return }
        if !current.enabled && !plan.enabled { return }
        target = plan
        let chain = activeA ? b : a
        chain.reset()
        for i in 0..<12 { chain.sections[i] = plan.section(i) }
        fadeLength = max(1, Int(sampleRate * 0.02))
        fadeLeft = fadeLength
    }

    func render(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, frames: Int, sampleRate: Double) {
        guard current.enabled || target.enabled || fadeLeft > 0 else { return }
        let wasFading = fadeLeft > 0
        let old = activeA ? a : b
        let new = activeA ? b : a
        let oldLp = oldL.pointer, oldRp = oldR.pointer
        let newLp = newL.pointer, newRp = newR.pointer
        for i in 0..<frames {
            oldLp[i] = left[i]; oldRp[i] = right[i]
            newLp[i] = left[i]; newRp[i] = right[i]
        }
        if current.enabled { process(old, current, oldLp, oldRp, frames) }
        if wasFading && target.enabled { process(new, target, newLp, newRp, frames) }
        for i in 0..<frames {
            let x: Float = wasFading ? 1 - Float(fadeLeft) / Float(fadeLength) : 0
            left[i] = oldLp[i] * (1 - x) + newLp[i] * x
            right[i] = oldRp[i] * (1 - x) + newRp[i] * x
            if fadeLeft > 0 { fadeLeft -= 1 }
        }
        if wasFading && fadeLeft == 0 {
            current = target
            activeA.toggle()
            if let next = pending { pending = nil; set(next, sampleRate: sampleRate) }
        }
    }

    private func process(_ chain: VintageChain, _ plan: SpacesPlan,
                         _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) {
        chain.run(l, r, n)
        let c = plan.crossfeed
        let direct = 1 - c
        let gain = plan.trim
        for i in 0..<n {
            let a = l[i], b = r[i]
            l[i] = (a * direct + b * c) * gain
            r[i] = (b * direct + a * c) * gain
        }
    }
}
