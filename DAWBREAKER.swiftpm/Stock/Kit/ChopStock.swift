// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - DANGER CHOP as a stock instrument
//
// The kit definition (parameters, face, DSP) and the work behind the face. A sound comes in from
// IMPORT AUDIO or a Library drop (copied into the Audio folder like every sampler's), then, off
// the main thread and once per sound:
//   1. it is decoded (mapped from a file, so a whole song costs little memory), its tempo, key,
//      onsets and coloured overview are found, and, the first time, FIND chops it onto the pads;
//   2. it is split into its four stems (Engine/ChopAudio.swift), which then switch on and off at once;
//   3. KEY SHIFT or SYNC (the song's tempo over the sound's, × SPEED) renders the sound and its
//      stems again, and the voices move over to the render where they are.
// While a step runs the pads already play what is there. The tempo found, the key and the stems
// are never saved in the song: the stems are files named after the sound, the rest is found again.

extension KitInstruments {
    static let chop: KitDefinition = {
        var stems: [KitControl] = [.toggle("chop.stems")]
        for k in Chop.stemKeys { stems += [.toggle("chop.\(k)On"), .knob("chop.\(k)")] }
        let d = KitDefinition(typeID: Chop.typeID, name: "DANGER CHOP",
                              subtitle: "Stem sampler · split, chop and play any sound on 32 pads",
                              kind: .instrument, category: nil,
                              tags: ["sampler", "stems", "stem separation", "acapella", "instrumental", "chop", "chopper", "slicer",
                                     "cue", "pads", "keys", "key shift", "time stretch", "bpm", "sample flip", "loop"],
                              params: Chop.params,
                              sections: [KitSection("STEMS", stems),
                                         KitSection("PLAY", [.keys("chop.mode"), .knob("chop.keysPad"), .keys("chop.play"), .toggle("chop.choke")]),
                                         KitSection("PITCH & TIME", [.knob("chop.key"), .toggle("chop.sync"), .keys("chop.speed"), .knob("chop.bpm")]),
                                         KitSection("VOICE", [.knob("chop.voices"), .knob("chop.velocity"), .knob("chop.bend"), .big("chop.volume")])],
                              synth: { ChopSynth() })
        d.instrumentCategory = .sampler
        d.accent = ChopWork.accentDark
        d.keyboard = true
        d.takesAudio = true
        d.face = { ChopFaces.face($0) }
        d.auxRoutes = Chop.auxRoutes
        d.onImport = { inst, file, name in ChopWork.of(inst).take(inst, file: file, name: name) }
        d.onChange = { inst in ChopWork.of(inst).update(inst) }
        return d
    }()
}

/// What DANGER CHOP knows about its sound beyond the saved state. One per instance (kept in the
/// instance's cache); the face watches it. Main thread.
final class ChopWork: ObservableObject, KitSampleReloading {
    static let accentDark = Color(red: 0.62, green: 0.95, blue: 0.24)
    static let accentLight = Color(red: 0.30, green: 0.56, blue: 0.04)

    enum StemState: Equatable {
        case none
        case splitting(Double)
        case ready(model: Bool)
        case failed
    }

    @Published private(set) var overview = ChopSlicer.Overview()
    @Published private(set) var detectedBPM: Double = 0
    @Published private(set) var key: AudioAnalysis.Key? = nil
    @Published private(set) var stems: StemState = .none
    /// Loading, rendering KEY SHIFT / SYNC: a short line for the face (nil = nothing running).
    @Published private(set) var busy: String? = nil
    /// The sound's length in seconds (0 = none).
    @Published private(set) var seconds: Double = 0

    private var loaded = ""
    /// A referenced sound came back: the next `update` loads it again.
    func reloadSamples() { loaded = "" }
    private var mix: ClipBuffer?
    private var stemBuffers: [ClipBuffer] = []
    private var onsets: [ChopOnset] = []
    private var rate = 48_000.0
    private var generation = 0
    private var shiftGeneration = 0 {
        didSet { let g = shiftGeneration; shiftLock.withLock { latestShift = g } }
    }
    /// The newest KEY SHIFT / SYNC request, for the render queue to stop early on (under the lock).
    private let shiftLock = NSLock()
    private var latestShift = 0
    private var playingKey = ""
    private var autoChopped = ""
    private var seed: UInt64 = 0x51ED_2026
    private var tempoTimer: Timer?
    private let loadQueue = DispatchQueue(label: "DAWBREAKER.ChopLoad", qos: .userInitiated)
    private let stemQueue = DispatchQueue(label: "DAWBREAKER.ChopStems", qos: .utility)

