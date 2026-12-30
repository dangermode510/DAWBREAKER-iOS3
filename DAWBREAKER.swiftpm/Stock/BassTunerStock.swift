// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import AVFoundation
import SwiftUI
#if canImport(DAWNative)
import DAWNative
#endif

// Offline sample utility. The insert deliberately passes the track through unchanged;
// only the dropped file is analysed and printed. No work runs on the audio callback.
enum BassTunerStock {
    static let typeID = "danger.stock.808tuner"
    static let descriptor = StockDescriptor(typeID: typeID, displayName: "808 TUNER",
        subtitle: "Sample pitch and project-key tuning", kind: .audioEffect, category: .pitch,
        searchTags: ["808", "bass", "sub", "sample", "pitch", "tuner", "cents", "key"],
        make: { BassTunerInstance() })
}

private final class BassTunerPassThrough: AudioProcessor {
    let typeID = BassTunerStock.typeID
    var latencySamples: Int { 0 }
    func prepare(sampleRate: Double, maximumFrames: Int) {}
    func reset() {}
    func setParameter(_ id: ParameterID, value: Double) {}
    func process(_ block: StereoBlock) {}
    func publishTelemetry(into slot: inout ModuleTelemetry) {}
}

struct BassTunerReading: Codable, Equatable {
    let hz: Double
    let confidence: Double
    var exactMIDI: Double { 69 + 12 * log2(hz / 440) }
    var midi: Int { Int(exactMIDI.rounded()) }
    var cents: Double { (exactMIDI - Double(midi)) * 100 }
    var note: String { AudioAnalysis.noteName(midi) }
    var valid: Bool { hz.isFinite && (19.9...1200).contains(hz) && confidence.isFinite && (0...1).contains(confidence) }

    static func measure(_ sample: BBSampleBuffer, scan: BassTunerScan) -> BassTunerReading? {
        let p = daw_bass_measure_progress(sample.left, sample.right, sample.length, sample.sampleRate, { reading, progress, context in
            guard let context else { return 0 }
            let scan = Unmanaged<BassTunerScan>.fromOpaque(context).takeUnretainedValue()
            return scan.report(reading, fraction: progress)
        }, Unmanaged.passUnretained(scan).toOpaque())
        let result = BassTunerReading(hz: p.hz, confidence: p.confidence)
        return result.valid ? result : nil
    }

    /// Nearest occurrence of the project's tonic, not a random note in its scale.
    /// On a tie prefer the lower note, preserving the sample's bass register.
    func target(root: Int) -> Int {
        let r = ((root % 12) + 12) % 12
        let low = Int(floor((exactMIDI - Double(r)) / 12)) * 12 + r
        return exactMIDI - Double(low) <= Double(low + 12) - exactMIDI ? low : low + 12
    }
}

/// Used synchronously by the offline C++ detector; the closure dispatches throttled UI
/// updates and the ticket supplies cooperative cancellation.
final class BassTunerScan {
    let ticket: LoadTicket
    let update: (BassTunerReading?, Double) -> Void
    private var last = DispatchTime(uptimeNanoseconds: 0)
    init(ticket: LoadTicket, update: @escaping (BassTunerReading?, Double) -> Void) {
        self.ticket = ticket; self.update = update
    }
    func report(_ p: DAWBassPitch, fraction: Double) -> Int32 {
        if ticket.isCancelled { return 0 }
        let now = DispatchTime.now()
        if now.uptimeNanoseconds - last.uptimeNanoseconds >= 100_000_000 || fraction == 1 {
            last = now
            let reading = BassTunerReading(hz: p.hz, confidence: p.confidence)
            update(reading.valid ? reading : nil, fraction)
        }
        return 1
    }
}

struct BassTunerRecord: Codable, Equatable {
    var sourceID = UUID()
    var sourceName: String
    var before: BassTunerReading
    var after: BassTunerReading?
    var target: Int?
    var correction: Double?
    var outputName: String?
    var valid: Bool {
        guard before.valid, !sourceName.isEmpty, sourceName.utf8.count <= 1024 else { return false }
        if let after, let target, let correction, let outputName {
            return after.valid && (-24...140).contains(target) && correction.isFinite &&
                abs(correction) <= 650 && outputName.hasSuffix(".wav") &&
                outputName == (outputName as NSString).lastPathComponent &&
                outputName.utf8.count <= 255
        }
        return after == nil && target == nil && correction == nil && outputName == nil
    }
}

