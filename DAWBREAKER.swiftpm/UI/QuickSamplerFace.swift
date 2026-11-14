// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Quick Sampler's face (the plug-in window)
//
// Laid out like the Quick Sampler, in the app's flat palette:
//
//   Classic · One Shot · Slice · Recorder        sample name ⌄        Snap  Zero Crossing ⌄
//   ┌ waveform: start / end markers, fade handles (top corners), loop band, slice markers ┐
//   Root Key · Playback Forward / Reverse · Loop · Crossfade · Follow Tempo · Speed
//   (Slice: Mode, Sensitivity / Division / Slices, Start Key, Gate; Recorder: Record, Arm, Threshold)
//   LFO 1 | LFO 2 | Mod Matrix          Pitch
//   Filter                               Amp
//
// Every knob is a virtual knob (VirtualKnob + KnobTurn). Drag a marker to move it (Snap keeps
// it on a zero crossing); in Slice mode double-tap the waveform to add a slice and
// touch-and-hold a slice marker to remove it. Drop a sound from the Library on the waveform
// to replace the sample. Nothing here sits over anything else: the playheads and the
// marker labels are drawn inside the waveform and take no touches.
//
// The waveform is drawn the way audio clips are (UI/WaveformPainter.swift, from the sample's
// peak cache): one min / max / RMS column per device pixel, the samples joined by a line once
// zoomed past one sample per pixel, a dot on every sample further in; a stereo sample whose
// sides differ shows a left and a right lane. Two fingers work as in the Tracks area: pinch
// sideways to zoom (what is under the fingers stays put), pinch up / down for the waveform's
// height, two-finger scroll sideways to move (trackpad: scroll, ⌥-scroll and pinch too); a
// one-finger drag on empty waveform also moves through it, or use the zoom bar under it
// (the whole sample with the shown part framed: drag or tap to move, − / + / Fit). Every
// sounding voice has its own playhead, newest brightest, fading with its release.

struct QuickSamplerFace: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance
    @State private var lowerTab = 0
    @State private var showImporter = false
    /// The part of the sample the waveform shows (zoom), shared with the zoom bar.
    @State private var window = QSWaveWindow()
    @State private var waveGain: CGFloat = 1

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 10) {
                QSHeader(sampler: sampler, showImporter: $showImporter)
                VStack(spacing: 4) {
                    QSWaveform(sampler: sampler, window: $window, waveGain: $waveGain)
                        .frame(height: 190)
                    QSZoomBar(sampler: sampler, window: $window, waveGain: $waveGain)
                        .frame(height: 28)
                }
                .onChange(of: sampler.sample.map { ObjectIdentifier($0) }) { _ in window = QSWaveWindow(); waveGain = 1 }
                QSRegionRow(sampler: sampler)
                HStack(alignment: .top, spacing: 10) {
                    QSModulationPanel(sampler: sampler, tab: $lowerTab)
                    QSPitchPanel(sampler: sampler)
                }
                HStack(alignment: .top, spacing: 10) {
                    QSFilterPanel(sampler: sampler)
                    QSAmpPanel(sampler: sampler)
                }
                QSKeyMap(sampler: sampler)
            }
            .padding(12)
        }
        .background(Hardware.Face.panel)
        .pluginFace()                        // dark in every Alternate tone
        .environmentObject(sampler)          // every knob turn is one undo step (QSKnob)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
            // Brought down from iCloud off the main thread first (Model/FileLoading.swift).
            if case .success(let urls) = result, let url = urls.first {
                FileLoading.whenLocal([url], bookmark: nil) { ready in if let url = ready.first { sampler.importAndLoad(url) } }
            }
        }
    }
}

// MARK: - Formatting

enum QSFormat {
    static func time(_ s: Double) -> String {
        s < 0.001 ? String(format: "%.2f ms", s * 1000) : s < 1 ? String(format: "%.0f ms", s * 1000) : String(format: "%.2f s", s)
    }
    static func hz(_ f: Double) -> String { f >= 1000 ? String(format: "%.2f kHz", f / 1000) : String(format: "%.0f Hz", f) }
    static func lfoHz(_ f: Double) -> String { f < 10 ? String(format: "%.2f Hz", f) : String(format: "%.1f Hz", f) }
    static func percent(_ v: Double) -> String { String(format: "%.0f %%", v * 100) }
    static func signedPercent(_ v: Double) -> String { String(format: "%+.0f %%", v * 100) }
    static func semis(_ v: Double) -> String { String(format: "%+.0f st", v) }
    static func cents(_ v: Double) -> String { String(format: "%+.0f c", v) }
    static func db(_ v: Double) -> String { v <= -60 ? "-inf dB" : String(format: "%+.1f dB", v) }
    static func pan(_ v: Double) -> String { PanReadout.text(v) }
    static func degrees(_ v: Double) -> String { String(format: "%.0f°", v) }
    static func bpm(_ v: Double) -> String { v > 0 ? String(format: "%.1f BPM", v) : "– BPM" }
}

// MARK: - Small controls

/// A virtual knob over one patch value, in the value's own units.
private struct QSKnob: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject private var sampler: QuickSamplerInstance
    let label: String
    let value: Double
    let range: ClosedRange<Double>
    let defaultValue: Double
    var log = false
    var bipolar = false
    var whole = false
    var diameter: CGFloat = 34
    let format: (Double) -> String
    let set: (Double) -> Void

    var body: some View {
        let spec = ParameterSpec(id: ParameterID("qs.knob"), label: label, minimum: range.lowerBound, maximum: range.upperBound,
                                 defaultValue: defaultValue, unit: .none, taper: log ? .logarithmic : .linear)
        let steps = whole ? Int(range.upperBound - range.lowerBound) + 1 : nil
        VirtualKnob(normalized: spec.normalized(value),
                    onChange: { n in
                        let v = spec.denormalized(n)
                        set(whole ? v.rounded() : v)
                    },
                    label: label.uppercased(),
                    valueText: format(value),
                    name: label,
                    cap: Hardware.Face.control,
                    fill: Hardware.Face.accent,
                    diameter: diameter,
                    origin: bipolar ? 0.5 : 0,
                    ticks: VirtualKnobStyle.tickCount(steps: steps),
                    defaultNormalized: spec.normalized(defaultValue),
                    onBegin: { sampler.beginGesture() },
                    onEnd: { sampler.endGesture() })
            .frame(minWidth: 52)
    }
}

/// A lit / unlit key (power, Sync, Poly, Key Trigger…).
private struct QSKey: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    let on: Bool
    var width: CGFloat? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(on ? Hardware.Face.accentInk : Hardware.Face.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(minWidth: width ?? 0, minHeight: 28)
                .background(RoundedRectangle(cornerRadius: 5).fill(on ? Hardware.Face.accent : Hardware.Face.control))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A caption over a pop-up menu's current value (the app-drawn `Menu`).
private struct QSMenuKey<Items: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let caption: String
    let value: String
    var width: CGFloat = 96
    @ViewBuilder let items: () -> Items

    var body: some View {
        VStack(spacing: 3) {
            if !caption.isEmpty {
                Text(caption.uppercased()).font(.system(size: 8, weight: .bold)).kerning(0.8).foregroundStyle(Hardware.Face.textSecondary)
            }
            Menu {
                items()
            } label: {
                HStack(spacing: 4) {
                    Text(value).font(.system(size: 11, weight: .semibold)).foregroundStyle(Hardware.Face.accent).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Hardware.Face.textSecondary)
                }
                .frame(width: width, height: 28)
                .background(RoundedRectangle(cornerRadius: 5).fill(Hardware.Face.control))
                .contentShape(Rectangle())
            }
        }
    }
}

