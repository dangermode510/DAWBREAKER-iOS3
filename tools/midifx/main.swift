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

/// A MIDI track with ARP (1/16) then KEYMAP (+12) and a region note (72, beats 2.5 … 2.875): C3 held for
/// beats 0…1 while recording. `recordStages`: the stages before the record point.
func play(recordStages: Int) -> Run {
    let n = ChannelNode(id: UUID(), kind: .midi, maximumFrames: AudioEngine.maximumFrames)
    n.configureSmoothing(sampleRate: rate)
    let stages: [MidiStage] = [.internal(module(ArpModule.descriptor)), .internal(module(KeymapModule.descriptor, ["keymap.semitones": 12]))]
    let plan = MidiPlan(events: [.init(beat: 2.5, pitch: 72, velocity: 90), .init(beat: 2.875, pitch: 72, velocity: 0)])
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

// Native UMP data takes the same stock effect entry points, without a byte-only roundtrip.
do {
    typealias E = AUv3Unit.MIDIEventBytes
    let ins = UnsafeMutablePointer<E>.allocate(capacity: 16), outs = UnsafeMutablePointer<E>.allocate(capacity: 128)
    defer { ins.deallocate(); outs.deallocate() }
    let note = UMPVoice(word0: 0x41933c01, word1: 0x8123abcd)!
    let other = note.withGroup(2)
    let expression = UMPVoice(word0: 0x41633c00, word1: 0x81234567)!
    ins[0] = E(ump: note, sampleOffset: 7, port: 1); ins[1] = E(ump: other, sampleOffset: 9, port: 1)
    ins[2] = E(ump: expression, sampleOffset: 11, port: 1); ins[3] = E(ump: note.noteOff(velocity: 0x3456), sampleOffset: 13, port: 1)
    let keymap = module(KeymapModule.descriptor, ["keymap.semitones": 5])
    let count = keymap.process(frames: frames, host: host(block: 0, recording: false), input: ins, inputCount: 4, output: outs, capacity: 128)
    check(count == 4 && outs[0].ump == note.withPitch(65) && outs[1].ump == other.withPitch(65) && outs[2].ump == expression.withPitch(65) && outs[3].ump == note.noteOff(velocity: 0x3456).withPitch(65), "native KEYMAP preserves group, attack/release velocity and per-note bend at mapped pitch")
    let velocity = module(VelocityModule.descriptor, ["velocity.scale": 50])
    _ = velocity.process(frames: frames, host: host(block: 0, recording: false), input: ins, inputCount: 1, output: outs, capacity: 128)
    check(outs[0].ump?.velocity16 == UInt16((Double(note.velocity16) * 0.5).rounded()) && outs[0].ump?.word0 == note.word0, "native VELOCITY scales all 16 bits")
    let remap = module(RemapModule.descriptor)
    let cc = UMPVoice(word0: 0x41B30100, word1: 0x81234567)!
    ins[0] = E(ump: cc, sampleOffset: 13, port: 5)
    _ = remap.process(frames: frames, host: host(block: 0, recording: false), input: ins, inputCount: 1, output: outs, capacity: 128)
    check(outs[0].ump?.controller32 == cc.controller32 && outs[0].ump?.index == 11 && outs[0].group == cc.group && outs[0].port == 5, "native REMAP preserves 32-bit value, group and source")
    let groove = module(GrooveModule.descriptor, ["groove.timing": 0, "groove.velocity": 0, "groove.pitch": 0, "groove.chance": 100])
    ins[0] = E(ump: note, sampleOffset: 7, port: 1); ins[1] = E(ump: expression, sampleOffset: 11, port: 1)
    let g = groove.process(frames: frames, host: host(block: 0, recording: false), input: ins, inputCount: 2, output: outs, capacity: 128)
    check(g == 2 && outs[0].ump == note && outs[1].ump == expression, "native GROOVE neutral timing retains all raw words")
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

// REMAP (Modifier)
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

// ARP follows the transport: steps on the song's grid, the pattern restarts on play / locate /
// cycle wrap, and stopping the song ends the arp (latched notes too) with every note ended.
do {
    let stepFrames = Int(framesPerBeat / 4)                  // 1/16 at 120 BPM: 6000 frames
    let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 256)
    let input = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 16)
    struct Hit { let at: Int; let on: Bool; let pitch: Int }
    /// One block at song frame `songFrame` (nil = stopped); `at` counts the arp's own blocks.
    func block(_ m: MidiProcessor, _ k: Int, song songFrame: Int?, _ events: [AUv3Unit.MIDIEventBytes], into hits: inout [Hit]) {
        var h = HostTiming(); h.tempo = 120; h.sampleRate = rate; h.valid = true
        if let s = songFrame { h.playing = true; h.frame = Int64(s); h.beat = Double(s) / framesPerBeat }
        for (i, e) in events.enumerated() { input[i] = e }
        let c = m.process(frames: frames, host: h, input: input, inputCount: events.count, output: out, capacity: 256)
        for j in 0..<c where out[j].b0 & 0xE0 == 0x80 {
            hits.append(Hit(at: k * frames + Int(out[j].sampleOffset), on: out[j].b0 & 0xF0 == 0x90 && out[j].b2 > 0, pitch: Int(out[j].b1)))
        }
    }
    func balanced(_ hits: [Hit]) -> Bool {
        var down = Set<Int>()
        for x in hits { if x.on { down.insert(x.pitch) } else { down.remove(x.pitch) } }
        return down.isEmpty
    }
    let chordOn = [ev(0, 0x90, 48, 100), ev(0, 0x90, 52, 100), ev(0, 0x90, 55, 100)]
    let chordOff = [ev(0, 0x80, 48, 0), ev(0, 0x80, 52, 0), ev(0, 0x80, 55, 0)]

    // LATCH on, a chord for one beat, the song plays two beats then stops for two.
    let latched = module(ArpModule.descriptor, ["arp.latch": 1])
    var hits: [Hit] = []
    let playBlocks = Int(framesPerBeat) * 2 / frames, beatBlock = Int(framesPerBeat) / frames
    for k in 0..<(playBlocks * 2) {
        let ev: [AUv3Unit.MIDIEventBytes] = k == 0 ? chordOn : k == beatBlock ? chordOff : []
        block(latched, k, song: k < playBlocks ? k * frames : nil, ev, into: &hits)
    }
    let stopAt = playBlocks * frames
    let onsPlaying = hits.filter { $0.on && $0.at < stopAt }
    check(onsPlaying.count == 2 * 4 * 1 + 0 && onsPlaying.allSatisfy { $0.at % stepFrames == 0 },
          "ARP: while playing, every step lands on the song's 1/16 grid (\(onsPlaying.count) steps over 2 beats, LATCH keeps it going after release)")
    check(onsPlaying.map { $0.pitch }.prefix(4) == [48, 52, 55, 48], "ARP: UP plays the held chord low to high from the first step")
    check(!hits.contains { $0.on && $0.at >= stopAt }, "ARP: stopping the song stops the arp, latched notes included (no note after the stop)")
    check(balanced(hits), "ARP: every arp note ends at the stop (no hung notes)")

    // Cycle: beats 0…1 loop twice with the chord held the whole time; each lap is the same pattern.
    let cycle = module(ArpModule.descriptor)
    hits = []
    let lapBlocks = Int(framesPerBeat) / frames
    for k in 0..<(lapBlocks * 2) {
        block(cycle, k, song: (k % lapBlocks) * frames, k == 0 ? chordOn : [], into: &hits)
    }
    let lapFrames = lapBlocks * frames
    let lap1 = hits.filter { $0.on && $0.at < lapFrames }.map { $0.pitch }
    let lap2 = hits.filter { $0.on && $0.at >= lapFrames }.map { $0.pitch }
    check(lap1 == [48, 52, 55, 48] && lap2 == lap1 && hits.contains { $0.on && $0.at == lapFrames },
          "ARP: a cycle wrap starts the pattern again from its first note, on the cycle start (\(lap1) then \(lap2))")
    check(hits.filter { !$0.on && $0.at == lapFrames }.count <= 1 && balanced(hits + chordOff.map { Hit(at: 0, on: false, pitch: Int($0.b1)) }),
          "ARP: the note sounding at the wrap ends there")

    // Stopped: keys play as plain notes (never arpeggiated, nothing latches); letting go ends them.
    let stopped = module(ArpModule.descriptor, ["arp.latch": 1])
    hits = []
    for k in 0..<(lapBlocks * 2) { block(stopped, k, song: nil, k == 0 ? chordOn : k == lapBlocks ? chordOff : [], into: &hits) }
    check(hits.filter { $0.on }.map { $0.pitch } == [48, 52, 55] && hits.filter { $0.on }.allSatisfy { $0.at == 0 },
          "ARP: stopped, keys play as plain notes, no arpeggio (\(hits.filter { $0.on }.map { $0.pitch }))")
    check(!hits.contains { $0.on && $0.at >= lapFrames } && balanced(hits), "ARP: stopped, letting go ends them, LATCH or not")

    // A region's chord with LATCH on: the ARP stops when the region's notes end (they never latch).
    let region = module(ArpModule.descriptor, ["arp.latch": 1])
    hits = []
    let tag: (AUv3Unit.MIDIEventBytes) -> AUv3Unit.MIDIEventBytes = { var e = $0; e.port = MidiTrackPlayer.regionPort; return e }
    for k in 0..<(lapBlocks * 2) {
        block(region, k, song: k * frames, k == 0 ? chordOn.map(tag) : k == lapBlocks ? chordOff.map(tag) : [], into: &hits)
    }
    check(hits.contains { $0.on } && !hits.contains { $0.on && $0.at >= lapFrames } && balanced(hits),
          "ARP: a region's notes end the arp when they end, LATCH on (LATCH holds only keys being played)")

    // Live keys and region notes in one block arrive as two runs; the ARP takes them in time order.
    let mixed = module(ArpModule.descriptor)
    hits = []
    let late = ev(200, 0x90, 60, 100), early = tag(ev(0, 0x90, 48, 100))
    block(mixed, 0, song: 0, [late, early], into: &hits)
    check(hits.first?.pitch == 48 && hits.first?.at == 0, "ARP: events are taken in time order, whichever run they came in")

    // Play pressed with keys already held: the pattern starts from its first note on the play.
    let start = module(ArpModule.descriptor)
    hits = []
    for k in 0..<lapBlocks { block(start, k, song: nil, k == 0 ? chordOn : [], into: &hits) }
    let before = hits.count
    for k in lapBlocks..<(lapBlocks * 2) { block(start, k, song: (k - lapBlocks) * frames + 3 * stepFrames, [], into: &hits) }
    let afterPlay = hits[before...].filter { $0.on }
    check(afterPlay.first?.pitch == 48 && afterPlay.first?.at == lapFrames, "ARP: pressing play restarts the pattern from its first note at once")
}

