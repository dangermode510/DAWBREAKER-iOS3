// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Automatic analysis: the background worker
//
// One worker for the whole app (the rules are in Model/AutoAnalysis.swift). Main-thread API:
//   analyse(url)          queue tempo / key / scale for a file (the Library and the arrangement
//                         call it for every sound that comes in); `done` gets the result
//   stems(url)            the file's split stems: from the cache at once, else split now (ahead
//                         of anything else waiting); Stem Separation uses it
//   whenVocalsImprove     the vocal model's pass that follows a split (cleaner VOCALS and
//                         INSTRUMENTAL), told when it lands so the tracks can play it
//   result(url) / status  what is known / running now, for the readouts (Library rows, regions)
// One job runs at a time on one queue, never on the audio thread; work the user asked for runs
// first, at user-initiated priority, the rest at utility priority (AnalysisQueue.next): tempo /
// key (decode at 22.05 kHz mono, about a second of work per file), stem splits (Neural Engine
// model, else the signal-processing splitter), then the vocal model's pass over a split; a vocal
// pass stops and waits again whenever a split the user asked for comes in. Background splits pause while the song
// plays, while recording, when the iPad is hot or in Low Power Mode (`AnalysisGate`). Results
// are cached by file content in Application Support/DAWBREAKER/Analysis (index.json + one folder
// of WAVs per split file), stems kept under a size cap, oldest used dropped first.

final class AudioAnalysisCenter: ObservableObject {
    static let shared = AudioAnalysisCenter()

    /// What a readout shows for a file while work is waiting or running.
    struct Status: Equatable {
        enum Phase: Equatable { case waiting, detecting, splitting, vocals, paused }
        var phase: Phase
        /// 0 … 1 for a split; nil otherwise.
        var fraction: Double?
        var title: String {
            switch phase {
            case .waiting: return "ANALYSIS WAITING"
            case .detecting: return "BPM · KEY"
            case .splitting: return "STEMS"
            case .vocals: return "VOCALS"
            case .paused: return "STEMS PAUSED"
            }
        }
    }

    /// Published on the main thread (progress at most every 5 %).
    @Published private(set) var status: [String: Status] = [:]
    /// Bumped when a result lands, for views that read `result(for:)`.
    @Published private(set) var resultsVersion = 0
    /// A clip's file → the excerpt of it being split for it (`stems(for:shownOn:done:)`).
    @Published private var shownAs: [String: String] = [:]

    /// Stems kept up to this many bytes (oldest used dropped first). Tempo and key always stay.
    static let stemCacheCap: Int64 = 4 << 30

    let folder: URL
    var stemsFolder: URL { folder.appendingPathComponent("Stems", isDirectory: true) }
    private var indexURL: URL { folder.appendingPathComponent("index.json") }

    private var index = AnalysisIndex()
    private var queue = AnalysisQueue()
    private var running: AnalysisQueue.Job? = nil
    private var waiters: [String: [(FileAnalysis?) -> Void]] = [:]
    private var stemWaiters: [String: [(StemSet?, URL?) -> Void]] = [:]
    /// Told when a file's vocal pass ends: the better set, or nil when it didn't run.
    private var vocalWaiters: [String: [(StemSet?, URL?) -> Void]] = [:]
    /// Splits whose vocal pass couldn't run this session (not tried again until the app restarts).
    private var vocalsTried: Set<String> = []
    /// Files whose asked split places VOCALS or INSTRUMENTAL: their vocal pass is asked work too.
    private var vocalsWanted: Set<String> = []
    /// Detect jobs asked for by Find Similar (they measure timbre for sounds analysed before it was).
    private var wantsTimbre: Set<String> = []
    /// Sample Folder bookmarks for queued sounds outside the app (main thread).
    private var scopes: [String: Data] = [:]
    private let worker = DispatchQueue(label: "DAWBREAKER.AutoAnalysis", qos: .utility)
    private let saver = DispatchQueue(label: "DAWBREAKER.AutoAnalysis.save", qos: .utility)
    private var saveArmed = false
    private var lastPathCleanup = -Double.infinity
    private weak var performanceKeys: HeldKeys?
    private var performanceRetryArmed = false

    /// Read by the worker while a split runs (pause / cancel), written on main.
    private let lock = NSLock()
    private var sharedGate = AnalysisGate()
    private var cancelled: Set<String> = []
    /// Set while a vocal pass runs and a split the user asked for waits: the pass stops at its next
    /// chunk and is queued again behind it.
    private var yieldAsked = false

