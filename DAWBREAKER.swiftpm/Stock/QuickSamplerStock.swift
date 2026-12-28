// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation
import SwiftUI

// MARK: - Q-Sampler as a built-in instrument
//
// The instance owns the patch (the face edits it, the project saves it as the instrument's
// state), the sample decoded at the engine's rate, and the voice engine
// (Engine/QuickSamplerDSP.swift). The sample file lives in the project's Audio folder
// (`QuickSampler-<uuid>.<ext>`), copied in when it is loaded, so the project reopens with it.
//
// Follow Tempo plays a time-stretched copy (Engine/TimeStretch.swift, pitch kept) made for
// the song's tempo × Speed; it is made again on a background queue whenever the tempo moves.
// Recorder mode records the audio input (AudioEngine.samplerTap) into a new sample.

/// What every Q-Sampler shares: where samples live, and the engine (for the input).
enum QuickSamplerHost {
    static weak var engine: AudioEngine?
    static var audioFolder: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return docs.appendingPathComponent("Audio", isDirectory: true)
    }()
    /// Time-stretched copies for Follow Tempo (made again when needed).
    static var stretchFolder: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let url = caches.appendingPathComponent("QuickSamplerStretch", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Takes an audio file in for a sampler (the caller has any security scope open and the file
    /// on the iPad): with Settings › General › Sample Files on Reference in Place, a file from
    /// Files / a drive / the Library is referenced where it lives ("Ref-<id>.<ext>",
    /// Model/SampleReferences.swift); otherwise it is copied into the Audio folder. `scope`: the
    /// Library Sample Folder's bookmark it came through. Returns the sound name the sampler
    /// saves, or nil when it can't be read or copied, or is over the sound size limit
    /// (Model/ImportLimits.swift).
    static func importFile(_ url: URL, scope: Data? = nil) -> String? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard ImportLimits.refusal(url, kind: .audio, checkExtension: false) == nil,
              (try? AVAudioFile(forReading: url)) != nil else { return nil }
        let refs = SampleReferences.shared
        let origin = SampleReferences.origin(of: url, documents: refs.documents, audioFolder: audioFolder)
        if SampleReferenceRules.references(origin, mode: AppSettings.shared.sampleImportMode),
           let name = refs.register(url, origin: origin, scope: scope) {
            return name
        }
        try? FileManager.default.createDirectory(at: audioFolder, withIntermediateDirectories: true)
        let ext = url.pathExtension.isEmpty ? "wav" : url.pathExtension
        let name = "QuickSampler-\(UUID().uuidString).\(ext)"
        do { try FileManager.default.copyItem(at: url, to: audioFolder.appendingPathComponent(name)) } catch { return nil }
        return name
    }

    /// The file a sampler's sound name reads: in the Audio folder, or a referenced sound where
    /// it lives. Call it off the main thread (that is where a referenced sound is opened the
    /// first time); an offline one gets a path that is never there, so the read fails cleanly
    /// and the sampler says so (`SampleReferences.missingNote`).
    static func fileURL(_ name: String) -> URL {
        guard InputPath.mediaLeaf(name) else { return InputPath.missingFile() }
        guard SampleReferenceRules.referenceID(inFileName: name) != nil else {
            // New files are written only under a validated literal leaf; existing symlinks are denied.
            try? FileManager.default.createDirectory(at: audioFolder, withIntermediateDirectories: true)
            return InputPath.inside(audioFolder, name, media: true, existing: false) ?? InputPath.missingFile()
        }
        return SampleReferences.shared.url(forFileName: name) ?? InputPath.missingFile()
    }

    /// A patch for a sample just copied in: a One Shot mapped from C3, everything else at its default.
    static func patch(fileName: String, sampleName: String) -> QSPatch {
        var p = QSPatch()
        p.takeSample(fileName: fileName, name: sampleName)
        return p
    }

    /// A tempo written in a file name: "88 EBK Drums", "Knock Loop (125BPM)", "90bpm West".
    static func tempo(fromName name: String) -> Double? {
        let lower = name.lowercased()
        let scalars = Array(lower)
        var numbers: [(value: Double, bpm: Bool, leading: Bool)] = []
        var i = 0
        while i < scalars.count {
            if scalars[i].isNumber {
                var j = i
                while j < scalars.count && (scalars[j].isNumber || scalars[j] == ".") { j += 1 }
                if let v = Double(String(scalars[i..<j])) {
                    let rest = String(scalars[j..<min(j + 4, scalars.count)]).trimmingCharacters(in: .whitespaces)
                    numbers.append((v, rest.hasPrefix("bpm"), i == 0 || scalars[i - 1] == "!"))
                }
                i = j
            } else { i += 1 }
        }
        if let n = numbers.first(where: { $0.bpm && (40...300).contains($0.value) }) { return n.value }
        if let n = numbers.first(where: { $0.leading && (60...200).contains($0.value) }) { return n.value }
        return nil
    }
}

/// Follow Tempo files are disposable. Include the source revision and algorithm version so a
/// reopened song never inherits an older render made for another source or stretch engine.
enum QSStretchCache {
    private static let version = "v2"

    static func destination(source: URL, rate: Double) -> URL? {
        guard rate.isFinite, ((1.0 / 32.0)...32.0).contains(rate),
              let attributes = try? FileManager.default.attributesOfItem(atPath: source.path),
              let bytes = attributes[.size] as? NSNumber,
              let modified = attributes[.modificationDate] as? Date else { return nil }
        let identity = "\(version)|\(source.standardizedFileURL.path)|\(bytes.int64Value)|\(modified.timeIntervalSince1970.bitPattern)|\(Int((rate * 10_000).rounded()))"
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in identity.utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        return QuickSamplerHost.stretchFolder.appendingPathComponent(String(hash, radix: 16) + ".caf")
    }

    /// A cache hit must be a finished render, with the source's format and exact target length.
    static func valid(_ target: URL, source: URL, rate: Double) -> Bool {
        guard let input = try? AVAudioFile(forReading: source),
              let output = try? AVAudioFile(forReading: target),
              input.length > 0, output.length > 0 else { return false }
        let factor = 1 / min(max(rate, 1.0 / 32), 32)
        let expected = StretchTimeline.uniform(sourceLength: Int(input.length), factor: factor).targetLength
        return output.length == Int64(expected)
            && output.processingFormat.sampleRate == input.processingFormat.sampleRate
            && output.processingFormat.channelCount == input.processingFormat.channelCount
    }

    /// Render beside the destination and publish only a complete file. An interrupted render
    /// leaves its temporary file behind, never a cache hit for the next project load.
    static func loadOrRender(source: URL, rate: Double, engineRate: Double) -> ClipBuffer? {
        guard let target = destination(source: source, rate: rate) else { return nil }
        if valid(target, source: source, rate: rate), let buffer = AudioClipStore.decode(target, to: engineRate) { return buffer }
        try? FileManager.default.removeItem(at: target)
        let temporary = target.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard (try? TimeStretch.render(source, to: temporary, rate: rate)) != nil,
              valid(temporary, source: source, rate: rate),
              let buffer = AudioClipStore.decode(temporary, to: engineRate) else { return nil }
        do { try FileManager.default.moveItem(at: temporary, to: target) } catch { return nil }
        prune(keeping: target)
        return buffer
    }

    /// Stretch copies are rebuildable. Keep the cache bounded without touching the live engine.
    private static func prune(keeping current: URL) {
        let folder = current.deletingLastPathComponent()
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        let entries = files.compactMap { url -> (URL, Int64, Date)? in
            guard url.pathExtension == "caf", let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize else { return nil }
            return (url, Int64(size), values.contentModificationDate ?? .distantPast)
        }.sorted { $0.2 < $1.2 }
        var bytes = entries.reduce(Int64(0)) { $0 + $1.1 }
        for (url, size, _) in entries where bytes > 512 * 1024 * 1024 && url != current {
            do { try FileManager.default.removeItem(at: url); bytes -= size } catch { continue }
        }
    }
}

final class QuickSamplerInstance: StockInstance, StockProjectState, ObservableObject {
    let engine = QuickSamplerEngine()

