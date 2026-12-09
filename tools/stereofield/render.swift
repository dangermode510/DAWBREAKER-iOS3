// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// The vectorscope's three views drawn on Linux from the same code the iPad view uses
// (StereoScopeLayout, StereoScopeStyle, StereoFieldLevelShape, StereoScopePhosphor,
// StereoFieldMeters): a song-like stereo test signal is fed a display frame at a time, then
// each view is written as an SVG (grid, labels, keys, level shape, marks) with the phosphor's
// pixels beside it (raw RGBA) for render.py to turn into a picture.
// Usage: render <out dir> [mono|stereo|wide|left]

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let kind = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "stereo"
let rate = 48_000.0, frame = 800, frames = 90
let env = ProcessInfo.processInfo.environment
let size = CGSize(width: Double(env["SCOPE_W"] ?? "") ?? 760, height: Double(env["SCOPE_H"] ?? "") ?? 380)

var seed: UInt64 = 0x5EED
func white() -> Float {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return Float(Int64(bitPattern: seed >> 11) % 2_000_000) / 1_000_000 - 1
}

/// A mastered-style song: kick and bass in the middle, a chord pad spread wide, hats and a
/// shaker panned, a little room noise; limited to about −1 dBFS.
func song(_ n: Int) -> [Float] {
    var pairs = [Float](repeating: 0, count: 2 * n)
    var lpL: Float = 0, lpR: Float = 0, hp: (Float, Float) = (0, 0)
    for i in 0..<n {
        let t = Double(i) / rate
        let beat = t.truncatingRemainder(dividingBy: 0.5)
        let kick = Float(exp(-beat / 0.12) * sin(2 * Double.pi * 52 * beat * (1 + 1.6 * exp(-beat / 0.03))))
        let bass = 0.45 * Float(sin(2 * Double.pi * 55 * t) + 0.3 * sin(2 * Double.pi * 110 * t))
        let vox = 0.35 * Float(sin(2 * Double.pi * 330 * t + 2 * sin(2 * Double.pi * 5 * t)) + 0.4 * sin(2 * Double.pi * 660 * t))
        let padL = 0.22 * Float(sin(2 * Double.pi * 261.6 * t) + sin(2 * Double.pi * 392.0 * t + 0.7))
        let padR = 0.22 * Float(sin(2 * Double.pi * 261.6 * t + 1.9) + sin(2 * Double.pi * 329.6 * t))
        let h = t.truncatingRemainder(dividingBy: 0.125)
        let n1 = white(), n2 = white()
        hp.0 = 0.6 * hp.0 + 0.4 * n1; hp.1 = 0.6 * hp.1 + 0.4 * n2
        let hat = Float(exp(-h / 0.02)) * (n1 - hp.0) * 0.5
        lpL += 0.2 * (n1 - lpL); lpR += 0.2 * (n2 - lpR)
        var l: Float, r: Float
        switch kind {
        case "mono":
            let m = 0.6 * kick + bass + vox + 0.5 * (padL + padR) + 0.6 * hat
            l = m; r = m
        case "left":
            l = 0.6 * kick + bass + vox; r = 0
        case "wide":
            l = 0.3 * (kick + bass) + padL + 0.8 * lpL + hat; r = 0.3 * (kick + bass) + padR + 0.8 * lpR - hat
        default:
            let m = 0.6 * kick + bass + vox
            l = m + padL + 0.85 * hat + 0.25 * lpL
            r = m + padR + 0.25 * hat + 0.25 * lpR
        }
        // A mastering limiter's soft top.
        l = 0.89 * tanhf(l * 0.9); r = 0.89 * tanhf(r * 0.9)
        pairs[2 * i] = l; pairs[2 * i + 1] = r
    }
    return pairs
}

func css(_ c: SIMD4<Float>) -> String {
    String(format: "rgba(%d,%d,%d,%.3f)", Int(c.x * 255), Int(c.y * 255), Int(c.z * 255), c.w)
}
func css(_ c: SIMD3<Float>) -> String { String(format: "rgb(%d,%d,%d)", Int(c.x * 255), Int(c.y * 255), Int(c.z * 255)) }
func poly(_ pts: [CGPoint]) -> String { pts.map { String(format: "%.2f,%.2f", $0.x, $0.y) }.joined(separator: " ") }

