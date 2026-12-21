// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Q-Sampler: the patch and the voice engine
//
// Danger Audio's stock one-sample instrument, laid out like the Q-Sampler:
//
//   Classic    the sample plays while the key is held (loop it with Loop), released by the
//              amp envelope.
//   One Shot   the whole sample (start → end marker) plays on every note; note-off is ignored.
//   Slice      the sample is cut at its transients / beats / equal parts; slice 1 is on the
//              Slice key (C1 by default), slice 2 on the next key up, and so on, each at its own pitch.
//   Recorder   records the audio input into the sampler (Stock/QuickSamplerStock.swift),
//              then plays like Classic.
//
// The sample is mapped to the keyboard from its Root Key, C3 by default (NoteName.sampleRoot,
// MIDI 48, so a sound pitches 3 octaves up and down): that key plays it at its own pitch, every other key
// transposes it. Pitch (coarse, fine, glide, pitch envelope, bend range, key tracking),
// Filter (6 types, cutoff, resonance, drive, key tracking, envelope), Amp (volume, pan,
// velocity, voices, envelope), two LFOs and a four-slot Mod Matrix act on every voice.
//
// The patch (`QSPatch`) is the face's model and the state saved with the project. The audio
// thread never sees it: `QSParams` is a plain-number copy (no strings or arrays), and the
// sample with its slice table is an immutable `QSRuntime`. The main thread publishes both
// under a lock the audio thread only tries; old runtimes are released on the main thread.

enum QSMode: Int, Codable, CaseIterable {
    case classic, oneShot, slice, recorder
    var title: String { ["Classic", "One Shot", "Slice", "Recorder"][rawValue] }
}

enum QSLoopMode: Int, Codable, CaseIterable {
    case off, forward, alternate, freeze
    var title: String { ["No Loop", "Forward", "Alternate", "Freeze"][rawValue] }
    /// The voice goes round the loop (Forward, Alternate); Freeze holds it instead (QSFreeze).
    var repeats: Bool { self == .forward || self == .alternate }
}

enum QSFilterType: Int, Codable, CaseIterable {
    case lp12Lush, lp24, hp12, hp24, bp12, notch
    var title: String { ["LP 12dB Lush", "LP 24dB", "HP 12dB", "HP 24dB", "BP 12dB", "Notch"][rawValue] }
}

enum QSWave: Int, Codable, CaseIterable {
    case sine, triangle, sawUp, sawDown, square, sampleHold, noise
    var title: String { ["Sine", "Triangle", "Saw Up", "Saw Down", "Square", "Sample & Hold", "Noise"][rawValue] }
    var symbol: String { ["∿", "⋀", "⩘", "⩗", "⊓", "▚", "≋"][rawValue] }
}

enum QSModTarget: Int, Codable, CaseIterable {
    case none, pitch, cutoff, resonance, volume, pan, drive, sampleStart
    var title: String { ["–", "Pitch", "Cutoff", "Resonance", "Volume", "Pan", "Drive", "Sample Start"][rawValue] }
}

enum QSModSource: Int, Codable, CaseIterable {
    case off, lfo1, lfo2, filterEnv, ampEnv, velocity, modWheel, aftertouch, pitchBend, keyPosition, random
    var title: String {
        ["–", "LFO 1", "LFO 2", "Filter Env", "Amp Env", "Velocity", "Mod Wheel", "Aftertouch", "Pitch Bend", "Key Position", "Random"][rawValue]
    }
}

enum QSVia: Int, Codable, CaseIterable {
    case none, modWheel, velocity, aftertouch
    var title: String { ["–", "Mod Wheel", "Velocity", "Aftertouch"][rawValue] }
}

enum QSSliceMode: Int, Codable, CaseIterable {
    case transient, beat, equal, manual
    var title: String { ["Transient", "Beat Divisions", "Equal Divisions", "Manual"][rawValue] }
}

enum QSDisplayUnits: String, Codable, CaseIterable {
    case samples, seconds, beats
    var title: String { rawValue.capitalized }
}

/// Note values for synced LFOs and Beat slicing, in quarter notes.
enum QSDivision {
    static let names = ["4 bars", "2 bars", "1 bar", "1/2", "1/2T", "1/4.", "1/4", "1/4T", "1/8.", "1/8", "1/8T", "1/16.", "1/16", "1/16T", "1/32"]
    static let beats: [Double] = [16, 8, 4, 2, 4.0 / 3, 1.5, 1, 2.0 / 3, 0.75, 0.5, 1.0 / 3, 0.375, 0.25, 1.0 / 6, 0.125]
    static func beats(_ i: Int) -> Double { beats[min(max(i, 0), beats.count - 1)] }
}

/// Follow Tempo's Speed choices.
enum QSSpeed {
    static let names = ["1/4", "1/2", "1", "2", "4"]
    static let values: [Double] = [0.25, 0.5, 1, 2, 4]
    static func value(_ i: Int) -> Double { values[min(max(i, 0), values.count - 1)] }
}

struct QSEnvelope: Codable, Equatable {
    var attack: Double = 0.0005     // seconds
    var decay: Double = 0.3
    var sustain: Double = 1         // 0 … 1
    var release: Double = 0.08
}

struct QSLFO: Codable, Equatable {
    var on = true
    var wave: QSWave = .triangle
    var rateHz: Double = 2
    var sync = false
    var division = 9                // 1/8
    var fadeIn: Double = 0          // seconds
    var phase: Double = 0           // degrees, where a key-triggered LFO starts
    var poly = true                 // one LFO per voice (Poly) or one for all (Mono)
    var keyTrigger = true
    var amount: Double = 0          // -1 … 1
    var via: QSVia = .none
    var target: QSModTarget = .pitch
}

struct QSModSlot: Codable, Equatable {
    var source: QSModSource = .off
    var via: QSVia = .none
    var target: QSModTarget = .none
    var amount: Double = 0          // -1 … 1
}

/// Everything the face edits and the project saves.
struct QSPatch: Codable, Equatable {
    static let modSlots = 4
    static let maxSlices = 128
    /// VELOCITY's starting value: 100 %, the full velocity response (127 plays at full level).
    static let defaultVelocity = 1.0

    /// The level a note plays at for its velocity (0 … 1) under VELOCITY (0 … 1): the knob takes
    /// that share of the level away from the softest note and hands it back in a straight line as
    /// the strike gets harder, so 25 % means a velocity-0 note at 75 % and a full one at 100 %.
    @inline(__always) static func velocityLevel(_ velocity: Double, sensitivity: Double) -> Double {
        1 - sensitivity + sensitivity * velocity
    }

    var mode: QSMode = .classic
    /// File name in the project's Audio folder (nil = no sample yet).
    var sampleFile: String? = nil
    var sampleName: String = ""
    /// Analysis metadata only; never changes the sample's pitch or the song's key.
    var detectedKeyLabel: String? = nil

    // Sample region (fractions of the file)
    var rootKey: Int = NoteName.sampleRoot
    var rootCents: Double = 0               // the sample's own tuning, corrected on playback
    var start: Double = 0
    var end: Double = 1
    var fadeIn: Double = 0                  // fraction of the start → end region
    var fadeOut: Double = 0
    var reverse = false
    var loop: QSLoopMode = .off
    var loopStart: Double = 0
    var loopEnd: Double = 1
    var loopCrossfade: Double = 0           // share of the longest crossfade the loop allows, 0 … 1
    var snapZeroCrossing = true

    // Follow Tempo
    var followTempo = false
    var originalTempo: Double = 0           // the sample's tempo (0 = not known)
    var speed = 2                           // QSSpeed index (1×)

    // Slice
    var sliceMode: QSSliceMode = .transient
    var sliceSensitivity: Double = 50       // 0 … 100
    var sliceDivision = 12                  // QSDivision index (1/16)
    var sliceCount = 16
    var slices: [Double] = []               // slice starts (fractions), first = 0
    var sliceStartKey: Int = 24 // C1; saved mappings retain their key
    var mapToKeys = false
    /// Slices that play backwards, by their start (a fraction, as in `slices`): a slice split in
    /// two keeps it on its first part; slicing again clears it. Global REVERSE flips them too.
    var reversedSlices: [Double] = []
    /// Per-slice pitch and time, keyed by the slice's start so inserting a marker does not
    /// move another slice's settings to the wrong sound.
    var slicePads: [QSSlicePadSettings] = []
    var displayUnits = QSDisplayUnits.seconds
    var displayStereo = true
    var equalPowerCrossfade = false
    var sliceGate = false                   // off: each slice plays through (one shot)

    // Hot Cues (QSHotCues): sixteen pads, each a point in the sample it plays from.
    var hotCuesOn = false
    /// Per pad (pad 1 first, `QSHotCues.count` of them): where it plays from (a fraction of
    /// the file), or `QSHotCues.empty`.
    var hotCues: [Double] = QSHotCues.none
    /// Pad 1's note (pad 2 the next key up…); C6 by default, above the slices' keys.
    var cueStartKey: Int = QSHotCues.defaultStartKey
    /// Per pad (same order as `hotCues`): where it ends, its name, colour and sound (QSPadSettings).
    var cuePads: [QSPadSettings] = QSPadSettings.none

    // Pitch
    var coarse: Double = 0                  // semitones -24 … 24
    var fine: Double = 0                    // cents -50 … 50
    var glide: Double = 0                   // seconds
    var pitchEnvDepth: Double = 0           // semitones -48 … 48
    var pitchEnvTime: Double = 0.1          // seconds for the pitch envelope to settle
    var bendRange: Double = 2
    var keyTracking = true

    // Filter
    var filterOn = false
    var filterType: QSFilterType = .lp12Lush
    var cutoff: Double = 20_000
    var resonance: Double = 0               // 0 … 1
    var drive: Double = 0                   // 0 … 1
    var filterKeyTracking: Double = 0       // 0 … 1
    var filterEnvDepth: Double = 0          // -1 … 1 (± 6 octaves)
    var filterEnv = QSEnvelope(attack: 0.001, decay: 0.4, sustain: 0, release: 0.3)

    // Amp
    var volume: Double = 0                  // dB
    var pan: Double = 0                     // -1 … 1
    var velocitySensitivity: Double = QSPatch.defaultVelocity
    var voices = 16
    var ampEnv = QSEnvelope()

    // Modulation
    var lfo1 = QSLFO()
    var lfo2 = QSLFO(on: true, wave: .sine, rateHz: 0.5, target: .cutoff)
    var mods: [QSModSlot] = Array(repeating: QSModSlot(), count: QSPatch.modSlots)

    init() {}

    /// Keeps every value inside its range (after a load or a face edit).
    mutating func sanitize() {
        func c(_ v: inout Double, _ lo: Double, _ hi: Double, _ d: Double) { v = v.isFinite ? min(max(v, lo), hi) : d }
        rootKey = min(max(rootKey, 0), 127)
        c(&rootCents, -50, 50, 0)
        c(&start, 0, 1, 0); c(&end, 0, 1, 1)
        if end - start < 0.0005 { if end >= 0.0005 { start = max(0, end - 0.0005) } else { end = min(1, start + 0.0005) } }
        c(&fadeIn, 0, 1, 0); c(&fadeOut, 0, 1, 0)
        if fadeIn + fadeOut > 1 { fadeOut = 1 - fadeIn }
        c(&loopStart, 0, 1, 0); c(&loopEnd, 0, 1, 1)
        loopStart = min(max(loopStart, start), end); loopEnd = min(max(loopEnd, start), end)
        if loopEnd - loopStart < 0.0005 { loopStart = start; loopEnd = end }
        c(&loopCrossfade, 0, 1, 0)
        c(&originalTempo, 0, 400, 0)
        speed = min(max(speed, 0), QSSpeed.values.count - 1)
        c(&sliceSensitivity, 0, 100, 50)
        sliceDivision = min(max(sliceDivision, 0), QSDivision.beats.count - 1)
        sliceCount = min(max(sliceCount, 2), QSPatch.maxSlices)
        slices = Array(slices.filter { $0.isFinite && $0 >= 0 && $0 < 1 }.sorted().prefix(QSPatch.maxSlices))
        slicePads = Array(slicePads.filter { s in s.start.isFinite && sliceStarts.contains { abs($0 - s.start) < 1e-9 } }
            .prefix(QSPatch.maxSlices))
        for i in slicePads.indices { slicePads[i].sanitize() }
        sliceStartKey = min(max(sliceStartKey, 0), 127)
        hotCues = QSHotCues.sanitized(hotCues)
        cueStartKey = min(max(cueStartKey, 0), 127 - QSHotCues.count + 1)
        cuePads = QSPadSettings.sanitized(cuePads, cues: hotCues)
        c(&coarse, -24, 24, 0); coarse = coarse.rounded()
        c(&fine, -50, 50, 0)
        c(&glide, 0, 5, 0)
        c(&pitchEnvDepth, -48, 48, 0)
        c(&pitchEnvTime, 0.001, 5, 0.1)
        c(&bendRange, 0, 24, 2); bendRange = bendRange.rounded()
        c(&cutoff, 20, 20_000, 20_000)
        c(&resonance, 0, 1, 0); c(&drive, 0, 1, 0)
        c(&filterKeyTracking, 0, 1, 0); c(&filterEnvDepth, -1, 1, 0)
        for e in [\QSPatch.filterEnv, \QSPatch.ampEnv] {
            c(&self[keyPath: e].attack, 0, 10, 0.001)
            c(&self[keyPath: e].decay, 0.001, 10, 0.3)
            c(&self[keyPath: e].sustain, 0, 1, 1)
            c(&self[keyPath: e].release, 0.001, 10, 0.08)
        }
        c(&volume, -60, 12, 0); c(&pan, -1, 1, 0); c(&velocitySensitivity, 0, 1, QSPatch.defaultVelocity)
        voices = min(max(voices, 1), 32)
        for l in [\QSPatch.lfo1, \QSPatch.lfo2] {
            c(&self[keyPath: l].rateHz, 0.05, 40, 2)
            self[keyPath: l].division = min(max(self[keyPath: l].division, 0), QSDivision.beats.count - 1)
            c(&self[keyPath: l].fadeIn, 0, 10, 0)
            c(&self[keyPath: l].phase, 0, 360, 0)
            c(&self[keyPath: l].amount, -1, 1, 0)
        }
        if mods.count != QSPatch.modSlots {
            mods = Array((mods + Array(repeating: QSModSlot(), count: QSPatch.modSlots)).prefix(QSPatch.modSlots))
        }
        for i in mods.indices { c(&mods[i].amount, -1, 1, 0) }
    }