    @Published private(set) var patch = QSPatch()
    /// The sample as loaded (what the waveform shows).
    @Published private(set) var sample: ClipBuffer? = nil
    /// Loading / stretching / an error, shown over the waveform's label row.
    @Published private(set) var status: String? = nil

    // Recorder
    @Published private(set) var recording = false
    @Published private(set) var waitingForSignal = false
    @Published private(set) var inputLevel: Float = 0
    @Published private(set) var recordedSeconds: Double = 0
    /// The take so far as peaks (left, right), one pair per `QSRecordPeaks.stride` frames: the
    /// Recorder's live waveform draws these, the real input, as it comes in.
    @Published private(set) var recordPeaks = QSRecordPeaks()
    @Published var recordThreshold: Double = -40       // dB; "Arm" waits for the input to cross it
    @Published var armed = false

    private let readout = StockReadoutCoalescer()
    /// Set by the engine: each edit's new state, for undo, save and latch automation.
    var stateEdited: ((Data, StockEditPhase, String, [(ParameterID, Double)]) -> Void)?
    /// The state the project holds as far as this instance knows.
    private var synced: Data? = nil
    /// A knob turn or marker drag in progress: its moves become one undo step.
    private(set) var inGesture = false
    private var gestureLabel = "Q-Sampler"
    var parameterReadout: ((String, String) -> Void)? {
        get { readout.output }
        set { readout.output = newValue }
    }

    private var sampleRate: Double = 48_000
    /// What plays: the sample, or its Follow Tempo copy.
    private var playing: ClipBuffer? = nil
    /// Non-persisted project setting: the track's sampler patch and the recorded pad keys
    /// stay untouched. An immutable same-length print feeds exactly the same playback path.
    private var masterPitchSemitones = 0
    private let masterPitchCache = MasterPitchCache()
    var masterPitchChanged: (() -> Void)?
    private var lastMasterPitchState = (preparing: false, failed: false)
    private var sampleLoading = false
    private var sampleUnavailable = false
    var masterPitchPreparing: Bool {
        masterPitchSemitones != 0 && (masterPitchCache.isRendering || stretchRunning ||
            sampleLoading ||
            regionWanted.contains { regionReady[$0] == nil && !regionFailed.contains($0) })
    }
    var masterPitchFailed: Bool {
        masterPitchSemitones != 0 && (masterPitchCache.hasFailure || sampleUnavailable ||
            (patch.followTempo && failedStretch != nil) || !regionFailed.isEmpty)
    }

    func setMasterPitch(_ semitones: Int) {
        let v = max(-24, min(24, semitones))
        guard v != masterPitchSemitones else { return }
        masterPitchSemitones = v
        publish()
    }
    private var runtime: QSRuntime? = nil
    private var runtimeKey: (ObjectIdentifier?, [Double], [Bool], [QSSlicePadSettings], [QSPadPlay], QSFreezeKey?, [Int]) = (nil, [], [], [], [], nil, [])
    /// Runtimes the audio thread may still hold for a moment; released here, not there.
    private var retired: [QSRuntime] = []
    private var retiredReapScheduled = false
    /// HQ slice/cue prints, scoped to this sampler and the exact currently playing source.
    @Published private(set) var regionStretchStatus: String? = nil
    private static let regionStretchQueue = DispatchQueue(label: "DAWBREAKER.QSamplerRegionStretch", qos: .userInitiated)
    private final class RegionStretchJob {
        private let lock = NSLock()
        private var stopped = false
        let key: QSRegionStretchKey
        let source: ObjectIdentifier
        init(key: QSRegionStretchKey, source: ObjectIdentifier) { self.key = key; self.source = source }
        var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
        func cancel() { lock.lock(); stopped = true; lock.unlock() }
    }
    private var regionStretchSource: ObjectIdentifier?
    private var regionWanted: [QSRegionStretchKey] = []
    private var regionReady: [QSRegionStretchKey: ClipBuffer] = [:]
    private var regionFailed = Set<QSRegionStretchKey>()
    private var regionJob: RegionStretchJob?
    private var regionRevision = 0
    private var runtimeRegionRevision = -1
    private var loadGeneration = 0
    // One shared serial worker, one running and at most one pending slice request per sampler.
    // Never scan a complete sample while a knob or marker is moving.
    private static let analysisQueue = DispatchQueue(label: "DAWBREAKER.QSamplerAnalysis", qos: .utility)
    private static let stretchQueue = DispatchQueue(label: "DAWBREAKER.QSamplerStretch", qos: .utility)
    private struct SliceJob {
        let patch: QSPatch
        let sample: ClipBuffer
        let rate: Double
        let generation: Int
        let revision: Int
        let explicit: Bool
    }
    private var sliceRevision = 0
    private var sliceRunning = false
    private var pendingSlice: SliceJob?
    private var sliceAfterGesture = false
    private var stretchGeneration = 0
    private var stretchRunning = false
    private var stretchingFor: (file: String, rate: Double)? = nil
    private var stretchedFor: (file: String, rate: Double)? = nil
    private var failedStretch: (file: String, rate: Double)? = nil
    private var tempoTimer: Timer? = nil
    private var recordTimer: Timer? = nil
    private var recordedL: [Float] = []
    private var recordedR: [Float] = []
    /// A referenced sound coming back (drive plugged in, relinked): loaded again if it is ours.
    private var cameBackWatch: NSObjectProtocol?

    init() {
        sampleRate = QuickSamplerHost.engine?.sampleRate ?? 48_000
        engine.onPrepare = { [weak self] rate in self?.rateChanged(rate) }
        masterPitchCache.onReady = { [weak self] in self?.publish() }
        publish()
        cameBackWatch = NotificationCenter.default.addObserver(forName: SampleReferences.cameBack, object: nil, queue: .main) { [weak self] note in
            guard let self, let names = note.object as? Set<String>, let file = self.patch.sampleFile, names.contains(file) else { return }
            // A relink may point at another file: its Follow Tempo copies are made again.
            let stretches = QuickSamplerHost.stretchFolder
            let old = (try? FileManager.default.contentsOfDirectory(atPath: stretches.path))?.filter { $0.hasPrefix(file) } ?? []
            old.forEach { try? FileManager.default.removeItem(at: stretches.appendingPathComponent($0)) }
            self.loadSample()
        }
    }

    deinit {
        if let cameBackWatch { NotificationCenter.default.removeObserver(cameBackWatch) }
        tempoTimer?.invalidate()
        recordTimer?.invalidate()
        regionJob?.cancel()
        deckWatch?.invalidate()
        if recording { QuickSamplerHost.engine?.samplerTap.enabled = false }
    }

    var audioProcessor: AudioProcessor? { nil }
    var instrument: StockInstrument? { engine }

    func stateData() -> Data? { QuickSamplerStock.encode(patch) }

    func restore(_ data: Data) {
        synced = data
        guard let p = try? JSONDecoder().decode(QSPatch.self, from: data) else {
            resetInvalidState()
            return
        }
        apply(p)
    }

    /// A damaged save must release the old project's sample and voices. Do not carry its
    /// detected tempo into the empty patch as the normal same-file edit path does.
    private func resetInvalidState() {
        patch = QSPatch()
        loadSample()
        status = "Saved Q-Sampler settings could not be read"
    }

    /// Shows and plays a whole patch (restore, undo, redo).
    private func apply(_ p: QSPatch) {
        let fileChanged = p.sampleFile != patch.sampleFile
        let keptTempo = patch.originalTempo
        patch = p
        if fileChanged {
            loadSample()
        } else {
            // A tempo found after the save was made (detection) stays with the same file.
            if patch.originalTempo <= 0 && keptTempo > 0 { patch.originalTempo = keptTempo }
            refreshPlaying()
        }
        updateTempoWatch()
    }

    // MARK: Project state (undo / redo) and automation

    func projectStateChanged(_ data: Data?) {
        guard data != synced else { return }
        synced = data
        if let data {
            guard let p = try? JSONDecoder().decode(QSPatch.self, from: data) else {
                resetInvalidState()
                return
            }
            // JSON object key order is not state. Graph rebuilds (including track focus)
            // must not republish an unchanged sample or interrupt sounding voices.
            guard p != patch else { return }
            apply(p)
        } else {
            // Undone back to before the first edit of a sampler added empty (+ › Instrument).
            apply(QSPatch())
        }
    }

