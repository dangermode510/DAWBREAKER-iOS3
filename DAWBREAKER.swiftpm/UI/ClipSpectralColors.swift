// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
import SwiftUI
import Accelerate

// Display-only frequency data. Never used by the render callback.
struct ClipSpectralData {
    static let hop = 2048
    static let fftSize = 4096
    let bands: [UInt8] // three normalized powers per time block

    struct Mix {
        var low: Float
        var mid: Float
        var high: Float
        var hue: Float { (mid * 0.5 + high) / max(low + mid + high, 0.000001) }
    }

    func mix(from a: Int, to b: Int) -> Mix? {
        let count = bands.count / 3
        guard count > 0 else { return nil }
        let first = min(count - 1, max(0, a / Self.hop))
        let last = min(count - 1, max(first, max(a, b - 1) / Self.hop))
        // Bound overview work even when the whole song fits in one pixel.
        let samples = min(8, last - first + 1)
        var l: Float = 0, m: Float = 0, h: Float = 0
        for j in 0..<samples {
            let i = 3 * (first + (last - first) * j / max(1, samples - 1))
            l += Float(bands[i]); m += Float(bands[i + 1]); h += Float(bands[i + 2])
        }
        let sum = l + m + h
        guard sum > 0 else { return nil }
        return Mix(low: l / sum, mid: m / sum, high: h / sum)
    }

    static func analyze(_ buffer: ClipBuffer, rate: Double) -> ClipSpectralData? {
        guard buffer.frames > 0, rate.isFinite, rate > 0,
              let setup = vDSP_create_fftsetup(12, FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(setup) }
        let n = fftSize
        let window = (0..<n).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n - 1))) }
        var real = [Float](repeating: 0, count: n), imag = real
        var result: [UInt8] = []
        result.reserveCapacity(((buffer.frames + hop - 1) / hop) * 3)
        for start in stride(from: 0, to: buffer.frames, by: hop) {
            // Centre the window on its cached block; zero pad both edges.
            let base = start - (n - hop) / 2
            for i in 0..<n {
                let f = base + i
                if f >= 0 && f < buffer.frames {
                    real[i] = buffer.left[f] * window[i]
                    imag[i] = buffer.right[f] * window[i]
                } else { real[i] = 0; imag[i] = 0 }
            }
            real.withUnsafeMutableBufferPointer { re in
                imag.withUnsafeMutableBufferPointer { im in
                    var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                    vDSP_fft_zip(setup, &split, 1, 12, FFTDirection(FFT_FORWARD))
                }
            }
            var low = 0.0, mid = 0.0, high = 0.0
            // Packing L + iR: the two conjugate bins together give stereo power
            // without cancelling out-of-phase channels or requiring two FFTs.
            for k in 1..<(n / 2) {
                let hz = Double(k) * rate / Double(n)
                guard hz >= 20, hz <= 20_000 else { continue }
                let j = n - k
                let power = Double(real[k]) * Double(real[k]) + Double(imag[k]) * Double(imag[k])
                    + Double(real[j]) * Double(real[j]) + Double(imag[j]) * Double(imag[j])
                if hz < 250 { low += power } else if hz < 3000 { mid += power } else { high += power }
            }
            // Use measured relative band power without a visual weighting bias.
            let total = low + mid + high
            func quantize(_ e: Double) -> UInt8 {
                total.isFinite && total > 1e-12 ? UInt8(min(255, max(0, (255 * e / total).rounded()))) : 0
            }
            result.append(quantize(low)); result.append(quantize(mid)); result.append(quantize(high))
        }
        return ClipSpectralData(bands: result)
    }
}

enum ClipSpectralPalette {
    static let buckets = 16
    static func index(_ hue: Float) -> Int { min(buckets - 1, max(0, Int(hue * Float(buckets - 1)))) }
    static func color(_ index: Int) -> Color {
        let rgb = rgb(Float(index) / Float(buckets - 1))
        return Color(red: rgb.0, green: rgb.1, blue: rgb.2)
    }
    /// Red (lows) through green to blue (highs).
    static func rgb(_ hue: Float) -> (Double, Double, Double) {
        let h = Double(min(max(hue, 0), 1)) * 240 / 60
        let x = 1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)
        switch Int(h) {
        case 0: return (1, x, 0.1)
        case 1: return (x, 1, 0.1)
        case 2: return (0.1, 1, x)
        default: return (0.1, x, 1)
        }
    }
    static func midi(_ pitch: Int, mode: ClipSpectralMode) -> Int {
        if mode == .multiband { return pitch < 60 ? 0 : pitch < 84 ? 7 : 15 }
        return index(min(1, max(0, Float(pitch - 24) / 84)))
    }
}

// Absolute MIDI pitch bands, independent of clip/track colour and octave range.
enum MIDIPreviewBands {
    static let count = 7
    static func band(_ pitch: Int) -> Int {
        switch pitch {
        case ..<48: return 0
        case ..<60: return 1
        case ..<67: return 2
        case ..<76: return 3
        case ..<84: return 4
        case ..<96: return 5
        default: return 6
        }
    }
}

