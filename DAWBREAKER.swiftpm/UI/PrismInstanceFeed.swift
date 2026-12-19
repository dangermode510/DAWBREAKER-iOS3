// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The song's PRISM EQs for the face's instances panel
//
// While a PRISM EQ face has its instances panel up (the bottom bar's PRISM EQ key), this keeps
// every instance's input tap open and, about twenty times a second, hands the face each one's
// track, slot, bands and a 96-point log spectrum of its input (20 Hz…20 kHz, dB). The face adds
// each one's own curve to show what it sends on, and glows red where the picked one piles up on
// another (dbface_f7.js `drawInstances`). Everything stops, taps closed, when the panel closes or
// the face goes away.

@MainActor
final class PrismInstanceFeed {
    static let points = 96
    private static let window = 2048

    @MainActor private final class Tap {
        weak var instance: PrismEQInstance?
        let tap: KitFaceTap
        let ring: StereoFieldRing
        var mark = -1
        /// The newest `window` mono samples, oldest first once `filled`.
        var mono = [Float](repeating: 0, count: PrismInstanceFeed.window)
        var at = 0
        init(_ instance: PrismEQInstance) {
            self.instance = instance
            tap = instance.faceTap
            ring = tap.open().input
        }
        func close() { tap.close() }
    }

    private var taps: [ObjectIdentifier: Tap] = [:]
    private let fft = KitFFT(size: PrismInstanceFeed.window)
    private var scratch = [Float](repeating: 0, count: StereoFieldRing.capacity * 2)
    private let hann: [Float] = (0..<PrismInstanceFeed.window).map {
        Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(PrismInstanceFeed.window - 1)))
    }
    /// The instances in the order last sent (the face's Open key names a row).
    private(set) var sentIDs: [UUID] = []

    var watching = false {
        didSet { if !watching { closeAll() } }
    }

    func closeAll() {
        for t in taps.values { t.close() }
        taps.removeAll()
        sentIDs = []
    }

    /// The panel's rows, in track order; nil while the panel is closed.
    func rows(current: PrismEQInstance, session: Session?) -> [[String: Any]]? {
        guard watching, let session else { return nil }
        let channels = session.project.allChannels
        var out: [(order: Int, slot: Int, id: UUID, row: [String: Any])] = []
        var live = Set<ObjectIdentifier>()
        for inst in PrismEQRegistry.shared.instances {
            guard let id = inst.instanceID, let where_ = session.pluginPlace(id),
                  let ci = channels.firstIndex(where: { $0.id == where_.channelID }) else { continue }
            let c = channels[ci]
            var slot = 0, place = "Audio FX", bypassed = false
            switch where_.place {
            case .audioFX(let i):
                slot = i; place = "Audio FX \(i + 1)"
                bypassed = c.rack.slot(withInstance: id)?.slot.bypassed ?? false
            case .midiFX(let i):
                slot = i; place = "MIDI FX \(i + 1)"
            case .instrument:
                place = "Instrument"
            }
            let key = ObjectIdentifier(inst)
            live.insert(key)
            let tap = taps[key] ?? Tap(inst)
            taps[key] = tap
            let patch = inst.model.patch
            let scale = patch.gainScale / 100
            var bands = (PluginFacePrism.state(patch, solo: nil)["bands"] as? [[String: Any]]) ?? []
            for i in bands.indices { bands[i]["g"] = ((bands[i]["g"] as? Double) ?? 0) * scale }
            var row: [String: Any] = [
                "name": c.name, "place": place, "bands": bands, "rng": patch.displayRange,
                "spec": spectrum(tap, rate: inst.faceTap.sampleRate)
            ]
            if bypassed { row["off"] = 1 }
            if inst === current { row["cur"] = 1 }
            out.append((ci, slot, id, row))
        }
        for (key, t) in taps where !live.contains(key) { t.close(); taps[key] = nil }
        out.sort { ($0.order, $0.slot) < ($1.order, $1.slot) }
        sentIDs = out.map(\.id)
        return out.map(\.row)
    }

    /// The tap's newest samples into its window, then its log spectrum in dB (one decimal).
    private func spectrum(_ t: Tap, rate: Double) -> [Double] {
        let n = scratch.withUnsafeMutableBufferPointer { t.ring.copyNew(since: &t.mark, into: $0.baseAddress!, maxPairs: StereoFieldRing.capacity) }
        for i in 0..<n {
            t.mono[t.at] = 0.5 * (scratch[2 * i] + scratch[2 * i + 1])
            t.at = (t.at + 1) % Self.window
        }
        var win = [Float](repeating: 0, count: Self.window)
        for i in 0..<Self.window { win[i] = t.mono[(t.at + i) % Self.window] * hann[i] }
        let mags = fft.magnitudes(win), size = Double(fft.n), top = mags.count - 1
        let bin = { (hz: Double) in min(top, max(1, Int(hz / max(rate, 1) * size))) }
        return (0..<Self.points).map { p in
            // The loudest FFT bin between this point and the next (half a step each side).
            let lo = bin(KitCurve.logHz(p, of: Self.points) * pow(1000, -0.5 / Double(Self.points - 1)))
            let hi = max(lo, bin(KitCurve.logHz(p, of: Self.points) * pow(1000, 0.5 / Double(Self.points - 1))))
            var m: Float = 0
            for k in lo...hi { m = max(m, mags[k]) }
            let db = 20 * log10(Double(max(m / Float(fft.n) * 4, 1e-6)))
            return (db * 10).rounded() / 10
        }
    }
}
