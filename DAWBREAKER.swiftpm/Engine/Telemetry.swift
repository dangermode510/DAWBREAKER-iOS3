// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Telemetry: what the audio thread tells the screen
//
// Meters, playheads and module displays are drawn from these numbers and nothing else. The
// audio thread accumulates them per block (peaks are MAXIMA since the last publish, so a
// one-block kick is never missed at 30 Hz), then publishes a copy under a try-lock. The
// display clock (UI/DisplayClock.swift) copies the published set out under the same lock
// at 60/30 Hz and applies meter ballistics on the main thread. If the UI happens to hold the
// lock when the audio thread wants to publish, the audio thread skips that publish and keeps
// accumulating — it never waits, and no maximum is lost.
//
// Everything here is a plain struct with no references, so copying it is a memcpy.

/// Main-thread projection of one render graph. Retiring a track/plug-in must also
/// retire its last meter sample: old loud samples are not new input in the next song.
/// The staging generation is checked by the audio publisher before it indexes a graph.
struct TelemetryIdentity {
    var generation: Int = 0
    var channels: Set<UUID> = []
    var modules: Set<UUID> = []

    init() {}
    init(generation: Int, channels: [UUID], modules: [UUID]) {
        self.generation = generation
        self.channels = Set(channels)
        self.modules = Set(modules)
    }

    /// Only used off the render thread, on a graph change, never on a display tick.
    static func retain<Value>(_ values: inout [UUID: Value], ids: Set<UUID>) {
        for key in Array(values.keys) where !ids.contains(key) { values[key] = nil }
    }
}

/// Main-thread UI object lifetime. Keep channel histories for live graph IDs (peak
/// hold survives hiding the mixer). Module faces hold their own references; don't
/// manufacture or drive one meter per unopened FX. Weak identities let a view that
/// outlasts a graph edit (or undo) keep observing the same object.
struct MeterObjectCache<Value: AnyObject> {
    private final class Ref {
        weak var value: Value?
        init(_ value: Value) { self.value = value }
    }
    private var retained: [UUID: Value] = [:]
    private var refs: [UUID: Ref] = [:]

    mutating func value(_ id: UUID, retaining: Bool, make: () -> Value) -> Value {
        if let existing = refs[id]?.value {
            if retaining && retained[id] == nil { retained[id] = existing }
            return existing
        }
        let fresh = make()
        refs[id] = Ref(fresh)
        if retaining { retained[id] = fresh }
        return fresh
    }

    func forEachLive(_ body: (UUID, Value) -> Void) {
        for (id, ref) in refs {
            if let value = ref.value { body(id, value) }
        }
    }

    /// Run after graph changes and at the existing health cadence (not every frame).
    mutating func prune(retaining ids: Set<UUID>) {
        TelemetryIdentity.retain(&retained, ids: ids)
        refs = refs.filter { $0.value.value != nil }
    }

    /// Number of retained histories and live/dead identity entries, for regression checks.
    var retainedCount: Int { retained.count }
    var identityCount: Int { refs.count }
}

struct ChannelTelemetry {
    var peakLeft: Float = 0
    var peakRight: Float = 0
    var sumSquares: Float = 0
    var sampleCount: Int = 0
    /// Per side, for the L and R VU needles (frames counted once per side).
    var sumSquaresLeft: Float = 0
    var sumSquaresRight: Float = 0
    /// Set when any sample hit or passed ±1.0 since the last publish; the UI latches it.
    var clipped = false
    /// True when the channel produced anything above the silence floor this period, so idle
    /// channels are not drawn.
    var active = false
    /// Pre-fader peaks: after the input trim and the rack, before fader, pan and mute.
    var prePeakLeft: Float = 0
    var prePeakRight: Float = 0
    /// Built-in console gate/compressor gain reduction (dB).
    var consoleGR: Float = 0
    /// DSP by Track: clock ticks (DSPClock) this channel's own processing took since the last
    /// publish: a track's source, plug-ins and instrument; an aux's or the master's rack and fader.
    var dspTicks: UInt64 = 0
    /// DSP by Track's peak: the most ticks one block of this channel took this period (a
    /// plug-in that does its heavy work every few blocks shows here, not in the average).
    var dspPeakTicks: UInt64 = 0
    /// The master only: the highest true (inter-sample) peak this period, linear (TruePeakMeter).
    var truePeak: Float = 0
    /// A pre-fader sample hit or passed ±1.0 (the PRE meter point's clip light).
    var preClipped = false