    /// The slice starts in use (Slice mode): always begins at 0.
    var sliceStarts: [Double] {
        var s = slices.filter { $0 > start + 1e-6 && $0 < end - 1e-6 }
        s.insert(start, at: 0)
        return Array(s.prefix(QSPatch.maxSlices))
    }

    /// Does the slice starting at `start` play backwards (before the global REVERSE)?
    func sliceReversed(_ start: Double) -> Bool { reversedSlices.contains { abs($0 - start) < 1e-9 } }

    func slicePad(at start: Double) -> QSSlicePadSettings {
        slicePads.first { abs($0.start - start) < 1e-9 } ?? QSSlicePadSettings(start: start)
    }

    /// A marker drag carries the sound settings and reverse state with that slice.
    mutating func moveSliceStart(from old: Double, to new: Double) {
        guard old != new else { return }
        for i in slicePads.indices where abs(slicePads[i].start - old) < 1e-9 { slicePads[i].start = new }
        for i in reversedSlices.indices where abs(reversedSlices[i] - old) < 1e-9 { reversedSlices[i] = new }
    }

    /// REVERSE SLICE: flips the slice starting at `start`; entries for slices gone are dropped.
    mutating func toggleSliceReverse(_ start: Double) {
        let starts = sliceStarts
        reversedSlices.removeAll { r in !starts.contains { abs($0 - r) < 1e-9 } }
        if sliceReversed(start) { reversedSlices.removeAll { abs($0 - start) < 1e-9 } } else { reversedSlices.append(start) }
    }
}

// The patch decodes with defaults for anything a newer version added, so older projects open.
extension QSPatch {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func d<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let v = try? c.decode(T.self, forKey: key) { value = v } }
        d(.mode, &mode); sampleFile = try? c.decode(String.self, forKey: .sampleFile); d(.sampleName, &sampleName)
        detectedKeyLabel = try? c.decode(String.self, forKey: .detectedKeyLabel)
        d(.rootKey, &rootKey); d(.rootCents, &rootCents); d(.start, &start); d(.end, &end)
        d(.fadeIn, &fadeIn); d(.fadeOut, &fadeOut); d(.reverse, &reverse); d(.loop, &loop)
        d(.loopStart, &loopStart); d(.loopEnd, &loopEnd); d(.loopCrossfade, &loopCrossfade); d(.snapZeroCrossing, &snapZeroCrossing)
        d(.followTempo, &followTempo); d(.originalTempo, &originalTempo); d(.speed, &speed)
        d(.sliceMode, &sliceMode); d(.sliceSensitivity, &sliceSensitivity); d(.sliceDivision, &sliceDivision)
        d(.sliceCount, &sliceCount); d(.slices, &slices); d(.sliceStartKey, &sliceStartKey); d(.sliceGate, &sliceGate)
        d(.mapToKeys, &mapToKeys); d(.reversedSlices, &reversedSlices); d(.slicePads, &slicePads)
        d(.displayUnits, &displayUnits); d(.displayStereo, &displayStereo)
        d(.equalPowerCrossfade, &equalPowerCrossfade)
        d(.hotCuesOn, &hotCuesOn); d(.hotCues, &hotCues); d(.cueStartKey, &cueStartKey); d(.cuePads, &cuePads)
        d(.coarse, &coarse); d(.fine, &fine); d(.glide, &glide); d(.pitchEnvDepth, &pitchEnvDepth)
        d(.pitchEnvTime, &pitchEnvTime); d(.bendRange, &bendRange); d(.keyTracking, &keyTracking)
        d(.filterOn, &filterOn); d(.filterType, &filterType); d(.cutoff, &cutoff); d(.resonance, &resonance)
        d(.drive, &drive); d(.filterKeyTracking, &filterKeyTracking); d(.filterEnvDepth, &filterEnvDepth); d(.filterEnv, &filterEnv)
        d(.volume, &volume); d(.pan, &pan); d(.velocitySensitivity, &velocitySensitivity); d(.voices, &voices); d(.ampEnv, &ampEnv)
        d(.lfo1, &lfo1); d(.lfo2, &lfo2); d(.mods, &mods)
        sanitize()
    }
}

// MARK: - Automatable parameters

/// Q-Sampler's knobs that automation lanes can drive. The raw value indexes the engine's
/// automated-value table; the ID is saved in projects ("qs.cutoff"), so never rename one.
enum QSAuto: Int, CaseIterable {
    case start, end, rootCents, loopCrossfade
    case coarse, fine, glide, pitchEnvDepth, pitchEnvTime
    case filterOn, cutoff, resonance, drive, filterKeyTracking, filterEnvDepth
    case filterAttack, filterDecay, filterSustain, filterRelease
    case volume, pan, velocitySensitivity
    case ampAttack, ampDecay, ampSustain, ampRelease
    case lfo1Rate, lfo1Amount, lfo2Rate, lfo2Amount
    case mod1Amount, mod2Amount, mod3Amount, mod4Amount

    var key: String {
        ["start", "end", "rootCents", "loopCrossfade",
         "coarse", "fine", "glide", "pitchEnvDepth", "pitchEnvTime",
         "filterOn", "cutoff", "resonance", "drive", "filterKeyTracking", "filterEnvDepth",
         "filterAttack", "filterDecay", "filterSustain", "filterRelease",
         "volume", "pan", "velocity",
         "ampAttack", "ampDecay", "ampSustain", "ampRelease",
         "lfo1Rate", "lfo1Amount", "lfo2Rate", "lfo2Amount",
         "mod1Amount", "mod2Amount", "mod3Amount", "mod4Amount"][rawValue]
    }
    var id: String { "qs." + key }

    static let byID: [String: QSAuto] = Dictionary(uniqueKeysWithValues: allCases.map { ($0.id, $0) })

    /// The patch's own value, in the parameter's units.
    func value(in p: QSPatch) -> Double {
        switch self {
        case .start: return p.start
        case .end: return p.end
        case .rootCents: return p.rootCents
        case .loopCrossfade: return p.loopCrossfade
        case .coarse: return p.coarse
        case .fine: return p.fine
        case .glide: return p.glide
        case .pitchEnvDepth: return p.pitchEnvDepth
        case .pitchEnvTime: return p.pitchEnvTime
        case .filterOn: return p.filterOn ? 1 : 0
        case .cutoff: return p.cutoff
        case .resonance: return p.resonance
        case .drive: return p.drive
        case .filterKeyTracking: return p.filterKeyTracking
        case .filterEnvDepth: return p.filterEnvDepth
        case .filterAttack: return p.filterEnv.attack
        case .filterDecay: return p.filterEnv.decay
        case .filterSustain: return p.filterEnv.sustain
        case .filterRelease: return p.filterEnv.release
        case .volume: return p.volume
        case .pan: return p.pan
        case .velocitySensitivity: return p.velocitySensitivity
        case .ampAttack: return p.ampEnv.attack
        case .ampDecay: return p.ampEnv.decay
        case .ampSustain: return p.ampEnv.sustain
        case .ampRelease: return p.ampEnv.release
        case .lfo1Rate: return p.lfo1.rateHz
        case .lfo1Amount: return p.lfo1.amount
        case .lfo2Rate: return p.lfo2.rateHz
        case .lfo2Amount: return p.lfo2.amount
        case .mod1Amount: return p.mods.count > 0 ? p.mods[0].amount : 0
        case .mod2Amount: return p.mods.count > 1 ? p.mods[1].amount : 0
        case .mod3Amount: return p.mods.count > 2 ? p.mods[2].amount : 0
        case .mod4Amount: return p.mods.count > 3 ? p.mods[3].amount : 0
        }
    }
}

extension QSAuto {
    /// Q-Sampler's automatable knobs: the one map the face, the host and automation read
    /// (readouts: `ParameterDisplay` laws for "qs." ids).
    static let specs: [ParameterSpec] = allCases.map { a in
        func spec(_ label: String, _ lo: Double, _ hi: Double, _ d: Double, _ unit: ParameterUnit, log: Bool = false) -> ParameterSpec {
            ParameterSpec(id: ParameterID(a.id), label: label, minimum: lo, maximum: hi, defaultValue: d, unit: unit, taper: log ? .logarithmic : .linear)
        }
        switch a {
        case .start: return spec("SAMPLE START", 0, 1, 0, .none)
        case .end: return spec("SAMPLE END", 0, 1, 1, .none)
        case .rootCents: return spec("ROOT TUNE", -50, 50, 0, .none)
        case .loopCrossfade: return spec("LOOP X-FADE", 0, 1, 0, .none)
        case .coarse: return spec("COARSE", -24, 24, 0, .none)
        case .fine: return spec("FINE", -50, 50, 0, .none)
        case .glide: return spec("GLIDE", 0, 5, 0, .none)
        case .pitchEnvDepth: return spec("PITCH ENV DEPTH", -48, 48, 0, .none)
        case .pitchEnvTime: return spec("PITCH ENV TIME", 0.001, 5, 0.1, .none, log: true)
        case .filterOn: return ParameterSpec.toggle(ParameterID(a.id), label: "FILTER")
        case .cutoff: return spec("CUTOFF", 20, 20_000, 20_000, .hertz, log: true)
        case .resonance: return spec("RESONANCE", 0, 1, 0, .none)
        case .drive: return spec("DRIVE", 0, 1, 0, .none)
        case .filterKeyTracking: return spec("FILTER KEY TRACK", 0, 1, 0, .none)
        case .filterEnvDepth: return spec("FILTER ENV DEPTH", -1, 1, 0, .none)
        case .filterAttack: return spec("FILTER ATTACK", 0.0001, 10, 0.001, .none, log: true)
        case .filterDecay: return spec("FILTER DECAY", 0.001, 10, 0.4, .none, log: true)
        case .filterSustain: return spec("FILTER SUSTAIN", 0, 1, 0, .none)
        case .filterRelease: return spec("FILTER RELEASE", 0.001, 10, 0.3, .none, log: true)
        case .volume: return spec("VOLUME", -60, 12, 0, .decibels)
        case .pan: return spec("PAN", -1, 1, 0, .pan)
        case .velocitySensitivity: return spec("VELOCITY", 0, 1, QSPatch.defaultVelocity, .none)
        case .ampAttack: return spec("AMP ATTACK", 0.0001, 10, 0.0005, .none, log: true)
        case .ampDecay: return spec("AMP DECAY", 0.001, 10, 0.3, .none, log: true)
        case .ampSustain: return spec("AMP SUSTAIN", 0, 1, 1, .none)
        case .ampRelease: return spec("AMP RELEASE", 0.001, 10, 0.08, .none, log: true)
        case .lfo1Rate: return spec("LFO 1 RATE", 0.05, 40, 2, .none, log: true)
        case .lfo1Amount: return spec("LFO 1 AMOUNT", -1, 1, 0, .none)
        case .lfo2Rate: return spec("LFO 2 RATE", 0.05, 40, 0.5, .none, log: true)
        case .lfo2Amount: return spec("LFO 2 AMOUNT", -1, 1, 0, .none)
        case .mod1Amount: return spec("MOD 1 AMOUNT", -1, 1, 0, .none)
        case .mod2Amount: return spec("MOD 2 AMOUNT", -1, 1, 0, .none)
        case .mod3Amount: return spec("MOD 3 AMOUNT", -1, 1, 0, .none)
        case .mod4Amount: return spec("MOD 4 AMOUNT", -1, 1, 0, .none)
        }
    }

    /// This knob's range, label and unit.
    var spec: ParameterSpec { QSAuto.specs[rawValue] }

    /// The four modulation slots' AMOUNT knobs, in slot order.
    static let modAmounts: [QSAuto] = [.mod1Amount, .mod2Amount, .mod3Amount, .mod4Amount]
    /// An envelope's four knobs (the face's Attack, Decay, Sustain, Release).
    struct Stages { let attack, decay, sustain, release: QSAuto }
    static let ampStages = Stages(attack: .ampAttack, decay: .ampDecay, sustain: .ampSustain, release: .ampRelease)
    static let filterStages = Stages(attack: .filterAttack, decay: .filterDecay, sustain: .filterSustain, release: .filterRelease)
}

extension QSPatch {
    /// A saved state (nil or unreadable: a fresh sampler).
    static func decoded(_ data: Data?) -> QSPatch {
        guard let data, let p = try? JSONDecoder().decode(QSPatch.self, from: data) else { return QSPatch() }
        return p
    }

    /// One encoding everywhere, so saved copies compare equal.
    func encodedSorted() -> Data? {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return try? e.encode(self)
    }
}

// MARK: - What the audio thread reads

/// The patch as plain numbers, region positions already in frames of the playing buffer.
struct QSParams {
    var mode: QSMode = .classic
    var rootKey = NoteName.sampleRoot
    var rootCents = 0.0
    var startFrame = 0, endFrame = 0
    var fadeInFrames = 0, fadeOutFrames = 0
    var reverse = false
    var loop: QSLoopMode = .off
    var loopStartFrame = 0, loopEndFrame = 0, loopCrossfadeFrames = 0
    var equalPowerCrossfade = false
    var sliceStartKey = 24
    var sliceGate = false
    var sliceFadeFrames = 0
    var cuesOn = false
    var cueStartKey = QSHotCues.defaultStartKey
    var coarse = 0.0, fine = 0.0, glide = 0.0
    var pitchEnvDepth = 0.0, pitchEnvTime = 0.1, bendRange = 2.0
    var keyTracking = true
    var filterOn = false
    var filterType: QSFilterType = .lp12Lush
    var cutoff = 20_000.0, resonance = 0.0, drive = 0.0, filterKeyTracking = 0.0, filterEnvDepth = 0.0
    var filterEnv = QSEnvelope(attack: 0.001, decay: 0.4, sustain: 0, release: 0.3)
    var gain: Float = 1
    var pan = 0.0
    var velocitySensitivity = QSPatch.defaultVelocity
    var voices = 16
    var ampEnv = QSEnvelope()
    var lfo1 = QSLFO()
    var lfo2 = QSLFO()
    var mod0 = QSModSlot(), mod1 = QSModSlot(), mod2 = QSModSlot(), mod3 = QSModSlot()
    /// Frames in the playing buffer (automated start / end become frames with it).
    var frames = 0

    init() {}

