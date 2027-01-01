// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: PRISM EQ
//
// Sines through the real processor in 128-frame blocks at 48 kHz: the measured gain must match
// the curve the face draws, a fresh EQ must be a straight wire, mid/side bands must leave the
// other half alone, dynamic bands must move only when the band is loud, and patches must
// survive a save.

extension SelfTest {
    /// RMS gain in dB (left, right) of a sine through the EQ, measured after it settles.
    static func prismGain(_ patch: PrismPatch, hz: Double, amplitude: Float = 0.5, rightSign: Float = 1,
                          solo: Int? = nil, seconds: Double = 0.6,
                          automation: [(ParameterID, Double)] = [], lanes: Set<ParameterID>? = nil) -> (left: Double, right: Double) {
        let rate = 48_000.0, block = 128
        let p = PrismEQProcessor()
        p.prepare(sampleRate: rate, maximumFrames: block)
        p.publish(patch, solo: solo)
        p.mailbox.setAutomated(lanes ?? Set(automation.map { $0.0 }))
        for (id, v) in automation { p.setParameter(id, value: v) }
        let total = Int(seconds * rate)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        var inSum = 0.0, outL = 0.0, outR = 0.0
        var n = 0
        while n < total {
            for i in 0..<block {
                let x = amplitude * Float(sin(2 * Double.pi * hz * Double(n + i) / rate))
                l[i] = x; r[i] = rightSign * x
            }
            let measuring = n >= total / 2
            if measuring { for i in 0..<block { inSum += Double(l[i] * l[i]) } }
            p.process(StereoBlock(left: l, right: r, frames: block))
            if measuring { for i in 0..<block { outL += Double(l[i] * l[i]); outR += Double(r[i] * r[i]) } }
            n += block
        }
        func dB(_ a: Double) -> Double { 10 * log10(max(a / max(inSum, 1e-30), 1e-30)) }
        return (dB(outL), dB(outR))
    }

