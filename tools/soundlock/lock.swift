import Foundation
// R SOUND LOCK, the shared part: the fixed test signals, the uneven block pattern, the MIDI
// scripts, the three settings every plug-in is rendered at, and the hash of the output bits.
// Every program of tools/soundlock prints one line per plug-in and setting:
//   LOCK <tab> family/NAME <tab> setting <tab> hash@peak hash@peak …   (one entry per signal)
// The hash is FNV-1a over every output sample's bit pattern, left then right, so one changed bit
// anywhere changes it; the peak (dBFS, 0.1 dB) says how loud the output was, to read a mismatch by.

enum SoundLock {
    static let rate = 48_000.0
    /// Half a second per signal.
    static let count = 24_000
    /// The largest block (the engine's chunk); the pattern below never passes it.
    static let maxBlock = 256
    /// Uneven block sizes, repeated: a kernel must give the same samples whatever the split
    /// (one-frame blocks included), as the engine hands it any size up to 256.
    static let blocks = [256, 31, 256, 128, 1, 200, 64, 256, 97]

    struct Signal { let name: String; let left: [Float]; let right: [Float] }

    /// Deterministic noise in −1 … 1 (an integer hash of the frame index, so no platform RNG).
    static func noise(_ i: Int, _ seed: UInt32) -> Float {
        var x = UInt32(truncatingIfNeeded: i) &* 1_664_525 &+ seed
        x ^= x >> 13; x = x &* 1_274_126_177; x ^= x >> 16
        return Float(Double(x) / Double(UInt32.max) * 2 - 1)
    }

    /// Impulse, sine, sweep, white noise, silence, a stereo pair and transients.
    static let signals: [Signal] = {
        let n = count
        func make(_ name: String, _ f: (Int) -> (Double, Double)) -> Signal {
            var l = [Float](repeating: 0, count: n), r = l
            for i in 0..<n { let s = f(i); l[i] = Float(s.0); r[i] = Float(s.1) }
            return Signal(name: name, left: l, right: r)
        }
        let tau = 2 * Double.pi
        return [
            // A full-scale click on the left, a smaller one on the right a little later.
            make("impulse") { i in (i == 0 ? 1 : 0, i == 100 ? 0.5 : 0) },
            make("sine") { i in let s = 0.5 * sin(tau * 997 * Double(i) / rate); return (s, s) },
            // Exponential sweep 20 Hz → 20 kHz over the half second.
            make("sweep") { i in
                let t = Double(i) / rate, T = Double(n) / rate, k = log(1000.0)
                let s = 0.5 * sin(tau * 20 * T / k * (exp(t / T * k) - 1))
                return (s, s)
            },
            make("noise") { i in (Double(noise(i, 1_013_904_223)) * 0.5, Double(noise(i, 22_695_477)) * 0.5) },
            make("silence") { _ in (0, 0) },
            // Different tones left and right, the right partly out of phase with the left.
            make("stereo") { i in
                let a = sin(tau * 440 * Double(i) / rate), b = sin(tau * 660 * Double(i) / rate)
                return (0.5 * a, 0.3 * b - 0.2 * a)
            },
            // A hit every 125 ms: a decaying noise burst over a falling low thump.
            make("transient") { i in
                let k = i % 6_000, e = exp(-Double(k) / 900), thump = sin(tau * 60 * Double(k) / rate) * exp(-Double(k) / 2_400)
                let x = 0.6 * e * Double(noise(i, 7)) + 0.5 * thump
                return (x, x * 0.9)
            },
        ]
    }()

    /// The output fingerprint: FNV-1a over the bit patterns.
    struct Hash {
        private(set) var value: UInt64 = 0xcbf2_9ce4_8422_2325
        private(set) var peak: Float = 0
        private(set) var finite = true
        mutating func add(_ x: Float) {
            var b = x.bitPattern
            for _ in 0..<4 { value ^= UInt64(b & 0xff); value = value &* 0x0000_0100_0000_01b3; b >>= 8 }
            if !x.isFinite { finite = false } else { peak = max(peak, abs(x)) }
        }
        mutating func add(_ x: Double) {
            var b = x.bitPattern
            for _ in 0..<8 { value ^= b & 0xff; value = value &* 0x0000_0100_0000_01b3; b >>= 8 }
            let f = Float(x)
            if !x.isFinite { finite = false } else { peak = max(peak, abs(f)) }
        }
        var entry: String {
            let level = !finite ? "nan" : peak == 0 ? "-inf" : String(format: "%.1f", 20 * log10(Double(peak)))
            return String(format: "%016llx@", value) + level
        }
    }