    /// LOOP X-FADE in frames. The crossfade blends the loop's end into the audio just before its
    /// start, so it can be no longer than half the loop or than the audio before the loop. The
    /// knob spans exactly that: 100 % is the longest crossfade this loop allows, 10 % a tenth of
    /// it, so every per cent lengthens it and the readout is what plays.
    static func crossfadeFrames(share: Double, loopStart: Int, loopEnd: Int) -> Int {
        let longest = min(max(loopEnd - loopStart, 0) / 2, max(loopStart, 0))
        return Int((min(max(share, 0), 1) * Double(longest)).rounded())
    }

    /// Audio thread: an automation lane's value replaces the patch's (units as in `QSAuto`).
    mutating func apply(_ a: QSAuto, _ v: Double) {
        func frame(_ x: Double) -> Int { min(max(Int((min(max(x, 0), 1) * Double(frames)).rounded()), 0), frames) }
        switch a {
        case .start: startFrame = min(frame(v), max(endFrame - 1, 0))
        case .end: endFrame = max(frame(v), min(startFrame + 1, frames))
        case .rootCents: rootCents = min(max(v, -50), 50)
        case .loopCrossfade:
            loopCrossfadeFrames = QSParams.crossfadeFrames(share: v, loopStart: loopStartFrame, loopEnd: loopEndFrame)
        case .coarse: coarse = min(max(v.rounded(), -24), 24)
        case .fine: fine = min(max(v, -50), 50)
        case .glide: glide = min(max(v, 0), 5)
        case .pitchEnvDepth: pitchEnvDepth = min(max(v, -48), 48)
        case .pitchEnvTime: pitchEnvTime = min(max(v, 0.001), 5)
        case .filterOn: filterOn = v >= 0.5
        case .cutoff: cutoff = min(max(v, 20), 20_000)
        case .resonance: resonance = min(max(v, 0), 1)
        case .drive: drive = min(max(v, 0), 1)
        case .filterKeyTracking: filterKeyTracking = min(max(v, 0), 1)
        case .filterEnvDepth: filterEnvDepth = min(max(v, -1), 1)
        case .filterAttack: filterEnv.attack = min(max(v, 0), 10)
        case .filterDecay: filterEnv.decay = min(max(v, 0.001), 10)
        case .filterSustain: filterEnv.sustain = min(max(v, 0), 1)
        case .filterRelease: filterEnv.release = min(max(v, 0.001), 10)
        case .volume: gain = Float(Gain.linear(fromDecibels: min(max(v, -60), 12)))
        case .pan: pan = min(max(v, -1), 1)
        case .velocitySensitivity: velocitySensitivity = min(max(v, 0), 1)
        case .ampAttack: ampEnv.attack = min(max(v, 0), 10)
        case .ampDecay: ampEnv.decay = min(max(v, 0.001), 10)
        case .ampSustain: ampEnv.sustain = min(max(v, 0), 1)
        case .ampRelease: ampEnv.release = min(max(v, 0.001), 10)
        case .lfo1Rate: lfo1.rateHz = min(max(v, 0.05), 40)
        case .lfo1Amount: lfo1.amount = min(max(v, -1), 1)
        case .lfo2Rate: lfo2.rateHz = min(max(v, 0.05), 40)
        case .lfo2Amount: lfo2.amount = min(max(v, -1), 1)
        case .mod1Amount: mod0.amount = min(max(v, -1), 1)
        case .mod2Amount: mod1.amount = min(max(v, -1), 1)
        case .mod3Amount: mod2.amount = min(max(v, -1), 1)
        case .mod4Amount: mod3.amount = min(max(v, -1), 1)
        }
    }

    init(_ p: QSPatch, frames: Int) {
        let n = max(frames, 0)
        self.frames = n
        func f(_ x: Double) -> Int { min(max(Int((x * Double(n)).rounded()), 0), n) }
        mode = p.mode
        rootKey = p.rootKey; rootCents = p.rootCents
        startFrame = f(p.start); endFrame = max(f(p.end), min(startFrame + 1, n))
        let region = max(endFrame - startFrame, 0)
        fadeInFrames = Int(p.fadeIn * Double(region)); fadeOutFrames = Int(p.fadeOut * Double(region))
        reverse = p.reverse
        loop = (p.mode == .classic || p.mode == .recorder) ? p.loop : .off
        loopStartFrame = min(max(f(p.loopStart), startFrame), endFrame)
        loopEndFrame = min(max(f(p.loopEnd), loopStartFrame + 1), endFrame)
        if loopEndFrame - loopStartFrame < 2 { loop = .off }
        loopCrossfadeFrames = QSParams.crossfadeFrames(share: p.loopCrossfade, loopStart: loopStartFrame, loopEnd: loopEndFrame)
        equalPowerCrossfade = p.equalPowerCrossfade
        sliceStartKey = p.sliceStartKey; sliceGate = p.sliceGate
        sliceFadeFrames = 64
        cuesOn = p.hotCuesOn; cueStartKey = p.cueStartKey
        coarse = p.coarse; fine = p.fine; glide = p.glide
        pitchEnvDepth = p.pitchEnvDepth; pitchEnvTime = p.pitchEnvTime; bendRange = p.bendRange
        keyTracking = p.keyTracking
        filterOn = p.filterOn; filterType = p.filterType
        cutoff = p.cutoff; resonance = p.resonance; drive = p.drive
        filterKeyTracking = p.filterKeyTracking; filterEnvDepth = p.filterEnvDepth; filterEnv = p.filterEnv
        gain = Float(Gain.linear(fromDecibels: p.volume)); pan = p.pan
        velocitySensitivity = p.velocitySensitivity; voices = p.voices; ampEnv = p.ampEnv
        lfo1 = p.lfo1; lfo2 = p.lfo2
        let m = p.mods + Array(repeating: QSModSlot(), count: 4)
        mod0 = m[0]; mod1 = m[1]; mod2 = m[2]; mod3 = m[3]
    }
}

/// The sample and its slice table as the audio thread plays them. Never changed once made.
final class QSRuntime {
    let buffer: ClipBuffer?
    /// Slice start frames, ascending; slice i ends where i + 1 starts (the last at the end marker).
    let sliceFrames: [Int]
    /// Per slice (same order): it plays backwards.
    let sliceReversed: [Bool]
    /// Per-slice pitch/time settings, in the same order as `sliceFrames`.
    let slicePads: [QSSlicePadSettings]
    /// Per Hot Cue pad: where it plays from and to and how it sounds (start -1: an empty pad).
    let pads: [QSPadPlay]
    /// Freeze: the analysed loop and each voice's frozen stream (nil unless the loop is Freeze).
    let freeze: QSFreezeVoices?

    init(buffer: ClipBuffer?, sliceFrames: [Int], sliceReversed: [Bool] = [],
         slicePads: [QSSlicePadSettings] = [], pads: [QSPadPlay] = [], freeze: QSFreezeVoices? = nil) {
        self.buffer = buffer
        self.sliceFrames = sliceFrames
        self.sliceReversed = sliceReversed
        self.slicePads = slicePads
        self.pads = pads
        self.freeze = freeze
    }
}

extension QSParams {
    /// Mod Matrix slot `i` (0 … 3), without building an array on the audio thread.
    @inline(__always) func mod(_ i: Int) -> QSModSlot {
        switch i { case 0: return mod0; case 1: return mod1; case 2: return mod2; default: return mod3 }
    }
}

/// The continuous knobs a turn glides to (`ControlGlide`, 1.5 ms, stepped every 16 frames; level
/// and pan also ramp sample by sample), in the units the voices use. Pitch and time knobs take
/// effect at once: a pitch is heard at once and a time sets how the next stage moves.
struct QSGlide {
    var gain = 1.0, pan = 0.0, cutoffOctaves = log2(20_000.0), resonance = 0.0, drive = 0.0
    var keyTrack = 0.0, envDepth = 0.0, velocity = QSPatch.defaultVelocity
    var ampSustain = 1.0, filterSustain = 0.0
    var lfo1 = 0.0, lfo2 = 0.0, mod0 = 0.0, mod1 = 0.0, mod2 = 0.0, mod3 = 0.0

    init() {}
    init(_ p: QSParams) {
        gain = Double(p.gain); pan = p.pan; cutoffOctaves = log2(max(p.cutoff, 1)); resonance = p.resonance; drive = p.drive
        keyTrack = p.filterKeyTracking; envDepth = p.filterEnvDepth; velocity = p.velocitySensitivity
        ampSustain = p.ampEnv.sustain; filterSustain = p.filterEnv.sustain
        lfo1 = p.lfo1.amount; lfo2 = p.lfo2.amount
        mod0 = p.mod0.amount; mod1 = p.mod1.amount; mod2 = p.mod2.amount; mod3 = p.mod3.amount
    }

    @inline(__always) func mod(_ i: Int) -> Double {
        switch i { case 0: return mod0; case 1: return mod1; case 2: return mod2; default: return mod3 }
    }

    /// One step of the glide toward `t` (`k` = the share of the gap closed).
    mutating func move(toward t: QSGlide, _ k: Double) {
        gain += (t.gain - gain) * k; pan += (t.pan - pan) * k
        cutoffOctaves += (t.cutoffOctaves - cutoffOctaves) * k
        resonance += (t.resonance - resonance) * k; drive += (t.drive - drive) * k
        keyTrack += (t.keyTrack - keyTrack) * k; envDepth += (t.envDepth - envDepth) * k
        velocity += (t.velocity - velocity) * k
        ampSustain += (t.ampSustain - ampSustain) * k; filterSustain += (t.filterSustain - filterSustain) * k
        lfo1 += (t.lfo1 - lfo1) * k; lfo2 += (t.lfo2 - lfo2) * k
        mod0 += (t.mod0 - mod0) * k; mod1 += (t.mod1 - mod1) * k; mod2 += (t.mod2 - mod2) * k; mod3 += (t.mod3 - mod3) * k
    }
}

/// The modulation one voice gets this control period, by target.
private struct QSModSum {
    var pitch = 0.0, cutoff = 0.0, resonance = 0.0, volume = 0.0, pan = 0.0, drive = 0.0
    @inline(__always) mutating func add(_ target: QSModTarget, _ value: Double) {
        switch target {
        case .pitch: pitch += value
        case .cutoff: cutoff += value
        case .resonance: resonance += value
        case .volume: volume += value
        case .pan: pan += value
        case .drive: drive += value
        case .none, .sampleStart: break
        }
    }
}

// MARK: - Voices

private struct QSEnvState {
    var stage = 0          // 0 idle, 1 attack, 2 decay, 3 sustain, 4 release
    var level = 0.0

    mutating func gate(_ on: Bool) { stage = on ? 1 : (stage == 0 ? 0 : 4) }

    /// The per-sample decay and release steps of an envelope at a sample period: the same
    /// figures `next` used to work out with two `exp` calls per voice per sample, now once a block.
    struct Steps {
        var decay = 0.0, release = 0.0
        init() {}
        init(_ e: QSEnvelope, _ dt: Double) {
            decay = 1 - exp(-dt / max(e.decay / 4.6, 0.0001))
            release = 1 - exp(-dt / max(e.release / 4.6, 0.0001))
        }
    }

    /// One sample of an ADSR: linear attack, exponential decay and release (`steps` = `Steps(e, dt)`).
    @inline(__always) mutating func next(_ e: QSEnvelope, _ dt: Double, _ steps: Steps) -> Double {
        switch stage {
        case 1:
            if e.attack <= 0.0001 { level = 1; stage = 2 } else {
                level += dt / e.attack
                if level >= 1 { level = 1; stage = 2 }
            }
        case 2:
            let k = steps.decay
            level += (e.sustain - level) * k
            if abs(level - e.sustain) < 0.0005 { level = e.sustain; stage = 3 }
        case 3:
            level = e.sustain
        case 4:
            let k = steps.release
            level -= level * k
            if level < 0.0001 { level = 0; stage = 0 }
        default:
            level = 0
        }
        return level
    }
}

private struct QSFilterState {
    var a1 = 0.0, a2 = 0.0, b1 = 0.0, b2 = 0.0      // stage 1 L / R integrators
    var c1 = 0.0, c2 = 0.0, d1 = 0.0, d2 = 0.0      // stage 2 L / R
}

private struct QSVoice {
    var active = false
    var note = 0
    var velocity = 0.0
    var age: UInt64 = 0
    var gate = false              // key down (or held by the pedal)
    var sustained = false         // key up while the pedal is down
    var oneShot = false           // note-off ignored
    var pos = 0.0
    var dir = 1.0
    var regionStart = 0
    var regionEnd = 0
    var basePitch = 0.0           // semitones from the root
    var glide = 0.0               // semitones still to glide (decays to 0)
    var amp = QSEnvState()
    var fenv = QSEnvState()
    var time = 0.0                // seconds since note-on
    var phase1 = 0.0, phase2 = 0.0
    var hold1 = 0.0, hold2 = 0.0  // sample & hold values
    var random = 0.0
    var filter = QSFilterState()
    var kill = 0                  // samples left of a steal fade (0 = none)
    var killLength = 1
    var increment = 1.0
    var timeMode: QSTimeMode = .tape
    var timeSpeed = 1.0
    var grainFrames = 0
    var grainPhase = 0.25
    var cutoffHz = 20_000.0
    var resonance = 0.0
    var drive = 0.0
    var volumeMod = 1.0
    var panMod = 0.0
    var fadeFrames = 0            // slice declick fade
    var deck = false              // a Hot Cue or the LIVE pass: plays on to the end marker, one at a time
    // A Hot Cue pad's own sound (QSPadSettings): its attack / release in place of the AMP
    // envelope, and its one-knob filter (12 dB, fixed for the note: coefficients worked out once).
    var padSound = false
    var padEnv = QSEnvelope()
    var padSteps = QSEnvState.Steps()
    var padFilter = 0             // 0 off, 1 low-pass, 2 high-pass
    var pfA1 = 0.0, pfA2 = 0.0, pfA3 = 0.0
    var pfL1 = 0.0, pfL2 = 0.0, pfR1 = 0.0, pfR2 = 0.0
    // The last control-rate inputs and what they gave (same input, same result, so the maths is
    // skipped while a knob or the pan holds still): the pitch, the filter's tan, the pan law.
    var lastSemis = Double.nan
    var lastWarp = Double.nan, lastG = 0.0
    var lastAngle = Double.nan, lastPanL: Float = 0, lastPanR: Float = 0
}

