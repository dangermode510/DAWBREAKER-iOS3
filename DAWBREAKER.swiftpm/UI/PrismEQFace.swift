// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Accelerate
import Combine
import QuartzCore
import SwiftUI
import UIKit

// MARK: - PRISM EQ face
//
// One big display: a live spectrum (before and after the EQ), every band's curve, the total
// curve and a numbered node per band. Double-tap the display to add a band where you tapped;
// drag a node to move it (left/right = frequency, up/down = gain, or Q for cuts, notches and
// band-passes); drag across empty space to lasso several bands and drag any of them to move
// them together; pinch anywhere to change the selected band's Q; double-tap a node to switch
// it off and on. The strip under the display edits the selected band (or the selection).
//
// The mode bar picks PHASE (ZERO LATENCY / NATURAL / LINEAR), the LINEAR PHASE RESOLUTION,
// CHARACTER and the SIDECHAIN source. The tools bar holds the analyzer settings and FREEZE,
// the PIANO display (note names, nodes snap to notes), SKETCH (draw a curve, get bands), GRAB
// (drag a spectrum peak to make a band there), EQ MATCH, the list of other PRISM EQs (their
// spectra drawn here, with the places they collide marked red), A/B, AUTO GAIN and GAIN-Q.

/// Where things sit on the display. Shared by drawing and gestures so they always agree.
struct PrismGeometry {
    static let fMin = 10.0, fMax = 30_000.0
    /// The spectrum's own scale: +6 dBFS at the top, the analyzer RANGE's floor at the bottom.
    static let spectrumTop = 6.0
    let size: CGSize
    let range: Double
    var bottom = -96.0

    func x(_ f: Double) -> CGFloat {
        CGFloat(log(max(f, Self.fMin) / Self.fMin) / log(Self.fMax / Self.fMin)) * size.width
    }
    func frequency(_ x: CGFloat) -> Double {
        Self.fMin * pow(Self.fMax / Self.fMin, Double(min(max(x / max(size.width, 1), 0), 1)))
    }
    private var half: CGFloat { size.height / 2 }
    private var span: CGFloat { max(size.height / 2 - 14, 10) }
    func y(_ dB: Double) -> CGFloat { half - CGFloat(dB / range) * span }
    func gain(_ y: CGFloat) -> Double { Double((half - y) / span) * range }
    func spectrumY(_ dB: Double) -> CGFloat {
        let t = (Self.spectrumTop - dB) / (Self.spectrumTop - bottom)
        return CGFloat(min(max(t, 0), 1.05)) * size.height
    }
}

enum PrismPalette {
    static let colors: [Color] = [
        SpatialFXTint(0xD39A5E).color, SpatialFXTint(0x8FBDD0).color, SpatialFXTint(0xA9C48D).color, SpatialFXTint(0xD27F78).color,
        SpatialFXTint(0xB3A5C9).color, SpatialFXTint(0xDCC57F).color, SpatialFXTint(0x86BFAE).color, SpatialFXTint(0xCF8A6C).color,
        SpatialFXTint(0x8FA6D0).color, SpatialFXTint(0xC79AB8).color, SpatialFXTint(0xBFC79A).color, SpatialFXTint(0x9CC4D6).color
    ]
    static func color(_ band: Int) -> Color { colors[band % colors.count] }
    static let background = Color(red: 0.02, green: 0.028, blue: 0.038)
    static let grid = Color.white.opacity(0.07)
    static let gridText = Color.white.opacity(0.35)
    static let curve = Color.white
    static let key = Color(red: 1.0, green: 0.55, blue: 0.15)
    static let collision = Color(red: 1.0, green: 0.22, blue: 0.22)
    /// Other instances' spectra.
    static let others: [Color] = [
        Color(red: 0.85, green: 0.45, blue: 0.95), Color(red: 0.40, green: 0.95, blue: 0.55),
        Color(red: 0.95, green: 0.85, blue: 0.35), Color(red: 0.45, green: 0.85, blue: 1.0)
    ]
}

// MARK: - Analyzer (main thread, measured from the audio taps)

final class PrismSpectrum: ObservableObject {
    static let points = 220
    /// Display frequencies, log-spaced across the display.
    static let frequencies: [Double] = (0..<points).map {
        PrismGeometry.fMin * pow(PrismGeometry.fMax / PrismGeometry.fMin, Double($0) / Double(points - 1))
    }
    /// Other instances are measured at this size (cheap; they are only a guide).
    static let otherSize = 2048
    /// At most this many other spectra at once.
    static let maxOthers = 4

    @Published private(set) var pre: [Float] = []
    @Published private(set) var post: [Float] = []
    /// The sidechain key's spectrum (empty when none is connected or the analyzer is off).
    @Published private(set) var key: [Float] = []
    /// A sidechain key is arriving.
    @Published private(set) var keyLive = false
    @Published private(set) var dynamicGains: [Float] = Array(repeating: 0, count: PrismPatch.bandCount)
    /// The spectral stage's live movement at each display point (dB; empty when not running).
    @Published private(set) var spectralMove: [Float] = []
    /// AUTO GAIN's trim as the audio runs it.
    @Published private(set) var autoGain: Float = 0
    /// Other PRISM EQs' output spectra, by slot.
    @Published private(set) var others: [UUID: [Float]] = [:]
    /// Automated values the audio is running with (NaN = not automated), so automated nodes move.
    @Published private(set) var automated: [Double] = []
    private var automatedKey: [Double?] = []

    private var ffts: [Int: RealFFT] = [:]
    private var windows: [Int: [Float]] = [:]
    private let rawPre: UnsafeMutablePointer<Float>
    private let rawPost: UnsafeMutablePointer<Float>
    private let rawKey: UnsafeMutablePointer<Float>
    private let work: UnsafeMutablePointer<Float>
    private let re: UnsafeMutablePointer<Float>
    private let im: UnsafeMutablePointer<Float>
    private let mags: UnsafeMutablePointer<Float>
    private var last = CACurrentMediaTime()

    init() {
        let size = PrismAnalyzerTap.size
        func buffer(_ n: Int) -> UnsafeMutablePointer<Float> {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p
        }
        rawPre = buffer(size); rawPost = buffer(size); rawKey = buffer(size); work = buffer(size)
        re = buffer(size / 2); im = buffer(size / 2); mags = buffer(size / 2)
    }

    deinit { [rawPre, rawPost, rawKey, work, re, im, mags].forEach { $0.deallocate() } }

    private func transform(size n: Int) -> (RealFFT, [Float]) {
        if let f = ffts[n], let w = windows[n] { return (f, w) }
        let f = RealFFT(size: n)
        let w = (0..<n).map { 0.5 - 0.5 * cosf(2 * Float.pi * Float($0) / Float(n)) }
        ffts[n] = f; windows[n] = w
        return (f, w)
    }

    /// One display frame: copy the taps, transform, map to the display points, apply fall-back.
    /// `needPre` / `needPost` measure a side even when the analyzer does not show it (EQ MATCH,
    /// collisions); `others` are the instances to measure besides this one.
    func refresh(processor: PrismEQProcessor, patch p: PrismPatch, frozen: Bool, needPre: Bool, needPost: Bool,
                 others list: [(UUID, PrismAnalyzerTap)]) {
        let now = CACurrentMediaTime()
        let dt = Float(min(max(now - last, 0.001), 0.2))
        last = now
        if p.bands.contains(where: { $0.used && $0.dynamic && $0.enabled }) { dynamicGains = processor.mailbox.readDynamicGains() }
        let values = processor.mailbox.readAutomatedValues()
        let autoKey = values.map { $0.isNaN ? nil : $0 }
        if autoKey != automatedKey {
            automatedKey = autoKey
            automated = autoKey.allSatisfy({ $0 == nil }) ? [] : values
        }
        let rate = processor.tap.sampleRate
        readSpectral(processor, rate: rate, on: p.usesSpectral)
        let gain = p.autoGain ? processor.mailbox.readAutoGain() : 0
        if gain != autoGain { autoGain = gain }

        let n = PrismPatch.analyzerSizes[min(max(p.analyzerResolution, 0), PrismPatch.analyzerSizes.count - 1)]
        let live = processor.tap.copy(pre: rawPre, post: rawPost, key: rawKey, count: n)
        if live != keyLive { keyLive = live }
        guard !frozen else { return }
        let fall = PrismPatch.analyzerFall[min(max(p.analyzerSpeed, 0), PrismPatch.analyzerFall.count - 1)] * dt
        let tilt = PrismPatch.analyzerTiltValues[min(max(p.analyzerTilt, 0), PrismPatch.analyzerTiltValues.count - 1)]
        let showPre = p.analyzer == 1 || p.analyzer == 3 || needPre
        let showPost = p.analyzer >= 2 || needPost
        pre = showPre ? spectrum(rawPre, n: n, rate: rate, previous: pre, fall: fall, tilt: tilt) : []
        post = showPost ? spectrum(rawPost, n: n, rate: rate, previous: post, fall: fall, tilt: tilt) : []
        key = live && (p.analyzer != 0 || needPre) ? spectrum(rawKey, n: n, rate: rate, previous: key, fall: fall, tilt: tilt) : []

        var next: [UUID: [Float]] = [:]
        for (id, tap) in list.prefix(Self.maxOthers) {
            let m = Self.otherSize
            tap.copy(pre: work, post: rawPre, key: nil, count: m)
            next[id] = spectrum(rawPre, n: m, rate: tap.sampleRate, previous: others[id] ?? [], fall: fall, tilt: tilt)
        }
        if !next.isEmpty || !others.isEmpty { others = next }
    }

    /// The spectral stage's movement per FFT bin, read at the display points.
    private func readSpectral(_ processor: PrismEQProcessor, rate: Double, on: Bool) {
        let bins = on ? processor.mailbox.readSpectralCurve() : []
        guard bins.count > 2 else {
            if !spectralMove.isEmpty { spectralMove = [] }
            return
        }
        let binHz = rate / Double((bins.count - 1) * 2)
        spectralMove = Self.frequencies.map { f -> Float in
            let pos = f / binHz
            let k = min(Int(pos), bins.count - 2)
            let t = Float(pos - Double(k))
            return bins[k] + (bins[k + 1] - bins[k]) * min(max(t, 0), 1)
        }
    }

    private func spectrum(_ input: UnsafePointer<Float>, n: Int, rate: Double, previous: [Float], fall: Float, tilt: Float) -> [Float] {
        let (fft, window) = transform(size: n)
        vDSP_vmul(input, 1, window, 1, work, 1, vDSP_Length(n))
        fft.forward(work, realp: re, imagp: im)
        let half = n / 2
        // Amplitude of a full-scale sine reads 0 dB (vDSP's ×2, the Hann window's ½).
        let scale = 2 / Float(n)
        mags[0] = 0
        for k in 1..<half { mags[k] = (re[k] * re[k] + im[k] * im[k]).squareRoot() * scale }
        let binHz = rate / Double(n)
        var out = [Float](repeating: -140, count: Self.points)
        let fs = Self.frequencies
        for p in 0..<Self.points {
            let f = fs[p]
            guard f < rate * 0.5 else { break }
            let lo = p > 0 ? (fs[p - 1] * f).squareRoot() : f
            let hi = p < Self.points - 1 ? (fs[p + 1] * f).squareRoot() : f
            let k0 = max(1, Int((lo / binHz).rounded(.down))), k1 = min(half - 1, Int((hi / binHz).rounded(.up)))
            var a: Float = 0
            if k1 - k0 >= 2 {
                for k in k0...k1 where mags[k] > a { a = mags[k] }
            } else {
                // Fewer bins than display points down low: interpolate between neighbours.
                let pos = f / binHz
                let k = min(max(Int(pos), 1), half - 2)
                let t = Float(pos - Double(k))
                a = mags[k] + (mags[k + 1] - mags[k]) * min(max(t, 0), 1)
            }
            // TILT dB per octave around 1 kHz, so pink-ish music reads level.
            let tilted = tilt * Float(log2(f / 1000))
            var dB = (a > 1e-7 ? 20 * log10f(a) : -140) + tilted
            if previous.count == Self.points { dB = max(dB, previous[p] - fall) }
            out[p] = dB
        }
        return out
    }
}

