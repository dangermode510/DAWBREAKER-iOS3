// R SOUND FILTERS: sound types, genres, filters, similarity and timbre (Model/SoundFilters.swift).
import Foundation

var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: @autoclosure () -> String) { if ok { passed += 1 } else { failed.append(msg()) } }

func facts(_ name: String, _ folders: [String] = [], tempo: Double? = nil, key: Int? = nil, minor: Bool = false,
           timbre: [Double]? = nil, seconds: Double? = nil, user: SoundUserTags? = nil) -> SoundFacts {
    SoundFacts.of(name: name, folders: folders, tempo: tempo, keyRoot: key, minor: minor, analysed: tempo != nil || key != nil,
                  timbre: timbre, seconds: seconds, user: user)
}

// Words.
check(SoundFacts.words("HiHat_Open-02") == ["hi", "hat", "hihat", "open", "02"], "words: camel case and numbers split, whole kept (\(SoundFacts.words("HiHat_Open-02")))")
check(SoundFacts.words("BK_808s_02").contains("808") && SoundFacts.words("BK_808s_02").contains("808s"), "words: 808s reads as 808 too")

// Types from names, then folders; yours wins.
let types: [(String, [String], SampleType?)] = [
    ("BK_808_02_(F).wav", [], .bass808), ("Kick_Hard_01.wav", [], .kick), ("DA_snr_tight.wav", [], .snare),
    ("HiHat_Open.wav", [], .hiHat), ("OH 3.wav", [], .hiHat), ("Crash 2.wav", [], .cymbal), ("Shaker loop 90.wav", [], .percussion),
    ("Vox_Chop_Am.wav", [], .vocal), ("Reese Bass C.wav", [], .bass), ("Rhodesy EP 88.wav", [], .keys),
    ("Gtr_Loop_100_Em.wav", [], .guitar), ("Riser 8 bars.wav", [], .fx), ("Drum Break 92.wav", [], .drums),
    ("Take 3.wav", ["Packs", "Kicks"], .kick), ("Take 3.wav", ["Snares", "Vocals"], .vocal), ("Take 3.wav", [], nil),
    ("Kick in the vox.wav", [], .kick),
]
for (name, folders, want) in types {
    let got = facts(name, folders).type
    check(got == want, "type of \(name) in \(folders): \(String(describing: got)), wanted \(String(describing: want))")
}
var mine = SoundUserTags(); mine.type = .fx
check(facts("Kick_01.wav", user: mine).type == .fx, "a type you picked wins over the name")

// Genres from folders and names, plus yours.
check(facts("Keys 90.wav", ["Trap Essentials", "Keys"]).genres == ["Trap"], "genre from a folder name")
check(facts("LoFi_Keys_80.wav").genres.contains("Lo-Fi") || facts("Lo-Fi Keys 80.wav").genres.contains("Lo-Fi"), "Lo-Fi from a name")
check(facts("Lo Fi Keys 80.wav").genres.contains("Lo-Fi"), "Lo Fi in two words")
check(facts("RnB_Guitar_88.wav").genres.contains("R&B") && facts("R&B Guitar 88.wav").genres.contains("R&B"), "R&B as rnb and as R&B")
check(facts("Boom Bap Drums 90.wav").genres == ["Boom Bap"], "Boom Bap in two words")
check(facts("Popcorn.wav").genres.isEmpty, "a word that only starts with a genre is not one")
var g = SoundUserTags(); g.genres = ["Drill"]
check(facts("Kick.wav", user: g).genres == ["Drill"], "your genres join")

// Tempo, key, loop.
let named = facts("Gtr_Loop_100_Em.wav")
check(named.tempo == 100 && named.keyRoot == 4 && named.minor && named.isLoop, "tempo and key from the name, a loop")
let analysed = facts("Gtr_Loop_100_Em.wav", tempo: 101.5, key: 7, minor: false)
check(analysed.tempo == 101.5 && analysed.keyRoot == 7 && !analysed.minor, "analysis wins over the name")
check(!facts("Kick_01.wav", seconds: 0.4).isLoop && facts("Pad_long.wav", seconds: 12).isLoop, "short = one-shot, long = loop")
check(!facts("Vocal_One_Shot_120_Ebm.wav").isLoop, "a one-shot that says so stays one")

