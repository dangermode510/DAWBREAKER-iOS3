// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Sound tags, filters and "sounds like this" (pure)
//
// The Library's sounds (Sample Folders, Samples, Loops) can be narrowed by Type, Genre, Key,
// Tempo, Length and your own tags, typed text or not (the filter button beside the Library's
// search field), and any sound's menu has Find Similar Sounds. What each sound is comes from:
//   type      its file name, else the folders it sits in ("Kick", "808", "Vox", "FX" …), unless
//             you gave it a type yourself;
//   genre     the folders and name ("Trap Drums", "LoFi_Keys") plus the genres you ticked;
//   tempo/key the analysis made when it was imported or played (Model/AudioAnalysisCenter.swift),
//             else its name ("…_88_C#min.wav", Model/SoundNameTags.swift);
//   timbre    eight numbers measured from the sound itself (`SoundTimbre`), kept with its analysis.
// Find Similar ranks every sound against the one picked: type, loop or one-shot, tempo, key,
// genres, tags, name words, and timbre once both have one (the closest sixty are measured in
// the background, and the list re-ranks as they come in). Checked on Linux by
// tools/soundfilters/check.sh. Model/SoundTagStore.swift keeps your tags; LibraryIndex filters.

enum SampleType: String, CaseIterable, Codable, Identifiable {
    case kick = "Kick", snare = "Snare", clap = "Clap", hiHat = "Hi-Hat", cymbal = "Cymbal", percussion = "Percussion"
    case drums = "Drums", bass808 = "808", bass = "Bass", vocal = "Vocal", keys = "Keys", guitar = "Guitar"
    case synth = "Synth", strings = "Strings", brass = "Brass", pad = "Pad", fx = "FX"
    var id: String { rawValue }

    /// Words that name each type, checked in this order (808 before Bass, Kick before Drums).
    static let words: [(SampleType, [String])] = [
        (.bass808, ["808", "808s"]),
        (.kick, ["kick", "kicks", "kik", "kck", "bd", "bassdrum"]),
        (.snare, ["snare", "snares", "snr", "sd"]),
        (.clap, ["clap", "claps", "clp", "snap", "snaps"]),
        (.hiHat, ["hat", "hats", "hihat", "hihats", "hh", "oh", "ch", "openhat", "closedhat"]),
        (.cymbal, ["cymbal", "cymbals", "crash", "ride", "splash", "china"]),
        (.percussion, ["perc", "percs", "percussion", "shaker", "tamb", "tambourine", "conga", "bongo", "cowbell",
                       "rim", "rimshot", "tom", "toms", "clave", "triangle", "woodblock"]),
        (.vocal, ["vocal", "vocals", "vox", "voice", "acapella", "chant", "adlib", "adlibs", "choir"]),
        (.bass, ["bass", "sub", "reese", "bassline"]),
        (.keys, ["keys", "piano", "ep", "epiano", "organ"]),
        (.guitar, ["guitar", "guitars", "gtr"]),
        (.strings, ["strings", "string", "violin", "cello", "orchestra", "orchestral"]),
        (.brass, ["brass", "horn", "horns", "trumpet", "sax", "flute"]),
        (.pad, ["pad", "pads", "atmosphere", "atmos", "ambient", "drone"]),
        (.synth, ["synth", "synths", "lead", "leads", "pluck", "plucks", "arp", "bell", "bells"]),
        (.fx, ["fx", "sfx", "riser", "impact", "sweep", "uplifter", "downlifter", "noise", "whoosh", "transition", "texture"]),
        (.drums, ["drums", "drum", "beat", "beats", "break", "breaks", "groove", "top", "tops", "kit"]),
    ]

    /// The type a name's words say, or nil.
    static func classify(_ words: [String]) -> SampleType? {
        let set = Set(words)
        for (type, names) in SampleType.words where names.contains(where: set.contains) { return type }
        return nil
    }
}

