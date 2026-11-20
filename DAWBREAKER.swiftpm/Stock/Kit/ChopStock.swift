// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import SwiftUI

// MARK: - KARATE SAMPLER as a stock instrument
//
// The kit definition (parameters, face, DSP) and the work behind the face. A sound comes in from
// IMPORT AUDIO or a Library drop (copied into the Audio folder like every sampler's), then, off
// the main thread and once per sound:
//   1. it is decoded (mapped from a file, so a whole song costs little memory), its tempo, key,
//      onsets and coloured overview are found, and, the first time, FIND chops it onto bank 1;
//   2. when STEM SEPARATION is pressed (or the stems were split before), it is split into its four
//      stems (Engine/ChopAudio.swift), which then switch on and off at once; the first time, every bank is chopped from its own stem (1 MELODY, 2 VOCALS, 3 BASS,
//      4 DRUMS: `chopStems`), each stem's own onsets and colours found first;
//   3. KEY SHIFT or SYNC (the song's tempo over the sound's, × SPEED) renders the sound and its
//      stems again, and the voices move over to the render where they are.
// While a step runs the pads already play what is there. The tempo found, the key and the stems
// are never saved in the song: the stems are files named after the sound, the rest is found again.

extension KitInstruments {
    static let chop: KitDefinition = {
        var stems: [KitControl] = [.toggle("chop.stems")]
        for k in Chop.stemKeys { stems += [.toggle("chop.\(k)On"), .knob("chop.\(k)")] }
        let d = KitDefinition(typeID: Chop.typeID, name: "KARATE SAMPLER",
                              subtitle: "Stem sampler · split, chop and play any sound on 4 banks of 16 pads",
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

/// What KARATE SAMPLER knows about its sound beyond the saved state. One per instance (kept in the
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
    /// Each stem's coloured overview (VOCALS, MELODY, BASS, DRUMS), once split.
    @Published private(set) var stemOverviews: [ChopSlicer.Overview] = []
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
    private var stemOnsets: [[ChopOnset]] = []
    private var rate = 48_000.0
    private var generation = 0 {
        didSet { let g = generation; generationLock.withLock { latestGeneration = g } }
    }
    /// The newest sound, for a split running in the background to stop early on (under the lock).
    private let generationLock = NSLock()
    private var latestGeneration = 0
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

    /// A sound was imported: it replaces the last one, every bank empties and plays the whole
    /// sound again, bank 1 shows, and KEY SHIFT / ORIGINAL BPM reset.
    func take(_ inst: KitInstance, file: String, name: String) {
        inst.model.setMany("load sample") { v, x in
            x.strings["file"] = file
            x.strings["name"] = name
            x.strings.removeValue(forKey: ChopWork.stemChopsKey)
            v[Chop.bpm] = QuickSamplerHost.tempo(fromName: name) ?? 0
            v[Chop.key] = 0
            v[Chop.selected] = 1
            v[Chop.bankIndex] = 1
            for i in Chop.bankSource { v[i] = 0 }
            Chop.place([], into: &v)
        }
    }

    /// The state's extra naming the sound whose stems were chopped onto the banks (once per sound).
    static let stemChopsKey = "stemChops"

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
        mix = nil; stemBuffers = []; onsets = []; stemOnsets = []; playingKey = ""
        overview = ChopSlicer.Overview(); stemOverviews = []; detectedBPM = 0; key = nil; stems = .none; seconds = 0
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
                // A new sound with empty pads: FIND chops it onto bank 1 once.
                let values = inst.model.values
                if self.autoChopped != file, !(0..<Chop.padCount).contains(where: { Chop.isSet(values, pad: $0) }) {
                    self.place(inst, "Find Samples", ChopSlicer.find(analysis.onsets, frames: buffer.frames, sampleRate: r,
                                                                     bpm: self.bpm(inst), count: Chop.bankSize), bank: 0)
                }
                self.autoChopped = file
                self.refresh(inst)
                self.watchTempo(inst)
                // Stems split before are read back (no AI); a new sound waits for STEM SEPARATION.
                if ChopAudio.stemsExist(file) { self.split(inst, file: file, generation: gen) }
            }
        }
    }

    /// Whether the face offers STEM SEPARATION: a sound is loaded and has no stems yet.
    var canSeparate: Bool {
        guard mix != nil else { return false }
        switch stems { case .none, .failed: return true; default: return false }
    }

    /// STEM SEPARATION on the face: splits the sound into its four stems. The stem model loads
    /// for this split only (Engine/StemSeparatorAI.swift).
    func separateStems(_ inst: KitInstance) {
        let file = inst.model.extras.strings["file"] ?? ""
        guard !file.isEmpty, canSeparate else { return }
        split(inst, file: file, generation: generation)
    }

    /// The four stems: read when they exist, else split (once per sound, kept in the Audio folder).
    /// One split at a time across every KARATE SAMPLER; a split whose sound was replaced stops. Each
    /// stem's onsets and colours are found here too, off the main thread.
    private func split(_ inst: KitInstance, file: String, generation gen: Int) {
        stems = ChopAudio.stemsExist(file) ? .splitting(1) : .splitting(0)
        let r = rate
        let lock = generationLock
        ChopAudio.splitQueue.async { [weak self, weak inst] in
            let current: () -> Bool = { [weak self] in
                guard let self else { return false }
                return lock.withLock { self.latestGeneration == gen }
            }
            guard current() else { return }
            var last = -1
            let result = ChopAudio.separate(file, progress: { f in
                let p = Int(f * 100)
                guard p != last else { return }
                last = p
                DispatchQueue.main.async { if let self, self.generation == gen { self.stems = .splitting(f) } }
            }, keepGoing: current)
            guard current() else { return }
            let buffers = result.ok ? ChopAudio.stemURLs(file).compactMap { AudioClipStore.decode($0, to: r, toFile: true) } : []
            let analyses = buffers.count == 4 ? buffers.map { ChopAudio.analyseStem($0, sampleRate: r) } : []
            DispatchQueue.main.async {
                guard let self, let inst, self.generation == gen else { return }
                guard result.ok, buffers.count == 4, analyses.count == 4 else { self.stems = .failed; return }
                self.stemBuffers = buffers
                self.stemOnsets = analyses.map(\.onsets)
                self.stemOverviews = analyses.map(\.overview)
                self.stems = .ready(model: result.model || FileManager.default.fileExists(atPath: ChopAudio.modelMarker(file).path))
                if result.model { FileManager.default.createFile(atPath: ChopAudio.modelMarker(file).path, contents: Data()) }
                self.playingKey = ""
                self.chopStems(inst, file: file)
                self.refresh(inst)
            }
        }
    }

    /// The stems are there for the first time for this sound: every bank is chopped from its own
    /// stem (1 MELODY, 2 VOCALS, 3 BASS, 4 DRUMS), 16 chops each at the stem's strongest starts.
    /// Once per sound (the state remembers it), so later edits are never chopped over.
    private func chopStems(_ inst: KitInstance, file: String) {
        guard inst.model.extras.strings[ChopWork.stemChopsKey] != file, frames > 0, stemOnsets.count == 4 else { return }
        let n = frames, r = rate, b = bpm(inst)
        let cuts: [[ChopCut]] = Chop.stemBanks.map { source in
            ChopSlicer.find(stemOnsets[source - 1], frames: n, sampleRate: r, bpm: b, count: Chop.bankSize)
        }
        inst.model.setMany("Chop Stems") { v, x in
            x.strings[ChopWork.stemChopsKey] = file
            for (bank, source) in Chop.stemBanks.enumerated() {
                v[Chop.bankSource[bank]] = Double(source)
                Chop.place(cuts[bank], into: &v, bank: bank)
            }
            v[Chop.selected] = Double(Chop.pads(ofBank: Chop.shownBank(v)).lowerBound + 1)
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

    /// The sound's length in frames (0 = none).
    var frames: Int { mix?.frames ?? 0 }

    /// The bank shown (0 … 3).
    private func shownBank(_ inst: KitInstance) -> Int { Chop.shownBank(inst.model.values) }

    /// Where the shown bank's chops are found: its stem's onsets, or the whole sound's.
    private func bankOnsets(_ inst: KitInstance) -> [ChopOnset] {
        guard let stem = Chop.stem(ofBank: shownBank(inst), inst.model.values), stem < stemOnsets.count else { return onsets }
        return stemOnsets[stem]
    }

    /// The colours drawn for bank `bank`: its stem's once split, else the whole sound's.
    func bankOverview(_ bank: Int, _ values: [Double]) -> ChopSlicer.Overview {
        guard let stem = Chop.stem(ofBank: bank, values), stem < stemOverviews.count else { return overview }
        return stemOverviews[stem]
    }

    /// The waveform for bank `bank` over the zoomed view, `columns` points across: from the sound
    /// itself once the view is finer than the overview (kept until the view or sound changes),
    /// else nil (the overview is drawn).
    func bankDetail(_ bank: Int, _ values: [Double], zoom: ChopZoom, columns: Int) -> ChopSlicer.Overview? {
        guard zoom.isZoomed, columns > 0 else { return nil }
        let stem = Chop.stem(ofBank: bank, values).flatMap { $0 < stemBuffers.count ? $0 : nil }
        guard let buffer = stem.map({ stemBuffers[$0] }) ?? mix else { return nil }
        let key = DetailKey(buffer: ObjectIdentifier(buffer), lo: zoom.lo, span: zoom.span, columns: columns)
        if let cached = detailCache, cached.key == key { return cached.detail }
        let d = zoom.detail(left: buffer.left, right: buffer.right, frames: buffer.frames, columns: columns,
                            base: bankOverview(bank, values))
        detailCache = (key, d)
        return d
    }

    private struct DetailKey: Equatable {
        let buffer: ObjectIdentifier
        let lo: Double, span: Double
        let columns: Int
    }
    private var detailCache: (key: DetailKey, detail: ChopSlicer.Overview?)?

    /// PLAY: the shown bank's sound from `from` (0 … 1), or stop (nil).
    func preview(_ inst: KitInstance, from: Double?) {
        guard let dsp = inst.synth?.dsp as? ChopSynth else { return }
        dsp.preview(from: from)
        let w = ChopSynth.wake
        inst.mailbox.audition(w.0, w.1, w.2)
    }

    /// FIND: chops at the strongest starts (as many as FIND) onto the shown bank.
    func findSamples(_ inst: KitInstance) {
        guard frames > 0 else { return }
        let count = Int(inst.model.values[Chop.find].rounded())
        place(inst, "Find Samples", ChopSlicer.find(bankOnsets(inst), frames: frames, sampleRate: rate, bpm: bpm(inst), count: count),
              bank: shownBank(inst))
    }

    /// RANDOM: chops at random starts onto the shown bank.
    func randomChops(_ inst: KitInstance) {
        guard frames > 0 else { return }
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        let count = Int(inst.model.values[Chop.find].rounded())
        place(inst, "Random Chops", ChopSlicer.random(bankOnsets(inst), frames: frames, sampleRate: rate, bpm: bpm(inst), count: count, seed: seed),
              bank: shownBank(inst))
    }

    /// SLICER: equal slices from the selected pad's start onto the shown bank.
    func slice(_ inst: KitInstance) {
        guard frames > 0 else { return }
        let v = inst.model.values
        let pad = Int(v[Chop.selected].rounded()) - 1
        let from = Chop.isSet(v, pad: pad) ? v[Chop.padIndex(pad, .start)] : 0
        let cuts = ChopSlicer.slicer(from: from, frames: frames, sampleRate: rate, bpm: bpm(inst),
                                     count: Chop.sliceCount(Int(v[Chop.slices].rounded())), beats: Chop.sliceBeats(Int(v[Chop.sliceLen].rounded())))
        place(inst, "Slicer", Array(cuts.prefix(Chop.bankSize)), bank: shownBank(inst))
    }

    /// CLEAR: the shown bank's pads empty.
    func clearPads(_ inst: KitInstance) { place(inst, "Clear Pads", [], bank: shownBank(inst)) }

    private func place(_ inst: KitInstance, _ label: String, _ cuts: [ChopCut], bank: Int) {
        inst.model.setMany(label) { v, _ in
            Chop.place(cuts, into: &v, bank: bank)
            v[Chop.selected] = Double(Chop.pads(ofBank: bank).lowerBound + 1)
        }
    }

    // MARK: Banks and the typing keyboard

    /// [ / ] and the BANK keys: bank `bank` (0 … 3) shows; the selected pad keeps its place in it.
    func showBank(_ inst: KitInstance, _ bank: Int) {
        let b = min(max(bank, 0), Chop.bankCount - 1)
        let v = inst.model.values
        guard b != Chop.shownBank(v) else { return }
        let local = (Int(v[Chop.selected].rounded()) - 1) % Chop.bankSize
        inst.model.setMany("Bank \(b + 1)") { v, _ in
            v[Chop.bankIndex] = Double(b + 1)
            v[Chop.selected] = Double(b * Chop.bankSize + max(local, 0) + 1)
        }
    }

    /// A bank's SOURCE (0 MIX, 1 … 4 a stem).
    func setSource(_ inst: KitInstance, bank: Int, _ source: Int) {
        let b = min(max(bank, 0), Chop.bankCount - 1)
        inst.model.setMany("Bank \(b + 1) \(Chop.sources[min(max(source, 0), Chop.sources.count - 1)].capitalized)") { v, _ in
            v[Chop.bankSource[b]] = Double(min(max(source, 0), Chop.sources.count - 1))
        }
    }

    /// A pad key (Model/ChopKeys.swift) went down: that pad of the shown bank is selected (so ← / →
    /// move its cut). Returns the note it plays.
    func padKeyDown(_ inst: KitInstance, local: Int) -> Int {
        let pad = Chop.pads(ofBank: shownBank(inst)).lowerBound + min(max(local, 0), Chop.bankSize - 1)
        if Int(inst.model.values[Chop.selected].rounded()) != pad + 1 { inst.model.set("chop.pad", Double(pad + 1)) }
        return Chop.rootNote + pad
    }

    /// ← / →: the selected pad's cut moves one snap step (`beats` at the sound's tempo).
    func moveCut(_ inst: KitInstance, steps: Int, beats: Double, songTempo: Double) {
        guard frames > 0 else { return }
        let b = bpm(inst)
        let step = Chop.snapStep(beats: beats, bpm: b > 0 ? b : songTempo, frames: frames, sampleRate: rate) * Double(steps)
        let pad = Int(inst.model.values[Chop.selected].rounded()) - 1
        var probe = inst.model.values
        guard Chop.moveCut(&probe, pad: pad, by: step) else { return }
        inst.model.setMany("Move Cut") { v, _ in Chop.moveCut(&v, pad: pad, by: step) }
    }

    /// Sets the selected pad's chop: a new cue at `fraction`, running to the next cue of its bank (or a phrase).
    func setCue(_ inst: KitInstance, pad: Int, at fraction: Double) {
        guard frames > 0 else { return }
        let v = inst.model.values
        let f = min(max(fraction, 0), 1)
        let starts = Chop.pads(ofBank: Chop.bank(ofPad: pad)).filter { $0 != pad && Chop.isSet(v, pad: $0) }.map { v[Chop.padIndex($0, .start)] }
        let phrase = Double(ChopSlicer.phraseFrames(bpm: bpm(inst), sampleRate: rate)) / Double(frames)
        let next = starts.filter { $0 > f + 0.0001 }.min() ?? 1
        let end = min(next, f + phrase * 2, 1)
        inst.model.setMany("Set Cue") { v, _ in
            v[Chop.padIndex(pad, .start)] = f
            v[Chop.padIndex(pad, .end)] = max(end, min(1, f + 0.001))
            v[Chop.selected] = Double(pad + 1)
        }
    }

    // MARK: IMPORT LINK

    /// Downloads a link to an audio file into the Audio folder and loads it like an imported file
    /// (Engine/Kit/ChopLink.swift says what counts). A web page, or anything not audio, is refused
    /// with a line on the face; nothing is ever pulled out of a page.
    func importLink(_ inst: KitInstance, _ text: String) {
        guard let url = ChopLink.url(text) else { note("THAT ISN'T A WEB LINK"); return }
        busy = "DOWNLOADING \(ChopLink.name(url).uppercased())…"
        let folder = ChopAudio.audioFolder
        let task = URLSession.shared.downloadTask(with: url) { [weak self, weak inst] temp, response, error in
            // The download's file goes when this returns: move it into the Audio folder first.
            var saved: String? = nil
            var refusal: String? = nil
            if let temp, error == nil, (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true {
                let ext = url.pathExtension.isEmpty ? (response?.suggestedFilename.map { ($0 as NSString).pathExtension } ?? "") : url.pathExtension
                switch ChopLink.kind(mime: response?.mimeType, pathExtension: ext) {
                case .audio(let e):
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let name = "QuickSampler-\(UUID().uuidString).\(e)"
                    let target = folder.appendingPathComponent(name)
                    if (try? FileManager.default.moveItem(at: temp, to: target)) != nil {
                        if (try? AVAudioFile(forReading: target)) != nil { saved = name } else {
                            try? FileManager.default.removeItem(at: target)
                            refusal = ChopLink.refusal(.other)
                        }
                    }
                case let kind:
                    refusal = ChopLink.refusal(kind)
                }
            }
            DispatchQueue.main.async {
                guard let self, let inst else { return }
                self.busy = nil
                if let saved {
                    inst.definition.onImport?(inst, saved, ChopLink.name(url))
                } else {
                    self.note(refusal ?? "COULDN'T DOWNLOAD THAT LINK")
                }
            }
        }
        task.resume()
    }

    /// A line on the face for a few seconds.
    private func note(_ text: String) {
        busy = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            if self?.busy == text { self?.busy = nil }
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

    /// The pad's colour on the face: the hue of its bank's overview across its chop.
    func hue(start: Double, end: Double, in overview: ChopSlicer.Overview) -> Float? {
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
