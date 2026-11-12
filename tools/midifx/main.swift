import Foundation
// tools/midifx/check.sh: built with the engine sources tools/dspsession compiles.
setbuf(stdout, nil)
let rate = 48_000.0, frames = 256
let framesPerBeat = rate * 60 / 120
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL:", msg) } else { print("ok  ", msg) } }

func ev(_ frame: Int, _ b0: UInt8, _ b1: UInt8, _ b2: UInt8) -> AUv3Unit.MIDIEventBytes {
    var e = AUv3Unit.MIDIEventBytes(); e.sampleOffset = Int32(frame); e.length = 3; e.b0 = b0; e.b1 = b1; e.b2 = b2; return e
}
func module(_ d: MidiProcessorDescriptor, _ values: [ParameterID: Double] = [:]) -> MidiProcessor {
    let m = d.make(); m.prepare(sampleRate: rate, maximumFrames: 4096)
    for (k, v) in values { m.setParameter(k, value: v) }
    return m
}
func host(block k: Int, recording: Bool) -> HostTiming {
    var h = HostTiming(); h.tempo = 120; h.sampleRate = rate; h.valid = true; h.playing = true; h.recording = recording
    h.frame = Int64(k * frames); h.beat = Double(k * frames) / framesPerBeat; h.clock = h.frame
    return h
}

struct Run { var recorded: [BeatEventRing.Item] = []; var played: [AUv3Unit.MIDIEventBytes] = [] }

/// A MIDI track with ARP (1/16) then KEYMAP (+12) and a region note (72 at beat 2.5): C3 held for
/// beats 0…1 while recording. `recordStages`: the stages before the record point.
func play(recordStages: Int) -> Run {
    let n = ChannelNode(id: UUID(), kind: .midi, maximumFrames: AudioEngine.maximumFrames)
    n.configureSmoothing(sampleRate: rate)
    let stages: [MidiStage] = [.internal(module(ArpModule.descriptor)), .internal(module(KeymapModule.descriptor, ["keymap.semitones": 12]))]
    let plan = MidiPlan(events: [.init(beat: 2.5, pitch: 72, velocity: 90), .init(beat: 2.75, pitch: 72, velocity: 0)])
    let player = MidiTrackPlayer()
    var entry = ChannelEntry(node: n, slots: [], midiStages: stages, instrument: nil, stockInstrument: nil, inputMonitor: false,
                             automation: nil, player: player, plan: plan, preview: nil, regions: [])
    entry.midiRecordStages = recordStages
    let scratch = RenderScratch(maximumFrames: 4096)
    let inL = UnsafeMutablePointer<Float>.allocate(capacity: 4096); inL.initialize(repeating: 0, count: 4096)
    let keys = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 4)
    var run = Run()
    let releaseBlock = Int(framesPerBeat) / frames      // beat 1
    for k in 0..<(Int(framesPerBeat) * 3 / frames) {
        var count = 0
        if k == 0 { keys[0] = ev(0, 0x90, 48, 100); count = 1 }
        if k == releaseBlock { keys[0] = ev(0, 0x80, 48, 0); count = 1 }
        let h = host(block: k, recording: true)
        n.renderSource(entry: entry, frames: frames, playing: true, host: h, positionFrames: h.frame, midi: UnsafePointer(keys), midiCount: count,
                       midiIsForThisTrack: true, inputL: inL, inputR: inL, scratch: scratch)
        for i in 0..<n.midiOutCount { var e = n.midiOut[i]; e.sampleOffset += Int32(k * frames); run.played.append(e) }
    }
    player.recordRing.drain { run.recorded.append($0) }
    return run
}

let ons: (Run) -> [Int] = { r in r.recorded.filter { $0.status & 0xF0 == 0x90 && $0.data2 > 0 }.map { Int($0.data1) } }
let playedOns: (Run) -> [Int] = { r in r.played.filter { $0.b0 & 0xF0 == 0x90 && $0.b2 > 0 }.map { Int($0.b1) } }