enum SoundGenre {
    /// The genres offered in the menus, and the words that find each in folder and file names.
    static let all: [(name: String, words: [String])] = [
        ("Trap", ["trap"]), ("Drill", ["drill"]), ("Boom Bap", ["boombap", "boom bap"]), ("Hip Hop", ["hiphop", "hip hop"]),
        ("R&B", ["rnb", "r&b", "r and b"]), ("Soul", ["soul"]), ("Gospel", ["gospel"]), ("Pop", ["pop"]),
        ("House", ["house"]), ("Techno", ["techno"]), ("Drum & Bass", ["dnb", "drum and bass", "drum & bass"]),
        ("Dubstep", ["dubstep"]), ("Lo-Fi", ["lofi", "lo fi"]), ("Afro", ["afro", "afrobeat", "afrobeats", "amapiano"]),
        ("Latin", ["latin", "reggaeton"]), ("Reggae", ["reggae", "dancehall"]), ("Rock", ["rock"]), ("Jazz", ["jazz"]),
        ("Phonk", ["phonk"]), ("Cinematic", ["cinematic", "film", "score", "trailer"]),
    ]
    static var names: [String] { all.map(\.name) }

    /// The genres a sound's name and folders mention.
    static func found(words: [String], text: String) -> Set<String> {
        let set = Set(words)
        let spaced = " " + text.lowercased().replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ") + " "
        var out = Set<String>()
        for g in all {
            for w in g.words where w.contains(" ") || w.contains("&") ? spaced.contains(" \(w) ") : set.contains(w) {
                out.insert(g.name); break
            }
        }
        return out
    }
}

/// Loop (has a tempo, or says it is) or one-shot.
enum SoundLength: String, CaseIterable, Codable, Identifiable {
    case loop = "Loops", oneShot = "One-Shots"
    var id: String { rawValue }
}

/// What the Library knows about one sound.
struct SoundFacts: Equatable {
    var type: SampleType?
    var isLoop = false
    var tempo: Double?
    var keyRoot: Int?
    var minor = false
    var genres: Set<String> = []
    var tags: Set<String> = []
    /// Name words without numbers or type words (for similarity).
    var nameWords: Set<String> = []
    var timbre: [Double]?

    /// Lowercased words of a name or path, split at punctuation, at lower-to-upper case and at
    /// letter-number edges, with each split-up part also kept whole ("HiHat" → hi, hat, hihat;
    /// "BK_808s_02" → bk, 808, s, 808s, 02).
    static func words(_ s: String) -> [String] {
        var out: [String] = []
        for part in s.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            var pieces: [String] = []
            var word = ""
            var prev: Character? = nil
            for c in part {
                if let p = prev, (p.isLowercase && c.isUppercase) || (p.isLetter && c.isNumber) || (p.isNumber && c.isLetter) {
                    pieces.append(word.lowercased()); word = ""
                }
                word.append(c)
                prev = c
            }
            if !word.isEmpty { pieces.append(word.lowercased()) }
            out += pieces
            if pieces.count > 1 { out.append(part.lowercased()) }
        }
        return out
    }

    /// The facts of a sound file: its name, the folders above it (`folders`, nearest last), what
    /// analysis found (nil when not analysed yet), its name's tags and your own tags.
    static func of(name: String, folders: [String], tempo: Double?, keyRoot: Int?, minor: Bool, analysed: Bool,
                   timbre: [Double]?, seconds: Double?, user: SoundUserTags?) -> SoundFacts {
        let stem = (name as NSString).deletingPathExtension
        let nameWords = words(stem)
        let folderWords = folders.flatMap(words)
        let named = SoundNameTags.info(name: name)
        var f = SoundFacts()
        f.type = user?.type ?? SampleType.classify(nameWords) ?? folders.reversed().lazy.compactMap { SampleType.classify(words($0)) }.first
        f.tempo = tempo ?? named.tempo.map(Double.init)
        if analysed || keyRoot != nil { f.keyRoot = keyRoot; f.minor = minor } else { f.keyRoot = named.keyRoot; f.minor = named.minor }
        let saysLoop = nameWords.contains("loop") || nameWords.contains("loops") || folderWords.contains("loops")
        let saysShot = nameWords.contains("oneshot") || nameWords.contains("shot") || folderWords.contains("oneshots")
        f.isLoop = !saysShot && (saysLoop || f.tempo != nil || (seconds ?? 0) >= 4)
        f.genres = SoundGenre.found(words: nameWords + folderWords, text: ([stem] + folders).joined(separator: " "))
            .union(user?.genres ?? [])
        f.tags = user?.tags ?? []
        let typeWords = Set(SampleType.words.flatMap(\.1))
        f.nameWords = Set(nameWords.filter { $0.count > 1 && !$0.allSatisfy(\.isNumber) && !typeWords.contains($0) && $0 != "loop" })
        f.timbre = timbre
        return f
    }
}

