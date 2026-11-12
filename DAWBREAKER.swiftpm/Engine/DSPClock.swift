// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(Darwin)
import Darwin
#endif

// MARK: - The DSP meter's clock
//
// The audio thread times its own work with this: the whole render (the DSP Load meter), each
// track's own part of the block (Settings › Audio › General › DSP by Track) and the time the
// audio thread spends waiting for the other cores (so the multi-core switch decides on the work
// itself, never on the waiting). One clock read is a few nanoseconds and never locks, allocates
// or calls into the system scheduler, so it is safe on any realtime thread.

enum DSPClock {
    /// Ticks of the host clock (monotonic).
    @inline(__always) static func now() -> UInt64 {
        #if canImport(Darwin)
        return mach_absolute_time()
        #else
        return DispatchTime.now().uptimeNanoseconds
        #endif
    }

    /// Seconds per tick.
    static let secondsPerTick: Double = {
        #if canImport(Darwin)
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info.denom == 0 ? 1e-9 : Double(info.numer) / Double(info.denom) / 1_000_000_000
        #else
        return 1e-9
        #endif
    }()
}

// MARK: - Denormals off on the render threads
//
// A filter, reverb or delay tail decaying toward silence passes through "denormal" numbers
// (below about 1e-38) before it reaches zero; on many chips each such number is far slower to
// compute than a normal one, so a quiet tail can cost more than loud audio. Every render
// thread (the audio device's, the render workers, an offline render) turns on the processor's
// flush-to-zero mode at the start of its work, as desktop hosts do: those values become 0,
// which is 700 dB below anything audible. Reading and writing the mode is two instructions
// and never calls the system, so it is safe on a realtime thread.
enum DenormalGuard {
    @inline(__always) static func flushToZero() {
        #if canImport(Darwin) && arch(arm64)
        var env = fenv_t()
        fegetenv(&env)
        let flushBit: UInt64 = 1 << 24       // FPCR.FZ
        if UInt64(env.__fpcr) & flushBit == 0 {
            env.__fpcr |= flushBit
            fesetenv(&env)
        }
        #endif
    }
}

// MARK: - The multi-core switch (Settings › Audio › General › Use All CPU Cores)
//
// The other cores join only when the mix needs them: waking them every buffer for a light mix
// costs more than it saves. The switch decides on the mix's work as ONE core would have it
// (the render time minus the waiting for the other cores, plus their time on tracks), so both
// sides of it compare the same figure. Deciding on the render time itself let a single slow
// buffer (a plug-in loading, a graph change) turn the cores on, after which the waiting they add
// kept the reading above the "off" mark: a light mix could stay spread with an inflated meter.

struct SpreadSwitch {
    /// On above 35 % average work, or when one buffer's work nears its deadline (90 %) while the
    /// average is over 20 %; off again under 25 %. A change holds for `holdBlocks` buffers.
    static let onAbove: Float = 0.35, offBelow: Float = 0.25
    static let burst: Float = 0.9, burstAverage: Float = 0.2

    private(set) var on = false
    private var hold = 0

    /// Audio thread, once a buffer: `work` this buffer's one-core work, `average` its running
    /// average (both shares of the buffer's time).
    @inline(__always) mutating func update(work: Float, average: Float, holdBlocks: Int) {
        if hold > 0 { hold -= 1; return }
        let want = on ? average >= SpreadSwitch.offBelow
                      : (average > SpreadSwitch.onAbove || (work >= SpreadSwitch.burst && average > SpreadSwitch.burstAverage))
        guard want != on else { return }
        on = want
        hold = max(1, holdBlocks)
    }

    /// Use All CPU Cores is off (or there are no other cores): one core, nothing held.
    @inline(__always) mutating func reset() { on = false; hold = 0 }
}