let atInput = play(recordStages: 0)
check(ons(atInput) == [48], "no record point: the take is the key played (one C3), not the arpeggio (\(ons(atInput)))")
check(playedOns(atInput).filter { $0 == 60 }.count >= 4, "no record point: the instrument hears the arpeggio, transposed (\(playedOns(atInput).count) notes)")

let afterArp = play(recordStages: 1)
let takeOns = ons(afterArp)
check(takeOns.count >= 4 && takeOns.allSatisfy { $0 == 48 }, "after ARP: the take is the arpeggio at the ARP's output (\(takeOns.count) notes of C3, not transposed)")
check(afterArp.recorded.filter { $0.status & 0xF0 == 0x80 }.count == takeOns.count, "after ARP: every recorded arp note ends")
check(afterArp.recorded.allSatisfy { $0.beat >= 0 && $0.beat <= 1.01 }, "after ARP: the take sits where it was played (beats 0…1)")
let heard = playedOns(afterArp)
check(heard.filter { $0 == 60 }.count == takeOns.count, "after ARP: the instrument hears the arp notes through the rest of the chain (KEYMAP +12)")
check(heard.filter { $0 == 84 }.count == 1, "after ARP: the region joins after the record point (72 → 84 once, not arpeggiated)")
check(playedOns(atInput).filter { $0 == 84 }.count >= 2, "without the point the region note goes through the ARP as well")

let atEnd = play(recordStages: 2)
check(ons(atEnd).count >= 4 && ons(atEnd).allSatisfy { $0 == 60 }, "after KEYMAP (end of chain): the take is transposed too")
check(playedOns(atEnd).filter { $0 == 72 }.count == 1, "after the last MIDI FX: the region plays straight to the instrument")
let pastEnd = play(recordStages: 9)
check(ons(pastEnd) == ons(atEnd), "a record point past the chain's end is the chain's end")

// REMAP (Logic's Modifier)
do {
    let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 64)
    let input = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 8)
    input[0] = ev(3, 0xB2, 1, 64); input[1] = ev(5, 0x92, 60, 100); input[2] = ev(7, 0xB2, 7, 99); input[3] = ev(9, 0xD2, 40, 0)
    var m = module(RemapModule.descriptor)
    var c = m.process(frames: frames, host: host(block: 0, recording: false), input: input, inputCount: 4, output: out, capacity: 64)
    check(c == 4 && out[0].b0 == 0xB2 && out[0].b1 == 11 && out[0].b2 == 64 && out[0].sampleOffset == 3, "REMAP: mod wheel comes out as CC 11 on its channel, same time")
    check(out[1].b0 == 0x92 && out[2].b1 == 7 && out[3].b0 == 0xD2, "REMAP: notes, other CCs and aftertouch pass through")
    m = module(RemapModule.descriptor, ["remap.add": -127, "remap.scale": -100, "remap.thru": 1])
    c = m.process(frames: frames, host: host(block: 0, recording: false), input: input, inputCount: 1, output: out, capacity: 64)
    check(c == 2 && out[0].b1 == 1 && out[1].b1 == 11 && out[1].b2 == 63, "REMAP: THRU keeps the original; Add −127, Scale −100 % inverts (64 → 63)")
    m = module(RemapModule.descriptor, ["remap.source": 1, "remap.out": 74, "remap.scale": 200])
    c = m.process(frames: frames, host: host(block: 0, recording: false), input: input, inputCount: 4, output: out, capacity: 64)
    check(c == 4 && out[3].b0 == 0xB2 && out[3].b1 == 74 && out[3].b2 == 80, "REMAP: aftertouch source to CC 74, scaled 200 %")
    check(RemapModule.mapped(120, add: 0, scale: 200) == 127 && RemapModule.mapped(10, add: -20, scale: 100) == 0, "REMAP: results stay 0…127")
}