// Filters.
let song = (root: 0, minor: false)
var f = SoundFilter()
check(!f.isActive && f.matches(named, songTempo: 120, songKey: song), "no filter passes everything")
f.type = .guitar
check(f.isActive && f.matches(named, songTempo: 120, songKey: song) && !f.matches(facts("Kick_01.wav"), songTempo: 120, songKey: song), "type filter")
f = SoundFilter(); f.tempo = .range(100, 119)
check(f.matches(named, songTempo: 120, songKey: song) && !f.matches(facts("Synth_Loop_140_Bb.wav"), songTempo: 120, songKey: song), "tempo range")
check(!f.matches(facts("Kick_01.wav"), songTempo: 120, songKey: song), "a sound with no tempo fails a tempo filter")
f.tempo = .nearSong
check(f.matches(facts("Loop_62_Am.wav"), songTempo: 124, songKey: song) && f.matches(facts("Loop_122_Am.wav"), songTempo: 124, songKey: song)
      && !f.matches(facts("Loop_110_Am.wav"), songTempo: 124, songKey: song), "Song Tempo: within 4 BPM, half or double too")
f.tempo = .range(160, 200)
check(f.matches(facts("Loop_174.wav"), songTempo: 120, songKey: song) && f.matches(facts("Drums_Loop.wav", tempo: 210), songTempo: 120, songKey: song), "the top range has no ceiling")
f = SoundFilter(); f.key = .fitsSong
check(f.matches(facts("Keys_Loop_90_Am.wav"), songTempo: 120, songKey: song) && f.matches(facts("Keys_Loop_90_C.wav"), songTempo: 120, songKey: song)
      && !f.matches(facts("Keys_Loop_90_Dm.wav"), songTempo: 120, songKey: song), "Song Key: the key or its relative")
f.key = .exactly(root: 4, minor: true)
check(f.matches(named, songTempo: 120, songKey: song) && !f.matches(facts("Keys_Loop_90_E.wav"), songTempo: 120, songKey: song), "one key exactly")
f = SoundFilter(); f.length = .oneShot
check(f.matches(facts("Kick_01.wav", seconds: 0.3), songTempo: 120, songKey: song) && !f.matches(named, songTempo: 120, songKey: song), "one-shots only")
f = SoundFilter(); f.genre = "Trap"
check(f.matches(facts("Keys.wav", ["Trap"]), songTempo: 120, songKey: song) && !f.matches(facts("Keys.wav", ["Jazz"]), songTempo: 120, songKey: song), "genre filter")
var t = SoundUserTags(); t.tags = ["dark"]
f = SoundFilter(); f.tag = "dark"
check(f.matches(facts("Keys.wav", user: t), songTempo: 120, songKey: song) && !f.matches(facts("Keys.wav"), songTempo: 120, songKey: song), "your own tag")
check(SoundUserTags.clean("  very   dark  ") == "very dark" && SoundUserTags.clean("   ") == nil, "typed tags are tidied")
check(SoundFilter.keyLabel(.exactly(root: 1, minor: true)) == "C#m" && SoundFilter.tempoLabel(.range(160, 200)) == "160+ BPM", "labels")
if let data = try? JSONEncoder().encode(f), let back = try? JSONDecoder().decode(SoundFilter.self, from: data) { check(back == f, "a filter is kept") }
else { check(false, "a filter encodes") }