/// − value + for whole-number settings (Root Key, Voices, Bend Range, Slices…).
private struct QSStepper: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let caption: String
    let value: String
    let minus: () -> Void
    let plus: () -> Void

    var body: some View {
        VStack(spacing: 3) {
            Text(caption.uppercased()).font(.system(size: 8, weight: .bold)).kerning(0.8).foregroundStyle(Hardware.Face.textSecondary)
            HStack(spacing: 0) {
                step("minus", minus)
                Text(value).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Hardware.Face.accent)
                    .lineLimit(1).frame(minWidth: 52)
                step("plus", plus)
            }
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 5).fill(Hardware.Face.control))
        }
    }

    private func step(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(Hardware.Face.textPrimary)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A titled panel; an optional power key lights the title.
private struct QSPanel<Content: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    var power: Bool? = nil
    var onPower: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let power, let onPower {
                    Button(action: onPower) {
                        Image(systemName: "power").font(.system(size: 11, weight: .bold))
                            .foregroundStyle(power ? Hardware.Face.accentInk : Hardware.Face.textSecondary)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(power ? Hardware.Face.accent : Hardware.Face.control))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(title) \(power ? "on" : "off")")
                }
                Text(title).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(power == false ? Hardware.Face.textSecondary : Hardware.Face.textPrimary)
                Spacer(minLength: 0)
            }
            content()
                .opacity(power == false ? 0.45 : 1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Hardware.Face.strip))
    }
}

/// Attack / decay / sustain / release drawn as a line, so the knobs' shape reads at a glance.
private struct QSEnvelopeShape: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let env: QSEnvelope

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let a = CGFloat(min(env.attack, 4)), d = CGFloat(min(env.decay, 4)), r = CGFloat(min(env.release, 4))
            let total = max(a + d + r + 1, 0.001)
            let ax = w * a / total, dx = w * d / total, sx = w / total, rx = w * r / total
            var p = Path()
            p.move(to: CGPoint(x: 0, y: h))
            p.addLine(to: CGPoint(x: ax, y: 2))
            let sy = 2 + (h - 2) * (1 - CGFloat(env.sustain))
            p.addLine(to: CGPoint(x: ax + dx, y: sy))
            p.addLine(to: CGPoint(x: ax + dx + sx, y: sy))
            p.addLine(to: CGPoint(x: min(w, ax + dx + sx + rx), y: h))
            ctx.stroke(p, with: .color(Hardware.Face.accent), lineWidth: 1.5)
        }
        .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.Face.glass))
        .allowsHitTesting(false)
    }
}

// MARK: - Header: modes, sample, snap

private struct QSHeader: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance
    @Binding var showImporter: Bool

    var body: some View {
        let p = sampler.patch
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(QSMode.allCases, id: \.rawValue) { m in
                    Button { sampler.update("Mode", { $0.mode.title }) { $0.mode = m } } label: {
                        Text(m.title).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(p.mode == m ? Hardware.Face.accentInk : Hardware.Face.textPrimary)
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: 5).fill(p.mode == m ? Hardware.Face.accent : Color.clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 7).fill(Hardware.Face.control))
            Spacer(minLength: 8)
            Menu {
                Button("Load Sample…") { showImporter = true }
                Button("Detect Root Key") { sampler.detectRootKey() }
                Button("Detect Tempo") { sampler.detectTempoNow() }
                Button("Map to \(NoteName.of(NoteName.sampleRoot))") { sampler.update("Root Key", { NoteName.of($0.rootKey) }) { $0.rootKey = NoteName.sampleRoot; $0.rootCents = 0; $0.sliceStartKey = NoteName.sampleRoot } }
                Divider()
                Button("Remove Sample", role: .destructive) { sampler.removeSample() }
            } label: {
                HStack(spacing: 6) {
                    Text(p.sampleFile == nil ? "Drop or load a sample" : p.sampleName)
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.Face.accent).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.Face.textSecondary)
                }
                .frame(maxWidth: 320, minHeight: 30)
                .contentShape(Rectangle())
            }
            Spacer(minLength: 8)
            QSMenuKey(caption: "", value: p.snapZeroCrossing ? "Snap: Zero Crossing" : "Snap: Off", width: 150) {
                Button { sampler.update { $0.snapZeroCrossing = true } } label: {
                    if p.snapZeroCrossing { MenuCheckedLabel("Zero Crossing") } else { Text("Zero Crossing") }
                }
                Button { sampler.update { $0.snapZeroCrossing = false } } label: {
                    if !p.snapZeroCrossing { MenuCheckedLabel("Off") } else { Text("Off") }
                }
            }
        }
    }
}

// MARK: - Waveform with markers

