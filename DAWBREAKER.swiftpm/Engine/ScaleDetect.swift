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

enum ScaleDetect {

    /// How much louder a mode's note must be than the plain scale's note it replaces.
    static let lead = 1.3
    /// A note counts as there at this share of the loudest pitch class.
    static let present = 0.25
    /// …and as missing below this share (pentatonic and blues).
    static let missing = 0.12

    /// The scale id (Model/Scales.swift) for a key found at `root`, or nil for plain Major /
    /// Natural Minor.
    static func scaleID(chroma c: [Double], root: Int, minor: Bool) -> String? {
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
