import Foundation

// tools/freeze/check.sh: Track Freeze's pure rules and its CPU saving, on Linux.

var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failed.append(msg) } }

// MARK: The lock

let freezeParts = Set(FreezeLock.Part.allCases)
for part in freezeParts {
    check(FreezeLock.locked(part, mode: .preFader), "Pre Fader locks \(part)")
}
for part: FreezeLock.Part in [.regions, .instrument, .midiFX, .sourceAutomation, .freezeMode, .arm] {
    check(FreezeLock.locked(part, mode: .sourceOnly), "Source Only locks \(part)")
}
for part: FreezeLock.Part in [.audioFX, .console, .fxAutomation] {
    check(!FreezeLock.locked(part, mode: .sourceOnly), "Source Only leaves \(part) live")
}
check(FreezeLock.blocking([], mode: .preFader) == nil, "no change, nothing blocked")
check(FreezeLock.blocking([.audioFX], mode: .sourceOnly) == nil, "Source Only: an Audio FX edit goes through")
check(FreezeLock.blocking([.audioFX, .regions], mode: .sourceOnly) == .regions, "Source Only: a region edit is refused")
check(FreezeLock.blocking([.console], mode: .preFader) == .console, "Pre Fader: a trim / console edit is refused")
check(FreezeLock.message(track: "BASS", part: .arm) == "UNFREEZE BASS TO RECORD", "arming says how to record")
check(FreezeLock.message(track: "BASS", part: .regions).contains("FROZEN"), "an edit says the track is frozen")
check(FreezeMode.preFader.rendersSourceOnly == false && FreezeMode.sourceOnly.rendersSourceOnly, "Source Only renders before the rack")
check(FreezeMode(rawValue: "Pre Fader") == .preFader && FreezeMode(rawValue: "Source Only") == .sourceOnly, "mode names read Pre Fader / Source Only")

// MARK: Commit Through This Effect

for mode in FreezeMode.allCases {
    check(FreezeLock.locked(.console, mode: mode, committed: true), "Commit Through: the trim and console are in the render (\(mode))")
    check(!FreezeLock.locked(.audioFX, mode: mode, committed: true) && !FreezeLock.locked(.fxAutomation, mode: mode, committed: true),
          "Commit Through: the Audio FX after the commit point stay live (\(mode))")
    check(FreezeLock.locked(.committedFX, mode: mode, committed: true), "Commit Through: the Audio FX up to the commit point are locked (\(mode))")
}
check(FreezeLock.blocking([.audioFX], mode: .preFader, committed: true) == nil
      && FreezeLock.blocking([.audioFX, .committedFX], mode: .preFader, committed: true) == .committedFX,
      "Commit Through: a later plug-in edit goes through, a committed one is refused")
let fxA = UUID(), fxB = UUID(), fxC = UUID()
let chain: [UUID?] = [fxA, nil, fxB, fxC]
check(FreezeCommit.position(of: fxB, inOrder: chain) == 2 && FreezeCommit.position(of: UUID(), inOrder: chain) == nil
      && FreezeCommit.position(of: nil, inOrder: chain) == nil, "Commit Through: the commit point is found in processing order; a removed one is none")
let split = FreezeCommit.split(chain, through: 2)
check(split.committed == [fxA, fxB] && split.live == [fxC], "Commit Through: up to and including the commit point is rendered, the rest live")

// MARK: Which tracks a ❄ press acts on

let a = UUID(), b = UUID(), c = UUID(), bus = UUID()
func cand(_ id: UUID, _ frozen: Bool, _ ok: Bool = true) -> FreezePlan.Candidate { .init(id: id, frozen: frozen, freezable: ok) }
var p = FreezePlan.targets(pressed: a, group: [cand(a, false)])
check(p.freeze == [a] && p.unfreeze.isEmpty, "one track: freeze it")
p = FreezePlan.targets(pressed: a, group: [cand(a, true)])
check(p.freeze.isEmpty && p.unfreeze == [a], "one frozen track: unfreeze it")
p = FreezePlan.targets(pressed: a, group: [cand(a, false), cand(b, true), cand(c, false), cand(bus, false, false)])
check(p.freeze == [a, c] && p.unfreeze.isEmpty, "unfrozen key in a selection: freeze the unfrozen, freezable ones in order")
p = FreezePlan.targets(pressed: b, group: [cand(a, false), cand(b, true), cand(c, true)])
check(p.freeze.isEmpty && p.unfreeze == [b, c], "frozen key in a selection: unfreeze the frozen ones")
p = FreezePlan.targets(pressed: bus, group: [cand(a, false), cand(bus, false, false)])
check(p.freeze.isEmpty && p.unfreeze.isEmpty, "a bus's key does nothing")

// MARK: Render length

check(FreezeRender.frames(lastRegionEndBeats: nil, tempo: 120, sampleRate: 48000) == 0, "no regions, nothing to render")
check(FreezeRender.frames(lastRegionEndBeats: 0, tempo: 120, sampleRate: 48000) == 0, "empty region list, nothing to render")
check(FreezeRender.frames(lastRegionEndBeats: 16, tempo: 120, sampleRate: 48000) == Int64((8 + 2) * 48000), "16 beats at 120 = 8 s + 2 s tail")

