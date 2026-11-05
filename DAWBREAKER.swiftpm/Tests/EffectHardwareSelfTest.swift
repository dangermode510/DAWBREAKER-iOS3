// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: every effect control does what its hardware does (2026-11-04 audit)
//
// Real processors, real blocks (128 frames at 48 kHz). Each check is one gap the audit found:
// a control that did nothing in some state, a meter or lamp that read the wrong thing, or DSP
// that did not behave like the hardware the module is modelled on.

@MainActor extension SelfTest {
    /// Runs `seconds` of a generated signal through a module; returns every output sample (left).
    static func runModule(_ m: AudioProcessor, seconds: Double, rate: Double = 48_000,
                          perBlock: ((Int) -> Void)? = nil, signal: (Int) -> Float) -> [Float] {
        let block = 128
        m.prepare(sampleRate: rate, maximumFrames: block)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        var out: [Float] = []
        let total = Int(seconds * rate)
        out.reserveCapacity(total)
        var n = 0, b = 0
        while n < total {
            for i in 0..<block { let x = signal(n + i); l[i] = x; r[i] = x }
            perBlock?(b)
            m.process(StereoBlock(left: l, right: r, frames: block))
            for i in 0..<block { out.append(l[i]) }
            n += block; b += 1
        }
        return out
    }

    /// RMS gain (dB) of a sine through a module, measured over the second half.
    static func moduleGain(_ m: AudioProcessor, hz: Double, amplitude: Float = 0.25) -> Double {
        let rate = 48_000.0
        let out = runModule(m, seconds: 0.5) { amplitude * Float(sin(2 * Double.pi * hz * Double($0) / rate)) }
        let tail = out[(out.count / 2)...]
        let rms = (tail.reduce(0.0) { $0 + Double($1 * $1) } / Double(tail.count)).squareRoot()
        return 20 * log10(max(rms, 1e-12) / (Double(amplitude) / 2.0.squareRoot()))
    }

