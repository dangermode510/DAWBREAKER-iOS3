// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - One control of a stock plug-in whose state the song keeps
//
// PRISM EQ, DOWNSHIFT, Q-Sampler and every kit plug-in (TRUEPHASE EQ … HORNLINE, PITCHLINE)
// keep their whole state in the slot's `auState`. The host's own controls (Quick Track cards,
// the generic list, Learn MIDI) move one of their parameters by writing a new state here, which
// the session stores in the slot and hands to the instance (`projectStateChanged`), so the face,
// the sound, undo and save all follow. Pure (state + one value → state): run on Linux with the
// real DSP by tools/plugindsp/check.sh (Tests/PluginDSPSelfTest.swift, R PLUGIN DSP).

enum StockStateWriter {
    /// The plug-in's saved state with one parameter set (nil: not one of these plug-ins, or not
    /// one of its parameters).
    static func write(typeID: String, _ id: ParameterID, _ value: Double, into data: Data?) -> Data? {
        guard value.isFinite else { return nil }
        switch typeID {
        case PrismEQProcessor.stockTypeID:
            guard let i = PrismParam.index(of: id) else { return nil }
            var p = PrismPatch.decoded(data)
            PrismParam.set(i, value, in: &p)
            return p.encodedSorted()
        case DownshiftProcessor.stockTypeID:
            guard let i = DownshiftParam.index(of: id), i < DownshiftParam.count else { return nil }
            var values = [Double](repeating: .nan, count: DownshiftParam.count)
            values[i] = DownshiftParam.specs[i].clamped(value)
            let p = values.withUnsafeBufferPointer { DownshiftParam.applying(pointer: $0.baseAddress!, to: DownshiftPatch.decoded(data)) }
            return p.encoded()
        case QuickSamplerEngine.stockTypeID:
            guard let a = QSAuto.byID[id.rawValue] else { return nil }
            var p = QSPatch.decoded(data)
            a.set(a.spec.clamped(value), in: &p)
            p.sanitize()            // as the face keeps it (SAMPLE START stays before SAMPLE END)
            return p.encodedSorted()
        default:
            // A kit plug-in: its values by ID; extras (samples, curves) and the other values stay.
            guard let index = KitParamCatalog.index(for: typeID), let i = index.lookup(id.rawValue) else { return nil }
            var state = KitState.decoded(data) ?? KitState()
            state.values[id.rawValue] = index.params[i].spec.clamped(value)
            return state.encoded()
        }
    }
}

/// Every kit plug-in's parameter map by type. The plug-ins' definitions (Stock/Kit/) are built
/// from the same lists; R KIT checks they match.
enum KitParamCatalog {
    // Created once while StockCatalog builds the in-app KitDefinition collection.
    // The existing built-in maps remain a pure Foundation-only fallback for
    // command-line checks that compile the DSP host without SwiftUI.
    private(set) static var additional: [String: KitIndex] = [:]

    static func register(typeID: String, params: [KitParam]) {
        guard byType[typeID] == nil else { return }
        additional[typeID] = KitIndex(params)
    }

    static func index(for typeID: String) -> KitIndex? {
        byType[typeID] ?? additional[typeID]
    }

    static var allCount: Int { byType.count + additional.count }

    static let byType: [String: KitIndex] = [
        "danger.truephase": TruePhaseEQ.params, "danger.mirror": MirrorEQ.params, "danger.quadpress": QuadPress.params,
        "danger.halo": Halo.params, "danger.tapgrid": TapGrid.params, "danger.offset": Offset.params,
        "danger.mangle": Mangle.params, "danger.finisher": Finisher.params, "danger.pitchline": PitchLine.params,
        "danger.defuse": Defuse.params, "danger.timebomb": Timebomb.params, SuperSampler.typeID: SuperSampler.params,
        Shapeshift.typeID: Shapeshift.params, Dust.typeID: Dust.params, Fracture.typeID: Fracture.params, MotionPad.typeID: MotionPad.params, Phantom.typeID: Phantom.params,
        Memory.typeID: Memory.params, Afterlife.typeID: Afterlife.params, Impact.typeID: Impact.params, Pulse.typeID: Pulse.params, Resonance.typeID: Resonance.params, Scorch.typeID: Scorch.params, Hush.typeID: Hush.params, Lockstep.typeID: Lockstep.params, SpectralPress.typeID: SpectralPress.params, MicCheck.typeID: MicCheck.params,
        "danger.lufsmeter": LufsMeter.params, "danger.scanner": Scanner.params, "danger.bunker": Bunker.params,
        "danger.blastradius": BlastRadius.params, "danger.shrapnel": Shrapnel.params, "danger.detonator": Detonator.params,
        "danger.wiretap": Wiretap.params, "danger.swingshift": SwingShift.params,
        StockFlanger.typeID: StockFlanger.params, StockPhaser.typeID: StockPhaser.params, StockEnsemble.typeID: StockEnsemble.params,
        "danger.outpost": Outpost.params,
        "danger.spectra": Spectra.params, "danger.grain": Grain.params, "danger.volt": Volt.params, "danger.vector": Vector.params,
        "danger.chamber": Chamber.params,
        "danger.hornline": Hornline.params,
        "danger.opto": CompOpto.params, "danger.fet": CompFet.params, "danger.vca": CompVca.params,
        "danger.redcomp": CompRed.params, "danger.buscomp": CompBus.params, Optical.typeID: Optical.params,
    ].mapValues(KitIndex.init)
}
