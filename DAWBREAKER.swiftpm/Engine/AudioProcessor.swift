// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - What every rack effect looks like to the engine
//
// One `AudioProcessor` is one loaded module in one slot of one track. It is created on the
// main thread, prepared once with the sample rate and the biggest block it will ever see,
// and after that only the audio thread touches it. Parameters arrive through
// `setParameter`, which the engine calls on the audio thread between blocks (the UI posts
// changes to a mailbox, see `ParameterMailbox` in AudioEngine.swift); the processor stores
// the target and glides to it inside `process` (see `SmoothedValue`). Nothing in `process`
// may allocate, lock, print or touch the UI.

/// Stereo audio for one block. Both channels always exist; a mono track still fills both.
struct StereoBlock {
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>
    let frames: Int
}

/// Where a built-in processor offers its input to its open face (Engine/KitCore.swift's
/// `KitFaceTap`). The audio thread only offers; with no face open the tap does nothing.
protocol FaceInputTap: AnyObject {
    /// Main thread, from `prepare`.
    var sampleRate: Double { get set }
    /// Audio thread: never waits, never allocates.
    func writeInput(_ block: StereoBlock)
    /// Audio thread: what the effect put out (a face that draws both; others keep only the input).
    func writeOutput(_ block: StereoBlock)
}

extension FaceInputTap {
    func writeOutput(_ block: StereoBlock) {}
}

protocol AudioProcessor: AnyObject {
    /// Which catalog entry made this (stable, saved in the project).
    var typeID: String { get }

    /// Called once on the main thread before the first `process`, and again after a
    /// sample-rate change. Allocate everything here.
    func prepare(sampleRate: Double, maximumFrames: Int)

    /// Clear delay lines and envelopes without changing parameters (after a seek, or when a
    /// module is re-inserted after being bypassed for a long time).
    func reset()

    /// Audio thread, at a block boundary, delivered by the engine's parameter mailbox (the
    /// UI never calls this directly). Store the target; glide to it in `process`.
    func setParameter(_ id: ParameterID, value: Double)

    /// How many samples later the output arrives than the input. The rack delays the dry
    /// path by this much so Dry/Wet never comb-filters. Must be constant between `prepare`s.
    var latencySamples: Int { get }

    /// Audio thread. Process in place.
    func process(_ block: StereoBlock)

    /// Optional observation of the actual slot output, after host blend and bypass.
    func observeSlotOutput(_ block: StereoBlock)

    /// Audio thread. A snapshot of the numbers this module's face shows (gain reduction,
    /// output level...). Written into the telemetry slot the engine hands over; the
    /// processor must not keep the pointer.
    func publishTelemetry(into slot: inout ModuleTelemetry)

    /// True (the default) when the rack may skip this module while it is asleep: its input and
    /// output have both been silent (below −120 dB) for two seconds. Silence in then means
    /// silence out, so skipping costs nothing; any input wakes it on that block. Hosted AUv3
    /// audio effects sleep too, after their reported tail; music effects (they take MIDI) say
    /// false, since they may make sound by themselves.
    var sleepsWhenSilent: Bool { get }

    /// The longest silence it can put out while it still holds sound (a delay's longest
    /// time). The slot waits this long on top of the two seconds before it sleeps, so a late
    /// echo is never cut. 0 for anything without a long delay.
    var silentTailSeconds: Double { get }

    /// True when the module must keep rendering while the transport plays, even with silence in
    /// and out (a hosted AUv3: it follows the song's position and transport itself, so a gate,
    /// a synced generator or its own display needs every block). It may still sleep when stopped.
    var staysAwakeWhilePlaying: Bool { get }
}

extension AudioProcessor {
    func observeSlotOutput(_ block: StereoBlock) {}
    var sleepsWhenSilent: Bool { true }
    var silentTailSeconds: Double { 0 }
    var staysAwakeWhilePlaying: Bool { false }
}

/// A rack effect that listens to another channel (its sidechain key). The engine hands it the
/// key for the coming block right before every `process` (audio thread); nil when the slot has
/// no sidechain source. The pointers are only valid during that block's `process`.
protocol SidechainReceiver: AnyObject {
    var acceptsSidechain: Bool { get }
    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int)
}

extension SidechainReceiver { var acceptsSidechain: Bool { true } }

/// Borrowed stereo key, valid only during this render. Connected silence is distinct from no key.
struct ExternalDetectorKey {
    private var left: UnsafePointer<Float>?
    private var right: UnsafePointer<Float>?
    private var frames = 0
    var connected: Bool { left != nil || right != nil }
    mutating func set(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        self.left = left; self.right = right; self.frames = max(0, frames)
    }
    mutating func clear() { left = nil; right = nil; frames = 0 }
    @inline(__always) func pair(_ at: Int, _ l: Float, _ r: Float) -> (Float, Float) {
        guard connected else { return (l, r) }
        guard at >= 0 && at < frames else { return (0, 0) }
        let a = left?[at] ?? right?[at] ?? 0, b = right?[at] ?? a
        return (a.isFinite ? a : 0, b.isFinite ? b : 0)
    }
    @inline(__always) func peak(_ at: Int, _ l: Float, _ r: Float) -> Float {
        let p = pair(at, l, r); return max(abs(p.0), abs(p.1))
    }
    /// Preserve legacy mono program detection; external stereo peak avoids anti-phase cancellation.
    @inline(__always) func mono(_ at: Int, _ fallback: Float) -> Float {
        connected ? peak(at, 0, 0) : fallback
    }
}