/// Your own tags on one sound (Model/SoundTagStore.swift keeps them).
struct SoundUserTags: Codable, Equatable {
    /// A type you picked (over the one its name says).
    var type: SampleType?
    var genres: Set<String> = []
    var tags: Set<String> = []
    var isEmpty: Bool { type == nil && genres.isEmpty && tags.isEmpty }

    /// A typed tag, tidied: trimmed, single spaces, at most 24 characters; nil when empty.
    static func clean(_ s: String) -> String? {
        let t = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let out = String(t.prefix(24)).trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? nil : out
    }
}

/// The filter bar's choices (nil = any).
struct SoundFilter: Equatable, Codable {
    enum Tempo: Equatable, Codable {
        /// Within 4 BPM of the song's tempo, or of half or double it.
        case nearSong
        case range(Int, Int)
    }
    enum Key: Equatable, Codable {
        /// The song's key or its relative major / minor.
        case fitsSong
        case exactly(root: Int, minor: Bool)
    }
    var type: SampleType?
    var genre: String?
    var tempo: Tempo?
    var key: Key?
    var length: SoundLength?
    var tag: String?

    var isActive: Bool { type != nil || genre != nil || tempo != nil || key != nil || length != nil || tag != nil }

    /// The tempo menu's ranges.
    static let tempoRanges: [(Int, Int)] = [(60, 79), (80, 99), (100, 119), (120, 139), (140, 159), (160, 200)]

    static func tempoLabel(_ t: Tempo) -> String {
        switch t {
        case .nearSong: return "Song Tempo"
        case .range(let lo, let hi): return hi >= 200 ? "\(lo)+ BPM" : "\(lo)–\(hi) BPM"
        }
    }

    static func keyLabel(_ k: Key) -> String {
        switch k {
        case .fitsSong: return "Song Key"
        case .exactly(let root, let minor): return SoundNameTags.noteNames[(root % 12 + 12) % 12] + (minor ? "m" : "")
        }
    }

    /// Does a sound pass? `songTempo` / `songKey` are the song's (for Song Tempo / Song Key).
    func matches(_ f: SoundFacts, songTempo: Double, songKey: (root: Int, minor: Bool)) -> Bool {
        if let type, f.type != type { return false }
        if let genre, !f.genres.contains(genre) { return false }
        if let tag, !f.tags.contains(tag) { return false }
        if let length, (length == .loop) != f.isLoop { return false }
        if let tempo {
            guard let t = f.tempo else { return false }
            switch tempo {
            case .nearSong:
                guard [songTempo, songTempo / 2, songTempo * 2].contains(where: { abs($0 - t) <= 4 }) else { return false }
            case .range(let lo, let hi):
                guard t >= Double(lo) - 0.5, t < Double(hi) + 0.5 || hi >= 200 else { return false }
            }
        }
        if let key {
            guard let root = f.keyRoot else { return false }
            switch key {
            case .fitsSong:
                guard SoundSimilarity.keysFit(root, f.minor, songKey.root, songKey.minor) else { return false }
            case .exactly(let r, let m):
                guard root == (r % 12 + 12) % 12, f.minor == m else { return false }
            }
        }
        return true
    }
}

enum SoundSimilarity {
    /// The same key, or its relative major / minor (A minor fits C major).
    static func keysFit(_ r1: Int, _ m1: Bool, _ r2: Int, _ m2: Bool) -> Bool {
        if r1 == r2 && m1 == m2 { return true }
        if m1 && !m2 { return (r1 + 3) % 12 == r2 }
        if !m1 && m2 { return (r2 + 3) % 12 == r1 }
        return false
    }

    /// How alike two sounds are (higher is closer; 0 = nothing in common).
    static func score(_ a: SoundFacts, _ b: SoundFacts) -> Double {
        var s = 0.0
        if let ta = a.type, ta == b.type { s += 3 }
        if a.isLoop == b.isLoop { s += 1 }
        if a.isLoop, b.isLoop, let x = a.tempo, let y = b.tempo {
            let d = [y, y / 2, y * 2].map { abs($0 - x) }.min() ?? 99
            s += 1.5 * max(0, 1 - d / 10)
        }
        if let r1 = a.keyRoot, let r2 = b.keyRoot {
            if r1 == r2 && a.minor == b.minor { s += 1 } else if keysFit(r1, a.minor, r2, b.minor) { s += 0.6 }
        }
        if !a.genres.isDisjoint(with: b.genres) { s += 1 }
        s += 0.5 * Double(min(3, a.tags.intersection(b.tags).count))
        let union = a.nameWords.union(b.nameWords).count
        if union > 0 { s += 1.5 * Double(a.nameWords.intersection(b.nameWords).count) / Double(union) }
        if let x = a.timbre, let y = b.timbre { s += 4 * timbreCloseness(x, y) }
        return s
    }