// MARK: - EQ MATCH state (main thread)

final class PrismMatchState: ObservableObject {
    static let smoothings = ["1/12", "1/6", "1/3", "1 OCT"]
    static let smoothingOctaves = [1.0 / 12, 1.0 / 6, 1.0 / 3, 1.0]

    /// The reference: nil = the sidechain, else another PRISM EQ's output.
    @Published var reference: UUID?
    @Published var learning = false
    @Published private(set) var frames = 0
    @Published var amount = 100.0 { didSet { recompute() } }
    @Published var smoothing = 2 { didSet { recompute() } }
    @Published var bands = 8.0
    @Published var replace = false
    @Published private(set) var target: [Double]?
    @Published private(set) var fitting = false
    private var learner = PrismMatchLearner(frequencies: PrismSpectrum.frequencies)

    func feed(reference ref: [Float], current: [Float]) {
        learner.add(reference: ref, current: current)
        guard learner.frames != frames else { return }
        frames = learner.frames
        if frames % 8 == 1 { recompute() }
    }

    func reset() { learner.reset(); frames = 0; target = nil }

    func recompute() {
        target = learner.target(smoothing: Self.smoothingOctaves[min(max(smoothing, 0), 3)], amount: amount / 100)
    }

    /// Fits bands to the learned curve (off the main thread) and hands them to the EQ.
    func apply(to model: PrismEQModel) {
        recompute()
        guard let target, !fitting else { return }
        let free = model.patch.bands.filter { !$0.used }.count
        let count = min(Int(bands), replace ? PrismPatch.bandCount : free)
        guard count > 0 else { model.report?("EQ MATCH", "NO FREE BANDS"); return }
        fitting = true
        learning = false
        let replacing = replace
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak model] in
            let fitted = PrismFit.fit(target, maxBands: count)
            DispatchQueue.main.async { [weak self, weak model] in
                self?.fitting = false
                model?.addFitted(fitted, replacing: replacing, label: "EQ match")
            }
        }
    }
}

// MARK: - The face

/// Knob turns report their start and end here, so one turn is one undo step.
private struct PrismGestureKey: EnvironmentKey {
    static let defaultValue: (Bool) -> Void = { _ in }
}

extension EnvironmentValues {
    var prismGesture: (Bool) -> Void {
        get { self[PrismGestureKey.self] }
        set { self[PrismGestureKey.self] = newValue }
    }
}

struct PrismEQFace: View {
    @PaletteWatch() private var palette: ColorPalette
    @ObservedObject var model: PrismEQModel
    let processor: PrismEQProcessor
    /// The slot this face belongs to (the sidechain menu, the instance list); nil = neither.
    let instanceID: UUID?
    @StateObject private var spectrum = PrismSpectrum()
    @StateObject private var match = PrismMatchState()
    private let tick = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    init(model: PrismEQModel, processor: PrismEQProcessor, instanceID: UUID? = nil) {
        self.model = model
        self.processor = processor
        self.instanceID = instanceID
    }

    var body: some View {
        // Top to bottom: modes, tools, the display with the output column beside it, EQ MATCH
        // (while open), the band chips and the selected band's editor.
        VStack(spacing: 8) {
            PrismModeBar(model: model, spectrum: spectrum, sampleRate: processor.tap.sampleRate, instanceID: instanceID)
                .stockHybridPlate(palette.panel, corner: 10)
            PrismToolsBar(model: model, spectrum: spectrum, hasInstances: instanceID != nil)
                .stockHybridPlate(palette.panel, corner: 10)
            HStack(spacing: 8) {
                PrismDisplayColumn(model: model, spectrum: spectrum, match: match, sampleRate: processor.tap.sampleRate)
                    .stockHybridWell(palette.well, corner: 12)
                if model.showInstances, let instanceID {
                    PrismInstancesPanel(model: model, spectrum: spectrum, me: instanceID)
                        .frame(width: 220)
                }
                PrismHeader(model: model, spectrum: spectrum)
                    .frame(width: 200)
                    .stockHybridPlate(palette.panel, corner: 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if model.matchOpen {
                PrismMatchPanel(model: model, match: match, spectrum: spectrum, me: instanceID)
                    .stockHybridPlate(palette.panel, corner: 10)
            }
            PrismBandChips(model: model)
                .stockHybridPlate(palette.panel, corner: 10)
            if model.selection.count > 1 {
                PrismGroupEditor(model: model)
            } else {
                PrismBandEditor(model: model, keyLive: spectrum.keyLive)
            }
        }
        .padding(10)
        .background(StockHybridBackdrop(accent: SpatialFXTint.ice.color))
        .environment(\.pluginFace, false)
        .environment(\.spatialFX, true)
        .environment(\.colorScheme, .dark)
        .environment(\.prismGesture, { [model] began in if began { model.beginGesture() } else { model.endGesture() } })
        .onDisappear { model.endGesture(); match.learning = false }
        .onReceive(tick) { _ in refresh() }
    }

    /// One analyzer frame, and EQ MATCH listening when it is.
    private func refresh() {
        let p = model.patch
        let learning = model.matchOpen && match.learning
        var ids = model.showInstances ? Array(model.overlays) : []
        if learning, let r = match.reference, !ids.contains(r) { ids.append(r) }
        let me = instanceID
        let taps: [(UUID, PrismAnalyzerTap)] = ids.compactMap { id in
            guard id != me, let i = PrismEQRegistry.shared.instance(id) else { return nil }
            return (id, i.processor.tap)
        }
        spectrum.refresh(processor: processor, patch: p, frozen: model.frozen && !learning, needPre: learning,
                         needPost: model.showInstances && !model.overlays.isEmpty, others: taps)
        guard learning else { return }
        let reference = match.reference.flatMap { spectrum.others[$0] } ?? (match.reference == nil ? spectrum.key : [])
        if !reference.isEmpty, !spectrum.pre.isEmpty { match.feed(reference: reference, current: spectrum.pre) }
    }
}

// MARK: The column beside the display: name, band movement, dynamics timing, scale, output, pan, polarity

private struct PrismHeader: View {
    @ObservedObject var model: PrismEQModel
    @ObservedObject var spectrum: PrismSpectrum

    var body: some View {
        let p = model.patch
        VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("PRISM EQ").font(.system(size: 17, weight: .heavy, design: .monospaced)).foregroundStyle(Hardware.cream).kerning(2)
                EngravedLabel(text: "\(model.usedBands.count) / \(PrismPatch.bandCount) BANDS", size: 8, color: Hardware.dim)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PrismMovement(model: model, spectrum: spectrum)
                .frame(maxHeight: .infinity)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                PrismDial(label: "ATTACK", value: p.attackMs, range: 0.5...500, logarithmic: true, defaultValue: 15,
                          format: { String(format: $0 < 10 ? "%.1f ms" : "%.0f ms", $0) }, color: SpatialFXTint.ice.color) { v in
                    model.update { $0.attackMs = v }
                    model.report?("ATTACK", String(format: "%.1f ms", v))
                }
                PrismDial(label: "RELEASE", value: p.releaseMs, range: 5...5000, logarithmic: true, defaultValue: 150,
                          format: { String(format: "%.0f ms", $0) }, color: SpatialFXTint.ice.color) { v in
                    model.update { $0.releaseMs = v }
                    model.report?("RELEASE", String(format: "%.0f ms", v))
                }
                PrismDial(label: "SCALE", value: p.gainScale, range: 0...200, logarithmic: false, defaultValue: 100,
                          format: { String(format: "%.0f %%", $0) }, color: SpatialFXTint.ice.color) { v in
                    model.update { $0.gainScale = v }
                    model.report?("SCALE", String(format: "%.0f %%", v))
                }
                PrismDial(label: "OUTPUT", value: p.outputGain, range: -24...24, logarithmic: false, defaultValue: 0,
                          format: { PrismEQModel.db($0) }, color: SpatialFXTint.ice.color) { v in
                    model.update { $0.outputGain = v }
                    model.report?("OUTPUT", PrismEQModel.db(v))
                }
                PrismDial(label: "PAN", value: p.outputPan, range: -1...1, logarithmic: false, defaultValue: 0,
                          format: PrismEQModel.pan, color: SpatialFXTint.ice.color) { v in
                    model.update { $0.outputPan = v }
                    model.report?("PAN", PrismEQModel.pan(v))
                }
                PrismPolarityButton(model: model)
            }
        }
        .padding(10)
    }
}

/// How far each dynamic band is moving right now (dB, from the audio), one bar per band.
private struct PrismMovement: View {
    @ObservedObject var model: PrismEQModel
    @ObservedObject var spectrum: PrismSpectrum