private struct QSWaveform: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance
    @Binding var window: QSWaveWindow
    /// Waveform height zoom (an up / down pinch, ⇧-pinch on a trackpad), shared with Fit.
    @Binding var waveGain: CGFloat
    @State private var dragging: Handle? = nil
    @State private var dropTargeted = false
    /// A drag on empty waveform moves through the sample: the window when it began.
    @State private var panFrom: QSWaveWindow? = nil
    /// The patch when a marker drag began (a pinch that starts mid-drag puts it back).
    @State private var dragStartPatch: QSPatch? = nil
    /// Two fingers are (or were, this touch) on the waveform: one-finger edits stand aside
    /// until every finger is up, and anything the first finger began is put back.
    @State private var touchPinched = false
    @State private var dragActive = false
    /// Trackpad pinch: the last scale, the pointer (the zoom's anchor), who owns the pinch.
    @State private var trackpadScale: CGFloat? = nil
    @State private var pointer = PointerSpot()
    @State private var pinchOwner = PinchOwner()

    enum Handle: Equatable { case start, end, fadeIn, fadeOut, loopStart, loopEnd, slice(Int) }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8).fill(Hardware.Face.glass)
                if let sample = sampler.sample {
                    QSWaveDrawing(sample: sample, window: window, gain: waveGain).allowsHitTesting(false)
                    QSMarkersLayer(patch: sampler.patch, dragging: dragging, window: window).allowsHitTesting(false)
                    QSPlayhead(heads: sampler.playheads, triggers: sampler.triggers, window: window).allowsHitTesting(false)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "waveform").font(.system(size: 28, weight: .light)).foregroundStyle(Hardware.Face.textSecondary)
                        Text(sampler.patch.mode == .recorder ? "Press Record to sample the input" : "Drag a sound here from the Library, or Load Sample…")
                            .font(.system(size: 12)).foregroundStyle(Hardware.Face.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
                }
                if let status = sampler.status {
                    Text(status).font(.system(size: 11, weight: .semibold)).foregroundStyle(Hardware.amber)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .bottomLeading)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(dropTargeted ? Hardware.Face.accent : Color.clear, lineWidth: 2).allowsHitTesting(false))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { g in guard pressGate.admit(g.startLocation) else { return }; drag(g, size: size) }
                .onEnded { pressStep in
                    guard pressGate.end(pressStep.startLocation) else { return }
                    if let h = dragging { report(h) }
                    dragging = nil
                    dragStartPatch = nil
                    panFrom = nil
                    dragActive = false
                    touchPinched = false
                    sampler.endGesture()
                })
            // Two fingers, exactly as in the Tracks area and the editors (Editors/TwoFingerGestures.swift):
            // a sideways pinch zooms in time around the fingers, an up / down pinch zooms the
            // waveform's height, a two-finger sideways scroll moves through the sample; trackpad
            // scroll moves, ⌥-scroll zooms, a trackpad pinch zooms around the pointer.
            .overlay(RollGestures(onPinch: { scale, horizontal, anchor in
                zoom(scale, horizontal: horizontal, at: anchor, width: size.width)
            }, onPan: { dx, _ in
                guard dx != 0, size.width > 0 else { return }
                window.pan(byViewFraction: -Double(dx / size.width))
            }, onTwoFingers: { on in twoFingers(on) }, pinchOwner: pinchOwner))
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { value in
                        let last = trackpadScale ?? 1
                        trackpadScale = value
                        guard !touchPinched, pinchOwner.claim(.swiftUI) else { return }
                        let anchor = pointer.at ?? CGPoint(x: size.width / 2, y: size.height / 2)
                        let step = Double(value / max(last, 0.0001))
                        zoom(step, horizontal: true, at: anchor, width: size.width)
                    }
                    .onEnded { _ in trackpadScale = nil; pinchOwner.release(.swiftUI) })
            .onContinuousHover { pointer.follow($0) }
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { e in addSlice(at: e.location.x, width: size.width) })
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).sequenced(before: DragGesture(minimumDistance: 0))
                .onEnded { value in
                    if case .second(true, let d?) = value { removeSlice(near: d.location.x, width: size.width) }
                })
            .onDrop(of: DragPayload.types, isTargeted: $dropTargeted) { providers in
                DragPayload.load(from: providers) { payload in
                    guard payload.kind == .sample, let url = payload.fileURL else { return }
                    _ = payload.withScope { sampler.importAndLoad(url, scope: payload.scopeBookmark) }
                }
            }
        }
    }

    private func x(_ f: Double, _ w: CGFloat) -> CGFloat { window.x(f, width: w) }
    private func fraction(_ x: CGFloat, _ w: CGFloat) -> Double { min(max(window.fraction(x, width: w), 0), 1) }

    private func twoFingers(_ on: Bool) {
        if on {
            touchPinched = true
            // Two fingers: whatever the first finger began is taken back.
            if dragging != nil, let old = dragStartPatch { sampler.update { $0 = old } }
            dragging = nil
            dragStartPatch = nil
            panFrom = nil
        } else if !dragActive {
            touchPinched = false
        }
    }

    /// Zoom time around `at` (the sample under it stays under it), or the waveform's height.
    private func zoom(_ scale: Double, horizontal: Bool, at: CGPoint, width: CGFloat) {
        guard scale.isFinite, scale > 0 else { return }
        if horizontal {
            guard width > 0 else { return }
            window.zoom(by: scale, around: Double(at.x / width), frames: sampler.sample?.frames ?? 0)
        } else {
            waveGain = QSWaveWindow.clampedGain(waveGain * CGFloat(scale))
        }
    }

    /// The handle nearest the finger (within reach), picked when a drag starts.
    private func pick(_ p: CGPoint, size: CGSize) -> Handle? {
        let pt = sampler.patch
        let w = size.width
        let region = pt.end - pt.start
        var candidates: [(Handle, CGFloat)] = []
        if p.y < 30 {
            candidates.append((.fadeIn, abs(p.x - x(pt.start + pt.fadeIn * region, w))))
            candidates.append((.fadeOut, abs(p.x - x(pt.end - pt.fadeOut * region, w))))
        }
        if pt.mode == .slice {
            for (i, s) in pt.slices.enumerated() where s > pt.start + 1e-6 {
                candidates.append((.slice(i), abs(p.x - x(s, w))))
            }
        }
        if pt.loop != .off && (pt.mode == .classic || pt.mode == .recorder) && p.y > size.height - 34 {
            candidates.append((.loopStart, abs(p.x - x(pt.loopStart, w))))
            candidates.append((.loopEnd, abs(p.x - x(pt.loopEnd, w))))
        }
        candidates.append((.start, abs(p.x - x(pt.start, w))))
        candidates.append((.end, abs(p.x - x(pt.end, w))))
        guard let best = candidates.min(by: { $0.1 < $1.1 }), best.1 < 28 else { return nil }
        return best.0
    }

    private func drag(_ g: DragGesture.Value, size: CGSize) {
        dragActive = true
        guard sampler.sample != nil, size.width > 0, !touchPinched else { return }
        if dragging == nil && panFrom == nil {
            dragging = pick(g.startLocation, size: size)
            if dragging != nil {
                dragStartPatch = sampler.patch
                sampler.beginGesture()     // the whole drag is one undo step
            } else if window.isZoomed {
                panFrom = window
            }
        }
        if let from = panFrom {
            var w = from
            w.pan(byViewFraction: -Double(g.translation.width / size.width))
            window = w
            return
        }
        guard let h = dragging else { return }
        let f = fraction(g.location.x, size.width)
        sampler.update { p in
            let region = max(p.end - p.start, 0.0005)
            switch h {
            case .start: p.start = min(sampler.snapped(f), p.end - 0.0005)
            case .end: p.end = max(sampler.snapped(f), p.start + 0.0005)
            case .fadeIn: p.fadeIn = min(max((f - p.start) / region, 0), 1 - p.fadeOut)
            case .fadeOut: p.fadeOut = min(max((p.end - f) / region, 0), 1 - p.fadeIn)
            case .loopStart: p.loopStart = min(sampler.snapped(f), p.loopEnd - 0.0005)
            case .loopEnd: p.loopEnd = max(sampler.snapped(f), p.loopStart + 0.0005)
            case .slice(let i):
                guard p.slices.indices.contains(i) else { return }
                let lo = i > 0 ? p.slices[i - 1] + 0.0005 : p.start
                let hi = i + 1 < p.slices.count ? p.slices[i + 1] - 0.0005 : p.end
                p.slices[i] = min(max(sampler.snapped(f), lo), hi)
            }
        }
    }

    private func report(_ h: Handle) {
        let p = sampler.patch
        let seconds = Double(sampler.sample?.frames ?? 0) / max(sampler.currentSampleRate, 1)
        func at(_ f: Double) -> String { QSFormat.time(f * seconds) }
        switch h {
        case .start: sampler.parameterReadout?("SAMPLE START", at(p.start))
        case .end: sampler.parameterReadout?("SAMPLE END", at(p.end))
        case .fadeIn: sampler.parameterReadout?("FADE IN", at(p.fadeIn * (p.end - p.start)))
        case .fadeOut: sampler.parameterReadout?("FADE OUT", at(p.fadeOut * (p.end - p.start)))
        case .loopStart: sampler.parameterReadout?("LOOP START", at(p.loopStart))
        case .loopEnd: sampler.parameterReadout?("LOOP END", at(p.loopEnd))
        case .slice(let i): sampler.parameterReadout?("SLICE \(i + 1)", p.slices.indices.contains(i) ? at(p.slices[i]) : "")
        }
    }

    private func addSlice(at px: CGFloat, width: CGFloat) {
        guard sampler.patch.mode == .slice, sampler.sample != nil, width > 0 else { return }
        let f = sampler.snapped(fraction(px, width))
        guard f > sampler.patch.start, f < sampler.patch.end, sampler.patch.slices.count < QSPatch.maxSlices else { return }
        sampler.update("Slices", { "\($0.sliceStarts.count)" }) { p in
            if !p.slices.contains(where: { abs($0 - f) < 0.001 }) { p.slices.append(f); p.slices.sort() }
        }
    }

    private func removeSlice(near px: CGFloat, width: CGFloat) {
        let p = sampler.patch
        guard p.mode == .slice, width > 0 else { return }
        guard let i = p.slices.indices.filter({ p.slices[$0] > p.start + 1e-6 })
                .min(by: { abs(x(p.slices[$0], width) - px) < abs(x(p.slices[$1], width) - px) }),
              abs(x(p.slices[i], width) - px) < 24 else { return }
        sampler.update("Slices", { "\($0.sliceStarts.count)" }) { $0.slices.remove(at: i) }
    }
}