// Every MIDI FX is a stock plug-in (none is 500-series); the old 500-series ARP id opens as the
// ARPEGGIATOR; each face preview is what the engine plays; the live activity ring sees it all.
do {
    let arp = ArpModule.descriptor
    check(MidiEffectCatalog.all.count == 8 && MidiEffectCatalog.descriptor(for: "danger.arp")?.typeID == arp.typeID
          && !MidiEffectCatalog.all.contains { $0.typeID == "danger.arp" },
          "MIDI FX: eight stock MIDI FX; the old 500-series ARP id opens as the ARPEGGIATOR and is listed once")
    let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 256)
    let input = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 8)
    let input8 = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 64)
    /// 64 controller moves a block (128 ring events with what comes out).
    func busyFeed(_ k: Int, into p: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>) -> Int {
        for i in 0..<64 { p[i] = ev(i * 4, 0xB0, 1, UInt8((k + i) % 128)) }
        return 64
    }
    func run(_ d: MidiProcessorDescriptor, _ values: [ParameterID: Double], played: [UInt8], blocks: Int) -> [Int] {
        let m = module(d, values)
        var ons: [Int] = []
        for k in 0..<blocks {
            var c = 0
            if k == 0 { for p in played { input[c] = ev(0, 0x90, p, 100); c += 1 } }
            let n = m.process(frames: frames, host: host(block: k, recording: false), input: input, inputCount: c, output: out, capacity: 256)
            for j in 0..<n where out[j].b0 & 0xF0 == 0x90 && out[j].b2 > 0 { ons.append(Int(out[j].b1)) }
        }
        return ons
    }
    let played: [UInt8] = [60, 67, 64]            // C, G, E as played
    var preview = true
    for mode in 0..<5 {
        for oct in 0..<4 {
            let v: [ParameterID: Double] = ["arp.mode": Double(mode), "arp.octaves": Double(oct), "arp.rate": 0]
            let a = run(arp, v, played: played, blocks: 94 * 2)
            if let p = ArpModule.pattern(mode: mode, octaves: oct + 1, played: played.map { Int($0) }, steps: min(16, a.count)),
               Array(a.prefix(p.count)) != p { preview = false; print("  mode \(mode) oct \(oct): plays \(a.prefix(16)), face shows \(p)") }
        }
    }
    check(preview, "ARPEGGIATOR: the face's PATTERN strip matches the notes played, every MODE (but RANDOM) and OCTAVES")
    check(ArpModule.pattern(mode: ArpModule.randomMode, octaves: 1, played: [60], steps: 4) == nil, "ARPEGGIATOR: RANDOM has no fixed pattern to show")

    // CHORD: the face's "C3 PLAYS" and keyboard are the notes one key plays, every shape and voicing.
    var chordSame = true
    for type in 0..<11 { for voicing in 0..<3 {
        let played = run(ChordModule.descriptor, ["chord.type": Double(type), "chord.voicing": Double(voicing), "chord.scale": 0], played: [48], blocks: 1)
        if played != ChordModule.chord(root: 48, type: type, voicing: voicing, mask: 0) { chordSame = false }
    } }
    check(chordSame, "CHORD: the face's chord preview matches the notes played, every CHORD and VOICING")
    // KEYMAP and VELOCITY: the face's curves are the engine's.
    let keymap = run(KeymapModule.descriptor, ["keymap.semitones": 5, "keymap.snap": 0], played: [60], blocks: 1)
    check(keymap == [KeymapModule.mapped(60, shift: 5, snap: 0)], "KEYMAP: the face's mapping is the engine's")
    let vm = module(VelocityModule.descriptor, ["velocity.curve": 0.5, "velocity.scale": 80, "velocity.offset": 10, "velocity.max": 110])
    input[0] = ev(0, 0x90, 60, 70)
    let vn = vm.process(frames: frames, host: host(block: 0, recording: false), input: input, inputCount: 1, output: out, capacity: 256)
    check(vn == 1 && out[0].b2 == VelocityModule.mapped(70, scale: 80, offset: 10, curve: 0.5, min: 1, max: 110), "VELOCITY: the face's CURVE is the engine's")

    // The live activity ring: what went in and came out, held notes, the clock.
    let cm = module(ChordModule.descriptor) as! MidiModuleBase
    input[0] = ev(10, 0x90, 60, 100)
    _ = cm.process(frames: frames, host: host(block: 0, recording: false), input: input, inputCount: 1, output: out, capacity: 256)
    let a = cm.activity
    let ev0 = a.recent(seconds: 4)
    check(ev0.filter { !$0.out }.count == 1 && ev0.filter { $0.out && $0.isNoteOn }.map { Int($0.data1) } == [60, 64, 67]
          && ev0.allSatisfy { $0.frame == 10 } && a.now == Int64(frames),
          "LIVE: the activity ring holds the key in and the chord out, at their frames")
    check(a.isHeld(60, out: false) && a.heldPitches(out: true) == [60, 64, 67] && a.anyHeld, "LIVE: held notes in and out are known")
    input[0] = ev(0, 0x80, 60, 0)
    _ = cm.process(frames: frames, host: host(block: 1, recording: false), input: input, inputCount: 1, output: out, capacity: 256)
    check(!a.anyHeld && a.total == 8, "LIVE: releasing the key clears what is held")
    let packed = MidiActivity.Event(frame: 0xFF_FFFF_FFFF, out: true, status: 0xB3, data1: 127, data2: 1)
    check(MidiActivity.Event(packed: packed.packed) == packed, "LIVE: an event packs into one word and back")
    // The ring never shows more than three quarters of itself (the writer is never under the reader).
    let ctl = module(KeymapModule.descriptor) as! MidiModuleBase
    for k in 0..<100 {
        let c = busyFeed(k, into: input8)
        _ = ctl.process(frames: frames, host: host(block: k, recording: false), input: input8, inputCount: c, output: out, capacity: 256)
    }
    check(ctl.activity.recent(seconds: 60).count <= MidiActivity.capacity * 3 / 4 && ctl.activity.total > MidiActivity.capacity,
          "LIVE: a busy controller wraps the ring and the face still reads a safe window")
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