enum MIDIPreviewColors {
    static let mixerKey = "DAWBREAKER.MixerMultibandMIDI.v1"
    static let faderKey = "DAWBREAKER.FaderMultibandMIDI.v1"
    static let mixerAudioKey = "DAWBREAKER.MixerMultibandAudio.v1"
    static let faderAudioKey = "DAWBREAKER.FaderMultibandAudio.v1"
    static let pianoRollKey = "DAWBREAKER.PianoRollPitchColors.v1"
    static let palette: [Color] = [
        Color(red: 1, green: 0.27, blue: 0.27),
        Color(red: 1, green: 0.48, blue: 0.18),
        Color(red: 1, green: 0.79, blue: 0.24),
        Color(red: 0.42, green: 0.85, blue: 0.39),
        Color(red: 0.20, green: 0.84, blue: 0.87),
        Color(red: 0.33, green: 0.61, blue: 1),
        Color(red: 0.72, green: 0.47, blue: 1)
    ]
}

// Audio waveform height shows amplitude; the stacked colours show the
// relative spectral energy for the same source-frame interval.
enum PreviewAudioBands {
    static let palette = [MIDIPreviewColors.palette[0], MIDIPreviewColors.palette[3], MIDIPreviewColors.palette[5]]
    static func add(_ rect: CGRect, mix: ClipSpectralData.Mix?, to paths: inout [Path]) {
        guard let mix else { paths[0].addRect(rect); return }
        let low = rect.height * CGFloat(mix.low)
        let middle = rect.height * CGFloat(mix.mid)
        let high = max(0, rect.height - low - middle)
        if low > 0 { paths[1].addRect(CGRect(x: rect.minX, y: rect.maxY - low, width: rect.width, height: low)) }
        if middle > 0 { paths[2].addRect(CGRect(x: rect.minX, y: rect.maxY - low - middle, width: rect.width, height: middle)) }
        if high > 0 { paths[3].addRect(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: high)) }
    }
    static func fill(_ context: GraphicsContext, paths: [Path], fallback: Color, opacity: Double = 1) {
        for i in paths.indices where !paths[i].isEmpty {
            context.fill(paths[i], with: .color(i == 0 ? fallback : palette[i - 1].opacity(opacity)))
        }
    }
}

// Entries are created on the serial analysis queue. NSCache synchronizes lookups and evictions.
final class ClipSpectralCache: @unchecked Sendable {
    /// Decoded clips are immutable after publication. Avoid retaining queued, evicted clips.
    private final class Source: @unchecked Sendable {
        private(set) weak var buffer: ClipBuffer?
        init(_ buffer: ClipBuffer) { self.buffer = buffer }
    }

    static let shared = ClipSpectralCache()
    private let queue = DispatchQueue(label: "dawbreaker.clip-spectral", qos: .utility)
    private let cache = NSCache<NSString, Entry>()
    final class Entry: @unchecked Sendable {
        private(set) weak var buffer: ClipBuffer?
        let rate: Double
        let data: ClipSpectralData
        init(_ buffer: ClipBuffer, _ rate: Double, _ data: ClipSpectralData) {
            self.buffer = buffer; self.rate = rate; self.data = data
        }
    }
    private init() { cache.totalCostLimit = 8 * 1024 * 1024; cache.countLimit = 256 }
    func load(_ buffer: ClipBuffer, rate: Double) async -> Entry? {
        let source = Source(buffer)
        let identity = "\(ObjectIdentifier(buffer))-\(rate)"
        return await withCheckedContinuation { continuation in
            queue.async {
                let key = identity as NSString
                guard let buffer = source.buffer else { continuation.resume(returning: nil); return }
                if let hit = self.cache.object(forKey: key), hit.buffer === buffer {
                    continuation.resume(returning: hit); return
                }
                guard let data = ClipSpectralData.analyze(buffer, rate: rate) else {
                    continuation.resume(returning: nil); return
                }
                let entry = Entry(buffer, rate, data)
                self.cache.setObject(entry, forKey: key, cost: data.bands.count)
                continuation.resume(returning: entry)
            }
        }
    }
}

// Requests only mounted waveform views, independently of playhead, track color and transport.
// Old data stays out of the drawing when a clip/rate changes; classic mode never requests work.
struct SpectralWaveHost<Content: View>: View {
    @State private var entry: ClipSpectralCache.Entry?
    let buffer: ClipBuffer?
    let sampleRate: Double
    let mode: ClipSpectralMode
    let content: (ClipSpectralMode, ClipSpectralData?) -> Content

    init(buffer: ClipBuffer?, sampleRate: Double, mode: ClipSpectralMode = .classic, @ViewBuilder content: @escaping (ClipSpectralMode, ClipSpectralData?) -> Content) {
        self.buffer = buffer; self.sampleRate = sampleRate; self.mode = mode; self.content = content
    }

    private struct Request: Equatable {
        let id: ObjectIdentifier
        let rate: Double
    }
    private var request: Request? {
        guard mode != .classic, let buffer else { return nil }
        return Request(id: ObjectIdentifier(buffer), rate: sampleRate)
    }
    var body: some View {
        let valid = entry?.buffer === buffer && entry?.rate == sampleRate
        return content(mode, valid && request != nil ? entry?.data : nil)
            .task(id: request) {
                guard request != nil, let buffer else { entry = nil; return }
                if entry?.buffer === buffer && entry?.rate == sampleRate { return }
                let loaded = await ClipSpectralCache.shared.load(buffer, rate: sampleRate)
                if !Task.isCancelled { entry = loaded }
            }
    }
}