    static func prismEQRegressions(_ check: (Bool, String) -> Void) {
        func band(_ shape: PrismShape, _ f: Double, gain: Double = 0, q: Double = 1, slope: Int = 24,
                  placement: PrismPlacement = .stereo) -> PrismBand {
            var b = PrismBand()
            b.used = true; b.shape = shape; b.frequency = f; b.gain = gain; b.q = q; b.slope = slope; b.placement = placement
            return b
        }

        // A fresh EQ is a straight wire.
        let flat = prismGain(PrismPatch(), hz: 1000)
        check(abs(flat.left) < 0.01 && abs(flat.right) < 0.01, "R PRISM EQ: a fresh EQ must not change the sound (got \(flat.left) dB)")

        // Measured = drawn, for every shape.
        let cases: [(PrismBand, [Double])] = [
            (band(.bell, 1000, gain: 6, q: 1), [1000, 300, 3000]),
            (band(.bell, 250, gain: -9, q: 4), [250, 200]),
            (band(.lowShelf, 200, gain: 6, q: 0.707), [40, 200, 2000]),
            (band(.highShelf, 5000, gain: -6, q: 0.707), [12_000, 5000, 500]),
            (band(.lowCut, 200, q: 0.707, slope: 24), [100, 200, 1000]),
            (band(.lowCut, 200, q: 0.707, slope: 18), [100, 400]),
            (band(.highCut, 2000, q: 0.707, slope: 12), [4000, 2000]),
            (band(.highCut, 2000, q: 0.707, slope: 6), [8000]),
            (band(.notch, 1000, q: 4), [700, 1500]),
            (band(.bandPass, 1000, q: 1), [1000, 300]),
            (band(.tiltShelf, 1000, gain: 6, q: 0.707), [60, 1000, 12_000])
        ]
        for (b, freqs) in cases {
            var patch = PrismPatch()
            patch.bands[0] = b
            for f in freqs {
                let drawn = PrismEQMath.magnitudeDB(b, gainDB: PrismEQMath.staticGain(b, scale: 100), at: f, sampleRate: 48_000)
                let heard = prismGain(patch, hz: f).left
                check(abs(drawn - heard) < 0.35, "R PRISM EQ: \(b.shape.label) \(Int(b.frequency)) Hz at \(Int(f)) Hz must sound like it is drawn (drawn \(drawn), heard \(heard))")
            }
        }
        // Spot values a user would expect.
        let bell = band(.bell, 1000, gain: 6, q: 1)
        check(abs(PrismEQMath.magnitudeDB(bell, gainDB: 6, at: 1000, sampleRate: 48_000) - 6) < 0.01, "R PRISM EQ: a +6 dB bell must read +6 dB at its frequency")
        let cut = band(.lowCut, 200, q: 0.707, slope: 24)
        check(abs(PrismEQMath.magnitudeDB(cut, gainDB: 0, at: 100, sampleRate: 48_000) - -24) < 1.2, "R PRISM EQ: a 24 dB/oct low cut must be about −24 dB an octave below")
        check(abs(PrismEQMath.magnitudeDB(cut, gainDB: 0, at: 200, sampleRate: 48_000) - -3.01) < 0.1, "R PRISM EQ: a cut must be −3 dB at its frequency (Q 0.707)")
        var steep = cut; steep.slope = 96
        check(PrismEQMath.magnitudeDB(steep, gainDB: 0, at: 100, sampleRate: 48_000) < -90, "R PRISM EQ: 96 dB/oct must be about −96 dB an octave below")

        // Gain scale and output.
        var scaled = PrismPatch(); scaled.bands[0] = bell; scaled.gainScale = 50; scaled.outputGain = -3
        check(abs(prismGain(scaled, hz: 1000).left - 0) < 0.3, "R PRISM EQ: SCALE 50 % halves the bell (+3) and OUTPUT −3 brings it back to 0 dB")

        // Disabled bands are a wire.
        var off = PrismPatch(); off.bands[0] = bell; off.bands[0].enabled = false
        check(abs(prismGain(off, hz: 1000).left) < 0.05, "R PRISM EQ: a band switched off must not change the sound")

        // Mid / side / left / right placement.
        var side = PrismPatch(); side.bands[0] = band(.bell, 1000, gain: 12, q: 1, placement: .side)
        let mono = prismGain(side, hz: 1000)
        check(abs(mono.left) < 0.05 && abs(mono.right) < 0.05, "R PRISM EQ: a side band must leave a mono signal alone")
        let wide = prismGain(side, hz: 1000, rightSign: -1)
        check(abs(wide.left - 12) < 0.4 && abs(wide.right - 12) < 0.4, "R PRISM EQ: a side band must shape an out-of-phase signal (got \(wide.left))")
        var mid = PrismPatch(); mid.bands[0] = band(.bell, 1000, gain: 6, q: 1, placement: .mid)
        let midMono = prismGain(mid, hz: 1000)
        check(abs(midMono.left - 6) < 0.4 && abs(midMono.right - 6) < 0.4, "R PRISM EQ: a mid band must shape a mono signal")
        var left = PrismPatch(); left.bands[0] = band(.bell, 1000, gain: 6, q: 1, placement: .left)
        let lr = prismGain(left, hz: 1000)
        check(abs(lr.left - 6) < 0.4 && abs(lr.right) < 0.05, "R PRISM EQ: a left band must leave the right channel alone")

        // Dynamic EQ: cuts only when the band is loud.
        var dyn = PrismPatch()
        dyn.bands[0] = band(.bell, 1000, gain: 0, q: 1)
        dyn.bands[0].dynamic = true; dyn.bands[0].dynamicRange = -12; dyn.bands[0].threshold = -30
        let loud = prismGain(dyn, hz: 1000, amplitude: 0.5)
        let quiet = prismGain(dyn, hz: 1000, amplitude: 0.001)
        check(loud.left < -6, "R PRISM EQ: a dynamic band must cut a loud signal in its range (got \(loud.left) dB)")
        check(abs(quiet.left) < 0.3, "R PRISM EQ: a dynamic band must leave a quiet signal alone (got \(quiet.left) dB)")
        let elsewhere = prismGain(dyn, hz: 8000, amplitude: 0.5)
        check(elsewhere.left > -1, "R PRISM EQ: a dynamic band must not react to loud sound outside its range (got \(elsewhere.left) dB)")

        // Solo plays only the band's range.
        var solo = PrismPatch(); solo.bands[0] = band(.bell, 1000, gain: 0, q: 2)
        check(prismGain(solo, hz: 100, solo: 0).left < -20 && abs(prismGain(solo, hz: 1000, solo: 0).left) < 1,
              "R PRISM EQ: SOLO must pass the band's frequency and drop the rest")

        // Saved state.
        var saved = PrismPatch()
        saved.bands[3] = band(.highCut, 9000, q: 1.2, slope: 48, placement: .mid)
        saved.bands[7] = bell; saved.bands[7].dynamic = true
        saved.outputGain = -2.5; saved.analyzer = 2
        saved.linearPhase = true; saved.resolution = 3; saved.bands[7].externalKey = true
        if let data = try? JSONEncoder().encode(saved), let back = try? JSONDecoder().decode(PrismPatch.self, from: data) {
            check(back == saved, "R PRISM EQ: a patch must survive a save unchanged")
        } else {
            check(false, "R PRISM EQ: a patch must encode and decode")
        }
        let partial = #"{"bands":[{"used":true,"shape":0,"frequency":99999,"gain":80}],"outputGain":3}"#
        if let p = try? JSONDecoder().decode(PrismPatch.self, from: Data(partial.utf8)) {
            check(p.bands.count == PrismPatch.bandCount && p.bands[0].frequency == PrismBand.maxFrequency && p.bands[0].gain == PrismBand.maxGain
                  && p.outputGain == 3 && p.bands[0].attack == 50 && p.bands[0].release == 50 && !p.bands[0].triggerFree, "R PRISM EQ: older or partial patches must load with defaults and clamped values")
        } else {
            check(false, "R PRISM EQ: a partial patch must decode")
        }

        // Automation: parameter IDs, values riding over the face, and lanes handing back.
        var idsOK = true
        for i in 0..<PrismParam.count where PrismParam.index(of: PrismParam.id(index: i)) != i { idsOK = false }
        check(idsOK && PrismParam.id(band: 2, .gain).rawValue == "prismeq.3.gain", "R PRISM EQ: every automation ID must map to its own parameter")
        check(PrismParam.index(of: "prismeq.25.freq") == nil && PrismParam.index(of: "prismeq.0.gain") == nil
              && PrismParam.index(of: "trim.input") == nil && PrismParam.index(of: "prismeq.3.x") == nil,
              "R PRISM EQ: unknown automation IDs must be ignored")
        check(PrismParam.spec(PrismParam.id(band: 0, .freq))?.taper == .logarithmic && PrismParam.spec(PrismParam.output)?.unit == .decibels,
              "R PRISM EQ: automation ranges come from the parameter map")
        var auto = PrismPatch(); auto.bands[0] = band(.bell, 1000, gain: 0, q: 1)
        let gainID = PrismParam.id(band: 0, .gain)
        let ridden = prismGain(auto, hz: 1000, automation: [(gainID, 6)])
        check(abs(ridden.left - 6) < 0.35, "R PRISM EQ: an automated GAIN must play over the face's value (got \(ridden.left))")
        let handedBack = prismGain(auto, hz: 1000, automation: [(gainID, 6)], lanes: [])
        check(abs(handedBack.left) < 0.05, "R PRISM EQ: without a lane the face's value must play again")
        let movedFreq = prismGain(auto, hz: 4000, automation: [(gainID, 6), (PrismParam.id(band: 0, .freq), 4000)])
        check(abs(movedFreq.left - 6) < 0.35, "R PRISM EQ: an automated FREQ must move the band")
        let switchedOff = prismGain(auto, hz: 1000, automation: [(gainID, 6), (PrismParam.id(band: 0, .on), 0)])
        check(abs(switchedOff.left) < 0.05, "R PRISM EQ: automating ON to 0 must switch the band off")
        let louder = prismGain(PrismPatch(), hz: 1000, automation: [(PrismParam.output, -6)])
        check(abs(louder.left - -6) < 0.1, "R PRISM EQ: automated OUTPUT must change the level")
        check(PrismParam.specs(for: auto).map(\.id).contains(gainID) && !PrismParam.specs(for: auto).map(\.id).contains(PrismParam.id(band: 1, .gain)),
              "R PRISM EQ: lanes offer the bands in use only")
        var sample = [Double](repeating: .nan, count: PrismParam.count)
        sample[PrismParam.index(of: gainID) ?? 0] = 4
        let shownPatch = PrismParam.applying(sample, to: auto)
        check(shownPatch.bands[0].gain == 4, "R PRISM EQ: the face must draw automated values")

        // In the catalog and loadable into a rack.
        check(StockCatalog.descriptor(for: PrismEQStock.descriptor.typeID)?.category == .eq, "R PRISM EQ: must be listed as a built-in EQ")
        var rack = Rack()
        let added = try? rack.add(typeID: PrismEQStock.descriptor.typeID)
        check(added != nil, "R PRISM EQ: must load into a rack slot")
        let model = PrismEQModel()
        let i = model.addBand(frequency: 20, gain: 0)
        check(i == 0 && model.patch.bands[0].shape == .lowCut, "R PRISM EQ: a band added at the bottom must start as a low cut")
        model.addBand(frequency: 1000, gain: 4)
        check(model.patch.bands[1].shape == .bell && abs(model.patch.bands[1].gain - 4) < 1e-9, "R PRISM EQ: a band added in the middle must be a bell at the tapped gain")
        check(model.patch.bands[0].q == 0.75 && model.patch.bands[1].q == 0.75, "R PRISM EQ: every new band uses Q 0.75")
        model.setBand(0, "Q") { $0.q = 2.5 }
        let original = model.patch.bands[0]
        let edgeBands: [(Double, PrismShape)] = [(60, .lowShelf), (12_000, .highShelf), (18_000, .highCut)]
        for (frequency, shape) in edgeBands {
            if let slot = model.addBand(frequency: frequency, gain: 4) {
                check(model.patch.bands[slot].shape == shape && model.patch.bands[slot].q == 0.75,
                      "R PRISM EQ: new shelf and cut bands also use Q 0.75")
            } else { check(false, "R PRISM EQ: must add in a free slot") }
        }
        check(model.patch.bands[0] == original, "R PRISM EQ: adding a band must preserve an existing custom Q")
        if let patch = try? JSONDecoder().decode(PrismPatch.self, from: JSONEncoder().encode(model.patch)) {
            check(patch == model.patch, "R PRISM EQ: new and custom Q values survive recall")
        } else { check(false, "R PRISM EQ: cannot save and reopen the patch") }
        let legacy = try? JSONDecoder().decode(PrismBand.self, from: Data("{\"used\":true}".utf8))
        check(legacy?.q == 0.707, "R PRISM EQ: legacy bands without recorded Q retain their original default")
    }