    /// One block of this channel's own processing took `ticks` (DSPClock).
    @inline(__always) mutating func addDSP(_ ticks: UInt64) {
        dspTicks &+= ticks
        if ticks > dspPeakTicks { dspPeakTicks = ticks }
    }

    @inline(__always) mutating func accumulatePre(_ l: Float, _ r: Float) {
        let al = abs(l), ar = abs(r)
        if al > prePeakLeft { prePeakLeft = al }
        if ar > prePeakRight { prePeakRight = ar }
    }

    @inline(__always) mutating func accumulate(_ l: Float, _ r: Float) {
        let al = abs(l), ar = abs(r)
        if al > peakLeft { peakLeft = al }
        if ar > peakRight { peakRight = ar }
        let l2 = l * l, r2 = r * r
        sumSquares += l2 + r2
        sumSquaresLeft += l2
        sumSquaresRight += r2
        sampleCount += 2
    }

    @inline(__always) mutating func finishBlock() {
        if peakLeft >= 1 || peakRight >= 1 { clipped = true }
        if prePeakLeft >= 1 || prePeakRight >= 1 { preClipped = true }
        if peakLeft > 1e-5 || peakRight > 1e-5 { active = true }
    }

    mutating func clearForNextPeriod() {
        peakLeft = 0; peakRight = 0; sumSquares = 0; sampleCount = 0; clipped = false; active = false
        sumSquaresLeft = 0; sumSquaresRight = 0
        prePeakLeft = 0; prePeakRight = 0; consoleGR = 0
        dspTicks = 0
        dspPeakTicks = 0
        truePeak = 0; preClipped = false
    }

    var rms: Float { sampleCount > 0 ? (sumSquares / Float(sampleCount)).squareRoot() : 0 }
    /// One side's RMS this period (sampleCount counts both sides).
    var rmsLeft: Float { sampleCount > 0 ? (sumSquaresLeft / Float(sampleCount / 2)).squareRoot() : 0 }
    var rmsRight: Float { sampleCount > 0 ? (sumSquaresRight / Float(sampleCount / 2)).squareRoot() : 0 }
}

/// True peak (ITU-R BS.1770-4 Annex 2) of a stereo signal: every sample plus four interpolated
/// points between each pair (4× oversampling, a 48-tap windowed-sinc polyphase filter, the same
/// design as the immersive loudness meter's), so a peak that falls between samples — the one a
/// DAC or an MP3 / AAC encoder will reconstruct — is read too. A block whose sample peak is under
/// −20 dBFS only keeps the filter's history (its true peak cannot matter on a meter that reads
/// near 0 dBTP, and the master costs nothing while quiet). Audio thread: no allocation.
final class TruePeakMeter {
    static let taps = 12, phases = 4
    /// Blocks are worked through in chunks of this many frames (any block size works).
    static let chunk = 1024
    private let h: UnsafeMutablePointer<Float>
    /// Per side: the last `taps − 1` samples, then the chunk being read (oldest first).
    private let lineL: UnsafeMutablePointer<Float>
    private let lineR: UnsafeMutablePointer<Float>
    /// Below this sample peak a block only refreshes the history.
    static let skipBelow: Float = 0.1

    init() {
        let n = TruePeakMeter.taps * TruePeakMeter.phases
        h = .allocate(capacity: n)
        h.initialize(from: TruePeakMeter.design(), count: n)
        let len = TruePeakMeter.taps - 1 + TruePeakMeter.chunk
        lineL = .allocate(capacity: len); lineL.initialize(repeating: 0, count: len)
        lineR = .allocate(capacity: len); lineR.initialize(repeating: 0, count: len)
    }
    deinit { h.deallocate(); lineL.deallocate(); lineR.deallocate() }