    deinit { tempoTimer?.invalidate() }

    static func of(_ inst: KitInstance) -> ChopWork {
        if let w = inst.cache["chopWork"] as? ChopWork { return w }
        let w = ChopWork()
        inst.cache["chopWork"] = w
        return w
    }

    // MARK: Values

    /// The tempo the sound is taken to be: ORIGINAL BPM when set, else the one found.
    func bpm(_ inst: KitInstance) -> Double {
        let set = inst.model.values[Chop.bpm]
        return set > 0 ? set : detectedBPM
    }

    /// The song's tempo as the engine last played it.
    private func hostTempo(_ inst: KitInstance) -> Double { (inst.synth?.dsp as? ChopSynth)?.hostTempo ?? 120 }

    /// How fast the sound plays (SYNC: song tempo / sound tempo × SPEED, else 1) and its KEY SHIFT.
    private func wanted(_ inst: KitInstance) -> (ratio: Double, semitones: Int) {
        let v = inst.model.values
        var ratio = 1.0
        let b = bpm(inst)
        if v[Chop.sync] >= 0.5, b > 0 {
            ratio = hostTempo(inst) / b * Chop.speed(Int(v[Chop.speedIndex].rounded()))
            ratio = (ratio * 10_000).rounded() / 10_000
        }
        return (ratio, Int(v[Chop.key].rounded()))
    }

    // MARK: Loading

    /// A sound was imported: it replaces the last one, the pads empty and KEY SHIFT / ORIGINAL BPM reset.
    func take(_ inst: KitInstance, file: String, name: String) {
        inst.model.setMany("load sample") { v, x in
            x.strings["file"] = file
            x.strings["name"] = name
            v[Chop.bpm] = QuickSamplerHost.tempo(fromName: name) ?? 0
            v[Chop.key] = 0
            v[Chop.selected] = 1
            Chop.place([], into: &v)
        }
    }

    /// After every edit, restore or automation move: load what is missing, render what changed.
    func update(_ inst: KitInstance) {
        let file = inst.model.extras.strings["file"] ?? ""
        let r = inst.sampleRate
        let want = "\(file)@\(r)"
        if want != loaded {
            loaded = want
            load(inst, file: file, name: inst.model.extras.strings["name"] ?? "", rate: r)
            return
        }
        refresh(inst)
        watchTempo(inst)
    }

    private func load(_ inst: KitInstance, file: String, name: String, rate r: Double) {
        generation += 1
        let gen = generation
        rate = r
        mix = nil; stemBuffers = []; onsets = []; playingKey = ""
        overview = ChopSlicer.Overview(); detectedBPM = 0; key = nil; stems = .none; seconds = 0
        guard !file.isEmpty else {
            busy = nil
            inst.hand(ChopEmpty())
            return
        }
        busy = "LOADING \(name.uppercased())…"
        loadQueue.async { [weak self, weak inst] in
            let buffer = AudioClipStore.decode(QuickSamplerHost.fileURL(file), to: r, toFile: true)
            let analysis = buffer.map { ChopAudio.analyse($0, sampleRate: r) }
            DispatchQueue.main.async {
                guard let self, let inst, self.generation == gen else { return }
                guard let buffer, let analysis else {
                    self.busy = SampleReferences.shared.missingNote(fileName: file, name: name, missing: "MISSING: \(name)").uppercased()
                    return
                }
                self.mix = buffer
                self.onsets = analysis.onsets
                self.overview = analysis.overview
                self.detectedBPM = analysis.bpm
                self.key = analysis.key
                self.seconds = Double(buffer.frames) / r
                self.busy = nil
                // A new sound with empty pads: FIND chops it once.
                let values = inst.model.values
                if self.autoChopped != file, !(0..<Chop.padCount).contains(where: { Chop.isSet(values, pad: $0) }) {
                    self.findSamples(inst)
                }
                self.autoChopped = file
                self.refresh(inst)
                self.watchTempo(inst)
                self.split(inst, file: file, generation: gen)
            }
        }
    }

