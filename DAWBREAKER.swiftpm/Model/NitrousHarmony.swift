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
    // Physical piano shape: G H J K L ; ' below Y U O P [.
    static let rootKeys = ["g", "y", "h", "u", "j", "k", "o", "l", "p", ";", "[", "'"]
    static func takes(_ input: String) -> Bool {
        typeKeys.contains(input) || extensionKeys.contains(input) || rootKeys.contains(input)
    }
    static func quality(_ input: String) -> Quality? {
        typeKeys.firstIndex(of: input).map { Quality.allCases[$0] }
    }
    static func ext(_ input: String) -> Extension? {
        extensionKeys.firstIndex(of: input).map { Extension.allCases[$0] }
    }

    /// Lock maps consecutive physical keys to consecutive scale degrees, absolutely, so
    /// no duplicates or silent black keys. With lock off they play chromatically from C.
    static func rootPitch(slot: Int, octave: Int, tonic: Int, degrees: [Int], locked: Bool,
                          split: Bool = false, splitAt: Int = 6) -> Int? {
        guard rootKeys.indices.contains(slot) else { return nil }
        let scale = locked && !degrees.isEmpty ? degrees : Array(0..<12)
        let base = 12 * (octave + 1) + (locked ? tonic : 0)
        // Split shifts the register after the selected slot; octave leaves a continuous run.
        func pitch(_ i: Int) -> Int {
            base + scale[i % scale.count] + 12 * (i / scale.count)
                - (split && i >= splitAt ? 12 : 0)
        }
        // Move the whole root range into MIDI bounds rather than folding individual
        // keys at its ends; octave mode retains 12 distinct ascending roots.
        let range = rootKeys.indices.map(pitch)
        var shift = 0
        while (range.min() ?? 0) + shift < 0 { shift += 12 }
        while (range.max() ?? 0) + shift > 127 { shift -= 12 }
        return pitch(slot) + shift
    }

    /// In Key mode choose a scale-third triad from the selected degree. Explicit types are
    /// exact (borrowed tones are intentional), including diminished seventh and sus4.
    static func chord(root: Int, quality: Quality?, extensions: Set<Extension>,
                      keyMode: Bool, tonic: Int, degrees: [Int], inversion: Int,
                      sus2: Bool = false) -> [Int] {
        let pc = ((root - tonic) % 12 + 12) % 12
        var tones: [Int]
        if let quality {
            tones = quality == .sus && sus2 ? [0, 2, 7] : quality.intervals
        } else if keyMode {
            let scale = degrees.isEmpty ? [0, 2, 4, 5, 7, 9, 11] : degrees
            if scale.count < 12, let index = scale.firstIndex(of: pc) {
                tones = [0, 2, 4].map { step in
                    let i = index + step
                    return scale[i % scale.count] + 12 * (i / scale.count) - scale[index]
                }
            } else {
                // Chromatic roots outside the project scale have a conventional major triad.
                tones = Quality.maj.intervals
            }
        } else {
            return [root]
        }

        let diminished = tones == Quality.dim.intervals
        if extensions.contains(.sixth) { tones.append(9) }
        if extensions.contains(.minorSeventh) {
            tones.append(diminished ? 9 : 10)
        }
        if extensions.contains(.majorSeventh) { tones.append(11) }
        if extensions.contains(.ninth) { tones.append(14) }
        return voiced(tones.map { root + $0 }, inversion: inversion)
    }

    static func voiced(_ base: [Int], inversion: Int) -> [Int] {
        var pitches = Array(Set(base)).sorted()
        guard pitches.count > 1 else { return pitches }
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
