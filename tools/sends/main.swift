// The checks tools/sends/check.sh runs against the engine's own send code.
import Foundation
var fails = 0, passes = 0
func check(_ ok: Bool, _ m: String) { if ok { passes += 1 } else { fails += 1; print("FAIL", m) } }
func near(_ a: Float, _ b: Float) -> Bool { abs(a - b) < 1e-4 }
// The graph's order for one track: source, insert (×0.5), pre sends, keep tap, fader/pan, post sends.
func run(_ mode: SendMode, faderDB: Float, pan: Float, mute: Bool = false, soloElsewhere: Bool = false) -> (Float, Float) {
    let n = ChannelNode(kind: .audio, maximumFrames: 256), bus = ChannelNode(kind: .bus, maximumFrames: 256)
    n.configureSmoothing(sampleRate: 48000)
    n.fader.set(Double(powf(10, faderDB / 20))); n.fader.snap(); n.pan.set(Double(pan)); n.pan.snap()
    n.sends[0].set(0.5); n.sends[0].snap(); n.sendMode[0] = mode; n.mute = mute
    var out: (Float, Float) = (0, 0)
    for _ in 0..<40 {
        for i in 0..<256 { n.left.pointer[i] = 0.8 * 0.5; n.right.pointer[i] = 0.8 * 0.5 }   // after the insert
        bus.left.clear(256); bus.right.clear(256)
        n.setSoloMuted(soloElsewhere)
        if n.sendMode[0] == .preFader { n.send(into: bus, index: 0, frames: 256) }
        n.keepFaderTap(frames: 256, sendCount: 1)
        n.renderFaderAndPan(frames: 256, soloActive: soloElsewhere)
        if n.sendMode[0] != .preFader { n.send(into: bus, index: 0, frames: 256) }
        out = (bus.left.pointer[255], bus.right.pointer[255])
    }
    return out
}
let f = powf(10, -12 / 20 as Float), post: Float = 0.2
let a = run(.preFader, faderDB: -12, pan: -1); check(near(a.0, post) && near(a.1, post), "pre \(a)")
let b = run(.postFader, faderDB: -12, pan: -1); check(near(b.0, post * f) && near(b.1, post * f), "postFader \(b)")
let c = run(.postPan, faderDB: -12, pan: -1); check(near(c.0, post * f) && abs(c.1) < 1e-5, "postPan \(c)")
for m in SendMode.allCases { let x = run(m, faderDB: 0, pan: 0, mute: true); check(abs(x.0) < 1e-5 && abs(x.1) < 1e-5, "mute \(m) \(x)") }
for m in SendMode.allCases { let x = run(m, faderDB: 0, pan: 0, soloElsewhere: true); check(abs(x.0) < 1e-5 && abs(x.1) < 1e-5, "solo-muted \(m) \(x)") }
let half = run(.postPan, faderDB: 0, pan: 0.5); check(near(half.1, post) && half.0 < post && half.0 > 0, "balance near side 0 dB \(half)")
// moving fader
let n = ChannelNode(kind: .audio, maximumFrames: 64), bus = ChannelNode(kind: .bus, maximumFrames: 64)
n.configureSmoothing(sampleRate: 48000)
n.sends[0].set(1); n.sends[0].snap(); n.sendMode[0] = .postFader; n.fader.set(0.25)
for i in 0..<64 { n.left.pointer[i] = 1; n.right.pointer[i] = 1 }
bus.left.clear(64); bus.right.clear(64)
n.keepFaderTap(frames: 64, sendCount: 1); n.renderFaderAndPan(frames: 64, soloActive: false); n.send(into: bus, index: 0, frames: 64)
var worst: Float = 0
for i in 0..<64 { worst = max(worst, abs(bus.left.pointer[i] - n.left.pointer[i])) }
check(n.tapGainRampUsed && worst < 1e-5 && bus.left.pointer[63] < bus.left.pointer[0], "ramp \(worst)")
print("send modes: \(passes) passed, \(fails) failed"); if fails > 0 { exit(1) }