    static func effectHardwareRegressions(_ check: (Bool, String) -> Void) {
        // SYNC keys: the TIME / RATE knob keeps working while synced.
        do {
            let f = FlangeModule.descriptor.parameters[FlangeModule.I.rate]
            check(FlangeModule.syncIndex(rate: Float(f.minimum)) == 0 && FlangeModule.syncIndex(rate: Float(f.maximum)) == FlangeModule.syncNames.count - 1,
                  "R FLANGE SYNC: RATE must pick the note value (4 BARS … 1/16) along its travel while SYNC is lit")
            let echo = ApprovedFaces.layout(for: "danger.echo")?.knobs.first { $0.id == "echo.time" }
            let tape = ApprovedFaces.layout(for: "danger.tapeecho")?.knobs.first { $0.id == "tape.time" }
            let motion = ApprovedFaces.layout(for: "danger.motion")?.knobs.first { $0.id == "motion.rate" }
            check(echo?.sync?.id == "echo.sync" && tape?.sync?.id == "tape.sync" && motion?.sync?.id == "motion.sync",
                  "R SYNC KNOBS: ECHO / TAPE ECHO TIME and MOTION RATE must pick the note value while SYNC is lit")
        }

        // OVER's DRIVE meter reads the drive, SWEEP's lamp blinks with the LFO.
        do {
            let over = ApprovedFaces.layout(for: "danger.over")
            if case .readoutVU? = over?.needles.first?.source {} else { check(false, "R OVER: the DRIVE meter must read the drive stage, not the output") }
            check(ApprovedFaces.layout(for: "danger.sweep")?.lfoLamps.count == 1, "R SWEEP: the SWEEP lamp must blink with the LFO")
            func driveDB(_ drive: Double) -> Float {
                let m = OverModule(descriptor: OverModule.descriptor)
                m.setParameter("over.drive", value: drive)
                _ = runModule(m, seconds: 0.4) { 0.2 * Float(sin(2 * Double.pi * 1000 * Double($0) / 48_000)) }
                var t = ModuleTelemetry(); m.publishTelemetry(into: &t); return t.readout
            }
            let lo = driveDB(0), hi = driveDB(10)
            check(hi > lo + 20, "R OVER: the DRIVE meter must rise with DRIVE (\(lo) → \(hi) dB)")
        }

        // PULSE FX keeps gating with the transport stopped (never frozen on a closed step).
        do {
            let was = ModuleClock.host
            let clock = HostClockBox(); clock.tempo = 120; clock.playing = false; clock.beat = 0
            ModuleClock.host = clock
            let m = PulseModule(descriptor: PulseModule.descriptor)
            let out = runModule(m, seconds: 1.0) { _ in 0.5 }
            ModuleClock.host = was
            let last = out.suffix(24_000)
            let open = last.filter { $0 > 0.4 }.count, shut = last.filter { $0 < 0.05 }.count
            check(open > 2000 && shut > 2000, "R PULSE FX: with the transport stopped the gate must keep running at the song tempo")
        }

        // SPACE: SIZE moves the walls (a bigger room's reflections arrive later, its tail lasts longer).
        do {
            func centroid(size: Double) -> Double {
                let m = SpaceModule(descriptor: SpaceModule.descriptor)
                m.setParameter("space.size", value: size); m.setParameter("space.predelay", value: 0); m.setParameter("space.mix", value: 100)
                let out = runModule(m, seconds: 1.5) { $0 == 4800 ? 1 : 0 }      // the impulse after the glide settles
                var e = 0.0, t = 0.0
                for i in 4800..<out.count { let x = Double(out[i] * out[i]); e += x; t += x * Double(i - 4800) }
                return e > 0 ? t / e : 0
            }
            let small = centroid(size: 0), big = centroid(size: 10)
            check(big > small * 1.5, "R SPACE: SIZE must change the room (energy centre \(Int(small)) → \(Int(big)) samples)")
        }

        // SCULPT: proportional Q (a big boost is narrower than a small one).
        do {
            func spread(_ g: Double) -> Double {
                func at(_ hz: Double) -> Double {
                    let m = SculptModule(descriptor: SculptModule.descriptor)
                    m.setParameter("sculpt.hm.gain", value: g); m.setParameter("sculpt.hm.freq", value: 1500)
                    return moduleGain(m, hz: hz)
                }
                return at(3000) / at(1500)        // share of the boost left an octave up
            }
            let small = spread(3), big = spread(15)
            check(big < small - 0.05, "R SCULPT: bells must narrow as the gain grows (proportional Q: \(small) vs \(big))")
        }

        // BANDPRESS: turning a crossover never clicks.
        do {
            let m = BandPressModule(descriptor: BandPressModule.descriptor)
            let out = runModule(m, seconds: 0.5, perBlock: { b in
                m.setParameter("bandpress.lowx", value: b % 2 == 0 ? 120 : 600)
            }) { 0.3 * Float(sin(2 * Double.pi * 440 * Double($0) / 48_000)) }
            var worst: Float = 0
            for i in 1..<out.count { worst = max(worst, abs(out[i] - out[i - 1])) }
            check(worst < 0.12, "R BANDPRESS: moving LOW X must not click (largest step \(worst))")
        }

        // Console E: touching a band's FREQ / Q picks the band EQ SOLO auditions.
        check(CEPanelScale.soloBand(for: .hfFrequency) == 0 && CEPanelScale.soloBand(for: .hmfQ) == 1
              && CEPanelScale.soloBand(for: .lmfFrequency) == 2 && CEPanelScale.soloBand(for: .lfFrequency) == 3
              && CEPanelScale.soloBand(for: .hfGain) == nil,
              "R CONSOLE E: EQ SOLO must audition the band whose FREQ / Q was touched")

        // PRISM EQ opens: loading it opens its window, with a running instance, even on a
        // track whose plug-ins were left unloaded.
        do {
            check(Session.opensWindowOnLoad(.internalModule(typeID: PrismEQStock.descriptor.typeID))
                  && !Session.opensWindowOnLoad(.internalModule(typeID: RedClipStock.descriptor.typeID))
                  && !Session.opensWindowOnLoad(.internalModule(typeID: "danger.press")),
                  "R PRISM EQ: it must open its window when loaded (Console E / Red Clip show in the bay)")
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-FX-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
            if let tid = s.project.tracks.first?.id {
                s.loadEffect(typeID: PrismEQStock.descriptor.typeID, channelID: tid, into: nil)
                let slot = s.project.track(tid)?.rack.quickLoaded.first { $0.source.internalTypeID == PrismEQStock.descriptor.typeID }
                check(slot != nil && s.openPluginWindows.last == slot?.instanceID && s.pluginDockContent == .window(slot!.instanceID),
                      "R PRISM EQ: adding it must open its window in the Plug-ins dock")
                if let slot {
                    check(s.engine.stockInstance(for: slot.instanceID) is PrismEQInstance, "R PRISM EQ: its window must have a running instance")
                    s.closePluginWindow(slot.instanceID)
                    s.engine.deferredPluginTracks.insert(tid)
                    s.engine.apply(s.project)
                    s.openPluginWindow(slot.instanceID)
                    check(!s.engine.deferredPluginTracks.contains(tid), "R PRISM EQ: opening it must load a deferred track's plug-ins")
                }
            }
        }
    }
}