/// The sample's waveform over the shown window, drawn like an audio clip's (one min / max /
/// RMS column per device pixel from the peak cache, single samples and dots when zoomed in).
private struct QSWaveDrawing: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.displayScale) private var displayScale
    let sample: ClipBuffer
    let window: QSWaveWindow
    var gain: CGFloat = 1

    var body: some View {
        Canvas { ctx, size in
            guard sample.frames > 0, size.width > 0, size.height > 0 else { return }
            let lanes = QSWaveDrawing.lanes(stereo: sample.wave.stereo, height: size.height)
            let px = 1 / max(displayScale, 1)
            for lane in lanes {
                ctx.fill(Path(CGRect(x: 0, y: lane.mid - px / 2, width: size.width, height: px)), with: .color(Hardware.Face.textSecondary.opacity(0.4)))
            }
            WaveformPainter.draw(&ctx, buffer: sample, segments: window.segments(width: Double(size.width), frames: sample.frames),
                                 lanes: lanes, scale: displayScale, color: Hardware.Face.accent, amp: { _ in gain })
        }
    }

    /// A stereo sample whose sides differ gets a left and a right lane (as audio clips do once
    /// tall enough); a mono one, one lane. Room is kept at the top for the fade handles.
    static func lanes(stereo: Bool, height: CGFloat) -> [WaveLane] {
        let top: CGFloat = 16, bottom: CGFloat = 4
        let h = max(height - top - bottom, 2)
        if stereo && h >= RegionWaveformView.splitHeight {
            let lane = h / 2
            return [WaveLane(channel: 0, mid: top + lane / 2, half: lane / 2 - 1),
                    WaveLane(channel: 1, mid: top + lane * 1.5, half: lane / 2 - 1)]
        }
        return [WaveLane(channel: -1, mid: top + h / 2, half: h / 2 - 1)]
    }
}

/// Start / end (dimming outside), fade ramps, the loop band and slice lines.
private struct QSMarkersLayer: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let patch: QSPatch
    let dragging: QSWaveform.Handle?
    let window: QSWaveWindow

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let p = patch
            let sx = window.x(p.start, width: w), ex = window.x(p.end, width: w)
            let shade = GraphicsContext.Shading.color(Color.black.opacity(0.55))
            if sx > 0 { ctx.fill(Path(CGRect(x: 0, y: 0, width: min(sx, w), height: h)), with: shade) }
            if ex < w { ctx.fill(Path(CGRect(x: max(ex, 0), y: 0, width: w - max(ex, 0), height: h)), with: shade) }
            // Loop band along the bottom.
            if p.loop != .off && (p.mode == .classic || p.mode == .recorder) {
                let lx = window.x(p.loopStart, width: w), rx = window.x(p.loopEnd, width: w)
                ctx.fill(Path(CGRect(x: lx, y: h - 14, width: max(rx - lx, 1), height: 14)), with: .color(Hardware.amber.opacity(0.35)))
                for x in [lx, rx] {
                    ctx.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: h)), with: .color(Hardware.amber.opacity(0.9)))
                }
                ctx.draw(Text(p.loop == .alternate ? "LOOP ⇄" : "LOOP →").font(.system(size: 9, weight: .bold)).foregroundColor(Hardware.amber),
                         at: CGPoint(x: (lx + rx) / 2, y: h - 7))
            }
            // Fade ramps from the top corners.
            let region = ex - sx
            let fi = sx + CGFloat(p.fadeIn) * region, fo = ex - CGFloat(p.fadeOut) * region
            var ramp = Path()
            ramp.move(to: CGPoint(x: sx, y: h)); ramp.addLine(to: CGPoint(x: fi, y: 0))
            ramp.move(to: CGPoint(x: fo, y: 0)); ramp.addLine(to: CGPoint(x: ex, y: h))
            ctx.stroke(ramp, with: .color(Hardware.Face.textPrimary.opacity(0.7)), lineWidth: 1)
            for (x, lit) in [(fi, dragging == .fadeIn), (fo, dragging == .fadeOut)] {
                ctx.fill(Path(CGRect(x: x - 7, y: 0, width: 14, height: 14)), with: .color(lit ? Hardware.Face.accent : Hardware.Face.textPrimary.opacity(0.85)))
            }
            // Slices.
            if p.mode == .slice {
                let starts = p.sliceStarts
                for (i, s) in starts.enumerated() {
                    let x = window.x(s, width: w)
                    ctx.fill(Path(CGRect(x: x - 0.75, y: 0, width: 1.5, height: h)), with: .color(Hardware.Face.textPrimary.opacity(0.85)))
                    ctx.draw(Text("\(i + 1)").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(Hardware.Face.textPrimary),
                             at: CGPoint(x: x + 8, y: 22))
                }
            }
            // Start / end markers with their handles.
            for (x, lit, label) in [(sx, dragging == .start, "S"), (ex, dragging == .end, "E")] {
                ctx.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: h)), with: .color(lit ? Hardware.Face.accent : Hardware.Face.textPrimary))
                let tab = CGRect(x: label == "S" ? x : x - 18, y: h / 2 - 12, width: 18, height: 24)
                ctx.fill(Path(roundedRect: tab, cornerRadius: 3), with: .color(lit ? Hardware.Face.accent : Hardware.Face.textPrimary))
                ctx.draw(Text(label).font(.system(size: 10, weight: .heavy)).foregroundColor(Hardware.Face.glass), at: CGPoint(x: tab.midX, y: tab.midY))
            }
        }
    }
}

