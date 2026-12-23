// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The song's PRISM EQs for the face's instances panel
//
// While a PRISM EQ face has its instances panel up (the bottom bar's PRISM EQ key), this keeps
// every instance's input tap open and, about thirty times a second, hands the face each one's
// track, slot, bands and a 96-point log spectrum of its input (20 Hz…20 kHz, dB). The face adds
// each one's own curve to show what it sends on, and glows red where the picked one piles up on
// another (dbface_f7.js `drawInstances`). Every row's nodes can be picked and dragged: a drag on
// another track's node edits that PRISM EQ (`editBand`, one undo step per drag, its own window
// follows). Everything stops, taps closed, when the panel closes or the face goes away.

@MainActor
final class PrismInstanceFeed {
    static let points = 96
    /// 20 Hz…20 kHz on a log scale.
    private static let grid = (0..<points).map { KitCurve.logHz($0, of: points) }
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
        endEdit()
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

    /// The other PRISM EQ a node drag is editing (its undo step stays open until the drag ends).
    private weak var editing: PrismEQInstance?

    /// A node drag in the panel on another PRISM EQ: `ph` is down, move or up; `r` the row (as
    /// last sent), `s` the band's slot, `f` its frequency (Hz) and `g` its gain as drawn (after
    /// that instance's SCALE; left out for shapes without gain).
    func editBand(_ m: [String: Any]) {
        let phase = m["ph"] as? String ?? "move"
        if phase == "up" { endEdit(); return }
        guard let r = (m["r"] as? NSNumber)?.intValue, sentIDs.indices.contains(r),
              let inst = PrismEQRegistry.shared.instances.first(where: { $0.instanceID == sentIDs[r] }) else { return }
        if phase == "down" {
            if editing !== inst { endEdit() }
            editing = inst
            inst.model.beginGesture()
            return
        }
        guard let s = (m["s"] as? NSNumber)?.intValue, inst.model.patch.bands.indices.contains(s),
              inst.model.patch.bands[s].used else { return }
        let scale = inst.model.patch.gainScale / 100
        let f = (m["f"] as? NSNumber)?.doubleValue, g = (m["g"] as? NSNumber)?.doubleValue
        inst.model.setBand(s) { b in
            if let f, f.isFinite { b.frequency = f }
            if let g, g.isFinite, scale > 0.001 { b.gain = g / scale }
        }
    }

    private func endEdit() {
        editing?.model.endGesture()
        editing = nil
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
        let scale = 4 / Float(fft.n)
        let dB = fft.magnitudes(win).map { 20 * log10(max($0 * scale, 1e-6)) }
        return PrismFaceLive.onGrid(dB, binHz: rate / Double(fft.n), signed: false, frequencies: Self.grid)
    }
}
