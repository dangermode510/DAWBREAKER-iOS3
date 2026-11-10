import Foundation
// The checks tools/signalflow/check.sh runs against GraphSnapshot.render (Engine/AudioGraph.swift).
let rate = 48_000.0, frames = 256
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL:", msg) } else { print("ok  ", msg) } }
func near(_ a: Float, _ b: Float) -> Bool { abs(a - b) < 1e-4 }
let n = Int(rate) * 4
let cl = UnsafeMutablePointer<Float>.allocate(capacity: n), cr = UnsafeMutablePointer<Float>.allocate(capacity: n)
cl.initialize(repeating: 0.5, count: n); cr.initialize(repeating: 0.5, count: n)
let level = ClipBuffer(frames: n, left: cl, right: cr)
func node(_ kind: TrackKind) -> ChannelNode { let c = ChannelNode(id: UUID(), kind: kind, maximumFrames: AudioEngine.maximumFrames); c.configureSmoothing(sampleRate: rate); return c }
func entry(_ c: ChannelNode, playing: Bool) -> ChannelEntry {
    ChannelEntry(node: c, slots: [], midiStages: [], instrument: nil, stockInstrument: nil, inputMonitor: false, automation: nil,
                 player: nil, plan: nil, preview: nil,
                 regions: playing ? [RegionPlay(startFrames: 0, endFrames: Int64(n), offsetFrames: 0, looped: false, gain: 1, buffer: level, contentFrames: Int64(n), startBeats: 0, offsetBeats: 0, lengthBeats: 0)] : [])
}
// Tracks 0 and 1 (0.5 on both sides), aux 0 and aux 1. Track 0 sends Post Pan to aux 1, track 1
// sends Pre Fader to aux 1, aux 1 sends to aux 0; everything plays into the master.
// Channel indexes: 0, 1 tracks; 2 = aux 0; 3 = aux 1. Aux 1 renders before aux 0 (it feeds it).
func run(solo: Bool = false, pan: Double = 0) -> (Float, Float) {
    let t0 = node(.audio), t1 = node(.audio), a0 = node(.bus), a1 = node(.bus)
    t0.sends[1].set(0.5); t0.sendMode[1] = .postPan
    t1.sends[1].set(0.5); t1.sendMode[1] = .preFader
    a1.sends[0].set(0.5)
    t0.pan.set(pan)
    if solo { t0.solo = true; a1.solo = true; a0.solo = true }     // track 0 soloed, its path with it
    let snap = GraphSnapshot(generation: 1, tracks: [entry(t0, playing: true), entry(t1, playing: true)],
                             buses: [entry(a0, playing: false), entry(a1, playing: false)], master: entry(node(.master), playing: false),
                             maximumFrames: AudioEngine.maximumFrames, trackTargets: [-1, -1, -1, -1], renderOrder: [0, 1, 3, 2],
                             stackMains: [false, false, false, false])
    let outL = UnsafeMutablePointer<Float>.allocate(capacity: frames), outR = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    let inL = UnsafeMutablePointer<Float>.allocate(capacity: frames); inL.initialize(repeating: 0, count: frames)
    let midi = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1); midi.initialize(to: AUv3Unit.MIDIEventBytes())
    var monitor = SmoothedValue(1)
    var pos: Int64 = 0
    for _ in 0..<60 {
        var h = HostTiming(); h.tempo = 120; h.beat = Double(pos) / rate * 2; h.playing = true; h.sampleRate = rate; h.valid = true; h.frame = pos
        snap.render(frames: frames, playing: true, host: h, positionFrames: pos, monitorLevel: &monitor, midi: midi, midiCount: 0, midiTarget: nil,
                    inputL: inL, inputR: inL, outL: outL, outR: outR)
        pos += Int64(frames)
    }
    return (outL[frames - 1], outR[frames - 1])
}
// Each track 0.5; aux 1 gets 0.25 + 0.25; aux 0 gets half of aux 1.
let all = run()
check(near(all.0, 0.5 + 0.5 + 0.5 + 0.25) && near(all.1, all.0), "every track, aux 1 and aux 0 (fed by aux 1's send) sum on the master (\(all))")
let solo = run(solo: true)
check(near(solo.0, 0.5 + 0.25 + 0.125), "solo: track 0 and its auxes play; track 1 and its Pre Fader send are silent (\(solo))")
let left = run(solo: true, pan: -1)
check(near(left.0, 0.5 + 0.25 + 0.125) && near(left.1, 0), "Balance hard left: the left side stays at 0 dB (no boost), the right side and its Post Pan sends are silent (\(left))")
print(failures == 0 ? "signal flow: all passed" : "signal flow: \(failures) failed")
if failures > 0 { exit(1) }
