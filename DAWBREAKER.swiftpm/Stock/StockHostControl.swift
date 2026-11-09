// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import SwiftUI

// MARK: - Stock plug-ins under Learn MIDI
//
// Two kinds of built-in plug-in face:
//  • Faces whose state the project keeps (PRISM EQ, DOWNSHIFT, Quick Sampler): their moves
//    already reach the session with parameter IDs (`StockProjectState.stateEdited`). A MIDI
//    controller writes a new state with `StockStateWriter` (pure: state + one value → state),
//    which the session stores in the slot and hands back to the instance, so the face, the
//    sound, undo and save all follow.
//  • Faces that keep their own state (Red Clip, Console E): `StockHostControl` reports which
//    control moved (for Learn) and lets the host set one.

/// A built-in plug-in face the host can read and move by parameter ID.
protocol StockHostControl: AnyObject {
    /// Main thread: one control on the face moved by hand (preset loads that move every
    /// control are not reported).
    var controlTouched: ((ParameterID) -> Void)? { get set }
    func hostSpec(_ id: ParameterID) -> ParameterSpec?
    @MainActor func hostValue(_ id: ParameterID) -> Double?
    @MainActor func hostSet(_ id: ParameterID, _ value: Double)
}

/// Passes on a touched control only when one (or a linked pair) moved in a run-loop turn, so a
/// preset load never becomes a Learn target.
final class StockTouchCoalescer {
    private var pending: [ParameterID] = []
    private var scheduled = false
    var output: ((ParameterID) -> Void)?

    func report(_ id: ParameterID) {
        pending.append(id)
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let ids = self.pending
            self.pending.removeAll()
            self.scheduled = false
            if let first = ids.first, ids.count <= 2 { self.output?(first) }
        }
    }
}

enum StockStateWriter {
    /// The plug-in's saved state with one automatable parameter set (nil: not one of these).
    static func write(typeID: String, _ id: ParameterID, _ value: Double, into data: Data?) -> Data? {
        switch typeID {
        case PrismEQStock.descriptor.typeID:
            guard let i = PrismParam.index(of: id) else { return nil }
            var p = PrismEQStock.patch(from: data)
            PrismParam.set(i, value, in: &p)
            return PrismEQStock.encode(p)
        case DownshiftStock.descriptor.typeID:
            guard let i = DownshiftParam.index(of: id), i < DownshiftParam.count else { return nil }
            var values = [Double](repeating: .nan, count: DownshiftParam.count)
            values[i] = DownshiftParam.specs[i].clamped(value)
            let p = values.withUnsafeBufferPointer { DownshiftParam.applying(pointer: $0.baseAddress!, to: DownshiftStock.patch(from: data)) }
            return DownshiftStock.encode(p)
        case QuickSamplerStock.typeID:
            guard let a = QSAuto.byID[id.rawValue], let spec = QuickSamplerStock.specs.first(where: { $0.id == id }) else { return nil }
            var p = QuickSamplerStock.patch(from: data)
            a.set(spec.clamped(value), in: &p)
            return QuickSamplerStock.encode(p)
        default:
            return nil
        }
    }
}

extension PrismParam {
    /// Sets one parameter in a patch (the inverse of `value(_:in:)`).
    static func set(_ index: Int, _ v: Double, in patch: inout PrismPatch) {
        guard v.isFinite else { return }
        if index == outputIndex { patch.outputGain = min(max(v, -24), 24); return }
        if index == scaleIndex { patch.gainScale = min(max(v, 0), 200); return }
        if index == panIndex { patch.outputPan = min(max(v, -1), 1); return }
        let b = index / perBand
        guard patch.bands.indices.contains(b) else { return }
        switch Field(rawValue: index % perBand) ?? .freq {
        case .freq: patch.bands[b].frequency = min(max(v, PrismBand.minFrequency), PrismBand.maxFrequency)
        case .gain: patch.bands[b].gain = min(max(v, -PrismBand.maxGain), PrismBand.maxGain)
        case .q: patch.bands[b].q = min(max(v, PrismBand.minQ), PrismBand.maxQ)
        case .on: patch.bands[b].enabled = v >= 0.5
        }
    }
}

