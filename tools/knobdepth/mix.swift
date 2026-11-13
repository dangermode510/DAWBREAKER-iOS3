import Foundation
// The mix knob sweep (tools/knobdepth/check.sh): a Mix / Dry-Wet control rendered at 0, 1, 2, 5, 10 …
// 95, 100 % on the program material (measure.swift). Per setting: how far the sound has moved from
// the 0 % render (difference signal, dB against the full 0 → 100 % swing) and how much a person
// hears of it (KD.delta score against 0 %). A 10 % span is FLAT when its difference is under
// −40 dB of the swing or it changes what is heard by under 1.5 % of the whole 0 → 100 % change
// (and under 0.1 dB); the first percent must reach −50 dB of the swing; the sound must keep
// moving away from 0 % (never 1.5 dB back); and the first half of the travel must do more than
// its half of the work: at 25 % the difference from 0 % within 10 dB of the swing, at 50 % within
// 5 dB (a straight blend sits at −12 and −6 dB, the "nothing happens until half way" feel).
enum MixSweep {
    static let points: [Double] = [0, 1, 2, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100]
    static let printed: [Double] = [0, 1, 5, 10, 25, 50, 75, 100]
    /// Frames left out at the start (the effect settling); the stock rigs set their own.
    static var skip = Int(0.5 * KD.rate)
    static let flatDiffDB = -40.0, flatHeardShare = 0.015, flatHeardDB = 0.1, firstPercentDB = -50.0
    static let early: [(Double, Double)] = [(25, -10), (50, -5)]
    /// Below this (dB against the 0 % render) the effect does not change the sound at all at these
    /// settings: the sweep needs other settings first.
    static let silentSwingDB = -60.0

    static func power(_ a: ([Float], [Float]), minus b: ([Float], [Float])? = nil) -> Double {
        var e = 0.0
        for i in skip..<a.0.count {
            let x = Double(a.0[i] - (b?.0[i] ?? 0)), y = Double(a.1[i] - (b?.1[i] ?? 0))
            e += (x * x + y * y) / 2
        }
        return e / Double(max(1, a.0.count - skip))
    }
    static func shot(_ a: ([Float], [Float])) -> (KD.Shot, KD.Tone) { (KD.shot(a.0, a.1), KD.Tone(wobbleCents: 0, amDB: 0)) }

    struct Result {
        /// Per point: difference from 0 % (dB against the 0 % render), and heard change from 0 % (dB).
        var moved: [Double] = [], heard: [Double] = []
        var swingDB = -120.0
        var problems: [String] = []
        var silent: Bool { swingDB < MixSweep.silentSwingDB }
        var line: String {
            let at = { (p: Double) in MixSweep.points.firstIndex(of: p)! }
            let full = max(heard.last ?? 0, 1e-9)
            return printed.map { String(format: "%.0f%%:%.1f", $0, moved[at($0)]) }.joined(separator: " ")
                + "  heard " + printed.map { String(format: "%.0f", 100 * heard[at($0)] / full) }.joined(separator: "/")
        }
    }

    /// `render(x)`: the output with the control at x (0…1 of its travel).
    static func run(_ render: (Double) -> ([Float], [Float])) -> Result {
        let outs = points.map { render($0 / 100) }
        var r = Result()
        let ref = max(power(outs[0]), 1e-12)
        let swing = max(power(outs.last!, minus: outs[0]), 1e-24)
        r.swingDB = KD.db(swing / ref)
        r.moved = outs.map { KD.db(power($0, minus: outs[0]) / ref) }
        let shots = outs.map(shot)
        r.heard = shots.map { KD.delta(shots[0], $0).score }
        if r.silent { return r }
        for (i, p) in points.enumerated() {
            guard let j = points.firstIndex(of: p + 10) else { continue }
            let d = KD.db(power(outs[j], minus: outs[i]) / swing), h = KD.delta(shots[i], shots[j]).score
            if d < flatDiffDB || (h < flatHeardShare * (r.heard.max() ?? 0) && h < flatHeardDB) { r.problems.append(String(format: "flat %.0f→%.0f%% (%.0f dB of the swing, heard %.2f dB)", p, p + 10, d, h)) }
        }
        let first = KD.db(power(outs[1], minus: outs[0]) / swing)
        if first < firstPercentDB { r.problems.append(String(format: "1%% does nothing (%.0f dB of the swing)", first)) }
        for (p, floor) in early {
            let i = points.firstIndex(of: p)!, d = KD.db(power(outs[i], minus: outs[0]) / swing)
            if d < floor { r.problems.append(String(format: "too little by %.0f%% (%.1f dB of the swing, needs %.0f)", p, d, floor)) }
        }
        // Rising: never more than 1.5 dB closer to the 0 % sound than a lower setting was.
        var best = -200.0
        for (i, m) in r.moved.enumerated() where i > 0 {
            if m < best - 1.5 { r.problems.append(String(format: "falls back at %.0f%% (%.1f dB after %.1f dB)", points[i], m, best)); break }
            best = max(best, m)
        }
        return r
    }
}