    /// PRISM EQ in a real Session: face edits land in the project, undo / redo bring them
    /// back, a drag is one undo step, lanes list its parameters and latch writes them.
    @MainActor static func prismEQSessionRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-SelfTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = AudioEngine()
        let s = Session(engine: engine, store: ProjectStore(root: folder))
        var t = Track(name: "EQ", kind: .audio)
        guard let slot = try? t.rack.add(typeID: PrismEQStock.descriptor.typeID) else {
            check(false, "R PRISM EQ UNDO: must load into a track"); return
        }
        s.edit("Self-test EQ") { $0.tracks.append(t) }
        guard let eq = engine.stockInstance(for: slot.instanceID) as? PrismEQInstance else {
            check(false, "R PRISM EQ UNDO: the engine must make the EQ instance"); return
        }
        func saved() -> PrismPatch { PrismEQStock.patch(from: s.project.track(t.id)?.rack.slot(withInstance: slot.instanceID)?.slot.auState) }

        eq.model.addBand(frequency: 1000, gain: 3)
        check(saved().bands[0].used && saved().bands[0].gain == 3 && saved().bands[0].q == 0.75, "R PRISM EQ UNDO: a face edit and default Q must land in the project")
        check(s.history.undoLabel == "Add EQ band", "R PRISM EQ UNDO: adding a band must be one undo step (got \(s.history.undoLabel))")