extension QSAuto {
    /// Sets one knob in a patch (the inverse of `value(in:)`).
    func set(_ v: Double, in p: inout QSPatch) {
        func mod(_ i: Int) { if p.mods.indices.contains(i) { p.mods[i].amount = v } }
        switch self {
        case .start: p.start = v
        case .end: p.end = v
        case .rootCents: p.rootCents = v
        case .loopCrossfade: p.loopCrossfade = v
        case .coarse: p.coarse = v
        case .fine: p.fine = v
        case .glide: p.glide = v
        case .pitchEnvDepth: p.pitchEnvDepth = v
        case .pitchEnvTime: p.pitchEnvTime = v
        case .filterOn: p.filterOn = v >= 0.5
        case .cutoff: p.cutoff = v
        case .resonance: p.resonance = v
        case .drive: p.drive = v
        case .filterKeyTracking: p.filterKeyTracking = v
        case .filterEnvDepth: p.filterEnvDepth = v
        case .filterAttack: p.filterEnv.attack = v
        case .filterDecay: p.filterEnv.decay = v
        case .filterSustain: p.filterEnv.sustain = v
        case .filterRelease: p.filterEnv.release = v
        case .volume: p.volume = v
        case .pan: p.pan = v
        case .velocitySensitivity: p.velocitySensitivity = v
        case .ampAttack: p.ampEnv.attack = v
        case .ampDecay: p.ampEnv.decay = v
        case .ampSustain: p.ampEnv.sustain = v
        case .ampRelease: p.ampEnv.release = v
        case .lfo1Rate: p.lfo1.rateHz = v
        case .lfo1Amount: p.lfo1.amount = v
        case .lfo2Rate: p.lfo2.rateHz = v
        case .lfo2Amount: p.lfo2.amount = v
        case .mod1Amount: mod(0)
        case .mod2Amount: mod(1)
        case .mod3Amount: mod(2)
        case .mod4Amount: mod(3)
        }
    }
}

// MARK: Red Clip and Console E (faces that keep their own state)

extension RedClipInstance: StockHostControl {
    var controlTouched: ((ParameterID) -> Void)? {
        get { touches.output }
        set { touches.output = newValue }
    }

    private static func param(_ id: ParameterID) -> Param? {
        guard id.rawValue.hasPrefix("redclip."), let i = Int(id.rawValue.dropFirst("redclip.".count)) else { return nil }
        return Param(rawValue: i)
    }

    func hostSpec(_ id: ParameterID) -> ParameterSpec? { RedClipStock.parameters.first { $0.id == id } }

    @MainActor func hostValue(_ id: ParameterID) -> Double? {
        Self.param(id).map { Double(face.params[$0]) }
    }

    @MainActor func hostSet(_ id: ParameterID, _ value: Double) {
        guard let p = Self.param(id), value.isFinite else { return }
        face.params[p] = Float(value)          // the face, its readout and the DSP follow
    }
}

extension ConsoleEInstance: StockHostControl {
    var controlTouched: ((ParameterID) -> Void)? {
        get { touches.output }
        set { touches.output = newValue }
    }

    func hostSpec(_ id: ParameterID) -> ParameterSpec? { ConsoleEStock.channelSpec(id) }

    @MainActor func hostValue(_ id: ParameterID) -> Double? {
        ConsoleEStock.stripParameter(id).map { Double(model.values[$0.rawValue]) }
    }

    @MainActor func hostSet(_ id: ParameterID, _ value: Double) {
        guard let p = ConsoleEStock.stripParameter(id), value.isFinite else { return }
        model.set(p, Float(value))
    }
}
