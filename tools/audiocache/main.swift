import Foundation

var passed = 0, failed = 0
func check(_ yes: @autoclosure () -> Bool, _ message: String) {
    let ok = yes()
    print("\(ok ? "OK" : "FAIL") \(message)")
    if ok { passed += 1 } else { failed += 1 }
}
func makeSource(_ n: Int, sample: (Int) -> Float) -> ClipBuffer {
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    for i in 0..<n { let x = sample(i); (l+i).initialize(to: x); (r+i).initialize(to: x*0.8) }
    return ClipBuffer(frames: n, left: l, right: r)
}
func tone(_ n: Int, _ hz: Double) -> ClipBuffer {
    makeSource(n) { i in Float(sin(Double(i)*2 * .pi * hz / 48_000) * 0.5) }
}
func measureHz(_ b: ClipBuffer) -> Double {
    var first: Int? = nil, last = 0, count = 0
    for i in 2000..<max(2001, b.frames-2000) where b.left[i-1] < 0 && b.left[i] >= 0 {
        if first == nil { first = i }; last = i; count += 1
    }
    guard let first, last > first else { return 0 }
    return Double(count-1) * 48_000 / Double(last-first)
}
func wait(_ done: () -> Bool) {
    let end = Date().addingTimeInterval(180)
    while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.008)) }
}

let fm = FileManager.default
let folder = fm.temporaryDirectory.appendingPathComponent("audio-cache-fixture-\(UUID())")
try fm.createDirectory(at: folder, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: folder) }
let a = folder.appendingPathComponent("a.wav"), b = folder.appendingPathComponent("b.wav")
try Data([1]).write(to: a)
try Data([2]).write(to: b)
let id = UUID(), projectA = UUID(), projectB = UUID()
let oldClip = AudioClip(id: id, fileName: "a.wav", source: nil)
let newClip = AudioClip(id: id, fileName: "b.wav", source: nil)
// Exercise production lookup/identity/invalidation using a deterministic decoder stand-in;
// the native Session fixture separately loads actual AVAudioFile WAVs.
var decodes = 0
let store = AudioClipStore(decoder: { url, rate in
    decodes += 1
    guard let value = (try? Data(contentsOf: url))?.first, value < 100 else { return nil }
    return makeSource(33) { _ in Float(value) + Float(rate / 100_000) }
})
store.beginProject(projectA)
store.load([oldClip], file: { _ in a }, sampleRate: 48_000)
let oldSnapshot = store.buffer(for: id)
check(oldSnapshot != nil && decodes == 1, "initial authorized source loads")
store.load([oldClip], file: { _ in a }, sampleRate: 48_000)
check(store.buffer(for: id) === oldSnapshot && decodes == 1, "unchanged resolved media avoids decoding")
store.load([newClip], file: { _ in b }, sampleRate: 48_000)
check(store.buffer(for: id)?.left[0] == Float(2.48) && store.buffer(for: id) !== oldSnapshot, "same UUID relink uses different file")
check(oldSnapshot?.left[0] == Float(1.48), "old render snapshot stays immutable")
store.load([oldClip], file: { _ in a }, sampleRate: 48_000)
check(store.buffer(for: id)?.left[0] == Float(1.48), "undo relink reads previous media, not latest cache")
store.load([newClip], file: { _ in b }, sampleRate: 48_000)
check(store.buffer(for: id)?.left[0] == Float(2.48), "redo reloads new media")
store.load([newClip], file: { _ in nil }, sampleRate: 48_000)
check(store.buffer(for: id) == nil, "offline reference invalidates formerly audible cache")
store.load([newClip], file: { _ in b }, sampleRate: 48_000)
check(store.buffer(for: id)?.left[0] == Float(2.48), "online again loads now-authorized file")
let beforeReplacement = store.buffer(for: id)
try Data([3, 4]).write(to: b, options: .atomic)
store.load([newClip], file: { _ in b }, sampleRate: 48_000)
check(store.buffer(for: id)?.left[0] == Float(3.48) && store.buffer(for: id) !== beforeReplacement, "same-path replacement invalidates by file identity/version")
let beforeRate = store.buffer(for: id)
store.load([newClip], file: { _ in b }, sampleRate: 44_100)
check(store.buffer(for: id) !== beforeRate, "sample-rate negotiation invalidates cache")
let beforeProject = store.buffer(for: id)
store.beginProject(projectB)
check(store.buffer(for: id) == nil, "switch to another project drops prior media even with copied clip IDs")
store.load([newClip], file: { _ in b }, sampleRate: 44_100)
check(store.buffer(for: id) !== beforeProject, "new project independently resolves its media")
let expected = AudioClipStore.sourceIdentity(clip: newClip, url: b, sampleRate: 44_100)
let prepared = makeSource(33) { _ in 0.42 }
let d = decodes
check(expected != nil && store.installPrepared(clip: newClip, url: b, sampleRate: 44_100, buffer: prepared, expectedIdentity: expected), "validated prepared media installs without synchronous decode")
store.load([newClip], file: { _ in b }, sampleRate: 44_100)
check(store.buffer(for: id) === prepared && decodes == d, "prepared source already in cache when graph applies")
try Data([120, 1, 2]).write(to: b, options: .atomic)
check(!store.installPrepared(clip: newClip, url: b, sampleRate: 44_100, buffer: prepared, expectedIdentity: expected), "stale prepared source cannot overwrite current file")
store.load([newClip], file: { _ in b }, sampleRate: 44_100)
check(store.buffer(for: id) == nil, "changed but undecodable file is silent, not prior source")
try fm.removeItem(at: b)
store.load([newClip], file: { _ in b }, sampleRate: 44_100)
check(store.buffer(for: id) == nil, "deleted media is silent even if resolver still returns its pathname")
store.load([oldClip], file: { _ in a }, sampleRate: 48_000)
store.load([], file: { _ in a }, sampleRate: 48_000)
check(store.buffer(for: id) == nil, "removed clip evicts decoded source")