    /// The four stems: read when they exist, else split (once per sound, kept in the Audio folder).
    private func split(_ inst: KitInstance, file: String, generation gen: Int) {
        stems = ChopAudio.stemsExist(file) ? .splitting(1) : .splitting(0)
        let r = rate
        stemQueue.async { [weak self, weak inst] in
            var last = -1
            let result = ChopAudio.separate(file) { f in
                let p = Int(f * 100)
                guard p != last else { return }
                last = p
                DispatchQueue.main.async { if let self, self.generation == gen { self.stems = .splitting(f) } }
            }
            let buffers = result.ok ? ChopAudio.stemURLs(file).compactMap { AudioClipStore.decode($0, to: r, toFile: true) } : []
            DispatchQueue.main.async {
                guard let self, let inst, self.generation == gen else { return }
                guard result.ok, buffers.count == 4 else { self.stems = .failed; return }
                self.stemBuffers = buffers
                self.stems = .ready(model: result.model || FileManager.default.fileExists(atPath: ChopAudio.modelMarker(file).path))
                if result.model { FileManager.default.createFile(atPath: ChopAudio.modelMarker(file).path, contents: Data()) }
                self.playingKey = ""
                self.refresh(inst)
            }
        }
    }

    /// Hands the voices the sound for the KEY SHIFT and SYNC wanted now (rendered in the background
    /// when either moves it).
    private func refresh(_ inst: KitInstance) {
        guard let mix else { return }
        let w = wanted(inst)
        let key = "\(w.ratio)|\(w.semitones)|\(stemBuffers.count)"
        guard key != playingKey else { return }
        playingKey = key
        shiftGeneration += 1
        let gen = shiftGeneration
        let sources = [mix] + stemBuffers
        if abs(w.ratio - 1) < 0.0005 && w.semitones == 0 {
            busy = nil
            inst.hand(ChopWork.source(sources))
            return
        }
        let names = ["mix"] + Chop.stemKeys
        let base = ((inst.model.extras.strings["file"] ?? "x") as NSString).deletingPathExtension
        let r = rate
        busy = w.semitones != 0 ? "SHIFTING KEY \(w.semitones > 0 ? "+" : "")\(w.semitones)…" : "SYNCING TEMPO…"
        loadQueue.async { [weak self, weak inst] in
            var out: [ClipBuffer] = []
            for (i, b) in sources.enumerated() {
                // A newer setting is waiting: stop here.
                guard let self, self.shiftLock.withLock({ self.latestShift == gen }) else { return }
                out.append(ChopAudio.shifted(b, name: "\(base)-\(names[i])", sampleRate: r, ratio: w.ratio, semitones: w.semitones) ?? b)
            }
            DispatchQueue.main.async {
                guard let self, let inst, self.shiftGeneration == gen else { return }
                self.busy = nil
                inst.hand(ChopWork.source(out))
            }
        }
    }

    private static func source(_ buffers: [ClipBuffer]) -> AnyObject {
        let data = buffers.map { KitSampleData(left: UnsafePointer($0.left), right: UnsafePointer($0.right), frames: $0.frames, owner: $0, name: "") }
        guard let first = data.first else { return ChopEmpty() }
        return ChopSource(mix: first, stems: Array(data.dropFirst())) ?? ChopEmpty()
    }

    /// SYNC follows the song's tempo: checked twice a second while it is on.
    private func watchTempo(_ inst: KitInstance) {
        let on = inst.model.values[Chop.sync] >= 0.5
        if on, tempoTimer == nil {
            let t = Timer(timeInterval: 0.5, repeats: true) { [weak self, weak inst] timer in
                guard let self, let inst else { timer.invalidate(); return }
                self.refresh(inst)
            }
            RunLoop.main.add(t, forMode: .common)
            tempoTimer = t
        } else if !on {
            tempoTimer?.invalidate()
            tempoTimer = nil
        }
    }

    // MARK: Face actions

    private var frames: Int { mix?.frames ?? 0 }

    /// FIND: chops at the strongest starts (as many as FIND).
    func findSamples(_ inst: KitInstance) {
        guard frames > 0 else { return }
        let count = Int(inst.model.values[Chop.find].rounded())
        place(inst, "Find Samples", ChopSlicer.find(onsets, frames: frames, sampleRate: rate, bpm: bpm(inst), count: count))
    }