/// The playheads the Q-Sampler's face draws over its waveform: one per sounding voice.
/// The audio thread writes plain words at the end of each block; the face reads them each frame
/// (a torn read only shifts a line by one block for one frame). Positions are fractions of the
/// playing buffer, which the waveform's sample matches (Follow Tempo's copy is the same length
/// in fractions). Between blocks the face runs each line on at its voice's speed, never past
/// one block or out of the stretch the voice plays (its region, or the loop it is in).
final class QSPlayheads {
    static let slots = 8
    private static let stride = 5
    private let data: UnsafeMutablePointer<Double>
    /// How many slots are live, when they were written (seconds, monotonic), one block's length.
    private(set) var count = 0
    private(set) var stamp = 0.0
    private(set) var blockSeconds = 0.0

    struct Head: Equatable {
        var fraction: Double
        var perSecond: Double
        var lo: Double
        var hi: Double
        var brightness: Double

        /// Where the line is `dt` seconds after the block was written.
        func at(_ dt: Double, limit: Double) -> Double {
            let t = min(max(dt, 0), max(limit, 0))
            return min(max(fraction + perSecond * t, min(lo, fraction)), max(hi, fraction))
        }
    }

    init() {
        data = .allocate(capacity: QSPlayheads.slots * QSPlayheads.stride)
        data.initialize(repeating: 0, count: QSPlayheads.slots * QSPlayheads.stride)
    }
    deinit { data.deallocate() }

    static func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    /// Audio thread.
    @inline(__always) func write(_ i: Int, fraction: Double, perSecond: Double, lo: Double, hi: Double, brightness: Double) {
        let o = i * QSPlayheads.stride
        data[o] = fraction; data[o + 1] = perSecond; data[o + 2] = lo; data[o + 3] = hi; data[o + 4] = brightness
    }
    /// Audio thread.
    func finish(count: Int, now: Double, blockSeconds: Double) {
        self.stamp = now
        self.blockSeconds = blockSeconds
        self.count = count
    }
    func clear() { count = 0 }

    /// Main thread: the live heads, newest first.
    func read() -> [Head] {
        let n = min(max(count, 0), QSPlayheads.slots)
        var out: [Head] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            let o = i * QSPlayheads.stride
            out.append(Head(fraction: data[o], perSecond: data[o + 1], lo: data[o + 2], hi: data[o + 3], brightness: data[o + 4]))
        }
        return out
    }
}

/// Where the face draws each playhead line this frame (pure, R QS PLAYHEAD): one thin line per
/// sounding voice, run on from the last block at the voice's own speed, placed in the
/// waveform's zoom window. The newest voice is the brightest; every line fades with its
/// release. Lines out of view are left out.
enum QSPlayheadLines {
    /// Heads older than this (no block rendered since: the track stopped) are not drawn.
    static let stale = 0.25

    struct Line: Equatable {
        var x: Double
        var alpha: Double
    }

    /// Something to draw: a voice sounded in a block written within `stale`.
    static func live(count: Int, stamp: Double, now: Double) -> Bool { count > 0 && now - stamp < stale }

    /// `heads` newest first, `age` seconds since their block was written, `limit` how far a line
    /// may run on, `lo` … `hi` the part of the sample in view, `width` the waveform's width.
    static func lines(_ heads: [QSPlayheads.Head], age: Double, limit: Double, lo: Double, hi: Double, width: Double) -> [Line] {
        let span = max(hi - lo, 1e-12)
        var out: [Line] = []
        out.reserveCapacity(heads.count)
        for (i, head) in heads.enumerated() {
            let x = (head.at(age, limit: limit) - lo) / span * width
            guard x >= -2, x <= width + 2 else { continue }
            out.append(Line(x: x, alpha: (i == 0 ? 1 : 0.6) * min(max(head.brightness, 0.15), 1)))
        }
        return out
    }
}

/// The engine-side instrument: MIDI in, stereo out.
final class QuickSamplerEngine: StockInstrument, StockAutomatedInstrument {
    /// The stock catalog's type (Stock/QuickSamplerStock.swift).
    static let stockTypeID = "danger.quicksampler"
    static let maxVoices = 32
    private static let spareVoices = 8
    /// Every voice slot, the spares for steal fades included (a Freeze stream per slot).
    static let voiceSlots = maxVoices + spareVoices
    private static let controlInterval = 16
    private static let grainWindowSize = 1024
    /// Stretches `glideTrack` holds: a 16,384-frame span (longer ones keep the last entry).
    fileprivate static let glideCapacity = 1025

    // Main → audio hand-off.
    private let lock = RealtimeLock()
    private var pendingParams = QSParams()
    private var pendingRuntime: QSRuntime? = nil
    private var pendingVersion: UInt64 = 0
    private var panicRequested = false
    /// Pads played on the face straight into this sampler, and LIVE (`QSDirect`), waiting for
    /// the next block. Fixed capacity: never grows on either thread.
    private var pendingDirect: [Int] = []
    private var directScratch: [Int] = []
    /// Which parameters have automation lanes (main thread writes under the lock).
    private var pendingAutomated = [Bool](repeating: false, count: QSAuto.allCases.count)
    private var automatedVersion: UInt64 = 0

    // Audio thread only.
    /// The patch as published; `params` is it with the automated values on top.
    private var baseParams = QSParams()
    private var automated = [Bool](repeating: false, count: QSAuto.allCases.count)
    private var automatedSeen: UInt64 = 0
    /// The lanes' latest values (NaN = none yet).
    private var autoValues = [Double](repeating: .nan, count: QSAuto.allCases.count)
    private var autoDirty = false
    private var params = QSParams()
    private var runtime: QSRuntime? = nil
    /// Prepared with the instrument, never computed or allocated in the render callback.
    private let grainWindow: [Float] = (0..<QuickSamplerEngine.grainWindowSize).map { i in
        let phase = Double(i) / Double(QuickSamplerEngine.grainWindowSize)
        let s = sin(Double.pi * phase)
        return Float(s * s)
    }
    private var version: UInt64 = 0
    private let voices: UnsafeMutablePointer<QSVoice>
    private let voiceCount = QuickSamplerEngine.maxVoices + QuickSamplerEngine.spareVoices
    private var sampleRate = 48_000.0
    private var clock: HostClockBox?
    private var ageCounter: UInt64 = 0
    private var modWheel = 0.0
    private var aftertouch = 0.0
    private var bend = 0.0                // -1 … 1
    private var sustainPedal = false
    private var lastNotePitch: Double? = nil
    private var monoPhase1 = 0.0, monoPhase2 = 0.0
    private var monoHold1 = 0.0, monoHold2 = 0.0
    private var monoTime = 0.0
    private var rng: UInt64 = 0x9E37_79B9_7F4A_7C15
    private var lastBlockFrames = 256
    /// Where the continuous knobs are on their 1.5 ms glide (`QSGlide`), and their path over
    /// the stretch being rendered (`planGlide`). `snapGlide`: the next span starts on the patch.
    private var glide = QSGlide()
    private let glideTrack: UnsafeMutablePointer<QSGlide>
    private var glideStep = 1 - exp(-16 / (48_000 * ControlGlide.seconds))
    private var snapGlide = true

    /// Read by the face each frame (whole words, no lock): one playhead per sounding voice,
    /// newest first, up to `QSPlayheads.slots` (Engine/QuickSamplerDSP.swift, `QSPlayheads`).
    /// Written only at the end of a block, never published, never allocated on the audio thread.
    let heads = QSPlayheads()
    /// Notes sounding right now (bit per MIDI note, two words), for the face's keyboard.
    private(set) var activeLow: UInt64 = 0
    private(set) var activeHigh: UInt64 = 0
    /// A Hot Cue or the LIVE pass is sounding (written at the end of each block).
    private(set) var deckSounding = false

    init() {
        pendingDirect.reserveCapacity(QSDirect.capacity)
        directScratch.reserveCapacity(QSDirect.capacity)
        voices = .allocate(capacity: QuickSamplerEngine.maxVoices + QuickSamplerEngine.spareVoices)
        voices.initialize(repeating: QSVoice(), count: QuickSamplerEngine.maxVoices + QuickSamplerEngine.spareVoices)
        glideTrack = .allocate(capacity: QuickSamplerEngine.glideCapacity)
        glideTrack.initialize(repeating: QSGlide(), count: QuickSamplerEngine.glideCapacity)
        _ = QSAuto.byID      // built here, never first on the audio thread
        _ = QSFreeze.ffts    // likewise
    }

    deinit {
        voices.deinitialize(count: voiceCount)
        voices.deallocate()
        glideTrack.deinitialize(count: QuickSamplerEngine.glideCapacity)
        glideTrack.deallocate()
    }

    /// Main thread. Hands a new patch (and, when it changed, sample / slices) to the audio thread.
    func publish(_ params: QSParams, runtime: QSRuntime?) {
        lock.withLock {
            pendingParams = params
            pendingRuntime = runtime
            pendingVersion &+= 1
        }
    }

    /// Main thread. The parameters that have automation lanes now (others use the patch).
    func setAutomated(_ ids: Set<String>) {
        lock.withLock {
            for a in QSAuto.allCases { pendingAutomated[a.rawValue] = ids.contains(a.id) }
            automatedVersion &+= 1
        }
    }

    /// Audio thread (the automation plan, before the block renders): a lane's value.
    func setAutomatedValue(_ id: String, _ value: Double) {
        guard let a = QSAuto.byID[id], value.isFinite else { return }
        if autoValues[a.rawValue] != value { autoValues[a.rawValue] = value; autoDirty = true }
    }

    /// Every knob lands on the patch at the next block, without its glide (the checks' reference).
    func skipGlide() { snapGlide = true }

    /// Main thread. Every voice stops at the next block.
    func panic() { lock.withLock { panicRequested = true } }

    /// Main thread. A note played straight into this sampler (a face pad on a track the MIDI
    /// isn't going to), or LIVE starting / stopping (`QSDirect`); heard at the next block.
    func direct(_ event: Int) {
        lock.withLock {
            guard pendingDirect.count < QSDirect.capacity else { return }
            pendingDirect.append(event)
        }
    }

    /// Main thread: the instance re-decodes its sample when the engine's rate changes.
    var onPrepare: ((Double) -> Void)?

    /// The song's tempo as the engine last played it (Follow Tempo, synced LFOs).
    var hostTempo: Double { clock?.tempo ?? 120 }

    func prepare(sampleRate: Double, maximumFrames: Int, clock: HostClockBox) {
        self.clock = clock
        self.sampleRate = max(sampleRate, 8000)
        glideStep = 1 - exp(-Double(QuickSamplerEngine.controlInterval) / (self.sampleRate * ControlGlide.seconds))
        snapGlide = true
        onPrepare?(self.sampleRate)
    }

    func allNotesOff() {
        for i in 0..<voiceCount where voices[i].active { voices[i].active = false }
        sustainPedal = false
        activeLow = 0; activeHigh = 0
        heads.clear()
    }

    // MARK: Render

    func render(_ block: StereoBlock, midi: UnsafePointer<AUv3Unit.MIDIEventBytes>, midiCount: Int) {
        let n = block.frames
        lastBlockFrames = n
        for i in 0..<n { block.left[i] = 0; block.right[i] = 0 }
        if lock.tryLock() {
            if pendingVersion != version {
                baseParams = pendingParams
                runtime = pendingRuntime
                version = pendingVersion
                autoDirty = true
            }
            if automatedVersion != automatedSeen {
                for i in 0..<automated.count { automated[i] = pendingAutomated[i] }
                automatedSeen = automatedVersion
                autoDirty = true
            }
            if panicRequested { panicRequested = false; allNotesOff() }
            if !pendingDirect.isEmpty {
                directScratch.append(contentsOf: pendingDirect)
                pendingDirect.removeAll(keepingCapacity: true)
            }
            lock.unlock()
        }
        if autoDirty {
            autoDirty = false
            params = baseParams
            for i in 0..<automated.count where automated[i] && !autoValues[i].isNaN {
                if let a = QSAuto(rawValue: i) { params.apply(a, autoValues[i]) }
            }
        }
        for event in directScratch { handleDirect(event) }
        directScratch.removeAll(keepingCapacity: true)
        var done = 0
        var e = 0
        while done < n {
            // Every event at or before this point happens first.
            while e < midiCount && Int(max(0, midi[e].sampleOffset)) <= done {
                handle(midi[e]); e += 1
            }
            let next = e < midiCount ? min(n, max(done + 1, Int(midi[e].sampleOffset))) : n
            renderVoices(block, from: done, to: next)
            done = next
        }
        while e < midiCount { handle(midi[e]); e += 1 }
        publishTelemetry()
    }

    private func publishTelemetry() {
        var low: UInt64 = 0, high: UInt64 = 0
        var deck = false
        for i in 0..<voiceCount where voices[i].active {
            let v = voices[i]
            if v.deck && v.kill == 0 { deck = true }
            if v.note < 64 { low |= (1 << UInt64(v.note)) } else if v.note < 128 { high |= (1 << UInt64(v.note - 64)) }
        }
        activeLow = low; activeHigh = high
        deckSounding = deck
        publishHeads(frames: runtime?.buffer?.frames ?? 0)
    }

    /// Up to `QSPlayheads.slots` voices, newest first: where each is, how fast it moves (so the
    /// face can run the line on between blocks), the stretch it stays inside, and how bright it
    /// is (fading with the release). A voice that ends drops out at the next block.
    private func publishHeads(frames: Int) {
        var count = 0
        var below = UInt64.max      // next voice must be older than this one
        let p = params
        let looping = p.loop != .off && p.mode != .slice && p.mode != .oneShot
        let freeze = freezeStream(p)
        while count < QSPlayheads.slots, frames > 0 {
            var pick = -1
            var best: UInt64 = 0
            for i in 0..<voiceCount where voices[i].active && voices[i].age < below {
                if pick < 0 || voices[i].age > best { pick = i; best = voices[i].age }
            }
            guard pick >= 0 else { break }
            below = best
            let v = voices[pick]
            let n = Double(frames)
            var lo = Double(v.regionStart), hi = Double(v.regionEnd)
            if looping, !v.deck, v.pos >= Double(p.loopStartFrame), v.pos <= Double(p.loopEndFrame) {
                lo = Double(p.loopStartFrame); hi = Double(p.loopEndFrame)
            }
            var bright = 1.0
            if v.kill > 0 { bright = Double(v.kill) / Double(max(v.killLength, 1)) }
            else if v.amp.stage == 4 { bright = min(1, max(0.2, v.amp.level)) }
            var travel = v.timeMode == .tape ? v.increment * v.timeSpeed : v.timeSpeed
            var at = v.pos
            // A frozen voice stands still at the freeze point (LOOP END, or LOOP START reversed).
            if let freeze, !v.deck, freeze.print.travel(v.pos) >= Double(freeze.print.point) {
                at = p.reverse ? Double(p.loopStartFrame) : Double(p.loopEndFrame); travel = 0
            }
            heads.write(count, fraction: at / n, perSecond: travel * v.dir * sampleRate / n,
                        lo: lo / n, hi: hi / n, brightness: bright)
            count += 1
        }
        heads.finish(count: count, now: QSPlayheads.now(), blockSeconds: Double(lastBlockFrames) / sampleRate)
    }