    var body: some View {
        let bands = model.usedBands.filter { model.patch.bands[$0].dynamic && model.patch.bands[$0].shape.hasGain }
        let gains = spectrum.dynamicGains
        VStack(alignment: .leading, spacing: 4) {
            EngravedLabel(text: "BAND MOVEMENT", size: 7, color: Hardware.dim)
            Canvas { c, s in
                let mid = s.height / 2
                c.stroke(Path { $0.move(to: CGPoint(x: 0, y: mid)); $0.addLine(to: CGPoint(x: s.width, y: mid)) },
                         with: .color(Color.white.opacity(0.18)), lineWidth: 1)
                guard !bands.isEmpty else { return }
                let w = s.width / CGFloat(bands.count)
                for (k, i) in bands.enumerated() {
                    let g = gains.indices.contains(i) ? CGFloat(gains[i]) : 0
                    let h = min(abs(g) / 24, 1) * (mid - 2)
                    let r = CGRect(x: CGFloat(k) * w + 3, y: g > 0 ? mid - h : mid, width: max(w - 6, 2), height: max(h, 1))
                    c.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(PrismPalette.color(i)))
                }
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 8).fill(PrismPalette.background))
            .overlay(alignment: .center) {
                if bands.isEmpty {
                    Text("No dynamic bands").font(.system(size: 11)).foregroundStyle(Hardware.dim)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Band movement")
    }
}

/// Ø: flips the output's polarity.
private struct PrismPolarityButton: View {
    @ObservedObject var model: PrismEQModel
    var body: some View {
        let on = model.patch.invert
        Button {
            model.update(label: on ? "EQ polarity normal" : "EQ polarity invert") { $0.invert.toggle() }
            model.report?("POLARITY", on ? "NORMAL" : "INVERTED")
        } label: {
            VStack(spacing: 3) {
                Text("Ø").font(.system(size: 18, weight: .heavy, design: .rounded))
                    .foregroundStyle(on ? Color.black.opacity(0.85) : Hardware.cream)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(on ? SpatialFXTint.ice.color : Hardware.Art.glass))
                EngravedLabel(text: "POLARITY", size: 7, color: Hardware.dim)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct PrismMoreMenu: View {
    @ObservedObject var model: PrismEQModel

    /// A fresh patch that keeps how the EQ is set up (phase, display, analyzer).
    private func fresh() -> PrismPatch {
        let now = model.patch
        var p = PrismPatch()
        p.analyzer = now.analyzer; p.analyzerResolution = now.analyzerResolution; p.analyzerSpeed = now.analyzerSpeed
        p.analyzerRange = now.analyzerRange; p.analyzerTilt = now.analyzerTilt; p.piano = now.piano
        p.displayRange = now.displayRange
        p.linearPhase = now.linearPhase; p.resolution = now.resolution; p.naturalPhase = now.naturalPhase
        p.compareB = now.compareB; p.compareOther = now.compareOther
        return p
    }

    var body: some View {
        Menu {
            Button("Invert every band's gain") { model.invertGains(Set(model.usedBands)) }
            Button(model.patch.compareB ? "Copy B to A" : "Copy A to B") { model.copyToOtherSide() }
            Divider()
            Button("Flat (remove every band)", role: .destructive) { model.load(fresh(), label: "Flat EQ") }
            Button("Starter: low cut + presence + air") {
                var s = fresh()
                func band(_ shape: PrismShape, _ f: Double, _ g: Double, _ q: Double) -> PrismBand {
                    var b = PrismBand(); b.used = true; b.shape = shape; b.frequency = f; b.gain = g; b.q = q; return b
                }
                s.bands[0] = band(.lowCut, 40, 0, 0.707)
                s.bands[1] = band(.bell, 300, -2, 1.2)
                s.bands[2] = band(.bell, 3200, 1.5, 0.9)
                s.bands[3] = band(.highShelf, 11_000, 2, 0.707)
                model.load(s, label: "EQ starter")
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 20, weight: .semibold)).foregroundStyle(Hardware.cream)
                .frame(width: 40, height: 40)
        }
    }
}

// MARK: Mode bar: phase, resolution, latency, character, sidechain source

private struct PrismModeBar: View {
    @ObservedObject var model: PrismEQModel
    @ObservedObject var spectrum: PrismSpectrum
    let sampleRate: Double
    let instanceID: UUID?

    private static let phases = ["ZERO LATENCY", "NATURAL", "LINEAR"]

    private func setPhase(_ v: Int) {
        model.update(label: "EQ " + Self.phases[v].lowercased() + " phase") { p in
            p.linearPhase = v == 2
            p.naturalPhase = v == 1
        }
        model.report?("PHASE", Self.phases[v])
    }

    var body: some View {
        let p = model.patch
        let phase = p.linearPhase ? 2 : (p.naturalPhase ? 1 : 0)
        let latency = p.latency(sampleRate: sampleRate)
        HStack(spacing: 14) {
            PrismSegment(title: "PHASE", options: Self.phases, selected: phase) { setPhase($0) }
            PrismSegment(title: "RESOLUTION", options: PrismLinear.resolutions, selected: p.resolution) { v in
                model.update(label: "EQ resolution") { $0.resolution = v }
                model.report?("RESOLUTION", PrismLinear.resolutions[v] + " · " + PrismLinear.latencyText(resolution: v, sampleRate: sampleRate))
            }
            .opacity(p.linearPhase ? 1 : 0.45)
            .disabled(!p.linearPhase)
            VStack(alignment: .leading, spacing: 3) {
                EngravedLabel(text: "LATENCY", size: 7, color: Hardware.dim)
                Text(PrismEQModel.latency(latency, sampleRate: sampleRate))
                    .font(Hardware.readout(10)).foregroundStyle(latency > 0 ? Hardware.amber : Hardware.cream)
                    .lineLimit(1)
            }
            .frame(width: 130, alignment: .leading)
            PrismSegment(title: "CHARACTER", options: PrismPatch.characters, selected: p.character) { v in
                model.update(label: "EQ character") { $0.character = v }
                model.report?("CHARACTER", PrismPatch.characters[v])
            }
            .opacity(p.linearPhase ? 0.45 : 1)
            .disabled(p.linearPhase)
            Spacer(minLength: 4)
            if let instanceID {
                PrismSidechainMenu(instanceID: instanceID, keyLive: spectrum.keyLive, usedByBands: p.usesSidechain)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .frame(height: 52)
    }
}

/// SIDECHAIN: which input, track or aux the KEY EXT bands listen to.
private struct PrismSidechainMenu: View {
    @EnvironmentObject var session: Session
    let instanceID: UUID
    let keyLive: Bool
    let usedByBands: Bool

    var body: some View {
        let source = session.sidechainSource(instance: instanceID)
        let input = session.sidechainInput(instance: instanceID)
        let name = input?.title ?? source.flatMap { id in session.project.allChannels.first { $0.id == id }?.name }
        VStack(alignment: .leading, spacing: 3) {
            EngravedLabel(text: "SIDECHAIN", size: 7, color: Hardware.dim)
            Menu {
                Button("None") { session.setSidechainSource(instance: instanceID, nil) }
                Divider()
                // The device input (mic or interface) lists its inputs.
                ForEach(InputChannels.allCases, id: \.self) { i in
                    Button(i.title) { session.setSidechainInput(instance: instanceID, i) }
                }
                let choices = session.sidechainChoices(instance: instanceID)
                if !choices.isEmpty { Divider() }
                ForEach(choices, id: \.id) { c in
                    Button(c.name) { session.setSidechainSource(instance: instanceID, c.id) }
                }
            } label: {
                HStack(spacing: 6) {
                    // Lit while a key is arriving.
                    Circle().fill(keyLive ? PrismPalette.key : Color.white.opacity(0.15)).frame(width: 8, height: 8)
                    Text(name?.uppercased() ?? "NONE").font(Hardware.label(10)).foregroundStyle(Hardware.cream).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.dim)
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .frame(minWidth: 120, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.Art.glass))
            }
            EngravedLabel(text: usedByBands ? (name == nil ? "KEY EXT BANDS HEAR NOTHING" : "KEYS THE EXT BANDS") : "SET A BAND'S KEY TO EXT",
                          size: 6, color: usedByBands && name == nil ? Hardware.ledRed : Hardware.dim)
        }
    }
}

// MARK: Tools bar: analyzer, piano, sketch, grab, match, instances, A/B, auto gain, gain-Q

private struct PrismToolsBar: View {
    @ObservedObject var model: PrismEQModel
    @ObservedObject var spectrum: PrismSpectrum
    let hasInstances: Bool

    private func setTool(_ t: PrismTool) {
        model.tool = model.tool == t ? .edit : t
        if model.tool != .edit { model.matchOpen = false }
        model.report?("TOOL", ["EDIT", "SKETCH", "GRAB"][model.tool.rawValue])
    }

    var body: some View {
        let p = model.patch
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                PrismAnalyzerMenu(model: model)
                PrismToggle(title: "FREEZE", on: model.frozen, color: SpatialFXTint.ice.color) { model.frozen.toggle() }
                PrismToggle(title: "PIANO", on: p.piano, color: SpatialFXTint.ice.color) {
                    model.update(label: "EQ piano display") { $0.piano.toggle() }
                }
                Divider().frame(height: 22).overlay(Hardware.seam)
                PrismToggle(title: "SKETCH", on: model.tool == .sketch, color: SpatialFXTint.ice.color) { setTool(.sketch) }
                PrismToggle(title: "GRAB", on: model.tool == .grab, color: SpatialFXTint.ice.color) { setTool(.grab) }
                PrismToggle(title: "EQ MATCH", on: model.matchOpen, color: SpatialFXTint.ice.color) {
                    model.matchOpen.toggle()
                    if model.matchOpen { model.tool = .edit }
                }
                if hasInstances {
                    PrismToggle(title: "INSTANCES", on: model.showInstances, color: SpatialFXTint.ice.color) { model.showInstances.toggle() }
                }
                Divider().frame(height: 22).overlay(Hardware.seam)
                PrismSegment(title: nil, options: ["A", "B"], selected: p.compareB ? 1 : 0) { v in
                    if (v == 1) != p.compareB { model.swapAB() }
                }
                PrismToggle(title: p.compareB ? "B → A" : "A → B", on: false, color: SpatialFXTint.ice.color) { model.copyToOtherSide() }
                Divider().frame(height: 22).overlay(Hardware.seam)
                PrismToggle(title: p.autoGain ? "AUTO GAIN " + PrismEQModel.db(Double(spectrum.autoGain)) : "AUTO GAIN",
                            on: p.autoGain, color: SpatialFXTint.ice.color) {
                    model.update(label: "EQ auto gain") { $0.autoGain.toggle() }
                }
                PrismToggle(title: "GAIN-Q", on: p.gainQ, color: SpatialFXTint.ice.color) {
                    model.update(label: "EQ gain-Q") { $0.gainQ.toggle() }
                    model.report?("GAIN-Q", model.patch.gainQ ? "ON (Q RISES WITH GAIN)" : "OFF")
                }
                Menu {
                    ForEach(PrismPatch.displayRanges.indices, id: \.self) { k in
                        Button(PrismEQModel.rangeLabels[k]) { model.update { $0.displayRange = PrismPatch.displayRanges[k] } }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text("RANGE " + (PrismPatch.displayRanges.firstIndex(of: p.displayRange).map { PrismEQModel.rangeLabels[$0] } ?? ""))
                            .font(Hardware.label(9)).foregroundStyle(Hardware.cream)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.dim)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 7)
                    .faceKey(on: false, accent: SpatialFXTint.ice.color, corner: 6, look: .solid)
                }
                PrismMoreMenu(model: model)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
        }
        .frame(height: 44)
    }
}

/// ANALYZER ▾: what it shows, resolution, speed, range and tilt.
private struct PrismAnalyzerMenu: View {
    @ObservedObject var model: PrismEQModel
    private static let modes = ["OFF", "PRE", "POST", "PRE + POST"]

