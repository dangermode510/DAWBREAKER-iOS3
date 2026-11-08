import Foundation
// CPU check: 10 s of stereo through PRISM EQ at 48 kHz, 128-frame blocks (the steady state:
// the filter is designed once, then only convolved). Reports the share of one core.
enum PrismBench {
    static func run() -> [String] {
        func band(_ s: PrismShape, _ f: Double, _ g: Double, _ pl: PrismPlacement = .stereo, dyn: Bool = false) -> PrismBand {
            var b = PrismBand(); b.used = true; b.shape = s; b.frequency = f; b.gain = g; b.q = 1; b.placement = pl; b.dynamic = dyn
            return b
        }
        func patch(linear: Bool, resolution: Int) -> PrismPatch {
            var p = PrismPatch()
            p.bands[0] = band(.lowCut, 30, 0); p.bands[1] = band(.bell, 120, 4, dyn: true)
            p.bands[2] = band(.bell, 2500, -3, .mid); p.bands[3] = band(.highShelf, 9000, 2, .side)
            p.linearPhase = linear; p.resolution = resolution
            return p
        }
        let rate = 48_000.0, block = 128, seconds = 10.0
        let total = Int(rate * seconds)
        var lines: [String] = []
        let cases: [(String, Bool, Int)] = [("ZERO LATENCY", false, 1), ("LINEAR LOW", true, 0), ("LINEAR MEDIUM", true, 1),
                                             ("LINEAR HIGH", true, 2), ("LINEAR MAX", true, 3)]
        for (name, lin, res) in cases {
            let p = PrismEQProcessor()
            p.prepare(sampleRate: rate, maximumFrames: block)
            RenderContext.offline = true
            p.publish(patch(linear: lin, resolution: res), solo: nil)
            let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
            var phase = 0.0
            func fill() { for i in 0..<block { phase += 0.031; l[i] = Float(sin(phase)) * 0.3; r[i] = Float(sin(phase * 1.3)) * 0.3 } }
            fill(); p.process(StereoBlock(left: l, right: r, frames: block))     // first block designs the filter
            let start = DispatchTime.now().uptimeNanoseconds
            var n = 0
            while n < total { fill(); p.process(StereoBlock(left: l, right: r, frames: block)); n += block }
            let secs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
            l.deallocate(); r.deallocate()
            lines.append(String(format: "  %-14@ %6.3f s for 10 s = %5.2f %% of one core", name as NSString, secs, secs / seconds * 100))
        }
        RenderContext.offline = false
        return lines
    }
}