    // MARK: MIDI

    private func handle(_ ev: AUv3Unit.MIDIEventBytes) {
        let status = ev.b0 & 0xF0
        let d1 = Int(ev.b1 & 0x7F), d2 = Int(ev.b2 & 0x7F)
        switch status {
        case 0x90 where d2 > 0: noteOn(d1, velocity: Double(d2) / 127)
        case 0x80, 0x90: noteOff(d1)
        case 0xB0:
            switch d1 {
            case 1: modWheel = Double(d2) / 127
            case 64:
                sustainPedal = d2 >= 64
                if !sustainPedal {
                    for i in 0..<voiceCount where voices[i].active && voices[i].sustained { release(i) }
                }
            case 120, 123:
                for i in 0..<voiceCount where voices[i].active && !voices[i].oneShot { release(i) }
                if d1 == 120 { allNotesOff() }
            default: break
            }
        case 0xD0: aftertouch = Double(d1) / 127
        case 0xA0: aftertouch = max(aftertouch, Double(d2) / 127)
        case 0xE0:
            let v = (d2 << 7) | d1
            bend = min(max(Double(v - 8192) / 8192, -1), 1)
        default: break
        }
    }

    @inline(__always) private func nextRandom() -> Double {
        rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17
        return Double(rng % 1_000_000) / 500_000 - 1
    }

    /// A face pad or LIVE (`QSDirect`).
    private func handleDirect(_ event: Int) {
        switch QSDirect.decode(event) {
        case .note(let note, let velocity, true): noteOn(note, velocity: velocity)
        case .note(let note, _, false): noteOff(note)
        case .liveStart:
            guard let buffer = runtime?.buffer, buffer.frames > 1 else { return }
            // On the root key, so key-tracked filtering and modulation hear it as the sample itself.
            playDeck(from: params.startFrame, note: params.rootKey, velocity: 1, buffer: buffer)
        case .deckStop: chokeDeck()
        }
    }

    /// Every Hot Cue / LIVE voice fades out (4 ms).
    private func chokeDeck() {
        let fade = max(Int(sampleRate * 0.004), 1)
        for i in 0..<voiceCount where voices[i].active && voices[i].deck && voices[i].kill == 0 {
            voices[i].kill = fade; voices[i].killLength = fade
        }
    }

    /// A Hot Cue (or LIVE from the start marker): the sample from `from` on to the pad's end (the
    /// end marker when it has none), forward, at the root key's pitch plus the pad's own, as a one
    /// shot (Trigger) or while held (Hold). One plays at a time: the last one cuts.
    private func playDeck(from: Int, note: Int, velocity: Double, buffer: ClipBuffer, pad: QSPadPlay? = nil) {
        let p = params
        let start = min(max(from, 0), max(buffer.frames - 2, 0))
        var end = start < p.endFrame - 1 ? p.endFrame : buffer.frames
        if let pad, pad.end > start + 1 { end = min(pad.end, end) }
        chokeDeck()
        startVoice(note: note, velocity: velocity, regionStart: start, regionEnd: end, base: 0,
                   oneShot: !(pad?.hold ?? false), reverse: false, deck: true, buffer: buffer, pad: pad)
    }

    private func noteOn(_ note: Int, velocity: Double) {
        guard let buffer = runtime?.buffer, buffer.frames > 1 else { return }
        let p = params
        // A Hot Cue pad's key (an empty pad's key plays as any other key).
        if p.cuesOn, let pad = QSHotCues.pad(forNote: note, startKey: p.cueStartKey),
           let pads = runtime?.pads, pad < pads.count, pads[pad].start >= 0 {
            playDeck(from: pads[pad].start, note: note, velocity: velocity, buffer: buffer, pad: pads[pad])
            return
        }
        var regionStart = p.startFrame, regionEnd = p.endFrame
        var base = Double(note - p.rootKey)
        var oneShot = p.mode == .oneShot
        var reverse = p.reverse
        var sliceSound: QSSlicePadSettings? = nil
        if p.mode == .slice {
            guard let slices = runtime?.sliceFrames, !slices.isEmpty else { return }
            let index = note - p.sliceStartKey
            guard index >= 0, index < slices.count else { return }
            regionStart = slices[index]
            regionEnd = index + 1 < slices.count ? slices[index + 1] : p.endFrame
            base = 0
            oneShot = !p.sliceGate
            if let settings = runtime?.slicePads, index < settings.count { sliceSound = settings[index] }
            // REVERSE SLICE (per slice) and the global REVERSE flip each other.
            if let r = runtime?.sliceReversed, index < r.count, r[index] { reverse.toggle() }
        }
        startVoice(note: note, velocity: velocity, regionStart: regionStart, regionEnd: regionEnd, base: base,
                   oneShot: oneShot, reverse: reverse, deck: false, buffer: buffer, slice: sliceSound)
    }

    private func startVoice(note: Int, velocity: Double, regionStart: Int, regionEnd rawEnd: Int, base: Double,
                            oneShot: Bool, reverse: Bool, deck: Bool, buffer: ClipBuffer,
                            pad: QSPadPlay? = nil, slice: QSSlicePadSettings? = nil) {
        let p = params
        let regionEnd = min(rawEnd, buffer.frames)
        guard regionEnd - regionStart > 1 else { return }

        // Voice limit: the oldest sounding voices fade out quickly to make room.
        var sounding = 0
        for i in 0..<voiceCount where voices[i].active && voices[i].kill == 0 { sounding += 1 }
        while sounding >= max(p.voices, 1) {
            var oldest = -1
            var oldestAge = UInt64.max
            for i in 0..<voiceCount where voices[i].active && voices[i].kill == 0 && voices[i].age < oldestAge {
                oldest = i; oldestAge = voices[i].age
            }
            guard oldest >= 0 else { break }
            let fade = max(Int(sampleRate * 0.004), 1)
            voices[oldest].kill = fade; voices[oldest].killLength = fade
            sounding -= 1
        }
        // A free slot, or (all busy) the oldest one outright.
        var slot = -1
        for i in 0..<voiceCount where !voices[i].active { slot = i; break }
        if slot < 0 {
            var oldestAge = UInt64.max
            for i in 0..<voiceCount where voices[i].age < oldestAge { slot = i; oldestAge = voices[i].age }
        }
        guard slot >= 0 else { return }

        ageCounter &+= 1
        var v = QSVoice()
        v.active = true
        v.note = note
        v.velocity = velocity
        v.age = ageCounter
        v.gate = true
        v.oneShot = oneShot
        v.regionStart = regionStart
        v.regionEnd = regionEnd
        v.basePitch = p.keyTracking ? base : 0
        v.random = nextRandom()
        v.deck = deck
        v.fadeFrames = p.mode == .slice || deck ? p.sliceFadeFrames : 0
        if let pad { setPadSound(&v, pad, length: regionEnd - regionStart) }
        runtime?.freeze?.reset(slot)
        if let slice {
            v.basePitch += slice.pitch + slice.fine / 100
            v.timeMode = slice.time.mode
            v.timeSpeed = slice.time.speed
            v.grainFrames = slice.time.mode.grainFrames(rate: sampleRate, regionLength: regionEnd - regionStart)
        }
        // Glide from the last note played (not into or out of a Hot Cue: those play at the root).
        if !deck {
            let pitchNow = Double(note)
            if p.glide > 0, let last = lastNotePitch, p.keyTracking, p.mode != .slice { v.glide = last - pitchNow }
            lastNotePitch = pitchNow
        }
        // Sample Start modulation (velocity, random, key, mod wheel… at note-on only).
        let startShift = noteOnStartShift(p, voice: v)
        let length = Double(regionEnd - regionStart)
        if reverse {
            v.dir = -1
            v.pos = Double(regionEnd - 1) - max(0, startShift) * length
        } else {
            v.dir = 1
            v.pos = Double(regionStart) + max(0, startShift) * length
        }
        v.amp.gate(true)
        v.fenv.gate(true)
        // LFOs: key trigger restarts the phase.
        v.phase1 = p.lfo1.keyTrigger ? p.lfo1.phase / 360 : monoPhase1
        v.phase2 = p.lfo2.keyTrigger ? p.lfo2.phase / 360 : monoPhase2
        v.hold1 = nextRandom(); v.hold2 = nextRandom()
        if !p.lfo1.poly && p.lfo1.keyTrigger && !anyGate() { monoPhase1 = p.lfo1.phase / 360; monoTime = 0 }
        if !p.lfo2.poly && p.lfo2.keyTrigger && !anyGate() { monoPhase2 = p.lfo2.phase / 360; monoTime = 0 }
        voices[slot] = v
    }

    /// A Hot Cue pad's own sound on its voice: its pitch (whatever Key Tracking says), its
    /// attack / release, its filter's coefficients, and (Trigger) its release as the fade into
    /// its end, at most half the pad.
    private func setPadSound(_ v: inout QSVoice, _ pad: QSPadPlay, length: Int) {
        v.padSound = true
        v.basePitch = pad.pitch
        v.timeMode = pad.time.mode
        v.timeSpeed = pad.time.speed
        v.grainFrames = pad.time.mode.grainFrames(rate: sampleRate, regionLength: length)
        v.padEnv = QSEnvelope(attack: pad.attack, decay: 0.3, sustain: 1, release: pad.release)
        v.padSteps = QSEnvState.Steps(v.padEnv, 1 / sampleRate)
        if !pad.hold {
            v.fadeFrames = max(v.fadeFrames, min(Int(pad.release * sampleRate), length / 2))
        }
        let f = QSPadSettings.filter(pad.filter)
        v.padFilter = f.mode
        if f.mode != 0 {
            let g = tan(Double.pi * min(f.hz, sampleRate * 0.45) / sampleRate)
            let k = 1.4142
            v.pfA1 = 1 / (1 + g * (g + k)); v.pfA2 = g * v.pfA1; v.pfA3 = g * v.pfA2
        }
    }

    private func anyGate() -> Bool {
        for i in 0..<voiceCount where voices[i].active && voices[i].gate { return true }
        return false
    }

    private func noteOnStartShift(_ p: QSParams, voice v: QSVoice) -> Double {
        var shift = 0.0
        for mi in 0..<QSPatch.modSlots {
            let m = p.mod(mi)
            guard m.target == .sampleStart && m.source != .off else { continue }
            var s = 0.0
            switch m.source {
            case .velocity: s = v.velocity
            case .modWheel: s = modWheel
            case .aftertouch: s = aftertouch
            case .pitchBend: s = bend
            case .keyPosition: s = Double(v.note - 60) / 60
            case .random: s = v.random
            default: s = 0
            }
            shift += s * m.amount * via(m.via, velocity: v.velocity)
        }
        return min(max(shift, 0), 0.99)
    }

    private func noteOff(_ note: Int) {
        for i in 0..<voiceCount where voices[i].active && voices[i].note == note && voices[i].gate {
            if voices[i].oneShot { voices[i].gate = false; continue }
            if sustainPedal { voices[i].sustained = true } else { release(i) }
        }
    }

    private func release(_ i: Int) {
        voices[i].gate = false
        voices[i].sustained = false
        voices[i].amp.gate(false)
        voices[i].fenv.gate(false)
    }

    @inline(__always) private func via(_ v: QSVia, velocity: Double) -> Double {
        switch v {
        case .none: return 1
        case .modWheel: return modWheel
        case .velocity: return velocity
        case .aftertouch: return aftertouch
        }
    }

    // MARK: Voices

    @inline(__always) private func lfoValue(_ wave: QSWave, _ phase: Double, hold: Double) -> Double {
        switch wave {
        case .sine: return sin(2 * .pi * phase)
        case .triangle: return phase < 0.25 ? phase * 4 : (phase < 0.75 ? 2 - phase * 4 : phase * 4 - 4)
        case .sawUp: return phase * 2 - 1
        case .sawDown: return 1 - phase * 2
        case .square: return phase < 0.5 ? 1 : -1
        case .sampleHold, .noise: return hold
        }
    }

    @inline(__always) private func lfoRate(_ l: QSLFO) -> Double {
        guard l.sync else { return l.rateHz }
        let tempo = max(clock?.tempo ?? 120, 1)
        return tempo / 60 / QSDivision.beats(l.division)
    }

    /// The knobs' path over `from ..< to`, one entry per 16-frame stretch (`glideTrack[0]` where
    /// it starts), each a `ControlGlide` step on from the last toward the patch.
    private func planGlide(from: Int, to: Int) {
        let target = QSGlide(params)
        if snapGlide { glide = target; snapGlide = false }
        let interval = QuickSamplerEngine.controlInterval
        glideTrack[0] = glide
        var f = from, c = 0
        while f < to {
            let n = min(interval, to - f)
            let k = n == interval ? glideStep : 1 - exp(-Double(n) / (sampleRate * ControlGlide.seconds))
            glide.move(toward: target, k)
            if c + 1 < QuickSamplerEngine.glideCapacity { glideTrack[c + 1] = glide }
            f += n; c += 1
        }
    }

