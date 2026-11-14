// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: pitch, tempo and key detection, and the region menu's four actions
//
// Synthetic signals with known answers (the same ones the detectors were tuned against):
// sines for YIN, a click-and-kick track for the tempo, I–IV–V–I / i–iv–V–i chords for the key.

@MainActor extension SelfTest {
    static func analysisRegressions(_ check: (Bool, String) -> Void) {
        // Pitch (48 kHz, 2048-sample window like the live analyzer).
        func tone(_ hz: Double, rate: Double = 48000, count: Int = 2048) -> [Float] {
            (0..<count).map { (i: Int) -> Float in
                let t = Double(i) / rate
                return Float(0.3 * sin(2 * .pi * hz * t) + 0.1 * sin(4 * .pi * hz * t))
            }
        }
        let a4 = AudioAnalysis.pitch(tone(440), sampleRate: 48000)
        check(a4?.midi == 69 && abs(a4?.cents ?? 99) < 3 && a4?.noteName == "A4", "R PITCH: 440 Hz must read A4 ±3 ¢ (got \(a4?.noteName ?? "nil") \(a4?.cents ?? 0))")
        let e2 = AudioAnalysis.pitch(tone(82.41), sampleRate: 48000)
        check(e2?.midi == 40 && e2?.noteName == "E2", "R PITCH: 82.41 Hz must read E2 (got \(e2?.noteName ?? "nil"))")
        let sharp = AudioAnalysis.pitch(tone(1000), sampleRate: 48000)
        check(sharp?.midi == 83 && abs((sharp?.cents ?? 0) - 21.7) < 3, "R PITCH: 1 kHz must read B5 +22 ¢")
        check(AudioAnalysis.pitch([Float](repeating: 0, count: 2048), sampleRate: 48000) == nil, "R PITCH: silence must read no pitch")

        // Tempo: noise clicks with a low thump on every beat, accent on beat one, 12 s at 22.05 kHz.
        func clicks(_ bpm: Double, seconds: Double = 12, rate: Double = 22050) -> [Float] {
            let n = Int(seconds * rate)
            var x = [Float](repeating: 0, count: n)
            var seed: UInt32 = 12345
            var noise = [Float](repeating: 0, count: 4000)
            for i in 0..<noise.count { seed = seed &* 1664525 &+ 1013904223; noise[i] = Float(Double(seed) / 4294967296.0 * 2 - 1) }
            var beat = 0
            var t = 0.0
            while Int(t * rate) < n {
                let start = Int(t * rate), amp: Float = beat % 4 == 0 ? 1 : 0.6
                for k in 0..<min(4000, n - start) {
                    let fk = Float(k)
                    x[start + k] += amp * noise[k] * expf(-fk / 400)
                    x[start + k] += 0.5 * amp * sinf(2 * .pi * 60 * fk / Float(rate)) * expf(-fk / 1500)
                }
                t += 60 / bpm; beat += 1
            }
            return x
        }
        for bpm in [95.0, 120, 140] {
            let found = AudioAnalysis.tempo(clicks(bpm), sampleRate: 22050)?.bpm ?? 0
            check(abs(found - bpm) <= 0.5, "R TEMPO: a \(Int(bpm)) BPM click track must read \(Int(bpm)) ±0.5 (got \(found))")
        }
        check(AudioAnalysis.loopCorrected(119.4, seconds: 8, beatsPerBar: 4) == 120, "R TEMPO: an 8 s loop read as 119.4 must snap to 120 (4 bars)")
        check(Session.stretchSource(tempo: 64, project: 120) == 128, "R TEMPO: Match Track Tempo must take a half-time reading as double time")

        // Key: four chords, one second each, three harmonics with a decay.
        func chords(_ list: [[Int]], rate: Double = 22050) -> [Float] {
            var out: [Float] = []
            let n = Int(rate)
            for chord in list {
                for i in 0..<n {
                    let t = Double(i) / rate
                    var s = 0.0
                    for m in chord {
                        let f = 440 * pow(2, Double(m - 69) / 12)
                        for h in 1...3 { s += sin(2 * .pi * f * Double(h) * t) / Double(h) }
                    }
                    out.append(Float(s * exp(-t * 1.5) * 0.1))
                }
            }
            return out
        }
        let cMajor = AudioAnalysis.key(chords([[48, 60, 64, 67], [53, 60, 65, 69], [55, 59, 62, 67], [48, 60, 64, 67]]), sampleRate: 22050)
        check(cMajor?.root == 0 && cMajor?.minor == false, "R KEY: C–F–G–C must read C major (got \(cMajor?.label ?? "nil"))")
        let aMinor = AudioAnalysis.key(chords([[45, 57, 60, 64], [50, 57, 62, 65], [52, 56, 59, 64], [45, 57, 60, 64]]), sampleRate: 22050)
        check(aMinor?.root == 9 && aMinor?.minor == true, "R KEY: Am–Dm–E–Am must read A minor (got \(aMinor?.label ?? "nil"))")

        // The menu's actions on the project (detection results handed in directly).
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-SelfTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let clip = AudioClip(name: "LOOP", fileName: "none.wav", sampleRate: 48000, frames: 48000 * 4, channels: 2)
        var track = Track(name: "A", kind: .audio)
        let region = Region(kind: .audio, name: "LOOP", startBeats: 4, lengthBeats: 8, audioClipID: clip.id)   // 4 s at 120
        track.regions = [region]
        s.edit("Self-test audio") { $0.tempo = 120; $0.audioClips.append(clip); $0.tracks.append(track) }

        s.trackMatch(90, clipID: clip.id, regionID: region.id, trackID: track.id)
        let r1 = s.project.track(track.id)?.region(region.id)
        check(s.project.tempo == 90 && abs((r1?.lengthBeats ?? 0) - 6) < 1e-9 && r1?.startBeats == 4,
              "R TRACK MATCH: project tempo must become the clip's and the region still hold its 4 s (got \(s.project.tempo) BPM, \(r1?.lengthBeats ?? 0) beats)")
        check(s.project.audioClips.first { $0.id == clip.id }?.detectedTempo == 90, "R TRACK MATCH: the clip must keep its detected tempo")
        s.undo()
        check(s.project.tempo == 120 && s.project.track(track.id)?.region(region.id)?.lengthBeats == 8, "R TRACK MATCH: one undo must restore tempo and region")

        let fMinor = MusicalKey(root: 5, minor: true, scaleID: "minor")
        s.applyKey(fMinor, clipID: clip.id, matchProject: false)
        check(s.project.audioClips.first { $0.id == clip.id }?.detectedKey == fMinor && !s.project.key.scaleLock,
              "R KEY DETECT: the clip must be labelled and the project key left alone")
        check(s.analysisLabel(for: region)?.hasPrefix("F MIN") == true, "R KEY DETECT: the region must show F MIN (got \(s.analysisLabel(for: region) ?? "nil"))")
        s.applyKey(fMinor, clipID: clip.id, matchProject: true)
        check(s.project.key.root == 5 && s.project.key.minor && s.project.key.scaleID == "minor" && s.project.key.scaleLock,
              "R DETECT AND MATCH: project key must become F minor with Scale Lock on")
        check(MusicScale.snap(66, mask: s.project.key.mask) != 66, "R DETECT AND MATCH: Scale Lock must fold F# (not in F minor) into the key")

        // Tempo Detect: the clip is labelled, the project and region stay put; one undo.
        let before = s.project.tempo
        s.applyTempo(97.04, clipID: clip.id)
        check(s.project.audioClips.first { $0.id == clip.id }?.detectedTempo == 97 && s.project.tempo == before
              && s.project.track(track.id)?.region(region.id)?.lengthBeats == 8,
              "R TEMPO DETECT: the clip must be labelled 97 BPM and the project tempo and region left alone")
        check(s.analysisLabel(for: region)?.contains(Session.tempoText(97)) == true, "R TEMPO DETECT: the region must show its tempo (got \(s.analysisLabel(for: region) ?? "nil"))")
        s.undo()
        check(s.project.audioClips.first { $0.id == clip.id }?.detectedTempo == nil, "R TEMPO DETECT: one undo must take the label off")

        // Pitch Detection: a sawtooth-ish A2 played 20 cents sharp reads "A2 +20¢"; noise reads nothing.
        let sharpA2 = 110 * pow(2, 20.0 / 1200)
        var a2Tone = [Float](repeating: 0, count: Int(3 * 22050.0))
        for i in a2Tone.indices {
            let t = Double(i) / 22050
            var v = 0.0
            for h in 1...4 { v += sin(2 * .pi * sharpA2 * Double(h) * t) / Double(h) }
            a2Tone[i] = Float(v * 0.2)
        }
        let p = AudioAnalysis.dominantPitch(a2Tone, sampleRate: 22050)
        check(p?.midi == 45 && abs((p?.cents ?? 0) - 20) < 4, "R PITCH DETECTION: A2 +20 cents must read A2 about +20¢ (got \(p.map { "\($0.noteName) \($0.cents)" } ?? "nil"))")
        var hissSeed: UInt32 = 99
        let hiss = (0..<Int(2 * 22050.0)).map { _ -> Float in hissSeed = hissSeed &* 1664525 &+ 1013904223; return Float(Int32(bitPattern: hissSeed)) / Float(Int32.max) * 0.3 }
        check(AudioAnalysis.dominantPitch(hiss, sampleRate: 22050) == nil, "R PITCH DETECTION: noise must give no pitch")
        let detected = DetectedPitch(midi: 45, cents: 20, hz: sharpA2)
        check(detected.label == "A2 +20¢" && DetectedPitch(midi: 60, cents: -0.4, hz: 261.6).label == "C4", "R PITCH DETECTION: label must read A2 +20¢ / C4 (got \(detected.label))")
        s.applyPitch(detected, clipID: clip.id)
        check(s.project.audioClips.first { $0.id == clip.id }?.detectedPitch == detected && s.analysisLabel(for: region)?.contains("A2 +20¢") == true,
              "R PITCH DETECTION: the clip must keep its pitch and the region show it (got \(s.analysisLabel(for: region) ?? "nil"))")
        s.undo()
        check(s.project.audioClips.first { $0.id == clip.id }?.detectedPitch == nil, "R PITCH DETECTION: one undo must take the label off")
        let names: [Session.ClipAction] = [.tempoDetect, .pitchDetect]
        check(names.map(\.rawValue) == ["Tempo Detect", "Pitch Detection"], "R REGION MENU: Tempo Detect and Pitch Detection must be region actions")

        // Progress on the clip: a clip job (Tempo Detect…) and a region job (Stem Separation…).
        check(s.regionProgress(for: region) == nil, "R CLIP PROGRESS: an idle region shows no bar")
        s.clipJobs[clip.id] = ClipJob(title: "TEMPO DETECT", fraction: 0)
        s.setClipJob(clip.id, fraction: 0.5)
        check(s.regionProgress(for: region) == RegionProgress(title: "TEMPO DETECT", fraction: 0.5), "R CLIP PROGRESS: Tempo Detect must show its bar at 50 %")
        s.clipJobs[clip.id] = nil
        s.setClipJob(clip.id, fraction: 0.9)
        check(s.clipJobs[clip.id] == nil && s.regionProgress(for: region) == nil, "R CLIP PROGRESS: a late report after the job ended must not bring the bar back")
        s.regionJobStatus[region.id] = "\(Session.ExtractionKind.stems.title) 35 %"
        s.regionJobFraction[region.id] = 0.35
        check(s.regionProgress(for: region) == RegionProgress(title: "STEM SEPARATION", fraction: 0.35), "R CLIP PROGRESS: Stem Separation must show its name and 35 % (got \(String(describing: s.regionProgress(for: region))))")
        s.regionJobStatus[region.id] = nil; s.regionJobFraction[region.id] = nil
        s.analyzingClipIDs.insert(clip.id)
        check(s.regionProgress(for: region)?.fraction == nil && s.regionProgress(for: region) != nil, "R CLIP PROGRESS: other clip work shows a working bar")
        s.analyzingClipIDs.remove(clip.id)
        check(Session.ExtractionKind.notes.title == "MIDI EXTRACTION", "R CLIP PROGRESS: Extract Notes shows as MIDI EXTRACTION")

        extractionRegressions(check)
        midiKeyRegressions(check, session: s)

        // Old projects decode without the new clip fields.
        let old = #"{"id":"\#(UUID().uuidString)","name":"X","fileName":"x.wav","sampleRate":48000,"frames":10,"channels":2}"#
        let decoded = try? JSONDecoder().decode(AudioClip.self, from: Data(old.utf8))
        check(decoded != nil && decoded?.detectedKey == nil && decoded?.detectedTempo == nil && decoded?.detectedPitch == nil, "R CLIP DECODE: a clip saved before key/tempo detection must still open")
    }