    /// The interpolator: a Hann-windowed sinc, phase p's taps are h[p + 4k], each phase summed
    /// to 1 (the same design as `ImmersiveLoudnessMeter.designOversampler`).
    static func design() -> [Float] {
        let n = taps * phases
        let centre = Double(n - 1) / 2
        var h = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = (Double(i) - centre) / Double(phases)
            let sinc = t == 0 ? 1 : sin(Double.pi * t) / (Double.pi * t)
            let w = 0.5 - 0.5 * cos(2 * Double.pi * (Double(i) + 0.5) / Double(n))
            h[i] = Float(sinc * w)
        }
        for p in 0..<phases {
            var sum: Float = 0
            for k in 0..<taps { sum += h[p + phases * k] }
            if sum != 0 { for k in 0..<taps { h[p + phases * k] /= sum } }
        }
        return h
    }

    func reset() {
        let len = TruePeakMeter.taps - 1 + TruePeakMeter.chunk
        lineL.update(repeating: 0, count: len); lineR.update(repeating: 0, count: len)
    }

    /// Audio thread. The block's true peak (linear, ≥ its sample peak).
    func process(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, frames: Int, samplePeak: Float) -> Float {
        var peak = samplePeak
        let keep = TruePeakMeter.taps - 1
        var done = 0
        while done < frames {
            let n = min(TruePeakMeter.chunk, frames - done)
            (lineL + keep).update(from: l + done, count: n)
            (lineR + keep).update(from: r + done, count: n)
            if samplePeak >= TruePeakMeter.skipBelow {
                peak = max(peak, scan(lineL, n), scan(lineR, n))
            }
            // The newest `keep` samples become the history of the next chunk.
            lineL.update(from: lineL + n, count: keep)
            lineR.update(from: lineR + n, count: keep)
            done += n
        }
        return peak
    }

    /// The highest interpolated point in a line of `keep + n` samples (oldest first). Eight
    /// neighbouring samples run side by side as one SIMD8 per phase, each lane summing its taps in
    /// the same order as one sample alone, so every point is the same number; the last few
    /// samples of a chunk run one at a time.
    @inline(__always) private func scan(_ line: UnsafeMutablePointer<Float>, _ n: Int) -> Float {
        let taps = TruePeakMeter.taps, phases = TruePeakMeter.phases
        let raw = UnsafeRawPointer(line)
        var wide = SIMD8<Float>(repeating: 0)
        var i = 0
        while i + 8 <= n {
            for p in 0..<phases {
                var acc = SIMD8<Float>(repeating: 0)
                for k in 0..<taps {
                    acc += SIMD8<Float>(repeating: h[p + phases * k]) * raw.loadUnaligned(fromByteOffset: 4 * (taps - 1 + i - k), as: SIMD8<Float>.self)
                }
                wide = pointwiseMax(wide, pointwiseMax(acc, -acc))   // |acc|
            }
            i += 8
        }
        var peak = wide.max()
        while i < n {
            let newest = line + (taps - 1 + i)
            for p in 0..<phases {
                var acc: Float = 0
                for k in 0..<taps { acc += h[p + phases * k] * newest[-k] }
                let a = abs(acc)
                if a > peak { peak = a }
            }
            i += 1
        }
        return peak
    }
}

/// Per loaded module. Modules fill the fields that mean something for them.
struct ModuleTelemetry {
    var peakLeft: Float = 0
    var peakRight: Float = 0
    var sumSquares: Float = 0
    var sampleCount: Int = 0
    var gainReductionDecibels: Float = 0
    /// The module's current Dry/Wet as the engine applies it (after bypass fades).
    var effectiveWet: Float = 1
    /// Pitch trackers (TUNE, TUNER): detected fundamental, 0 = nothing voiced; the tuner's A reference.
    var detectedHz: Float = 0
    var referenceHz: Float = 440
    /// A module-specific readout for its face (decay seconds, sample-rate kHz, drive dB, LFO phase).
    var readout: Float = 0
}