    private func item(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if on { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }

    var body: some View {
        let p = model.patch
        Menu {
            Section("SHOW") {
                ForEach(Self.modes.indices, id: \.self) { k in item(Self.modes[k], p.analyzer == k) { model.update { $0.analyzer = k } } }
            }
            Section("RESOLUTION") {
                ForEach(PrismPatch.analyzerResolutions.indices, id: \.self) { k in
                    item(PrismPatch.analyzerResolutions[k], p.analyzerResolution == k) { model.update { $0.analyzerResolution = k } }
                }
            }
            Section("SPEED") {
                ForEach(PrismPatch.analyzerSpeeds.indices, id: \.self) { k in
                    item(PrismPatch.analyzerSpeeds[k], p.analyzerSpeed == k) { model.update { $0.analyzerSpeed = k } }
                }
            }
            Section("RANGE") {
                ForEach(PrismPatch.analyzerRanges.indices, id: \.self) { k in
                    item(PrismPatch.analyzerRanges[k], p.analyzerRange == k) { model.update { $0.analyzerRange = k } }
                }
            }
            Section("TILT (dB / OCTAVE)") {
                ForEach(PrismPatch.analyzerTilts.indices, id: \.self) { k in
                    item(PrismPatch.analyzerTilts[k], p.analyzerTilt == k) { model.update { $0.analyzerTilt = k } }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Circle().fill(p.analyzer != 0 ? Color(red: 0.45, green: 0.70, blue: 1.0) : Color.white.opacity(0.15)).frame(width: 8, height: 8)
                Text("ANALYZER · " + Self.modes[min(max(p.analyzer, 0), 3)]).font(Hardware.label(9)).foregroundStyle(Hardware.cream)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Hardware.dim)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.Art.glass))
        }
    }
}

// MARK: The display and the piano under it

private struct PrismDisplayColumn: View {
    @ObservedObject var model: PrismEQModel
    @ObservedObject var spectrum: PrismSpectrum
    @ObservedObject var match: PrismMatchState
    let sampleRate: Double

    var body: some View {
        VStack(spacing: 0) {
            PrismDisplay(model: model, spectrum: spectrum, match: match, sampleRate: sampleRate)
            if model.patch.piano {
                PrismPiano(model: model)
                    .frame(height: 20)
                    .padding(.bottom, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A keyboard on the display's frequency scale: C names, the selected band's key lit.
private struct PrismPiano: View {
    @ObservedObject var model: PrismEQModel

    var body: some View {
        let lit: Int? = model.selected.flatMap { i in
            model.patch.bands.indices.contains(i) && model.patch.bands[i].used ? Int(PrismNotes.midi(model.patch.bands[i].frequency).rounded()) : nil
        }
        Canvas { ctx, size in
            let geo = PrismGeometry(size: size, range: 12)
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.86, green: 0.84, blue: 0.78)))
            for m in 12...136 {
                let x0 = geo.x(PrismNotes.frequency(midi: Double(m) - 0.5)), x1 = geo.x(PrismNotes.frequency(midi: Double(m) + 0.5))
                let rect = CGRect(x: x0, y: 0, width: max(x1 - x0, 0.5), height: size.height)
                if m == lit {
                    ctx.fill(Path(rect), with: .color(Hardware.amber))
                } else if PrismNotes.isBlack(m) {
                    ctx.fill(Path(CGRect(x: x0, y: 0, width: rect.width, height: size.height * 0.62)), with: .color(Color.black.opacity(0.85)))
                }
                if m % 12 == 0 {
                    var line = Path(); line.move(to: CGPoint(x: x0, y: 0)); line.addLine(to: CGPoint(x: x0, y: size.height))
                    ctx.stroke(line, with: .color(Color.black.opacity(0.45)), lineWidth: 1)
                    if x1 - x0 > 2.2 {
                        ctx.draw(Text("C\(m / 12 - 1)").font(.system(size: 7, weight: .bold, design: .monospaced)).foregroundColor(Color.black.opacity(0.7)),
                                 at: CGPoint(x: x0 + 2, y: size.height - 5), anchor: .leading)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }
}

private struct PrismDisplay: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @ObservedObject var model: PrismEQModel
    @ObservedObject var spectrum: PrismSpectrum
    @ObservedObject var match: PrismMatchState
    let sampleRate: Double

    private enum DragTarget {
        case node(Int, PrismBand)
        case group([Int: PrismBand], PrismBand)
        case lasso
        case sketch
        case empty
    }
    @State private var drag: DragTarget?
    @State private var lastTap: (time: CFTimeInterval, location: CGPoint)?
    @State private var pinchStartQ: Double?
    @State private var lasso: CGRect?
    @State private var sketch: [CGPoint] = []
    @State private var hoverTask: Task<Void, Never>?
    @State private var spectrumGrabActive = false
    @State private var spectrumGrabPermanent = false
    @State private var priorTool: PrismTool = .edit
    @State private var priorFreeze = false

    var body: some View {
        GeometryReader { g in
            let geo = PrismGeometry(size: g.size, range: model.patch.displayRange, bottom: bottom)
            Canvas { ctx, size in
                draw(&ctx, size: size, geo: geo)
            }
            .background(RoundedRectangle(cornerRadius: 6).fill(PrismPalette.background))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.08)))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .gesture(dragGesture(geo))
            .simultaneousGesture(pinchGesture)
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    guard !spectrumGrabPermanent, !spectrumGrabActive, model.patch.analyzer > 0 else { return }
                    hoverTask?.cancel()
                    hoverTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(2))
                        guard !Task.isCancelled, !spectrumGrabPermanent, !spectrumGrabActive else { return }
                        priorTool = model.tool
                        priorFreeze = model.frozen
                        spectrumGrabActive = true
                        model.tool = .grab
                        model.frozen = true
                    }
                case .ended:
                    hoverTask?.cancel()
                    hoverTask = nil
                    if spectrumGrabActive, drag == nil { endSpectrumGrab() }
                }
            }
            .onDisappear { hoverTask?.cancel(); if spectrumGrabActive { endSpectrumGrab() } }
        }
        .padding(.vertical, 6)
    }

    private var bottom: Double {
        PrismPatch.analyzerBottoms[min(max(model.patch.analyzerRange, 0), PrismPatch.analyzerBottoms.count - 1)]
    }

    /// The patch as it plays: the face's settings with automated values over them.
    private var shown: PrismPatch { PrismParam.applying(spectrum.automated, to: model.patch) }

    /// GRAB's targets: the clearest peaks of the spectrum after the EQ (or before, if that is all there is).
    private var peaks: [PrismPeak] {
        let s = spectrum.post.isEmpty ? spectrum.pre : spectrum.post
        return PrismPeaks.find(s, frequencies: PrismSpectrum.frequencies, maxCount: 8, minProminence: 6,
                               floor: Float(bottom) + 12, maxFrequency: min(sampleRate * 0.45, 20_000))
    }

    // MARK: Gestures

    private func nodePoint(_ b: PrismBand, _ geo: PrismGeometry, scale: Double) -> CGPoint {
        let gain = b.shape.hasGain ? b.gain * scale / 100 : 0
        return CGPoint(x: geo.x(b.frequency), y: min(max(geo.y(gain), 12), geo.size.height - 12))
    }

    private func hit(_ p: CGPoint, _ geo: PrismGeometry) -> Int? {
        var best: (Int, CGFloat)?
        let patch = shown
        for i in model.usedBands {
            let q = nodePoint(patch.bands[i], geo, scale: patch.gainScale)
            let d = hypot(q.x - p.x, q.y - p.y)
            if d < 34, d < (best?.1 ?? .infinity) { best = (i, d) }
        }
        return best?.0
    }

    /// GRAB: a band on the peak nearest the touch (within reach).
    private func grab(at p: CGPoint, _ geo: PrismGeometry) -> Int? {
        guard let peak = peaks.min(by: { abs(geo.x($0.frequency) - p.x) < abs(geo.x($1.frequency) - p.x) }),
              abs(geo.x(peak.frequency) - p.x) < 26 else { return nil }
        model.beginGesture()
        guard let i = model.addBand(frequency: peak.frequency, gain: 0) else { model.endGesture(); return nil }
        model.setBand(i, "Q") { $0.shape = .bell; $0.q = peak.q }
        return i
    }

    private func begin(_ v: DragGesture.Value, _ geo: PrismGeometry) {
        if model.tool == .sketch { drag = .sketch; sketch = [v.startLocation]; return }
        if model.tool == .grab, hit(v.startLocation, geo) == nil {
            if let i = grab(at: v.startLocation, geo) { drag = .node(i, model.patch.bands[i]) } else { drag = .empty }
            return
        }
        guard let i = hit(v.startLocation, geo) else { drag = .lasso; return }
        let group = model.selection
        model.beginGesture()
        if group.count > 1, group.contains(i) {
            var starts: [Int: PrismBand] = [:]
            for j in group { starts[j] = model.patch.bands[j] }
            drag = .group(starts, model.patch.bands[i])
        } else {
            model.selected = i
            drag = .node(i, model.patch.bands[i])
        }
    }