    /// Runs `process` over a signal in the block pattern (in place, block by block).
    static func effect(_ s: Signal, _ process: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void) -> String {
        let l = UnsafeMutablePointer<Float>.allocate(capacity: maxBlock), r = UnsafeMutablePointer<Float>.allocate(capacity: maxBlock)
        defer { l.deallocate(); r.deallocate() }
        var h = Hash()
        var i = 0, b = 0
        while i < count {
            let n = min(blocks[b % blocks.count], count - i)
            for k in 0..<n { l[k] = s.left[i + k]; r[k] = s.right[i + k] }
            process(l, r, n)
            for k in 0..<n { h.add(l[k]); h.add(r[k]) }
            i += n; b += 1
        }
        return h.entry
    }

    typealias Event = (at: Int, bytes: (UInt8, UInt8, UInt8))

    /// What instruments play, one second each.
    /// phrase: C3 held, the mod wheel, E3 joining it (legato), a bend, G3, releases with a tail.
    /// range: one note at five velocities, a low and a high note, a fast repeat on uneven offsets,
    /// a six-note chord, then all notes off.
    /// drums: every kit piece (notes 35 … 62) in turn.
    static let scripts: [(name: String, frames: Int, events: [Event])] = {
        let phrase: [Event] = [(0, (0x90, 48, 100)), (6_000, (0xB0, 1, 100)), (20_000, (0x90, 52, 90)), (26_000, (0xE0, 0, 96)),
                               (30_000, (0x80, 48, 0)), (38_000, (0x90, 55, 100)), (40_000, (0x80, 52, 0)), (46_000, (0x80, 55, 0))]
        var range: [Event] = []
        for (k, v) in [1, 32, 64, 96, 127].enumerated() { range += [(k * 3_000, (0x90, 60, UInt8(v))), (k * 3_000 + 2_000, (0x80, 60, 0))] }
        range += [(15_000, (0x90, 24, 110)), (18_000, (0x80, 24, 0)), (18_500, (0x90, 96, 110)), (21_000, (0x80, 96, 0))]
        for k in 0..<8 { let at = 21_500 + k * 997; range += [(at, (0x90, 67, 100)), (at + 501, (0x80, 67, 0))] }
        for (k, p) in [36, 43, 48, 52, 55, 60].enumerated() { range.append((30_000 + k * 7, (0x90, UInt8(p), UInt8(70 + k * 9)))) }
        range.append((40_000, (0xB0, 123, 0)))
        let drums: [Event] = (35...62).flatMap { n -> [Event] in let at = (n - 35) * 1_600; return [(at, (0x90, UInt8(n), 110)), (at + 1_200, (0x80, UInt8(n), 0))] }
        let order: (Event, Event) -> Bool = { $0.at < $1.at }
        return [("phrase", 48_000, phrase.sorted(by: order)), ("range", 48_000, range.sorted(by: order)), ("drums", 48_000, drums)]
    }()

    /// The settings every control-based plug-in is locked at: its defaults, and every control at
    /// 27 % and at 73 % of its travel (switches and steps rounded, as the host rounds them:
    /// `value(_:_:)` in lock_params.swift).
    static let settings: [(name: String, travel: Double?)] = [("default", nil), ("low", 0.27), ("high", 0.73)]

    static func line(_ name: String, _ setting: String, _ entries: [String]) {
        print("LOCK\t\(name)\t\(setting)\t\(entries.joined(separator: " "))")
    }

    /// A family's one-line count, for the check's summary.
    static func done(_ family: String, _ plugins: Int, _ lines: Int, since t0: Date) {
        print(String(format: "R SOUND LOCK %@: %d plug-ins, %d settings rendered (%.1f s)", family, plugins, lines, Date().timeIntervalSince(t0)))
    }
}