    private func renderVoices(_ block: StereoBlock, from: Int, to: Int) {
        guard to > from, let buffer = runtime?.buffer, buffer.frames > 1 else {
            if runtime?.buffer == nil { for i in 0..<voiceCount { voices[i].active = false } }
            snapGlide = true
            return
        }
        planGlide(from: from, to: to)
        let p = params
        let dt = 1 / sampleRate
        let L = buffer.left, R = buffer.right
        let last = buffer.frames - 1
        let interval = QuickSamplerEngine.controlInterval
        let r1 = lfoRate(p.lfo1), r2 = lfoRate(p.lfo2)
        // Envelope steps: fixed for the block (the patch and the rate don't change inside it).
        let ampSteps = QSEnvState.Steps(p.ampEnv, dt), filterSteps = QSEnvState.Steps(p.filterEnv, dt)

        let freeze = freezeStream(p)
        // Mono (shared) LFOs advance once for the whole span.
        let span = Double(to - from) * dt
        let mono1Start = monoPhase1, mono2Start = monoPhase2

        for vi in 0..<voiceCount where voices[vi].active {
            var v = voices[vi]
            var f = from
            while f < to && v.active {
                let chunkEnd = min(to, f + interval)
                // --- control rate: modulation, pitch, filter ---
                let t1 = p.lfo1.poly ? v.phase1 : (mono1Start + r1 * Double(f - from) * dt).truncatingRemainder(dividingBy: 1)
                let t2 = p.lfo2.poly ? v.phase2 : (mono2Start + r2 * Double(f - from) * dt).truncatingRemainder(dividingBy: 1)
                let time1 = p.lfo1.poly ? v.time : monoTime
                let time2 = p.lfo2.poly ? v.time : monoTime
                let fade1 = p.lfo1.fadeIn > 0 ? min(1, time1 / p.lfo1.fadeIn) : 1
                let fade2 = p.lfo2.fadeIn > 0 ? min(1, time2 / p.lfo2.fadeIn) : 1
                let lfo1 = p.lfo1.on ? lfoValue(p.lfo1.wave, t1, hold: p.lfo1.poly ? v.hold1 : monoHold1) * fade1 : 0
                let lfo2 = p.lfo2.on ? lfoValue(p.lfo2.wave, t2, hold: p.lfo2.poly ? v.hold2 : monoHold2) * fade2 : 0

                var sum = QSModSum()
                // The knobs as they glide (QSGlide): g0 where this stretch starts, g1 where it ends.
                let c = min((f - from) / interval, QuickSamplerEngine.glideCapacity - 2)
                let g0 = glideTrack[c], g1 = glideTrack[c + 1]
                if p.lfo1.on { sum.add(p.lfo1.target, lfo1 * g1.lfo1 * via(p.lfo1.via, velocity: v.velocity)) }
                if p.lfo2.on { sum.add(p.lfo2.target, lfo2 * g1.lfo2 * via(p.lfo2.via, velocity: v.velocity)) }
                for mi in 0..<QSPatch.modSlots {
                    let m = p.mod(mi)
                    guard m.source != .off && m.target != .none && m.target != .sampleStart else { continue }
                    var s = 0.0
                    switch m.source {
                    case .off: s = 0
                    case .lfo1: s = lfo1
                    case .lfo2: s = lfo2
                    case .filterEnv: s = v.fenv.level
                    case .ampEnv: s = v.amp.level
                    case .velocity: s = v.velocity
                    case .modWheel: s = modWheel
                    case .aftertouch: s = aftertouch
                    case .pitchBend: s = bend
                    case .keyPosition: s = Double(v.note - 60) / 60
                    case .random: s = v.random
                    }
                    sum.add(m.target, s * g1.mod(mi) * via(m.via, velocity: v.velocity))
                }
                let mPitch = sum.pitch, mCutoff = sum.cutoff, mRes = sum.resonance
                let mVol = sum.volume, mPan = sum.pan, mDrive = sum.drive

                // Pitch: key, tune, bend, pitch envelope, glide, modulation.
                // (No depth: the envelope adds 0 whatever it is, so it isn't worked out.)
                let envT = p.pitchEnvTime > 0 && p.pitchEnvDepth != 0 ? exp(-v.time / max(p.pitchEnvTime / 4.6, 0.0001)) : 0
                let semis = v.basePitch + p.coarse + p.fine / 100 - p.rootCents / 100 + bend * p.bendRange
                    + p.pitchEnvDepth * envT + v.glide + mPitch * 12
                if semis != v.lastSemis { v.lastSemis = semis; v.increment = pow(2, semis / 12) }
                if p.glide > 0, v.glide != 0 {
                    let k = 1 - exp(-Double(chunkEnd - f) * dt / max(p.glide / 4.6, 0.0001))
                    v.glide -= v.glide * k
                    if abs(v.glide) < 0.001 { v.glide = 0 }
                }
                // Filter.
                if p.filterOn {
                    let key = g1.keyTrack * Double(v.note - 60) / 12
                    let env = g1.envDepth * 6 * v.fenv.level
                    v.cutoffHz = min(max(exp2(g1.cutoffOctaves + key + env + mCutoff * 4), 20), sampleRate * 0.45)
                    v.resonance = min(max(g1.resonance + mRes, 0), 1)
                    v.drive = min(max(g1.drive + mDrive, 0), 1)
                }
                v.volumeMod = min(max(1 + mVol, 0), 2)
                v.panMod = mPan

                // --- audio rate ---
                let k = 2 - 1.96 * v.resonance
                let warp = Double.pi * v.cutoffHz / sampleRate
                if warp != v.lastWarp { v.lastWarp = warp; v.lastG = tan(warp) }
                let g = v.lastG
                let a1 = 1 / (1 + g * (g + k)), a2 = g * a1, a3 = g * a2
                let k2 = 1.4142
                let b1 = 1 / (1 + g * (g + k2)), b2 = g * b1, b3 = g * b2
                // Level and pan ramp sample by sample across the stretch (no steps, no clicks).
                // VELOCITY sets how much of the level the strike controls, straight in velocity:
                // at 25 % a velocity-0 note plays at 75 % and 127 at 100 % (QSPatch.velocityLevel).
                let level0 = Float(QSPatch.velocityLevel(v.velocity, sensitivity: g0.velocity) * g0.gain)
                let level1 = Float(QSPatch.velocityLevel(v.velocity, sensitivity: g1.velocity) * g1.gain)
                let angle0 = (min(max(g0.pan + v.panMod, -1), 1) + 1) * .pi / 4
                let angle1 = (min(max(g1.pan + v.panMod, -1), 1) + 1) * .pi / 4
                var (gl, gr) = panLaw(angle0, &v)
                var level = level0
                let steps = Float(1) / Float(chunkEnd - f)
                let (gl1, gr1) = panLaw(angle1, &v)
                let dl = (gl1 - gl) * steps, dr = (gr1 - gr) * steps
                let dLevel = (level1 - level0) * steps
                var ampEnv = p.ampEnv, filterEnv = p.filterEnv
                ampEnv.sustain = g1.ampSustain; filterEnv.sustain = g1.filterSustain
                // A Hot Cue pad plays on its own attack / release.
                let voiceSteps = v.padSound ? v.padSteps : ampSteps
                if v.padSound { ampEnv = v.padEnv }
                let driveGain = 1 + v.drive * 8
                let driveNorm = v.drive > 0 ? 1 / tanh(driveGain) : 1
                // Region fades (start / end markers): which apply is fixed for the stretch.
                // Slices and Hot Cues only declick their ends.
                let short = p.mode == .slice || v.deck
                let fin = short ? 0 : p.fadeInFrames
                let fout = short ? v.fadeFrames : p.fadeOutFrames
                let fadesOut = fout > 0 && (p.loop == .off || short || p.mode == .oneShot)
                // Freeze (QSFreeze): from LOOP START the voice melts into its frozen stream,
                // which is all it plays from LOOP END on, for as long as it sounds.
                let frozen = v.deck ? nil : freeze

                var i = f
                while i < chunkEnd {
                    // Envelopes.
                    let a = v.amp.next(ampEnv, dt, voiceSteps)
                    _ = v.fenv.next(filterEnv, dt, filterSteps)
                    gl += dl; gr += dr; level += dLevel
                    if v.amp.stage == 0 && !v.gate && !v.oneShot { v.active = false; break }

                    // Read the sample (4-point Hermite).
                    let pos = v.pos
                    var sl: Float = 0, sr: Float = 0
                    var melt: Float = 0               // share of the frozen stream (Freeze)
                    var still: (Float, Float) = (0, 0)
                    if let frozen {
                        let t = frozen.print.travel(pos)
                        let from = Double(frozen.print.meltStart), at = Double(frozen.print.point)
                        if t >= from {
                            still = frozen.read(vi, at: t)
                            melt = t >= at ? 1 : Float((t - from) / (at - from))
                        }
                    }
                    if melt >= 1 {
                        sl = still.0; sr = still.1
                    } else if v.grainFrames > 0 && abs(v.increment - v.timeSpeed) > 0.0001 {
                        let phaseA = v.grainPhase
                        let phaseB = phaseA < 0.5 ? phaseA + 0.5 : phaseA - 0.5
                        let drift = (v.increment - v.timeSpeed) * Double(v.grainFrames) * v.dir
                        let a = pos + drift * (phaseA - 0.5)
                        let b = pos + drift * (phaseB - 0.5)
                        let lo = v.regionStart, hi = min(v.regionEnd - 1, last)
                        let weight = grainWindow[min(Int(phaseA * Double(Self.grainWindowSize)), Self.grainWindowSize - 1)]
                        sl = grainRead(L, a, lo: lo, hi: hi) * weight + grainRead(L, b, lo: lo, hi: hi) * (1 - weight)
                        sr = grainRead(R, a, lo: lo, hi: hi) * weight + grainRead(R, b, lo: lo, hi: hi) * (1 - weight)
                        v.grainPhase += 1 / Double(v.grainFrames)
                        if v.grainPhase >= 1 { v.grainPhase -= 1 }
                    } else {
                        let i0 = Int(pos)
                        let frac = Float(pos - Double(i0))
                        let xm = clampIndex(i0 - 1, last), x0 = clampIndex(i0, last), x1 = clampIndex(i0 + 1, last), x2 = clampIndex(i0 + 2, last)
                        sl = QSHermite.at(L[xm], L[x0], L[x1], L[x2], frac)
                        sr = QSHermite.at(R[xm], R[x0], R[x1], R[x2], frac)
                    }
                    if melt > 0 && melt < 1 {
                        let a = p.equalPowerCrossfade ? sqrtf(1 - melt) : 1 - melt
                        let b = p.equalPowerCrossfade ? sqrtf(melt) : melt
                        sl = sl * a + still.0 * b
                        sr = sr * a + still.1 * b
                    }

                    // Forward-loop crossfade: blend in the audio one loop earlier near the loop end.
                    if p.loop == .forward && p.loopCrossfadeFrames > 0 && v.dir > 0 {
                        let xfStart = Double(p.loopEndFrame - p.loopCrossfadeFrames)
                        if pos >= xfStart && pos < Double(p.loopEndFrame) {
                            let t = Float((pos - xfStart) / Double(p.loopCrossfadeFrames))
                            let back = pos - Double(p.loopEndFrame - p.loopStartFrame)
                            let j = Int(back), jf = Float(back - Double(j))
                            let j0 = clampIndex(j - 1, last), j1 = clampIndex(j, last), j2 = clampIndex(j + 1, last), j3 = clampIndex(j + 2, last)
                            let bl = QSHermite.at(L[j0], L[j1], L[j2], L[j3], jf)
                            let br = QSHermite.at(R[j0], R[j1], R[j2], R[j3], jf)
                            let a = p.equalPowerCrossfade ? sqrtf(max(0, 1 - t)) : 1 - t
                            let b = p.equalPowerCrossfade ? sqrtf(max(0, t)) : t
                            sl = sl * a + bl * b
                            sr = sr * a + br * b
                        }
                    }

                    // Region fades (start / end markers), measured along the playing direction.
                    var fade: Float = 1
                    if fin > 0 {
                        let fromStart = v.dir > 0 ? pos - Double(v.regionStart) : Double(v.regionEnd) - pos
                        if fromStart < Double(fin) { fade *= Float(max(0, fromStart) / Double(fin)) }
                    }
                    if fadesOut {
                        let toEnd = v.dir > 0 ? Double(v.regionEnd) - pos : pos - Double(v.regionStart)
                        if toEnd < Double(fout) { fade *= Float(max(0, toEnd) / Double(fout)) }
                    }

                    // Filter (TPT state-variable, 12 or 24 dB).
                    if p.filterOn {
                        if v.drive > 0 {
                            sl = Float(tanh(Double(sl) * driveGain) * driveNorm)
                            sr = Float(tanh(Double(sr) * driveGain) * driveNorm)
                        } else if p.filterType == .lp12Lush {
                            sl = Float(tanh(Double(sl))); sr = Float(tanh(Double(sr)))
                        }
                        sl = Float(svf(Double(sl), &v.filter.a1, &v.filter.a2, a1, a2, a3, k, p.filterType, first: true))
                        sr = Float(svf(Double(sr), &v.filter.b1, &v.filter.b2, a1, a2, a3, k, p.filterType, first: true))
                        if p.filterType == .lp24 || p.filterType == .hp24 {
                            sl = Float(svf(Double(sl), &v.filter.c1, &v.filter.c2, b1, b2, b3, k2, p.filterType, first: false))
                            sr = Float(svf(Double(sr), &v.filter.d1, &v.filter.d2, b1, b2, b3, k2, p.filterType, first: false))
                        }
                    }

                    // A Hot Cue pad's own filter (12 dB, after the sampler's).
                    if v.padFilter != 0 {
                        let x = Double(sl), y = Double(sr)
                        let l3 = x - v.pfL2, l1 = v.pfA1 * v.pfL1 + v.pfA2 * l3, l2 = v.pfL2 + v.pfA2 * v.pfL1 + v.pfA3 * l3
                        v.pfL1 = 2 * l1 - v.pfL1; v.pfL2 = 2 * l2 - v.pfL2
                        let r3 = y - v.pfR2, r1 = v.pfA1 * v.pfR1 + v.pfA2 * r3, r2 = v.pfR2 + v.pfA2 * v.pfR1 + v.pfA3 * r3
                        v.pfR1 = 2 * r1 - v.pfR1; v.pfR2 = 2 * r2 - v.pfR2
                        if v.padFilter == 1 { sl = Float(l2); sr = Float(r2) } else { sl = Float(x - 1.4142 * l1 - l2); sr = Float(y - 1.4142 * r1 - r2) }
                    }

                    var gain = Float(a * v.volumeMod) * level * fade
                    if v.kill > 0 {
                        gain *= Float(v.kill) / Float(max(v.killLength, 1))
                        v.kill -= 1
                        if v.kill == 0 { v.active = false }
                    }
                    block.left[i] += sl * gain * gl
                    block.right[i] += sr * gain * gr

                    // Advance and handle the region / loop ends.
                    v.pos += (v.timeMode == .tape ? v.increment * v.timeSpeed : v.timeSpeed) * v.dir
                    let held = frozen.map { $0.print.travel(v.pos) >= Double($0.print.meltStart) } ?? false
                    if !held && !advanceBounds(&v, p) { v.active = false; break }
                    v.time += dt
                    i += 1
                }
                // Poly LFOs advance per voice.
                let chunkSeconds = Double(chunkEnd - f) * dt
                if p.lfo1.poly {
                    let np = v.phase1 + r1 * chunkSeconds
                    if np >= 1 { v.hold1 = nextRandom() }
                    v.phase1 = np.truncatingRemainder(dividingBy: 1)
                    if p.lfo1.wave == .noise { v.hold1 = nextRandom() }
                }
                if p.lfo2.poly {
                    let np = v.phase2 + r2 * chunkSeconds
                    if np >= 1 { v.hold2 = nextRandom() }
                    v.phase2 = np.truncatingRemainder(dividingBy: 1)
                    if p.lfo2.wave == .noise { v.hold2 = nextRandom() }
                }
                f = chunkEnd
            }
            voices[vi] = v
        }

        // Mono LFOs.
        let np1 = monoPhase1 + r1 * span
        if np1 >= 1 || p.lfo1.wave == .noise { monoHold1 = nextRandom() }
        monoPhase1 = np1.truncatingRemainder(dividingBy: 1)
        let np2 = monoPhase2 + r2 * span
        if np2 >= 1 || p.lfo2.wave == .noise { monoHold2 = nextRandom() }
        monoPhase2 = np2.truncatingRemainder(dividingBy: 1)
        monoTime += span
    }