    private func dragGesture(_ geo: PrismGeometry) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                guard pressGate.admit(v.startLocation) else { return }
                if drag == nil { begin(v, geo) }
                guard let d = drag else { return }
                switch d {
                case .sketch:
                    if let last = sketch.last, hypot(last.x - v.location.x, last.y - v.location.y) > 3 { sketch.append(v.location) }
                case .lasso:
                    let r = CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y),
                                   width: abs(v.translation.width), height: abs(v.translation.height))
                    lasso = r.width + r.height > 6 ? r : nil
                case .node(let i, let start):
                    guard hypot(v.translation.width, v.translation.height) > 2 else { return }
                    moveOne(i, start, v.translation, geo)
                case .group(let starts, let lead):
                    guard hypot(v.translation.width, v.translation.height) > 2 else { return }
                    moveGroup(starts, lead, v.translation, geo)
                case .empty:
                    break
                }
            }
            .onEnded { v in
                guard pressGate.end(v.startLocation) else { return }
                let moved = hypot(v.translation.width, v.translation.height) > 4
                switch drag {
                case .sketch?:
                    if moved { finishSketch(geo) } else { sketch = []; tapped(at: v.location, geo) }
                case .lasso?:
                    if let r = lasso, moved { select(in: r, geo) } else { tapped(at: v.location, geo) }
                    lasso = nil
                case .node?, .group?:
                    if !moved { tapped(at: v.location, geo) }
                    model.endGesture()
                default:
                    if !moved { tapped(at: v.location, geo) }
                }
                drag = nil
                if spectrumGrabActive { endSpectrumGrab() }
            }
    }

    private func endSpectrumGrab() {
        hoverTask?.cancel()
        hoverTask = nil
        spectrumGrabActive = false
        spectrumGrabPermanent = false
        model.tool = priorTool
        model.frozen = priorFreeze
    }

    private func moveOne(_ i: Int, _ start: PrismBand, _ t: CGSize, _ geo: PrismGeometry) {
        let x0 = geo.x(start.frequency)
        var f = geo.frequency(x0 + t.width)
        if model.patch.piano { f = PrismNotes.snapped(f) }
        if start.shape.hasGain {
            let scale = max(model.patch.gainScale / 100, 0.01)
            let g = geo.gain(geo.y(start.gain * scale) + t.height) / scale
            model.setBand(i, "FREQ") { $0.frequency = f; $0.gain = g }
        } else {
            let q = start.q * pow(2, -Double(t.height) / 70)
            model.setBand(i, "FREQ") { $0.frequency = f; $0.q = q }
        }
    }

    private func moveGroup(_ starts: [Int: PrismBand], _ lead: PrismBand, _ t: CGSize, _ geo: PrismGeometry) {
        let x0 = geo.x(lead.frequency)
        let octaves = log2(geo.frequency(x0 + t.width) / lead.frequency)
        let scale = max(model.patch.gainScale / 100, 0.01)
        let y0 = geo.y(lead.shape.hasGain ? lead.gain * scale : 0)
        let gain = (geo.gain(y0 + t.height) - geo.gain(y0)) / scale
        model.moveBands(starts, octaves: octaves, gain: gain, qFactor: pow(2, -Double(t.height) / 70), snapToNote: model.patch.piano)
    }

    /// The lasso picks every node inside it.
    private func select(in r: CGRect, _ geo: PrismGeometry) {
        let p = shown
        let inside = model.usedBands.filter { r.contains(nodePoint(p.bands[$0], geo, scale: p.gainScale)) }
        model.select(inside)
        if inside.count > 1 { model.report?("SELECTED", "\(inside.count) BANDS") }
    }

    /// SKETCH: the drawn line becomes bands in free slots.
    private func finishSketch(_ geo: PrismGeometry) {
        let scale = max(model.patch.gainScale / 100, 0.01)
        let points = sketch.map { (frequency: geo.frequency($0.x), gain: geo.gain($0.y) / scale) }
        let free = model.patch.bands.filter { !$0.used }.count
        let count = min(free, 8)
        guard count > 0, points.count > 1 else { sketch = []; return }
        let target = PrismSketch.target(points)
        let destination = model
        sketch = []
        DispatchQueue.global(qos: .userInitiated).async { [weak destination] in
            let fitted = PrismFit.fit(target, maxBands: count)
            DispatchQueue.main.async { [weak destination] in
                destination?.addFitted(fitted, replacing: false, label: "EQ sketch")
            }
        }
    }

    /// A tap; two quick taps in one place add a band (or switch a node off and on).
    private func tapped(at p: CGPoint, _ geo: PrismGeometry) {
        if spectrumGrabPermanent, hit(p, geo) == nil {
            endSpectrumGrab()
            return
        }
        let now = CACurrentMediaTime()
        let node = hit(p, geo)
        if let last = lastTap, now - last.time < 0.35, hypot(last.location.x - p.x, last.location.y - p.y) < 30 {
            lastTap = nil
            if let i = node {
                model.setBand(i, "ON") { $0.enabled.toggle() }
            } else {
                let gain = min(max(geo.gain(p.y), -PrismBand.maxGain), PrismBand.maxGain)
                let scale = max(model.patch.gainScale / 100, 0.01)
                var f = geo.frequency(p.x)
                if model.patch.piano { f = PrismNotes.snapped(f) }
                model.addBand(frequency: f, gain: gain / scale)
            }
            return
        }
        lastTap = (now, p)
        if let i = node { model.selected = i } else if model.selected != nil || !model.multi.isEmpty { model.select([]) }
    }

    private var pinchGesture: some Gesture {
        MagnificationGesture()
            .onChanged { s in
                guard let i = model.selected else { return }
                if pinchStartQ == nil { pinchStartQ = model.patch.bands[i].q; model.beginGesture() }
                let q = (pinchStartQ ?? 1) * Double(s)
                model.setBand(i, "Q") { $0.q = q }
            }
            .onEnded { _ in
                if pinchStartQ != nil { model.endGesture() }
                pinchStartQ = nil
            }
    }

    // MARK: Drawing

    private func line(_ values: [Double], _ freqs: [Double], _ geo: PrismGeometry, limit: Double) -> Path {
        var path = Path()
        var started = false
        for k in 0..<min(values.count, freqs.count) where freqs[k] <= sampleRate * 0.49 {
            let pt = CGPoint(x: geo.x(freqs[k]), y: geo.y(max(min(values[k], limit), -limit)))
            if started { path.addLine(to: pt) } else { path.move(to: pt); started = true }
        }
        return path
    }

    private func spectrumPath(_ values: [Float], _ geo: PrismGeometry, closed: Bool) -> Path {
        let fs = PrismSpectrum.frequencies
        var path = Path()
        var started = false
        var lastX: CGFloat = 0
        for k in 0..<min(values.count, fs.count) where fs[k] < sampleRate * 0.5 {
            let pt = CGPoint(x: geo.x(fs[k]), y: geo.spectrumY(Double(values[k])))
            if !started {
                if closed { path.move(to: CGPoint(x: pt.x, y: geo.size.height)); path.addLine(to: pt) } else { path.move(to: pt) }
                started = true
            } else { path.addLine(to: pt) }
            lastX = pt.x
        }
        if closed && started { path.addLine(to: CGPoint(x: lastX, y: geo.size.height)); path.closeSubpath() }
        return path
    }

    private func drawGrid(_ ctx: inout GraphicsContext, _ geo: PrismGeometry, range: Double) {
        let size = geo.size
        for f in [20.0, 50, 100, 200, 500, 1000, 2000, 5000, 10_000, 20_000] {
            let x = geo.x(f)
            var line = Path(); line.move(to: CGPoint(x: x, y: 0)); line.addLine(to: CGPoint(x: x, y: size.height))
            ctx.stroke(line, with: .color(PrismPalette.grid), lineWidth: 1)
            let label = f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))"
            ctx.draw(Text(label).font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundColor(PrismPalette.gridText),
                     at: CGPoint(x: x + 3, y: size.height - 8), anchor: .leading)
        }
        let step = range <= 6 ? 1.0 : range <= 12 ? 3 : 6
        var d = -range
        while d <= range + 0.001 {
            let y = geo.y(d)
            var line = Path(); line.move(to: CGPoint(x: 0, y: y)); line.addLine(to: CGPoint(x: size.width, y: y))
            ctx.stroke(line, with: .color(d == 0 ? Color.white.opacity(0.18) : PrismPalette.grid), lineWidth: d == 0 ? 1.2 : 1)
            ctx.draw(Text(d == 0 ? "0" : String(format: "%+.0f", d)).font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundColor(PrismPalette.gridText),
                     at: CGPoint(x: 4, y: y - 6), anchor: .leading)
            d += step
        }
    }

    private func drawSpectra(_ ctx: inout GraphicsContext, _ geo: PrismGeometry) {
        let size = geo.size
        // Other PRISM EQs, and where they fight with this one (red marks along the bottom).
        if model.showInstances {
            let order = PrismEQRegistry.shared.instances.compactMap(\.instanceID)
            for id in model.overlays.sorted(by: { (order.firstIndex(of: $0) ?? 0) < (order.firstIndex(of: $1) ?? 0) }) {
                guard let s = spectrum.others[id] else { continue }
                let color = PrismPalette.others[(order.firstIndex(of: id) ?? 0) % PrismPalette.others.count]
                ctx.stroke(spectrumPath(s, geo, closed: false), with: .color(color.opacity(0.6)), lineWidth: 1)
                guard !spectrum.post.isEmpty else { continue }
                let mask = PrismCollision.mask(spectrum.post, s)
                let fs = PrismSpectrum.frequencies
                for k in mask.indices where mask[k] && k + 1 < fs.count {
                    let x0 = geo.x(fs[k]), x1 = geo.x(fs[k + 1])
                    ctx.fill(Path(CGRect(x: x0, y: size.height - 5, width: max(x1 - x0, 1), height: 4)), with: .color(PrismPalette.collision))
                }
            }
        }
        if !spectrum.pre.isEmpty {
            ctx.fill(spectrumPath(spectrum.pre, geo, closed: true), with: .color(Color.white.opacity(0.07)))
        }
        if !spectrum.post.isEmpty && model.patch.analyzer >= 2 {
            let blue = Color(red: 0.25, green: 0.55, blue: 0.95)
            ctx.fill(spectrumPath(spectrum.post, geo, closed: true),
                     with: .linearGradient(Gradient(colors: [blue.opacity(0.35), blue.opacity(0.04)]),
                                           startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: size.height)))
            ctx.stroke(spectrumPath(spectrum.post, geo, closed: false), with: .color(Color(red: 0.45, green: 0.70, blue: 1.0).opacity(0.55)), lineWidth: 1)
        }
        if !spectrum.key.isEmpty {
            ctx.stroke(spectrumPath(spectrum.key, geo, closed: false), with: .color(PrismPalette.key.opacity(0.75)), lineWidth: 1.2)
        }
        if model.frozen {
            ctx.draw(Text("FROZEN").font(.system(size: 9, weight: .heavy, design: .monospaced)).foregroundColor(Hardware.amber),
                     at: CGPoint(x: size.width - 8, y: 10), anchor: .trailing)
        }
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, geo: PrismGeometry) {
        let p = shown
        let fs = PrismSpectrum.frequencies
        let limit = p.displayRange * 2
        let options = p.designOptions
        drawGrid(&ctx, geo, range: p.displayRange)
        drawSpectra(&ctx, geo)

        // EQ MATCH's curve while it learns (dashed).
        if model.matchOpen, let t = match.target {
            ctx.stroke(line(t, PrismFit.frequencies, geo, limit: limit), with: .color(Hardware.amber.opacity(0.9)),
                       style: StrokeStyle(lineWidth: 1.6, dash: [6, 4]))
        }

        // Band curves and the total.
        var total = [Double](repeating: 0, count: fs.count)
        var liveTotal = total
        var anyLive = !spectrum.spectralMove.isEmpty
        let used = model.usedBands
        let group = model.selection
        for i in used {
            let b = p.bands[i]
            guard b.enabled else { continue }
            let g = PrismEQMath.staticGain(b, scale: p.gainScale)
            let c = PrismEQMath.curve(b, gainDB: g, frequencies: fs, sampleRate: sampleRate, options: options)
            var live = c
            if b.wholeBandDynamic {
                anyLive = true
                live = PrismEQMath.liveCurve(b, staticGain: g, move: Double(spectrum.dynamicGains[i]), linear: p.linearPhase,
                                             frequencies: fs, sampleRate: sampleRate, options: options)
            }
            for k in 0..<fs.count { total[k] += c[k]; liveTotal[k] += live[k] }
            let color = PrismPalette.color(i)
            let isSel = group.contains(i)
            if model.selected == i {
                var fill = line(c, fs, geo, limit: limit)
                let y0 = geo.y(0)
                if let lastK = fs.lastIndex(where: { $0 <= sampleRate * 0.49 }) {
                    fill.addLine(to: CGPoint(x: geo.x(fs[lastK]), y: y0)); fill.addLine(to: CGPoint(x: geo.x(fs[0]), y: y0)); fill.closeSubpath()
                }
                ctx.fill(fill, with: .color(color.opacity(0.18)))
            }
            ctx.stroke(line(c, fs, geo, limit: limit), with: .color(color.opacity(isSel ? 0.95 : 0.45)),
                       style: StrokeStyle(lineWidth: isSel ? 1.6 : 1, dash: b.placement == .stereo ? [] : [5, 3]))
            if b.wholeBandDynamic {
                ctx.stroke(line(live, fs, geo, limit: limit), with: .color(color.opacity(0.9)), lineWidth: 1.4)
            }
        }
        if !spectrum.spectralMove.isEmpty {
            for k in 0..<min(fs.count, spectrum.spectralMove.count) { liveTotal[k] += Double(spectrum.spectralMove[k]) }
        }
        if !used.isEmpty {
            ctx.stroke(line(total, fs, geo, limit: limit), with: .color(PrismPalette.curve.opacity(anyLive ? 0.45 : 0.95)), lineWidth: 2.2)
            if anyLive { ctx.stroke(line(liveTotal, fs, geo, limit: limit), with: .color(PrismPalette.curve), lineWidth: 2.2) }
        }

        if model.tool == .grab { drawPeaks(&ctx, geo) }
        drawNodes(&ctx, geo, p)

        // The line being sketched, and the lasso.
        if sketch.count > 1 {
            var path = Path(); path.addLines(sketch)
            ctx.stroke(path, with: .color(Hardware.amber), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        if let r = lasso {
            ctx.fill(Path(r), with: .color(Color.white.opacity(0.06)))
            ctx.stroke(Path(r), with: .color(Color.white.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
    }

    private func drawPeaks(_ ctx: inout GraphicsContext, _ geo: PrismGeometry) {
        for peak in peaks {
            let x = geo.x(peak.frequency), y = geo.spectrumY(Double(peak.level))
            var tri = Path()
            tri.move(to: CGPoint(x: x, y: y - 3)); tri.addLine(to: CGPoint(x: x - 6, y: y - 13)); tri.addLine(to: CGPoint(x: x + 6, y: y - 13)); tri.closeSubpath()
            ctx.fill(tri, with: .color(Hardware.amber))
            ctx.draw(Text(PrismNotes.name(peak.frequency)).font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundColor(Hardware.amber),
                     at: CGPoint(x: x, y: y - 20))
        }
    }

    private func drawNodes(_ ctx: inout GraphicsContext, _ geo: PrismGeometry, _ p: PrismPatch) {
        let group = model.selection
        for i in model.usedBands {
            let b = p.bands[i]
            let pt = nodePoint(b, geo, scale: p.gainScale)
            let color = PrismPalette.color(i)
            let isSel = group.contains(i)
            let r: CGFloat = isSel ? 13 : 11
            let circle = Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: 2 * r, height: 2 * r))
            ctx.fill(circle, with: .color(b.enabled ? color.opacity(isSel ? 1 : 0.85) : Color.gray.opacity(0.35)))
            ctx.stroke(circle, with: .color(isSel ? Color.white : Color.black.opacity(0.6)), lineWidth: isSel ? 2 : 1)
            ctx.draw(Text("\(i + 1)").font(.system(size: 11, weight: .heavy, design: .rounded)).foregroundColor(Color.black.opacity(0.85)), at: pt)
            if b.placement != .stereo {
                ctx.draw(Text(b.placement.short).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(color),
                         at: CGPoint(x: pt.x + r + 6, y: pt.y - r))
            }
            if model.selected == i && p.piano {
                ctx.draw(Text(PrismNotes.name(b.frequency)).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(Hardware.amber),
                         at: CGPoint(x: pt.x, y: pt.y - r - 9))
            }
            if b.wholeBandDynamic && b.enabled {
                // The live dynamic movement as a bar from the node.
                let moved = geo.y(PrismEQMath.staticGain(b, scale: p.gainScale) + Double(spectrum.dynamicGains[i]))
                var bar = Path(); bar.move(to: CGPoint(x: pt.x, y: pt.y)); bar.addLine(to: CGPoint(x: pt.x, y: moved))
                ctx.stroke(bar, with: .color(color), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            }
            if b.dynamic && b.shape.hasGain && b.enabled {
                let target = geo.y(PrismEQMath.staticGain(b, scale: p.gainScale) + b.dynamicRange)
                var mark = Path(); mark.move(to: CGPoint(x: pt.x - 7, y: target)); mark.addLine(to: CGPoint(x: pt.x + 7, y: target))
                ctx.stroke(mark, with: .color(color.opacity(0.7)), lineWidth: 1.5)
            }
            if model.soloBand == i {
                ctx.draw(Text("SOLO").font(.system(size: 9, weight: .heavy, design: .monospaced)).foregroundColor(Hardware.amber),
                         at: CGPoint(x: pt.x, y: pt.y + r + 9))
            }
        }
        if model.usedBands.isEmpty {
            let hint = model.tool == .sketch ? "DRAW A CURVE TO MAKE BANDS" : model.tool == .grab ? "DRAG A MARKED PEAK TO MAKE A BAND" : "DOUBLE-TAP TO ADD A BAND"
            ctx.draw(Text(hint).font(Hardware.label(13)).foregroundColor(Hardware.cream.opacity(0.7)),
                     at: CGPoint(x: geo.size.width / 2, y: geo.size.height / 2 - 10))
            ctx.draw(Text("Drag a node to move it · drag empty space to select several · pinch for Q").font(.system(size: 11)).foregroundColor(Hardware.dim),
                     at: CGPoint(x: geo.size.width / 2, y: geo.size.height / 2 + 10))
        }
    }
}

// MARK: Other PRISM EQs (instance list)

private struct PrismInstancesPanel: View {
    @EnvironmentObject var session: Session
    @ObservedObject var model: PrismEQModel
    @ObservedObject var spectrum: PrismSpectrum
    let me: UUID

    private struct Row: Identifiable {
        let id: UUID
        let name: String
        let color: Color
        let bands: Int
    }

    private var rows: [Row] {
        let all = PrismEQRegistry.shared.instances
        return all.enumerated().compactMap { k, inst -> Row? in
            guard let id = inst.instanceID, id != me else { return nil }
            let channel = session.project.allChannels.first { $0.rack.slot(withInstance: id) != nil }
            guard let channel else { return nil }
            let slot = channel.rack.slot(withInstance: id).map { " · SLOT \($0.index + 1)" } ?? ""
            return Row(id: id, name: channel.name + slot, color: PrismPalette.others[k % PrismPalette.others.count],
                       bands: inst.model.usedBands.count)
        }
    }

    private func clashes(_ id: UUID) -> Int {
        guard let s = spectrum.others[id], !spectrum.post.isEmpty else { return 0 }
        return PrismCollision.mask(spectrum.post, s).filter { $0 }.count
    }

    var body: some View {
        let list = rows
        VStack(alignment: .leading, spacing: 6) {
            EngravedLabel(text: "OTHER PRISM EQS", size: 8, color: Hardware.dim)
            if list.isEmpty {
                Text("No other PRISM EQ in this project.").font(.system(size: 11)).foregroundStyle(Hardware.dim)
            }
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(list) { row in rowView(row) }
                }
            }
            EngravedLabel(text: "SHOWN SPECTRA OVERLAY · RED = COLLISION", size: 6, color: Hardware.dim)
        }
        .padding(8)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.Art.panel))
        .padding(.vertical, 6)
    }

    private func rowView(_ row: Row) -> some View {
        let shown = model.overlays.contains(row.id)
        let hits = shown ? clashes(row.id) : 0
        return HStack(spacing: 6) {
            Button {
                if shown { model.overlays.remove(row.id) } else if model.overlays.count < PrismSpectrum.maxOthers { model.overlays.insert(row.id) }
            } label: {
                Image(systemName: shown ? "eye.fill" : "eye.slash").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(shown ? row.color : Hardware.dim).frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name.uppercased()).font(Hardware.label(9)).foregroundStyle(Hardware.cream).lineLimit(1)
                Text(hits > 0 ? "\(row.bands) BANDS · CLASHES" : "\(row.bands) BANDS").font(Hardware.label(7))
                    .foregroundStyle(hits > 0 ? PrismPalette.collision : Hardware.dim)
            }
            Spacer(minLength: 2)
            Button { session.openPluginWindow(row.id) } label: {
                Text("OPEN").font(Hardware.label(8)).foregroundStyle(Hardware.cream)
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.Art.glass))
            }
            .buttonStyle(.plain)
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 4).fill(shown ? Hardware.Art.panelLight : Color.clear))
    }
}

