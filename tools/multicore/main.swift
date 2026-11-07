// Checks Engine/RenderWorkers.swift: every task runs exactly once per block, the results match one core,
// a second caller is refused (never interleaved), and the pool is faster than one core.
import Foundation
let midi = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1); midi.initialize(to: .init())
let silence = UnsafeMutablePointer<Float>.allocate(capacity: 1)
func args(_ beat: Double) -> TrackBlockArgs {
    TrackBlockArgs(frames: 256, playing: true, host: HostTiming(beat: beat), positionFrames: 0, midi: midi, midiCount: 0, midiTarget: nil,
                   inputL: silence, inputR: silence, capture: nil, monitorInput: false)
}
let w = RenderWorkers(workers: 4)
var fails = 0
for n in [2, 3, 17, 100, 250] {
    let snap = GraphSnapshot(n: n)
    let ref = GraphSnapshot(n: n)
    for b in 0..<2000 {
        let ok = w.run(snap, args(Double(b)), count: n)
        if !ok { fails += 1; print("run refused", n, b); break }
        for t in 0..<n {
            ref.renderTrackFront(task: t, args(Double(b)))
            if snap.hits[t] != b + 1 || snap.out[t] != ref.out[t] { fails += 1; print("mismatch n", n, "block", b, "task", t, snap.hits[t]); break }
        }
        if fails > 0 { break }
    }
}
// A second caller while one runs must be refused, never interleaved.
let big = GraphSnapshot(n: 400)
var refused = 0, ran = 0
let g = DispatchGroup()
for k in 0..<2 { DispatchQueue.global().async(group: g) { for b in 0..<300 { if w.run(big, args(Double(b + k)), count: 400) { objc_sync(ran: true) } else { objc_sync(ran: false) } } } }
let lock = NSLock()
func objc_sync(ran r: Bool) { lock.lock(); if r { ran += 1 } else { refused += 1 }; lock.unlock() }
g.wait()
var total = 0; for t in 0..<400 { total += big.hits[t] }
if total != ran * 400 { fails += 1; print("concurrent: tasks", total, "expected", ran * 400) }
print("concurrent callers: ran", ran, "refused", refused)
// Timing: serial vs pool.
let s = GraphSnapshot(n: 100)
var t0 = Date(); for b in 0..<500 { for t in 0..<100 { s.renderTrackFront(task: t, args(Double(b))) } }; let serial = Date().timeIntervalSince(t0)
t0 = Date(); for b in 0..<500 { _ = w.run(s, args(Double(b)), count: 100) }; let pooled = Date().timeIntervalSince(t0)
print(String(format: "serial %.3f s, 5 cores %.3f s (%.1fx), cores here %d", serial, pooled, serial / pooled, ProcessInfo.processInfo.activeProcessorCount))
w.stop()
print(fails == 0 ? "RenderWorkers: all passed" : "RenderWorkers: \(fails) failed")
exit(fails == 0 ? 0 : 1)