final class BassTunerInstance: ObservableObject, StockInstance, StockProjectState {
    private let processor = BassTunerPassThrough()
    var audioProcessor: AudioProcessor? { processor }
    var instrument: StockInstrument? { nil }
    var parameterReadout: ((String, String) -> Void)?
    var stateEdited: ((Data, StockEditPhase, String, [(ParameterID, Double)]) -> Void)?
    @Published private(set) var record: BassTunerRecord?
    @Published private(set) var busy = false
    @Published private(set) var status = "DROP A SOUND OR BROWSE FILES"
    @Published private(set) var peaks: [Float] = []
    @Published private(set) var canTune = false
    @Published private(set) var liveReading: BassTunerReading?
    @Published private(set) var progress: Double?
    private var original: BBSampleBuffer?
    private var ticket: LoadTicket?
    // Serialize expensive analysis/prints for this instance. A superseded job
    // cannot publish a result or create a Library entry.
    private let work = DispatchQueue(label: "DAWBREAKER.808Tuner", qos: .userInitiated)

    @MainActor func makeFace() -> AnyView { AnyView(BassTunerFace(instance: self)) }

    func stateData() -> Data? { try? JSONEncoder().encode(record) }
    func restore(_ data: Data) { projectStateChanged(data) }
    func automatedParameters(_ ids: Set<ParameterID>) {}
    func projectStateChanged(_ data: Data?) {
        let incoming = data.flatMap { try? JSONDecoder().decode(BassTunerRecord?.self, from: $0) } ?? nil
        let safe = incoming?.valid == true ? incoming : nil
        guard record != safe else { return }
        ticket?.cancel(); ticket = nil; busy = false; liveReading = nil; progress = nil
        if safe?.sourceID != record?.sourceID {
            original = nil; peaks = []; canTune = false
        }
        record = safe
        status = safe == nil ? "DROP A SOUND OR BROWSE FILES" :
            safe?.after != nil ? "FINAL TUNED RESULT" :
                original != nil ? "FINAL PITCH" : "FINAL PITCH • DROP ORIGINAL TO TUNE"
    }

    private func publish(_ reading: BassTunerRecord, label: String) {
        record = reading
        if let data = stateData() { stateEdited?(data, .discrete, label, []) }
    }

    func cancel() {
        ticket?.cancel(); ticket = nil; busy = false; liveReading = nil; progress = nil
        status = record == nil ? "DROP A SOUND OR BROWSE FILES" : "FINAL RESULT"
    }

