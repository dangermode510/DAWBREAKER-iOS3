// Runs FlexSelfTest (Tests/FlexSelfTest.swift) outside the app: transient detection, the four
// stretch algorithms and Follow Tempo's time map, exactly as the app has them; then Follow
// Tempo's render cache (Engine/FlexCache.swift): a render lands, a stale one is cancelled.
import Foundation

var passed = 0, failed = 0
func check(_ ok: Bool, _ message: String) { if ok { passed += 1 } else { failed += 1; print("FAIL: \(message)") } }
let start = Date()
FlexSelfTest.run(check)

// The cache, with the main run loop turning like the app's.
let rate = 44100.0
let src = FlexSelfTest.clicks([0.1, 0.35, 0.6, 0.85], seconds: 1)
let l = UnsafeMutablePointer<Float>.allocate(capacity: src.count), r = UnsafeMutablePointer<Float>.allocate(capacity: src.count)
l.update(from: src, count: src.count); r.update(from: src, count: src.count)
let source = ClipBuffer(frames: src.count, left: l, right: r)
let cache = FlexCache()
var readies = 0
var progressDone: [UUID] = []
cache.onReady = { readies += 1 }
cache.onProgress = { id, f in if f == nil { progressDone.append(id) } }
let clipID = UUID()
func key(_ tempo: Double) -> FlexKey {
    FlexKey(clipID: clipID, mode: .slice, sampleRate: rate, projectTempo: tempo, sourceTempo: 120, markers: [], transients: nil)
}
func ask(_ tempo: Double) -> ClipBuffer? {
    cache.beginApply()
    let tl = FlexTimeMap(sourceTempo: 120).timeline(sourceFrames: src.count, sampleRate: rate, projectTempo: tempo)
    let b = cache.buffer(for: key(tempo), source: source, timeline: tl, transientFrames: [])
    cache.endApply()
    return b
}
func spin(until done: () -> Bool) {
    let limit = Date().addingTimeInterval(10)
    while !done() && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
}
check(ask(100) == nil && cache.isRendering, "R FLEX CACHE: a new tempo must start a render and play the clip meanwhile")
_ = ask(90)                                            // the 100 BPM render is no longer wanted
spin { !cache.isRendering }
check(readies == 1, "R FLEX CACHE: only the wanted render may land (got \(readies))")
let b90 = ask(90)
check(b90 != nil && abs(Double(b90?.frames ?? 0) - Double(src.count) * 120 / 90) < 2 && b90?.peaks.isEmpty == false,
      "R FLEX CACHE: the 90 BPM stretch must be 120 / 90 as long, with its waveform overview")
check(ask(100) == nil, "R FLEX CACHE: the dropped 100 BPM render must not be kept")
spin { !cache.isRendering }
check(progressDone.contains(clipID), "R FLEX CACHE: the region's progress bar must clear when renders end")

// A relink/undo can preserve every key field and even the source length. The actual
// immutable buffer identity still has to change the render and reject the previous audio.
let l2 = UnsafeMutablePointer<Float>.allocate(capacity: src.count), r2 = UnsafeMutablePointer<Float>.allocate(capacity: src.count)
for i in src.indices { (l2+i).initialize(to: -src[i]); (r2+i).initialize(to: -src[i]) }
let replaced = ClipBuffer(frames: src.count, left: l2, right: r2)
cache.beginApply()
let identicalLayout = FlexTimeMap(sourceTempo: 120).timeline(sourceFrames: src.count, sampleRate: rate, projectTempo: 100)
let stale = cache.buffer(for: key(100), source: replaced, timeline: identicalLayout, transientFrames: [])
cache.endApply()
check(stale == nil && cache.isRendering, "R FLEX CACHE: same clip ID/rate/settings but new decoded source cannot return the old render")
spin { !cache.isRendering }
cache.beginApply()
let replacedRender = cache.buffer(for: key(100), source: replaced, timeline: identicalLayout, transientFrames: [])
cache.endApply()
check(replacedRender != nil && replacedRender?.frames == identicalLayout.targetLength,
      "R FLEX CACHE: the replacement lands with its own immutable warped samples")
cache.beginApply(); cache.endApply()
check(!cache.isRendering, "R FLEX CACHE: removed request cancels/releases its render")

print("FLEX: \(passed) passed, \(failed) failed (\(String(format: "%.1f", Date().timeIntervalSince(start))) s)")
exit(failed == 0 ? 0 : 1)