// MARK: Band chips (select, add)

private struct PrismBandChips: View {
    @ObservedObject var model: PrismEQModel

    var body: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.usedBands, id: \.self) { i in chip(i) }
                }
                .padding(.leading, 10).padding(.vertical, 6)
            }
            Button {
                // A new bell where the existing bands leave the most room.
                let used = model.usedBands.map { log2(model.patch.bands[$0].frequency) }.sorted()
                var f = 1000.0
                if !used.isEmpty {
                    let edges = [log2(30.0)] + used + [log2(16_000.0)]
                    var best = (gap: 0.0, at: log2(1000.0))
                    for k in 0..<(edges.count - 1) where edges[k + 1] - edges[k] > best.gap {
                        best = (edges[k + 1] - edges[k], (edges[k] + edges[k + 1]) / 2)
                    }
                    f = exp2(best.at)
                }
                model.addBand(frequency: min(max(f, 100), 8000), gain: 0)
            } label: {
                Label("ADD BAND", systemImage: "plus").font(Hardware.label(10)).foregroundStyle(Hardware.cream)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 5).strokeBorder(Hardware.dim, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            }
            .buttonStyle(.plain)
            .disabled(model.usedBands.count >= PrismPatch.bandCount)
            .padding(.trailing, 10)
        }
        .frame(height: 44)
    }

    private func chip(_ i: Int) -> some View {
        let b = model.patch.bands[i]
        let sel = model.selection.contains(i)
        return Button { model.selected = i } label: {
            HStack(spacing: 5) {
                Text("\(i + 1)").font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.black.opacity(0.85))
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(b.enabled ? PrismPalette.color(i) : Color.gray.opacity(0.4)))
                PrismShapeIcon(shape: b.shape).stroke(Hardware.cream, lineWidth: 1.4).frame(width: 22, height: 12)
                Text(PrismEQModel.hz(b.frequency)).font(Hardware.readout(10)).foregroundStyle(Hardware.cream)
                if b.dynamic && b.shape.hasGain { Text(b.spectral ? (b.resonance ? "RES" : "SPEC") : "DYN").font(Hardware.label(8)).foregroundStyle(Hardware.amber) }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 5).fill(sel ? Hardware.Art.panelLight : Hardware.Art.panel))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(sel ? PrismPalette.color(i) : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }
}

// MARK: Several bands selected

private struct PrismGroupEditor: View {
    @ObservedObject var model: PrismEQModel

    private func button(_ title: String, _ icon: String, _ color: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                Text(title).font(Hardware.label(8))
            }
            .foregroundStyle(color)
            .frame(width: 84, height: 52)
            .background(RoundedRectangle(cornerRadius: 5).fill(Hardware.Art.glass))
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        let group = model.selection
        let allOn = group.allSatisfy { model.patch.bands[$0].enabled }
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(group.count) BANDS").font(.system(size: 15, weight: .heavy, design: .monospaced)).foregroundStyle(Hardware.cream)
                EngravedLabel(text: "DRAG ANY OF THEM TO MOVE THEM TOGETHER", size: 7, color: Hardware.dim)
            }
            Spacer(minLength: 4)
            button("GAIN INVERT", "arrow.up.arrow.down", Hardware.amber) { model.invertGains(group) }
            button(allOn ? "ALL OFF" : "ALL ON", "power", Hardware.cream) { model.setEnabled(group, !allOn) }
            button("DESELECT", "xmark.circle", Hardware.cream) { model.select([]) }
            button("DELETE", "trash", Hardware.ledRed) { model.removeBands(group) }
        }
        .padding(.horizontal, 14)
        .frame(height: 124)
        .frame(maxWidth: .infinity)
        .stockHybridPlate(Hardware.Art.panel, corner: 10)
    }
}

// MARK: EQ MATCH

private struct PrismMatchPanel: View {
    @EnvironmentObject var session: Session
    @ObservedObject var model: PrismEQModel
    @ObservedObject var match: PrismMatchState
    @ObservedObject var spectrum: PrismSpectrum
    let me: UUID?