// Timbre: measured from the samples.
let rate = 22050.0
func tone(_ hz: Double, seconds: Double, decay: Double? = nil) -> [Float] {
    (0..<Int(seconds * rate)).map { i in
        let t = Double(i) / rate
        return Float(0.5 * sin(2 * .pi * hz * t) * (decay.map { exp(-t / $0) } ?? 1))
    }
}
var seed: UInt64 = 1
func noise(seconds: Double, decay: Double? = nil) -> [Float] {
    (0..<Int(seconds * rate)).map { i in
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        let r = Double(Int64(bitPattern: seed >> 11) % 2000) / 1000 - 1
        return Float(0.4 * r * (decay.map { exp(-Double(i) / rate / $0) } ?? 1))
    }
}
let kickA = SoundTimbre.features(tone(55, seconds: 0.6, decay: 0.12), rate: rate)
let kickB = SoundTimbre.features(tone(60, seconds: 0.5, decay: 0.1), rate: rate)
let hat = SoundTimbre.features(noise(seconds: 0.2, decay: 0.03), rate: rate)
let pad = SoundTimbre.features(tone(440, seconds: 8), rate: rate)
check(kickA.count == SoundTimbre.count && kickA.allSatisfy { $0 >= 0 && $0 <= 1 }, "timbre: eight numbers, 0…1 (\(kickA))")
check(kickA[5] > 0.5 && hat[5] < 0.1, "timbre: a low sine is mostly low, noise isn't (\(kickA[5]), \(hat[5]))")
check(hat[6] > kickA[6] + 0.15 && hat[4] > kickA[4] + 0.5, "timbre: noise is bright and crosses often")
check(pad[3] > 0.9 && kickA[3] < 0.5, "timbre: a held tone sustains, a kick doesn't (\(pad[3]), \(kickA[3]))")
check(pad[0] > kickA[0], "timbre: longer reads longer")
check(SoundSimilarity.timbreCloseness(kickA, kickB) > SoundSimilarity.timbreCloseness(kickA, hat) + 0.2, "timbre: two kicks are closer than a kick and a hat")
check(SoundTimbre.features([], rate: rate) == Array(repeating: 0, count: 8), "timbre: nothing to measure is all zeros")
check(SoundTimbre.features([Float](repeating: 0, count: 5000), rate: rate)[1] == 0, "timbre: silence has no level")

// Similarity.
let target = facts("Kick_Punchy_01.wav", ["Trap Kit"], timbre: kickA, seconds: 0.6)
let others = [
    facts("Snare_Punchy.wav", ["Trap Kit"], timbre: hat, seconds: 0.3),
    facts("Kick_Deep.wav", ["Trap Kit"], timbre: kickB, seconds: 0.5),
    facts("Pad_Warm_Loop_90_C.wav", timbre: pad, seconds: 8),
    facts("Kick_Other.wav", seconds: 0.4),
]
let order = SoundSimilarity.rank(target, others)
check(order.first == 1, "similar: the kick that sounds like it comes first (\(order))")
check(order.firstIndex(of: 1)! < order.firstIndex(of: 3)! && order.firstIndex(of: 3)! < (order.firstIndex(of: 2) ?? 99), "similar: a kick before a pad")
check(SoundSimilarity.keysFit(9, true, 0, false) && SoundSimilarity.keysFit(0, false, 9, true) && !SoundSimilarity.keysFit(2, true, 0, false), "relative keys fit")
let loopA = facts("Keys_Loop_90_Am.wav"), loopB = facts("Keys_Loop_180_Am.wav"), loopC = facts("Keys_Loop_130_Am.wav")
check(SoundSimilarity.score(loopA, loopB) > SoundSimilarity.score(loopA, loopC), "similar: double time counts as the same tempo")

// CPU: ranking 40,000 sounds (the Library's limit) on a worker, and one sound's timbre.
let many = (0..<40_000).map { i in facts("Sound_\(i % 50)_Loop_\(80 + i % 80)_Am.wav", ["Pack \(i % 30)"], timbre: i % 3 == 0 ? kickB : nil) }
var t0 = Date()
let ranked = SoundSimilarity.rank(target, many)
let rankMs = Date().timeIntervalSince(t0) * 1000
t0 = Date()
let long = tone(220, seconds: 20)
_ = SoundTimbre.features(long, rate: rate)
let timbreMs = Date().timeIntervalSince(t0) * 1000
print(String(format: "soundfilters CPU: rank 40,000 sounds %.0f ms (worker, once per search); timbre of 20 s %.1f ms (analysis worker) [%d]", rankMs, timbreMs, ranked.count))
check(rankMs < 1500, "ranking the whole Library stays under 1.5 s on this box (\(rankMs) ms)")
check(timbreMs < 200, "one sound's timbre stays under 0.2 s (\(timbreMs) ms)")

print("soundfilters: \(passed) passed, \(failed.count) failed")
for x in failed { print("  FAIL " + x) }
if !failed.isEmpty { exit(1) }
