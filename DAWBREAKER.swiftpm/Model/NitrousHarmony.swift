// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
import Foundation

/// Nitrous' hardware layout is also the sole source of truth for touch labels and shortcuts.
enum NitrousHarmony {
    enum Quality: String, CaseIterable {
        case dim = "Dim", min = "Min", maj = "Maj", sus = "Sus"
        var intervals: [Int] {
            switch self {
            case .dim: return [0, 3, 6]
            case .min: return [0, 3, 7]
            case .maj: return [0, 4, 7]
            case .sus: return [0, 5, 7]
            }
        }
    }
    enum Extension: String, CaseIterable, Hashable {
        case sixth = "6", minorSeventh = "m7", majorSeventh = "M7", ninth = "9"
    }
    static let typeKeys = ["q", "w", "e", "r"]
    static let extensionKeys = ["a", "s", "d", "f"]
    // Number row: 5 is the degree below the tonic, 6 is the tonic, then 7 8 9 0 - +.
    static let rootKeys = ["5", "6", "7", "8", "9", "0", "-", "+"]
    static let tonicSlot = 1
    static let defaultSplitAt = rootKeys.count / 2

    /// A physical +/- key has the same displayed identity from every input path. The
    /// standard US-layout =/+ key plays + without needing Shift; a keypad + works too.
    static func keyInput(_ input: String) -> String { input == "=" ? "+" : input }
    static func takes(_ input: String) -> Bool {
        let input = keyInput(input)
        return typeKeys.contains(input) || extensionKeys.contains(input) || rootKeys.contains(input)
    }
    static func hardwareInput(usage: Int, input: String?) -> String? {
        let canonical = keyInput(usage == 87 ? "+" : (input ?? ""))
        return takes(canonical) ? canonical : nil
    }
    static func quality(_ input: String) -> Quality? {
        typeKeys.firstIndex(of: input).map { Quality.allCases[$0] }
    }
    static func ext(_ input: String) -> Extension? {
        extensionKeys.firstIndex(of: input).map { Extension.allCases[$0] }
    }

    /// Lock maps consecutive physical keys to consecutive scale degrees, with 6 always
    /// the tonic in the selected octave. With lock off, 6 is C and the keys are chromatic.
    static func rootPitch(slot: Int, octave: Int, tonic: Int, degrees: [Int], locked: Bool,
                          split: Bool = false, splitAt: Int = defaultSplitAt) -> Int? {
        guard rootKeys.indices.contains(slot) else { return nil }
        let scale = locked && !degrees.isEmpty ? degrees : Array(0..<12)
        let base = 12 * (octave + 1) + (locked ? tonic : 0)
        // Split shifts the register after the selected slot; octave leaves a continuous run.
        func pitch(_ slot: Int) -> Int {
            let i = slot - tonicSlot
            let degree = (i % scale.count + scale.count) % scale.count
            let register = (i - degree) / scale.count
            return base + scale[degree] + 12 * register
                - (split && slot >= splitAt ? 12 : 0)
        }
        // Move the whole root range into MIDI bounds rather than folding individual
        // keys at its ends; octave mode retains eight distinct ascending roots.
        let range = rootKeys.indices.map(pitch)
        var shift = 0
        while (range.min() ?? 0) + shift < 0 { shift += 12 }
        while (range.max() ?? 0) + shift > 127 { shift -= 12 }
        return pitch(slot) + shift
    }

    /// In Key mode every generated tone remains in the project scale, including pads.
    static func scalePitch(_ pitch: Int, tonic: Int, degrees: [Int], preferLower: Bool = false) -> Int {
        let scale = degrees.isEmpty ? [0, 2, 4, 5, 7, 9, 11] : degrees
        for distance in 0..<12 {
            let candidates = preferLower ? [pitch - distance, pitch + distance] : [pitch + distance, pitch - distance]
            for candidate in candidates {
                if scale.contains(((candidate - tonic) % 12 + 12) % 12) { return candidate }
            }
        }
        return pitch
    }

