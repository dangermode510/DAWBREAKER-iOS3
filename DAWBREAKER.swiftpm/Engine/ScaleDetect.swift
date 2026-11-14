// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Scale detection (which scale a detected key uses)
//
// Key detection (Engine/AudioAnalysis.swift) finds the root and major / minor from the clip's
// twelve pitch-class weights (its chroma). This looks at the same weights again, from that root,
// for the notes that tell the scales apart:
//   minor   b6 or 6 (Natural Minor / Dorian), b2 or 2 (Phrygian), b7 or 7 (Harmonic Minor;
//           6 and 7 both raised = Melodic Minor); 2 and b6 missing = Minor Pentatonic, plus a
//           b5 = Blues
//   major   7 or b7 (Major / Mixolydian), 4 or #4 (Lydian); 4 and 7 missing = Major Pentatonic
// A mode is only picked when its note clearly beats the plain scale's note (`lead`) and is
// really there (`present`); anything less stays Major / Natural Minor (scale id nil, so labels
// read "MAJ" / "MIN" and the project key keeps its plain form). Pure, any thread.

/// The 24 major and minor key profiles (how strongly each degree belongs to a key), shared by
/// audio Key Detect (Engine/AudioAnalysis.swift), MIDI clip keys (Model/MidiKeyDetect.swift) and
/// the piano roll's chord suggestions. Pure, any thread.
enum KeyProfile {
    static let major: [Double] = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    static let minor: [Double] = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]

    struct Score: Equatable {
        var root: Int
        var minor: Bool
        var correlation: Double
    }

    /// How well twelve pitch-class weights fit the key on `root` (Pearson correlation, -1 … 1).
    static func correlation(_ c: [Double], root: Int, minor: Bool) -> Double {
        guard c.count == 12 else { return 0 }
        let profile = minor ? Self.minor : Self.major
        let mc = c.reduce(0, +) / 12, mp = profile.reduce(0, +) / 12
        var num = 0.0, dc = 0.0, dp = 0.0
        for i in 0..<12 {
            let a = c[(i + root) % 12] - mc, b = profile[i] - mp
            num += a * b; dc += a * a; dp += b * b
        }
        return dc > 0 && dp > 0 ? num / (dc * dp).squareRoot() : 0
    }

    /// All 24 keys, best fit first; empty for silence.
    static func ranked(_ c: [Double]) -> [Score] {
        guard c.count == 12, c.reduce(0, +) > 0 else { return [] }
        var scored: [Score] = []
        scored.reserveCapacity(24)
        for minor in [false, true] {
            for root in 0..<12 { scored.append(Score(root: root, minor: minor, correlation: correlation(c, root: root, minor: minor))) }
        }
        return scored.sorted { $0.correlation > $1.correlation }
    }
}

enum ScaleDetect {

    /// How much louder a mode's note must be than the plain scale's note it replaces.
    static let lead = 1.3
    /// A note counts as there at this share of the loudest pitch class.
    static let present = 0.25
    /// …and as missing below this share (pentatonic and blues).
    static let missing = 0.12

    /// The scale id (Model/Scales.swift) for a key found at `root`, or nil for plain Major /
    /// Natural Minor.
    ///
    /// `present` / `missing` default to audio's; notes read from MIDI are exact, so a MIDI clip
    /// (Model/MidiKeyDetect.swift) counts quieter shares as there.
    static func scaleID(chroma c: [Double], root: Int, minor: Bool,
                        present: Double = ScaleDetect.present, missing: Double = ScaleDetect.missing) -> String? {
        guard c.count == 12, let peak = c.max(), peak > 0 else { return nil }
        let r = ((root % 12) + 12) % 12
        func w(_ degree: Int) -> Double { c[(r + degree) % 12] / peak }
        func beats(_ mode: Int, _ plain: Int) -> Bool { w(mode) >= present && w(mode) > w(plain) * lead }

        if minor {
            // Pentatonic first: the scale's own notes are all there, the two in-between ones are not.
            if w(2) < missing && w(8) < missing && w(3) >= present && w(7) >= present && w(10) >= present {
                return w(6) >= present ? "blues" : "minor-pentatonic"
            }
            let raisedSixth = beats(9, 8)
            let raisedSeventh = beats(11, 10)
            if raisedSixth && raisedSeventh { return "melodic-minor" }
            if raisedSeventh { return "harmonic-minor" }
            if raisedSixth { return "dorian" }
            if beats(1, 2) { return "phrygian" }
            return nil
        }
        if w(5) < missing && w(11) < missing && w(4) >= present && w(7) >= present && w(9) >= present {
            return "major-pentatonic"
        }
        if beats(10, 11) { return "mixolydian" }
        if beats(6, 5) { return "lydian" }
        return nil
    }
}