    /// The Freeze stream the voices play, when the loop is Freeze and the analysed loop is the
    /// one playing (a runtime made for the other direction waits for its replacement).
    @inline(__always) private func freezeStream(_ p: QSParams) -> QSFreezeVoices? {
        guard p.loop == .freeze, let f = runtime?.freeze, f.print.reverse == p.reverse,
              f.slots >= voiceCount else { return nil }
        return f
    }

    /// Wraps a voice at its loop points, or reports that it ran off its region (false).
    @inline(__always) private func advanceBounds(_ v: inout QSVoice, _ p: QSParams) -> Bool {
        let looping = p.loop.repeats && p.mode != .slice && p.mode != .oneShot && !v.deck
        if looping {
            let ls = Double(p.loopStartFrame), le = Double(p.loopEndFrame)
            let len = le - ls
            if v.dir > 0 && v.pos >= le {
                // Forward loop: back to the loop start. Alternate: turn round.
                if p.loop == .forward && !p.reverse { v.pos -= len } else { v.dir = -1; v.pos = 2 * le - v.pos }
            } else if v.dir < 0 && v.pos < ls {
                // Reverse playback's forward loop wraps to the loop end; Alternate turns round.
                if p.loop == .forward && p.reverse { v.pos += len } else { v.dir = 1; v.pos = 2 * ls - v.pos }
            }
        }
        if v.dir > 0 { return v.pos < Double(v.regionEnd - 1) }
        return v.pos >= Double(v.regionStart)
    }

    @inline(__always) private func clampIndex(_ x: Int, _ last: Int) -> Int { min(max(x, 0), last) }

    /// Hermite read confined to this cue/slice: a grain never leaks into its neighbour.
    @inline(__always) private func grainRead(_ source: UnsafeMutablePointer<Float>, _ position: Double,
                                             lo: Int, hi: Int) -> Float {
        let position = min(max(position, Double(lo)), Double(hi))
        let i = Int(position)
        let fraction = Float(position - Double(i))
        return QSHermite.at(source[min(max(i - 1, lo), hi)], source[i],
                       source[min(i + 1, hi)], source[min(i + 2, hi)], fraction)
    }

    /// Equal-power pan gains for `angle` (0 … π/2), kept on the voice while the angle holds.
    @inline(__always) private func panLaw(_ angle: Double, _ v: inout QSVoice) -> (Float, Float) {
        if angle != v.lastAngle { v.lastAngle = angle; v.lastPanL = Float(cos(angle) * 1.4142); v.lastPanR = Float(sin(angle) * 1.4142) }
        return (v.lastPanL, v.lastPanR)
    }

    /// One TPT state-variable filter step; the first stage gives the filter type's output.
    @inline(__always) private func svf(_ x: Double, _ s1: inout Double, _ s2: inout Double,
                                       _ a1: Double, _ a2: Double, _ a3: Double, _ k: Double,
                                       _ type: QSFilterType, first: Bool) -> Double {
        let v3 = x - s2
        let v1 = a1 * s1 + a2 * v3
        let v2 = s2 + a2 * s1 + a3 * v3
        s1 = 2 * v1 - s1
        s2 = 2 * v2 - s2
        if !s1.isFinite || !s2.isFinite { s1 = 0; s2 = 0; return 0 }
        let low = v2, band = v1, high = x - k * v1 - v2
        switch type {
        case .lp12Lush, .lp24: return low
        case .hp12, .hp24: return high
        case .bp12: return band
        case .notch: return low + high
        }
    }
}

// MARK: - Slicing (main thread / background)

enum QSSlicer {
    /// Slice starts (fractions of the file, first = `start`) for the patch's slice mode.
    static func slices(_ p: QSPatch, buffer: ClipBuffer, sampleRate: Double) -> [Double] {
        let frames = buffer.frames
        guard frames > 1 else { return [p.start] }
        let s = Int(p.start * Double(frames)), e = max(s + 1, Int(p.end * Double(frames)))
        var out: [Double] = []
        switch p.sliceMode {
        case .manual:
            return p.sliceStarts
        case .equal:
            let n = max(p.sliceCount, 2)
            for i in 0..<n { out.append(p.start + (p.end - p.start) * Double(i) / Double(n)) }
        case .beat:
            let tempo = p.originalTempo > 0 ? p.originalTempo : 120
            let step = QSDivision.beats(p.sliceDivision) * 60 / tempo * sampleRate
            var f = Double(s)
            while f < Double(e) && out.count < QSPatch.maxSlices { out.append(f / Double(frames)); f += max(step, 64) }
        case .transient:
            out = transients(buffer, from: s, to: e, sensitivity: p.sliceSensitivity, sampleRate: sampleRate).map { Double($0) / Double(frames) }
            if out.first.map({ $0 > p.start + 1e-6 }) ?? true { out.insert(p.start, at: 0) }
        }
        return Array(out.prefix(QSPatch.maxSlices))
    }

    /// Onsets: a fast / slow energy-envelope ratio crossing a threshold the sensitivity sets,
    /// at least 50 ms apart, each moved back to the quiet just before the hit.
    static func transients(_ b: ClipBuffer, from s: Int, to e: Int, sensitivity: Double, sampleRate: Double) -> [Int] {
        let hop = 256
        guard e - s > hop * 4 else { return [s] }
        var env: [Float] = []
        env.reserveCapacity((e - s) / hop + 1)
        var i = s
        while i < e {
            var sum: Float = 0
            let end = min(i + hop, e)
            for k in i..<end { let x = (b.left[k] + b.right[k]) * 0.5; sum += x * x }
            env.append((sum / Float(max(end - i, 1))).squareRoot())
            i = end
        }
        // Threshold: high sensitivity = small rises count.
        let ratio = Float(4.0 - 3.2 * min(max(sensitivity, 0), 100) / 100)      // 4.0 … 0.8 (+1)
        let floor: Float = (env.max() ?? 0) * Float(0.02 + 0.10 * (1 - sensitivity / 100))
        let minGap = max(1, Int(0.05 * sampleRate) / hop)
        var onsets: [Int] = [s]
        var slow: Float = env.first ?? 0
        var lastOnset = -minGap
        for (j, x) in env.enumerated() {
            if j > 0, x > floor, x > slow * (1 + ratio), j - lastOnset >= minGap {
                // Back up to where the rise starts.
                var k = j
                while k > 0 && env[k - 1] < env[k] && env[k - 1] > floor * 0.5 && j - k < 4 { k -= 1 }
                let frame = s + k * hop
                if frame > onsets.last! + hop { onsets.append(frame) }
                lastOnset = j
            }
            slow = slow * 0.85 + x * 0.15
            if onsets.count >= QSPatch.maxSlices { break }
        }
        return onsets
    }

    /// The nearest zero crossing to `frame` (within 10 ms), for marker snapping.
    static func zeroCrossing(near frame: Int, in b: ClipBuffer, sampleRate: Double) -> Int {
        let reach = Int(sampleRate * 0.01)
        let n = b.frames
        guard n > 2 else { return frame }
        @inline(__always) func mono(_ i: Int) -> Float { (b.left[i] + b.right[i]) * 0.5 }
        for d in 0...reach {
            for c in [frame - d, frame + d] where c > 0 && c < n {
                let a = mono(c - 1), z = mono(c)
                if (a <= 0 && z > 0) || (a >= 0 && z < 0) || z == 0 { return c }
            }
        }
        return frame
    }
}

extension QSAuto {
    /// Sets one knob in a patch (the inverse of `value(in:)`).
    func set(_ v: Double, in p: inout QSPatch) {
        func mod(_ i: Int) { if p.mods.indices.contains(i) { p.mods[i].amount = v } }
        switch self {
        case .start: p.start = v
        case .end: p.end = v
        case .rootCents: p.rootCents = v
        case .loopCrossfade: p.loopCrossfade = v
        case .coarse: p.coarse = v
        case .fine: p.fine = v
        case .glide: p.glide = v
        case .pitchEnvDepth: p.pitchEnvDepth = v
        case .pitchEnvTime: p.pitchEnvTime = v
        case .filterOn: p.filterOn = v >= 0.5
        case .cutoff: p.cutoff = v
        case .resonance: p.resonance = v
        case .drive: p.drive = v
        case .filterKeyTracking: p.filterKeyTracking = v
        case .filterEnvDepth: p.filterEnvDepth = v
        case .filterAttack: p.filterEnv.attack = v
        case .filterDecay: p.filterEnv.decay = v
        case .filterSustain: p.filterEnv.sustain = v
        case .filterRelease: p.filterEnv.release = v
        case .volume: p.volume = v
        case .pan: p.pan = v
        case .velocitySensitivity: p.velocitySensitivity = v
        case .ampAttack: p.ampEnv.attack = v
        case .ampDecay: p.ampEnv.decay = v
        case .ampSustain: p.ampEnv.sustain = v
        case .ampRelease: p.ampEnv.release = v
        case .lfo1Rate: p.lfo1.rateHz = v
        case .lfo1Amount: p.lfo1.amount = v
        case .lfo2Rate: p.lfo2.rateHz = v
        case .lfo2Amount: p.lfo2.amount = v
        case .mod1Amount: mod(0)
        case .mod2Amount: mod(1)
        case .mod3Amount: mod(2)
        case .mod4Amount: mod(3)
        }
    }
}

// MARK: - Hot Cues (pure rules, R QS HOT CUES)
//
// Sixteen pads, each a point in the sample. A set pad plays from its point to the next cue in
// sample order (or the end marker for the last cue), unless its end was set by hand. The next
// pad (or LIVE) cuts it, so tapping pads jumps around the sample. Pad n plays on key
// `cueStartKey + n` (C6 up by default, above
// the slices' keys), so pads record as notes and a clip plays them back; an empty pad's key plays
// as any other key. LIVE plays the whole sample from the start marker; while anything plays, an
// empty pad drops its cue where the playhead is, without stopping the sound, and the same point
// becomes a slice marker (Slice Mode goes to Manual so slicing again never wipes it).

enum QSHotCues {
    static let count = 16
    static let empty = -1.0
    static let none = [Double](repeating: empty, count: count)
    /// C6 (NoteName: 48 = C3).
    static let defaultStartKey = 84
    /// The face's "pad" for the LIVE pass (`QuickSamplerInstance.deckPad`).
    static let livePad = -1

    static func isSet(_ cue: Double) -> Bool { cue >= 0 }

    /// Always `count` entries; anything not a point in the file is an empty pad.
    static func sanitized(_ cues: [Double]) -> [Double] {
        (0..<count).map { i in
            guard i < cues.count, cues[i].isFinite, cues[i] >= 0, cues[i] < 1 else { return empty }
            return cues[i]
        }
    }

    /// The pad a note plays, if it is one of the pads' keys.
    static func pad(forNote note: Int, startKey: Int) -> Int? {
        let i = note - startKey
        return i >= 0 && i < count ? i : nil
    }

    /// Each pad's frame in a buffer of `frames` (-1 = empty), kept inside the start / end markers.
    static func frames(_ cues: [Double], frames n: Int, start: Double, end: Double) -> [Int] {
        guard n > 2 else { return Array(repeating: -1, count: count) }
        let lo = Int((min(max(start, 0), 1) * Double(n)).rounded())
        let hi = max(lo, Int((min(max(end, 0), 1) * Double(n)).rounded()) - 2)
        return sanitized(cues).map { c in
            guard isSet(c) else { return -1 }
            return min(max(Int((c * Double(n)).rounded()), lo), hi)
        }
    }

    /// Drops pad `pad`'s cue at `fraction` (snapped by the caller) and a slice marker on the same
    /// point. False when the pad is already set or the point is outside the start / end markers.
    @discardableResult
    static func drop(_ p: inout QSPatch, pad: Int, at fraction: Double) -> Bool {
        guard pad >= 0, pad < count, fraction.isFinite, fraction >= p.start, fraction < p.end else { return false }
        p.hotCues = sanitized(p.hotCues)
        guard !isSet(p.hotCues[pad]) else { return false }
        p.hotCues[pad] = fraction
        if fraction > p.start + 1e-6, p.slices.count < QSPatch.maxSlices,
           !p.slices.contains(where: { abs($0 - fraction) < 0.001 }) {
            p.slices.append(fraction)
            p.slices.sort()
            p.sliceMode = .manual
        }
        return true
    }

    /// Empties pad `pad` and puts its settings back (its slice marker stays).
    static func clear(_ p: inout QSPatch, pad: Int) {
        p.hotCues = sanitized(p.hotCues)
        guard pad >= 0, pad < count else { return }
        p.hotCues[pad] = empty
        if p.cuePads.indices.contains(pad) { p.cuePads[pad] = QSPadSettings() }
    }

    /// Every pad empty, every pad's settings back to new.
    static func clearAll(_ p: inout QSPatch) {
        p.hotCues = none
        p.cuePads = QSPadSettings.none
    }

    /// A pad's two markers: where it plays from, and where it stops.
    enum Edge: Equatable { case start, end }