/// One playhead per sounding voice, read from the engine each frame (only this layer redraws
/// while notes play). Each line follows its voice's own speed (pitch, Follow Tempo, reverse),
/// runs on smoothly between audio blocks, stops at the sample's end and fades with the release.
/// The newest voice is the brightest and has a small flag at the top.
///
/// Every note also flashes: the stretch it plays lights up and a bright mark stands where it
/// began, both fading out over `flashSeconds`, stronger the harder the note was struck. The
/// flash comes from the engine's record of each note (`QSTriggers`), so a hit too short for
/// its playhead to be seen still shows. While resting the layer looks for a new note 30 times
/// a second, so a flash starts within a frame or two of the sound.
private struct QSPlayhead: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let heads: QSPlayheads
    let triggers: QSTriggers
    let window: QSWaveWindow

    /// Heads older than this (no block rendered since) are not drawn.
    static let stale = 0.25
    /// How long a note's flash lasts.
    static let flashSeconds = 0.35

    var body: some View {
        RestingTimeline(minimumInterval: 1.0 / 60, wakeEvery: 1.0 / 30, moving: { moving() }) { _ in
            Canvas { ctx, size in
                guard size.width > 0 else { return }
                let now = QSPlayheads.now()
                drawFlashes(&ctx, size: size, now: now)
                drawHeads(&ctx, size: size, now: now)
            }
        }
    }

    private func moving() -> Bool {
        let now = QSPlayheads.now()
        return (heads.count > 0 && now - heads.stamp < QSPlayhead.stale) || now - triggers.latest < QSPlayhead.flashSeconds
    }

    /// The notes just struck, oldest underneath.
    private func drawFlashes(_ ctx: inout GraphicsContext, size: CGSize, now: Double) {
        let hits = triggers.recent(within: QSPlayhead.flashSeconds, now: now)
        for hit in hits.reversed() {
            let glow = QSTriggers.flash(age: now - hit.stamp, seconds: QSPlayhead.flashSeconds, velocity: hit.velocity)
            guard glow > 0.01 else { continue }
            let x0 = max(window.x(hit.lo, width: size.width), 0)
            let x1 = min(window.x(hit.hi, width: size.width), size.width)
            if x1 > x0 {
                ctx.fill(Path(CGRect(x: x0, y: 0, width: x1 - x0, height: size.height)), with: .color(Hardware.amber.opacity(0.22 * glow)))
            }
            let xs = window.x(hit.start, width: size.width)
            guard xs >= -4, xs <= size.width + 4 else { continue }
            ctx.fill(Path(CGRect(x: xs - 2, y: 0, width: 4, height: size.height)), with: .color(Hardware.amber.opacity(0.85 * glow)))
        }
    }

    private func drawHeads(_ ctx: inout GraphicsContext, size: CGSize, now: Double) {
        let dt = now - heads.stamp
        guard dt < QSPlayhead.stale else { return }
        let live = heads.read()
        guard !live.isEmpty else { return }
        let limit = heads.blockSeconds * 2
        for (i, head) in live.enumerated().reversed() {
            let f = head.at(dt, limit: limit)
            let x = window.x(f, width: size.width)
            guard x >= -2, x <= size.width + 2 else { continue }
            let alpha = (i == 0 ? 1 : 0.6) * max(0.15, min(head.brightness, 1))
            let color = Hardware.amber.opacity(alpha)
            ctx.fill(Path(CGRect(x: x - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(color))
            if i == 0 {
                var flag = Path()
                flag.move(to: CGPoint(x: x - 5, y: 0)); flag.addLine(to: CGPoint(x: x + 5, y: 0)); flag.addLine(to: CGPoint(x: x, y: 7))
                flag.closeSubpath()
                ctx.fill(flag, with: .color(color))
            }
        }
    }
}

/// The whole sample under the waveform, with the shown part framed: drag or tap to move the
/// frame, − / + zoom around the middle (or a playhead when one is in view), Fit shows it all.
private struct QSZoomBar: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.displayScale) private var displayScale
    @ObservedObject var sampler: QuickSamplerInstance
    @Binding var window: QSWaveWindow
    @Binding var waveGain: CGFloat
    @State private var grab: Double? = nil

    var body: some View {
        HStack(spacing: 4) {
            zoomKey("minus.magnifyingglass", "Zoom Out") { zoom(0.5) }
            zoomKey("plus.magnifyingglass", "Zoom In") { zoom(2) }
            GeometryReader { geo in
                let w = geo.size.width
                Canvas { ctx, size in
                    ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4), with: .color(Hardware.Face.glass))
                    if let sample = sampler.sample, sample.frames > 0 {
                        let lane = WaveLane(channel: -1, mid: size.height / 2, half: size.height / 2 - 3)
                        WaveformPainter.draw(&ctx, buffer: sample, segments: QSWaveWindow().segments(width: Double(size.width), frames: sample.frames),
                                             lanes: [lane], scale: displayScale, color: Hardware.Face.textSecondary)
                        let box = CGRect(x: CGFloat(window.lo) * size.width, y: 1,
                                         width: max(CGFloat(window.span) * size.width, 3), height: size.height - 2)
                        ctx.fill(Path(roundedRect: box, cornerRadius: 3), with: .color(Hardware.Face.accent.opacity(0.22)))
                        ctx.stroke(Path(roundedRect: box, cornerRadius: 3), with: .color(Hardware.Face.accent), lineWidth: 1.5)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard pressGate.admit(g.startLocation) else { return }
                        guard w > 0, sampler.sample != nil else { return }
                        let f = Double(g.location.x / w)
                        if grab == nil {
                            let start = Double(g.startLocation.x / w)
                            // On the frame: keep where it was grabbed. Off it: centre it there.
                            grab = start >= window.lo && start <= window.hi ? start - window.lo : window.span / 2
                        }
                        window.move(lo: f - (grab ?? 0))
                    }
                    .onEnded { pressStep in guard pressGate.end(pressStep.startLocation) else { return }; grab = nil })
            }
            Text(String(format: "×%.0f", 1 / window.span) + (waveGain > 1.05 ? String(format: " ↕%.1f", waveGain) : ""))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(Hardware.Face.textSecondary)
                .lineLimit(1)
                .frame(width: 84)
            QSKey(title: "Fit", on: false) { window = QSWaveWindow(); waveGain = 1 }
        }
    }

    private func zoomKey(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Hardware.Face.textPrimary)
                .frame(width: 32, height: 28)
                .background(RoundedRectangle(cornerRadius: 5).fill(Hardware.Face.control))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Zoom keys anchor at the newest playhead when it is in view, else the middle.
    private func zoom(_ scale: Double) {
        let frames = sampler.sample?.frames ?? 0
        var anchor = 0.5
        if let head = sampler.playheads.read().first, QSPlayheads.now() - sampler.playheads.stamp < QSPlayhead.stale,
           head.fraction >= window.lo, head.fraction <= window.hi {
            anchor = (head.fraction - window.lo) / window.span
        }
        window.zoom(by: scale, around: anchor, frames: frames)
    }
}

/// Which part of the sample the Quick Sampler's waveform shows, as fractions of the sample
/// (0 … 1). Pure, checked by the self-test.
struct QSWaveWindow: Equatable {
    var lo = 0.0
    var hi = 1.0

    var span: Double { hi - lo }
    var isZoomed: Bool { span < 0.999_999 }

    /// Closest zoom: this many samples across the waveform (each one a dot, a few points apart).
    static let fewestFrames = 24.0

    /// The waveform's height zoom stays between 1× and 16×.
    static func clampedGain(_ g: CGFloat) -> CGFloat { g.isFinite ? min(max(g, 1), 16) : 1 }

    @inline(__always) func x(_ f: Double, width: CGFloat) -> CGFloat { CGFloat((f - lo) / max(span, 1e-12)) * width }
    @inline(__always) func fraction(_ x: CGFloat, width: CGFloat) -> Double { lo + Double(x / max(width, 1e-9)) * span }

    /// Zoom by `scale` (> 1 in) keeping the point `around` (0 … 1 across the view) where it is.
    mutating func zoom(by scale: Double, around: Double, frames: Int) {
        guard scale.isFinite, scale > 0 else { return }
        let minSpan = frames > 0 ? min(1, QSWaveWindow.fewestFrames / Double(frames)) : 1
        let a = min(max(around, 0), 1)
        let pivot = lo + a * span
        let newSpan = min(max(span / scale, minSpan), 1)
        move(lo: pivot - a * newSpan, span: newSpan)
    }

    /// Slide by part of the view (1 = a whole view to the right).
    mutating func pan(byViewFraction d: Double) { move(lo: lo + d * span) }

    /// Put the window's left edge at `lo` (kept inside the sample).
    mutating func move(lo newLo: Double, span newSpan: Double? = nil) {
        let s = min(max(newSpan ?? span, 1e-9), 1)
        let l = min(max(newLo, 0), 1 - s)
        lo = l; hi = l + s
    }

    /// The painter's segment for a view `width` points wide over a sample of `frames`.
    func segments(width: Double, frames: Int) -> [WaveSegment] {
        guard width > 0, frames > 0, span > 0 else { return [] }
        let n = Double(frames)
        return [WaveSegment(x0: 0, x1: width, frame0: lo * n, framesPerPoint: span * n / width)]
    }
}

// MARK: - The row under the waveform (depends on the mode)

