// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - KARATE SAMPLER: the parameter map
//
// KARATE SAMPLER is Danger Audio's stem sampler: load a song or a loop, it is split once into
// VOCALS, MELODY, BASS and DRUMS in the background (the on-device stem model, or the
// signal-processing splitter without it), its tempo and key are found, and it is chopped onto up
// to 32 pads. Each stem can be turned off or turned down at once while playing; KEY SHIFT moves
// the key and SYNC follows the song's tempo (both rendered in the background with the stretch
// engine, so playing costs no more than plain sample playback). PADS mode plays one pad per key
// from C3 up; KEYS mode plays one pad chromatically across the keyboard (C3 = as recorded).
//
// Pads come in 4 BANKS of 16 (pad 1 of bank 1 on C3, bank 2 from E4, bank 3 from G#5, bank 4
// from C7). Each bank plays one SOURCE: the whole sound (MIX) or one stem. A new sound is chopped
// onto bank 1 from the mix; once its stems are split, every bank is chopped from its own stem:
// bank 1 MELODY, bank 2 VOCALS, bank 3 BASS, bank 4 DRUMS (`stemBanks`). The typing keyboard
// plays the shown bank's 16 pads (Model/ChopKeys.swift).
//
// This list is the instrument's one parameter map (face, automation, undo, saving, presets,
// Learn MIDI). The 32 pads' cue and sound settings are parameters too (`chop.p<n>.start` …),
// saved and undone like any knob but not offered as automation lanes. The sample file is the
// state's only extra (`file`, `name`); the stems are files named after it (Engine/ChopAudio.swift)
// and the tempo / key found are worked out again from the sound, so neither is saved twice.
// DSP in Engine/Kit/ChopDSP.swift, auto-chop and the waveform colours in Engine/Kit/ChopSlicer.swift,
// the background jobs in Engine/ChopAudio.swift, the plug-in in Stock/Kit/ChopStock.swift,
// the face in UI/ChopFace.swift.

enum Chop {
    static let typeID = "danger.chop"
    /// 4 banks of 16 pads.
    static let bankSize = 16
    static let bankCount = 4
    static let padCount = bankSize * bankCount
    /// Extra stereo outputs (OUT 2 … OUT 5), each fed to an aux the face picks.
    static let auxOutputs = 4

    static let stemNames = ["VOCALS", "MELODY", "BASS", "DRUMS"]
    static let stemKeys = ["vocals", "melody", "bass", "drums"]
    static let modes = ["PADS", "KEYS"]
    /// TRIGGER plays the chop through; GATE plays while the key is held; LOOP repeats it while held.
    static let playModes = ["TRIGGER", "GATE", "LOOP"]
    static let speeds = ["½×", "1×", "2×"]
    static let sliceCounts = ["4", "8", "16", "32"]
    static let sliceLengths = ["1/16", "1/8", "1/4", "1/2", "1 BAR", "2 BARS"]
    static let outputs = ["MAIN", "OUT 2", "OUT 3", "OUT 4", "OUT 5"]
    static let filterResonance: Float = 0.18
    /// What a bank plays: the whole sound, or one stem (source n = stem n − 1).
    static let sources = ["MIX", "VOCALS", "MELODY", "BASS", "DRUMS"]
    /// The sources the banks get once the stems are split: 1 MELODY, 2 VOCALS, 3 BASS, 4 DRUMS.
    static let stemBanks = [2, 1, 3, 4]

    @inline(__always) static func bank(ofPad pad: Int) -> Int { min(max(pad / bankSize, 0), bankCount - 1) }
    /// The pads of bank `b` (0 … 3).
    static func pads(ofBank b: Int) -> Range<Int> {
        let k = min(max(b, 0), bankCount - 1)
        return (k * bankSize)..<((k + 1) * bankSize)
    }

    /// The note pad 1 (and KEYS mode's original pitch) sits on: C3, like every sampler.
    static var rootNote: Int { NoteName.sampleRoot }

    @inline(__always) static func speed(_ i: Int) -> Double { i <= 0 ? 0.5 : (i >= 2 ? 2 : 1) }
    @inline(__always) static func sliceCount(_ i: Int) -> Int { [4, 8, 16, 32][min(max(i, 0), 3)] }
    /// A slice length in quarter notes.
    @inline(__always) static func sliceBeats(_ i: Int) -> Double { [0.25, 0.5, 1, 2, 4, 8][min(max(i, 0), 5)] }

    // MARK: Pad parameters

    /// One pad's settings, in the order every pad repeats them.
    enum PadField: Int, CaseIterable {
        case start, end, level, filter, attack, release, reverse, pitch, output
        var key: String { ["start", "end", "level", "filter", "attack", "release", "reverse", "pitch", "out"][rawValue] }
    }

    static func padID(_ pad: Int, _ f: PadField) -> String { "chop.p\(pad + 1).\(f.key)" }

    static func padParams(_ pad: Int) -> [KitParam] {
        let n = pad + 1
        return [
            .knob(padID(pad, .start), "PAD \(n) START", 0, 1, 0, auto: false),
            .knob(padID(pad, .end), "PAD \(n) END", 0, 1, 0, auto: false),
            .knob(padID(pad, .level), "PAD \(n) LEVEL", -60, 12, 0, .decibels, auto: false),
            .knob(padID(pad, .filter), "PAD \(n) FILTER", -100, 100, 0, .percent, auto: false),
            .knob(padID(pad, .attack), "PAD \(n) ATTACK", 0.5, 2000, 0.5, .milliseconds, log: true, auto: false),
            .knob(padID(pad, .release), "PAD \(n) RELEASE", 2, 5000, 30, .milliseconds, log: true, auto: false),
            .toggle(padID(pad, .reverse), "PAD \(n) REVERSE", auto: false),
            .count(padID(pad, .pitch), "PAD \(n) PITCH", -24, 24, 0, auto: false),
            .steps(padID(pad, .output), "PAD \(n) OUTPUT", outputs, 0, auto: false),
        ]
    }