    func automatedParameters(_ ids: Set<ParameterID>) {
        engine.setAutomated(Set(ids.map(\.rawValue)))
    }

    /// A knob turn or marker drag starts: everything until `endGesture` is one undo step.
    func beginGesture() {
        guard !inGesture else { return }
        inGesture = true
        gestureLabel = "Q-Sampler"
        if let data = QuickSamplerStock.encode(patch) { stateEdited?(data, .began, gestureLabel, []) }
    }

    func endGesture() {
        guard inGesture else { return }
        inGesture = false
        if let data = QuickSamplerStock.encode(patch) { stateEdited?(data, .ended, gestureLabel, []) }
        if sliceAfterGesture {
            sliceAfterGesture = false
            reslice()
        }
        // During a continuous turn/marker drag only the inexpensive preview follows the hand.
        // On release prepare the final HQ render once, rather than queue one FFT per move.
        publish()
    }

    /// Hands an edit to the project (undo step, autosave) with the automatable values that moved.
    private func reportEdit(from old: QSPatch, label: String) {
        guard let data = QuickSamplerStock.encode(patch) else { return }
        synced = data
        let changes = QSAuto.allCases.compactMap { a -> (ParameterID, Double)? in
            let v = a.value(in: patch)
            return v != a.value(in: old) ? (ParameterID(a.id), v) : nil
        }
        if inGesture { gestureLabel = label }
        stateEdited?(data, inGesture ? .changed : .discrete, label, changes)
    }

    @MainActor func makeFace() -> AnyView {
        AnyView(QuickSamplerFace(sampler: self))
    }

    // MARK: Edits

    /// The Loop menu. A loop that still covers the whole sound starts on the region; Freeze
    /// starts on the sound's held body instead (QSFreeze.autoLoop), where a hold sounds right.
    func pickLoop(_ mode: QSLoopMode) {
        let buffer = playing ?? sample, rate = sampleRate
        update("Loop", { $0.loop.title }) { p in
            p.loop = mode
            guard mode != .off, p.loopEnd - p.loopStart >= 0.999 || (p.loopStart <= p.start && p.loopEnd >= p.end) else { return }
            p.loopStart = p.start; p.loopEnd = p.end
            if mode == .freeze, let buffer, let (from, at) = QSFreeze.autoLoop(buffer, start: p.start, end: p.end, rate: rate) {
                p.loopStart = from; p.loopEnd = at
            }
        }
    }

    /// Every face edit: the patch is kept in range, slices follow their settings, the engine
    /// gets the new values, and the control bar shows what moved.
    func update(_ name: String? = nil, _ value: ((QSPatch) -> String)? = nil, _ body: (inout QSPatch) -> Void) {
        var p = patch
        body(&p)
        p.sanitize()
        guard p != patch else { return }
        let old = patch
        patch = p
        if p.mode == .slice && p.sliceMode != .manual && (old.mode != .slice || Self.slicingChanged(old, p)) && !Self.slicesEdited(old, p) {
            reslice()
        }
        if old.followTempo != p.followTempo || old.originalTempo != p.originalTempo || old.speed != p.speed {
            refreshPlaying()
            updateTempoWatch()
        } else {
            publish()
        }
        if let name, let value { readout.report(name.uppercased(), value(patch)) }
        reportEdit(from: old, label: name.map { "Q-Sampler \($0)" } ?? "Q-Sampler")
    }

    private static func slicingChanged(_ a: QSPatch, _ b: QSPatch) -> Bool {
        a.sliceMode != b.sliceMode || a.sliceSensitivity != b.sliceSensitivity || a.sliceDivision != b.sliceDivision
            || a.sliceCount != b.sliceCount || a.start != b.start || a.end != b.end
            || (b.sliceMode == .beat && a.originalTempo != b.originalTempo)
    }

    private static func slicesEdited(_ a: QSPatch, _ b: QSPatch) -> Bool { a.slices != b.slices }

    /// Slice mode: cut the sample again from the slice settings (Re-slice key).
    func resliceNow() { reslice(explicit: true) }

    private func reslice(explicit: Bool = false) {
        guard let sample, patch.mode == .slice, patch.sliceMode != .manual else { return }
        if patch.sliceMode != .transient {
            let old = patch
            patch.slices = QSSlicer.slices(patch, buffer: sample, sampleRate: sampleRate)
            publish()
            if explicit && patch != old { reportEdit(from: old, label: "Q-Sampler Re-slice") }
            return
        }
        sliceRevision += 1
        if inGesture && !explicit {
            pendingSlice = nil
            sliceAfterGesture = true
            return
        }
        pendingSlice = SliceJob(patch: patch, sample: sample, rate: sampleRate,
                                generation: loadGeneration, revision: sliceRevision, explicit: explicit)
        startSliceWork()
    }

    private func startSliceWork() {
        guard !sliceRunning, let job = pendingSlice else { return }
        pendingSlice = nil; sliceRunning = true
        Self.analysisQueue.async { [weak self] in
            let slices = QSSlicer.slices(job.patch, buffer: job.sample, sampleRate: job.rate)
            DispatchQueue.main.async {
                guard let self else { return }
                self.sliceRunning = false
                defer { self.startSliceWork() }
                guard self.loadGeneration == job.generation, self.sliceRevision == job.revision,
                      self.sample === job.sample, self.patch.mode == .slice, !Self.slicingChanged(job.patch, self.patch),
                      self.patch.slices == job.patch.slices else { return }
                let old = self.patch
                self.patch.slices = slices
                self.publish()
                if self.patch != old {
                    if job.explicit { self.reportEdit(from: old, label: "Q-Sampler Re-slice") }
                    else { self.storeAnalysisState() }
                }
            }
        }
    }

    /// Derived analysis is part of the edit that requested it, not a second undo step.
    private func storeAnalysisState() {
        guard let data = QuickSamplerStock.encode(patch) else { return }
        synced = data
        stateEdited?(data, .changed, "Q-Sampler Analysis", [])
    }

    // MARK: Loading

    /// Loads a new file (already in the Audio folder) as this sampler's sample.
    func setSample(fileName: String, name: String, masterPitchDrum: Bool? = nil) {
        var p = patch
        p.takeSample(fileName: fileName, name: name)
        p.masterPitchDrum = masterPitchDrum
        let old = patch
        patch = p
        loadSample()
        readout.report("SAMPLE", name)
        reportEdit(from: old, label: "Q-Sampler Load Sample")
    }

    /// Empties the sampler (the file stays in the Audio folder for undo / other projects).
    func removeSample() {
        let old = patch
        patch.sampleFile = nil
        patch.sampleName = ""
        patch.detectedKeyLabel = nil
        patch.masterPitchDrum = nil
        patch.masterPitchBakedSemitones = nil
        patch.slices = []
        patch.slicePads = []
        loadSample()
        reportEdit(from: old, label: "Q-Sampler Remove Sample")
    }

    /// The engine's rate (sample positions → seconds on the face).
    var currentSampleRate: Double { sampleRate }

    /// Captured only by Settings › Full Diagnostics, after the test stages. This lets an old
    /// project's report distinguish a changed saved patch, a missing source and a bad stretch.
    func recallDiagnostic(saved: QSPatch?) -> [String: Any] {
        ["sampleFile": patch.sampleFile ?? "",
         "savedSettingsAvailable": saved != nil,
         "savedSettingsMatchLive": saved == patch,
         "sourceFrames": sample?.frames ?? 0,
         "playbackFrames": playing?.frames ?? 0,
         "engineSampleRateHz": sampleRate,
         "hostTempoBPM": hostTempo,
         "sourceTempoBPM": patch.originalTempo,
         "followTempo": patch.followTempo,
         "speedIndex": patch.speed,
         "requestedStretchRatio": wantedStretch ?? 1,
         "appliedStretchRatio": stretchedFor?.rate ?? 1,
         "stretchRendering": stretchRunning,
         "status": status ?? "ready"]
    }

