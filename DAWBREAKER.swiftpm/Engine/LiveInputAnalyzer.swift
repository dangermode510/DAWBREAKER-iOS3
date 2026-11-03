// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Live pitch, note and tempo of the incoming audio
//
// The input I/O callback (the sink node, not the render) copies each block into
// `InputAnalysisTap.ring` while the tap is on: one try-lock and a copy, nothing else on that
// thread. A 20 Hz main-thread timer drains the ring and hands the samples to a background
// queue, which runs YIN on the newest 2048 samples (note, cents, Hz) and, once a second,
// the tempo detector on the last eight seconds. Results come back to the main thread as
// `@Published` values. With the tap off the input callback does no extra work at all.

/// The hand-off between the input callback and the analyzer.
final class InputAnalysisTap {
    /// ~0.68 s at 48 kHz; the analyzer drains it 20 times a second.
    let ring = InputRing(capacity: 1 << 15)
    /// Whole-word flag, read by the input callback each block.
    var enabled = false
}

final class LiveInputAnalyzer: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var pitch: AudioAnalysis.Pitch? = nil
    @Published private(set) var tempo: AudioAnalysis.Tempo? = nil
    /// The last steady note (held for ~150 ms), so the readout doesn't flicker between notes.
    @Published private(set) var heldNote: String = "—"

    static let pitchWindow = 2048
    static let tempoSeconds = 8.0

    private weak var engine: AudioEngine?
    private var timer: Timer?
    private let queue = DispatchQueue(label: "dawbreaker.input-analysis", qos: .userInitiated)
    // Owned by `queue` only.
    private var recent: [Float] = []
    private var tempoBuffer: [Float] = []
    private var tempoRate: Double = 24000
    private var sinceTempo = 0.0
    private var lastMidi = -1
    private var sameCount = 0

    init(engine: AudioEngine) { self.engine = engine }

    /// Main thread. Turns the input on if it isn't (asks for the microphone the first time).
    func start(_ done: ((Bool) -> Void)? = nil) {
        guard let engine, !running else { done?(running); return }
        engine.enableInput { [weak self] ok in
            guard let self, ok else { done?(false); return }
            engine.analysisTap.ring.clear()
            engine.analysisTap.enabled = true
            self.running = true
            let rate = engine.sampleRate
            self.queue.async { self.reset(rate: rate) }
            self.timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] _ in self?.tick() }
            done?(true)
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        engine?.analysisTap.enabled = false
        engine?.analysisTap.ring.clear()
        running = false
        pitch = nil
        heldNote = "—"
    }

    func toggle() { running ? stop() : start() }

    /// Main thread, 20 Hz: copy out what arrived, analyse it on the queue.
    private func tick() {
        guard let engine else { return }
        var mono: [Float] = []
        mono.reserveCapacity(4096)
        engine.analysisTap.ring.drain(chunk: 2048) { l, r, n in
            for i in 0..<n { mono.append(0.5 * (l[i] + r[i])) }
        }
        guard !mono.isEmpty else { return }
        let rate = engine.sampleRate
        queue.async { [weak self] in self?.analyse(mono, rate: rate) }
    }

    private func reset(rate: Double) {
        recent = []
        tempoBuffer = []
        tempoRate = rate / Double(AudioAnalysis.decimation(for: rate))
        sinceTempo = 0
        lastMidi = -1
        sameCount = 0
    }

    private func analyse(_ chunk: [Float], rate: Double) {
        recent.append(contentsOf: chunk)
        if recent.count > Self.pitchWindow { recent.removeFirst(recent.count - Self.pitchWindow) }

        let factor = AudioAnalysis.decimation(for: rate)
        var i = 0
        while i + factor <= chunk.count {
            var s: Float = 0
            for k in 0..<factor { s += chunk[i + k] }
            tempoBuffer.append(s / Float(factor))
            i += factor
        }
        let keep = Int(Self.tempoSeconds * tempoRate)
        if tempoBuffer.count > keep { tempoBuffer.removeFirst(tempoBuffer.count - keep) }

        var p: AudioAnalysis.Pitch? = nil
        if recent.count >= Self.pitchWindow { p = AudioAnalysis.pitch(recent, sampleRate: rate) }
        if let p, p.midi == lastMidi { sameCount += 1 } else { sameCount = 0; lastMidi = p?.midi ?? -1 }
        let steady = p != nil && sameCount >= 2

        sinceTempo += Double(chunk.count) / rate
        var t: AudioAnalysis.Tempo?? = nil      // .some(nil) = ran, found nothing
        if sinceTempo >= 1, Double(tempoBuffer.count) >= 4 * tempoRate {
            sinceTempo = 0
            t = .some(AudioAnalysis.tempo(tempoBuffer, sampleRate: tempoRate))
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.running else { return }
            self.pitch = p
            if steady, let p { self.heldNote = p.noteName } else if p == nil { self.heldNote = "—" }
            if let t, let found = t, found.confidence > 0.1 { self.tempo = found }
        }
    }
}
