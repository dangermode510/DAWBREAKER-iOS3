// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Host tempo for synced modules
//
// Tempo-synced modules read the host clock through `HostClockBox` set at prepare time.

/// Note lengths for the SYNC steps, in beats.
let syncDivisions: [(String, Double)] = [("FREE", 0), ("1/32", 0.125), ("1/16", 0.25), ("1/16D", 0.375), ("1/8T", 1.0 / 3), ("1/8", 0.5), ("1/8D", 0.75),
                                         ("1/4T", 2.0 / 3), ("1/4", 1), ("1/4D", 1.5), ("1/2", 2), ("1 BAR", 4)]
let syncNames = syncDivisions.map { $0.0 }

/// The DAW's tempo for synced modules (set once by the engine; read on the audio thread).
enum ModuleClock {
    static weak var host: HostClockBox?
    @inline(__always) static var tempo: Double { max(20, host?.tempo ?? 120) }
}
