// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - A factory chain as a rack (Catalog/FactoryChains.swift has the chains)

extension FactoryChain {
    /// The chain as a ChainPreset: each module with its preset's values, the chain's own values on
    /// top and its Dry/Wet; the slot carries the preset's name. Stock 500-series panels (Red Clip)
    /// load with their own defaults.
    var preset: ChainPreset {
        var rack = Rack()
        for (i, m) in modules.prefix(Rack.slotCount).enumerated() {
            var slot: RackSlot
            if let s = FactoryChains.settings(m) {
                slot = RackSlot(source: .internalModule(typeID: m.typeID), parameters: s.values)
                slot.dryWet = s.dryWet
                slot.modulePresetName = m.preset
            } else if StockCatalog.descriptor(for: m.typeID)?.kind == .audioEffect {
                slot = RackSlot(source: .internalModule(typeID: m.typeID), parameters: [:])
                slot.dryWet = m.dryWet ?? 1
            } else {
                continue
            }
            // Factory rack chains are ready to audition, but each module starts OFF.
            slot.bypassed = true
            rack.slots[i] = slot
        }
        return ChainPreset(name: name, rack: rack)
    }

    /// This chain as a factory audio patch: an audio track's strip with the chain in its Efx Rack,
    /// Input Monitoring Auto and Input 1-2 (what a new audio track has).
    var audioPatch: ChannelStripSetting {
        var t = Track(name: name, kind: .audio)
        if modules.allSatisfy({ Rack.zone(for: .internalModule(typeID: $0.typeID)) == .quick }) {
            // Channel patches, not .dbchain files: the latter intentionally store only 500 bays.
            for m in modules {
                guard let d = KitEffects.all.first(where: { $0.typeID == m.typeID }) else { continue }
                let source = PluginSource.internalModule(typeID: m.typeID)
                t.rack.makeQuickRoom()
                guard let i = t.rack.firstEmptyIndex(in: .quick) else { continue }
                let overrides = KitState(values: m.values)
                let state = d.state(values: d.values(from: overrides), extras: KitExtras())
                var slot = RackSlot(source: source, parameters: [:])
                slot.auState = state.encoded()
                slot.dryWet = m.dryWet ?? 1
                t.rack.slots[i] = slot
            }
        } else {
            t.rack = preset.makeRack()
        }
        return ChannelStripSetting(name: name, track: t)
    }
}