    /// MIDI clips show their key and scale from their notes; edits update it; the song's key
    /// never moves; Step Sequencer lanes show none.
    static func midiKeyRegressions(_ check: (Bool, String) -> Void, session s: Session) {
        func notes(_ chords: [[Int]], beats: Double = 2) -> [MidiNote] {
            chords.enumerated().flatMap { i, chord in chord.map { MidiNote(pitch: $0, startBeats: Double(i) * beats, lengthBeats: beats) } }
        }
        let songKey = s.project.key
        var track = Track(name: "KEYS", kind: .midi)
        var region = Region(kind: .midi, name: "CHORDS", startBeats: 0, lengthBeats: 8)
        region.notes = notes([[45, 57, 60, 64], [50, 57, 62, 65], [52, 56, 59, 64], [45, 57, 60, 64]])   // Am Dm E Am
        track.regions = [region]
        s.edit("Self-test MIDI key") { $0.tracks.append(track) }
        let shown = s.project.track(track.id)?.region(region.id).flatMap { s.analysisLabel(for: $0, trackID: track.id) }
        check(shown == "A HAR", "R MIDI KEY: Am–Dm–E–Am must show A HAR (got \(shown ?? "nil"))")
        check(s.project.key == songKey, "R MIDI KEY: a MIDI clip's key must never change the song's key")
        // An edit (transpose up a whole step) reads the new key at once.
        s.edit("Self-test transpose") { p in
            p.update(track.id) { t in t.update(region: region.id) { r in r.notes = r.notes.map { var n = $0; n.pitch += 2; return n } } }
        }
        let moved = s.project.track(track.id)?.region(region.id).flatMap { s.analysisLabel(for: $0, trackID: track.id) }
        check(moved == "B HAR", "R MIDI KEY: transposed notes must update the tag (got \(moved ?? "nil"))")
        s.undo()
        let back = s.project.track(track.id)?.region(region.id).flatMap { s.analysisLabel(for: $0, trackID: track.id) }
        check(back == "A HAR", "R MIDI KEY: undo must bring the old tag back (got \(back ?? "nil"))")
        var empty = Region(kind: .midi, name: "EMPTY", startBeats: 0, lengthBeats: 4)
        empty.notes = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1)]
        check(s.analysisLabel(for: empty) == nil, "R MIDI KEY: one note is no key (no tag)")
        s.undo()
    }

    /// Extract Notes, Extract Drums, Stem Separation.
    static func extractionRegressions(_ check: (Bool, String) -> Void) {
        let rate = 22050.0
        // A C major triad, 0.5 s, then an F (65) alone: six harmonics with a decay, like a keyboard.
        func note(_ m: Int, at start: Double, for seconds: Double, into x: inout [Float]) {
            let f = 440 * pow(2, Double(m - 69) / 12)
            let first = Int(start * rate)
            for i in 0..<Int(seconds * rate) where first + i < x.count {
                let t = Double(i) / rate
                var s = 0.0
                for h in 1...6 { s += sin(2 * .pi * f * Double(h) * t) / pow(Double(h), 1.2) }
                x[first + i] += Float(s * exp(-t * 2) * 0.15)
            }
        }
        var keys = [Float](repeating: 0, count: Int(1.5 * rate))
        for m in [60, 64, 67] { note(m, at: 0, for: 0.5, into: &keys) }
        note(65, at: 0.5, for: 0.8, into: &keys)
        let notes = AudioToMIDI.extractNotes(keys, sampleRate: rate)
        let chord = Set(notes.filter { $0.start < 0.1 }.map(\.pitch))
        check(chord == [60, 64, 67], "R EXTRACT NOTES: a C major triad must give C4 E4 G4 (got \(chord.sorted()))")
        check(notes.contains { $0.pitch == 65 && abs($0.start - 0.5) < 0.08 }, "R EXTRACT NOTES: the F after the chord must start at 0.5 s")

        // Kick · snare · kick · snare at 120 BPM.
        var drums = [Float](repeating: 0, count: Int(2.5 * rate))
        var seed: UInt32 = 7
        for (i, isKick) in [true, false, true, false].enumerated() {
            let start = Int(Double(i) * 0.5 * rate)
            var phase = 0.0
            for k in 0..<Int((isKick ? 0.45 : 0.25) * rate) where start + k < drums.count {
                let t = Double(k) / rate
                if isKick {
                    phase += 2 * .pi * (50 + 100 * exp(-t * 30)) / rate
                    drums[start + k] += Float(0.9 * sin(phase) * exp(-t * 12))
                } else {
                    seed = seed &* 1664525 &+ 1013904223
                    let noise = Double(seed) / 4294967296.0 * 2 - 1
                    drums[start + k] += Float(0.5 * noise * exp(-t * 25) + 0.4 * sin(2 * .pi * 190 * t) * exp(-t * 30))
                }
            }
        }
        let hits = AudioToMIDI.extractDrums(drums, sampleRate: rate)
        check(hits.map(\.pitch) == [36, 38, 36, 38] && hits.enumerated().allSatisfy { abs($0.element.start - Double($0.offset) * 0.5) < 0.03 },
              "R EXTRACT DRUMS: kick-snare-kick-snare must map to 36 38 36 38 on the beat (got \(hits.map(\.pitch)))")

        // Stems: four files, each as long as the source.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-Stems-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let count = 30000
        let l = (0..<count).map { (i: Int) -> Float in Float(0.2 * sin(Double(i) * 0.05)) + (i % 6000 < 40 ? 0.5 : 0) }
        let r = l
        let urls = (0..<5).map { folder.appendingPathComponent("stem\($0).wav") }
        let ok = l.withUnsafeBufferPointer { lp in r.withUnsafeBufferPointer { rp in
            StemSeparator.separate(left: lp.baseAddress!, right: rp.baseAddress!, count: count, sampleRate: 48000, to: urls)
        } }
        let lengths = urls.map { AudioClipStore.describe($0)?.frames ?? -1 }
        check(ok && lengths.allSatisfy { $0 == Int64(count) }, "R STEMS: five stems (drums, bass, vocals, guitar, other), each exactly as long as the region (got \(lengths))")
        check(StemSeparator.names == ["DRUMS", "BASS", "VOCALS", "GUITAR", "OTHER"], "R STEMS: the five stems must be drums, bass, vocals, guitar, other")
        // Vocals + Instrumental: two files from the same masks.
        let pair = (0..<2).map { folder.appendingPathComponent("pair\($0).wav") }
        let pairOK = l.withUnsafeBufferPointer { lp in r.withUnsafeBufferPointer { rp in
            StemSeparator.separate(left: lp.baseAddress!, right: rp.baseAddress!, count: count, sampleRate: 48000,
                                   outputs: Session.StemChoice.vocalsAndInstrumental.outputs, to: pair)
        } }
        check(pairOK && pair.allSatisfy { AudioClipStore.describe($0)?.frames == Int64(count) }, "R STEMS: Vocals + Instrumental must write two full-length files")
        check(Session.StemChoice.allStems.outputs.count == 5 && Session.StemChoice.allStems.mutesOriginal
              && Session.StemChoice.single(.guitar).outputs == [[.guitar]] && !Session.StemChoice.single(.vocals).mutesOriginal
              && Session.StemChoice.vocalsAndInstrumental.names == ["VOCALS", "INSTRUMENTAL"],
              "R STEMS: the Stem Separation choices must give the right outputs and mute the original only when they cover everything")
        // AI stems (Engine/StemSeparatorAI.swift): the AI model adds PIANO; without it, piano stays in OTHER.
        check(Session.StemChoice.allStems.outputs(ai: true).count == 6 && Session.StemChoice.allStems.names(ai: true).contains("PIANO")
              && Session.StemChoice.single(.piano).outputs(ai: true) == [[.piano]] && Session.StemChoice.single(.piano).outputs(ai: false) == [[.other]]
              && Session.StemChoice.vocalsAndInstrumental.outputs(ai: true)[1].contains(.piano),
              "R AI STEMS: the AI choices must include piano, and the splitter without it must fall back to OTHER")
        check(DemucsStems.reflect([1, 2, 3, 4], left: 2, right: 3) == [3, 2, 1, 2, 3, 4, 3, 2, 1],
              "R AI STEMS: reflect padding must match numpy / torch")
        check(DemucsStems.crossfade(5).map { ($0 * 3).rounded() } == [1, 2, 3, 2, 1], "R AI STEMS: segment cross-fade must be Demucs' triangle")
        check(DemucsStems.loader.isBundled, "R AI STEMS: the HTDemucs model files must be in the app (Resources/AIModels)")
        check(abs(DemucsStems.window[1024] - 0.5) < 1e-6 && DemucsStems.window[0] == 0, "R AI STEMS: the STFT window must be torch's periodic Hann")

        // AI note detection (Engine/NeuralNotes.swift): the Basic Pitch post-processing on a
        // made-up posteriorgram. C4 with a predicted onset at frame 10, held to frame 50; C5 from
        // frame 60 to 90 with no onset predicted (found from the rise of its frames).
        let nf = 120, K = NeuralNotes.keys
        var post = [Float](repeating: 0.02, count: nf * K), ons = [Float](repeating: 0.01, count: nf * K)
        for t in 10..<50 { post[t * K + 39] = 0.9 }
        ons[10 * K + 39] = 0.9
        for t in 60..<90 { post[t * K + 51] = 0.6 }
        let ai = NeuralNotes.notes(note: post, onset: ons, frameCount: nf)
        let c4 = ai.first { $0.pitch == 60 }, c5 = ai.first { $0.pitch == 72 }
        check(ai.count == 2 && c4 != nil && c5 != nil, "R AI NOTES: the posteriorgram must give exactly C4 and C5 (got \(ai.map(\.pitch)))")
        check(abs((c4?.start ?? -1) - 10.0 * 256 / 22050) < 1e-6 && abs((c4?.end ?? -1) - 50.0 * 256 / 22050) < 1e-6 && c4?.velocity == 114,
              "R AI NOTES: C4 must run frame 10 → 50 (0.116 → 0.580 s) at velocity 114 (got \(String(describing: c4)))")
        check(abs((c5?.start ?? -1) - 60.0 * 256 / 22050) < 0.03, "R AI NOTES: C5 must start at frame 60 from its inferred onset (got \(String(describing: c5)))")
        check(abs(NeuralNotes.frameTime(172) - (172.0 * 256 / 22050 - (256.0 / 22050 * (172 - 43844.0 / 256) + 0.0018))) < 1e-9,
              "R AI NOTES: frame times must carry Basic Pitch's per-window offset")
        check(NeuralNotes.hopSamples == 36164 && NeuralNotes.resample([Float](repeating: 1, count: 48000), from: 48000).count == 22050,
              "R AI NOTES: windows hop 36 164 samples and audio is resampled to 22 050 Hz")
        check(NeuralNotes.isBundled, "R AI NOTES: the Basic Pitch model files must be in the app (Resources/AIModels)")

        // Placing: notes land on a new MIDI track under the source, in beats from the region start.
        let sf = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-SelfTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: sf) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: sf))
        var a = Track(name: "GTR", kind: .audio)
        let region = Region(kind: .audio, name: "RIFF", startBeats: 4, lengthBeats: 8)
        a.regions = [region]
        let other = Track(name: "KEYS", kind: .midi)
        s.edit("Self-test") { $0.tempo = 120; $0.tracks = [a, other] }
        s.placeExtractedNotes([AudioToMIDI.Note(pitch: 62, start: 0.5, end: 1.0, velocity: 90)], kind: .notes, region: region, trackID: a.id, tempo: 120)
        let placed = s.project.tracks.count == 3 ? s.project.tracks[1] : nil
        let mr = placed?.regions.first
        check(placed?.kind == .midi && mr?.startBeats == 4 && mr?.lengthBeats == 8 && mr?.notes.first?.startBeats == 1 && mr?.notes.first?.lengthBeats == 1,
              "R EXTRACT NOTES: a new MIDI track right under the source, region lined up, note at 0.5 s = beat 1")
        s.undo()
        check(s.project.tracks.count == 2, "R EXTRACT NOTES: one undo removes the extracted track")
    }
}