struct TransportTelemetry {
    var playing = false
    var positionFrames: Int64 = 0
    var sampleRate: Double = 48000
    var tempo: Double = 120
    var beatsPerBar: Int = 4
    var loopEnabled = false
    var recording = false
    var recordingAudio = false
    var recordStartFrames: Int64 = 0
    /// The record ring's passes (Model/PunchRecording.swift › PunchPasses): the current pass,
    /// the ring's frame count when it began, and the count reached at this publish.
    var recordPass: UInt32 = 0
    var recordPassStartTotal: Int64 = 0
    var recordPushedTotal: Int64 = 0
    /// Times the input monitoring howl detector has tripped (Model/InputMonitoring.swift); the
    /// display clock tells the session when it moves.
    var feedbackTrips: UInt32 = 0
    /// The transport run (bumped on play / stop / locate) and cycle pass: Flashback Capture ties
    /// mixer and plug-in moves to the MIDI they were made with.
    var run: UInt32 = 0
    var lap: UInt32 = 0
    /// Frames the engine has rendered since it started (counts while stopped too): DSP by Track
    /// divides each channel's time by the audio this covers.
    var clockFrames: Int64 = 0

    /// The render clock is ahead of the heard mix by the actual plug-in compensation
    /// and negotiated output path. Only the display projects back to it; the engine's
    /// own transport/recording/automation samples stay untouched.
    var audibleDelayFrames: Int64 = 0
    var audibleRunStart: Int64 = 0
    var audibleRunClock: Int64 = 0
    var audibleRunLap: UInt32 = 0
    var audibleCycleStart: Int64 = 0
    var audibleCycleEnd: Int64 = 0

    /// Visual transport for the LCD, playhead and step lights. At start/locate it waits
    /// on the requested sample until the audio path reaches it. During a cycle, the
    /// audio may still be in the previous lap even though render has just wrapped.
    /// Stopped locates are immediate. No guessed screen offset or recording offset here.
    func alignedForDisplay() -> TransportTelemetry {
        guard playing, audibleDelayFrames > 0 else { return self }
        var visible = self
        let elapsed = max(0, clockFrames - audibleRunClock)
        if elapsed <= audibleDelayFrames {
            visible.positionFrames = audibleRunStart
            visible.lap = audibleRunLap
            return visible
        }
        var frame = positionFrames - audibleDelayFrames
        if loopEnabled, audibleCycleEnd > audibleCycleStart,
           lap != audibleRunLap, frame < audibleCycleStart {
            let heardElapsed = elapsed - audibleDelayFrames
            // A long delay can still be hearing the count-in before the first cycle.
            if audibleRunStart < audibleCycleStart && heardElapsed < audibleCycleStart - audibleRunStart {
                frame = audibleRunStart + heardElapsed
                visible.lap = audibleRunLap
            } else {
                let span = audibleCycleEnd - audibleCycleStart
                let distance = audibleCycleStart - frame
                let laps = (distance - 1) / span + 1
                frame += laps * span
                visible.lap = lap &- UInt32(truncatingIfNeeded: laps)
            }
        }
        visible.positionFrames = frame
        return visible
    }

    var positionSeconds: Double { Double(positionFrames) / max(sampleRate, 1) }
    var positionBeats: Double { positionSeconds * tempo / 60 }
    /// "003.2.145" style: bar.beat.ticks (960 ticks per beat).
    var barsBeatsTicks: String {
        let beats = positionBeats
        let bar = Int(beats / Double(max(beatsPerBar, 1))) + 1
        let beatInBar = Int(beats) % max(beatsPerBar, 1) + 1
        let ticks = Int((beats - floor(beats)) * 960)
        return String(format: "%03d.%d.%03d", bar, beatInBar, ticks)
    }
}

/// The DSP load meter's time constants (pure, checked by the self-test): per buffer, the
/// average's share for a 0.5 s time constant and the peak's fall for a 3 s one, so the reading
/// means the same at any buffer size.
enum DSPLoadMeter {
    static let averageSeconds = 0.5
    static let peakFallSeconds = 3.0
    static func smoothing(period: Double) -> Double { 1 - exp(-max(period, 0) / averageSeconds) }
    static func peakFall(period: Double) -> Double { exp(-max(period, 0) / peakFallSeconds) }
}

