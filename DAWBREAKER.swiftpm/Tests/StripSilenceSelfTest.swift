// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Self-test: Ctrl-X Strip Silence and ⌘J Join across tracks, R STRIP SILENCE / R JOIN
//
// Strip Silence: what is kept at every control (threshold, minimum region, bridged gaps,
// pre-attack / post-release inside the clip), that the parts play the same audio at the same
// place (offset follows the cut), fades only on cut edges, all-quiet and nothing-to-cut clips,
// the window's size rules. Join: grouping by track, the plan (one track / MIDI / audio / mixed)
// and the mono / stereo mixdown. Pure: run on Linux by tools/stripsilence/check.sh.

enum StripSilenceSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        detect(check)
        pieces(check)
        window(check)
        join(check)
    }

    /// 10 ms blocks over `seconds`; `loud` spans (seconds) at 0.5, everything else at `floor`.
    private static func levels(_ seconds: Double, loud: [(Double, Double)], floor: Float = 0.0005, origin: Double = 0) -> StripSilence.Levels {
        let block = 0.01
        let n = Int((seconds / block).rounded())
        var peaks = [Float](repeating: floor, count: n)
        for (a, b) in loud {
            for i in 0..<n {
                let t0 = origin + Double(i) * block, t1 = t0 + block
                if t1 > a && t0 < b { peaks[i] = 0.5 }
            }
        }
        return StripSilence.Levels(peaks: peaks, blockSeconds: block, origin: origin, total: seconds)
    }

    private static func near(_ a: Double, _ b: Double, _ tol: Double = 0.011) -> Bool { abs(a - b) <= tol }

    private static func detect(_ check: (Bool, String) -> Void) {
        var s = StripSilenceSettings()
        s.preAttackMs = 0; s.postReleaseMs = 0; s.minimumRegionMs = 0
        let two = levels(4, loud: [(0.5, 1.0), (2.0, 3.0)])
        let k = StripSilence.keep(two, s)
        check(k.count == 2 && near(k[0].start, 0.5) && near(k[0].end, 1.0) && near(k[1].start, 2.0) && near(k[1].end, 3.0),
              "R STRIP SILENCE: two sounds with quiet round them must keep exactly those two parts (got \(k))")
        // Pre-Attack / Post-Release open each part, inside the clip.
        s.preAttackMs = 100; s.postReleaseMs = 200
        let p = StripSilence.keep(two, s)
        check(p.count == 2 && near(p[0].start, 0.4) && near(p[0].end, 1.2) && near(p[1].start, 1.9) && near(p[1].end, 3.2),
              "R STRIP SILENCE: Pre-Attack must open a part before its sound and Post-Release close it after (got \(p))")
        let edge = StripSilence.keep(levels(1, loud: [(0, 0.2), (0.9, 1)]), s)
        check(edge.first?.start == 0 && edge.last?.end == 1, "R STRIP SILENCE: parts never reach outside the clip")
        // A gap shorter than Pre-Attack + Post-Release is bridged: one part, not two.
        let gap = StripSilence.keep(levels(3, loud: [(0.5, 1.0), (1.2, 1.6)]), s)
        check(gap.count == 1 && near(gap[0].start, 0.4) && near(gap[0].end, 1.8), "R STRIP SILENCE: a short quiet gap must be bridged (got \(gap))")
        // Minimum Region drops a click.
        s.minimumRegionMs = 100
        let click = StripSilence.keep(levels(3, loud: [(0.5, 0.52), (2.0, 2.5)]), s)
        check(click.count == 1 && near(click[0].start, 1.9), "R STRIP SILENCE: a sound shorter than Minimum Region must be dropped (got \(click))")
        // Threshold: at -80 dB the floor (−66 dB) counts as sound, at -40 it doesn't.
        s.thresholdDB = -80
        let all = StripSilence.keep(two, s)
        check(StripSilence.keepsWhole(all, total: 4), "R STRIP SILENCE: a threshold under the floor keeps the whole clip")
        s.thresholdDB = 0
        check(StripSilence.keep(two, s).isEmpty, "R STRIP SILENCE: a threshold over every sound keeps nothing")
        // Every setting: parts in order, never overlapping, inside the clip.
        var ok = true
        for th in stride(from: -80.0, through: 0, by: 10) {
            for mr in [0.0, 50, 500] { for pre in [0.0, 20, 300] { for post in [0.0, 150, 1500] {
                let set = StripSilenceSettings(thresholdDB: th, minimumRegionMs: mr, preAttackMs: pre, postReleaseMs: post, fadeMs: 5)
                let r = StripSilence.keep(levels(5, loud: [(0.3, 0.6), (1.0, 1.05), (2, 4.4)], origin: -0.004), set)
                var last = -1.0
                for part in r { if part.start < 0 || part.end > 5 || part.start <= last || part.end <= part.start { ok = false }; last = part.end }
            } } }
        }
        check(ok, "R STRIP SILENCE: at every setting the parts must be in order, apart, and inside the clip")
        let wild = StripSilenceSettings(thresholdDB: 20, minimumRegionMs: -5, preAttackMs: .nan, postReleaseMs: 9_999, fadeMs: 80).clamped
        check(wild == StripSilenceSettings(thresholdDB: 0, minimumRegionMs: 0, preAttackMs: 0, postReleaseMs: 2000, fadeMs: 50),
              "R STRIP SILENCE: typed or saved values outside the ranges come back inside them")
    }

    private static func pieces(_ check: (Bool, String) -> Void) {
        // 120 BPM: 0.5 s a beat. A clip at beat 8, 8 beats (4 s) long, 2 beats into its audio.
        var r = Region(kind: .audio, name: "VOX", startBeats: 8, lengthBeats: 8)
        r.offsetBeats = 2; r.fadeInBeats = 0.5; r.fadeOutBeats = 0.25; r.gainDecibels = -3
        let parts = [SilenceSpan(start: 0, end: 1), SilenceSpan(start: 2, end: 4)]
        let out = StripSilence.pieces(of: r, parts: parts, secondsPerBeat: 0.5, fadeMs: 10)
        check(out.count == 2 && out[0].id == r.id && out[1].id != r.id, "R STRIP SILENCE: two parts make two clips, the first keeps the clip's ID")
        if out.count == 2 {
            check(out[0].startBeats == 8 && out[0].lengthBeats == 2 && out[0].offsetBeats == 2
                  && out[1].startBeats == 12 && out[1].lengthBeats == 4 && out[1].offsetBeats == 6,
                  "R STRIP SILENCE: each part must play the same audio at the same place (offset follows the cut)")
            check(out[0].fadeInBeats == 0.5 && near(out[0].fadeOutBeats, 0.02, 1e-9) && near(out[1].fadeInBeats, 0.02, 1e-9) && out[1].fadeOutBeats == 0.25,
                  "R STRIP SILENCE: the clip's own fades stay on its ends, every cut edge gets the Fade")
            check(out.allSatisfy { $0.gainDecibels == -3 && $0.audioClipID == r.audioClipID && $0.name == "VOX" },
                  "R STRIP SILENCE: parts keep the clip's gain, audio and name")
        }
        check(StripSilence.pieces(of: r, parts: [], secondsPerBeat: 0.5, fadeMs: 5).isEmpty, "R STRIP SILENCE: an all-quiet clip goes")
        check(StripSilence.pieces(of: r, parts: [SilenceSpan(start: 0, end: 4)], secondsPerBeat: 0.5, fadeMs: 5) == [r],
              "R STRIP SILENCE: with nothing to cut the clip stays exactly as it was")
        let short = StripSilence.pieces(of: r, parts: [SilenceSpan(start: 1, end: 1.06)], secondsPerBeat: 0.5, fadeMs: 50)
        check(short.count == 1 && short[0].fadeInBeats + short[0].fadeOutBeats <= short[0].lengthBeats + 1e-9,
              "R STRIP SILENCE: a short part keeps its fades inside it")
    }

    private static func window(_ check: (Bool, String) -> Void) {
        typealias G = StripSilenceGeometry
        let ipad = CGSize(width: 1366, height: 940)
        let f = G.defaultFrame(in: ipad)
        check(f.width >= G.minimumSize.width && f.height >= G.minimumSize.height && CGRect(origin: .zero, size: ipad).contains(f),
              "R STRIP SILENCE WINDOW: the first open fits the workspace at least at its minimum size")
        let tiny = G.clamp(CGRect(x: 5000, y: -300, width: 10, height: 10), in: ipad)
        check(tiny.width >= G.minimumSize.width && CGRect(origin: .zero, size: ipad).contains(tiny),
              "R STRIP SILENCE WINDOW: a saved place off screen or too small comes back on screen")
    }

    private static func join(_ check: (Bool, String) -> Void) {
        typealias J = JoinAcrossTracks
        let a = UUID(), b = UUID(), c = UUID()
        let r1 = UUID(), r2 = UUID(), r3 = UUID(), r4 = UUID()
        let g = J.groups([(2, c, r4, 0), (0, a, r2, 8), (0, a, r1, 0), (1, b, r3, 4)])
        check(g.map(\.trackID) == [a, b, c] && g[0].regionIDs == [r1, r2], "R JOIN: picked regions group by track in song order, in time order")
        check(J.plan([], kinds: []) == .nothing, "R JOIN: nothing picked, nothing joins")
        check(J.plan([g[0]], kinds: [.audio]) == .oneTrack(a), "R JOIN: one track joins as the region menu's Join")
        check(J.plan(g, kinds: [.midi]) == .midi(target: a), "R JOIN: MIDI from several tracks lands on the top one")
        check(J.plan(g, kinds: [.audio]) == .audio(target: a), "R JOIN: audio from several tracks asks mono or stereo, onto the top one")
        check(J.plan(g, kinds: [.audio, .midi]) == .mixedKinds, "R JOIN: MIDI and audio never join")
        let t1 = (left: [Float]([1, 0.5, 0]), right: [Float]([0, 0.5, 1]))
        let t2 = (left: [Float]([0.25, 0.25]), right: [Float]([0.25, 0.25]))
        let st = J.mixdown([t1, t2], frames: 4, mono: false)
        check(st.left == [1.25, 0.75, 0, 0] && st.right == [0.25, 0.75, 1, 0], "R JOIN: Stereo Mixdown sums lefts and rights, padded to the length")
        let mo = J.mixdown([t1, t2], frames: 3, mono: true)
        check(mo.left == [0.75, 0.75, 0.5] && mo.left == mo.right, "R JOIN: Mono Mixdown sums each track's (L + R) / 2")
    }
}