    /// Takes a file in (Files, a Library drop; referenced or copied, QuickSamplerHost.importFile)
    /// and loads it. `scope`: its Sample Folder's bookmark.
    @discardableResult
    func importAndLoad(_ url: URL, scope: Data? = nil) -> Bool {
        guard let name = QuickSamplerHost.importFile(url, scope: scope) else { status = "Couldn't read \(url.lastPathComponent)"; return false }
        setSample(fileName: name, name: url.deletingPathExtension().lastPathComponent,
                  masterPitchDrum: MasterPitchRules.importedDrumClassification(url, scope: scope))
        return true
    }

    private func loadSample(prepared: ClipBuffer? = nil) {
        loadGeneration += 1
        stretchGeneration += 1
        stretchedFor = nil
        failedStretch = nil
        tempoTimer?.invalidate(); tempoTimer = nil
        sliceRevision += 1
        pendingSlice = nil
        sliceAfterGesture = false
        let generation = loadGeneration
        sampleLoading = patch.sampleFile != nil
        sampleUnavailable = false
        guard let file = patch.sampleFile else {
            sample = nil; playing = nil; status = nil; publish(); return
        }
        // A link was decoded and sliced before its patch was committed. Adopt its waveform
        // and playback on the same control-thread turn.
        if let prepared {
            sample = prepared
            sampleLoading = false
            sampleUnavailable = false
            refreshPlaying()
            updateTempoWatch()
            return
        }
        // Never let an old project's previous sample keep sounding during an asynchronous load.
        sample = nil; playing = nil; publish()
        let rate = sampleRate
        let initial = patch
        status = "Loading…"
        Self.analysisQueue.async { [weak self] in
            // File decode, tempo/key FFTs and the initial slice scan all stay off the UI thread.
            let url = QuickSamplerHost.fileURL(file)
            let buffer: ClipBuffer?
            if SampleLinkImport.isLinkFile(file) {
                if let audio = try? AVAudioFile(forReading: url), SampleLinkImport.canPrepare(audio, rate: rate) {
                    buffer = AudioClipStore.decode(url, to: rate, toFile: true, strict: true)
                } else { buffer = nil }
            } else { buffer = AudioClipStore.decode(url, to: rate) }
            var analyzed = initial
            if let buffer {
                if initial.originalTempo <= 0 || (initial.mode == .slice && initial.detectedKeyLabel == nil) {
                    let result = Self.analyze(buffer, rate: rate, findKey: initial.mode == .slice && initial.detectedKeyLabel == nil)
                    if initial.originalTempo <= 0, let tempo = result.tempo { analyzed.originalTempo = tempo }
                    if let key = result.key { analyzed.detectedKeyLabel = key }
                }
                if initial.mode == .slice && initial.slices.isEmpty && initial.sliceMode != .manual {
                    analyzed.slices = QSSlicer.slices(analyzed, buffer: buffer, sampleRate: rate)
                }
            }
            let result = analyzed
            DispatchQueue.main.async {
                guard let self, self.loadGeneration == generation else { return }
                self.sample = buffer
                self.sampleLoading = false
                self.sampleUnavailable = buffer == nil
                self.status = buffer == nil
                    ? SampleReferences.shared.missingNote(fileName: file, name: self.patch.sampleName,
                        missing: SampleLinkImport.isLinkFile(file) ? "Link sample missing, unreadable or too long" : "Sample missing: \(self.patch.sampleName)")
                    : nil
                if buffer != nil {
                    let old = self.patch
                    let sameSettings = !Self.slicingChanged(initial, self.patch)
                    if self.patch.originalTempo <= 0 { self.patch.originalTempo = result.originalTempo }
                    if self.patch.detectedKeyLabel == nil { self.patch.detectedKeyLabel = result.detectedKeyLabel }
                    if self.patch.mode == .slice && self.patch.slices.isEmpty && self.patch.sliceMode != .manual {
                        if initial.mode == .slice && sameSettings { self.patch.slices = result.slices }
                        else { self.reslice() }
                    }
                    if self.patch != old { self.storeAnalysisState() }
                }
                self.stretchedFor = nil
                self.refreshPlaying()
                self.updateTempoWatch()
            }
        }
    }

    private func rateChanged(_ rate: Double) {
        guard abs(rate - sampleRate) > 1 else { return }
        sampleRate = rate
        stretchedFor = nil
        loadSample()
    }

    /// Source changes, undo and route rebuilds invalidate pending imports even if the
    /// same saved filename reappears.
    var linkImportRevision: Int { loadGeneration }

    struct PreparedLink {
        let patch: QSPatch
        let buffer: ClipBuffer
    }

    /// Worker only: fully decode and slice before replacing old audio or undo history.
    static func prepareLinkedSample(fileName: String, name: String, base: QSPatch, rate: Double,
                                    cancelled: @escaping () -> Bool = { false }) -> PreparedLink? {
        guard !cancelled() else { return nil }
        let url = QuickSamplerHost.fileURL(fileName)
        guard let audio = try? AVAudioFile(forReading: url),
              SampleLinkImport.canPrepare(audio, rate: rate),
              let buffer = AudioClipStore.decode(url, to: rate, toFile: true, strict: true, cancelled: cancelled),
              buffer.frames > 0, !cancelled() else { return nil }
        var p = base
        p.choose(.slice)
        p.sliceMode = .transient
        p.takeSample(fileName: fileName, name: name)
        p.mapToKeys = false
        let result = analyze(buffer, rate: rate, findKey: true)
        if p.originalTempo <= 0, let tempo = result.tempo { p.originalTempo = tempo }
        p.detectedKeyLabel = result.key
        guard !cancelled() else { return nil }
        p.slices = QSSlicer.slices(p, buffer: buffer, sampleRate: rate)
        guard !cancelled() else { return nil }
        return PreparedLink(patch: p, buffer: buffer)
    }

    /// The complete validated source, waveform, slices and patch arrive together as one
    /// undo step. A stale job cannot modify another tape, route, sampler or edited patch.
    @MainActor
    func commitLinkedSample(_ prepared: PreparedLink, base: QSPatch, revision: Int,
                            projectID: UUID, rate: Double) -> Bool {
        guard let host = QuickSamplerHost.engine, host.lastAppliedProject?.id == projectID,
              host.stockInstanceID(of: self) != nil, loadGeneration == revision, sampleRate == rate,
              patch == base, prepared.buffer.frames > 0, !inGesture else { return false }
        let old = patch
        patch = prepared.patch
        loadSample(prepared: prepared.buffer)
        reportEdit(from: old, label: "Q-Sampler Import Link")
        return true
    }