/// Facts about the render in progress that a processor may need.
enum RenderContext {
    /// True while an offline render (bounce, freeze, export) runs: there is no realtime deadline,
    /// so work a processor would normally hand to a helper thread can be done inline, on time,
    /// and a plug-in may use its best quality (RED CLIP renders at 4x oversampling whatever its
    /// OVERSAMPLING switch says; its `latencySamples` follows, so delay compensation does too).
    /// Set by the engine on the main thread once the device has paused and before the graph is
    /// applied for the render; cleared after the last block, before the live graph is applied.
    static var offline = false
}

// MARK: - The mix law

/// The one curve behind every Mix / Dry-Wet knob: the rack Dry/Wet (in-phase modules), every
/// 500-series MIX, the stock plug-ins' MIX (TAP GRID, HALO, QUAD PRESS, MANGLE, PITCHLINE),
/// DOWNSHIFT and Red Clip's linked Mix.
///
/// The knob position x (0…1, what the knob shows) is not the wet share. A straight blend
/// (wet = x) leaves a compressor, tremolo, filter or clipper sounding dry until about half way:
/// the dry fills in whatever the effect takes away, so the change in dB stays tiny until the dry
/// is nearly gone. Here the wet share is
///
///     wet(x) = (1 − 0.25^x) / 0.75        dry = 1 − wet(x)
///
/// which grows the effect's dB change evenly along the travel (exact for an effect that takes
/// 12 dB away): 1 % → 1.8 % wet, 5 % → 9 %, 10 % → 17 %, 25 % → 39 %, 50 % → 67 %, 75 % → 86 %,
/// 100 % → 100 %. It rises from the first percent, is strictly increasing, and its slope never
/// falls below 0.46 (at the top), so the last 10 % still moves the sound (a steeper curve left
/// the phasers' last 10 % flat). dry + wet = 1, so a wet that is in phase with the dry keeps
/// its level. In the rack, a wet with no dry in it and little in common with it (the amps,
/// PHONOGRAPH, TEST, AUv3s) takes the same share w through the equal-power law instead:
/// wet = sin(w·π/2), dry = cos(w·π/2).
/// The check: tools/knobdepth/check.sh (every mix knob swept 0 … 100 %; none may be flat over
/// any 10 % span, do nothing at 1 %, fall back, or leave the work to the second half).
enum MixLaw {
    /// ln(0.25); 1 − 0.25 = 0.75.
    private static let k = -1.386_294_4, span = 0.75
    @inline(__always) static func wet(_ x: Float) -> Float {
        let u = min(max(x.isFinite ? x : 1, 0), 1)
        return u >= 1 ? 1 : (1 - expf(Float(k) * u)) / Float(span)
    }
    @inline(__always) static func wet(_ x: Double) -> Double {
        let u = min(max(x.isFinite ? x : 1, 0), 1)
        return u >= 1 ? 1 : (1 - exp(k * u)) / span
    }
}

// MARK: - A value that glides

/// One-pole smoothing for a parameter: `a = exp(-1/(tau*sr))`, `y = target + a*(y - target)`.
/// `step()` is called once per sample (or once per block for things that only need block
/// accuracy). Switches use `smoothing = 0` and jump.
struct SmoothedValue {
    private(set) var current: Float
    private var target: Float
    private var coefficient: Float = 0
    private var settled = true

    init(_ value: Double) {
        current = Float(value)
        target = Float(value)
    }

    mutating func configure(smoothingSeconds: Double, sampleRate: Double) {
        if smoothingSeconds <= 0 || sampleRate <= 0 {
            coefficient = 0
        } else {
            coefficient = Float(exp(-1.0 / (smoothingSeconds * sampleRate)))
        }
    }

    mutating func set(_ value: Double) {
        target = Float(value)
        settled = coefficient == 0
        if settled { current = target }
    }

    /// Jump straight to the target (after `reset`).
    mutating func snap() {
        current = target
        settled = true
    }

    /// Moves `frames` samples on at once (block-rate users: `ModuleBase` steps its parameters
    /// once per sub-block with the per-sample coefficient, so the glide takes the same time at
    /// any buffer size).
    @inline(__always) mutating func advance(frames: Int) {
        if settled { return }
        current = target + powf(coefficient, Float(frames)) * (current - target)
        if abs(current - target) < 1e-6 {
            current = target
            settled = true
        }
    }

    @inline(__always) mutating func step() -> Float {
        if settled { return current }
        current = target + coefficient * (current - target)
        if abs(current - target) < 1e-6 {
            current = target
            settled = true
        }
        return current
    }

    var isSettled: Bool { settled }

    /// The whole state at once: the native mixer kernels (Native/MixerStrip.cpp) step it a block
    /// at a time with exactly `step()`'s arithmetic.
    var state: (current: Float, target: Float, coefficient: Float, settled: Bool) {
        get { (current, target, coefficient, settled) }
        set { (current, target, coefficient, settled) = newValue }
    }
}

/// A slot's processor that hears the track's note-ons for the coming block (Engine/KitCore.swift:
/// `KitEffectProcessor` when its DSP is a `KitNoteTriggerDSP`). Audio thread.
protocol NoteListeningProcessor: AnyObject {
    var listensToNotes: Bool { get }
    func noteOn(sampleOffset: Int, note: UInt8, velocity: UInt8)
}
