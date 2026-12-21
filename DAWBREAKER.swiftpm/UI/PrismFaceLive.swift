// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - What PRISM EQ's face draws from the engine
//
// About thirty times a second the open face gets, from the processor itself (never worked out in
// the page): the analyzer's input, output and sidechain key spectra on the face's own frequency
// grid in dBFS, every dynamic band's movement and the level its detector hears, the spectral
// stage's movement per frequency, AUTO GAIN's trim, and the side chain menu (None, the device
// inputs, then the song's tracks and auxes) with the slot's pick. dbface_f7.js `calc` draws these
// in place of its own picture whenever they are fresh.

@MainActor
final class PrismFaceLive {
    /// The face's frequency grid: `N` points, 30 Hz…16 kHz on a log scale (dbface_engine.js uHz).
    static let points = 300
    static let grid: [Double] = (0..<points).map { 30 * pow(16000.0 / 30, Double($0) / Double(points - 1)) }

    private var fft: KitFFT?
    private var hann: [Float] = []
    private var pre: [Float] = [], post: [Float] = [], key: [Float] = []
    /// The side chain menu as last sent, and what each row picks (nil = None).
    private var keySent = ""
    private(set) var keyRows: [KeyRow] = []

    enum KeyRow: Equatable { case none, input(InputChannels), channel(UUID) }

    /// The analyzer window for the face's RESOLUTION (Low … Max).
    static func window(resolution: Int) -> Int { [2048, 4096, 8192, 8192][min(max(resolution, 0), 3)] }

    /// The script that hands the face its live picture.
    func script(_ instance: PrismEQInstance, slot: UUID?, session: Session?) -> String {
        let processor = instance.processor, patch = instance.model.patch
        var live: [String: Any] = [:]
        if patch.analyzer > 0 {
            let n = Self.window(resolution: patch.analyzerResolution)
            if fft?.n != n {
                fft = KitFFT(size: n)
                hann = (0..<n).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n - 1))) }
                pre = [Float](repeating: 0, count: n); post = pre; key = pre
            }
            let keyed = pre.withUnsafeMutableBufferPointer { p in
                post.withUnsafeMutableBufferPointer { q in
                    key.withUnsafeMutableBufferPointer { k in
                        processor.tap.copy(pre: p.baseAddress!, post: q.baseAddress!, key: k.baseAddress!, count: n)
                    }
                }
            }
            let rate = processor.tap.sampleRate
            live["pre"] = spectrum(pre, rate: rate)
            live["post"] = spectrum(post, rate: rate)
            if keyed { live["key"] = spectrum(key, rate: rate) }
        }
        // Each used band's movement and detector level, by its slot.
        let moves = processor.mailbox.readDynamicGains(), heard = processor.mailbox.readLevels()
        var dm: [String: Double] = [:], lv: [String: Double] = [:]
        for (s, b) in patch.bands.enumerated() where b.used && b.dynamic {
            dm[String(s)] = (Double(moves[s]) * 100).rounded() / 100
            lv[String(s)] = (Double(heard[s]) * 10).rounded() / 10
        }
        live["dm"] = dm
        live["lv"] = lv
        let curve = processor.mailbox.readSpectralCurve()
        if curve.count > 1 { live["sm"] = Self.onGrid(curve, binHz: processor.tap.sampleRate / Double(2 * (curve.count - 1)), signed: true) }
        live["ag"] = patch.autoGain ? (Double(processor.mailbox.readAutoGain()) * 100).rounded() / 100 : 0
        // Taken out of the sound while a track is played live (its delay is over the live limit).
        if let slot, let session, session.engine.lowLatencyBypassed.contains(slot) {
            live["out"] = ["ms": Double(processor.latencySamples) / max(processor.tap.sampleRate, 1) * 1000,
                           "mode": session.engine.lowLatencyMode ? 1 : 0]
        }
        var js = "__dbf.prismLive(\(PluginFaceWire.json(live)));"
        if let slot, let session { js += keyMenu(slot, session) }
        return js
    }

    /// The side chain menu, only when it changed.
    private func keyMenu(_ slot: UUID, _ session: Session) -> String {
        var rows: [KeyRow] = [.none] + InputChannels.allCases.map { .input($0) }
        var names = ["None"] + InputChannels.allCases.map(\.title)
        for c in session.sidechainChoices(instance: slot) { rows.append(.channel(c.id)); names.append(c.name) }
        let pick: KeyRow = session.sidechainInput(instance: slot).map { .input($0) }
            ?? session.sidechainSource(instance: slot).map { .channel($0) } ?? .none
        let index = rows.firstIndex(of: pick) ?? 0
        let sent = names.joined(separator: "\n") + "|\(index)"
        guard sent != keySent else { return "" }
        keySent = sent
        keyRows = rows
        return "__dbf.prismKeys(\(PluginFaceWire.json(names)),\(index));"
    }

    /// The face picked row `i` of the side chain menu (one undo step).
    func pickKey(_ i: Int, slot: UUID?, session: Session?) {
        guard let slot, let session, keyRows.indices.contains(i) else { return }
        switch keyRows[i] {
        case .none: session.setSidechainSource(instance: slot, nil)
        case .input(let input): session.setSidechainInput(instance: slot, input)
        case .channel(let id): session.setSidechainSource(instance: slot, id)
        }
        keySent = ""
    }

    /// A window of samples → dBFS on the face's grid (a full-scale sine reads 0 dB).
    private func spectrum(_ x: [Float], rate: Double) -> [Double] {
        guard let fft else { return [] }
        var win = x
        for i in win.indices { win[i] *= hann[i] }
        let mags = fft.magnitudes(win), scale = 4 / Float(fft.n)
        return Self.onGrid(mags.map { 20 * log10(max($0 * scale, 1e-6)) }, binHz: rate / Double(fft.n), signed: false)
    }

    /// Per-bin values (dB) onto the face's grid: the loudest bin (or, `signed`, the largest move)
    /// within half a grid step each side; between bins where the grid is finer than the FFT.
    static func onGrid(_ bins: [Float], binHz: Double, signed: Bool) -> [Double] {
        onGrid(bins, binHz: binHz, signed: signed, frequencies: grid)
    }

    static func onGrid(_ bins: [Float], binHz: Double, signed: Bool, frequencies: [Double]) -> [Double] {
        guard bins.count > 1, binHz > 0, let first = frequencies.first, let last = frequencies.last else { return [] }
        let top = bins.count - 1
        let half = 0.5 * log2(last / first) / Double(max(frequencies.count - 1, 1))
        return frequencies.map { f in
            let a = f * exp2(-half) / binHz, b = f * exp2(half) / binHz
            let lo = Int(ceil(a)), hi = min(Int(floor(b)), top)
            var v: Float
            if lo <= hi {
                v = bins[lo]
                for k in lo...hi where signed ? abs(bins[k]) > abs(v) : bins[k] > v { v = bins[k] }
            } else {
                let x = min(f / binHz, Double(top)), k = min(Int(x), top - 1), t = Float(x - Double(k))
                v = bins[k] + (bins[k + 1] - bins[k]) * t
            }
            return (Double(v) * 10).rounded() / 10
        }
    }
}
