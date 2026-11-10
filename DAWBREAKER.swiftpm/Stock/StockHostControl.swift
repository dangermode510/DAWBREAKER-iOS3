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
//  • Faces that keep their own state (Red Clip, Console E, MS26): `StockHostControl` reports
//    which control moved (for Learn and the Quick Track cards) and lets the host set one.

/// A built-in plug-in face the host can read and move by parameter ID.
protocol StockHostControl: AnyObject {
    /// Main thread: one control on the face moved by hand (preset loads that move every
    /// control are not reported).
    var controlTouched: ((ParameterID) -> Void)? { get set }
    /// Every control the host can reach, in the face's order (Quick Track cards, generic lists).
    var hostSpecs: [ParameterSpec] { get }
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

    var hostSpecs: [ParameterSpec] { RedClipStock.parameters }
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

    var hostSpecs: [ParameterSpec] { ConsoleEStock.parameters }
    func hostSpec(_ id: ParameterID) -> ParameterSpec? { ConsoleEStock.channelSpec(id) }

    @MainActor func hostValue(_ id: ParameterID) -> Double? {
        ConsoleEStock.stripParameter(id).map { Double(model.values[$0.rawValue]) }
    }

    @MainActor func hostSet(_ id: ParameterID, _ value: Double) {
        guard let p = ConsoleEStock.stripParameter(id), value.isFinite else { return }
        model.set(p, Float(value))
    }
}

// MARK: MS26 (its panel keeps its own patch)

extension MS26Instance: StockHostControl {
    var controlTouched: ((ParameterID) -> Void)? {
        get { touches.output }
        set { touches.output = newValue }
    }

    var hostSpecs: [ParameterSpec] { MS26Stock.specs }
    func hostSpec(_ id: ParameterID) -> ParameterSpec? { MS26Stock.index(of: id).flatMap { MS26Stock.spec($0).map(MS26Stock.parameterSpec) } }

    @MainActor func hostValue(_ id: ParameterID) -> Double? {
        MS26Stock.index(of: id).map { Double(engine.parameterValueForHost($0)) }
    }

    @MainActor func hostSet(_ id: ParameterID, _ value: Double) {
        guard let i = MS26Stock.index(of: id), value.isFinite else { return }
        engine.setParameterFromHost(i, hostValue: Float(value))      // the panel, its readout and the voice follow
    }
}
