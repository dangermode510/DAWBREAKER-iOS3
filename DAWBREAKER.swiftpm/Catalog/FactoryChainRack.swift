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
            rack.slots[i] = slot
        }
        return ChainPreset(name: name, rack: rack)
    }

    /// This chain as a factory audio patch: an audio track's strip with the chain in its Efx Rack,
    /// Input Monitoring Auto and Input 1-2 (what a new audio track has).
    var audioPatch: ChannelStripSetting {
        var t = Track(name: name, kind: .audio)
        t.rack = preset.makeRack()
        return ChannelStripSetting(name: name, track: t)
    }
}
