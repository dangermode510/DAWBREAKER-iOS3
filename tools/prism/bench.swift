import Foundation
// CPU and memory check: 10 s of stereo through PRISM EQ at 48 kHz, 128-frame blocks (the steady
// state: filters designed once, then only run). Reports the share of one core (thread CPU time, best of five) and
// what one instance holds in memory in each mode.
enum PrismBench {
    static func run() -> [String] {
        func band(_ s: PrismShape, _ f: Double, _ g: Double, _ pl: PrismPlacement = .stereo, dyn: Bool = false) -> PrismBand {
            var b = PrismBand(); b.used = true; b.shape = s; b.frequency = f; b.gain = g; b.q = 1; b.placement = pl; b.dynamic = dyn
            return b
        }
        func base() -> PrismPatch {
            var p = PrismPatch()
            p.bands[0] = band(.lowCut, 30, 0); p.bands[1] = band(.bell, 120, 4, dyn: true)
            p.bands[2] = band(.bell, 2500, -3, .mid); p.bands[3] = band(.highShelf, 9000, 2, .side)
            return p
        }
        func full() -> PrismPatch {
            // Every band in use: 24 bands, four of them dynamic, one spectral, BRICKWALL cuts.
            var p = PrismPatch()
            let shapes: [PrismShape] = [.bell, .lowShelf, .highShelf, .notch, .bandPass, .tiltShelf, .flatTilt, .allPass]
            for i in 0..<PrismPatch.bandCount {
                let f = 30 * pow(600, Double(i) / Double(PrismPatch.bandCount - 1))
                p.bands[i] = band(shapes[i % shapes.count], f, i % 2 == 0 ? 3 : -3, PrismPlacement.allCases[i % 5], dyn: i % 6 == 1)
            }
            p.bands[0] = band(.lowCut, 25, 0); p.bands[0].slope = PrismBand.brickwall
            p.bands[23] = band(.highCut, 19_000, 0); p.bands[23].slope = PrismBand.brickwall
            return p
        }
        let rate = 48_000.0, block = 128, seconds = 10.0
        let total = Int(rate * seconds)
        var lines: [String] = []
        let sourceFrames = Int(rate)
        let srcL = UnsafeMutablePointer<Float>.allocate(capacity: sourceFrames), srcR = UnsafeMutablePointer<Float>.allocate(capacity: sourceFrames)
        defer { srcL.deallocate(); srcR.deallocate() }
        var ph = 0.0
        for i in 0..<sourceFrames { ph += 0.031; srcL[i] = Float(sin(ph)) * 0.3; srcR[i] = Float(sin(ph * 1.3)) * 0.3 }
        let cases: [(String, (inout PrismPatch) -> Void)] = [
            ("ZERO LATENCY", { _ in }),
            ("NATURAL", { $0.naturalPhase = true }),
            ("WARM", { $0.character = 2 }),
            ("LINEAR LOW", { $0.linearPhase = true; $0.resolution = 0 }),
            ("LINEAR MEDIUM", { $0.linearPhase = true; $0.resolution = 1 }),
            ("LINEAR HIGH", { $0.linearPhase = true; $0.resolution = 2 }),
            ("LINEAR MAX", { $0.linearPhase = true; $0.resolution = 3 }),
            ("SPECTRAL", { $0.bands[1].spectral = true }),
            ("MAX+SPECTRAL", { $0.linearPhase = true; $0.resolution = 3; $0.bands[1].spectral = true }),
            ("24 BANDS", { $0 = full() }),
            ("24 B NATURAL", { $0 = full(); $0.naturalPhase = true; $0.character = 1 }),
            ("24 B LIN MAX", { $0 = full(); $0.linearPhase = true; $0.resolution = 3 })
        ]
        for (name, edit) in cases {
            var best = Double.infinity
            var memory = 0
            for _ in 0..<5 {
                var patch = base()
                edit(&patch)
                let p = PrismEQProcessor()
                p.prepare(sampleRate: rate, maximumFrames: block)
                RenderContext.offline = true
                p.publish(patch, solo: nil)
                let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
                var at = 0
                func fill() {
                    // The test signal is made once up front, so only the EQ is timed.
                    l.update(from: srcL + at, count: block)
                    r.update(from: srcR + at, count: block)
                    at += block
                    if at + block > sourceFrames { at = 0 }
                }
                // The first blocks design the filters and fade into the mode.
                for _ in 0..<8 { fill(); p.process(StereoBlock(left: l, right: r, frames: block)) }
                let start = cpuSeconds()
                var n = 0
                while n < total { fill(); p.process(StereoBlock(left: l, right: r, frames: block)); n += block }
                best = min(best, cpuSeconds() - start)
                memory = p.memoryBytes
                l.deallocate(); r.deallocate()
            }
            lines.append(String(format: "  %-14@ %5.2f %% of one core, %6.0f KB", name as NSString, best / seconds * 100, Double(memory) / 1024))
        }
        RenderContext.offline = false
        return lines
    }

    /// CPU time this thread has used (time it spends switched out does not count).
    static func cpuSeconds() -> Double {
        var t = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t)
        return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9
    }

    /// The worst share of one core over every case (the 2 % rule).
    static func worst(_ lines: [String]) -> Double {
        lines.compactMap { line -> Double? in
            guard let r = line.range(of: "%") else { return nil }
            return Double(line[..<r.lowerBound].split(separator: " ").last ?? "")
        }.max() ?? 0
    }
}