    // MARK: The list

    static let params: [KitParam] = {
        var p: [KitParam] = [
            .knob("chop.volume", "VOLUME", -40, 12, 0, .decibels),
            .count("chop.voices", "VOICES", 1, 32, 16),
            .knob("chop.velocity", "VELOCITY", 0, 100, 100, .percent),
            .knob("chop.bend", "BEND RANGE", 0, 24, 2),
            .steps("chop.mode", "MODE", modes, 0, auto: false),
            .count("chop.keysPad", "KEYS PAD", 1, padCount, 1, auto: false),
            .count("chop.bank", "BANK", 1, bankCount, 1, auto: false),
            .steps("chop.play", "PLAY", playModes, 0),
            .toggle("chop.choke", "CHOKE"),
            .toggle("chop.stems", "STEMS", on: true),
        ]
        for (k, name) in zip(stemKeys, stemNames) {
            p.append(.toggle("chop.\(k)On", name, on: true))
            p.append(.knob("chop.\(k)", "\(name) LEVEL", 0, 100, 100, .percent))
        }
        p += [
            .count("chop.key", "KEY SHIFT", -12, 12, 0, auto: false),
            .toggle("chop.sync", "SYNC", auto: false),
            .steps("chop.speed", "SPEED", speeds, 1, auto: false),
            .knob("chop.bpm", "ORIGINAL BPM", 0, 300, 0, auto: false),
            .count("chop.pad", "PAD", 1, padCount, 1, auto: false),
            .count("chop.find", "FIND", 2, bankSize, 16, auto: false),
            .steps("chop.slices", "SLICES", sliceCounts, 2, auto: false),
            .steps("chop.sliceLen", "SLICE LENGTH", sliceLengths, 2, auto: false),
        ]
        for b in 0..<bankCount {
            p.append(.steps("chop.b\(b + 1).source", "BANK \(b + 1) SOURCE", sources, 0, auto: false))
        }
        for pad in 0..<padCount { p += padParams(pad) }
        return p
    }()

    /// What a factory preset leaves alone: the chops, every pad's own settings, and how the sound
    /// is set up (the KEYS pad, the bank shown and what each bank plays, KEY SHIFT, SYNC, SPEED,
    /// ORIGINAL BPM, the selected pad, FIND, SLICES).
    static func keptByPresets(_ id: String) -> Bool {
        (id.hasPrefix("chop.p") && id.dropFirst(6).first?.isNumber == true)
            || (id.hasPrefix("chop.b") && id.hasSuffix(".source"))
            || ["chop.keysPad", "chop.bank", "chop.key", "chop.sync", "chop.speed", "chop.bpm", "chop.pad", "chop.find", "chop.slices", "chop.sliceLen"].contains(id)
    }

    static let ix = KitIndex(params)
    static let volume = ix["chop.volume"], voices = ix["chop.voices"], velocity = ix["chop.velocity"], bend = ix["chop.bend"]
    static let mode = ix["chop.mode"], keysPad = ix["chop.keysPad"], play = ix["chop.play"], choke = ix["chop.choke"]
    static let bankIndex = ix["chop.bank"]
    /// Each bank's SOURCE (0 MIX, 1 … 4 a stem).
    static let bankSource: [Int] = (1...bankCount).map { ix["chop.b\($0).source"] }
    static let stems = ix["chop.stems"]
    static let stemOn: [Int] = stemKeys.map { ix["chop.\($0)On"] }
    static let stemLevel: [Int] = stemKeys.map { ix["chop.\($0)"] }
    static let key = ix["chop.key"], sync = ix["chop.sync"], speedIndex = ix["chop.speed"], bpm = ix["chop.bpm"]
    static let selected = ix["chop.pad"], find = ix["chop.find"], slices = ix["chop.slices"], sliceLen = ix["chop.sliceLen"]
    /// The index of pad 0's START; pad `p` field `f` is at `padBase + p * fieldCount + f`.
    static let padBase = ix["chop.p1.start"]
    static let fieldCount = PadField.allCases.count

    @inline(__always) static func padIndex(_ pad: Int, _ f: PadField) -> Int { padBase + pad * fieldCount + f.rawValue }

    /// The bank shown (0 … 3).
    static func shownBank(_ values: [Double]) -> Int { min(max(Int(values[bankIndex].rounded()) - 1, 0), bankCount - 1) }

    /// The stem a bank plays (0 … 3), nil for the whole sound.
    static func stem(ofBank b: Int, _ values: [Double]) -> Int? {
        let s = Int(values[bankSource[min(max(b, 0), bankCount - 1)]].rounded())
        return s >= 1 && s <= stemKeys.count ? s - 1 : nil
    }

    /// A pad has a chop when its END is past its START.
    static func isSet(_ values: [Double], pad: Int) -> Bool {
        values[padIndex(pad, .end)] > values[padIndex(pad, .start)]
    }

    /// The bipolar FILTER as a filter: below 0 a low-pass sweeping down from 20 kHz to 80 Hz,
    /// above 0 a high-pass sweeping up from 20 Hz to 8 kHz, ±0.5 off. (mode 0 off, 1 low, 2 high; cutoff Hz)
    @inline(__always) static func filter(_ v: Double) -> (mode: Int, cutoff: Double) {
        if v < -0.5 { return (1, 20_000 * pow(80.0 / 20_000, min(-v, 100) / 100)) }
        if v > 0.5 { return (2, 20 * pow(8_000.0 / 20, min(v, 100) / 100)) }
        return (0, 20_000)
    }
}
