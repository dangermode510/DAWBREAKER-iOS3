import Foundation
#if canImport(Glibc)
import Glibc
#endif
import CMalloc
enum SelfTest {}

// App memory, measured on Linux (see check.sh). "Footprint" here is what iPadOS counts against
// the app: heap plus anonymous pages actually touched (RssAnon). Clean pages of mapped files are
// not in it (on Linux they show as RssFile), which is the point of clip files.
let rate = 48_000.0
let frames = 256
let env = ProcessInfo.processInfo.environment
setbuf(stdout, nil)
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL:", msg) } else { print("ok  ", msg) } }
func heap() -> Int { Int(memcheck_heap_bytes()) }
func status(_ key: String) -> Int {
    guard let s = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8) else { return 0 }
    for line in s.split(separator: "\n") where line.hasPrefix(key + ":") {
        return (Int(line.split(separator: " ").dropFirst().first ?? "0") ?? 0) * 1024
    }
    return 0
}
/// Heap in use plus anonymous pages touched outside the heap's own (lazily-zeroed big buffers).
func footprint() -> Int { status("RssAnon") }
func mb(_ b: Int) -> String { String(format: "%.2f MB", Double(b) / 1_048_576) }
func kb(_ b: Int) -> String { String(format: "%.1f KB", Double(b) / 1024) }

// Noise in, so nothing is skipped as silence.
let noiseL = UnsafeMutablePointer<Float>.allocate(capacity: 4096), noiseR = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
var seed: UInt32 = 1
func fillNoise() {
    for i in 0..<frames {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        noiseL[i] = Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.3; noiseR[i] = noiseL[i] * 0.8
    }
}
let scratch = RenderScratch(maximumFrames: AudioEngine.maximumFrames)
func makeSlot(_ make: () -> AudioProcessor, correlated: Bool = true) -> SlotNode {
    let p = make(); p.prepare(sampleRate: rate, maximumFrames: AudioEngine.maximumFrames)
    let s = SlotNode(instanceID: UUID(), processor: p, correlated: correlated, maximumFrames: AudioEngine.maximumFrames)
    s.configureSmoothing(sampleRate: rate)
    return s
}
/// Plays `seconds` of noise through the slots, so every buffer they use is touched.
func play(_ slots: [SlotNode], seconds: Double = 0.5) {
    for _ in 0..<Int(seconds * rate) / frames {
        fillNoise()
        for s in slots { s.process(StereoBlock(left: noiseL, right: noiseR, frames: frames), scratch: scratch) }
    }
}

// MARK: 1. Every plug-in: memory of one instance once it has played (heap + touched pages).
print("Memory per plug-in instance (48 kHz, after playing; heap + pages touched):")
var makers: [(String, () -> AudioProcessor, Bool)] = EffectCatalog.loadable.map { d in (d.displayName, d.make, d.dryWetIsCorrelated) }
makers.append(("PRISM EQ", { PrismEQProcessor() }, true))
makers.append(("DOWNSHIFT", { DownshiftProcessor() }, true))
var per: [(String, Int)] = []
let warm = makeSlot(makers[0].1); play([warm], seconds: 0.1)       // the shared IR ROOM spaces and static tables first
for d in EffectCatalog.loadable where d.displayName == "IR ROOM" { let s = makeSlot(d.make, correlated: d.dryWetIsCorrelated); play([s], seconds: 0.05) }
for (name, make, correlated) in makers {
    let n = 8
    let h0 = heap(), f0 = footprint()
    var keep: [SlotNode] = []
    for _ in 0..<n { keep.append(makeSlot(make, correlated: correlated)) }
    play(keep)
    let bytes = withExtendedLifetime(keep) { max(heap() - h0, footprint() - f0) } / n
    per.append((name, bytes))
}
for (n, b) in per.sorted(by: { $0.1 > $1.1 }) { print("  " + n.padding(toLength: 16, withPad: " ", startingAt: 0) + kb(b).leftPad(12)) }
// Plug-ins whose memory is their own sound (delay and reverb time) may hold up to 1 MB; the rest
// under 128 KB. A few hold seconds of audio on top (their longest time, in channel-seconds: two
// channels of DIGITAL DELAY's 5.1 s; a reverse reader keeps twice its window): 1 MB plus that.
// DOWNSHIFT records the last bars of the song to play them back at half speed (its sound, sized
// by the tempo, never capped): its budget is that recording plus 64 KB.
let timeBased: Set = ["ECHO", "TAPE ECHO", "SPACE", "IR ROOM", "PLATE", "SPRING", "AMP ROOM", "PRISM EQ",
                      "AMBIENCE", "CONVEROOM", "GATED REVERB", "HALL REVERB", "ROOM REVERB", "STUDIO"]
