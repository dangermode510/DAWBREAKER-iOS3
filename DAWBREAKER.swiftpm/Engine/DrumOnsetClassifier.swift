// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Features measured around a spectral-flux peak, used after onset detection so a later peak can
/// disambiguate a weak transient that precedes a stronger snare attack.
struct DrumOnsetEvidence: Equatable {
    var frame: Int
    var strength: Double
    var lowShare: Double
    var midShare: Double
    var highShare: Double = 0
    var highEnergy: Double = 0
}

enum DrumOnsetClassifier {
    static let precursorWindowSeconds = 0.07
    static let strongerPeakRatio = 1.5

    /// Remove a weak, low-only peak immediately before a much stronger mid-band hit. This
    /// catches the false kick the low tail of a kick can produce just before a snare, while
    /// retaining standalone kicks and real low-band hits with mid content.
    static func suppressWeakKickPrecursors(_ onsets: [DrumOnsetEvidence], framesPerSecond: Double) -> [DrumOnsetEvidence] {
        guard framesPerSecond.isFinite, framesPerSecond > 0 else { return onsets }
        let window = Int(framesPerSecond * precursorWindowSeconds)
        var kept: [DrumOnsetEvidence] = []
        kept.reserveCapacity(onsets.count)
        for index in onsets.indices {
            let onset = onsets[index]
            guard onset.lowShare > 0.45, onset.midShare < 0.08 else { kept.append(onset); continue }
            let followedBySnare = onsets.dropFirst(index + 1)
                .prefix(while: { $0.frame - onset.frame <= window })
                .contains { $0.midShare >= 0.2 && $0.strength >= onset.strength * strongerPeakRatio }
            if !followedBySnare { kept.append(onset) }
        }
        return kept
    }
}
