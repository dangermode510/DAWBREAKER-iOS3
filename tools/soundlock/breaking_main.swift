import Foundation
// R SOUND LOCK, BreaKing: the built-in BreaKing's KnockEngine (Stock/BreakBoss) with factory kits
// (pads synthesized as the engine plays them when no sound file is loaded), in each SOUND MODE
// (Modern, Vintage, Texture), at the INIT values and every knob at 27 % and 73 % (switches at INIT),
// played as DAWBREAKER plays it: every pad, then 808 notes, MIDI with sample offsets inside the
// uneven block pattern, the song's clock running at 140 BPM. One entry per kit (every 31st
// factory kit). SL_ONLY=MODE for one sound mode (0, 1, 2).
let only = ProcessInfo.processInfo.environment["SL_ONLY"]
let t0 = Date()
let rate = SoundLock.rate
let kits = Array(stride(from: 0, to: KitLibrary.factory.count, by: 31))

func play(kit k: Int, mode: Float, travel: Double?) -> String {
    let engine = KnockEngine()
    engine.prepare(sampleRate: rate, maxFrames: SoundLock.maxBlock)
    let def = KitLibrary.factory[k]
    let samples = (0..<Pad.count).map { DrumSynth.render(def.pads[$0], sampleRate: rate, seed: UInt32($0 + 1)) }
    engine.kitHandoff.publish(KitBuffers(name: def.name, samples: samples, settings: Array(repeating: PadSettings(), count: Pad.count),
                                         bassHz: def.bassHz, renderSampleRate: rate))
    for p in KParam.allCases {
        let v: Float = (p.isKnob ? travel.map { Float($0) } : nil) ?? p.defaultValue
        engine.setParam(p, v)
    }
    engine.setParam(.soundMode, mode)
    // Every pad in turn (one every 2,000 frames), then 808 notes up the bass range.
    var events: [SoundLock.Event] = (0..<Pad.count).map { (at: $0 * 2_000 + 7, bytes: (UInt8(0x90), UInt8(Pad.firstNote + $0), UInt8(100))) }
    for (k, n) in Pad.bassNoteRange.prefix(6).enumerated() { events.append((at: 26_000 + k * 3_301, bytes: (0x90, UInt8(n), UInt8(80 + k * 8)))) }
    let l = UnsafeMutablePointer<Float>.allocate(capacity: SoundLock.maxBlock), r = UnsafeMutablePointer<Float>.allocate(capacity: SoundLock.maxBlock)
    defer { l.deallocate(); r.deallocate() }
    var h = SoundLock.Hash()
    var i = 0, b = 0, beat = 0.0
    let frames = 48_000
    while i < frames {
        let n = min(SoundLock.blocks[b % SoundLock.blocks.count], frames - i)
        for e in events where e.at >= i && e.at < i + n { engine.hostMIDI(offset: e.at - i, status: e.bytes.0, data1: e.bytes.1, data2: e.bytes.2) }
        var host = BBHostTiming()
        host.tempo = 140; host.beat = beat; host.playing = true
        engine.render(frames: n, left: l, right: r, host: host)
        for k in 0..<n { h.add(l[k]); h.add(r[k]) }
        beat += Double(n) / rate * 140 / 60
        i += n; b += 1
    }
    return h.entry
}

var lines = 0
for mode: Float in [0, 1, 2] where only == nil || only == String(Int(mode)) {
    for setting in SoundLock.settings {
        SoundLock.line("breaking/BreaKing mode \(Int(mode))", setting.name, kits.map { play(kit: $0, mode: mode, travel: setting.travel) }); lines += 1
    }
}
SoundLock.done("BreaKing", 1, lines, since: t0)