    @MainActor
    func loadLinkedSample(fileName: String, name: String, revision: Int, projectID: UUID) async throws -> Bool {
        guard let host = QuickSamplerHost.engine, host.lastAppliedProject?.id == projectID,
              host.stockInstanceID(of: self) != nil, loadGeneration == revision else { return false }
        try Task.checkCancellation()
        let rate = sampleRate, base = patch
        let ticket = LoadTicket()
        let prepared: PreparedLink? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                Self.analysisQueue.async {
                    continuation.resume(returning: Self.prepareLinkedSample(fileName: fileName, name: name, base: base,
                                                                            rate: rate, cancelled: { ticket.isCancelled }))
                }
            }
        } onCancel: { ticket.cancel() }
        try Task.checkCancellation()
        guard QuickSamplerHost.engine === host else { return false }
        guard let prepared else {
            throw SampleLinkImport.Failure("The sample is unreadable or too long for Q-Sampler. Choose a shorter original audio file.")
        }
        return commitLinkedSample(prepared, base: base, revision: revision, projectID: projectID, rate: rate)
    }

    func resetSynthesis() {
        update("Initialize Synth Parameters") { p in
            let old = p
            p = QSPatch()
            p.mode = old.mode; p.sampleFile = old.sampleFile; p.sampleName = old.sampleName
            p.detectedKeyLabel = old.detectedKeyLabel
            p.masterPitchDrum = old.masterPitchDrum
            p.masterPitchBakedSemitones = old.masterPitchBakedSemitones
            p.rootKey = old.rootKey; p.rootCents = old.rootCents
            p.start = old.start; p.end = old.end; p.fadeIn = old.fadeIn; p.fadeOut = old.fadeOut
            p.loop = old.loop; p.loopStart = old.loopStart; p.loopEnd = old.loopEnd
            p.loopCrossfade = old.loopCrossfade; p.equalPowerCrossfade = old.equalPowerCrossfade
            p.reverse = old.reverse; p.snapZeroCrossing = old.snapZeroCrossing
            p.originalTempo = old.originalTempo; p.followTempo = old.followTempo; p.speed = old.speed
            p.sliceMode = old.sliceMode; p.slices = old.slices; p.sliceStartKey = old.sliceStartKey
            p.sliceCount = old.sliceCount; p.sliceDivision = old.sliceDivision; p.sliceSensitivity = old.sliceSensitivity
            p.sliceGate = old.sliceGate; p.mapToKeys = old.mapToKeys
            p.displayUnits = old.displayUnits; p.displayStereo = old.displayStereo
        }
    }

    /// Non-destructive peak normalization using the existing amp gain, with a -1 dBFS target.
    func optimizeSampleGain() {
        guard let b = sample else { return }
        let lo = max(0, min(b.frames, Int(patch.start * Double(b.frames))))
        let hi = max(lo, min(b.frames, Int(patch.end * Double(b.frames))))
        guard hi > lo else { return }
        let generation = loadGeneration
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var peak: Float = 0
            for i in lo..<hi { peak = max(peak, max(abs(b.left[i]), abs(b.right[i]))) }
            let db = peak > 1e-8 ? max(-60, min(12, -1 - 20 * log10(Double(peak)))) : 0
            DispatchQueue.main.async {
                guard let self, self.loadGeneration == generation else { return }
                self.update("Optimize Sample Gain", { String(format: "%+.1f dB", $0.volume) }) { $0.volume = db }
            }
        }
    }

    /// Optimize › Trim Silence: the start and end markers move in to where the sample is louder
    /// than −60 dBFS (non-destructive, one undo step).
    func trimSilence() {
        guard let b = sample else { return }
        let generation = loadGeneration
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let range = QSSliceMIDI.audibleRange(left: b.left, right: b.right, frames: b.frames)
            DispatchQueue.main.async {
                guard let self, self.loadGeneration == generation else { return }
                guard let range, range.end > range.start else { self.status = "No sound above −60 dB"; return }
                self.update("Trim Silence", { _ in "START \(String(format: "%.3f", range.start)) · END \(String(format: "%.3f", range.end))" }) {
                    $0.start = range.start; $0.end = range.end
                }
            }
        }
    }

    /// The loaded sample's length in seconds (nil with none).
    var sampleSeconds: Double? { sample.map { Double($0.frames) / max(sampleRate, 1) } }

    /// The slices as MIDI notes at `songTempo` (Engine/QuickSamplerDSP.swift › QSSliceMIDI).
    func sliceNotes(songTempo: Double) -> [QSSliceMIDI.Note] {
        guard let seconds = sampleSeconds else { return [] }
        return QSSliceMIDI.notes(patch, sampleSeconds: seconds, songTempo: songTempo)
    }

    /// The slices written as a MIDI file in the caches, for the MIDI key's drag (nil with no slices).
    func sliceMIDIFile(songTempo: Double) -> URL? {
        let notes = sliceNotes(songTempo: songTempo)
        guard !notes.isEmpty else { return nil }
        let tempo = patch.followTempo && patch.originalTempo > 0 ? patch.originalTempo : songTempo
        let base = (patch.sampleName.isEmpty ? "Slices" : patch.sampleName + " Slices")
            .components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: " ")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(base + ".mid")
        do { try QSSliceMIDI.file(notes, tempo: tempo, name: base).write(to: url, options: .atomic) } catch { return nil }
        return url
    }

    // MARK: Analysis

    private static func analyze(_ b: ClipBuffer, rate: Double, findKey: Bool) -> (tempo: Double?, key: String?) {
        let seconds = Double(b.frames) / max(rate, 1)
        guard seconds > 1.5 else { return (nil, nil) }
        let (x, r) = AudioAnalysis.monoDecimated(left: b.left, right: b.right, frames: b.frames, sampleRate: rate, maxSeconds: 60)
        let tempo = AudioAnalysis.tempo(x, sampleRate: r).flatMap { t in
            t.confidence > 0.2 ? AudioAnalysis.loopCorrected(t.bpm, seconds: seconds, beatsPerBar: 4) : nil
        }
        let key = findKey ? AudioAnalysis.key(x, sampleRate: r)?.label : nil
        return (tempo, key)
    }

    /// Root Key from the sample's main note (Pitch Detection); the cents go in its tuning.
    func detectRootKey() {
        guard let b = sample else { return }
        status = "Detecting root key…"
        let rate = sampleRate, generation = loadGeneration
        Self.analysisQueue.async { [weak self] in
            let (x, r) = AudioAnalysis.monoDecimated(left: b.left, right: b.right, frames: b.frames, sampleRate: rate, maxSeconds: 20)
            let p = AudioAnalysis.dominantPitch(x, sampleRate: r)
            DispatchQueue.main.async {
                guard let self, self.loadGeneration == generation, self.sample === b else { return }
                self.status = nil
                guard let p else { self.flashStatus("No clear pitch: root stays \(NoteName.of(self.patch.rootKey))"); return }
                self.update("Root Key", { NoteName.of($0.rootKey) + String(format: " %+.0f c", $0.rootCents) }) {
                    $0.rootKey = p.midi; $0.rootCents = p.cents
                }
            }
        }
    }

    func detectTempoNow() { reanalyze(slices: false) }

    func reanalyze(slices: Bool = true) {
        guard let b = sample else { return }
        let rate = sampleRate, generation = loadGeneration, initial = patch
        status = "Analyzing tempo and key…"
        Self.analysisQueue.async { [weak self] in
            let result = Self.analyze(b, rate: rate, findKey: true)
            var analyzed = initial
            if let tempo = result.tempo { analyzed.originalTempo = tempo }
            if let key = result.key { analyzed.detectedKeyLabel = key }
            if slices && analyzed.mode == .slice && analyzed.sliceMode != .manual {
                analyzed.slices = QSSlicer.slices(analyzed, buffer: b, sampleRate: rate)
            }
            let finished = analyzed
            DispatchQueue.main.async {
                guard let self, self.loadGeneration == generation, self.sample === b else { return }
                self.status = nil
                self.update("Analyze Sample") { p in
                    if p.originalTempo == initial.originalTempo { p.originalTempo = finished.originalTempo }
                    p.detectedKeyLabel = finished.detectedKeyLabel
                    if slices && p.mode == .slice && !Self.slicingChanged(initial, p) && p.slices == initial.slices {
                        p.slices = finished.slices
                    }
                }
                if result.tempo == nil && result.key == nil { self.flashStatus("No steady tempo or key found") }
            }
        }
    }

    private func flashStatus(_ s: String) {
        status = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in if self?.status == s { self?.status = nil } }
    }

    // MARK: Follow Tempo

    /// The song's tempo as the engine last played it.
    private var hostTempo: Double { engine.hostTempo }

    private var wantedStretch: Double? {
        guard patch.followTempo, patch.originalTempo > 0 else { return nil }
        let r = hostTempo / patch.originalTempo * QSSpeed.value(patch.speed)
        guard r.isFinite, r > 0 else { return nil }
        let supported = min(max(r, 1.0 / 32), 32)
        return abs(supported - 1) < 0.002 ? nil : supported
    }

    private func updateTempoWatch() {
        if patch.followTempo && sample != nil && patch.originalTempo > 0 {
            guard tempoTimer == nil else { return }
            tempoTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tempoTick() }
        } else {
            tempoTimer?.invalidate(); tempoTimer = nil
        }
    }

    private func tempoTick() {
        guard patch.followTempo, let file = patch.sampleFile else { return }
        let want = wantedStretch ?? 1
        if let stretchingFor, stretchingFor.file == file {
            if abs(want - stretchingFor.rate) > 0.002 { refreshPlaying() }
            return
        }
        let have = stretchedFor?.file == file ? (stretchedFor?.rate ?? 1) : 1
        if let failedStretch, failedStretch.file == file, abs(want - failedStretch.rate) < 0.002 { return }
        if abs(want - have) > 0.002 { refreshPlaying() }
    }

    /// Picks what plays (the sample or a stretched copy) and publishes.
    private func refreshPlaying() {
        guard let sample, let file = patch.sampleFile else {
            stretchGeneration += 1; playing = nil; stretchedFor = nil; publish(); return
        }
        guard let rate = wantedStretch else {
            stretchGeneration += 1; playing = sample; stretchedFor = nil; failedStretch = nil; status = nil; publish(); return
        }
        if let s = stretchedFor, s.file == file, abs(s.rate - rate) < 0.002 { publish(); return }
        if let failedStretch, failedStretch.file == file, abs(failedStretch.rate - rate) < 0.002 { return }
        stretchGeneration += 1
        if playing !== sample { playing = sample; stretchedFor = nil; publish() }
        // One render per instance. A changed tempo or sample invalidates the result; the
        // completion starts only the latest requested render. This bounds memory and file work.
        guard !stretchRunning else { return }
        stretchRunning = true
        stretchingFor = (file, rate)
        let generation = stretchGeneration
        let engineRate = sampleRate
        status = "Following tempo…"
        Self.stretchQueue.async { [weak self] in
            let source = QuickSamplerHost.fileURL(file)
            let buffer = QSStretchCache.loadOrRender(source: source, rate: rate, engineRate: engineRate)
            DispatchQueue.main.async {
                guard let self else { return }
                self.stretchRunning = false
                self.stretchingFor = nil
                guard self.stretchGeneration == generation,
                      self.patch.sampleFile == file,
                      abs((self.wantedStretch ?? 1) - rate) < 0.002 else {
                    if self.sample != nil { self.refreshPlaying() }
                    return
                }
                self.status = buffer == nil ? "Tempo stretch failed — playing original" : nil
                self.playing = buffer ?? sample
                self.stretchedFor = buffer == nil ? nil : (file, rate)
                self.failedStretch = buffer == nil ? (file, rate) : nil
                self.publish()
            }
        }
    }

    // MARK: Individual slice / Hot Cue stretch prints

    /// Main thread. Keep only the requests belonging to the current immutable sample.
    /// Run one cancellable render per sampler; a moving knob replaces obsolete work.
    private func syncRegionStretch(source: ClipBuffer?, keys: [QSRegionStretchKey]) {
        let identity = source.map { ObjectIdentifier($0) }
        let wanted = Set(keys)
        if identity != regionStretchSource {
            regionJob?.cancel()
            regionStretchSource = identity
            if !regionReady.isEmpty { regionReady.removeAll(); regionRevision += 1 }
            regionFailed.removeAll()
        }
        if keys != regionWanted {
            regionWanted = keys
            if let job = regionJob, !wanted.contains(job.key) { job.cancel() }
            let kept = regionReady.filter { wanted.contains($0.key) }
            if kept.count != regionReady.count { regionReady = kept; regionRevision += 1 }
            regionFailed.formIntersection(wanted)
        }
        if let source, let identity, regionJob == nil, !inGesture {
            let used = regionReady.values.reduce(0) { $0 + $1.frames }
            for key in keys where regionReady[key] == nil && !regionFailed.contains(key) {
                guard used + QSRegionStretch.targetFrames(key) <= QSRegionStretch.maxFrames else {
                    regionFailed.insert(key)
                    continue
                }
                let job = RegionStretchJob(key: key, source: identity)
                let rate = sampleRate
                regionJob = job
                Self.regionStretchQueue.async { [weak self] in
                    let rendered = QSRegionStretch.render(key, source: source, sampleRate: rate, cancelled: { job.cancelled })
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.regionJob === job else { return }
                        self.regionJob = nil
                        if !job.cancelled, self.regionStretchSource == identity, self.regionWanted.contains(key) {
                            if let rendered {
                                self.regionReady[key] = rendered
                                self.regionRevision += 1
                            } else { self.regionFailed.insert(key) }
                        }
                        // Publish the finished print and proceed to the next still-needed region.
                        self.publish()
                    }
                }
                break
            }
        }
        let waiting = keys.contains { regionReady[$0] == nil && !regionFailed.contains($0) }
        let hint: String? = waiting ? "Preparing HQ stretch… · linked Speed preview"
            : (regionFailed.isEmpty ? nil : "HQ stretch unavailable · linked Speed preview")
        if regionStretchStatus != hint { regionStretchStatus = hint }
    }

    /// Never let replacing a render release its clip file or samples on the render thread.
    /// The engine reports exactly the pending/current runtime references under its handoff lock;
    /// retired owners not in either slot can be freed here, even when the transport is stopped.
    private func reapRuntimes() {
        let held = engine.retainedRuntimeIDs()
        retired.removeAll { !held.contains(ObjectIdentifier($0)) }
    }

    // MARK: Publish to the audio thread

    private func publish() {
        masterPitchCache.beginApply()
        defer {
            masterPitchCache.endApply()
            let state = (preparing: masterPitchPreparing, failed: masterPitchFailed)
            if state != lastMasterPitchState {
                lastMasterPitchState = state
                // Do not re-enter AudioEngine.apply while it is building this graph.
                DispatchQueue.main.async { [weak self] in self?.masterPitchChanged?() }
            }
        }
        let pitchSource = playing.flatMap {
            masterPitchCache.buffer(source: $0, semitones: masterPitchSemitones, sampleRate: sampleRate)
        } ?? playing
        let frames = pitchSource?.frames ?? 0
        let starts = patch.sliceStarts
        let reversed = starts.map { patch.sliceReversed($0) }
        let slicePads = starts.map { patch.slicePad(at: $0) }
        let order = patch.isReordered ? patch.keyToSlice : []
        let pads = QSHotCues.plays(patch, frames: frames)
        let params = QSParams(patch, frames: frames)
        let sliceFrames = starts.map { min(max(Int(($0 * Double(frames)).rounded()), 0), max(frames - 1, 0)) }
        let stretchKeys = QSRegionStretch.requests(patch: patch, params: params, slices: sliceFrames,
                                                    slicePads: slicePads, pads: pads, frames: frames)
        syncRegionStretch(source: pitchSource, keys: stretchKeys)
        let freezeKey = params.loop == .freeze ? QSFreezeKey(params, rate: sampleRate) : nil
        let key = (pitchSource.map { ObjectIdentifier($0) }, starts, reversed, slicePads, pads, freezeKey, order)
        if runtime == nil || key.0 != runtimeKey.0 || key.1 != runtimeKey.1 || key.2 != runtimeKey.2 || key.3 != runtimeKey.3
            || key.4 != runtimeKey.4 || key.5 != runtimeKey.5 || key.6 != runtimeKey.6 || regionRevision != runtimeRegionRevision {
            if let old = runtime { retired.append(old) }
            // Adding a prepared slice does not require rebuilding an unchanged Freeze analysis.
            let freeze = key.0 == runtimeKey.0 && freezeKey == runtimeKey.5 ? runtime?.freeze
                : freezeKey.flatMap { k in pitchSource.flatMap { k.voices($0) } }
            runtime = QSRuntime(buffer: pitchSource, sliceFrames: sliceFrames,
                                sliceReversed: reversed, slicePads: slicePads, sliceOrder: order, pads: pads,
                                freeze: freeze, prepared: regionReady)
            runtimeKey = key
            runtimeRegionRevision = regionRevision
        }
        engine.publish(params, runtime: runtime)
        if !retired.isEmpty {
            reapRuntimes()
            if !retired.isEmpty && !retiredReapScheduled {
                retiredReapScheduled = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    guard let self else { return }
                    self.retiredReapScheduled = false
                    self.reapRuntimes()
                }
            }
        }
    }

    // MARK: Recorder

    func toggleRecording() { recording ? stopRecording() : startRecording() }

    func startRecording() {
        guard !recording, let host = QuickSamplerHost.engine else { flashStatus("No audio input"); return }
        host.enableInput { [weak self] ok in
            guard let self else { return }
            guard ok else { self.flashStatus("Microphone access is off (Settings › Privacy)"); return }
            self.recordedL = []; self.recordedR = []
            self.recordedSeconds = 0
            self.recordPeaks = QSRecordPeaks()
            host.samplerTap.ring.clear()
            host.samplerTap.enabled = true
            self.recording = true
            self.waitingForSignal = self.armed
            self.status = nil
            self.recordTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] _ in self?.recordTick() }
        }
    }

    private func recordTick() {
        guard recording, let host = QuickSamplerHost.engine else { return }
        let rate = host.inputSampleRate > 0 ? host.inputSampleRate : sampleRate
        let threshold = Float(Gain.linear(fromDecibels: recordThreshold))
        var peak: Float = 0
        host.samplerTap.ring.drain(chunk: 2048) { l, r, n in
            var start = 0
            for i in 0..<n { peak = max(peak, abs(l[i]), abs(r[i])) }
            if self.waitingForSignal {
                // Armed: recording starts at the first sample over the threshold.
                guard let first = (0..<n).first(where: { abs(l[$0]) >= threshold || abs(r[$0]) >= threshold }) else { return }
                self.waitingForSignal = false
                start = first
            }
            self.recordedL.append(contentsOf: UnsafeBufferPointer(start: l + start, count: n - start))
            self.recordedR.append(contentsOf: UnsafeBufferPointer(start: r + start, count: n - start))
        }
        inputLevel = peak
        recordPeaks.take(left: recordedL, right: recordedR, rate: rate)
        recordedSeconds = Double(recordedL.count) / rate
        if recordedSeconds >= 300 { stopRecording() }       // five minutes at most
    }

    func stopRecording() {
        guard recording else { return }
        recordTimer?.invalidate(); recordTimer = nil
        recordTick()
        recording = false
        waitingForSignal = false
        inputLevel = 0
        QuickSamplerHost.engine?.samplerTap.enabled = false
        let rate = (QuickSamplerHost.engine?.inputSampleRate).flatMap { $0 > 0 ? $0 : nil } ?? sampleRate
        guard recordedL.count > Int(rate * 0.02) else { flashStatus("Nothing recorded"); return }
        let name = "QuickSampler-\(UUID().uuidString).wav"
        let url = QuickSamplerHost.audioFolder.appendingPathComponent(name)
        do {
            try Self.writeWAV(left: recordedL, right: recordedR, rate: rate, to: url)
        } catch {
            flashStatus("Recording failed: \(error.localizedDescription)"); return
        }
        recordedL = []; recordedR = []
        recordPeaks = QSRecordPeaks()
        let n = (try? FileManager.default.contentsOfDirectory(atPath: QuickSamplerHost.audioFolder.path))?.filter { $0.hasPrefix("QuickSampler-") }.count ?? 1
        setSample(fileName: name, name: "Recording \(n)")
    }

    static func writeWAV(left: [Float], right: [Float], rate: Double, to url: URL) throws {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(left.count)),
              let data = buffer.floatChannelData else { throw CocoaError(.fileWriteUnknown) }
        buffer.frameLength = AVAudioFrameCount(left.count)
        left.withUnsafeBufferPointer { data[0].update(from: $0.baseAddress!, count: left.count) }
        right.withUnsafeBufferPointer { data[1].update(from: $0.baseAddress!, count: min(right.count, left.count)) }
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
    }

    // MARK: Hot Cues (rules in Engine/QuickSamplerDSP.swift, `QSHotCues`)

    /// The pad playing now (LIVE = `QSHotCues.livePad`), for the face's lights; nil when quiet.
    @Published private(set) var deckPad: Int? = nil
    private var deckSince = 0.0
    private var deckWatch: Timer? = nil

    /// Where the playhead is now (the newest sounding voice), or nil when nothing sounds.
    var livePlayhead: Double? {
        let h = engine.heads
        return QSHotCues.playhead(h.read(), stamp: h.stamp, blockSeconds: h.blockSeconds, now: QSPlayheads.now())
    }

    /// An empty pad pressed while the sample plays: its cue (and a slice marker) lands where the
    /// playhead is, and the sound carries on. False when nothing plays or the pad is set.
    @discardableResult
    func dropCue(pad: Int) -> Bool {
        guard sample != nil, let at = livePlayhead else { return false }
        let f = snapped(at)
        var p = patch
        guard QSHotCues.drop(&p, pad: pad, at: f) else { return false }
        update("Hot Cue \(pad + 1)", { self.seconds($0.hotCues[pad]) }) { $0 = p }
        selectedPad = pad
        return true
    }

    func clearCue(pad: Int) {
        update("Delete Pad \(pad + 1)") { QSHotCues.clear(&$0, pad: pad) }
    }
    func clearAllCues() { update("Clear Hot Cues") { QSHotCues.clearAll(&$0) } }

    // MARK: Editing a pad (Hot Cues)

    /// The pad whose start and end markers the waveform shows (a tap, a key or a dropped cue
    /// picks it). Not saved and not undone: it is where the hands are, not part of the sound.
    @Published var selectedPad: Int? = nil
    /// Slice whose independent pitch and time settings are open in the face.
    @Published var selectedSlice = 0
    /// How much of the sample the waveform shows (a fraction), kept by the face: a pad's arrow
    /// nudge is a 400th of it, so the further in, the finer.
    var viewSpan = 1.0
    static let nudgesPerView = 400.0
    private var nudgeGesture = false

    /// Seconds of the sample at `fraction`, for readouts.
    func seconds(_ fraction: Double) -> String {
        QSFormat.time(fraction * Double(sample?.frames ?? 0) / max(sampleRate, 1))
    }

    /// One of pad `pad`'s settings (name, colour, pitch, filter, attack, release, Trigger / Hold).
    func setPad(_ pad: Int, _ name: String, _ value: ((QSPadSettings) -> String)? = nil, _ body: (inout QSPadSettings) -> Void) {
        guard pad >= 0, pad < QSHotCues.count else { return }
        var shown: ((QSPatch) -> String)? = nil
        if let value { shown = { p in p.cuePads.indices.contains(pad) ? value(p.cuePads[pad]) : "" } }
        update(name, shown) { p in
            p.cuePads = QSPadSettings.sanitized(p.cuePads, cues: p.hotCues)
            body(&p.cuePads[pad])
        }
    }

    /// One slice's pitch/time edit; its start marker remains its identity when a slice splits.
    func setSlicePad(start: Double, _ label: String, _ change: (inout QSSlicePadSettings) -> Void) {
        update(label) { p in
            guard p.sliceStarts.contains(where: { abs($0 - start) < 1e-9 }) else { return }
            var setting = p.slicePad(at: start)
            change(&setting)
            setting.sanitize()
            p.slicePads.removeAll { abs($0.start - start) < 1e-9 }
            if setting != QSSlicePadSettings(start: start) { p.slicePads.append(setting) }
        }
    }

    /// Pad `pad`'s start or end marker moved to `fraction` (a drag: snapped as any marker).
    func movePad(_ pad: Int, _ edge: QSHotCues.Edge, to fraction: Double) {
        let f = snapped(fraction)
        update { p in _ = QSHotCues.move(&p, pad: pad, edge: edge, to: f) }
    }

    /// Hold a pad's key and press ← / → (start) or ⇧← / ⇧→ (end): the marker moves a 400th of what
    /// the waveform shows, onto the next zero crossing that way when Snap is on. Every nudge
    /// until the pad's key comes up is one undo step. False when the pad is empty.
    @discardableResult
    func nudgePad(_ pad: Int, _ edge: QSHotCues.Edge, steps: Int) -> Bool {
        let p = patch
        guard steps != 0, let stop = QSHotCues.end(of: p, pad: pad) else { return false }
        let from = edge == .start ? p.hotCues[pad] : stop
        let to = QSHotCues.nudged(from: from, steps: steps, step: max(viewSpan, 1e-9) / Self.nudgesPerView) { self.snapped($0) }
        var moved = p
        guard QSHotCues.move(&moved, pad: pad, edge: edge, to: to) else { return true }
        if !inGesture { beginGesture(); nudgeGesture = true }
        let label = "HOT CUE \(pad + 1) \(edge == .start ? "START" : "END")"
        update(label, { p in QSHotCues.end(of: p, pad: pad).map { e in self.seconds(edge == .start ? p.hotCues[pad] : e) } ?? "" }) { $0 = moved }
        selectedPad = pad
        return true
    }

    /// The pad's key came up: the nudges it held become one undo step.
    func endPadNudge() {
        guard nudgeGesture else { return }
        nudgeGesture = false
        endGesture()
    }

    /// LIVE: the whole sample from the start marker (pads drop cues while it plays); again stops it.
    func toggleLive() {
        guard sample != nil else { return }
        if deckPad != nil {
            engine.direct(QSDirect.stop)
            deckPad = nil
        } else {
            engine.direct(QSDirect.live)
            deckPlaying(QSHotCues.livePad)
        }
    }

    /// A pad (or LIVE) started: lit until the engine says its voice has ended.
    func deckPlaying(_ pad: Int) {
        deckPad = pad
        deckSince = QSPlayheads.now()
        guard deckWatch == nil else { return }
        deckWatch = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            // A short grace: the first block may not have rendered yet.
            if QSPlayheads.now() - self.deckSince > 0.2 && !self.engine.deckSounding {
                self.deckPad = nil
                t.invalidate()
                self.deckWatch = nil
            }
        }
    }

    // MARK: Reorder (Slice)

    /// REORDER's staged order (slice starts, key order) while its workspace is open; nil when
    /// closed. Not saved and not undone: nothing changes until Apply.
    @Published var reorderStage: [Double]? = nil
    /// The staged card sounding in a preview (its index in `reorderStage`), for the face's light.
    @Published private(set) var previewCard: Int? = nil
    private var previewSteps: [DispatchWorkItem] = []
    /// Notes a preview or audition holds now (let go when it stops).
    private var previewNotes: Set<Int> = []

    /// Opens REORDER on the order the keys play now.
    func openReorder() {
        stopPreview()
        reorderStage = patch.keyStarts
    }

    /// Cancel: the staged order goes, the keys keep theirs.
    func cancelReorder() {
        stopPreview()
        reorderStage = nil
    }

    /// Apply: the staged order becomes the keys' order, one undo step. The source, its markers,
    /// the cues and every slice's own settings are not touched.
    func applyReorder() {
        guard let stage = reorderStage else { return }
        stopPreview()
        update("Reorder", { $0.isReordered ? "NEW ORDER" : "TIME ORDER" }) { $0.sliceOrder = stage }
        reorderStage = nil
    }

    /// How long slice `start` sounds when played through (its length at the speed it plays).
    func sliceSeconds(_ start: Double) -> Double {
        let p = patch
        let starts = p.sliceStarts
        guard let i = starts.firstIndex(where: { abs($0 - start) < 1e-9 }), let b = playing ?? sample else { return 0 }
        let end = i + 1 < starts.count ? starts[i + 1] : p.end
        return max(end - start, 0) * Double(b.frames) / max(sampleRate, 1) / max(p.slicePad(at: start).time.speed, 0.25)
    }

    /// Plays slice `start` once on the key it is on now (a card tap, a preview step).
    private func playSlice(_ start: Double, after delay: Double, card: Int?) {
        let p = patch
        guard let key = p.keyStarts.firstIndex(where: { abs($0 - start) < 1e-9 }) else { return }
        let note = p.sliceStartKey + key
        guard note <= 127 else { return }
        let length = sliceSeconds(start)
        let on = DispatchWorkItem { [weak self] in
            self?.engine.direct(QSDirect.noteEvent(note, velocity: 100, on: true))
            self?.previewNotes.insert(note)
            if let card { self?.previewCard = card }
        }
        let off = DispatchWorkItem { [weak self] in
            self?.engine.direct(QSDirect.noteEvent(note, velocity: 0, on: false))
            self?.previewNotes.remove(note)
        }
        previewSteps += [on, off]
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: on)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + max(length - 0.002, 0.01), execute: off)
    }

    /// Plays one slice through (a staged card's tap).
    func auditionSlice(_ start: Double) {
        stopPreview()
        playSlice(start, after: 0, card: nil)
    }

    /// PREVIEW: the staged order played through once, each slice straight after the one before,
    /// with the sampler's own sound (its pitch, filter, amp, each slice's settings).
    func previewReorder() {
        guard let stage = reorderStage, sample != nil else { return }
        stopPreview()
        var at = 0.0
        for (i, start) in stage.enumerated() {
            playSlice(start, after: at, card: i)
            at += sliceSeconds(start)
        }
        let done = DispatchWorkItem { [weak self] in self?.previewSteps = []; self?.previewCard = nil }
        previewSteps.append(done)
        DispatchQueue.main.asyncAfter(deadline: .now() + at + 0.05, execute: done)
    }

    func stopPreview() {
        guard !previewSteps.isEmpty else { return }
        previewSteps.forEach { $0.cancel() }
        previewSteps = []
        previewCard = nil
        // Whatever the preview held is let go.
        for note in previewNotes { engine.direct(QSDirect.noteEvent(note, velocity: 0, on: false)) }
        previewNotes = []
    }

    // MARK: Display

    /// One playhead per sounding voice (read each frame by the waveform's playhead layer).
    var playheads: QSPlayheads { engine.heads }

    /// A marker position moved by a drag, snapped to a zero crossing when Snap is on.
    func snapped(_ fraction: Double) -> Double {
        guard patch.snapZeroCrossing, let b = sample, b.frames > 2 else { return fraction }
        let f = Int(fraction * Double(b.frames))
        return Double(QSSlicer.zeroCrossing(near: f, in: b, sampleRate: sampleRate)) / Double(b.frames)
    }
}

