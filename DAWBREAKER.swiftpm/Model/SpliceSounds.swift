// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Splice sounds (pure)
//
// Splice has no public API, so DAWBREAKER works with what the Splice app leaves on the iPad.
// Splice's mobile app saves downloads to Files › On My iPad › Splice › Samples; the user adds
// that folder as a Sample Folder (Library › Sample Folders) and the sounds list, preview and
// drag like any other. Sounds shared from Splice with Share › DAWBREAKER land in
// Documents/Samples/Opened (Model/Session+SharedAudio.swift).
//
// Splice writes the tempo and key into the file name ("PL_RNB_88_guitar_loop_C#min.wav",
// "KSHMR_808_02_(F).wav", "Hip Hop Loop 90 BPM Am.wav"). `info(name:)` reads them, so:
//   - Sample Folder rows and Library search show "88 BPM · C# MIN";
//   - a clip imported from one gets them as its detected tempo / key, so Smart Tempo,
//     Fit to Tempo and Key Detect use the name's values at once instead of guessing.
// Only files under a "Splice" folder or the Opened folder are read this way
// (`readsName`): other sound folders keep the detectors' own answers.
// Checks: Tests/SpliceSoundsSelfTest.swift (R SPLICE), tools/splice/check.sh on Linux.

enum SpliceSounds {
    struct Info: Equatable {
        /// Tempo from the name (40 … 300), only for loops.
        var tempo: Int? = nil
        /// Key root, 0 = C … 11 = B.
        var keyRoot: Int? = nil
        var minor: Bool = false
        /// A loop (has a tempo, or says "loop"), not a one-shot.
        var isLoop: Bool = false

        /// "88 BPM · C# MIN", "F MAJ", "" when the name says nothing.
        var tag: String {
            var parts: [String] = []
            if let tempo { parts.append("\(tempo) BPM") }
            if let keyRoot { parts.append("\(SpliceSounds.noteNames[keyRoot]) \(minor ? "MIN" : "MAJ")") }
            return parts.joined(separator: " · ")
        }
        var isEmpty: Bool { tempo == nil && keyRoot == nil }
    }

    static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    /// Where sounds opened from other apps (Share › DAWBREAKER) are copied, inside Library › Samples.
    static let openedFolderName = "Opened"

    // MARK: Where a sound lives

    /// The Splice app's own folder, or one inside it ("Splice", "Splice/Samples", "Splice/Samples/packs/…").
    static func isSplice(_ url: URL) -> Bool {
        url.standardizedFileURL.pathComponents.contains { $0.caseInsensitiveCompare("Splice") == .orderedSame }
    }

    /// The folder to show as "Splice Samples": Splice/Samples, or Splice itself.
    static func isSpliceRoot(_ url: URL) -> Bool {
        let parts = url.standardizedFileURL.pathComponents
        guard let last = parts.last else { return false }
        if last.caseInsensitiveCompare("Splice") == .orderedSame { return true }
        return parts.count >= 2 && last.caseInsensitiveCompare("Samples") == .orderedSame
            && parts[parts.count - 2].caseInsensitiveCompare("Splice") == .orderedSame
    }

    /// The name a Sample Folder shows: "Splice Samples" for Splice's own folder, else its name.
    static func displayName(_ url: URL) -> String {
        isSpliceRoot(url) ? "Splice Samples" : url.lastPathComponent
    }

    /// File names here carry Splice's tempo / key (Splice's folder, or sounds opened from another app).
    static func readsName(_ url: URL) -> Bool {
        if isSplice(url) { return true }
        return url.deletingLastPathComponent().pathComponents.contains(openedFolderName)
    }

    // MARK: Reading a name

