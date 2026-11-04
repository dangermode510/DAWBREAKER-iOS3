// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation
import SwiftUI

// MARK: - Quick Sampler as a built-in instrument
//
// The instance owns the patch (the face edits it, the project saves it as the instrument's
// state), the sample decoded at the engine's rate, and the voice engine
// (Engine/QuickSamplerDSP.swift). The sample file lives in the project's Audio folder
// (`QuickSampler-<uuid>.<ext>`), copied in when it is loaded, so the project reopens with it.
//
// Follow Tempo plays a time-stretched copy (Engine/TimeStretch.swift, pitch kept) made for
// the song's tempo × Speed; it is made again on a background queue whenever the tempo moves.
// Recorder mode records the audio input (AudioEngine.samplerTap) into a new sample.

/// What every Quick Sampler shares: where samples live, and the engine (for the input).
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

    /// Copies an audio file into the Audio folder (the caller has any security scope open).
    /// Returns the new file name, or nil when it can't be read or copied.
    static func importFile(_ url: URL) -> String? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard (try? AVAudioFile(forReading: url)) != nil else { return nil }
        try? FileManager.default.createDirectory(at: audioFolder, withIntermediateDirectories: true)
        let ext = url.pathExtension.isEmpty ? "wav" : url.pathExtension
        let name = "QuickSampler-\(UUID().uuidString).\(ext)"
        do { try FileManager.default.copyItem(at: url, to: audioFolder.appendingPathComponent(name)) } catch { return nil }
        return name
    }

    /// A patch for a sample just copied in: mapped from C1, everything else at its default.
    static func patch(fileName: String, sampleName: String) -> QSPatch {
        var p = QSPatch()
        p.sampleFile = fileName
        p.sampleName = sampleName
        p.rootKey = QSPatch.defaultRootKey
        p.sliceStartKey = QSPatch.defaultRootKey
        p.originalTempo = tempo(fromName: sampleName) ?? 0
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

final class QuickSamplerInstance: StockInstance, ObservableObject {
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
    @Published var recordThreshold: Double = -40       // dB; "Arm" waits for the input to cross it
    @Published var armed = false

    private let readout = StockReadoutCoalescer()
    var parameterReadout: ((String, String) -> Void)? {
        get { readout.output }
        set { readout.output = newValue }
    }

    private var sampleRate: Double = 48_000
    /// What plays: the sample, or its Follow Tempo copy.
    private var playing: ClipBuffer? = nil
    private var runtime: QSRuntime? = nil
    private var runtimeKey: (ObjectIdentifier?, [Double]) = (nil, [])
    /// Runtimes the audio thread may still hold for a moment; released here, not there.
    private var retired: [QSRuntime] = []
    private var loadGeneration = 0
    private var stretchGeneration = 0
    private var stretchedFor: (file: String, rate: Double)? = nil
    private var tempoTimer: Timer? = nil
    private var recordTimer: Timer? = nil
    private var recordedL: [Float] = []
    private var recordedR: [Float] = []

    init() {
        sampleRate = QuickSamplerHost.engine?.sampleRate ?? 48_000
        engine.onPrepare = { [weak self] rate in self?.rateChanged(rate) }
        publish()
    }

    deinit {
        tempoTimer?.invalidate()
        recordTimer?.invalidate()
        if recording { QuickSamplerHost.engine?.samplerTap.enabled = false }
    }

    var audioProcessor: AudioProcessor? { nil }
    var instrument: StockInstrument? { engine }

    func stateData() -> Data? { QuickSamplerStock.encode(patch) }

    func restore(_ data: Data) {
        guard let p = try? JSONDecoder().decode(QSPatch.self, from: data) else { return }
        let fileChanged = p.sampleFile != patch.sampleFile
        patch = p
        if fileChanged { loadSample() } else { refreshPlaying() }
        updateTempoWatch()
    }

    @MainActor func makeFace() -> AnyView {
        AnyView(QuickSamplerFace(sampler: self))
    }

    // MARK: Edits

    /// Every face edit: the patch is kept in range, slices follow their settings, the engine
    /// gets the new values, and the control bar shows what moved.
    func update(_ name: String? = nil, _ value: ((QSPatch) -> String)? = nil, _ body: (inout QSPatch) -> Void) {
        var p = patch
        body(&p)
        p.sanitize()
        guard p != patch else { return }
        let old = patch
        patch = p
        if p.mode == .slice && (old.mode != .slice || Self.slicingChanged(old, p) || p.slices.isEmpty) && !Self.slicesEdited(old, p) {
            resliceNow()
        }
        if old.followTempo != p.followTempo || old.originalTempo != p.originalTempo || old.speed != p.speed {
            refreshPlaying()
            updateTempoWatch()
        } else {
            publish()
        }
        if let name, let value { readout.report(name.uppercased(), value(patch)) }
    }

    private static func slicingChanged(_ a: QSPatch, _ b: QSPatch) -> Bool {
        a.sliceMode != b.sliceMode || a.sliceSensitivity != b.sliceSensitivity || a.sliceDivision != b.sliceDivision
            || a.sliceCount != b.sliceCount || a.start != b.start || a.end != b.end
            || (b.sliceMode == .beat && a.originalTempo != b.originalTempo)
    }

    private static func slicesEdited(_ a: QSPatch, _ b: QSPatch) -> Bool { a.slices != b.slices }

    /// Slice mode: cut the sample again from the slice settings.
    func resliceNow() {
        guard let sample else { return }
        patch.slices = QSSlicer.slices(patch, buffer: sample, sampleRate: sampleRate)
        publish()
    }

    // MARK: Loading

    /// Loads a new file (already in the Audio folder) as this sampler's sample.
    func setSample(fileName: String, name: String) {
        var p = patch
        p.sampleFile = fileName
        p.sampleName = name
        p.start = 0; p.end = 1; p.loopStart = 0; p.loopEnd = 1; p.fadeIn = 0; p.fadeOut = 0
        p.slices = []
        p.originalTempo = QuickSamplerHost.tempo(fromName: name) ?? 0
        if p.mode == .recorder { p.mode = .classic }
        patch = p
        loadSample()
        readout.report("SAMPLE", name)
    }

    /// Empties the sampler (the file stays in the Audio folder for undo / other projects).
    func removeSample() {
        patch.sampleFile = nil
        patch.sampleName = ""
        patch.slices = []
        loadSample()
    }

    /// The engine's rate (sample positions → seconds on the face).
    var currentSampleRate: Double { sampleRate }

    /// Copies a file in (Files, a Library drop) and loads it.
    @discardableResult
    func importAndLoad(_ url: URL) -> Bool {
        guard let name = QuickSamplerHost.importFile(url) else { status = "Couldn't read \(url.lastPathComponent)"; return false }
        setSample(fileName: name, name: url.deletingPathExtension().lastPathComponent)
        return true
    }

    private func loadSample() {
        loadGeneration += 1
        let generation = loadGeneration
        guard let file = patch.sampleFile else {
            sample = nil; playing = nil; status = nil; publish(); return
        }
        let url = QuickSamplerHost.audioFolder.appendingPathComponent(file)
        let rate = sampleRate
        status = "Loading…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let buffer = AudioClipStore.decode(url, to: rate)
            DispatchQueue.main.async {
                guard let self, self.loadGeneration == generation else { return }
                self.sample = buffer
                self.status = buffer == nil ? "Sample missing: \(self.patch.sampleName)" : nil
                if let buffer {
                    if self.patch.originalTempo <= 0 { self.detectTempo(buffer) }
                    if self.patch.mode == .slice && self.patch.slices.isEmpty {
                        self.patch.slices = QSSlicer.slices(self.patch, buffer: buffer, sampleRate: rate)
                    }
                }
                self.stretchedFor = nil
                self.refreshPlaying()
            }
        }
    }

    private func rateChanged(_ rate: Double) {
        guard abs(rate - sampleRate) > 1 else { return }
        sampleRate = rate
        stretchedFor = nil
        loadSample()
    }

    // MARK: Analysis

    private func detectTempo(_ b: ClipBuffer) {
        let seconds = Double(b.frames) / sampleRate
        guard seconds > 1.5 else { return }          // a one-shot hit has no tempo
        let (x, r) = AudioAnalysis.monoDecimated(left: b.left, right: b.right, frames: b.frames, sampleRate: sampleRate, maxSeconds: 60)
        guard let t = AudioAnalysis.tempo(x, sampleRate: r), t.confidence > 0.2 else { return }
        patch.originalTempo = AudioAnalysis.loopCorrected(t.bpm, seconds: seconds, beatsPerBar: 4)
    }

    /// Root Key from the sample's main note (Pitch Detection); the cents go in its tuning.
    func detectRootKey() {
        guard let b = sample else { return }
        status = "Detecting root key…"
        let rate = sampleRate
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let (x, r) = AudioAnalysis.monoDecimated(left: b.left, right: b.right, frames: b.frames, sampleRate: rate, maxSeconds: 20)
            let p = AudioAnalysis.dominantPitch(x, sampleRate: r)
            DispatchQueue.main.async {
                guard let self else { return }
                self.status = nil
                guard let p else { self.flashStatus("No clear pitch: root stays \(QSPatch.noteName(self.patch.rootKey))"); return }
                self.update("Root Key", { QSPatch.noteName($0.rootKey) + String(format: " %+.0f c", $0.rootCents) }) {
                    $0.rootKey = p.midi; $0.rootCents = p.cents
                }
            }
        }
    }

    func detectTempoNow() {
        guard let b = sample else { return }
        let before = patch.originalTempo
        patch.originalTempo = 0
        detectTempo(b)
        if patch.originalTempo <= 0 { patch.originalTempo = before; flashStatus("No steady tempo found") }
        refreshPlaying()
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
        return abs(r - 1) < 0.002 ? nil : r
    }

    private func updateTempoWatch() {
        if patch.followTempo {
            guard tempoTimer == nil else { return }
            tempoTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tempoTick() }
        } else {
            tempoTimer?.invalidate(); tempoTimer = nil
        }
    }

    private func tempoTick() {
        guard patch.followTempo, let file = patch.sampleFile else { return }
        let want = wantedStretch ?? 1
        let have = stretchedFor?.file == file ? stretchedFor!.rate : 1
        if abs(want - have) > 0.002 { refreshPlaying() }
    }

    /// Picks what plays (the sample or a stretched copy) and publishes.
    private func refreshPlaying() {
        guard let sample, let file = patch.sampleFile else { playing = nil; publish(); return }
        guard let rate = wantedStretch else {
            playing = sample; stretchedFor = nil; publish(); return
        }
        if let s = stretchedFor, s.file == file, abs(s.rate - rate) < 0.002 { publish(); return }
        stretchGeneration += 1
        let generation = stretchGeneration
        let source = QuickSamplerHost.audioFolder.appendingPathComponent(file)
        let target = QuickSamplerHost.stretchFolder.appendingPathComponent("\(file)-\(Int(rate * 10_000)).caf")
        let engineRate = sampleRate
        status = "Following tempo…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var buffer: ClipBuffer? = nil
            if FileManager.default.fileExists(atPath: target.path) || (try? TimeStretch.render(source, to: target, rate: rate)) != nil {
                buffer = AudioClipStore.decode(target, to: engineRate)
            }
            DispatchQueue.main.async {
                guard let self, self.stretchGeneration == generation else { return }
                self.status = buffer == nil ? "Couldn't follow tempo" : nil
                self.playing = buffer ?? sample
                self.stretchedFor = buffer == nil ? nil : (file, rate)
                self.publish()
            }
        }
    }

    // MARK: Publish to the audio thread

    private func publish() {
        let frames = playing?.frames ?? 0
        let starts = patch.sliceStarts
        let key = (playing.map { ObjectIdentifier($0) }, starts)
        if runtime == nil || key.0 != runtimeKey.0 || key.1 != runtimeKey.1 {
            if let old = runtime {
                retired.append(old)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    guard let self, !self.retired.isEmpty else { return }
                    self.retired.removeFirst()
                }
            }
            runtime = QSRuntime(buffer: playing, sliceFrames: starts.map { min(max(Int(($0 * Double(frames)).rounded()), 0), max(frames - 1, 0)) })
            runtimeKey = key
        }
        engine.publish(QSParams(patch, frames: frames), runtime: runtime)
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

    // MARK: Display

    /// Where the newest voice is in the sample (0 … 1), -1 when silent.
    var playheadFraction: Double { engine.playheadFraction }

    func isSounding(_ note: Int) -> Bool {
        note < 64 ? engine.activeLow & (1 << UInt64(note)) != 0 : (note < 128 && engine.activeHigh & (1 << UInt64(note - 64)) != 0)
    }

    /// A marker position moved by a drag, snapped to a zero crossing when Snap is on.
    func snapped(_ fraction: Double) -> Double {
        guard patch.snapZeroCrossing, let b = sample, b.frames > 2 else { return fraction }
        let f = Int(fraction * Double(b.frames))
        return Double(QSSlicer.zeroCrossing(near: f, in: b, sampleRate: sampleRate)) / Double(b.frames)
    }
}

enum QuickSamplerStock {
    static let typeID = "danger.quicksampler"

    static let descriptor = StockDescriptor(
        typeID: typeID,
        displayName: "QUICK SAMPLER",
        subtitle: "One-sample instrument · Classic, One Shot, Slice, Recorder",
        kind: .instrument,
        category: nil,
        searchTags: ["sampler", "quick sampler", "sample", "keyboard", "one shot", "slice", "chop", "recorder", "exs"],
        make: { QuickSamplerInstance() }
    )

    /// One encoding everywhere, so saved copies compare equal.
    static func encode(_ patch: QSPatch) -> Data? {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return try? e.encode(patch)
    }
}