/// Numbers about the engine itself, sampled on the main thread from what the audio thread
/// recorded. Underruns are counted by the render callback when it is asked for more frames
/// than it could prepare; render drops (UI) are counted separately by the display clock.
struct EngineHealth: Equatable {
    var sampleRate: Double = 0
    var hardwareInputRate: Double = 0
    var hardwareOutputRate: Double = 0
    var bufferFrames: Int = 0
    var bufferMilliseconds: Double = 0
    var requestedBufferFrames: Int = 0
    var renderOverruns: Int = 0
    /// Audio-thread load: share of each buffer's time spent rendering (0.02 = 2 %), its
    /// slowly falling peak, and how many buffers missed their deadline (heard as clicks).
    var dspLoad: Double = 0
    var dspPeak: Double = 0
    var dspOverloads: Int = 0
    /// The mix's work on one core (equal to `dspLoad` unless other cores help): what the
    /// multi-core switch decides on.
    var dspWork: Double = 0
    /// DSP by Track: the channels taking the most time, heaviest first (share of the buffer's
    /// time, like `dspLoad`), over the last second or so.
    var heaviestChannels: [ChannelDSP] = []
    struct ChannelDSP: Equatable {
        let id: UUID
        let load: Double
        /// The slowest single block over the same stretch, as a share of one buffer's time.
        let peak: Double
    }
    var snapshotGeneration: Int = 0
    /// Cores the mix renders on (1 = the audio thread alone; Engine/RenderWorkers.swift).
    var renderCores: Int = 1
    /// The other cores are helping right now (they join only when the mix is heavy).
    var renderSpread = false
    var running = false
    var statusText = "Audio stopped"
}

// MARK: - The master's sound for the Precision Dark telemetry (top bar analyser and vector scope)

/// The newest `size` frames of the master output, left and right kept apart (the vector scope
/// needs both sides). One writer (the audio thread, after the master fader, only while a
/// telemetry view is listening), readers on the main thread copy out what they need. A torn
/// read shows as one odd frame on screen, never in the sound. Costs one copy per block while
/// listening and nothing otherwise.
final class MasterScope {
    static let shared = MasterScope()
    static let size = 4096

    /// Set by the telemetry view while it is on screen (main thread writes, audio thread reads).
    var listening = false
    /// The device rate, for the analyser's frequency axis (AudioEngine sets it).
    var sampleRate: Double = 48_000
    private let left: UnsafeMutablePointer<Float>
    private let right: UnsafeMutablePointer<Float>
    private var w = 0
    /// Frames written since launch (audio thread writes one word, readers compare it).
    private(set) var written = 0

    init() {
        left = .allocate(capacity: MasterScope.size)
        right = .allocate(capacity: MasterScope.size)
        left.initialize(repeating: 0, count: MasterScope.size)
        right.initialize(repeating: 0, count: MasterScope.size)
    }
    deinit { left.deallocate(); right.deallocate() }

    /// Audio thread: the master's block, post fader. Does nothing while nobody listens.
    @inline(__always) func write(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, frames: Int) {
        guard listening else { return }
        var j = w
        for i in 0..<frames {
            left[j] = l[i]
            right[j] = r[i]
            j += 1
            if j >= MasterScope.size { j = 0 }
        }
        w = j
        written &+= frames
    }

    /// Main thread: the newest `count` frames, oldest first, into the two arrays (reused, so a
    /// frame of drawing allocates nothing once they have grown).
    func read(_ count: Int, left l: inout [Float], right r: inout [Float]) {
        let n = min(max(count, 0), MasterScope.size)
        if l.count != n { l = [Float](repeating: 0, count: n) }
        if r.count != n { r = [Float](repeating: 0, count: n) }
        let end = w
        for i in 0..<n {
            var j = end - n + i
            if j < 0 { j += MasterScope.size }
            l[i] = left[j]
            r[i] = right[j]
        }
    }
}
