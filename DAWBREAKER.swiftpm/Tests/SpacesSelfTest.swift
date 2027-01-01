// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

enum SpacesSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let catalog = SpacesCatalog.shared
        check(catalog.version == 1 && catalog.profiles.count > 666 &&
              Set(catalog.profiles.map(\.id)).count == catalog.profiles.count,
              "R SPACES: bundled measurements have more than 666 unique model variants")
        check(SpacesBundleResources.url("SpacesProfiles", extension: "json") != nil &&
              SpacesBundleResources.url("SpacesScenes", extension: "png") != nil,
              "R SPACES: model catalog and environment artwork are present in the app bundle")
        check(catalog.profiles.contains { $0.brand == "Apple" && $0.kind == "earbud" } &&
              catalog.profiles.contains { $0.brand == "Bowers & Wilkins" },
              "R SPACES: headphone categories and compound brand groups are available")
        if let model = catalog.profiles.first(where: { $0.kind == "over-ear" && !$0.rig.isEmpty }) {
            check(model.db10.count == SpacesCatalog.gridCount &&
                  abs(catalog.correction(input: model, target: .harman, simulation: nil, at: 1000)) < 0.01,
                  "R SPACES: catalog targets and source normalize at 1 kHz")
            check(abs(catalog.correction(input: model, target: .flat, simulation: model, at: 80)) < 0.01,
                  "R SPACES: simulating the selected model cancels its own response")
            var routed = SpacesSettings()
            routed.selectedCatalogID = model.id
            routed.catalogOutputUID = "not-the-current-output"
            check(routed.selectedCatalogProfile == nil,
                  "R SPACES: a catalog correction is inactive on another output route")
            routed.catalogOutputUID = nil
            routed.targetID = SpacesTarget.harman.rawValue
            if let otherRig = catalog.profiles.first(where: { $0.kind == model.kind && $0.rig != model.rig }) {
                routed.simulatedCatalogID = otherRig.id
                check(routed.simulatedCatalogProfile == nil,
                      "R SPACES: model simulation refuses a different measurement rig")
            }
            let savedCatalog = (try? JSONEncoder().encode(routed)).flatMap {
                try? JSONDecoder().decode(SpacesSettings.self, from: $0)
            }
            check(savedCatalog == routed, "R SPACES: model, target and comparison recall")
        } else {
            check(false, "R SPACES: catalog includes a sourced over-ear model with a rig")
        }
        let lines = (0..<32).map { index in
            let hz = 30 * pow(2, Double(index) * 0.29)
            return "\(hz),\(hz < 200 ? 4.0 : 0.0)"
        }.joined(separator: "\n")
        guard let measured = try? SpacesMeasurement.parse("Hz,dB\n" + lines, name: "Measured phones") else {
            check(false, "R SPACES: measured response CSV imports")
            return
        }
        check(measured.points.count == 32 && measured.correction(at: 70) < -3.5 &&
              abs(measured.correction(at: 1000)) < 0.01,
              "R SPACES: measurement interpolation and relative correction")
        var studioMonitor = measured
        studioMonitor.kind = "monitor"
        let recalledMonitor = (try? JSONEncoder().encode(studioMonitor))
            .flatMap { try? JSONDecoder().decode(SpacesMeasurement.self, from: $0) }
        check(recalledMonitor?.kind == "monitor", "R SPACES: imported monitor category survives recall")
        check((try? SpacesMeasurement.parse("Hz,dB\n100,3\n", name: "Bad")) == nil,
              "R SPACES: short measurements cannot become calibration")

        var settings = SpacesSettings()
        settings.enabled = true
        settings.room = .club
        settings.measurements = [measured]
        settings.selectedMeasurementID = measured.id
        let encoded = try? JSONEncoder().encode(settings)
        let roundTrip = encoded.flatMap { try? JSONDecoder().decode(SpacesSettings.self, from: $0) }
        check(roundTrip == settings, "R SPACES: room and measured correction survive recall")

        // Old enabled device-wide preferences are kept for compatibility but no longer color
        // the physical output when the control-room entry points have been removed.
        let retired = settings.retiredDeviceMonitorState
        var expectedRetired = settings
        expectedRetired.enabled = false
        check(retired == expectedRetired && settings.enabled,
              "R SPACES: retirement changes only the old device-wide monitor enable flag")
        check(!AppSettings.shared.spaces.enabled && !SpacesPlan.make(retired, sampleRate: 48_000).enabled,
              "R SPACES: a formerly enabled device monitor cannot color playback after retirement")

        // The master Audio FX owns its own state. A selected measurement must survive a project
        // round trip even when the current listening route is different from the saved route.
        let pluginModel = KitModel(KitEffects.spaces)
        SpacesPluginState.update(settings, model: pluginModel)
        let pluginData = pluginModel.state.encoded()
        let loadedModel = KitModel(KitEffects.spaces)
        loadedModel.replace(KitState.decoded(pluginData))
        let recalledInsert = SpacesPluginState.settings(model: loadedModel)
        check(recalledInsert.enabled && recalledInsert.room == .club && recalledInsert.measurements == [measured] &&
              recalledInsert.selectedMeasurementID == measured.id,
              "R SPACES INSERT: room and measured correction restore from the master Audio FX state")
        check(StockCatalog.descriptor(for: SpacesFX.typeID)?.kind == .audioEffect &&
              StockFactoryPresets.presets(for: SpacesFX.typeID).count == SpacesRoom.allCases.count,
              "R SPACES INSERT: the audio effect and its six playback-space presets are discoverable")

        let rate = 48_000.0
        func gain(_ plan: SpacesPlan, at hz: Double) -> Double {
            let warped = tan(.pi * hz / rate)
            let dB = (0..<12).reduce(0.0) { $0 + plan.section($1).magnitudeDB(tanW: warped) }
            return dB + 20 * log10(Double(plan.trim))
        }
        var flat = SpacesSettings(); flat.enabled = true; flat.room = .humanLinear
        let reference = SpacesPlan.make(flat, sampleRate: rate)
        check(abs(gain(reference, at: 70)) < 0.05 && abs(gain(reference, at: 7000)) < 0.05,
              "R SPACES: Human Linear with no imported correction stays flat")
        var clubSettings = settings; clubSettings.selectedMeasurementID = nil
        let club = SpacesPlan.make(clubSettings, sampleRate: rate)
        check(gain(club, at: 62) > gain(club, at: 280), "R SPACES: Club emphasizes low end against low mids")
        flat.room = .cellphone
        let phone = SpacesPlan.make(flat, sampleRate: rate)
        check(gain(phone, at: 80) < gain(phone, at: 1800) - 12,
              "R SPACES: Cellphone rejects sub bass while retaining vocal range")

        let monitor = SpacesMonitor()
        let l = SampleBuffer(capacity: 2048), r = SampleBuffer(capacity: 2048)
        for i in 0..<2048 { l.pointer[i] = 0.25; r.pointer[i] = -0.25 }
        monitor.render(l.pointer, r.pointer, frames: 2048, sampleRate: rate)
        check(l.pointer[0] == 0.25 && r.pointer[0] == -0.25,
              "R SPACES: disabled monitoring is a bit-identical wire")
        monitor.set(phone, sampleRate: rate)
        monitor.render(l.pointer, r.pointer, frames: 2048, sampleRate: rate)
        check(l.pointer[0].isFinite && r.pointer[0].isFinite && abs(l.pointer[0] - 0.25) < 0.01,
              "R SPACES: activation begins from the dry sample without a discontinuity")
        monitor.set(.silent, sampleRate: rate)
        monitor.render(l.pointer, r.pointer, frames: 2048, sampleRate: rate)
        for i in 0..<2048 { l.pointer[i] = 0.25; r.pointer[i] = -0.25 }
        monitor.render(l.pointer, r.pointer, frames: 2048, sampleRate: rate)
        check(l.pointer[0] == 0.25 && r.pointer[0] == -0.25,
              "R SPACES: disabling restores a bit-identical wire")

        // Export Bypass is a parameter on the insert. The user may turn it off to deliberately
        // print the monitoring curve, while its default keeps the offline bounce bit identical.
        let insert = SpacesFXDSP()
        insert.prepare(sampleRate: rate, maximumFrames: 2048)
        insert.take(SpacesFX.PreparedPlan(phone))
        var values = SpacesFX.params.map(\.spec.defaultValue)
        values[SpacesFX.autoBypass] = 1
        let wasOffline = RenderContext.offline
        RenderContext.offline = true
        values.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            insert.process(StereoBlock(left: l.pointer, right: r.pointer, frames: 2048), KitValues(base: base))
        }
        check(l.pointer[0] == 0.25 && r.pointer[0] == -0.25,
              "R SPACES INSERT: export bypass keeps the master bounce dry")
        RenderContext.offline = wasOffline
        values.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            insert.process(StereoBlock(left: l.pointer, right: r.pointer, frames: 2048), KitValues(base: base))
        }
        check(abs(l.pointer[2047] - 0.25) > 0.02,
              "R SPACES INSERT: the master insert changes the live monitor sound")
    }
}