        // A drag: many moves, one step.
        eq.model.beginGesture()
        for g in stride(from: 3.0, through: 9.0, by: 1.0) { eq.model.setBand(0, "GAIN") { $0.gain = g } }
        eq.model.endGesture()
        check(saved().bands[0].gain == 9 && s.history.undoLabel.hasPrefix("EQ band 1"), "R PRISM EQ UNDO: a drag must be one undo step")
        s.undo()
        check(eq.model.patch.bands[0].gain == 3, "R PRISM EQ UNDO: undo must put the whole drag back on the face (got \(eq.model.patch.bands[0].gain))")
        s.redo()
        check(eq.model.patch.bands[0].gain == 9, "R PRISM EQ UNDO: redo must bring the drag back")
        s.undo(); s.undo()
        check(!eq.model.patch.bands[0].used, "R PRISM EQ UNDO: undoing the first edit must leave a flat EQ")
        s.redo()
        check(eq.model.patch.bands[0].used && eq.model.patch.bands[0].q == 0.75, "R PRISM EQ UNDO: redo must bring the band and its Q back")

        // Automation lanes list the band; latch writes it while playing.
        let gainID = PrismParam.id(band: 0, .gain)
        let targets = s.project.track(t.id)?.automationTargets ?? []
        check(targets.contains(.parameter(instance: slot.instanceID, id: gainID)), "R PRISM EQ AUTOMATION: lanes must offer the bands in use")
        if let track = s.project.track(t.id) {
            check(AutomationTarget.parameter(instance: slot.instanceID, id: gainID).range(in: track) == -36...36
                  && AutomationTarget.parameter(instance: slot.instanceID, id: gainID).label(in: track).hasSuffix("BAND 1 GAIN"),
                  "R PRISM EQ AUTOMATION: lanes must know the range and name")
        }
        s.addAutomationPoint(trackID: t.id, target: .parameter(instance: slot.instanceID, id: gainID), beat: 0, value: -6)
        check(s.project.track(t.id)?.lane(for: .parameter(instance: slot.instanceID, id: gainID))?.points.count == 1,
              "R PRISM EQ AUTOMATION: a point drawn on an EQ lane must be kept")
    }
}
