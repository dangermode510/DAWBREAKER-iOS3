// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: immersive mixing, the pure parts (R IMMERSIVE)
//
// The panner (constant power everywhere, the speakers it should hit), the bed and fold-downs,
// the immersive master bus (placement, objects kept for ADM, master fader, speaker output),
// the binaural render (left sources louder and earlier in the left ear, head tracking turning
// the scene), the loudness meter against BS.1770's reference levels, the sample-rate converter,
// the WAV / BW64 writer and the ADM document. Pure: also run on Linux by tools/immersive/check.sh.

enum ImmersiveSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        panner(check)
        bus(check)
        binaural(check)
        loudness(check)
        resampler(check)
        files(check)
        model(check)
    }

    private static func gains(_ fill: (UnsafeMutablePointer<Float>) -> Void, count: Int) -> [Float] {
        var g = [Float](repeating: 0, count: count)
        g.withUnsafeMutableBufferPointer { fill($0.baseAddress!) }
        return g
    }
    private static func power(_ g: [Float]) -> Float { g.reduce(0) { $0 + $1 * $1 } }

    /// Twelve channels of samples with stable pointers (what the bus hands the renderers).
    private final class Channels {
        let frames: Int
        let table: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
        init(frames: Int) {
            self.frames = frames
            table = .allocate(capacity: 12)
            for c in 0..<12 {
                let p = UnsafeMutablePointer<Float>.allocate(capacity: frames)
                p.initialize(repeating: 0, count: frames)
                (table + c).initialize(to: p)
            }
        }
        deinit { for c in 0..<12 { table[c].deallocate() }; table.deallocate() }
        func fill(_ value: (Int, Int) -> Float) { for c in 0..<12 { for i in 0..<frames { table[c][i] = value(c, i) } } }
    }

    static func panner(_ check: (Bool, String) -> Void) {
        // Corners and walls land on their speakers.
        let frontLeft = gains({ ImmersivePanner.monitorPoint(x: -1, y: 1, z: 0, into: $0) }, count: 12)
        check(abs(frontLeft[0] - 1) < 1e-5 && power(frontLeft) > 0.9999, "R IMMERSIVE: front left corner = L only")
        let centre = gains({ ImmersivePanner.monitorPoint(x: 0, y: 1, z: 0, into: $0) }, count: 12)
        check(abs(centre[2] - 1) < 1e-5, "R IMMERSIVE: front centre = C only")
        let rearTopRight = gains({ ImmersivePanner.monitorPoint(x: 1, y: -1, z: 1, into: $0) }, count: 12)
        check(abs(rearTopRight[11] - 1) < 1e-5, "R IMMERSIVE: rear top right = Rtr only")
        let side = gains({ ImmersivePanner.monitorPoint(x: -1, y: 0, z: 0, into: $0) }, count: 12)
        check(abs(side[4] - 1) < 1e-5, "R IMMERSIVE: left wall middle = Ls only")
        // Constant power and never the LFE, over a grid with sizes.
        var worst: Float = 0
        var lfe: Float = 0
        for xi in 0...8 { for yi in 0...8 { for zi in 0...4 { for si in 0...2 {
            let x = Double(xi) / 4 - 1, y = Double(yi) / 4 - 1, z = Double(zi) / 4, s = Double(si) / 2
            let g = gains({ p in
                ImmersivePanner.monitorPoint(x: x, y: y, z: z, into: p)
                ImmersivePanner.applySize(s, x: x, y: y, z: z, bed: false, gains: p, count: 12)
            }, count: 12)
            worst = max(worst, abs(power(g) - 1))
            lfe = max(lfe, abs(g[3]))
            let b = gains({ p in
                ImmersivePanner.bedPoint(x: x, y: y, z: z, into: p)
                ImmersivePanner.applySize(s, x: x, y: y, z: z, bed: true, gains: p, count: 10)
            }, count: 10)
            worst = max(worst, abs(power(b) - 1))
            lfe = max(lfe, abs(b[3]))
        } } } }
        check(worst < 1e-4, "R IMMERSIVE: every position and size keeps the power at 1 (worst \(worst))")
        check(lfe == 0, "R IMMERSIVE: the panner never feeds the LFE")
        // Size spreads: a point uses few speakers, a full size reaches all eleven.
        let wide = gains({ p in
            ImmersivePanner.monitorPoint(x: 0, y: 0, z: 0.5, into: p)
            ImmersivePanner.applySize(1, x: 0, y: 0, z: 0.5, bed: false, gains: p, count: 12)
        }, count: 12)
        check(wide.enumerated().filter { $0.offset != 3 }.allSatisfy { $0.element > 0.1 }, "R IMMERSIVE: size 100% reaches every speaker")
        // The bed's top middle is heard on both top pairs, the power kept.
        let top = gains({ ImmersivePanner.bedPoint(x: -1, y: 0, z: 1, into: $0) }, count: 10)
        let heard = gains({ p in top.withUnsafeBufferPointer { ImmersivePanner.bedToMonitor($0.baseAddress!, into: p) } }, count: 12)
        check(abs(top[8] - 1) < 1e-5 && abs(heard[8] - heard[10]) < 1e-6 && abs(power(heard) - 1) < 1e-5,
              "R IMMERSIVE: the bed's Ltm plays on Ltf and Ltr at -3 dB each")
        // A default placement plays a stereo track on L and R as before.
        let d = ImmersivePlacement()
        check(d.role == .bed && d.leftX == -1 && d.rightX == 1 && d.y == 1 && d.z == 0, "R IMMERSIVE: the default placement is the front L / R pair")
        // Fold-downs: every 7.1.4 speaker reaches the layout, kept whole or folded at -3 dB.
        for layout in SpeakerLayout.allCases {
            let fold = layout.fold
            var ok = fold.count == layout.count && layout.waveOrder.count == layout.count && Set(layout.waveOrder).count == layout.count
            for c in 0..<12 where c != 3 {
                var p: Float = 0
                for out in fold { for (src, g) in out where src == c { p += g * g } }
                if abs(p - 1) > 1e-4 && abs(p - 0.5) > 1e-4 { ok = false }
            }
            check(ok, "R IMMERSIVE: \(layout.rawValue) fold-down reaches every speaker (whole or -3 dB)")
            check(layout.waveMask.nonzeroBitCount == layout.count, "R IMMERSIVE: \(layout.rawValue) WAV mask has one bit per channel")
        }
    }

    static func bus(_ check: (Bool, String) -> Void) {
        let frames = 256
        let b = ImmersiveBus(maximumFrames: 1024)
        let node = ImmersivePanNode(id: UUID(), placement: {
            var p = ImmersivePlacement(); p.role = .object; p.x = -1; p.y = 1; p.spread = 0; return p
        }())
        let l = [Float](repeating: 0.5, count: frames), r = [Float](repeating: 0.5, count: frames)
        var levels = SmoothedValue(1)
        let ones = [Float](repeating: 1, count: frames)
        var outL = [Float](repeating: 0, count: frames), outR = [Float](repeating: 0, count: frames)
        func block(_ mode: ImmersiveRenderMode, object: Int) {
            b.mode = mode
            b.begin(frames: frames, sampleRate: 48_000, playing: true)
            l.withUnsafeBufferPointer { lp in r.withUnsafeBufferPointer { rp in
                b.place(node, objectIndex: object, left: lp.baseAddress!, right: rp.baseAddress!, frames: frames, silent: false)
            } }
            ones.withUnsafeBufferPointer { g in outL.withUnsafeMutableBufferPointer { ol in outR.withUnsafeMutableBufferPointer { orr in
                b.finish(frames: frames, masterGains: g.baseAddress!, monitorLevel: &levels, monoMonitor: false,
                         outL: ol.baseAddress!, outR: orr.baseAddress!)
            } } }
        }
        block(.speakers(.l714), object: 0)
        // Both sides at the front left corner: L gets 0.5 + 0.5, nothing else.
        check(abs(b.out[0][frames - 1] - 1) < 1e-4 && abs(b.out[1][frames - 1]) < 1e-6 && abs(b.out[2][frames - 1]) < 1e-6,
              "R IMMERSIVE: an object in the front left corner plays from L only")
        block(.adm, object: 0)
        check(abs(b.objects[0][10] - 0.5) < 1e-6 && abs(b.objects[1][10] - 0.5) < 1e-6 && abs(b.bed[0][10]) < 1e-6,
              "R IMMERSIVE: ADM keeps an object's two sides as their own tracks, out of the bed")
        check(b.objectPositions[0].0 == -1 && b.objectPositions[0].1 == 1, "R IMMERSIVE: ADM records the object's position")
        // As a Bed channel at the same place it lands in the bed's L.
        block(.adm, object: -1)
        block(.adm, object: -1)        // the first block glides in from the object's gains
        check(abs(b.bed[0][frames - 1] - 1) < 1e-3, "R IMMERSIVE: a Bed channel lands in the bed's channels")
        // The stereo downmix of a centre object: −3 dB each side.
        node.target.x = 0; node.target.spread = 0
        for _ in 0..<50 { block(.stereo, object: 0) }
        check(abs(b.out[0][frames - 1] - 0.70710678) < 2e-3 && abs(b.out[1][frames - 1] - 0.70710678) < 2e-3,
              "R IMMERSIVE: the stereo downmix plays the centre at -3 dB on each side")
        // LFE send: a low tone reaches the LFE at the send's level.
        node.target.lfeDecibels = 0
        for _ in 0..<40 { block(.speakers(.l714), object: 0) }
        check(abs(b.out[3][frames - 1] - 0.5) < 0.02, "R IMMERSIVE: LFE send 0 dB passes DC at its level (\(b.out[3][frames - 1]))")
    }

    static func binaural(_ check: (Bool, String) -> Void) {
        let rate = 48_000.0, frames = 512
        let r = BinauralRenderer()
        r.prepare(sampleRate: rate)
        let chans = Channels(frames: frames)
        let left = UnsafeMutablePointer<Float>.allocate(capacity: frames), right = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        defer { left.deallocate(); right.deallocate() }
        func render(_ speaker: Int, blocks: Int) -> (l: Float, r: Float, lFirst: Int, rFirst: Int) {
            var el: Float = 0, er: Float = 0, lf = -1, rf = -1, t = 0
            r.reset()
            for _ in 0..<blocks {
                chans.fill { c, i in c == speaker && t + i == 0 ? 1 : 0 }
                r.process(inputs: UnsafePointer(chans.table), frames: frames, left: left, right: right)
                for i in 0..<frames {
                    el += left[i] * left[i]; er += right[i] * right[i]
                    if lf < 0 && abs(left[i]) > 1e-3 { lf = t + i }
                    if rf < 0 && abs(right[i]) > 1e-3 { rf = t + i }
                }
                t += frames
            }
            return (el, er, lf, rf)
        }
        // An impulse from the left surround (90° left): louder and earlier in the left ear.
        let ls = render(4, blocks: 2)
        check(ls.l > ls.r * 2 && ls.lFirst >= 0 && ls.rFirst > ls.lFirst + 10,
              "R IMMERSIVE: binaural Ls is louder and earlier in the left ear (\(ls.l) / \(ls.r), \(ls.lFirst) / \(ls.rFirst))")
        let c = render(2, blocks: 2)
        check(abs(c.l - c.r) < 1e-4 * max(c.l, 1) && c.lFirst == c.rFirst, "R IMMERSIVE: binaural centre is the same in both ears")
        // Head tracking: turned 90° left, the centre speaker is on the right.
        r.setHead(yaw: Double.pi / 2, pitch: 0, roll: 0)
        for _ in 0..<40 { _ = render(2, blocks: 1) }     // let the head settle
        let turned = render(2, blocks: 2)
        check(turned.r > turned.l * 2, "R IMMERSIVE: head tracking turns the scene (head left → centre in the right ear)")
        r.setHead(yaw: 0, pitch: 0, roll: 0)
        // Ear geometry: facing the ear no delay, opposite the most.
        let near = BinauralRenderer.earPath(direction: (0, 1, 0), ear: 0, sampleRate: rate)
        let far = BinauralRenderer.earPath(direction: (0, 1, 0), ear: 1, sampleRate: rate)
        check(near.delay < 1 && far.delay > 25 && far.delay < 40 && near.alpha > 1.9 && far.alpha < 0.3,
              "R IMMERSIVE: the head model's ITD (\(far.delay) samples) and shadow are in range")
        // Up vs down change the pinna echoes.
        let up = BinauralRenderer.earPath(direction: (0.7071, 0, 0.7071), ear: 0, sampleRate: rate)
        let level = BinauralRenderer.earPath(direction: (1, 0, 0), ear: 0, sampleRate: rate)
        check(abs(up.echoes.1 - level.echoes.1) > 0.5, "R IMMERSIVE: elevation moves the pinna echoes")
    }

    static func loudness(_ check: (Bool, String) -> Void) {
        let rate = 48_000.0
        let m = ImmersiveLoudnessMeter(sampleRate: rate)
        let frames = 4800
        let chans = Channels(frames: frames)
        var t = 0
        func feed(seconds: Double, amplitude: Float, channel: Int, hz: Double = 997) {
            let blocks = Int(seconds * rate) / frames
            for _ in 0..<blocks {
                chans.fill { c, i in c == channel ? amplitude * Float(sin(2 * Double.pi * hz * Double(t + i) / rate)) : 0 }
                m.measure(UnsafePointer(chans.table), frames: frames)
                t += frames
            }
        }
        // BS.1770: a 997 Hz sine at −20 dBFS in one front channel reads −23.0 LUFS.
        feed(seconds: 10, amplitude: 0.1, channel: 0)
        check(abs(m.integrated - (-23.0)) < 0.15 && abs(m.momentary - (-23.0)) < 0.15 && abs(m.shortTerm - (-23.0)) < 0.15,
              "R IMMERSIVE: loudness of a -20 dBFS 1 kHz sine is -23 LUFS (\(m.integrated))")
        // A surround channel weighs +1.5 dB; the LFE nothing.
        m.reset(); t = 0
        feed(seconds: 5, amplitude: 0.1, channel: 4)
        check(abs(m.integrated - (-21.5)) < 0.2, "R IMMERSIVE: surrounds are weighted +1.5 dB (\(m.integrated))")
        // BS.1770-4: the rear surrounds (135° – 150°) and the heights weigh 1.0, like the fronts.
        m.reset(); t = 0
        feed(seconds: 5, amplitude: 0.1, channel: 6)
        let rear = m.integrated
        m.reset(); t = 0
        feed(seconds: 5, amplitude: 0.1, channel: 8)
        check(abs(rear - (-23.0)) < 0.2 && abs(m.integrated - (-23.0)) < 0.2, "R IMMERSIVE: rear surrounds and heights are not weighted (\(rear), \(m.integrated))")
        m.reset(); t = 0
        feed(seconds: 2, amplitude: 0.5, channel: 3, hz: 60)
        check(m.integrated <= -119, "R IMMERSIVE: the LFE is left out of loudness")
        // Gating: a long silence after the tone doesn't pull the integrated level down.
        m.reset(); t = 0
        feed(seconds: 5, amplitude: 0.1, channel: 0)
        feed(seconds: 10, amplitude: 0, channel: 0)
        check(abs(m.integrated - (-23.0)) < 0.2, "R IMMERSIVE: silence is gated out of integrated loudness (\(m.integrated))")
        // True peak: a sine at 0.5 between samples (fs/4, 45° phase) reads its real peak, not the samples'.
        m.reset(); t = 0
        chans.fill { c, i in c == 1 ? 0.5 * Float(sin(Double.pi / 2 * Double(i) + Double.pi / 4)) : 0 }
        m.measure(UnsafePointer(chans.table), frames: frames)
        let samplePeak = 20 * log10(0.5 * sin(Double.pi / 4))
        check(m.truePeakDecibels > Float(samplePeak) + 2 && abs(m.truePeakDecibels - (-6.02)) < 0.6,
              "R IMMERSIVE: true peak finds the peak between samples (\(m.truePeakDecibels) dBTP)")
    }

    static func resampler(_ check: (Bool, String) -> Void) {
        for (from, to) in [(44_100.0, 48_000.0), (48_000.0, 96_000.0), (96_000.0, 48_000.0)] {
            let r = StreamResampler(channels: 2, inputRate: from, outputRate: to)
            let total = Int(from)            // one second
            let block = 1000
            var out: [[Float]] = [[], []]
            var made = 0
            var input = [Float](repeating: 0, count: block)
            while made < total {
                let n = min(block, total - made)
                for i in 0..<n { input[i] = 0.5 * Float(sin(2 * Double.pi * 1000 * Double(made + i) / from)) }
                let o = input.withUnsafeBufferPointer { p in r.process(frames: n) { _ in p.baseAddress! } }
                out[0] += o[0]; out[1] += o[1]
                made += n
            }
            let tail = r.process(frames: 0, final: true) { _ in input.withUnsafeBufferPointer { $0.baseAddress! } }
            out[0] += tail[0]
            let expected = Int(StreamResampler.outputLength(Int64(total), from: from, to: to))
            // Compare with the ideal sine at the new rate, away from the edges.
            var err: Float = 0
            for i in Int(to * 0.1)..<Int(to * 0.9) {
                let ideal = 0.5 * Float(sin(2 * Double.pi * 1000 * Double(i) / to))
                err = max(err, abs(out[0][i] - ideal))
            }
            check(out[0].count == expected && err < 0.002,
                  "R IMMERSIVE: \(Int(from)) → \(Int(to)) Hz keeps a 1 kHz sine (error \(err), \(out[0].count) of \(expected))")
        }
    }

    static func files(_ check: (Bool, String) -> Void) {
        let dir = FileManager.default.temporaryDirectory
        // A 7.1.4 WAV: extensible fmt with the mask, sizes right, 24-bit samples back.
        let url = dir.appendingPathComponent("immersive-selftest-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let w = try WaveWriter(url: url, channels: 12, sampleRate: 48_000, sample: .pcm24, mask: SpeakerLayout.l714.waveMask)
            let ch = (0..<12).map { c in [Float](repeating: Float(c) / 16, count: 100) }
            try ch.withUnsafeBufferPointers { p in try w.write(frames: 100) { p[$0] } }
            try w.finish()
            let d = try Data(contentsOf: url)
            func u32(_ o: Int) -> UInt32 { UInt32(d[o]) | UInt32(d[o + 1]) << 8 | UInt32(d[o + 2]) << 16 | UInt32(d[o + 3]) << 24 }
            func u16(_ o: Int) -> UInt16 { UInt16(d[o]) | UInt16(d[o + 1]) << 8 }
            let fmtAt = 12 + 8 + 28
            let dataAt = fmtAt + 8 + 40
            check(String(decoding: d[0..<4], as: UTF8.self) == "RIFF" && Int(u32(4)) == d.count - 8
                  && u16(fmtAt + 8) == 0xFFFE && u16(fmtAt + 10) == 12 && u32(fmtAt + 28) == SpeakerLayout.l714.waveMask
                  && String(decoding: d[dataAt..<dataAt + 4], as: UTF8.self) == "data" && u32(dataAt + 4) == 100 * 12 * 3,
                  "R IMMERSIVE: a 7.1.4 WAV has the extensible header, mask and sizes")
            let s = dataAt + 8 + 5 * 3       // frame 0, channel 5
            let v = Int32(bitPattern: (UInt32(d[s]) | UInt32(d[s + 1]) << 8 | UInt32(d[s + 2]) << 16) << 8) >> 8
            check(abs(Double(v) / 8_388_607 - 5.0 / 16) < 1e-6, "R IMMERSIVE: 24-bit samples are written in order")
        } catch { check(false, "R IMMERSIVE: WAV write failed: \(error)") }
        // ADM: chna has one 40-byte entry per track, the XML names every object and block.
        let objects = [ADMObject(name: "Vox L", blocks: [ADMBlock(start: 0, length: 48_000, x: -0.5, y: 1, z: 0, size: 0),
                                                         ADMBlock(start: 48_000, length: 48_000, x: 0.5, y: 0, z: 1, size: 0.2)]),
                       ADMObject(name: "Vox R & <Dbl>", blocks: [])]
        let chna = ADMDocument.chna(objectCount: 2)
        check(chna.count == 4 + 12 * 40 && chna[4] == 1 && String(decoding: chna[6..<18], as: UTF8.self) == "ATU_00000001",
              "R IMMERSIVE: chna lists the 10 bed tracks and 2 objects")
        let xml = ADMDocument.xml(title: "Song", sampleRate: 48_000, totalFrames: 96_000, objects: objects)
        check(xml.contains("typeDefinition=\"DirectSpeakers\"") && xml.contains("<speakerLabel>U+090</speakerLabel>")
              && xml.contains("AB_00031001_00000002") && xml.contains("rtime=\"00:00:01.00000\"")
              && xml.contains("Vox R &amp; &lt;Dbl&gt;") && xml.contains("<audioTrackUID UID=\"ATU_0000000c\"")
              && xml.contains("<cartesian>1</cartesian>") && xml.contains("<frequency typeDefinition=\"lowPass\">120</frequency>"),
              "R IMMERSIVE: the ADM XML has the bed, objects, blocks and track UIDs")
        check(ADMDocument.time(48_000 * 3661 + 24_000, rate: 48_000) == "01:01:01.50000", "R IMMERSIVE: ADM times are hh:mm:ss.zzzzz")
    }

    static func model(_ check: (Bool, String) -> Void) {
        // Placements survive a save and clamp what they read.
        var p = ImmersivePlacement()
        p.role = .object; p.x = -0.25; p.y = -0.5; p.z = 0.75; p.size = 0.3; p.spread = 0.2; p.lfeDecibels = -6
        if let data = try? JSONEncoder().encode(p), let back = try? JSONDecoder().decode(ImmersivePlacement.self, from: data) {
            check(back == p, "R IMMERSIVE: a placement survives a save")
        } else { check(false, "R IMMERSIVE: a placement survives a save") }
        if let back = try? JSONDecoder().decode(ImmersivePlacement.self, from: Data("{\"x\":4,\"z\":-1}".utf8)) {
            check(back.x == 1 && back.z == 0 && back.role == .bed, "R IMMERSIVE: an old or odd placement reads clamped with defaults")
        } else { check(false, "R IMMERSIVE: an old or odd placement reads clamped with defaults") }
        var q = ImmersivePlacement()
        for axis in ImmersiveAxis.allCases { q.set(axis, 99); check(q.value(axis) == axis.range.upperBound, "R IMMERSIVE: \(axis.label) clamps to its range") }
        check(ImmersiveChannels.maxObjectChannels == 59 && ImmersiveChannels.bedCount + ImmersiveChannels.maxObjects == 128,
              "R IMMERSIVE: 10 bed channels + 118 objects = the 128 tracks of an Atmos master")
        var o = ImmersiveExportOptions()
        o.sampleRate = 44_100
        check(o.outputRate(projectRate: 44_100) == 48_000 && o.sample == .pcm24, "R IMMERSIVE: ADM exports are 24-bit at 48 or 96 kHz")
        o.kind = .multichannel; o.sampleRate = 0
        check(o.outputRate(projectRate: 44_100) == 44_100, "R IMMERSIVE: other immersive exports can keep the project rate")
    }
}
