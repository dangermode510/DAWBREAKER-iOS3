// Runs NoteTuneSelfTest (Tests/NoteTuneSelfTest.swift) outside the app: detection, the edits and
// the renderer exactly as the app has them; then the render cache (Engine/NoteTuneCache.swift):
// an edit renders in the background, a stale render is cancelled, the last finished render plays
// while a newer one renders.
import Foundation

var passed = 0, failed = 0
func check(_ ok: Bool, _ message: String) { if ok { passed += 1 } else { failed += 1; print("FAIL: \(message)") } }
let start = Date()
NoteTuneSelfTest.run(check)

let rate = NoteTuneSelfTest.rate
let x = NoteTuneSelfTest.voice([.init(start: 0.1, length: 0.5, hz: 220)], seconds: 0.8)
let l = UnsafeMutablePointer<Float>.allocate(capacity: x.count), r = UnsafeMutablePointer<Float>.allocate(capacity: x.count)
l.update(from: x, count: x.count); r.update(from: x, count: x.count)
let source = ClipBuffer(frames: x.count, left: l, right: r)
let cache = NoteTuneCache()
var readies = 0
var progressDone: [UUID] = []
cache.onReady = { readies += 1 }
cache.onProgress = { id, f in if f == nil { progressDone.append(id) } }
let clipID = UUID()
guard let (doc, _) = NoteTuneSelfTest.detect(x), let note = doc.notes.first else { print("FAIL: cache test needs a note"); exit(1) }
func edited(_ semis: Double) -> NoteTuneDoc { var d = doc; d.update([note.id]) { $0.pitchShift = semis }; return d }
func ask(_ semis: Double) -> ClipBuffer? {
    cache.beginApply()
    let b = cache.buffer(for: NoteTuneKey(clipID: clipID, sampleRate: rate, doc: edited(semis)), source: source)
    cache.endApply()
    return b?.buffer
}
func spin(until done: () -> Bool) {
    let limit = Date().addingTimeInterval(20)
    while !done() && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
}
check(ask(1) == nil && cache.isRendering, "R NOTE TUNE CACHE: an edit starts a render and the clip plays meanwhile")
_ = ask(2)                                                   // the +1 render is no longer wanted
spin { !cache.isRendering }
check(readies == 1, "R NOTE TUNE CACHE: only the wanted render may land (got \(readies))")
let b2 = ask(2)
check(b2 != nil && b2?.frames == x.count && b2?.peaks.isEmpty == false, "R NOTE TUNE CACHE: the render is the clip's length, with its waveform")
cache.beginApply()
let meanwhile = cache.buffer(for: NoteTuneKey(clipID: clipID, sampleRate: rate, doc: edited(3)), source: source)
cache.endApply()
check(meanwhile?.buffer === b2 && meanwhile?.doc == edited(2),
      "R NOTE TUNE CACHE: while a newer edit renders, the last finished render keeps playing (with the notes it has)")
spin { !cache.isRendering }
check(ask(3) != nil && ask(3) !== b2, "R NOTE TUNE CACHE: the newer render replaces it")
check(progressDone.contains(clipID), "R NOTE TUNE CACHE: the progress clears when renders end")

// Relinking a same-length clip cannot reuse the old pitch analysis, edited render or
// latest-edited fallback, even with identical metadata/doc and sample rate.
let l2 = UnsafeMutablePointer<Float>.allocate(capacity: x.count), r2 = UnsafeMutablePointer<Float>.allocate(capacity: x.count)
for i in x.indices { (l2+i).initialize(to: x[i]*0.5); (r2+i).initialize(to: x[i]*0.5) }
let replaced = ClipBuffer(frames: x.count, left: l2, right: r2)
let actualA = cache.analysis(clipID: clipID, source: source, sampleRate: rate)
let actualB = cache.analysis(clipID: clipID, source: replaced, sampleRate: rate)
check(actualA != nil && actualB != nil && actualA !== actualB,
      "R NOTE TUNE CACHE: same-length replacement forces source-specific analysis")
cache.beginApply()
let noFallback = cache.buffer(for: NoteTuneKey(clipID: clipID, sampleRate: rate, doc: edited(3)), source: replaced)
cache.endApply()
check(noFallback == nil && cache.isRendering, "R NOTE TUNE CACHE: no previous-source fallback after relink")
spin { !cache.isRendering }
cache.beginApply()
let fresh = cache.buffer(for: NoteTuneKey(clipID: clipID, sampleRate: rate, doc: edited(3)), source: replaced)
cache.endApply()
check(fresh?.buffer.frames == replaced.frames && fresh?.buffer !== b2,
      "R NOTE TUNE CACHE: new media has an independent edited render")
cache.removeAll()
check(!cache.isRendering, "R NOTE TUNE CACHE: project reset discards analysis and jobs")

print("NOTE TUNE: \(passed) passed, \(failed) failed (\(String(format: "%.1f", Date().timeIntervalSince(start))) s)")
exit(failed == 0 ? 0 : 1)