// Cancel on the progress card: the track being rendered is left alone and the run stops there.
check(FreezeRun.next(after: 0, outcome: .frozen, count: 3) == 1, "a frozen track moves the run on")
check(FreezeRun.next(after: 0, outcome: .skipped, count: 3) == 1, "a failed track moves the run on")
check(FreezeRun.next(after: 0, outcome: .cancelled, count: 3) == nil, "Cancel stops the run: later tracks are not frozen")
check(FreezeRun.next(after: 2, outcome: .frozen, count: 3) == nil, "the last track ends the run")
check(FreezeRun.cancelledMessage(name: "BASS", frozen: 0, count: 1) == "FREEZE CANCELLED — BASS UNCHANGED", "one track: says it is unchanged")
check(FreezeRun.cancelledMessage(name: "BASS", frozen: 1, count: 3) == "FREEZE CANCELLED — 1 OF 3 TRACKS FROZEN", "a run: says how many froze before Cancel")
check(FreezeRender.frames(lastRegionEndBeats: 4, tempo: 0, sampleRate: 44100) > 0, "a zero tempo can't divide by zero")

// MARK: ❄ on every header by default (one-time for saved lists)

var m = FreezeHeaderDefault.migrate(saved: nil, migrated: false, freeze: "Freeze")
check(m.names == nil && m.mark, "never saved: the defaults (with Freeze), marked done")
m = FreezeHeaderDefault.migrate(saved: ["Mute", "Solo"], migrated: false, freeze: "Freeze")
check(m.names == ["Mute", "Solo", "Freeze"] && m.mark, "an old saved list gains Freeze once")
m = FreezeHeaderDefault.migrate(saved: ["Mute"], migrated: true, freeze: "Freeze")
check(m.names == ["Mute"] && !m.mark, "switched off after that: stays off")

print("freeze: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }

// MARK: CPU

let sr = 48000.0, block = 256, seconds = 4.0
let blocks = Int(seconds * sr) / block

// A live track: a kit instrument playing an 8-note chord through QUADPRESS and HALO.
let chord: [(Int, Double, Double, Int)] = [48, 52, 55, 59, 60, 64, 67, 71].map { ($0, 0.0, seconds - 0.5, 100) }
let inst = KitInstrumentList.all.first { $0.3 != nil } ?? KitInstrumentList.all[0]
var t0 = Date()
let sound = KitSelfTest.play(inst.1(), inst.2, seconds: seconds, notes: chord)
let instCost = Date().timeIntervalSince(t0) / seconds
var liveFX = 0.0
for name in ["QUADPRESS", "HALO"] {
    guard let fx = KitSelfTest.allEffects.first(where: { $0.0 == name }) else { continue }
    t0 = Date()
    _ = KitSelfTest.runEffect(fx.1(), fx.2, seconds: seconds) { i in let s = i < sound.count ? sound[i] : 0; return (s, s) }
    liveFX += Date().timeIntervalSince(t0) / seconds
}
let live = instCost + liveFX

// Frozen tracks: each plays its render (a stereo region from the song start), as the engine
// does. 64 different renders, each track at its own offset, so reads are not one cached clip.
let clipFrames = Int(sr * seconds) + block
var clips: [ClipBuffer] = []
for k in 0..<64 {
    let l = UnsafeMutablePointer<Float>.allocate(capacity: clipFrames), r = UnsafeMutablePointer<Float>.allocate(capacity: clipFrames)
    var seed = UInt32(k + 1)
    for i in 0..<clipFrames {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        let n = Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.1
        l[i] = n; r[i] = n * 0.8
    }
    clips.append(ClipBuffer(frames: clipFrames, left: l, right: r))
}
let outL = UnsafeMutablePointer<Float>.allocate(capacity: block), outR = UnsafeMutablePointer<Float>.allocate(capacity: block)
func frozenCost(tracks: Int) -> Double {
    let plays = (0..<tracks).map { k -> RegionPlay in
        let buf = clips[k % clips.count]
        return RegionPlay(startFrames: 0, endFrames: Int64(buf.frames), offsetFrames: Int64(k % 97), looped: false, gain: 1,
                          buffer: buf, contentFrames: Int64(buf.frames), startBeats: 0, offsetBeats: 0, lengthBeats: 0,
                          fadeInFrames: 0, fadeOutFrames: 0)
    }
    let start = Date()
    for bi in 0..<blocks {
        let from = Int64(bi * block), to = from + Int64(block)
        for (k, play) in plays.enumerated() {
            outL.update(repeating: 0, count: block); outR.update(repeating: 0, count: block)
            ChannelNode.mixRegion(play, buffer: clips[k % clips.count], from: from, to: to, blockStart: from, left: outL, right: outR)
        }
    }
    return Date().timeIntervalSince(start) / seconds
}
_ = frozenCost(tracks: 8)                  // warm up
let one = frozenCost(tracks: 1), thousand = frozenCost(tracks: 1000)
print("CPU (% of one core, 48 kHz, 256-frame blocks):")
print(String(format: "  live track (%@ 8-note chord + QUADPRESS + HALO)  %7.3f %%", inst.0, live * 100))
print(String(format: "  the same track frozen (render playback)              %7.3f %%", one * 100))
print(String(format: "  1,000 frozen tracks (render playback)                %7.3f %%", thousand * 100))
print(String(format: "  saving per frozen track: %.0f×", live / max(one, 1e-9)))
var cpuFail = false
if one > 0.0025 { print("  FAIL a frozen track's playback must stay under 0.25 % of one core"); cpuFail = true }
if one >= live { print("  FAIL a frozen track must cost less than the live track"); cpuFail = true }
exit(failed.isEmpty && !cpuFail ? 0 : 1)