// GROOVE: TIMING reaches its whole 0 … 60 ms (it used to stop at the end of the block, about
// 5 ms), and every note keeps its length.
do {
    let m = module(GrooveModule.descriptor, ["groove.timing": 60, "groove.velocity": 0])
    let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 64)
    let input = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 4)
    var onAt: [Int] = [], lengths: [Int] = [], started: [UInt8: Int] = [:]
    // A note every 12 blocks (64 ms), 6 blocks long: 333 notes, then 24 quiet blocks so the last
    // pushed starts and releases (up to 60 ms, about 11 blocks, late) all come out.
    for k in 0..<(333 * 12 + 24) {
        var c = 0
        if k < 333 * 12 && k % 12 == 0 { input[0] = ev(10, 0x90, UInt8(60 + k / 12 % 2), 100); c = 1 }
        if k < 333 * 12 && k % 12 == 6 { input[0] = ev(10, 0x80, UInt8(60 + k / 12 % 2), 0); c = 1 }
        let n = m.process(frames: frames, host: host(block: k, recording: false), input: input, inputCount: c, output: out, capacity: 64)
        for j in 0..<n {
            let at = k * frames + Int(out[j].sampleOffset)
            if out[j].b0 & 0xF0 == 0x90 { onAt.append(at - (k / 12 * 12 * frames + 10)); started[out[j].b1] = at }
            else if let s = started[out[j].b1] { lengths.append(at - s) }
        }
    }
    let ms = onAt.map { Double($0) / rate * 1000 }
    let latest = ms.max() ?? 0, mean = ms.reduce(0, +) / Double(max(1, ms.count))
    check(ms.count == 333 && latest > 50 && latest <= 60.01 && mean > 22 && mean < 38,
          String(format: "GROOVE: TIMING 60 ms pushes notes 0 … 60 ms late (latest %.1f ms, mean %.1f ms, %d notes)", latest, mean, ms.count))
    check(lengths.count == ms.count && lengths.allSatisfy { $0 == 6 * frames }, "GROOVE: every pushed note keeps its length (\(Set(lengths)))")
}

// CPU: each MIDI FX on a busy stream — an 8-note chord on every beat (off on the next), a CC
// every 64 frames — 256-frame blocks at 48 kHz, one minute of audio.
let blocks = Int(rate * 60) / frames
let busy = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 64)
let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 2048)
let chord: [UInt8] = [48, 52, 55, 59, 62, 64, 67, 71]
func busyBlock(_ k: Int) -> Int {
    var c = 0
    let start = k * frames, beatFrames = Int(framesPerBeat)
    if start % beatFrames < frames {             // a beat starts in this block
        let f = beatFrames - (start % beatFrames == 0 ? beatFrames : start % beatFrames)
        let at = start % beatFrames == 0 ? 0 : f
        for p in chord { busy[c] = ev(at, 0x80, p, 0); c += 1 }
        for p in chord { busy[c] = ev(at, 0x90, p, 100); c += 1 }
    }
    for f in stride(from: 0, to: frames, by: 64) { busy[c] = ev(f, 0xB0, 1, UInt8((k * 4 + f / 64) % 128)); c += 1 }
    return c
}
var worst = 0.0
for d in MidiEffectCatalog.all {
    let m = module(d)
    var emitted = 0
    let t0 = DispatchTime.now().uptimeNanoseconds
    for k in 0..<blocks {
        let c = busyBlock(k)
        emitted += m.process(frames: frames, host: host(block: k, recording: false), input: busy, inputCount: c, output: out, capacity: 2048)
    }
    let pct = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 60 * 100
    worst = max(worst, pct)
    print(String(format: "midifx CPU: %-8@ %.4f %% of one core (%d events out)", d.displayName as NSString, pct, emitted))
}
check(worst < 2, String(format: "every MIDI FX stays under 2 %% of one core (worst %.4f %%)", worst))
check(worst < 0.25, String(format: "every MIDI FX stays under the 0.25 %% instrument goal (worst %.4f %%)", worst))

print(failures == 0 ? "midifx: all checks passed" : "midifx: \(failures) failed")
if failures > 0 { exit(1) }