    static func chord(root: Int, quality: Quality?, extensions: Set<Extension>,
                      keyMode: Bool, tonic: Int, degrees: [Int], inversion: Int,
                      sus2: Bool = false) -> [Int] {
        let scale = degrees.isEmpty ? [0, 2, 4, 5, 7, 9, 11] : degrees
        let root = keyMode ? scalePitch(root, tonic: tonic, degrees: scale) : root
        let pc = ((root - tonic) % 12 + 12) % 12
        var tones: [Int]
        if let quality {
            tones = quality == .sus && sus2 ? [0, 2, 7] : quality.intervals
        } else if keyMode {
            if scale.count < 12, let index = scale.firstIndex(of: pc) {
                tones = [0, 2, 4].map { step in
                    let i = index + step
                    return scale[i % scale.count] + 12 * (i / scale.count) - scale[index]
                }
            } else {
                tones = Quality.maj.intervals
            }
        } else {
            return [root]
        }
        let diminished = tones == Quality.dim.intervals
        if extensions.contains(.sixth) { tones.append(9) }
        // Never stack competing minor and major sevenths into a semitone cluster.
        if extensions.contains(.majorSeventh) { tones.append(11) }
        else if extensions.contains(.minorSeventh) { tones.append(diminished ? 9 : 10) }
        if extensions.contains(.ninth) { tones.append(14) }
        var pitches = tones.map { root + $0 }
        if keyMode {
            var used = Set<Int>()
            pitches = tones.compactMap { tone in
                // Ties for thirds prefer the lower diatonic third; fifths and sevenths
                // prefer the higher neighbor. If two tones collapse, don't invent a new one.
                let pitch = scalePitch(root + tone, tonic: tonic, degrees: scale, preferLower: tone == 3 || tone == 4)
                let pc = ((pitch - tonic) % 12 + 12) % 12
                return used.insert(pc).inserted ? pitch : nil
            }
        }
        return voiced(pitches, inversion: inversion)
    }

    /// Independent bass: walk chord tones around the octave below the original root,
    /// not the inverted upper chord. Register is octave-folded only at MIDI limits.
    static func bass(root: Int, chord: [Int], voicing: Int) -> Int {
        let intervals = Array(Set(chord.map { (($0 - root) % 12 + 12) % 12 })).sorted()
        let tones = intervals.isEmpty ? [0] : intervals
        let step = min(12, max(-12, voicing))
        let degree = (step % tones.count + tones.count) % tones.count
        let octave = (step - degree) / tones.count
        var pitch = root - 12 + tones[degree] + octave * 12
        while pitch < 0 { pitch += 12 }
        while pitch > 127 { pitch -= 12 }
        return pitch
    }

    enum Articulation: String, CaseIterable {
        case chord = "Chord", strum = "Strum", slop = "Slop", harp = "Harp", arp = "Arp", pattern = "Pattern"

        func notes(_ chord: [Int], phase: Int) -> [Int] {
            guard chord.count > 1 else { return chord }
            switch self {
            case .chord: return chord
            case .strum: return Array(chord.prefix(min(chord.count, phase + 1)))
            case .slop:
                let order = chord.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
                    + chord.enumerated().filter { $0.offset % 2 != 0 }.map(\.element)
                return Array(order.prefix(min(chord.count, phase + 1)))
            case .harp:
                let span = 2 * (chord.count - 1)
                let position = phase % span
                let index = position < chord.count ? position : span - position
                let previous = (phase + span - 1) % span
                let priorIndex = previous < chord.count ? previous : span - previous
                return phase == 0 ? [chord[index]] : [chord[priorIndex], chord[index]]
            case .arp: return [chord[phase % chord.count]]
            case .pattern: return [0, 3, 6, 10, 12].contains(phase % 16) ? chord : []
            }
        }

        func needsTick(phase: Int, count: Int) -> Bool {
            guard count > 1 else { return false }
            switch self {
            case .chord: return false
            case .strum, .slop: return phase + 1 < count
            case .harp, .arp, .pattern: return true
            }
        }

        func interval(tempo: Double, phase: Int) -> Double {
            switch self {
            case .strum: return 0.024
            case .slop: return [0.013, 0.027, 0.019, 0.034][phase % 4]
            case .harp, .arp, .pattern: return 15 / min(300, max(20, tempo.isFinite ? tempo : 120))
            case .chord: return 0
            }
        }
    }