    /// RANDOM: chops at random starts.
    func randomChops(_ inst: KitInstance) {
        guard frames > 0 else { return }
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        let count = Int(inst.model.values[Chop.find].rounded())
        place(inst, "Random Chops", ChopSlicer.random(onsets, frames: frames, sampleRate: rate, bpm: bpm(inst), count: count, seed: seed))
    }

    /// SLICER: equal slices from the selected pad's start.
    func slice(_ inst: KitInstance) {
        guard frames > 0 else { return }
        let v = inst.model.values
        let pad = Int(v[Chop.selected].rounded()) - 1
        let from = Chop.isSet(v, pad: pad) ? v[Chop.padIndex(pad, .start)] : 0
        let cuts = ChopSlicer.slicer(from: from, frames: frames, sampleRate: rate, bpm: bpm(inst),
                                     count: Chop.sliceCount(Int(v[Chop.slices].rounded())), beats: Chop.sliceBeats(Int(v[Chop.sliceLen].rounded())))
        place(inst, "Slicer", cuts)
    }

    func clearPads(_ inst: KitInstance) { place(inst, "Clear Pads", []) }

    private func place(_ inst: KitInstance, _ label: String, _ cuts: [ChopCut]) {
        inst.model.setMany(label) { v, _ in
            Chop.place(cuts, into: &v)
            v[Chop.selected] = 1
        }
    }

    /// Sets the selected pad's chop: a new cue at `fraction`, running to the next pad's cue (or a phrase).
    func setCue(_ inst: KitInstance, pad: Int, at fraction: Double) {
        guard frames > 0 else { return }
        let v = inst.model.values
        let f = min(max(fraction, 0), 1)
        let starts = (0..<Chop.padCount).filter { $0 != pad && Chop.isSet(v, pad: $0) }.map { v[Chop.padIndex($0, .start)] }
        let phrase = Double(ChopSlicer.phraseFrames(bpm: bpm(inst), sampleRate: rate)) / Double(frames)
        let next = starts.filter { $0 > f + 0.0001 }.min() ?? 1
        let end = min(next, f + phrase * 2, 1)
        inst.model.setMany("Set Cue") { v, _ in
            v[Chop.padIndex(pad, .start)] = f
            v[Chop.padIndex(pad, .end)] = max(end, min(1, f + 0.001))
            v[Chop.selected] = Double(pad + 1)
        }
    }

    /// ½× / 2× the tempo (a tempo found at double or half speed).
    func scaleBPM(_ inst: KitInstance, by k: Double) {
        let b = bpm(inst)
        guard b > 0 else { return }
        inst.model.setMany(k > 1 ? "Double BPM" : "Half BPM") { v, _ in v[Chop.bpm] = min(300, max(1, (b * k * 100).rounded() / 100)) }
    }

    /// KEY SHIFT that puts the sound in the song's key (the nearest way, relative major / minor alike).
    func matchKey(_ inst: KitInstance, song: MusicalKey) {
        guard let k = key else { return }
        // Compare relative majors: a minor key's relative major is 3 semitones up.
        let from = (k.root + (k.minor ? 3 : 0)) % 12
        let to = (song.root + (song.minor ? 3 : 0)) % 12
        var shift = (to - from + 12) % 12
        if shift > 6 { shift -= 12 }
        inst.model.setMany("Match Key") { v, _ in v[Chop.key] = Double(shift) }
    }

    /// The pad's colour on the face: the overview's hue across its chop.
    func hue(start: Double, end: Double) -> Float? {
        let n = overview.hues.count
        guard n > 0, end > start else { return nil }
        let a = min(max(Int(start * Double(n)), 0), n - 1), b = min(max(Int(end * Double(n)), a + 1), n)
        var sum: Float = 0, weight: Float = 0
        for i in a..<b { sum += overview.hues[i] * overview.peaks[i]; weight += overview.peaks[i] }
        return weight > 0 ? sum / weight : nil
    }
}

extension ChopSynth {
    /// The song's tempo as the engine last played it (main thread reads a whole word).
    var hostTempo: Double { clock?.tempo ?? 120 }
}

extension ChopAudio {
    /// An empty file next to the stems saying the stem model made them (the face says so).
    static func modelMarker(_ file: String) -> URL {
        let base = (file as NSString).deletingPathExtension
        return audioFolder.appendingPathComponent(".Chop-\(base)-model")
    }
}