let heldSeconds: [String: Double] = ["DIGITAL DELAY": 2 * 5.1, "REVERSE": 2 * (2 * 4.1 + 0.05),
                                     "INVERSE": 2 * (2 * 5.1 + 0.05), "DIGITAL REVERB": 2 * 2 + 0.05]
let downshiftHistory = DownshiftMath.historyFrames(tempo: ModuleClock.tempo, beatsPerBar: 4, sampleRate: rate) * 2 * MemoryLayout<Float>.stride
func budget(_ name: String) -> Int {
    if name == "DOWNSHIFT" { return downshiftHistory + (64 << 10) }
    if let s = heldSeconds[name] { return (1 << 20) + Int(s * rate) * MemoryLayout<Float>.stride }
    return timeBased.contains(name) ? 1 << 20 : 128 << 10
}
let overBudget = per.filter { $0.1 > budget($0.0) }
print("  (DOWNSHIFT's recording at \(Int(ModuleClock.tempo)) BPM: \(kb(downshiftHistory)))")
check(overBudget.isEmpty, "every plug-in within budget (1 MB for delay / reverb time, plus the audio of the longest times; 128 KB the rest)" + (overBudget.isEmpty ? "" : ": " + overBudget.map { "\($0.0) \(kb($0.1))" }.joined(separator: ", ")))
let irRoom = per.first { $0.0 == "IR ROOM" }!.1
check(irRoom < 1 << 20, "IR ROOM shares its spaces' impulses: \(kb(irRoom)) per instance (was 9.9 MB)")

extension String { func leftPad(_ n: Int) -> String { count >= n ? self : String(repeating: " ", count: n - count) + self } }

// MARK: 2. 100 tracks × 10 plug-ins.
func session(_ chain: [String]) -> (bytes: Int, tracks: [(ChannelNode, [SlotNode])]) {
    let h0 = heap(), f0 = footprint()
    var tracks: [(ChannelNode, [SlotNode])] = []
    for t in 0..<100 {
        let n = ChannelNode(id: UUID(), kind: .audio, maximumFrames: AudioEngine.maximumFrames)
        n.configureSmoothing(sampleRate: rate)
        var slots: [SlotNode] = []
        for k in 0..<10 {
            let name = chain[(t * 10 + k) % chain.count]
            let m = makers.first { $0.0 == name }!
            slots.append(makeSlot(m.1, correlated: m.2))
        }
        tracks.append((n, slots))
    }
    for (_, slots) in tracks { play(slots, seconds: 0.2) }
    return (max(heap() - h0, footprint() - f0), tracks)
}
let mixChain = ["SCULPT", "PRESS", "GLUE", "DESK", "HEAT", "SIBIL", "SILENCE", "TRANSIENT", "EDGE", "TRIM"]
let mix = session(mixChain)
print("100 tracks × 10 plug-ins (mixing chain: \(mixChain.joined(separator: ", "))): \(mb(mix.bytes))")
let budgetMix = Double(env["MIX_BUDGET_MB"] ?? "16")!
check(Double(mix.bytes) / 1_048_576 < budgetMix, String(format: "the mixing session's engine memory is under %.0f MB", budgetMix))
withExtendedLifetime(mix.tracks) {}
let everyName = makers.map(\.0)
let every = session(everyName)
let downshifts = (0..<1000).filter { everyName[$0 % everyName.count] == "DOWNSHIFT" }.count
print("100 tracks × 10 plug-ins (every built-in in turn, \(everyName.count) kinds, \(downshifts) of them DOWNSHIFT): \(mb(every.bytes))")
let budgetEvery = Double(env["EVERY_BUDGET_MB"] ?? "300")!
check(Double(every.bytes) / 1_048_576 < budgetEvery, String(format: "the every-plug-in session's engine memory is under %.0f MB", budgetEvery))
withExtendedLifetime(every.tracks) {}
let node0 = heap()
var nodes: [ChannelNode] = []
for _ in 0..<100 { let n = ChannelNode(id: UUID(), kind: .midi, maximumFrames: AudioEngine.maximumFrames); n.configureSmoothing(sampleRate: rate); nodes.append(n) }
let perNode = (heap() - node0) / 100
print("one channel (buffers, MIDI out, console): \(kb(perNode))")
check(perNode < 256 << 10, "a channel holds under 256 KB (its MIDI scratch is the rendering thread's, was 363 KB)")
withExtendedLifetime(nodes) {}
let players0 = heap(), playersRSS0 = footprint()
let midiPlayers = (0..<100).map { _ in MidiTrackPlayer(usesSharedChase: true) }
let playerBytes = max(heap() - players0, footprint() - playersRSS0)
print("100 production MIDI track players (native note state + recording histories): \(mb(playerBytes)), \(kb(midiPlayers[0].noteStateBytes)) fixed note state/player")
check(playerBytes < 64 * 1_048_576, "100 production MIDI players remain below 64 MB including capture history")
withExtendedLifetime(midiPlayers) {}


