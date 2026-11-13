import Foundation

// GRAND offline renders for listening and measurement (tools/grand/check.sh).
// A take is a list of MIDI events at times in seconds; it renders through the same host the app uses.

struct GrandTake {
    var events: [(Double, UInt8, UInt8, UInt8)] = []   // time, status, data1, data2
    mutating func note(_ n: Int, _ at: Double, _ len: Double, _ vel: Int) {
        events.append((at, 0x90, UInt8(n), UInt8(vel)))
        events.append((at + len, 0x80, UInt8(n), 0))
    }
    mutating func pedal(_ down: Bool, _ at: Double) { events.append((at, 0xB0, 64, down ? 127 : 0)) }
}

enum GrandRender {
    static let rate: Double = 48_000

    /// Renders `seconds` of a take; returns left and right.
    static func run(_ take: GrandTake, seconds: Double, set: [String: Double] = [:]) -> ([Float], [Float]) {
        let frames = 256
        var values = Grand.ix.defaults
        for (k, v) in set { values[Grand.ix[k]] = v }
        let total = Int(seconds * rate) / frames
        var perBlock = [[AUv3Unit.MIDIEventBytes]](repeating: [], count: total)
        for (at, s, d1, d2) in take.events {
            let f = Int(at * rate)
            if f / frames < total { perBlock[f / frames].append(.init(sampleOffset: Int32(f % frames), length: 3, b0: s, b1: d1, b2: d2)) }
        }
        for i in perBlock.indices { perBlock[i].sort { $0.sampleOffset < $1.sampleOffset } }
        let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        let events = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 128)
        defer { l.deallocate(); r.deallocate(); events.deallocate() }
        let host = KitSynthHost(index: Grand.ix, dsp: GrandSynth(), mailbox: KitMailbox(values: values))
        let clock = HostClockBox()
        clock.sampleRate = rate
        host.prepare(sampleRate: rate, maximumFrames: frames, clock: clock)
        var outL: [Float] = [], outR: [Float] = []
        outL.reserveCapacity(total * frames); outR.reserveCapacity(total * frames)
        for b in 0..<total {
            let ev = perBlock[b]
            for (i, e) in ev.enumerated() { events[i] = e }
            for i in 0..<frames { l[i] = 0; r[i] = 0 }
            host.render(StereoBlock(left: l, right: r, frames: frames), midi: events, midiCount: ev.count)
            for i in 0..<frames { outL.append(l[i]); outR.append(r[i]) }
        }
        return (outL, outR)
    }

    static func wav(_ path: String, _ l: [Float], _ r: [Float]) {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        let n = l.count
        d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + n * 4))
        d.append("WAVEfmt ".data(using: .ascii)!); u32(16); u16(1); u16(2); u32(UInt32(rate)); u32(UInt32(rate) * 4); u16(4); u16(16)
        d.append("data".data(using: .ascii)!); u32(UInt32(n * 4))
        for i in 0..<n {
            u16(UInt16(bitPattern: Int16(max(-1, min(1, l[i])) * 32767)))
            u16(UInt16(bitPattern: Int16(max(-1, min(1, r[i])) * 32767)))
        }
        try? d.write(to: URL(fileURLWithPath: path))
    }

    static func raw(_ path: String, _ x: [Float]) {
        x.withUnsafeBufferPointer { try? Data(buffer: $0).write(to: URL(fileURLWithPath: path)) }
    }

    /// The listening takes: a C major chord, a bass octave, a pedalled phrase.
    static func listening(into dir: String) {
        var chord = GrandTake()
        for n in [48, 60, 64, 67, 72] { chord.note(n, 0.1, 3.0, 92) }
        let a = run(chord, seconds: 4.5); wav(dir + "/chord-c-major.wav", a.0, a.1)
        var bass = GrandTake()
        bass.note(24, 0.1, 4.0, 105); bass.note(36, 0.1, 4.0, 105)
        let b = run(bass, seconds: 5.5); wav(dir + "/bass-octave-c1-c2.wav", b.0, b.1)
        var phrase = GrandTake()
        // I – vi – IV – V in C with the pedal changed on each chord, a melody on top.
        let chords: [[Int]] = [[36, 48, 55, 64], [33, 45, 52, 60], [29, 41, 53, 57], [31, 43, 50, 59]]
        let melody: [(Int, Double)] = [(76, 0), (79, 0.5), (84, 1), (83, 1.5), (81, 2), (76, 2.5), (77, 3), (81, 3.5), (79, 4), (74, 4.5), (77, 5), (74, 5.5), (72, 6)]
        for (i, c) in chords.enumerated() {
            let t = 0.1 + Double(i) * 1.6
            phrase.pedal(false, t - 0.02); phrase.pedal(true, t + 0.05)
            for (j, n) in c.enumerated() { phrase.note(n, t + Double(j) * 0.012, 0.6, 70 + j * 6) }
        }
        for (n, beat) in melody { phrase.note(n, 0.1 + beat * 0.8 * 1.333, 0.45, 96) }
        phrase.pedal(false, 7.6)
        let p = run(phrase, seconds: 9.5); wav(dir + "/phrase-pedalled.wav", p.0, p.1)
        var scale = GrandTake()
        for (i, n) in stride(from: 21, through: 108, by: 3).enumerated() { scale.note(n, 0.1 + Double(i) * 0.22, 0.2, 80) }
        let s = run(scale, seconds: 9.0); wav(dir + "/keyboard-sweep.wav", s.0, s.1)
        var dyn = GrandTake()
        for (i, v) in [20, 40, 60, 80, 100, 127].enumerated() { dyn.note(60, 0.1 + Double(i) * 0.9, 0.8, v) }
        let d = run(dyn, seconds: 6.0); wav(dir + "/c4-velocity-steps.wav", d.0, d.1)
    }

    /// Dry single notes (no room, mono) as raw float files for measurement.
    static func singles(into dir: String) {
        for n in [21, 24, 28, 36, 48, 60, 72, 84, 96, 108] {
            for vel in [30, 64, 100, 127] {
                var t = GrandTake()
                t.note(n, 0.0, 7.0, vel)
                let x = run(t, seconds: 7.5, set: ["grand.room": 0, "grand.width": 0])
                raw(dir + "/n\(n)_v\(vel).f32", x.0)
            }
        }
    }
}

enum GrandTool {
    static func main(_ args: [String]) {
        if args.count >= 3 && args[1] == "listen" { GrandRender.listening(into: args[2]) }
        if args.count >= 3 && args[1] == "singles" { GrandRender.singles(into: args[2]) }
    }
}