    static func voiced(_ base: [Int], inversion: Int) -> [Int] {
        var pitches = Array(Set(base)).sorted()
        guard pitches.count > 1 else {
            return pitches.map { pitch in
                var note = pitch
                while note < 0 { note += 12 }
                while note > 127 { note -= 12 }
                return note
            }
        }
        for _ in 0..<max(0, min(12, inversion)) {
            pitches.append(pitches.removeFirst() + 12); pitches.sort()
        }
        for _ in 0..<max(0, min(12, -inversion)) {
            pitches.insert(pitches.removeLast() - 12, at: 0); pitches.sort()
        }
        // Prefer moving the entire voicing back into the MIDI range, preserving intervals.
        while let high = pitches.last, high > 127 { pitches = pitches.map { $0 - 12 } }
        while let low = pitches.first, low < 0 { pitches = pitches.map { $0 + 12 } }
        return pitches
    }

    static func name(root: Int, pitches: [Int]) -> String {
        let names = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]
        let name = names[(root % 12 + 12) % 12]
        let tones = Set(pitches.map { (($0 - root) % 12 + 12) % 12 })
        guard tones.count > 1 else { return name }
        var symbol = ""
        if tones.contains(3) { symbol = tones.contains(6) && !tones.contains(7) ? "dim" : "m" }
        else if !tones.contains(4) { symbol = tones.contains(5) ? "sus4" : tones.contains(2) ? "sus2" : "" }
        else if tones.contains(8) && !tones.contains(7) { symbol = "aug" }
        if tones.contains(11) { symbol += "M7" }
        if tones.contains(10) { symbol += "7" }
        if tones.contains(9) { symbol += symbol == "dim" ? "7" : "6" }
        if tones.contains(2) && !symbol.contains("sus2") { symbol += "add9" }
        return name + symbol
    }
}

/// Each physical/touch source owns a frozen set of exact note pitches until release. A
/// shared pitch remains sounding until the last owner goes up, even after scale/voicing changes.
struct NitrousHeldState {
    var modifiers: [(id: String, input: String)] = []
    var roots: [String: (input: String, notes: [Int])] = [:]
    var pitchCounts: [Int: Int] = [:]
    var quality: NitrousHarmony.Quality? {
        modifiers.reversed().compactMap { NitrousHarmony.quality($0.input) }.first
    }
    var extensions: Set<NitrousHarmony.Extension> {
        Set(modifiers.compactMap { NitrousHarmony.ext($0.input) })
    }
    var activeInputs: Set<String> { Set(modifiers.map { $0.input } + roots.values.map { $0.input }) }
    func contains(_ id: String) -> Bool { roots[id] != nil || modifiers.contains { $0.id == id } }
    mutating func modifier(id: String, input: String) {
        guard !contains(id) else { return }
        modifiers.append((id, input))
    }
    func newNotes(_ notes: [Int]) -> [Int] { notes.filter { pitchCounts[$0, default: 0] == 0 } }
    mutating func hold(id: String, input: String, notes: [Int]) {
        guard !contains(id) else { return }
        let unique = Array(Set(notes)).sorted()
        roots[id] = (input, unique)
        for pitch in unique { pitchCounts[pitch, default: 0] += 1 }
    }
    mutating func release(_ id: String) -> [Int] {
        modifiers.removeAll { $0.id == id }
        guard let press = roots.removeValue(forKey: id) else { return [] }
        var off: [Int] = []
        for pitch in press.notes {
            let count = pitchCounts[pitch, default: 1] - 1
            if count <= 0 { pitchCounts[pitch] = nil; off.append(pitch) }
            else { pitchCounts[pitch] = count }
        }
        return off
    }
    /// Two-phase revoice: calculate the new ownership and MIDI delta, then commit only
    /// after the exact note-on batch has been accepted by the engine.
    func revoiced(_ base: [String: [Int]], inversion: Int) -> NitrousHeldState {
        var next = self
        next.pitchCounts = [:]
        for (id, press) in roots {
            let notes = base[id].map { NitrousHarmony.voiced($0, inversion: inversion) } ?? press.notes
            next.roots[id] = (press.input, notes)
            for pitch in notes { next.pitchCounts[pitch, default: 0] += 1 }
        }
        return next
    }
    mutating func clear() -> [Int] {
        let notes = pitchCounts.keys.sorted()
        self = NitrousHeldState()
        return notes
    }
}