private struct QSRegionRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance

    var body: some View {
        let p = sampler.patch
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .bottom, spacing: 14) {
                switch p.mode {
                case .slice: sliceControls(p)
                case .recorder: recorderControls(p)
                case .classic, .oneShot: EmptyView()
                }
                if p.mode != .slice {
                    QSStepper(caption: "Root Key", value: NoteName.of(p.rootKey),
                              minus: { sampler.update("Root Key", { NoteName.of($0.rootKey) }) { $0.rootKey -= 1 } },
                              plus: { sampler.update("Root Key", { NoteName.of($0.rootKey) }) { $0.rootKey += 1 } })
                    QSKnob(label: "Tune", value: p.rootCents, range: -50...50, defaultValue: 0, bipolar: true, diameter: 28,
                           format: QSFormat.cents) { v in sampler.update("Root Tune", { QSFormat.cents($0.rootCents) }) { $0.rootCents = v } }
                }
                VStack(spacing: 3) {
                    Text("PLAYBACK").font(.system(size: 8, weight: .bold)).kerning(0.8).foregroundStyle(Hardware.Face.textSecondary)
                    HStack(spacing: 2) {
                        QSKey(title: "Forward", on: !p.reverse) { sampler.update("Playback", { $0.reverse ? "Reverse" : "Forward" }) { $0.reverse = false } }
                        QSKey(title: "Reverse", on: p.reverse) { sampler.update("Playback", { $0.reverse ? "Reverse" : "Forward" }) { $0.reverse = true } }
                    }
                }
                if p.mode == .classic || p.mode == .recorder {
                    QSMenuKey(caption: "Loop", value: p.loop.title) {
                        ForEach(QSLoopMode.allCases, id: \.rawValue) { m in
                            Button { sampler.update("Loop", { $0.loop.title }) { $0.loop = m; if $0.loop != .off && $0.loopEnd - $0.loopStart >= 0.999 { $0.loopStart = $0.start; $0.loopEnd = $0.end } } } label: {
                                if p.loop == m { MenuCheckedLabel(m.title) } else { Text(m.title) }
                            }
                        }
                    }
                    if p.loop != .off {
                        QSKnob(label: "X-Fade", value: p.loopCrossfade, range: 0...0.5, defaultValue: 0, diameter: 28,
                               format: QSFormat.percent) { v in sampler.update("Loop Crossfade", { QSFormat.percent($0.loopCrossfade) }) { $0.loopCrossfade = v } }
                    }
                }
                QSKey(title: "Follow Tempo", on: p.followTempo) {
                    sampler.update("Follow Tempo", { $0.followTempo ? "ON" : "OFF" }) { $0.followTempo.toggle() }
                }
                // A knob, not −/+ keys (no tempo buttons).
                QSKnob(label: "Sample BPM", value: p.originalTempo > 0 ? p.originalTempo : 120, range: 40...300, defaultValue: 120, diameter: 28,
                       format: { p.originalTempo > 0 ? String(format: "%.1f", $0) : "–" }) { v in
                    sampler.update("Sample Tempo", { QSFormat.bpm($0.originalTempo) }) { $0.originalTempo = (v * 10).rounded() / 10 }
                }
                QSMenuKey(caption: "Speed", value: QSSpeed.names[p.speed] + "×", width: 64) {
                    ForEach(QSSpeed.names.indices, id: \.self) { i in
                        Button { sampler.update("Speed", { QSSpeed.names[$0.speed] + "×" }) { $0.speed = i } } label: {
                            if p.speed == i { MenuCheckedLabel(QSSpeed.names[i] + "×") } else { Text(QSSpeed.names[i] + "×") }
                        }
                    }
                }
                .opacity(p.followTempo ? 1 : 0.45)
            }
            .padding(.horizontal, 2)
        }
    }

    @ViewBuilder private func sliceControls(_ p: QSPatch) -> some View {
        QSMenuKey(caption: "Slice Mode", value: p.sliceMode.title) {
            ForEach(QSSliceMode.allCases, id: \.rawValue) { m in
                Button { sampler.update("Slice Mode", { $0.sliceMode.title }) { $0.sliceMode = m } } label: {
                    if p.sliceMode == m { MenuCheckedLabel(m.title) } else { Text(m.title) }
                }
            }
        }
        switch p.sliceMode {
        case .transient:
            QSKnob(label: "Sensitivity", value: p.sliceSensitivity, range: 0...100, defaultValue: 50, diameter: 28,
                   format: { String(format: "%.0f", $0) }) { v in sampler.update("Sensitivity", { String(format: "%.0f · %d slices", $0.sliceSensitivity, $0.sliceStarts.count) }) { $0.sliceSensitivity = v } }
        case .beat:
            QSMenuKey(caption: "Division", value: QSDivision.names[p.sliceDivision], width: 70) {
                ForEach(QSDivision.names.indices, id: \.self) { i in
                    Button { sampler.update("Division", { QSDivision.names[$0.sliceDivision] }) { $0.sliceDivision = i } } label: {
                        if p.sliceDivision == i { MenuCheckedLabel(QSDivision.names[i]) } else { Text(QSDivision.names[i]) }
                    }
                }
            }
        case .equal:
            QSStepper(caption: "Slices", value: "\(p.sliceCount)",
                      minus: { sampler.update("Slices", { "\($0.sliceCount)" }) { $0.sliceCount -= 1 } },
                      plus: { sampler.update("Slices", { "\($0.sliceCount)" }) { $0.sliceCount += 1 } })
        }
        QSStepper(caption: "Start Key", value: NoteName.of(p.sliceStartKey),
                  minus: { sampler.update("Start Key", { NoteName.of($0.sliceStartKey) }) { $0.sliceStartKey -= 1 } },
                  plus: { sampler.update("Start Key", { NoteName.of($0.sliceStartKey) }) { $0.sliceStartKey += 1 } })
        QSKey(title: "Gate", on: p.sliceGate) { sampler.update("Gate", { $0.sliceGate ? "ON" : "OFF" }) { $0.sliceGate.toggle() } }
        QSKey(title: "Re-slice", on: false) { sampler.resliceNow() }
    }

    @ViewBuilder private func recorderControls(_ p: QSPatch) -> some View {
        Button { sampler.toggleRecording() } label: {
            HStack(spacing: 6) {
                Image(systemName: sampler.recording ? "stop.fill" : "record.circle").font(.system(size: 15, weight: .bold))
                Text(sampler.recording ? (sampler.waitingForSignal ? "Waiting…" : String(format: "%.1f s", sampler.recordedSeconds)) : "Record")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
            }
            .foregroundStyle(sampler.recording ? Color.white : Hardware.ledRed)
            .padding(.horizontal, 12).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 6).fill(sampler.recording ? Hardware.ledRed : Hardware.Face.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        QSKey(title: "Arm", on: sampler.armed) { sampler.armed.toggle() }
        QSKnob(label: "Threshold", value: sampler.recordThreshold, range: -60...0, defaultValue: -40, diameter: 28,
               format: QSFormat.db) { v in sampler.recordThreshold = v }
        VStack(spacing: 3) {
            Text("INPUT").font(.system(size: 8, weight: .bold)).kerning(0.8).foregroundStyle(Hardware.Face.textSecondary)
            GeometryReader { g in
                let level = CGFloat(min(max((Gain.decibels(fromLinear: Double(sampler.inputLevel)) + 60) / 60, 0), 1))
                ZStack(alignment: .leading) {
                    Capsule().fill(Hardware.Face.glass)
                    Capsule().fill(level > 0.95 ? Hardware.ledRed : Hardware.ledGreen).frame(width: g.size.width * level)
                }
            }
            .frame(width: 90, height: 8)
            .padding(.vertical, 10)
        }
    }
}

// MARK: - LFO 1 · LFO 2 · Mod Matrix

private struct QSModulationPanel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance
    @Binding var tab: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                ForEach(Array(["LFO 1", "LFO 2", "Mod Matrix"].enumerated()), id: \.offset) { i, title in
                    Button { tab = i } label: {
                        Text(title).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(tab == i ? Hardware.Face.accentInk : Hardware.Face.textPrimary)
                            .padding(.horizontal, 12).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 5).fill(tab == i ? Hardware.Face.accent : Color.clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 7).fill(Hardware.Face.control))
            if tab == 2 {
                QSModMatrix(sampler: sampler)
            } else {
                QSLFOControls(sampler: sampler, path: tab == 0 ? \QSPatch.lfo1 : \QSPatch.lfo2, name: tab == 0 ? "LFO 1" : "LFO 2")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Hardware.Face.strip))
    }
}