    /// 1 for the same timbre, towards 0 the further apart.
    static func timbreCloseness(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var d = 0.0
        for i in a.indices { let x = (a[i] - b[i]) * SoundTimbre.weights[min(i, SoundTimbre.weights.count - 1)]; d += x * x }
        return 1 / (1 + 4 * d.squareRoot())
    }

    /// The indexes of `others`, most like `target` first (its own index left out by the caller).
    static func rank(_ target: SoundFacts, _ others: [SoundFacts]) -> [Int] {
        let scored = others.indices.map { (i: $0, s: score(target, others[$0])) }
        return scored.filter { $0.s > 0 }.sorted { $0.s != $1.s ? $0.s > $1.s : $0.i < $1.i }.map(\.i)
    }
}

/// Eight numbers that describe how a sound sounds, from its own samples (any thread; mono).
enum SoundTimbre {
    static let count = 8
    /// How much each number counts in a comparison.
    static let weights: [Double] = [1.0, 0.6, 1.0, 1.2, 1.2, 1.4, 1.4, 0.8]
    /// At most this much of a sound is measured.
    static let seconds = 20.0

    /// [length, level, attack, sustain, crossings, low share, high share, movement], each about 0…1.
    /// `totalSeconds`: the whole sound's length when `x` is only its start.
    static func features(_ x: [Float], rate: Double, totalSeconds: Double? = nil) -> [Double] {
        let n = min(x.count, Int(seconds * rate))
        guard n > 16, rate > 0 else { return Array(repeating: 0, count: count) }
        let fullSeconds = totalSeconds ?? Double(x.count) / rate
        var total = 0.0, low = 0.0, high = 0.0, crossings = 0
        // One-pole low-pass at 150 Hz (the low share) and at 3 kHz (what's above it is the high share).
        let aLow = exp(-2 * Double.pi * 150 / rate), aMid = exp(-2 * Double.pi * min(3000, rate * 0.4) / rate)
        var lp = 0.0, mp = 0.0
        let frame = max(1, Int(rate * 0.01))
        var frames: [Double] = []
        frames.reserveCapacity(n / frame + 1)
        var acc = 0.0, inFrame = 0
        var prev = Double(x[0])
        for i in 0..<n {
            let v = Double(x[i])
            total += v * v
            lp = (1 - aLow) * v + aLow * lp
            low += lp * lp
            mp = (1 - aMid) * v + aMid * mp
            let h = v - mp
            high += h * h
            if (v >= 0) != (prev >= 0) { crossings += 1 }
            prev = v
            acc += v * v; inFrame += 1
            if inFrame == frame { frames.append((acc / Double(frame)).squareRoot()); acc = 0; inFrame = 0 }
        }
        guard total > 1e-12, !frames.isEmpty else { return [length(fullSeconds), 0, 0, 0, 0, 0, 0, 0] }
        let rms = (total / Double(n)).squareRoot()
        let level = max(0, min(1, (20 * log10(rms) + 60) / 60))
        let peakIndex = frames.indices.max { frames[$0] < frames[$1] } ?? 0
        let attack = min(1, log10(Double(peakIndex) * 10 + 1) / 3)          // 0 ms → 0, 1 s → 1
        let early = max(1, Int(0.15 / 0.01))
        let energy = frames.reduce(0) { $0 + $1 * $1 }
        let late = frames.dropFirst(early).reduce(0) { $0 + $1 * $1 }
        let sustain = energy > 0 ? late / energy : 0
        let zcr = min(1, Double(crossings) / Double(n) * 10)
        let mean = frames.reduce(0, +) / Double(frames.count)
        let sd = (frames.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(frames.count)).squareRoot()
        let movement = mean > 0 ? min(1, sd / mean / 2) : 0
        return [length(fullSeconds), level, attack, sustain, zcr, min(1, low / total), min(1, high / total), movement]
    }

    /// 10 ms → 0, about 100 s → 1.
    private static func length(_ s: Double) -> Double { max(0, min(1, (log10(max(s, 0.01)) + 2) / 4)) }
}