// MARK: 3. 100 tracks of recorded audio, in clip files.
ClipFile.folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dawbreaker-memcheck-\(getpid())", isDirectory: true)
let clipSeconds = Double(env["CLIP_SECONDS"] ?? "20")!
func recorded(_ k: Int, seconds: Double) -> (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) {
    let n = Int(seconds * rate)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    var s: UInt32 = 77 &+ UInt32(k)
    for i in 0..<n {
        s = s &* 1_664_525 &+ 1_013_904_223
        l[i] = sinf(Float(i) * 0.01 * Float(1 + k % 7)) * 0.4 + Float(Int32(bitPattern: s)) / Float(Int32.max) * 0.05
        r[i] = l[i] * 0.9
    }
    return (l, r, n)
}
let c0 = heap()
var clips: [ClipBuffer] = []
for k in 0..<100 {
    let (l, r, n) = recorded(k, seconds: clipSeconds)
    clips.append(ClipBuffer.keeping(frames: n, left: l, right: r))
}
// Heap only: building each waveform cache borrows heap memory for a moment and gives it back
// (iPadOS returns big blocks at once; glibc keeps them mapped, so RssAnon would count them).
let clipBytes = heap() - c0
let samples = clips.reduce(0) { $0 + ClipBuffer.sampleBytes(frames: $1.frames) }
let waves = clips.reduce(0) { $0 + $1.wave.bytes }
print(String(format: "100 recorded clips of %.0f s: samples %@ + waveforms %@ in clip files; in the app's memory %@", clipSeconds, mb(samples), mb(waves), mb(clipBytes)))
check(clips.allSatisfy(\.isFileBacked), "every recorded clip lives in a clip file")
check(Double(clipBytes) < Double(samples + waves) * 0.05, "the app keeps under 5 % of the clips' audio in its own memory (\(mb(clipBytes)))")
let left = (try? FileManager.default.contentsOfDirectory(atPath: ClipFile.folder.path)) ?? []
check(left.isEmpty, "clip files leave nothing in their folder (\(left.count) files)")
let small = recorded(0, seconds: 1)
let short = ClipBuffer.keeping(frames: small.2, left: small.0, right: small.1)
check(!short.isFileBacked, "a one-second clip stays in memory (one-shots, short loops)")

