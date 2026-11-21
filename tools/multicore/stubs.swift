// Stand-ins for the engine types RenderWorkers names, and a fake snapshot whose tasks do uneven work.
import Foundation
struct HostTiming { var beat = 0.0; var tempo = 120.0; var sampleRate = 48_000.0; var frame: Int64 = 0; var clock: Int64 = 0 }
enum AUv3Unit { struct MIDIEventBytes { var b0: UInt8 = 0 } }
struct CaptureTap { let channelID: UUID }
final class GraphSnapshot {
    let n: Int
    var hits: UnsafeMutablePointer<Int>
    var out: UnsafeMutablePointer<Double>
    init(n: Int) { self.n = n; hits = .allocate(capacity: n); hits.initialize(repeating: 0, count: n); out = .allocate(capacity: n); out.initialize(repeating: 0, count: n) }
    func renderTrackFront(task: Int, _ a: TrackBlockArgs, scratch: RenderScratch? = nil) {
        hits[task] += 1
        var x = Double(task) + a.host.beat
        for _ in 0..<(200 + (task % 7) * 300) { x = sin(x) * 1.0001 + 0.1 }   // uneven work
        out[task] = x
    }
}
/// Stand-in for the graph's per-thread scratch (Engine/AudioGraph.swift).
final class RenderScratch { init(maximumFrames: Int = 4096) {} }
