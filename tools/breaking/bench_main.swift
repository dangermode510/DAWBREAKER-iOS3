// BreaKing's engine CPU on Linux (tools/breaking/check.sh): the built-in BreaKing's KnockEngine
// with a factory kit (synthesized pads, as the engine plays them), driven like DAWBREAKER drives
// it: MIDI with sample offsets in 256-frame blocks at 48 kHz, the DAW's clock running.
import Foundation

let rate = 48_000.0, frames = 256, seconds = 20.0
var failures = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "ok   " : "FAIL ") + what); if !ok { failures += 1 } }

func bench(_ name: String, fx: Bool, only: [KParam]? = nil, mode: Float = 0) -> (avg: Double, peak: Double) {
    let engine = KnockEngine()
    engine.prepare(sampleRate: rate, maxFrames: frames)
    let def = KitLibrary.factory[0]
    let samples = (0..<Pad.count).map { DrumSynth.render(def.pads[$0], sampleRate: rate, seed: UInt32($0 + 1)) }
    engine.kitHandoff.publish(KitBuffers(name: def.name, samples: samples, settings: Array(repeating: PadSettings(), count: Pad.count),
                                         bassHz: def.bassHz, renderSampleRate: rate))
    engine.setParam(.soundMode, mode)
    if fx {
        for p in only ?? allFX {
            engine.setParam(p, 0.7)
        }
    }
    let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    let blocks = Int(seconds * rate) / frames
    var times: [Double] = []
    times.reserveCapacity(blocks)
    var beat = 0.0, peakOut: Float = 0, sum = 0.0
    let beatsPerBlock = Double(frames) / rate * 140 / 60
    for b in 0..<blocks {
        // Every 16th at 140 BPM: kick, snare, hat, and an 808 note, 8 voices at once at most.
        let sixteenth = Int(beat * 4)
        let next = Int((beat + beatsPerBlock) * 4)
        let t0 = DispatchTime.now().uptimeNanoseconds
        if next > sixteenth {
            let n = UInt8(36 + (sixteenth % 4 == 0 ? 0 : sixteenth % 4 == 2 ? 2 : 6))
            engine.hostMIDI(offset: b % frames, status: 0x90, data1: n, data2: 100)
            if sixteenth % 8 == 0 { engine.hostMIDI(offset: 0, status: 0x90, data1: UInt8(48 + sixteenth % 12), data2: 110) }
        }
        var host = BBHostTiming()
        host.tempo = 140; host.beat = beat; host.playing = true
        engine.render(frames: frames, left: l, right: r, host: host)
        times.append(Double(DispatchTime.now().uptimeNanoseconds - t0))
        for i in 0..<frames { peakOut = max(peakOut, abs(l[i])); sum += Double(l[i]) * Double(i % 7 + 1) + Double(r[i]) }
        beat += beatsPerBlock
    }
    let blockNs = Double(frames) / rate * 1e9
    let avg = times.reduce(0, +) / Double(times.count) / blockNs * 100
    let peak = times.sorted()[Int(Double(times.count) * 0.99)] / blockNs * 100
    print(String(format: "%-28@ %6.3f %%   PEAK %6.2f %%   (out peak %.2f, sum %.6f)", name as NSString, avg, peak, peakOut, sum))
    check(peakOut > 0.01 && peakOut.isFinite, "R BREAKING CPU: \(name) makes sound")
    return (avg, peak)
}

let allFX: [KParam] = [.punch, .grit, .shine, .boost, .analogEQ, .tighten, .noise, .drive, .textureDelay, .gatedReverb, .resample, .instability, .warp, .glitch]
if CommandLine.arguments.contains("--each") { for m: Float in [0, 1, 2] { _ = bench("mode \(Int(m)) none", fx: true, only: [], mode: m); for p in allFX { _ = bench("mode \(Int(m)) \(p)", fx: true, only: [p], mode: m) } }; exit(0) }
let dry = bench("MODERN, FX off", fx: false)
let wet = bench("MODERN, every FX on", fx: true)
let vintage = bench("VINTAGE, every FX on", fx: true, mode: 1)
let texture = bench("TEXTURE, every FX on", fx: true, mode: 2)
check([dry, wet, vintage, texture].allSatisfy { $0.avg < 2 }, "R BREAKING CPU: under 2 % of one core on average in every mode")
print(failures == 0 ? "breaking: all checks passed" : "breaking: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