    /// Where set pad `pad` stops: its explicit end takes priority. An unset end follows the
    /// nearest later cue in sample order, falling back to the sample's end marker. This is
    /// derived rather than saved, so adding, moving or clearing a cue updates neighboring pads.
    /// nil for an empty pad.
    static func end(of p: QSPatch, pad: Int) -> Double? {
        guard p.hotCues.indices.contains(pad), isSet(p.hotCues[pad]) else { return nil }
        let own = p.cuePads.indices.contains(pad) ? p.cuePads[pad].end : empty
        if isSet(own) { return min(own, p.end) }
        let start = max(p.hotCues[pad], p.start)
        var stop = p.end
        for cue in p.hotCues where cue.isFinite && cue > start && cue < stop { stop = cue }
        return stop
    }

    /// Moves one of set pad `pad`'s markers to `fraction`: the start stays inside the start / end
    /// markers and short of the pad's end, the end after its start and inside the end marker.
    /// False when the pad is empty or nothing moved.
    @discardableResult
    static func move(_ p: inout QSPatch, pad: Int, edge: Edge, to fraction: Double) -> Bool {
        guard fraction.isFinite, let stop = end(of: p, pad: pad) else { return false }
        p.cuePads = QSPadSettings.sanitized(p.cuePads, cues: p.hotCues)
        let gap = QSPadSettings.shortest
        switch edge {
        case .start:
            let to = min(max(fraction, p.start), stop - gap)
            guard to != p.hotCues[pad], to >= p.start else { return false }
            p.hotCues[pad] = to
        case .end:
            let to = min(max(fraction, p.hotCues[pad] + gap), p.end)
            guard to != p.cuePads[pad].end, to > p.hotCues[pad] else { return false }
            p.cuePads[pad].end = to
        }
        return true
    }

    /// Where an arrow-key nudge of `steps` (± whole steps of `step`, a fraction) takes a pad's
    /// marker from `from`: `snap` (zero crossings) is used only when it still moves the marker the
    /// way the arrow points, so Snap never holds a marker on the crossing it already sits on.
    static func nudged(from: Double, steps: Int, step: Double, snap: (Double) -> Double) -> Double {
        let raw = from + Double(steps) * max(step, 1e-9)
        let snapped = snap(raw)
        return (snapped - from) * Double(steps) > 0 ? snapped : raw
    }

    /// Each pad as the voices play it: frames in a buffer of `n` (start -1 = empty; end -1 = the
    /// end marker for the final cue, read when the pad plays so automation can move it), its pitch,
    /// filter, attack, release and Trigger / Hold.
    static func plays(_ p: QSPatch, frames n: Int) -> [QSPadPlay] {
        let starts = frames(p.hotCues, frames: n, start: p.start, end: p.end)
        let settings = QSPadSettings.sanitized(p.cuePads, cues: p.hotCues)
        let hi = Int((min(max(p.end, 0), 1) * Double(n)).rounded())
        return (0..<count).map { i in
            let s = settings[i]
            var play = QSPadPlay()
            play.start = starts[i]
            if starts[i] >= 0, let stop = end(of: p, pad: i), isSet(s.end) || stop < p.end {
                play.end = min(max(Int((stop * Double(n)).rounded()), starts[i] + 2), max(hi, starts[i] + 2))
            }
            play.pitch = s.pitch + s.fine / 100
            play.time = s.time
            play.filter = s.filter
            play.attack = s.attack
            play.release = s.release
            play.hold = s.hold
            return play
        }
    }

    /// Where the playhead is now: the newest sounding voice, run on from its block. nil when
    /// nothing sounds (no block written within `QSPlayheadLines.stale`).
    static func playhead(_ heads: [QSPlayheads.Head], stamp: Double, blockSeconds: Double, now: Double) -> Double? {
        guard let newest = heads.first, QSPlayheadLines.live(count: heads.count, stamp: stamp, now: now) else { return nil }
        return newest.at(now - stamp, limit: blockSeconds * 2)
    }
}

/// How one pad advances through its source while pitching the grains independently.
/// Tape retains the sampler's original linked pitch/speed behavior.
enum QSTimeMode: String, Codable, CaseIterable {
    case auto, drums, tonal, texture, tape

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .drums: return "Drums · short grains"
        case .tonal: return "Tonal · medium grains"
        case .texture: return "Texture · long grains"
        case .tape: return "Tape · pitch follows speed"
        }
    }

    /// 0 for Tape. Short grains keep transients sharper; long grains smooth sustained sound.
    func grainFrames(rate: Double, regionLength: Int) -> Int {
        let seconds: Double
        switch self {
        case .auto: seconds = Double(regionLength) / rate < 0.25 ? 0.018 : 0.05
        case .drums: seconds = 0.018
        case .tonal: seconds = 0.05
        case .texture: seconds = 0.09
        case .tape: return 0
        }
        return max(8, min(Int(rate * seconds), max(8, regionLength / 2)))
    }
}

struct QSTimeSettings: Codable, Equatable {
    var mode: QSTimeMode = .auto
    /// Fraction of normal duration's inverse, 0.25× … 4×.
    var speed: Double = 1

    mutating func sanitize() { speed = speed.isFinite ? min(max(speed, 0.25), 4) : 1 }
}

struct QSSlicePadSettings: Codable, Equatable {
    var start: Double
    var pitch: Double = 0
    var fine: Double = 0
    var time = QSTimeSettings()

    mutating func sanitize() {
        pitch = pitch.isFinite ? min(max(pitch.rounded(), -24), 24) : 0
        fine = fine.isFinite ? min(max(fine, -50), 50) : 0
        time.sanitize()
    }
}

/// One Hot Cue pad's own settings beside its cue (`QSPatch.cuePads`): where it ends, its name
/// and colour, and how it sounds. Pitch, filter, attack and release are the pad's own, on top of
/// the sampler's PITCH and FILTER; attack and release replace the AMP envelope for the pad.
struct QSPadSettings: Codable, Equatable {
    /// Where the pad stops (a fraction of the file), or `QSHotCues.empty`: at the next cue,
    /// falling back to the end marker for the final cue.
    var end: Double = QSHotCues.empty
    /// Shown on the pad and its flag; empty: the pad's key.
    var name = ""
    /// A track colour's saved name ("blue", "spectrum-12"); empty: the face's own colour.
    var color = ""
    var pitch: Double = 0           // semitones -24 … 24, whole
    var fine: Double = 0            // cents -50 … 50
    var time = QSTimeSettings()
    /// One knob: below 0 a low-pass closing from 20 kHz to 80 Hz, above 0 a high-pass opening
    /// from 20 Hz to 8 kHz, 0 (the middle) off.
    var filter: Double = 0
    var attack: Double = 0.0005     // seconds 0.0001 … 2 (as the AMP envelope's: 0.5 ms is a clean start)
    var release: Double = 0.02      // seconds 0.001 … 5
    /// Hold: plays while the pad (or its key) is held and releases on the lift. Off (Trigger):
    /// plays through to its end; the release fades its end in.
    var hold = false

    static let none = [QSPadSettings](repeating: QSPadSettings(), count: QSHotCues.count)
    /// The least a pad can be long (a fraction of the file), as the start / end markers.
    static let shortest = 0.0005
    static let longestName = 24
    /// FILTER's dead middle: closer to 0 than this, no filter.
    static let filterOff = 0.01

    init() {}

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func d<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let v = try? c.decode(T.self, forKey: key) { value = v } }
        d(.end, &end); d(.name, &name); d(.color, &color); d(.pitch, &pitch); d(.fine, &fine); d(.time, &time)
        d(.filter, &filter); d(.attack, &attack); d(.release, &release); d(.hold, &hold)
    }

    /// Always `QSHotCues.count` pads, every value in range; an end not after its pad's cue (or on
    /// an empty pad) goes back to the end marker.
    static func sanitized(_ pads: [QSPadSettings], cues: [Double]) -> [QSPadSettings] {
        func c(_ v: Double, _ lo: Double, _ hi: Double, _ d: Double) -> Double { v.isFinite ? min(max(v, lo), hi) : d }
        let cues = QSHotCues.sanitized(cues)
        return (0..<QSHotCues.count).map { i in
            var s = i < pads.count ? pads[i] : QSPadSettings()
            let cue = cues[i]
            if !(s.end.isFinite && QSHotCues.isSet(cue) && s.end >= cue + shortest * 0.5 && s.end <= 1) { s.end = QSHotCues.empty }
            s.name = String(s.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(longestName))
            s.pitch = c(s.pitch, -24, 24, 0).rounded()
            s.fine = c(s.fine, -50, 50, 0)
            s.time.sanitize()
            s.filter = c(s.filter, -1, 1, 0)
            s.attack = c(s.attack, 0.0001, 2, 0.0005)
            s.release = c(s.release, 0.001, 5, 0.02)
            return s
        }
    }

    /// FILTER as the voice runs it: 0 off, 1 low-pass, 2 high-pass, and the cutoff in Hz.
    static func filter(_ amount: Double) -> (mode: Int, hz: Double) {
        let a = amount.isFinite ? min(max(amount, -1), 1) : 0
        if a <= -filterOff { return (1, 20_000 * pow(80.0 / 20_000, -a)) }
        if a >= filterOff { return (2, 20 * pow(8_000.0 / 20, a)) }
        return (0, 20_000)
    }
}

/// A Hot Cue pad as the audio thread plays it (`QSRuntime.pads`, from `QSHotCues.plays`).
struct QSPadPlay: Equatable {
    var start = -1                  // frame; -1: an empty pad
    var end = -1                    // frame; -1: the end marker (final cue without a manual end)
    var pitch = 0.0                 // semitones
    var time = QSTimeSettings()
    var filter = 0.0
    var attack = 0.0005
    var release = 0.02
    var hold = false
}

/// Events the face hands the engine straight (`QuickSamplerEngine.direct`), as one word each.
enum QSDirect: Equatable {
    case note(Int, Double, Bool)        // note, velocity 0 … 1, on
    case liveStart
    case deckStop

    static let capacity = 32

    static func noteEvent(_ note: Int, velocity: Int, on: Bool) -> Int {
        min(max(note, 0), 127) | (min(max(velocity, 0), 127) << 8) | ((on ? 1 : 0) << 16)
    }
    static let live = 1 << 20
    static let stop = 2 << 20

    static func decode(_ e: Int) -> QSDirect {
        if e == live { return .liveStart }
        if e == stop { return .deckStop }
        return .note(e & 0x7F, Double((e >> 8) & 0x7F) / 127, (e >> 16) & 1 == 1)
    }
}

// MARK: - Slices to MIDI (Functions › Slices to MIDI Region, and the MIDI drag key)

/// One note per slice, in slice order, each where its slice starts in the sample and as long
/// as the slice: played back on the sampler's track, the notes play the sample through as it was
/// cut. With Follow Tempo the beats are the sample's own (its tempo, which the sampler follows);
/// otherwise the sample's seconds at the song's tempo.
enum QSSliceMIDI {
    struct Note: Equatable { var pitch: Int; var startBeats: Double; var lengthBeats: Double }

    static func notes(_ p: QSPatch, sampleSeconds: Double, songTempo: Double) -> [Note] {
        let starts = p.sliceStarts
        guard p.mode == .slice, !starts.isEmpty, sampleSeconds > 0 else { return [] }
        let tempo = p.followTempo && p.originalTempo > 0 ? p.originalTempo : max(songTempo, 1)
        let beatsPerFraction = sampleSeconds * tempo / 60
        let origin = starts[0]
        var out: [Note] = []
        for (i, s) in starts.enumerated() {
            let pitch = p.sliceStartKey + i
            guard (0...127).contains(pitch) else { break }
            let e = i + 1 < starts.count ? starts[i + 1] : p.end
            let start = (s - origin) * beatsPerFraction
            let length = max((e - s) * beatsPerFraction, 1.0 / 64)
            out.append(Note(pitch: pitch, startBeats: start, lengthBeats: length))
        }
        return out
    }

    /// A one-track standard MIDI file (format 0, 480 ticks a beat) holding `notes` at `tempo`,
    /// named `name`, for dragging out of the sampler.
    static func file(_ notes: [Note], tempo: Double, name: String) -> Data {
        let ppq = 480
        func vlq(_ v: Int) -> [UInt8] {
            var v = max(0, v), out: [UInt8] = [UInt8(v & 0x7F)]
            v >>= 7
            while v > 0 { out.insert(UInt8(v & 0x7F) | 0x80, at: 0); v >>= 7 }
            return out
        }
        func be(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8((v >> (8 * (n - 1 - $0))) & 0xFF) } }
        // (tick, order, bytes): note-offs sort before note-ons on the same tick.
        var events: [(Int, Int, [UInt8])] = []
        for n in notes {
            let on = Int((n.startBeats * Double(ppq)).rounded()), off = max(on + 1, Int(((n.startBeats + n.lengthBeats) * Double(ppq)).rounded()))
            events.append((on, 1, [0x90, UInt8(n.pitch), 100]))
            events.append((off, 0, [0x80, UInt8(n.pitch), 0]))
        }
        events.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        var track: [UInt8] = []
        let title = Array(name.utf8.prefix(120))
        track += [0x00, 0xFF, 0x03] + vlq(title.count) + title
        let micros = Int((60_000_000 / max(tempo, 1)).rounded())
        track += [0x00, 0xFF, 0x51, 0x03] + be(micros, 3)
        var last = 0
        for (tick, _, bytes) in events { track += vlq(tick - last) + bytes; last = tick }
        track += [0x00, 0xFF, 0x2F, 0x00]
        var data: [UInt8] = Array("MThd".utf8) + be(6, 4) + be(0, 2) + be(1, 2) + be(ppq, 2)
        data += Array("MTrk".utf8) + be(track.count, 4) + track
        return Data(data)
    }

    /// Trim Silence: the start and end markers moved in to the first and last sample louder than
    /// `thresholdDB` (nil when the sample never is).
    static func audibleRange(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, thresholdDB: Double = -60) -> (start: Double, end: Double)? {
        guard frames > 1 else { return nil }
        let t = Float(pow(10, thresholdDB / 20))
        var first = -1, last = -1
        for i in 0..<frames where max(abs(left[i]), abs(right[i])) > t { first = i; break }
        guard first >= 0 else { return nil }
        for i in stride(from: frames - 1, through: first, by: -1) where max(abs(left[i]), abs(right[i])) > t { last = i; break }
        return (Double(first) / Double(frames), min(1, Double(last + 1) / Double(frames)))
    }
}
