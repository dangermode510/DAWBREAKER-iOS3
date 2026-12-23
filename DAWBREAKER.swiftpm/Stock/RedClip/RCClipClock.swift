// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from RedClip. Renamed types: see Stock/RedClip/PORT_NOTES.md.
import SwiftUI

// MARK: - Clip Clock
//
// Superseded: the CLIP CLOCK readout on the WAVEFORM screen (SharedState.clipMax) now shows the
// original audio's loudest sample and where it is, before any control. This older panel and its
// state are no longer shown anywhere; ClipDSP still fills ClipClockState from songTime in a DAW.

/// Shared between the audio thread and the UI (lock-free, allocated once).
final class ClipClockState: @unchecked Sendable {
    let maxDB = AtomicFloat(0)        // dB past the ceiling; 0 = nothing clipped since the reset
    let seconds = AtomicFloat(-1)     // song position of that peak; -1 = unknown
    let reset = AtomicInt(0)          // UI sets 1, the audio thread takes it
    let scanning = AtomicInt(0)       // 1 while the app is scanning the whole file

    deinit { maxDB.deallocate(); seconds.deallocate(); reset.deallocate(); scanning.deallocate() }
}