    /// Tempo and key from a Splice-style file name (with or without its extension).
    static func info(name raw: String) -> Info {
        let name = stripExtension(raw)
        let lower = name.lowercased()
        let words = tokens(name)
        let lowerWords = words.map { $0.lowercased() }
        var out = Info()

        let oneShot = lower.contains("one shot") || lower.contains("oneshot") || lower.contains("one_shot")
            || lower.contains("one-shot") || lowerWords.contains("shot") || lowerWords.contains("hit")
        let saysLoop = lowerWords.contains { $0 == "loop" || $0 == "loops" || $0.hasSuffix("loop") }

        // Tempo: "96 BPM" / "96bpm" first, then a bare 60 … 200 word (not "01", not "080").
        var tempo: Int? = nil
        if let r = lower.range(of: #"(\d{2,3})\s*-?\s*bpm"#, options: .regularExpression) {
            if let v = Int(lower[r].filter(\.isNumber)), (40...300).contains(v) { tempo = v }
        }
        if tempo == nil, !oneShot {
            for w in words where w.allSatisfy(\.isNumber) && !w.hasPrefix("0") && (2...3).contains(w.count) {
                if let v = Int(w), (60...200).contains(v) { tempo = v; break }
            }
        }
        out.isLoop = !oneShot && (tempo != nil || saysLoop)
        out.tempo = out.isLoop ? tempo : nil

        // Key: "C#min", "Am", "Ebmaj", "F#m", "Cminor"; a bare "C" / "Bb" only as the last
        // word or before "major" / "minor" (a lone letter elsewhere is too often not a key).
        for (i, w) in words.enumerated() {
            let next = i + 1 < lowerWords.count ? lowerWords[i + 1] : nil
            if let k = key(w, last: i == words.count - 1, next: next) {
                out.keyRoot = k.root
                out.minor = k.minor
            }
        }
        return out
    }

    /// One word as a key, or nil.
    static func key(_ word: String, last: Bool, next: String?) -> (root: Int, minor: Bool)? {
        let chars = Array(word)
        guard let first = chars.first, let base = rootOf(first) else { return nil }
        var i = 1
        var root = base
        if i < chars.count {
            switch chars[i] {
            case "#", "♯": root += 1; i += 1
            case "b", "♭":
                // "b" is a flat only when something key-like follows or it ends the word ("Bb", "Ebm").
                let rest = String(chars[(i + 1)...]).lowercased()
                if rest.isEmpty || quality(rest) != nil { root -= 1; i += 1 }
            default: break
            }
        }
        let suffix = String(chars[i...])
        let r = (root % 12 + 12) % 12
        if suffix.isEmpty {
            if let next, let q = quality(next), next.count > 1 { return (r, q) }   // "C Minor"
            return last ? (r, false) : nil
        }
        if suffix == "M" { return (r, false) }               // "CM" is C major, never "m"
        guard let q = quality(suffix.lowercased()) else { return nil }
        return (r, q)
    }

    /// "min" / "minor" / "m" → true, "maj" / "major" → false, anything else nil.
    static func quality(_ s: String) -> Bool? {
        switch s {
        case "m", "min", "minor", "mi": return true
        case "maj", "major", "ma": return false
        default: return nil
        }
    }

    private static func rootOf(_ c: Character) -> Int? {
        switch c {
        case "C": return 0
        case "D": return 2
        case "E": return 4
        case "F": return 5
        case "G": return 7
        case "A": return 9
        case "B": return 11
        default: return nil
        }
    }

    /// Words split on "_", "-", spaces, dots and brackets; "#", "♯" and "♭" stay in the word.
    static func tokens(_ name: String) -> [String] {
        var out: [String] = []
        var word = ""
        for c in name {
            if c.isLetter || c.isNumber || c == "#" || c == "♯" || c == "♭" {
                word.append(c)
            } else if !word.isEmpty {
                out.append(word); word = ""
            }
        }
        if !word.isEmpty { out.append(word) }
        return out
    }

    private static func stripExtension(_ name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return name }
        let ext = name[name.index(after: dot)...].lowercased()
        let audio: Set<String> = ["wav", "aif", "aiff", "caf", "m4a", "mp3", "flac", "aac"]
        return audio.contains(ext) ? String(name[..<dot]) : name
    }
}