    private func name(_ id: UUID) -> String {
        session.project.allChannels.first { $0.rack.slot(withInstance: id) != nil }?.name ?? "PRISM EQ"
    }

    private var referenceName: String {
        guard let r = match.reference else { return "SIDECHAIN" }
        return name(r).uppercased()
    }

    var body: some View {
        // Other instances are only offered inside a project (where the face knows its slot).
        let others = me == nil ? [] : PrismEQRegistry.shared.instances.compactMap(\.instanceID).filter { $0 != me }
        let hearing = match.reference.map { spectrum.others[$0] != nil } ?? spectrum.keyLive
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                EngravedLabel(text: "MATCH TO", size: 7, color: Hardware.dim)
                Menu {
                    Button("Sidechain") { match.reference = nil; match.reset() }
                    if !others.isEmpty { Divider() }
                    ForEach(others, id: \.self) { id in
                        Button(name(id) + " (PRISM EQ)") { match.reference = id; match.reset() }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Circle().fill(hearing ? PrismPalette.key : Color.white.opacity(0.15)).frame(width: 8, height: 8)
                        Text(referenceName).font(Hardware.label(10)).foregroundStyle(Hardware.cream).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.dim)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .frame(minWidth: 130, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.Art.glass))
                }
                EngravedLabel(text: hearing ? "PLAY BOTH TO LEARN" : (match.reference == nil ? "NO SIDECHAIN KEY YET" : "REFERENCE IS SILENT"),
                              size: 6, color: hearing ? Hardware.dim : Hardware.ledRed)
            }
            VStack(spacing: 6) {
                PrismToggle(title: match.learning ? "LEARNING" : "LEARN", on: match.learning, color: Hardware.ledRed) { match.learning.toggle() }
                EngravedLabel(text: String(format: "%.1f s HEARD", Double(match.frames) / 30), size: 7, color: Hardware.dim)
            }
            PrismSegment(title: "SMOOTH", options: PrismMatchState.smoothings, selected: match.smoothing) { match.smoothing = $0 }
            PrismDial(label: "AMOUNT", value: match.amount, range: 0...200, logarithmic: false, defaultValue: 100,
                      format: { String(format: "%.0f %%", $0) }, color: SpatialFXTint.ice.color) { match.amount = $0 }
            PrismDial(label: "BANDS", value: match.bands, range: 1...24, logarithmic: false, defaultValue: 8,
                      format: { String(Int($0.rounded())) }, color: SpatialFXTint.ice.color) { match.bands = $0.rounded() }
            PrismSegment(title: "PUT IN", options: ["FREE SLOTS", "REPLACE ALL"], selected: match.replace ? 1 : 0) { match.replace = $0 == 1 }
            Spacer(minLength: 4)
            Button { match.apply(to: model) } label: {
                Text(match.fitting ? "FITTING…" : "APPLY").font(Hardware.label(10))
                    .foregroundStyle(match.target == nil ? Hardware.dim : Color.black.opacity(0.85))
                    .frame(width: 70, height: 40)
                    .background(RoundedRectangle(cornerRadius: 5).fill(match.target == nil ? Hardware.Art.glass : Hardware.amber))
            }
            .buttonStyle(.plain)
            .disabled(match.target == nil || match.fitting)
            Button { match.reset() } label: {
                Text("CLEAR").font(Hardware.label(9)).foregroundStyle(Hardware.cream)
                    .frame(width: 56, height: 40)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Hardware.Art.glass))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .frame(height: 92)
        .frame(maxWidth: .infinity)
    }
}

// MARK: Band editor

private struct PrismBandEditor: View {
    @ObservedObject var model: PrismEQModel
    let keyLive: Bool

    var body: some View {
        Group {
            if let i = model.selected, model.patch.bands.indices.contains(i), model.patch.bands[i].used {
                editor(i, model.patch.bands[i])
            } else {
                HStack {
                    Text("Select a band to edit it. Double-tap the display to add one, or drag across it to select several.")
                        .font(.system(size: 12)).foregroundStyle(Hardware.dim)
                    Spacer()
                }
                .padding(.horizontal, 14)
            }
        }
        .frame(height: 124)
        .frame(maxWidth: .infinity)
        .stockHybridPlate(Hardware.Art.panel, corner: 10)
    }

    private func menuLabel(_ text: String) -> some View {
        HStack(spacing: 6) {
            Text(text).font(Hardware.label(10)).foregroundStyle(Hardware.cream)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.dim)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.Art.glass))
    }

    @ViewBuilder
    private func editor(_ i: Int, _ b: PrismBand) -> some View {
        let color = PrismPalette.color(i)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .center, spacing: 14) {
                VStack(spacing: 4) {
                    Text("\(i + 1)").font(.system(size: 15, weight: .heavy, design: .rounded)).foregroundStyle(Color.black.opacity(0.85))
                        .frame(width: 30, height: 30).background(Circle().fill(b.enabled ? color : Color.gray.opacity(0.4)))
                    PrismToggle(title: "ON", on: b.enabled, color: color) { model.setBand(i, "ON") { $0.enabled.toggle() } }
                    Text(PrismNotes.name(b.frequency)).font(Hardware.readout(9)).foregroundStyle(Hardware.dim).lineLimit(1)
                }
                .frame(width: 66)
                VStack(alignment: .leading, spacing: 6) {
                    Menu {
                        ForEach(PrismShape.allCases, id: \.self) { s in
                            Button { model.setBand(i, "SHAPE") { $0.shape = s } } label: {
                                Label { Text(s.label) } icon: { Image(uiImage: PrismShapeIcon.menuImage(s)) }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            PrismShapeIcon(shape: b.shape).stroke(color, lineWidth: 1.6).frame(width: 30, height: 16)
                            Text(b.shape.label).font(Hardware.label(10)).foregroundStyle(Hardware.cream)
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.dim)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.Art.glass))
                    }
                    if b.shape.hasSlope {
                        Menu {
                            ForEach(PrismBand.slopes, id: \.self) { s in
                                Button(PrismBand.slopeLabel(s)) { model.setBand(i, "SLOPE") { $0.slope = s } }
                            }
                        } label: { menuLabel(PrismBand.slopeLabel(b.slope)) }
                    }
                    PrismSegment(title: nil, options: PrismPlacement.allCases.map(\.short), selected: b.placement.rawValue) { v in
                        model.setBand(i, "PLACE") { $0.placement = PrismPlacement(rawValue: v) ?? .stereo }
                    }
                }
                PrismDial(label: "FREQ", value: b.frequency, range: PrismBand.minFrequency...PrismBand.maxFrequency, logarithmic: true,
                          defaultValue: 1000, format: PrismEQModel.hz, color: color) { v in
                    let f = model.patch.piano ? PrismNotes.snapped(v) : v
                    model.setBand(i, "FREQ") { $0.frequency = f }
                }
                if b.shape.hasGain {
                    PrismDial(label: "GAIN", value: b.gain, range: -PrismBand.maxGain...PrismBand.maxGain, logarithmic: false,
                              defaultValue: 0, format: PrismEQModel.db, color: color) { v in model.setBand(i, "GAIN") { $0.gain = v } }
                }
                if b.shape != .flatTilt {
                    PrismDial(label: b.shape.hasSlope ? "RESO" : "Q", value: b.q, range: PrismBand.minQ...PrismBand.maxQ, logarithmic: true,
                              defaultValue: b.shape == .bell || b.shape == .notch || b.shape == .bandPass || b.shape == .allPass ? 1 : 0.707,
                              format: PrismEQModel.q, color: color) { v in model.setBand(i, "Q") { $0.q = v } }
                }
                if b.shape.hasGain {
                    Divider().frame(height: 70).overlay(Hardware.seam)
                    PrismDynamicsControls(model: model, band: i, b: b, keyLive: keyLive)
                }
                Divider().frame(height: 70).overlay(Hardware.seam)
                PrismSoloButton(model: model, band: i)
                Button { model.removeBand(i) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "trash").font(.system(size: 16, weight: .semibold))
                        Text("DELETE").font(Hardware.label(8))
                    }
                    .foregroundStyle(Hardware.ledRed)
                    .frame(width: 56, height: 52)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Hardware.Art.glass))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
        }
    }
}

/// DYNAMIC, SPECTRAL, KEY, THRESH and RANGE for one band.
private struct PrismDynamicsControls: View {
    @ObservedObject var model: PrismEQModel
    let band: Int
    let b: PrismBand
    let keyLive: Bool

    var body: some View {
        let i = band
        let dim = b.dynamic ? 1.0 : 0.45
        HStack(spacing: 14) {
            VStack(spacing: 6) {
                PrismToggle(title: "DYNAMIC", on: b.dynamic, color: SpatialFXTint.ice.color) { model.setBand(i, "DYN") { $0.dynamic.toggle() } }
                PrismToggle(title: "SPECTRAL", on: b.dynamic && b.spectral, color: SpatialFXTint.ice.color) {
                    model.setBand(i, "SPECTRAL") {
                        if $0.dynamic && $0.spectral { $0.spectral = false; $0.resonance = false }
                        else { $0.dynamic = true; $0.spectral = true }
                    }
                }
                PrismToggle(title: "RESONANCE", on: b.spectralDynamic && b.resonance, color: SpatialFXTint.ice.color) {
                    model.setBand(i, "RESONANCE") {
                        let enable = !($0.dynamic && $0.spectral && $0.resonance)
                        $0.resonance = enable
                        if enable { $0.dynamic = true; $0.spectral = true; $0.dynamicRange = -abs($0.dynamicRange) }
                    }
                }
                .accessibilityHint("Suppresses individual resonant peaks inside this band")
            }
            VStack(alignment: .leading, spacing: 4) {
                // What the detector hears: the band's own input or the sidechain.
                PrismSegment(title: "KEY", options: ["IN", "EXT"], selected: b.externalKey ? 1 : 0) { v in
                    model.setBand(i, "KEY") { $0.externalKey = v == 1 }
                }
                EngravedLabel(text: !b.externalKey ? "OWN SIGNAL" : (keyLive ? "SIDECHAIN" : "NO KEY YET"), size: 7,
                              color: b.externalKey && !keyLive ? Hardware.ledRed : Hardware.dim)
            }
            .opacity(dim)
            PrismDial(label: "THRESH", value: b.threshold, range: -80...0, logarithmic: false, defaultValue: -30,
                      format: { String(format: "%.1f dB", $0) }, color: b.dynamic ? Hardware.amber : Hardware.dim) { v in
                model.setBand(i, "THRESH") { $0.threshold = v }
            }
            .opacity(dim)
            PrismDial(label: "RANGE", value: b.dynamicRange, range: b.resonance ? (-24...0) : (-24...24), logarithmic: false, defaultValue: -6,
                      format: PrismEQModel.db, color: b.dynamic ? Hardware.amber : Hardware.dim) { v in
                model.setBand(i, "RANGE") { $0.dynamicRange = v }
            }
            .opacity(dim)
            // DENSITY only works in RESONANCE; it stays in its place, dimmed, the rest of the time.
            PrismDial(label: "DENSITY", value: b.spectralDensity, range: 0...100, logarithmic: false, defaultValue: 50,
                      format: { String(format: "%.0f%%", $0) }, color: SpatialFXTint.ice.color) { v in
                model.setBand(i, "DENSITY") { $0.spectralDensity = v }
            }
            .opacity(b.resonance && b.spectral ? 1 : 0.4)
            .disabled(!(b.resonance && b.spectral))
        }
    }
}