    func load(_ url: URL, bookmark: Data? = nil) {
        guard url.isFileURL else { status = "CHOOSE A LOCAL AUDIO FILE"; return }
        ticket?.cancel()
        let job = LoadTicket(); ticket = job; busy = true; liveReading = nil; progress = nil; status = "READING SAMPLE…"
        work.async { [weak self] in
            let close = FileLoading.openScope(bookmark)
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() }; close() }
            do {
                let resolved = SampleLoader.stockFile(url)
                guard FileLoading.makeLocal(resolved, ticket: job) == .local else {
                    throw TunerFailure("COULDN'T OPEN SOUND • CHECK FILE ACCESS")
                }
                if let why = ImportLimits.refusal(resolved, kind: .audio, checkExtension: false) { throw TunerFailure(why) }
                let sample = try SampleLoader.load(resolved)
                guard !job.isCancelled else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.ticket === job, !job.isCancelled else { return }
                    self.status = "ANALYSING FUNDAMENTAL…"
                }
                let scan = BassTunerScan(ticket: job) { [weak self] reading, fraction in
                    DispatchQueue.main.async {
                        guard let self, self.ticket === job, !job.isCancelled else { return }
                        self.liveReading = reading; self.progress = fraction
                    }
                }
                guard let pitch = BassTunerReading.measure(sample, scan: scan) else {
                    throw TunerFailure("NO STABLE PITCH DETECTED • TRY A TONAL ONE-SHOT")
                }
                let result = BassTunerRecord(sourceName: url.deletingPathExtension().lastPathComponent, before: pitch)
                guard result.valid else { throw TunerFailure("INVALID SAMPLE RESULT") }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.ticket === job, !job.isCancelled else { return }
                    self.ticket = nil; self.busy = false; self.liveReading = nil; self.progress = nil; self.original = sample
                    self.peaks = sample.overview; self.canTune = true
                    self.status = "FINAL PITCH"
                    self.publish(result, label: "Analyse 808 sample")
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.ticket === job, !job.isCancelled else { return }
                    self.ticket = nil; self.busy = false; self.liveReading = nil; self.progress = nil
                    // An unsupported file never supplies a fabricated pitch or replaces a good result.
                    self.status = error.localizedDescription
                }
            }
        }
    }

    func tune(root: Int) {
        guard !busy, let source = original, let before = record?.before, var result = record else { return }
        let target = before.target(root: root)
        let cents = (Double(target) - before.exactMIDI) * 100
        let job = LoadTicket(); ticket = job; busy = true; status = "TUNING TO \(AudioAnalysis.noteName(target))…"
        // Stage outside the Library until the exact output has been measured and this
        // request is still current. The original sound is never written.
        work.async { [weak self] in
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("808-\(UUID().uuidString).wav")
            do {
                let n = source.length
                var l = [Float](repeating: 0, count: n), r = [Float](repeating: 0, count: n)
                var applied = cents
                var measured: BassTunerReading?
                for _ in 0..<2 {
                    guard !job.isCancelled else { return }
                    let ok = l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
                        daw_bass_tune(source.left, source.right, n, source.sampleRate, before.hz, applied,
                                      lp.baseAddress!, rp.baseAddress!)
                    } }
                    guard ok != 0 else { throw TunerFailure("TUNING COULDN'T RENDER THIS SOUND") }
                    let p = l.withUnsafeBufferPointer { lp in r.withUnsafeBufferPointer { rp in
                        daw_bass_measure(lp.baseAddress!, rp.baseAddress!, n, source.sampleRate)
                    } }
                    let reading = BassTunerReading(hz: p.hz, confidence: p.confidence)
                    guard reading.valid else { throw TunerFailure("TUNED PITCH COULDN'T BE VERIFIED") }
                    let error = (Double(target) - reading.exactMIDI) * 100
                    if abs(error) <= 5 { measured = reading; break }
                    // Always render the intact source again, never retune an already shifted file.
                    applied += error
                }
                guard let after = measured else { throw TunerFailure("COULDN'T LOCK TO PROJECT KEY • ORIGINAL UNCHANGED") }
                guard !job.isCancelled else { return }
                try Self.write(l, r, stereo: source.stereo, rate: source.sampleRate, to: temporary)
                let note = AudioAnalysis.noteName(target)
                // Keep filenames bounded and unique even if two plug-in instances tune simultaneously.
                var base = ""
                for c in result.sourceName where base.utf8.count + String(c).utf8.count <= 120 { base.append(c) }
                if base.isEmpty { base = "Sample" }
                let name = "\(base) TUNED \(note) \(UUID().uuidString.prefix(8)).wav"
                result.after = after; result.target = target; result.correction = applied; result.outputName = name
                let finished = result
                DispatchQueue.main.async { [weak self] in
                    defer { try? FileManager.default.removeItem(at: temporary) }
                    guard let self, self.ticket === job, !job.isCancelled else { return }
                    self.ticket = nil; self.busy = false
                    do {
                        guard let dest = InputPath.inside(ImportedSounds.samples.folder, name, existing: false) else {
                            throw TunerFailure("INVALID TUNED SAMPLE NAME")
                        }
                        try FileManager.default.moveItem(at: temporary, to: dest) // never replace
                        self.status = "FINAL TUNED RESULT • SAVED TO LIBRARY"
                        self.publish(finished, label: "Tune 808 sample")
                        NotificationCenter.default.post(name: ImportedSounds.changed, object: nil)
                    } catch { self.status = "COULDN'T SAVE TUNED SAMPLE" }
                }
            } catch {
                try? FileManager.default.removeItem(at: temporary)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.ticket === job, !job.isCancelled else { return }
                    self.ticket = nil; self.busy = false; self.status = error.localizedDescription
                }
            }
        }
    }

    var outputURL: URL? {
        guard let name = record?.outputName,
              let url = InputPath.inside(ImportedSounds.samples.folder, name),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private static func write(_ left: [Float], _ right: [Float], stereo: Bool, rate: Double, to url: URL) throws {
        let channels = stereo ? 2 : 1
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
            AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        let writer = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: 8192),
              let data = buffer.floatChannelData else { throw TunerFailure("COULDN'T WRITE WAV") }
        var i = 0
        while i < left.count {
            let n = min(8192, left.count-i)
            buffer.frameLength = AVAudioFrameCount(n)
            left.withUnsafeBufferPointer { data[0].update(from: $0.baseAddress!+i, count: n) }
            if stereo { right.withUnsafeBufferPointer { data[1].update(from: $0.baseAddress!+i, count: n) } }
            try writer.write(from: buffer); i += n
        }
    }

    private struct TunerFailure: LocalizedError {
        let text: String
        init(_ text: String) { self.text = text }
        var errorDescription: String? { text }
    }

    deinit { ticket?.cancel() }
}
