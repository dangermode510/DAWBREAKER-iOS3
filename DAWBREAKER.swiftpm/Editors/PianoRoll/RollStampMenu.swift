// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import Foundation

// MARK: - The chord stamp menu (Tyrone, Oct 28) — FL Studio's chord list by type
//
// A stamp is a chord shape in semitones from the root you tap on the roll. The chips (Triad / 7th /
// 9th / Sus × Degree × Voicing) make a stamp from the key instead; both go through StampShape.

struct StampShape: Equatable {
    var name: String
    var intervals: [Int]         // semitones above the root, ascending
    var fromKey: Bool = false     // built from the scale degree at the tapped row (the chips)
}

enum StampMenu {
    struct Category { var title: String; var shapes: [StampShape] }

    static let categories: [Category] = [
        Category(title: "Major & Minor", shapes: [
            StampShape(name: "Major", intervals: [0, 4, 7]),
            StampShape(name: "Minor", intervals: [0, 3, 7]),
            StampShape(name: "Major (1st inv)", intervals: [0, 3, 8]),
            StampShape(name: "Minor (1st inv)", intervals: [0, 4, 9]),
        ]),
        Category(title: "Sevenths", shapes: [
            StampShape(name: "Major 7th", intervals: [0, 4, 7, 11]),
            StampShape(name: "Minor 7th", intervals: [0, 3, 7, 10]),
            StampShape(name: "Dominant 7th", intervals: [0, 4, 7, 10]),
            StampShape(name: "Minor 7♭5", intervals: [0, 3, 6, 10]),
            StampShape(name: "Diminished 7th", intervals: [0, 3, 6, 9]),
            StampShape(name: "Minor-major 7th", intervals: [0, 3, 7, 11]),
        ]),
        Category(title: "Extended", shapes: [
            StampShape(name: "9th", intervals: [0, 4, 7, 10, 14]),
            StampShape(name: "Major 9th", intervals: [0, 4, 7, 11, 14]),
            StampShape(name: "Minor 9th", intervals: [0, 3, 7, 10, 14]),
            StampShape(name: "11th", intervals: [0, 4, 7, 10, 14, 17]),
            StampShape(name: "Minor 11th", intervals: [0, 3, 7, 10, 14, 17]),
            StampShape(name: "13th", intervals: [0, 4, 7, 10, 14, 21]),
            StampShape(name: "Minor 13th", intervals: [0, 3, 7, 10, 14, 21]),
        ]),
        Category(title: "Altered & Symmetric", shapes: [
            StampShape(name: "Augmented", intervals: [0, 4, 8]),
            StampShape(name: "Diminished", intervals: [0, 3, 6]),
            StampShape(name: "7♭9", intervals: [0, 4, 7, 10, 13]),
            StampShape(name: "7♯9", intervals: [0, 4, 7, 10, 15]),
            StampShape(name: "Augmented 7th", intervals: [0, 4, 8, 10]),
        ]),
        Category(title: "Suspended", shapes: [
            StampShape(name: "sus2", intervals: [0, 2, 7]),
            StampShape(name: "sus4", intervals: [0, 5, 7]),
            StampShape(name: "7sus4", intervals: [0, 5, 7, 10]),
            StampShape(name: "9sus4", intervals: [0, 5, 7, 10, 14]),
        ]),
        Category(title: "Added Tones", shapes: [
            StampShape(name: "add9", intervals: [0, 4, 7, 14]),
            StampShape(name: "Minor add9", intervals: [0, 3, 7, 14]),
            StampShape(name: "6th", intervals: [0, 4, 7, 9]),
            StampShape(name: "Minor 6th", intervals: [0, 3, 7, 9]),
            StampShape(name: "6/9", intervals: [0, 4, 7, 9, 14]),
        ]),
        Category(title: "Intervals & Octaves", shapes: [
            StampShape(name: "Octave", intervals: [0, 12]),
            StampShape(name: "Two octaves", intervals: [0, 12, 24]),
            StampShape(name: "Fifth", intervals: [0, 7]),
            StampShape(name: "Fifth + octave", intervals: [0, 7, 12]),
            StampShape(name: "Major third", intervals: [0, 4]),
            StampShape(name: "Minor third", intervals: [0, 3]),
            StampShape(name: "Fourth", intervals: [0, 5]),
            StampShape(name: "Major 6th interval", intervals: [0, 9]),
            StampShape(name: "Minor 6th interval", intervals: [0, 8]),
            StampShape(name: "Minor 7th interval", intervals: [0, 10]),
        ]),
    ]

    /// The chips' stamp: the chord the key gives on the tapped row, with the chosen voicing.
    static func keyShape(type: ChordType, voicing: Voicing) -> StampShape {
        StampShape(name: "\(type.title) · \(voicing.title)", intervals: [], fromKey: true)
    }

    /// The pitches of a stamp placed with its root on `root`.
    static func pitches(_ shape: StampShape, root: Int, scale: MusicScale, scaleRoot: Int, type: ChordType, voicing: Voicing, lock: Bool) -> [Int] {
        var r = root
        if lock { r = scale.snap(r, root: scaleRoot) }
        if shape.fromKey {
            if let degree = scale.degree(of: r, root: scaleRoot) {
                let octave = r / 12 - 1
                // Close voicing on the degree, then moved so its root sits on the tapped row, then voiced.
                let close = ChordBuilder.pitches(scale: scale, root: scaleRoot, degree: degree, type: type, voicing: .close, octave: octave)
                let lowest = close.min() ?? r
                let shifted = close.map { $0 + (r - lowest) }
                return ChordBuilder.voiced(shifted.sorted(), voicing).filter { (0...127).contains($0) }
            }
            // Out of the key: a plain chord of the chosen type on that root.
            let intervals: [Int]
            switch type {
            case .triad: intervals = [0, 3, 7]
            case .seventh: intervals = [0, 3, 7, 10]
            case .ninth: intervals = [0, 3, 7, 10, 14]
            case .sus: intervals = [0, 5, 7]
            }
            return ChordBuilder.voiced(intervals.map { r + $0 }, voicing).filter { (0...127).contains($0) }
        }
        return shape.intervals.map { r + $0 }.filter { (0...127).contains($0) }
    }
}