let all = song(frame * frames)
for mode in StereoScopeMode.allCases {
    let layout = StereoScopeLayout(size: size, mode: mode)
    var meters = StereoFieldMeters(), shape = StereoFieldLevelShape()
    let phosphor = StereoScopePhosphor()
    // An iPad screen: 2 pixels a point (the view's own rule).
    let scale = Float(layout.phosphorScale(screen: 2))
    phosphor.resize(width: Int(layout.dotArea.width * CGFloat(scale)), height: Int(layout.dotArea.height * CGFloat(scale)))
    var balance: Float = 0
    all.withUnsafeBufferPointer { b in
        for f in 0..<frames {
            let p = b.baseAddress! + 2 * frame * f
            meters.take(p, count: frame, seconds: 1 / 60)
            var le: Float = 0, re: Float = 0
            for k in 0..<frame { le += p[2 * k] * p[2 * k]; re += p[2 * k + 1] * p[2 * k + 1] }
            let bal = StereoFieldScopeMath.balance(leftEnergy: le, rightEnergy: re) ?? 0
            balance = f == 0 ? bal : balance + (bal - balance) * 0.25
            if mode == .level { shape.take(p, count: frame, seconds: 1 / 60) } else {
                phosphor.take(p, count: frame, seconds: 1 / 60, layout: layout, scale: scale)
            }
        }
    }
    phosphor.paint(StereoScopeStyle.trace)
    let name = ["level", "sample", "lissajous"][mode.rawValue]
    let raw = Data(bytes: phosphor.rgba, count: 4 * phosphor.width * phosphor.height)
    try! raw.write(to: URL(fileURLWithPath: "\(out)/\(name).rgba"))
    var svg = String(format: "<svg xmlns='http://www.w3.org/2000/svg' width='%.0f' height='%.0f' font-family='-apple-system, Helvetica Neue, Helvetica, Arial, sans-serif'>\n", size.width, size.height)
    svg += "<rect width='100%' height='100%' rx='6' fill='\(css(StereoScopeStyle.field))'/>\n"
    for line in layout.grid { svg += "<polyline points='\(poly(line))' fill='none' stroke='\(css(StereoScopeStyle.grid))' stroke-width='1'/>\n" }
    svg += String(format: "<image href='__DOTS__' x='%.2f' y='%.2f' width='%.2f' height='%.2f' data-w='%d' data-h='%d'/>\n",
                  layout.dotArea.minX, layout.dotArea.minY, layout.dotArea.width, layout.dotArea.height, phosphor.width, phosphor.height)
    if mode == .level {
        let fill = layout.levelOutline(shape.rms), peak = layout.levelOutline(shape.peak)
        svg += "<polygon points='\(poly(fill))' fill='\(css(StereoScopeStyle.trace))'/>\n"
        svg += "<polygon points='\(poly(peak))' fill='none' stroke='\(css(StereoScopeStyle.trace))' stroke-width='1.2'/>\n"
    }
    svg += String(format: "<line x1='%.1f' y1='%.1f' x2='%.1f' y2='%.1f' stroke='\(css(StereoScopeStyle.grid))' stroke-width='1.5'/>\n",
                  layout.meterX, layout.meterTop, layout.meterX, layout.meterBottom)
    let mid = (layout.meterTop + layout.meterBottom) / 2
    for (s, y) in [("+1", layout.meterTop + 6), ("0", mid), ("−1", layout.meterBottom - 6)] {
        svg += String(format: "<text x='%.1f' y='%.1f' font-size='12' fill='\(css(StereoScopeStyle.label))' dominant-baseline='middle'>\(s)</text>\n", layout.meterX + 11, y)
    }
    let cm = layout.correlationMark(meters.correlationValid ? meters.correlation : 0)
    svg += String(format: "<rect x='%.1f' y='%.1f' width='%.1f' height='%.1f' fill='white'/>\n", cm.minX, cm.minY, cm.width, cm.height)
    let bm = layout.balanceMark(balance)
    svg += String(format: "<rect x='%.1f' y='%.1f' width='%.1f' height='%.1f' fill='white'/>\n", bm.minX, bm.minY, bm.width, bm.height)
    for (s, p, fs) in [(mode.title, layout.title, 14), ("L", layout.leftLabel, 13), ("R", layout.rightLabel, 13)] {
        svg += String(format: "<text x='%.1f' y='%.1f' font-size='%d' fill='\(css(StereoScopeStyle.label))' text-anchor='middle' dominant-baseline='middle'>\(s)</text>\n", p.x, p.y, fs)
    }
    let kf = layout.keysFrame
    svg += String(format: "<rect x='%.1f' y='%.1f' width='%.1f' height='%.1f' rx='14' fill='none' stroke='\(css(StereoScopeStyle.keyEdge))'/>\n", kf.minX, kf.minY, kf.width, kf.height)
    for (i, k) in layout.keys.enumerated() {
        if i == mode.rawValue {
            let rx: CGFloat = 14
            // The picked key's fill, rounded only on the frame's outer ends.
            svg += String(format: "<clipPath id='k%d'><rect x='%.1f' y='%.1f' width='%.1f' height='%.1f' rx='%.0f'/></clipPath>", i, kf.minX, kf.minY, kf.width, kf.height, rx)
            svg += String(format: "<rect clip-path='url(#k%d)' x='%.1f' y='%.1f' width='%.1f' height='%.1f' fill='\(css(StereoScopeStyle.keyFill))'/>\n", i, k.minX, k.minY, k.width, k.height)
        }
        let icon = StereoScopeLayout.icon(StereoScopeMode(rawValue: i)!, in: CGRect(origin: .zero, size: k.size).insetBy(dx: 10, dy: 5))
        for line in icon.lines {
            svg += "<polyline transform='translate(\(k.minX),\(k.minY))' points='\(poly(line))' fill='none' stroke='\(css(StereoScopeStyle.label))' stroke-width='1.3' stroke-linejoin='round'/>\n"
        }
        for d in icon.dots { svg += String(format: "<circle cx='%.1f' cy='%.1f' r='0.6' fill='\(css(StereoScopeStyle.label))'/>\n", d.x + k.minX, d.y + k.minY) }
    }
    svg += "</svg>\n"
    try! svg.write(toFile: "\(out)/\(name).svg", atomically: true, encoding: .utf8)
    print(String(format: "%@: correlation %+.2f (%@), balance %+.2f, phosphor %dx%d", name, meters.correlation, meters.correlationValid ? "valid" : "none", balance, phosphor.width, phosphor.height))
}
