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
    /// The channel's Console E strip on its own: compressor and gate / expander reduction (dB),
    /// the deepest of the period (the mixer's GR meters).
    var compGR: Float = 0
    var gateGR: Float = 0
    /// DSP by Track: clock ticks (DSPClock) this channel's own processing took since the last
    /// publish: a track's source, plug-ins and instrument; an aux's or the master's rack and fader.
    var dspTicks: UInt64 = 0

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
        if peakLeft > 1e-5 || peakRight > 1e-5 { active = true }
    }

    mutating func clearForNextPeriod() {
        peakLeft = 0; peakRight = 0; sumSquares = 0; sampleCount = 0; clipped = false; active = false
        sumSquaresLeft = 0; sumSquaresRight = 0
        prePeakLeft = 0; prePeakRight = 0; consoleGR = 0; compGR = 0; gateGR = 0
        dspTicks = 0
    }

    var rms: Float { sampleCount > 0 ? (sumSquares / Float(sampleCount)).squareRoot() : 0 }
    /// One side's RMS this period (sampleCount counts both sides).
    var rmsLeft: Float { sampleCount > 0 ? (sumSquaresLeft / Float(sampleCount / 2)).squareRoot() : 0 }
    var rmsRight: Float { sampleCount > 0 ? (sumSquaresRight / Float(sampleCount / 2)).squareRoot() : 0 }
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

/// Numbers about the engine itself, sampled on the main thread from what the audio thread
/// recorded. Underruns are counted by the render callback when it is asked for more frames
/// than it could prepare; render drops (UI) are counted separately by the display clock.
struct EngineHealth: Equatable {
    var sampleRate: Double = 0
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
    }
    var snapshotGeneration: Int = 0
    /// Cores the mix renders on (1 = the audio thread alone; Engine/RenderWorkers.swift).
    var renderCores: Int = 1
    /// The other cores are helping right now (they join only when the mix is heavy).
    var renderSpread = false
    var running = false
    var statusText = "Audio stopped"
}