/// Hold to hear only this band's frequency range.
private struct PrismSoloButton: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @ObservedObject var model: PrismEQModel
    let band: Int
    var body: some View {
        let on = model.soloBand == band
        VStack(spacing: 3) {
            Image(systemName: "headphones").font(.system(size: 16, weight: .semibold))
            Text("HOLD SOLO").font(Hardware.label(8))
        }
        .foregroundStyle(on ? Color.black : Hardware.amber)
        .frame(width: 66, height: 52)
        .background(RoundedRectangle(cornerRadius: 5).fill(on ? Hardware.amber : Hardware.Art.glass))
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { pressStep in guard pressGate.admit(pressStep.startLocation) else { return }; model.setSolo(band) }
            .onEnded { pressStep in guard pressGate.end(pressStep.startLocation) else { return }; model.setSolo(nil) })
        .onDisappear { if model.soloBand == band { model.setSolo(nil) } }
    }
}

// MARK: - Small controls

/// A knob: drag up/down or round it (slow for fine), double-tap for the default.
struct PrismDial: View {
    let label: String
    let value: Double
    let range: ClosedRange<Double>
    let logarithmic: Bool
    let defaultValue: Double
    let format: (Double) -> String
    var color: Color = SpatialFXTint.ice.color
    let onChange: (Double) -> Void
    @Environment(\.prismGesture) private var gesture
    @State private var valueEntry = ""
    @State private var editingExactValue = false

    private func norm(_ v: Double) -> Double {
        let c = min(max(v, range.lowerBound), range.upperBound)
        if logarithmic { return log(c / range.lowerBound) / log(range.upperBound / range.lowerBound) }
        return (c - range.lowerBound) / (range.upperBound - range.lowerBound)
    }
    private func denorm(_ t: Double) -> Double {
        let u = min(max(t, 0), 1)
        if logarithmic { return range.lowerBound * pow(range.upperBound / range.lowerBound, u) }
        return range.lowerBound + u * (range.upperBound - range.lowerBound)
    }

    private func commitExactValue() {
        let normalized = valueEntry.replacingOccurrences(of: "Hz", with: "")
            .replacingOccurrences(of: "dB", with: "")
            .replacingOccurrences(of: "k", with: "000")
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = Double(normalized), exact.isFinite {
            gesture(true)
            onChange(min(max(exact, range.lowerBound), range.upperBound))
            gesture(false)
        }
        editingExactValue = false
    }

    var body: some View {
        let t = norm(value)
        VStack(spacing: 3) {
            SpatialFXKnobArt(normalized: t, origin: range.lowerBound < 0 && range.upperBound > 0 ? norm(0) : 0,
                             diameter: 48, accent: color, turning: false)
            .frame(width: 48, height: 48)
            .contentShape(Rectangle())
            // A virtual knob: click / touch and slide up / down, Shift for fine, double-tap for the default.
            .knobTurn(value: t, travel: 220,
                      onBegin: { gesture(true) },
                      onChange: { onChange(denorm($0)) },
                      onEnd: { gesture(false) },
                      onDoubleTap: {
                          gesture(false)
                          valueEntry = format(value)
                          editingExactValue = true
                      })
            .popover(isPresented: $editingExactValue, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(label).font(Hardware.label(10)).foregroundStyle(Hardware.dim)
                    TextField(label, text: $valueEntry)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.numbersAndPunctuation)
                        .onSubmit { commitExactValue() }
                    HStack {
                        Button("Default") { onChange(defaultValue); editingExactValue = false }
                        Spacer()
                        Button("Cancel") { editingExactValue = false }
                        Button("Set") { commitExactValue() }.keyboardShortcut(.defaultAction)
                    }
                }
                .padding(14)
                .frame(width: 240)
                .background(Hardware.popover)
            }
            EngravedLabel(text: label, size: 8, color: Hardware.dim)
            Text(format(value)).font(Hardware.readout(10)).foregroundStyle(Hardware.cream).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(width: 66)
    }
}

private struct PrismSegment: View {
    let title: String?
    let options: [String]
    let selected: Int
    let onSelect: (Int) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let title { EngravedLabel(text: title, size: 7, color: Hardware.dim) }
            HStack(spacing: 2) {
                ForEach(options.indices, id: \.self) { k in
                    Button { onSelect(k) } label: {
                        Text(options[k]).font(Hardware.label(9))
                            .foregroundStyle(k == selected ? Color.black.opacity(0.85) : Hardware.cream)
                            .frame(minWidth: 26).padding(.horizontal, 5).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 3).fill(k == selected ? SpatialFXTint.ice.color : Hardware.Art.glass))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct PrismToggle: View {
    let title: String
    let on: Bool
    let color: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(Hardware.label(9))
                .foregroundStyle(on ? SpatialFX.onAccent : Hardware.cream)
                .lineLimit(1)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .faceKey(on: on, accent: color, corner: 6, look: .solid)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A small drawing of each filter shape (for menus and chips).
struct PrismShapeIcon: Shape {
    let shape: PrismShape

    /// Menu rows only take images, so every shape is drawn once into a template image
    /// that takes the menu's own text colour.
    static func menuImage(_ shape: PrismShape) -> UIImage { menuImages[shape] ?? UIImage() }
    private static let menuImages: [PrismShape: UIImage] = {
        let size = CGSize(width: 26, height: 14), line: CGFloat = 1.6
        let box = CGRect(origin: .zero, size: size).insetBy(dx: line / 2, dy: line / 2)
        let renderer = UIGraphicsImageRenderer(size: size)
        var images: [PrismShape: UIImage] = [:]
        for shape in PrismShape.allCases {
            let path = PrismShapeIcon(shape: shape).path(in: box).cgPath
            images[shape] = renderer.image { r in
                let g = r.cgContext
                g.addPath(path)
                g.setLineWidth(line)
                g.setLineCap(.round)
                g.setLineJoin(.round)
                g.strokePath()
            }.withRenderingMode(.alwaysTemplate)
        }
        return images
    }()

    func path(in r: CGRect) -> Path {
        var p = Path()
        let w = r.width, h = r.height, x0 = r.minX, y0 = r.minY
        let mid = y0 + h * 0.6, top = y0 + h * 0.1, bottom = y0 + h * 0.95
        switch shape {
        case .bell:
            p.move(to: CGPoint(x: x0, y: mid))
            p.addCurve(to: CGPoint(x: x0 + w / 2, y: top), control1: CGPoint(x: x0 + w * 0.3, y: mid), control2: CGPoint(x: x0 + w * 0.38, y: top))
            p.addCurve(to: CGPoint(x: x0 + w, y: mid), control1: CGPoint(x: x0 + w * 0.62, y: top), control2: CGPoint(x: x0 + w * 0.7, y: mid))
        case .lowShelf:
            p.move(to: CGPoint(x: x0, y: top))
            p.addLine(to: CGPoint(x: x0 + w * 0.3, y: top))
            p.addCurve(to: CGPoint(x: x0 + w * 0.7, y: mid), control1: CGPoint(x: x0 + w * 0.5, y: top), control2: CGPoint(x: x0 + w * 0.5, y: mid))
            p.addLine(to: CGPoint(x: x0 + w, y: mid))
        case .highShelf:
            p.move(to: CGPoint(x: x0, y: mid))
            p.addLine(to: CGPoint(x: x0 + w * 0.3, y: mid))
            p.addCurve(to: CGPoint(x: x0 + w * 0.7, y: top), control1: CGPoint(x: x0 + w * 0.5, y: mid), control2: CGPoint(x: x0 + w * 0.5, y: top))
            p.addLine(to: CGPoint(x: x0 + w, y: top))
        case .lowCut:
            p.move(to: CGPoint(x: x0 + w * 0.1, y: bottom))
            p.addCurve(to: CGPoint(x: x0 + w * 0.5, y: mid), control1: CGPoint(x: x0 + w * 0.3, y: mid), control2: CGPoint(x: x0 + w * 0.35, y: mid))
            p.addLine(to: CGPoint(x: x0 + w, y: mid))
        case .highCut:
            p.move(to: CGPoint(x: x0, y: mid))
            p.addLine(to: CGPoint(x: x0 + w * 0.5, y: mid))
            p.addCurve(to: CGPoint(x: x0 + w * 0.9, y: bottom), control1: CGPoint(x: x0 + w * 0.65, y: mid), control2: CGPoint(x: x0 + w * 0.7, y: mid))
        case .notch:
            p.move(to: CGPoint(x: x0, y: top + h * 0.2))
            p.addLine(to: CGPoint(x: x0 + w * 0.4, y: top + h * 0.2))
            p.addLine(to: CGPoint(x: x0 + w * 0.5, y: bottom))
            p.addLine(to: CGPoint(x: x0 + w * 0.6, y: top + h * 0.2))
            p.addLine(to: CGPoint(x: x0 + w, y: top + h * 0.2))
        case .bandPass:
            p.move(to: CGPoint(x: x0, y: bottom))
            p.addCurve(to: CGPoint(x: x0 + w / 2, y: top), control1: CGPoint(x: x0 + w * 0.35, y: bottom), control2: CGPoint(x: x0 + w * 0.4, y: top))
            p.addCurve(to: CGPoint(x: x0 + w, y: bottom), control1: CGPoint(x: x0 + w * 0.6, y: top), control2: CGPoint(x: x0 + w * 0.65, y: bottom))
        case .tiltShelf:
            p.move(to: CGPoint(x: x0, y: bottom - h * 0.1))
            p.addLine(to: CGPoint(x: x0 + w * 0.3, y: bottom - h * 0.1))
            p.addCurve(to: CGPoint(x: x0 + w * 0.7, y: top), control1: CGPoint(x: x0 + w * 0.5, y: bottom - h * 0.1), control2: CGPoint(x: x0 + w * 0.5, y: top))
            p.addLine(to: CGPoint(x: x0 + w, y: top))
        case .flatTilt:
            // One straight slope across the whole range, through the pivot.
            p.move(to: CGPoint(x: x0, y: bottom - h * 0.1))
            p.addLine(to: CGPoint(x: x0 + w, y: top))
            p.move(to: CGPoint(x: x0 + w * 0.4, y: (top + bottom) / 2))
            p.addLine(to: CGPoint(x: x0 + w * 0.6, y: (top + bottom) / 2))
        case .allPass:
            // Flat level, turning phase.
            let m = (top + bottom) / 2
            p.move(to: CGPoint(x: x0, y: m))
            p.addLine(to: CGPoint(x: x0 + w * 0.3, y: m))
            p.addCurve(to: CGPoint(x: x0 + w * 0.5, y: m), control1: CGPoint(x: x0 + w * 0.35, y: top), control2: CGPoint(x: x0 + w * 0.45, y: top))
            p.addCurve(to: CGPoint(x: x0 + w * 0.7, y: m), control1: CGPoint(x: x0 + w * 0.55, y: bottom), control2: CGPoint(x: x0 + w * 0.65, y: bottom))
            p.addLine(to: CGPoint(x: x0 + w, y: m))
        }
        return p
    }
}