enum QuickSamplerStock {
    static let typeID = QuickSamplerEngine.stockTypeID

    static let descriptor = StockDescriptor(
        typeID: typeID,
        displayName: "Q-SAMPLER",
        subtitle: "One-sample instrument · Classic, One Shot, Slice, Recorder",
        kind: .instrument,
        category: nil,
        searchTags: ["sampler", "q-sampler", "q sampler", "quick sampler", "sample", "keyboard", "one shot", "slice", "chop", "recorder", "exs"],
        make: { QuickSamplerInstance() },
        automation: StockAutomation(
            specs: { _ in QuickSamplerStock.specs },
            spec: { id in QuickSamplerStock.specs.first { $0.id == id } },
            value: { id, data in QSAuto.byID[id.rawValue]?.value(in: QuickSamplerStock.patch(from: data)) }
        ),
        instrumentCategory: .sampler
    )

    static func patch(from data: Data?) -> QSPatch { QSPatch.decoded(data) }

    /// Q-Sampler's automatable knobs (Engine/QuickSamplerDSP.swift).
    static var specs: [ParameterSpec] { QSAuto.specs }

    /// One encoding everywhere, so saved copies compare equal.
    static func encode(_ patch: QSPatch) -> Data? { patch.encodedSorted() }
}

extension QSPatch {
    /// A new sound in the sampler, un-edited: the whole file played forward as a One Shot (every
    /// note plays it through to its end, MONO: a new hit cuts the last), no trim, fades, loop, reverse or tempo stretch, mapped
    /// from C3 (NoteName.sampleRoot) so it pitches 3 octaves up and down. Slice mode stays Slice
    /// (the new sound is sliced again); the tone settings (filter, envelopes, modulation) stay.
    mutating func takeSample(fileName: String, name: String) {
        sampleFile = fileName
        sampleName = name
        detectedKeyLabel = nil
        masterPitchDrum = nil
        masterPitchBakedSemitones = nil
        if mode != .slice { choose(.oneShot) }
        start = 0; end = 1; fadeIn = 0; fadeOut = 0; reverse = false; followTempo = false
        loop = .off; loopStart = 0; loopEnd = 1; loopCrossfade = 0
        slices = []
        slicePads = []
        QSHotCues.clearAll(&self)
        rootKey = NoteName.sampleRoot; rootCents = 0; sliceStartKey = 24
        originalTempo = QuickSamplerHost.tempo(fromName: name) ?? 0
    }

    /// Switches the play mode. One Shot always starts MONO (Voices 1: a new hit cuts the one
    /// before, as drums and Step Sequencer lanes want, 2026-11-17); Voices can be raised again after.
    mutating func choose(_ m: QSMode) {
        mode = m
        if m == .oneShot { voices = 1 }
    }
}