let paritySource = tone(32_000, 220)
let legacy = AudioClipEdits.pitchShifted(left: paritySource.left, right: paritySource.right,
                                        frames: paritySource.frames, sampleRate: 48_000, semitones: 12)
if let revised = MasterPitchRender.render(source: paritySource, semitones: 12, sampleRate: 48_000, style: .regionTranspose) {
    var error: Float = 0
    for i in 0..<min(revised.frames, legacy.left.count) {
        error = max(error, abs(revised.left[i] - legacy.left[i]), abs(revised.right[i] - legacy.right[i]))
    }
    check(revised.frames == paritySource.frames && legacy.left.count == revised.frames && error < 1e-5,
          "short-file region transpose matches the prior Arrangement algorithm")
} else { check(false, "legacy parity fixture renders") }
let src = tone(32_001, 220), src2 = tone(32_001, 330)
let cache = MasterPitchCache(style: .regionTranspose)
var landed = 0
cache.onReady = { landed += 1 }
func ask(_ source: ClipBuffer, _ pitch: Int) -> ClipBuffer? {
    cache.beginApply()
    let result = cache.buffer(source: source, semitones: pitch, sampleRate: 48_000)
    cache.endApply()
    return result
}
check(ask(src, 12) == nil && cache.isRendering, "region transpose schedules background work, returns raw preview")
check(ask(src, -7) == nil && cache.isRendering, "rapid adjustment supersedes first render")
check(ask(src, 0) === src && !cache.isRendering, "zero cancels immediately and restores exact identity")
check(ask(src, 12) == nil, "latest request after reset starts a new render")
wait { !cache.isRendering }
check(landed == 1, "only current job publishes a result after cancellation")
var first = ask(src, 12)
check(first?.frames == src.frames && abs((first.map(measureHz) ?? 0) - 440) < 5, "absolute octave pitch and odd frame count")
weak var dropped = first
first = nil
check(ask(src, -12) == nil, "different semitone requires its own render")
check(dropped == nil, "a superseded result is released when no snapshot holds it")
wait { !cache.isRendering }
let lowered = ask(src, -12)
check(lowered?.frames == src.frames && abs((lowered.map(measureHz) ?? 0) - 110) < 3, "not cumulative: -12 applied to original, not prior +12")
check(ask(src2, -12) == nil, "different source with same frame count gets different pitch print")
wait { !cache.isRendering }
let replacement = ask(src2, -12)
check(replacement?.frames == src2.frames && abs((replacement.map(measureHz) ?? 0) - 165) < 4, "replacement transposes correct contents")
check(replacement !== lowered, "replacement cannot reuse old region source")
check(ask(src2, 0) === src2 && !cache.isRendering, "zero preserves exact replacement samples")
cache.removeAll()
check(!cache.isRendering && !cache.hasFailure, "project removeAll clears queued/failed state")

// Long-source proof: same bounded mapped-file renderer, exact section-overlap output. Large
// source data is not copied into main-thread pitch work, and long target stays mapped.
let long = tone(MasterPitchRender.sectionFrames + 12_000, 247)
let longCache = MasterPitchCache(style: .regionTranspose)
let t = Date()
longCache.beginApply()
check(longCache.buffer(source: long, semitones: 5, sampleRate: 48_000) == nil, "long clip starts async")
longCache.endApply()
check(Date().timeIntervalSince(t) < 0.25, "long scheduling is bounded (not the DSP render)")
wait { !longCache.isRendering }
longCache.beginApply()
var output = longCache.buffer(source: long, semitones: 5, sampleRate: 48_000)
longCache.endApply()
check(output?.frames == long.frames && output?.isFileBacked == true && !longCache.hasFailure, "long region result exact duration and mapped storage")
weak var released = output
output = nil
longCache.beginApply(); longCache.endApply()
check(released == nil, "deleted/undemanded region releases long mapped render")
check(src.left[123] == Float(sin(Double(123)*2 * .pi * 220 / 48_000)*0.5), "original samples remain unmodified")
print("AUDIO CACHE: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