    private var gate = AnalysisGate() {
        didSet {
            lock.lock(); sharedGate = gate; lock.unlock()
            if gate != oldValue { pump() }
        }
    }

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        folder = base.appendingPathComponent("DAWBREAKER/Analysis", isDirectory: true)
        try? FileManager.default.createDirectory(at: stemsFolder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL), let saved = try? JSONDecoder().decode(AnalysisIndex.self, from: data) {
            index = saved
        }
        // Observers don't run in init: the worker's copy is set here.
        gate.thermal = ProcessInfo.processInfo.thermalState.rawValue
        gate.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        sharedGate = gate
        NotificationCenter.default.addObserver(forName: HeldKeys.changed, object: nil, queue: .main) { [weak self] notification in
            guard let self, let keys = notification.object as? HeldKeys else { return }
            self.performanceKeys = keys
            self.updatePerformanceGate()
        }
        for name in [ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.gate.thermal = ProcessInfo.processInfo.thermalState.rawValue
                self?.gate.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        }
    }

    static func key(_ url: URL) -> String { url.standardizedFileURL.path }

    // MARK: Asking

    /// The result for a file already analysed (and unchanged since), else nil.
    func result(for url: URL) -> FileAnalysis? {
        guard let stamp = FileFingerprint.stamp(url) else { return nil }
        return index.analysis(forPath: Self.key(url), stamp: stamp)
    }

    /// Tempo / key / scale for `url`: `done` (main thread) at once when cached, else when found.
    /// Only callers holding verified import/bounce provenance opt into automatic stem work.
    /// The default (including explicit BPM/key detection) is detection only.
    func analyse(_ url: URL, urgent: Bool = false, backgroundStemEligible: Bool = false,
                 done: ((FileAnalysis?) -> Void)? = nil) {
        let path = Self.key(url)
        if let a = result(for: url) {
            done?(a)
        } else {
            if let done { waiters[path, default: []].append(done) }
            queue.add(path, .detect, urgent: urgent)
            if status[path] == nil { status[path] = Status(phase: .waiting) }
        }
        precacheBackgroundStems(url, eligible: backgroundStemEligible)
    }

    /// Cache an eligible file without changing its arrangement or scheduling other work.
    /// A bounce can request just this operation after it is placed.
    func precacheBackgroundStems(_ url: URL, eligible: Bool) {
        let mode = AutoStems.current
        guard eligible, mode.splitsNewFiles else { pump(); return }
        let path = Self.key(url)
        if queue.addBackgroundStems(path, mode: mode, eligible: eligible,
                                    cached: result(for: url)?.stems != nil, running: running),
           status[path] == nil {
            status[path] = Status(phase: .waiting)
        }
        pump()
    }

    /// Find Similar: the sound's result with its timbre (main thread). A sound analysed before
    /// timbre was measured is measured now (its tempo, key and stems are kept). `scope`: the
    /// Sample Folder bookmark a sound outside the app needs to be read.
    func analyseTimbre(_ url: URL, scope: Data?, done: @escaping (FileAnalysis?) -> Void) {
        if let a = result(for: url), a.timbre != nil { done(a); return }
        let path = Self.key(url)
        waiters[path, default: []].append(done)
        wantsTimbre.insert(path)
        if let scope { scopes[path] = scope }
        if !queue.contains(path, .detect) { queue.add(path, .detect) }
        if status[path] == nil { status[path] = Status(phase: .waiting) }
        pump()
    }

    /// Every result known by path, unchecked against the file (main thread; for the Library's
    /// filters, which read many sounds at once).
    func knownResults() -> [String: FileAnalysis] {
        var out: [String: FileAnalysis] = [:]
        out.reserveCapacity(index.paths.count)
        for (path, e) in index.paths {
            if let a = index.files[e.hash], a.version == FileAnalysis.currentVersion { out[path] = a }
        }
        return out
    }

    /// The file's stems (main thread): at once when split before, else split now, ahead of the
    /// rest. `done` gets the set and its folder, or nil when the split failed. `vocalsAsked`: the
    /// vocal pass that follows runs as asked work (else in the background, like Split in Background).
    func stems(for url: URL, vocalsAsked: Bool = true, done: @escaping (StemSet?, URL?) -> Void) {
        let path = Self.key(url)
        if vocalsAsked { vocalsWanted.insert(path) }
        if let hash = hashIfKnown(url), let set = index.files[hash]?.stems, stemsExist(set, hash: hash) {
            index.files[hash]?.lastUsed = Date().timeIntervalSince1970
            armSave()
            queueVocals(path, set: set, hash: hash, urgent: vocalsWanted.remove(path) != nil)
            done(set, stemsFolder.appendingPathComponent(hash, isDirectory: true))
            pump()
            return
        }
        stemWaiters[path, default: []].append(done)
        queue.add(path, .stems, urgent: true)
        if status[path] == nil { status[path] = Status(phase: .waiting) }
        askRunningVocalsToYield()
        pump()
    }

    /// After Stem Separation placed `url`'s stems: `done` (main thread) gets the set with the vocal
    /// model's VOCALS and INSTRUMENTAL once its pass lands (nil if it couldn't run). False when no
    /// pass is coming (the set has it already, or the model can't run). `shownOn`: the clip a
    /// cycle excerpt was cut from, which shows the pass's progress.
    @discardableResult
    func whenVocalsImprove(_ url: URL, shownOn: URL? = nil, done: @escaping (StemSet?, URL?) -> Void) -> Bool {
        let path = Self.key(url)
        guard queue.contains(path, .vocals) || (running?.path == path && running?.work == .vocals) else { return false }
        let shown = shownOn.map(Self.key)
        if let shown { shownAs[shown] = path }
        vocalWaiters[path, default: []].append { [weak self] set, folder in
            if let shown { self?.shownAs[shown] = nil }
            done(set, folder)
        }
        return true
    }

    /// Queues the vocal pass for a set made without the current vocal model.
    private func queueVocals(_ path: String, set: StemSet, hash: String, urgent: Bool) {
        guard let tag = VocalStemsAI.tag, set.vocalModel != tag, !vocalsTried.contains(hash),
              !(running?.path == path && running?.work == .vocals) else { return }
        queue.add(path, .vocals, urgent: urgent)
        if status[path] == nil { status[path] = Status(phase: .waiting) }
    }

    private func askRunningVocalsToYield() {
        guard running?.work == .vocals else { return }
        lock.lock(); yieldAsked = true; lock.unlock()
    }

    /// The same, for a file made only to be split (Stem Separation's cycle excerpt): its
    /// progress shows on the clip it was cut from (`shownOn`) until `done`.
    func stems(for url: URL, shownOn: URL, vocalsAsked: Bool = true, done: @escaping (StemSet?, URL?) -> Void) {
        let shown = Self.key(shownOn)
        shownAs[shown] = Self.key(url)
        stems(for: url, vocalsAsked: vocalsAsked) { [weak self] set, folder in
            self?.shownAs[shown] = nil
            done(set, folder)
        }
    }

    /// What a clip's readout shows: its own file's work, else the work on an excerpt of it.
    func shownStatus(_ url: URL) -> Status? {
        let path = Self.key(url)
        return status[path] ?? shownAs[path].flatMap { status[$0] }
    }

    /// Is a split of this file waiting or running?
    func isSplitting(_ url: URL) -> Bool {
        let path = Self.key(url)
        return queue.contains(path, .stems) || (running?.path == path && running?.work == .stems)
    }

    /// Drops the file's waiting work and stops a running split of it.
    func cancel(_ url: URL) {
        let path = Self.key(url)
        queue.cancel(path)
        if running?.path == path { lock.lock(); cancelled.insert(path); lock.unlock() }
        if running?.path != path { status[path] = nil }
        waiters[path]?.forEach { $0(nil) }
        waiters[path] = nil
        stemWaiters[path]?.forEach { $0(nil, nil) }
        stemWaiters[path] = nil
        vocalWaiters[path]?.forEach { $0(nil, nil) }
        vocalWaiters[path] = nil
        vocalsWanted.remove(path)
    }

    /// The transport (Session): background splits wait while the song plays or records.
    func transport(playing: Bool, recording: Bool) {
        gate.playing = playing
        gate.recording = recording
    }

    /// Live input is independent of transport state. One timer after the final release,
    /// not one timer per key; the worker observes the same gate between split segments.
    private func updatePerformanceGate() {
        let state = performanceKeys?.performanceStatus()
        let active = state?.active ?? false
        if gate.performing != active { gate.performing = active }
        // Also recheck a held key occasionally, so destroying a temporary MIDI source or
        // switching projects without a release cannot leave background work stuck forever.
        guard active, !performanceRetryArmed else { return }
        let delay = state?.resumeAfter ?? HeldKeys.performanceTail
        performanceRetryArmed = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.01) { [weak self] in
            guard let self else { return }
            self.performanceRetryArmed = false
            self.updatePerformanceGate()
        }
    }

    // MARK: The cache's size

    var stemCacheBytes: Int64 { index.stemBytes }

    /// Settings › App › AI Models › Clear Stem Cache. Tempo and key stay.
    func clearStems() {
        let keep = running.map { Set([index.paths[$0.path]?.hash].compactMap { $0 }) } ?? []
        for hash in index.files.keys where index.files[hash]?.stems != nil && !keep.contains(hash) {
            try? FileManager.default.removeItem(at: stemsFolder.appendingPathComponent(hash, isDirectory: true))
            index.files[hash]?.stems = nil
        }
        armSave()
        resultsVersion += 1
    }

    private func hashIfKnown(_ url: URL) -> String? {
        guard let stamp = FileFingerprint.stamp(url) else { return nil }
        return index.hash(forPath: Self.key(url), stamp: stamp)
    }

    private func stemsExist(_ set: StemSet, hash: String) -> Bool {
        let dir = stemsFolder.appendingPathComponent(hash, isDirectory: true)
        return set.files.allSatisfy { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) }
    }

    // MARK: Running (main thread picks, the worker works)

    private func pump() {
        guard running == nil else { return }
        let g = gate
        guard let job = queue.next(stemsMayRun: { g.stemsMayRun(urgent: $0) }) else { return }
        if job.work == .detect && !g.detectMayRun { return }
        queue.remove(job)
        let url = URL(fileURLWithPath: job.path)
        // A Sample Folder sound is read inside its folder's access (Find Similar measures them).
        let scope = scopes.removeValue(forKey: job.path)
        let timbreAsked = wantsTimbre.remove(job.path) != nil
        // Already done meanwhile (another path with the same content, an earlier job)?
        if job.work == .detect, let a = result(for: url), a.timbre != nil || !timbreAsked { finishDetect(job.path, a); pump(); return }
        running = job
        let phase: Status.Phase
        switch job.work {
        case .detect: phase = .detecting
        case .stems: phase = .splitting
        case .vocals: phase = .vocals
        }
        status[job.path] = Status(phase: phase, fraction: job.work == .detect ? nil : 0)
        lock.lock(); yieldAsked = false; lock.unlock()
        let knownHash = hashIfKnown(url)
        let cached = knownHash.flatMap { index.files[$0] }
        let stemsFolder = self.stemsFolder
        // What the user asked for runs on the performance cores; background work at utility.
        worker.async(qos: job.urgent ? .userInitiated : .utility) { [weak self] in
            guard let self else { return }
            let opened = scope.flatMap(Self.openScope)
            defer { opened?.stopAccessingSecurityScopedResource() }
            let stop = { self.isCancelled(job.path) }
            guard let stamp = FileFingerprint.stamp(url),
                  let hash = knownHash ?? FileFingerprint.hash(url, cancelled: stop) else {
                DispatchQueue.main.async { self.ended(job, hash: nil, stamp: nil, analysis: nil) }
                return
            }
            // The same content analysed under another path: reuse it.
            var analysis = knownHash == nil ? DispatchQueue.main.sync { self.index.files[hash] } : cached
            if analysis?.version != FileAnalysis.currentVersion { analysis = nil }
            // Stems whose files were removed (Clear, or by hand) are split again.
            if let set = analysis?.stems, !self.stemsExist(set, hash: hash) { analysis?.stems = nil }
            switch job.work {
            case .detect:
                if analysis == nil { analysis = Self.detect(url) }
                else if analysis?.timbre == nil { analysis?.timbre = Self.measureTimbre(url) }
            case .stems:
                if analysis == nil { analysis = Self.detect(url) }
                if analysis?.stems == nil, var a = analysis {
                    a.stems = self.split(url, hash: hash, folder: stemsFolder, path: job.path, urgent: job.urgent)
                    analysis = a
                }
            case .vocals:
                if let set = analysis?.stems,
                   let better = self.refineVocals(url, set: set, hash: hash, folder: stemsFolder, path: job.path, urgent: job.urgent) {
                    analysis?.stems = better
                }
            }
            analysis?.lastUsed = Date().timeIntervalSince1970
            DispatchQueue.main.async { self.ended(job, hash: hash, stamp: stamp, analysis: analysis) }
        }
    }

    private func isCancelled(_ path: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled.contains(path)
    }

    private func ended(_ job: AnalysisQueue.Job, hash: String?, stamp: FileStamp?, analysis: FileAnalysis?) {
        running = nil
        lock.lock()
        let wasCancelled = cancelled.remove(job.path) != nil
        let yielded = yieldAsked && job.work == .vocals
        yieldAsked = false
        lock.unlock()
        if let hash, let stamp, let analysis, !wasCancelled {
            index.paths[job.path] = AnalysisIndex.PathEntry(stamp: stamp, hash: hash)
            // Keep a split made meanwhile under the same content.
            var merged = analysis
            if merged.stems == nil { merged.stems = index.files[hash]?.stems }
            index.files[hash] = merged
            trimStemCache(keep: [hash])
            armSave()
            resultsVersion += 1
        }
        let found = wasCancelled ? nil : analysis
        switch job.work {
        case .detect:
            finishDetect(job.path, found)
        case .stems:
            if found != nil { finishDetect(job.path, found) }
            let set = found?.stems
            let dir = hash.map { stemsFolder.appendingPathComponent($0, isDirectory: true) }
            // The vocal pass is queued before the waiters hear, so they can ask to be told when it lands.
            let asked = vocalsWanted.remove(job.path) != nil && job.urgent
            if let set, let hash { queueVocals(job.path, set: set, hash: hash, urgent: asked) }
            stemWaiters[job.path]?.forEach { $0(set, set == nil ? nil : dir) }
            stemWaiters[job.path] = nil
        case .vocals:
            let set = found?.stems
            let improved = set != nil && set?.vocalModel == VocalStemsAI.tag
            if yielded && !wasCancelled && !improved {
                // Made way for an asked split: back in the queue, its waiters still waiting.
                queue.add(job.path, .vocals, urgent: job.urgent)
            } else {
                if !improved, let hash { vocalsTried.insert(hash) }
                let dir = hash.map { stemsFolder.appendingPathComponent($0, isDirectory: true) }
                vocalWaiters[job.path]?.forEach { $0(improved ? set : nil, improved ? dir : nil) }
                vocalWaiters[job.path] = nil
            }
        }
        let more = queue.contains(job.path, .stems) || queue.contains(job.path, .vocals)
        status[job.path] = more ? Status(phase: .waiting) : nil
        pump()
    }

    private func finishDetect(_ path: String, _ a: FileAnalysis?) {
        waiters[path]?.forEach { $0(a) }
        waiters[path] = nil
        if !queue.contains(path, .stems) && !queue.contains(path, .vocals) && running?.path != path { status[path] = nil }
    }

    private func trimStemCache(keep: Set<String>) {
        for hash in index.stemsToDrop(cap: Self.stemCacheCap, keep: keep) {
            try? FileManager.default.removeItem(at: stemsFolder.appendingPathComponent(hash, isDirectory: true))
            index.files[hash]?.stems = nil
        }
    }

    /// One index write per burst of results, off the main thread. Paths whose files are gone are
    /// forgotten then.
    private func armSave() {
        guard !saveArmed else { return }
        saveArmed = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            self.saveArmed = false
            let snapshot = self.index
            let url = self.indexURL
            // Rechecking every known file on every save competes with live audio for I/O.
            // Fingerprint validation still detects stale paths on access.
            let now = ProcessInfo.processInfo.systemUptime
            let sweep = !self.gate.performing && !self.gate.playing && !self.gate.recording && now - self.lastPathCleanup >= 300
            if sweep { self.lastPathCleanup = now }
            self.saver.async {
                var tidy = snapshot
                if sweep { tidy.forgetPaths { !FileManager.default.fileExists(atPath: $0) } }
                if let data = try? JSONEncoder().encode(tidy) { try? data.write(to: url, options: .atomic) }
            }
        }
    }

    // MARK: The work (worker queue)

    /// Tempo, key and scale of a file (nil when it can't be read).
    static func detect(_ url: URL) -> FileAnalysis? {
        // Into a mapped clip file when it is big (Engine/ClipMemory.swift): a long song never sits
        // whole in the app's memory.
        guard let decoded = AudioClipStore.decode(url, to: 22050, toFile: true) else { return nil }
        var a = FileAnalysis()
        a.seconds = Double(decoded.frames) / 22050
        let mono = AudioAnalysis.monoDecimated(left: decoded.left, right: decoded.right, frames: decoded.frames,
                                               sampleRate: 22050, maxSeconds: FileAnalysis.keySeconds)
        guard !mono.samples.isEmpty else { return a }
        if a.seconds >= FileAnalysis.minimumTempoSeconds,
           let t = AudioAnalysis.tempo(Array(mono.samples.prefix(Int(FileAnalysis.tempoSeconds * mono.rate))), sampleRate: mono.rate),
           t.confidence > FileAnalysis.minimumTempoConfidence {
            a.tempo = AudioAnalysis.loopCorrected(t.bpm, seconds: a.seconds, beatsPerBar: 4)
            a.tempoConfidence = t.confidence
        }
        a.timbre = SoundTimbre.features(mono.samples, rate: mono.rate, totalSeconds: a.seconds)
        if let k = AudioAnalysis.key(mono.samples, sampleRate: mono.rate), k.correlation > FileAnalysis.minimumKeyCorrelation {
            a.keyRoot = k.root
            a.minor = k.minor
            a.scaleID = k.scaleID
            a.keyCorrelation = k.correlation
        }
        return a
    }

    /// A Sample Folder opened from its bookmark for one job (stopped by the caller), or nil.
    private static func openScope(_ bookmark: Data) -> URL? {
        var stale = false
        guard let root = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale),
              root.startAccessingSecurityScopedResource() else { return nil }
        return root
    }

    /// The timbre alone, for a file analysed before timbre was measured (the same decode as `detect`).
    static func measureTimbre(_ url: URL) -> [Double]? {
        guard let decoded = AudioClipStore.decode(url, to: 22050, toFile: true), decoded.frames > 0 else { return nil }
        let mono = AudioAnalysis.monoDecimated(left: decoded.left, right: decoded.right, frames: decoded.frames,
                                               sampleRate: 22050, maxSeconds: SoundTimbre.seconds)
        return SoundTimbre.features(mono.samples, rate: mono.rate, totalSeconds: Double(decoded.frames) / 22050)
    }

    /// The worker's pause / stop / make-way test for a running split or vocal pass, asked between
    /// segments: false stops the job (cancelled, or a vocal pass making way for an asked split);
    /// while the gate is shut it waits, the readout saying PAUSED.
    private func keepGoing(path: String, urgent: Bool, phase: Status.Phase) -> () -> Bool {
        { [weak self] in
            guard let self else { return false }
            var paused = false
            while true {
                if self.isCancelled(path) { return false }
                self.lock.lock()
                let open = self.sharedGate.stemsMayRun(urgent: urgent)
                let yields = phase == .vocals && self.yieldAsked
                self.lock.unlock()
                if yields { return false }
                if open { break }
                if !paused {
                    paused = true
                    DispatchQueue.main.async { if self.running?.path == path { self.status[path]?.phase = .paused } }
                }
                Thread.sleep(forTimeInterval: 0.25)
            }
            if paused { DispatchQueue.main.async { if self.running?.path == path { self.status[path]?.phase = phase } } }
            return true
        }
    }

    /// The readout's progress for a running job, at most every 5 %.
    private func progress(path: String, phase: Status.Phase) -> (Double) -> Void {
        var lastStep = -1
        return { [weak self] f in
            let step = Int(f * 20)
            guard step != lastStep else { return }
            lastStep = step
            DispatchQueue.main.async {
                guard let self, self.running?.path == path else { return }
                self.status[path] = Status(phase: phase, fraction: f)
            }
        }
    }

    /// Splits the whole file into its stems plus an instrumental, in `folder/<hash>/`: the stem
    /// model's six (else the signal-processing splitter's five). The vocal model's pass is a job
    /// of its own after this one (`refineVocals`), so the stems reach the tracks without waiting
    /// for it. Pauses between segments while the gate is shut; stops when the job is cancelled.
    private func split(_ url: URL, hash: String, folder: URL, path: String, urgent: Bool) -> StemSet? {
        let rate = DemucsStems.sampleRate
        guard let source = AudioClipStore.decode(url, to: rate, toFile: true), source.frames > 0 else { return nil }
        let dir = folder.appendingPathComponent(hash, isDirectory: true)
        let temp = folder.appendingPathComponent(hash + ".part", isDirectory: true)
        try? FileManager.default.removeItem(at: temp)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        let progress = progress(path: path, phase: .splitting)
        let keepGoing = keepGoing(path: path, urgent: urgent, phase: .splitting)
        var names: [String] = []
        var byAI = false
        var ok = false
        // The stem model: its six sources, then all but vocals as the instrumental.
        if DemucsStems.enabled, DemucsStems.loader.isBundled {
            let sources = ["VOCALS", "DRUMS", "BASS", "GUITAR", "PIANO", "OTHER"]
            let outs = sources.map { [$0] } + [["DRUMS", "BASS", "GUITAR", "PIANO", "OTHER"]]
            let all = sources + ["INSTRUMENTAL"]
            let urls = all.map { temp.appendingPathComponent("\($0).wav") }
            if let done = DemucsStems.separate(left: source.left, right: source.right, count: source.frames,
                                               outputs: outs, to: urls, progress: progress, keepGoing: keepGoing) {
                ok = done; byAI = true; names = all
            }
        }
        if !byAI, !isCancelled(path) {
            let stems: [StemSeparator.Stem] = [.vocals, .drums, .bass, .guitar, .other]
            let outs = stems.map { [$0] } + [[.drums, .bass, .guitar, .other]]
            let all = stems.map(\.name) + ["INSTRUMENTAL"]
            let urls = all.map { temp.appendingPathComponent("\($0).wav") }
            ok = StemSeparator.separate(left: source.left, right: source.right, count: source.frames, sampleRate: rate,
                                        outputs: outs, to: urls, progress: progress, keepGoing: keepGoing)
            names = all
        }
        guard ok, !isCancelled(path) else { try? FileManager.default.removeItem(at: temp); return nil }
        try? FileManager.default.removeItem(at: dir)
        guard (try? FileManager.default.moveItem(at: temp, to: dir)) != nil else { try? FileManager.default.removeItem(at: temp); return nil }
        let files = names.map { "\($0).wav" }
        return StemSet(names: names, files: files, sampleRate: rate, frames: Int64(source.frames), byAI: byAI,
                       bytes: Self.bytes(files, in: dir), vocalModel: nil)
    }

    /// The vocal model (Engine/VocalSeparatorAI.swift) over a split already made: VOCALS and
    /// INSTRUMENTAL in `folder/<hash>/` are replaced by its cleaner ones; the other stems stay.
    /// Nil when it can't run, was stopped, or made way for an asked split (the set is unchanged).
    private func refineVocals(_ url: URL, set: StemSet, hash: String, folder: URL, path: String, urgent: Bool) -> StemSet? {
        guard let tag = VocalStemsAI.tag, let vocalsFile = set.file("VOCALS"), let restFile = set.file("INSTRUMENTAL") else { return nil }
        guard let source = AudioClipStore.decode(url, to: VocalSplit.sampleRate, toFile: true), source.frames > 0 else { return nil }
        let dir = folder.appendingPathComponent(hash, isDirectory: true)
        let fm = FileManager.default
        let newVocals = dir.appendingPathComponent("VOCALS.fv4.wav"), newRest = dir.appendingPathComponent("INSTRUMENTAL.fv4.wav")
        let done = VocalStemsAI.separate(left: source.left, right: source.right, count: source.frames,
                                         vocalsURL: newVocals, instrumentalURL: newRest,
                                         progress: progress(path: path, phase: .vocals),
                                         keepGoing: keepGoing(path: path, urgent: urgent, phase: .vocals))
        guard done == true, !isCancelled(path) else {
            try? fm.removeItem(at: newVocals); try? fm.removeItem(at: newRest)
            return nil
        }
        // Each lands in one rename: a copy reading the old file meanwhile still gets all of it.
        for (new, old) in [(newVocals, vocalsFile), (newRest, restFile)] {
            guard (try? fm.replaceItemAt(dir.appendingPathComponent(old), withItemAt: new)) != nil else {
                try? fm.removeItem(at: newVocals); try? fm.removeItem(at: newRest)
                return nil
            }
        }
        var better = set
        better.vocalModel = tag
        better.bytes = Self.bytes(set.files, in: dir)
        return better
    }

    private static func bytes(_ files: [String], in dir: URL) -> Int64 {
        files.reduce(Int64(0)) { sum, f in
            sum + ((try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(f).path)[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }
}