private struct QSLFOControls: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance
    let path: WritableKeyPath<QSPatch, QSLFO>
    let name: String

    var body: some View {
        let l = sampler.patch[keyPath: path]
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 12) {
                QSKey(title: l.on ? "On" : "Off", on: l.on, width: 44) { edit("On", { $0.on ? "ON" : "OFF" }) { $0.on.toggle() } }
                if l.sync {
                    QSMenuKey(caption: "Rate", value: QSDivision.names[l.division], width: 70) {
                        ForEach(QSDivision.names.indices, id: \.self) { i in
                            Button { edit("Rate", { QSDivision.names[$0.division] }) { $0.division = i } } label: {
                                if l.division == i { MenuCheckedLabel(QSDivision.names[i]) } else { Text(QSDivision.names[i]) }
                            }
                        }
                    }
                } else {
                    QSKnob(label: "Rate", value: l.rateHz, range: 0.05...40, defaultValue: 2, log: true, format: QSFormat.lfoHz) { v in
                        edit("Rate", { QSFormat.lfoHz($0.rateHz) }) { $0.rateHz = v }
                    }
                }
                QSKey(title: "♪ Sync", on: l.sync) { edit("Sync", { $0.sync ? "ON" : "OFF" }) { $0.sync.toggle() } }
                QSKnob(label: "Fade In", value: l.fadeIn, range: 0...10, defaultValue: 0, format: QSFormat.time) { v in
                    edit("Fade In", { QSFormat.time($0.fadeIn) }) { $0.fadeIn = v }
                }
                QSKnob(label: "Phase", value: l.phase, range: 0...360, defaultValue: 0, format: QSFormat.degrees) { v in
                    edit("Phase", { QSFormat.degrees($0.phase) }) { $0.phase = v }
                }
            }
            HStack(alignment: .bottom, spacing: 12) {
                QSMenuKey(caption: "Waveform", value: l.wave.symbol + " " + l.wave.title, width: 120) {
                    ForEach(QSWave.allCases, id: \.rawValue) { w in
                        Button { edit("Waveform", { $0.wave.title }) { $0.wave = w } } label: {
                            if l.wave == w { MenuCheckedLabel(w.title) } else { Text(w.title) }
                        }
                    }
                }
                QSKey(title: l.poly ? "Poly" : "Mono", on: l.poly) { edit("Voices", { $0.poly ? "POLY" : "MONO" }) { $0.poly.toggle() } }
                QSKey(title: "Key Trigger", on: l.keyTrigger) { edit("Key Trigger", { $0.keyTrigger ? "ON" : "OFF" }) { $0.keyTrigger.toggle() } }
            }
            HStack(alignment: .bottom, spacing: 12) {
                QSKnob(label: "Amount", value: l.amount, range: -1...1, defaultValue: 0, bipolar: true, format: QSFormat.signedPercent) { v in
                    edit("Amount", { QSFormat.signedPercent($0.amount) }) { $0.amount = v }
                }
                QSMenuKey(caption: "Via", value: l.via.title, width: 90) {
                    ForEach(QSVia.allCases, id: \.rawValue) { v in
                        Button { edit("Via", { $0.via.title }) { $0.via = v } } label: {
                            if l.via == v { MenuCheckedLabel(v.title) } else { Text(v.title) }
                        }
                    }
                }
                QSMenuKey(caption: "Target", value: l.target.title, width: 104) {
                    ForEach(QSModTarget.allCases.filter { $0 != .sampleStart }, id: \.rawValue) { t in
                        Button { edit("Target", { $0.target.title }) { $0.target = t } } label: {
                            if l.target == t { MenuCheckedLabel(t.title) } else { Text(t.title) }
                        }
                    }
                }
            }
        }
    }

    private func edit(_ control: String, _ value: @escaping (QSLFO) -> String, _ body: (inout QSLFO) -> Void) {
        let path = self.path
        sampler.update("\(name) \(control)", { value($0[keyPath: path]) }) { body(&$0[keyPath: path]) }
    }
}

private struct QSModMatrix: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance

    var body: some View {
        VStack(spacing: 8) {
            ForEach(0..<QSPatch.modSlots, id: \.self) { i in
                let m = sampler.patch.mods[i]
                HStack(alignment: .bottom, spacing: 10) {
                    Text("\(i + 1)").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(Hardware.Face.textSecondary)
                        .frame(width: 14).padding(.bottom, 8)
                    QSMenuKey(caption: i == 0 ? "Source" : "", value: m.source.title, width: 96) {
                        ForEach(QSModSource.allCases, id: \.rawValue) { s in
                            Button { edit(i, "Source", { $0.source.title }) { $0.source = s } } label: {
                                if m.source == s { MenuCheckedLabel(s.title) } else { Text(s.title) }
                            }
                        }
                    }
                    QSMenuKey(caption: i == 0 ? "Via" : "", value: m.via.title, width: 84) {
                        ForEach(QSVia.allCases, id: \.rawValue) { v in
                            Button { edit(i, "Via", { $0.via.title }) { $0.via = v } } label: {
                                if m.via == v { MenuCheckedLabel(v.title) } else { Text(v.title) }
                            }
                        }
                    }
                    QSMenuKey(caption: i == 0 ? "Target" : "", value: m.target.title, width: 96) {
                        ForEach(QSModTarget.allCases, id: \.rawValue) { t in
                            Button { edit(i, "Target", { $0.target.title }) { $0.target = t } } label: {
                                if m.target == t { MenuCheckedLabel(t.title) } else { Text(t.title) }
                            }
                        }
                    }
                    QSKnob(label: "Amount", value: m.amount, range: -1...1, defaultValue: 0, bipolar: true, diameter: 26,
                           format: QSFormat.signedPercent) { v in edit(i, "Amount", { QSFormat.signedPercent($0.amount) }) { $0.amount = v } }
                }
            }
        }
    }

    private func edit(_ i: Int, _ control: String, _ value: @escaping (QSModSlot) -> String, _ body: (inout QSModSlot) -> Void) {
        sampler.update("Mod \(i + 1) \(control)", { value($0.mods[i]) }) { body(&$0.mods[i]) }
    }
}

// MARK: - Pitch

private struct QSPitchPanel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance

    var body: some View {
        let p = sampler.patch
        QSPanel(title: "Pitch") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .bottom, spacing: 12) {
                    QSKnob(label: "Coarse", value: p.coarse, range: -24...24, defaultValue: 0, bipolar: true, whole: true, format: QSFormat.semis) { v in
                        sampler.update("Coarse", { QSFormat.semis($0.coarse) }) { $0.coarse = v }
                    }
                    QSKnob(label: "Fine", value: p.fine, range: -50...50, defaultValue: 0, bipolar: true, format: QSFormat.cents) { v in
                        sampler.update("Fine", { QSFormat.cents($0.fine) }) { $0.fine = v }
                    }
                    QSKnob(label: "Glide", value: p.glide, range: 0...5, defaultValue: 0, format: QSFormat.time) { v in
                        sampler.update("Glide", { QSFormat.time($0.glide) }) { $0.glide = v }
                    }
                }
                HStack(alignment: .bottom, spacing: 12) {
                    QSKnob(label: "Depth", value: p.pitchEnvDepth, range: -48...48, defaultValue: 0, bipolar: true, format: QSFormat.semis) { v in
                        sampler.update("Pitch Env Depth", { QSFormat.semis($0.pitchEnvDepth) }) { $0.pitchEnvDepth = v }
                    }
                    QSKnob(label: "Time", value: p.pitchEnvTime, range: 0.001...5, defaultValue: 0.1, log: true, format: QSFormat.time) { v in
                        sampler.update("Pitch Env Time", { QSFormat.time($0.pitchEnvTime) }) { $0.pitchEnvTime = v }
                    }
                    QSStepper(caption: "Bend Range", value: "\(Int(p.bendRange))",
                              minus: { sampler.update("Bend Range", { "\(Int($0.bendRange))" }) { $0.bendRange -= 1 } },
                              plus: { sampler.update("Bend Range", { "\(Int($0.bendRange))" }) { $0.bendRange += 1 } })
                    QSKey(title: "Key Tracking", on: p.keyTracking) { sampler.update("Key Tracking", { $0.keyTracking ? "ON" : "OFF" }) { $0.keyTracking.toggle() } }
                }
            }
        }
    }
}