// MARK: 4. Clip files sound exactly like clips in memory.
do {
    let (l, r, n) = recorded(3, seconds: 12)
    let heapL = UnsafeMutablePointer<Float>.allocate(capacity: n), heapR = UnsafeMutablePointer<Float>.allocate(capacity: n)
    heapL.update(from: l, count: n); heapR.update(from: r, count: n)
    let inMemory = ClipBuffer(frames: n, left: heapL, right: heapR)
    let inFile = ClipBuffer.keeping(frames: n, left: l, right: r)
    func region(_ b: ClipBuffer) -> RegionPlay {
        var p = RegionPlay(startFrames: 1000, endFrames: Int64(rate * 30), offsetFrames: 777, looped: true, gain: 0.8, buffer: b,
                           contentFrames: Int64(n), startBeats: 0, offsetBeats: 0, lengthBeats: 0)
        p.fadeInFrames = 4800; p.fadeOutFrames = 9600
        return p
    }
    let a = region(inMemory), b = region(inFile)
    let al = UnsafeMutablePointer<Float>.allocate(capacity: frames), ar = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    let bl = UnsafeMutablePointer<Float>.allocate(capacity: frames), br = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    var same = true
    var f: Int64 = 0
    while f < Int64(rate * 30) {
        for i in 0..<frames { al[i] = 0; ar[i] = 0; bl[i] = 0; br[i] = 0 }
        let to = f + Int64(frames)
        ChannelNode.mixRegion(a, buffer: inMemory, from: max(f, a.startFrames), to: min(to, a.endFrames), blockStart: f, left: al, right: ar)
        ChannelNode.mixRegion(b, buffer: inFile, from: max(f, b.startFrames), to: min(to, b.endFrames), blockStart: f, left: bl, right: br)
        for i in 0..<frames where al[i].bitPattern != bl[i].bitPattern || ar[i].bitPattern != br[i].bitPattern { same = false }
        f = to
    }
    check(same, "a looped, faded region plays bit-identical from a clip file and from memory")
    var waveSame = inMemory.wave.levels.count == inFile.wave.levels.count && inMemory.wave.stereo == inFile.wave.stereo
    for (x, y) in [(0, n), (5, 17), (1000, 70_000), (12_345, n - 3)] {
        for ch in -1...1 where inMemory.span(channel: ch, from: x, to: y) != inFile.span(channel: ch, from: x, to: y) { waveSame = false }
    }
    check(waveSame, "the waveform cache reads the same from a clip file")

    // MARK: 5. The prefetcher brings dropped pages back ahead of the playhead.
    let page = ClipFile.pageSize
    func resident(_ p: UnsafeMutablePointer<Float>, from: Int, to: Int) -> (Int, Int) {
        let start = Int(bitPattern: p + from) / page * page, end = Int(bitPattern: p + to)
        let count = (end - start + page - 1) / page
        var vec = [UInt8](repeating: 0, count: count)
        _ = mincore(UnsafeMutableRawPointer(bitPattern: start), end - start, &vec)
        return (vec.filter { $0 & 1 == 1 }.count, count)
    }
    let all = ClipBuffer.sampleBytes(frames: n) / 2
    // iPadOS drops clean pages when it needs room: do the same.
    _ = madvise(UnsafeMutableRawPointer(inFile.left), all, MADV_DONTNEED)
    _ = madvise(UnsafeMutableRawPointer(inFile.right), all, MADV_DONTNEED)
    let pf = ClipPrefetcher()
    pf.setRegions([b], cycle: (start: 1000, end: 1000 + Int64(rate * 2)), sampleRate: rate)
    let playhead = Int64(rate * 4)
    let pages = pf.passNow(position: playhead)
    // The next six seconds from the playhead: song 4 s … 10 s = source 777 + 3 s … (looped at 12 s).
    let from = 777 + Int(rate * 4) - 1000, to = from + Int(rate * ClipPrefetcher.aheadSeconds)
    let ahead = resident(inFile.left, from: from, to: min(n, to))
    let aheadR = resident(inFile.right, from: from, to: min(n, to))
    check(pages > 0 && ahead.0 == ahead.1 && aheadR.0 == aheadR.1,
          "the prefetcher reads the next \(Int(ClipPrefetcher.aheadSeconds)) s back into memory (\(ahead.0)/\(ahead.1) pages left, \(aheadR.0)/\(aheadR.1) right)")
    let cycleStart = resident(inFile.left, from: 777, to: 777 + Int(rate * 2))
    check(cycleStart.0 == cycleStart.1, "and the cycle's start (\(cycleStart.0)/\(cycleStart.1) pages)")
    let expected = 2 * (ahead.1 + cycleStart.1)
    check(abs(pages - expected) <= 4, "it reads only those windows, the rest is the system's (\(pages) pages read, \(expected) in the windows)")
    withExtendedLifetime((inMemory, inFile)) {}
}

// MARK: 6. The app's own self-test (Tests/MemorySelfTest.swift).
MainActor.assumeIsolated { SelfTest.memoryRegressions(check) }

// MARK: 7. Share of the iPad's memory.
let engineMB = Double(mix.bytes + clipBytes + perNode * 2) / 1_048_576
print(String(format: "Engine for 100 tracks × 10 plug-ins + 100 recorded clips: %.1f MB (2 %% of 8 GB = 164 MB, of 16 GB = 328 MB)", engineMB))
withExtendedLifetime(clips) {}
try? FileManager.default.removeItem(at: ClipFile.folder)
print(failures == 0 ? "memory: all checks passed" : "memory: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