// MARK: - Filter

private struct QSFilterPanel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance

    var body: some View {
        let p = sampler.patch
        QSPanel(title: "Filter", power: p.filterOn, onPower: { sampler.update("Filter", { $0.filterOn ? "ON" : "OFF" }) { $0.filterOn.toggle() } }) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .bottom, spacing: 12) {
                    QSMenuKey(caption: "Type", value: p.filterType.title, width: 110) {
                        ForEach(QSFilterType.allCases, id: \.rawValue) { t in
                            Button { sampler.update("Filter Type", { $0.filterType.title }) { $0.filterType = t } } label: {
                                if p.filterType == t { MenuCheckedLabel(t.title) } else { Text(t.title) }
                            }
                        }
                    }
                    QSKnob(label: "Cutoff", value: p.cutoff, range: 20...20_000, defaultValue: 20_000, log: true, format: QSFormat.hz) { v in
                        sampler.update("Cutoff", { QSFormat.hz($0.cutoff) }) { $0.cutoff = v }
                    }
                    QSKnob(label: "Resonance", value: p.resonance, range: 0...1, defaultValue: 0, format: QSFormat.percent) { v in
                        sampler.update("Resonance", { QSFormat.percent($0.resonance) }) { $0.resonance = v }
                    }
                    QSKnob(label: "Drive", value: p.drive, range: 0...1, defaultValue: 0, format: QSFormat.percent) { v in
                        sampler.update("Drive", { QSFormat.percent($0.drive) }) { $0.drive = v }
                    }
                }
                HStack(alignment: .bottom, spacing: 12) {
                    QSKnob(label: "Key Track", value: p.filterKeyTracking, range: 0...1, defaultValue: 0, format: QSFormat.percent) { v in
                        sampler.update("Filter Key Track", { QSFormat.percent($0.filterKeyTracking) }) { $0.filterKeyTracking = v }
                    }
                    QSKnob(label: "Env Depth", value: p.filterEnvDepth, range: -1...1, defaultValue: 0, bipolar: true, format: QSFormat.signedPercent) { v in
                        sampler.update("Filter Env Depth", { QSFormat.signedPercent($0.filterEnvDepth) }) { $0.filterEnvDepth = v }
                    }
                    QSEnvelopeKnobs(sampler: sampler, path: \QSPatch.filterEnv, name: "Filter Env")
                }
                QSEnvelopeShape(env: p.filterEnv).frame(height: 34)
            }
        }
    }
}

// MARK: - Amp

private struct QSAmpPanel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance

    var body: some View {
        let p = sampler.patch
        QSPanel(title: "Amp") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .bottom, spacing: 12) {
                    QSKnob(label: "Volume", value: p.volume, range: -60...12, defaultValue: 0, format: QSFormat.db) { v in
                        sampler.update("Volume", { QSFormat.db($0.volume) }) { $0.volume = v }
                    }
                    QSKnob(label: "Pan", value: p.pan, range: -1...1, defaultValue: 0, bipolar: true, format: QSFormat.pan) { v in
                        sampler.update("Pan", { QSFormat.pan($0.pan) }) { $0.pan = v }
                    }
                    QSKnob(label: "Velocity", value: p.velocitySensitivity, range: 0...1, defaultValue: QSPatch.defaultVelocity, format: QSFormat.percent) { v in
                        sampler.update("Velocity", { QSFormat.percent($0.velocitySensitivity) }) { $0.velocitySensitivity = v }
                    }
                    QSStepper(caption: "Voices", value: p.voices == 1 ? "Mono" : "\(p.voices)",
                              minus: { sampler.update("Voices", { "\($0.voices)" }) { $0.voices -= 1 } },
                              plus: { sampler.update("Voices", { "\($0.voices)" }) { $0.voices += 1 } })
                }
                HStack(alignment: .bottom, spacing: 12) {
                    QSEnvelopeKnobs(sampler: sampler, path: \QSPatch.ampEnv, name: "Amp Env")
                }
                QSEnvelopeShape(env: p.ampEnv).frame(height: 34)
            }
        }
    }
}

private struct QSEnvelopeKnobs: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance
    let path: WritableKeyPath<QSPatch, QSEnvelope>
    let name: String

    var body: some View {
        let e = sampler.patch[keyPath: path]
        let path = self.path
        QSKnob(label: "Attack", value: max(e.attack, 0.0001), range: 0.0001...10, defaultValue: path == \QSPatch.ampEnv ? 0.0005 : 0.001, log: true, format: QSFormat.time) { v in
            sampler.update("\(name) Attack", { QSFormat.time($0[keyPath: path].attack) }) { $0[keyPath: path].attack = v }
        }
        QSKnob(label: "Decay", value: e.decay, range: 0.001...10, defaultValue: path == \QSPatch.ampEnv ? 0.3 : 0.4, log: true, format: QSFormat.time) { v in
            sampler.update("\(name) Decay", { QSFormat.time($0[keyPath: path].decay) }) { $0[keyPath: path].decay = v }
        }
        QSKnob(label: "Sustain", value: e.sustain, range: 0...1, defaultValue: path == \QSPatch.ampEnv ? 1 : 0, format: QSFormat.percent) { v in
            sampler.update("\(name) Sustain", { QSFormat.percent($0[keyPath: path].sustain) }) { $0[keyPath: path].sustain = v }
        }
        QSKnob(label: "Release", value: e.release, range: 0.001...10, defaultValue: path == \QSPatch.ampEnv ? 0.08 : 0.3, log: true, format: QSFormat.time) { v in
            sampler.update("\(name) Release", { QSFormat.time($0[keyPath: path].release) }) { $0[keyPath: path].release = v }
        }
    }
}

// MARK: - Key map

/// Which keys play what, in words: "C3 plays the sample at its own pitch" / "Slices 1–12 on C3–B3".
private struct QSKeyMap: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance

    var body: some View {
        let p = sampler.patch
        HStack(spacing: 8) {
            Image(systemName: "pianokeys").font(.system(size: 13)).foregroundStyle(Hardware.Face.textSecondary)
            Text(text(p)).font(.system(size: 12)).foregroundStyle(Hardware.Face.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }

    private func text(_ p: QSPatch) -> String {
        guard p.sampleFile != nil else { return "No sample loaded" }
        switch p.mode {
        case .slice:
            let n = p.sliceStarts.count
            return "\(n) slice\(n == 1 ? "" : "s") on \(NoteName.of(p.sliceStartKey))–\(NoteName.of(min(127, p.sliceStartKey + n - 1))), one key each"
        case .oneShot:
            return "\(NoteName.of(p.rootKey)) plays the whole sample at its own pitch; every key plays it through"
        case .classic, .recorder:
            return p.keyTracking
                ? "\(NoteName.of(p.rootKey)) plays the sample at its own pitch; other keys transpose it"
                : "Every key plays the sample at its own pitch (Key Tracking off)"
        }
    }
}
