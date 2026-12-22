// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import CoreTransferable
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Q-Sampler's face (the plug-in window)
//
// Laid out like the Q-Sampler, in the app's flat palette:
//
//   Classic · One Shot · Slice · Recorder        sample name ⌄        Snap  Zero Crossing ⌄
//   ┌ waveform: start / end markers, fade handles (top corners), loop band, slice markers ┐
//   Root Key · Playback Forward / Reverse · Loop · Crossfade · Follow Tempo · Speed
//   (Slice: Mode, Sensitivity / Division / Slices, Start Key, Gate; Recorder: Record, Arm, Threshold)
//   Hot Cues: 16 pads on Z X C V / A S D F / Q W E R / 1 2 3 4, LIVE, Cue Key
//   LFO 1 | LFO 2 | Mod Matrix          Pitch
//   Filter                               Amp
//
// Every knob is a flat ring (KnobArc + KnobTurn). Drag a marker to move it (Snap keeps
// it on a zero crossing); in Slice mode double-tap the waveform to add a slice and
// touch-and-hold a slice marker to remove it (a Hot Cue's flag first, when one is that close;
// a cue's flag drags like a marker). Drop a sound from the Library on the waveform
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
// note runs a thin playhead line through the waveform at its own speed, one per sounding
// voice, newest brightest, fading with its release (UI/QSPlayheadLayer.swift).

struct QuickSamplerFace: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance
    @State private var lowerTab = 0
    @State private var showImporter = false
    @State private var showLinkImporter = false
    /// The part of the sample the waveform shows (zoom), shared with the zoom bar.
    @State private var window = QSWaveWindow()
    @State private var waveGain: CGFloat = 1

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 10) {
                QSHeader(sampler: sampler, showImporter: $showImporter, showLinkImporter: $showLinkImporter)
                VStack(spacing: 4) {
                    QSWaveform(sampler: sampler, window: $window, waveGain: $waveGain)
                        .frame(height: 190)
                    QSZoomBar(sampler: sampler, window: $window, waveGain: $waveGain)
                        .frame(height: 28)
                }
                .onChange(of: sampler.sample.map { ObjectIdentifier($0) }) { _ in window = QSWaveWindow(); waveGain = 1 }
                .onChange(of: window) { sampler.viewSpan = $0.span }       // a pad's arrow nudge follows the zoom
                QSRegionRow(sampler: sampler)
                if sampler.patch.mode == .slice { QSSliceTimePanel(sampler: sampler) }
                QSHotCuePanel(sampler: sampler)
                if sampler.patch.originalTempo > 0 || sampler.patch.detectedKeyLabel != nil {
                    HStack(spacing: 12) {
                        if sampler.patch.originalTempo > 0 { Text(QSFormat.bpm(sampler.patch.originalTempo)) }
                        if let key = sampler.patch.detectedKeyLabel { Text(key) }
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Hardware.Face.textSecondary)
                    .accessibilityLabel("Detected sample tempo and key")
                }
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
        .sheet(isPresented: $showLinkImporter) { QSLinkImport(sampler: sampler) }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
            // Brought down from iCloud off the main thread first (Model/FileLoading.swift).
            if case .success(let urls) = result, let url = urls.first {
                FileLoading.whenLocal([url], bookmark: nil) { ready in if let url = ready.first { sampler.importAndLoad(url) } }
            }
        }
    }
}

// MARK: - Formatting

/// Readouts for the face's controls that automation can't reach. Automatable knobs read their
/// spec (`QSAuto.specs`, laws in `ParameterDisplay`), as Quick Track and automation do.
enum QSFormat {
    static func time(_ s: Double) -> String {
        s < 0.001 ? String(format: "%.2f ms", s * 1000) : s < 1 ? String(format: "%.0f ms", s * 1000) : String(format: "%.2f s", s)
    }
    static func db(_ v: Double) -> String { v <= -60 ? "-inf dB" : String(format: "%+.1f dB", v) }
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
        let n = spec.normalized(value)
        let origin = bipolar ? 0.5 : 0
        let change: (Double) -> Void = { m in
            let v = spec.denormalized(m)
            set(whole ? v.rounded() : v)
        }
        // Flat ring: a thin track, the value arc from its origin and a dot, nothing raised.
        VStack(spacing: 3) {
            Text(label.uppercased()).font(.system(size: 8, weight: .bold)).kerning(0.8)
                .foregroundStyle(Hardware.Face.textSecondary).lineLimit(1)
            ZStack {
                KnobArc(from: 0, to: 1).stroke(Hardware.Face.control, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                KnobArc(from: origin, to: n).stroke(Hardware.Face.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                Circle().fill(Hardware.Face.textPrimary).frame(width: 4, height: 4)
                    .offset(y: -diameter / 2 + 7)
                    .rotationEffect(.degrees(KnobTurn.angle(n)))
            }
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
            .knobTurn(value: n, onBegin: { sampler.beginGesture() }, onChange: change, onEnd: { sampler.endGesture() },
                      onDoubleTap: { change(spec.normalized(defaultValue)) })
            Text(format(value)).font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(Hardware.Face.textPrimary).lineLimit(1)
        }
        .frame(minWidth: 52)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(format(value))
        .accessibilityAdjustableAction { dir in
            let step = whole ? 1 / max(range.upperBound - range.lowerBound, 1) : 0.02
            change(min(max(n + (dir == .increment ? step : -step), 0), 1))
        }
    }
}

extension QSKnob {
    /// A knob over one of Q-Sampler's automatable values: range, curve, default and readout
    /// from its spec (`QSAuto.specs`), the one map Quick Track and automation read too.
    init(_ a: QSAuto, label: String, value: Double, bipolar: Bool = false, whole: Bool = false, diameter: CGFloat = 34,
         set: @escaping (Double) -> Void) {
        let s = a.spec
        self.init(label: label, value: value, range: s.minimum...s.maximum, defaultValue: s.defaultValue, log: s.taper == .logarithmic,
                  bipolar: bipolar, whole: whole, diameter: diameter, format: { s.formatted($0) }, set: set)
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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let power, let onPower {
                    Button(action: onPower) {
                        Image(systemName: "power").font(.system(size: 11, weight: .bold))
                            .foregroundStyle(power ? Hardware.Face.accentInk : Hardware.Face.textSecondary)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(power ? Hardware.Face.accent : Hardware.Face.control))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(title) \(power ? "on" : "off")")
                }
                Text(title).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(power == false ? Hardware.Face.textSecondary : Hardware.Face.textPrimary)
                Spacer(minLength: 0)
            }
            content()
                .opacity(power == false ? 0.45 : 1)
        }
        .padding(8)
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

extension QSHeader {
    /// The key a slice plays from: its typing key when mapped to them, else its note.
    static func sliceKey(_ p: QSPatch, _ i: Int) -> String {
        p.mapToKeys && i < PadKeys.padLetters.count ? PadKeys.padLetters[i] : NoteName.of(p.sliceStartKey + i)
    }
}

private struct QSHeader: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @SessionRef private var session: Session
    @ObservedObject var sampler: QuickSamplerInstance
    @Binding var showImporter: Bool
    @Binding var showLinkImporter: Bool

    var body: some View {
        let p = sampler.patch
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(QSMode.allCases, id: \.rawValue) { m in
                    Button { sampler.update("Mode", { $0.mode.title }) { $0.choose(m) } } label: {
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
                Button("Import Video / Media Link…") { showLinkImporter = true }
                Button("Detect Root Key") { sampler.detectRootKey() }
                Button("Detect Tempo") { sampler.detectTempoNow() }
                Button("Map to \(NoteName.of(NoteName.sampleRoot))") { sampler.update("Root Key", { NoteName.of($0.rootKey) }) { $0.rootKey = NoteName.sampleRoot; $0.rootCents = 0; $0.sliceStartKey = 24 } }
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
            QSVideoLinkField(sampler: sampler)
            // MIDI: drag the slices out as a MIDI file onto a track (or tap: a region on this track).
            if p.mode == .slice, sampler.sample != nil {
                Button { session.slicesToMIDIRegion(sampler) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "pianokeys").font(.system(size: 12, weight: .semibold))
                        Text("MIDI").font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Hardware.Face.textPrimary)
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.Face.control))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onDrag {
                    guard let url = sampler.sliceMIDIFile(songTempo: session.project.tempo) else { return NSItemProvider() }
                    return DragPayload(kind: .midiFile, fileURL: url).itemProvider
                }
                .accessibilityLabel("Slices to MIDI: tap for a region on this track, drag to place it")
            }
            QSMenuKey(caption: "", value: p.snapZeroCrossing ? "Snap: Zero Crossing" : "Snap: Off", width: 150) {
                Button { sampler.update { $0.snapZeroCrossing = true } } label: {
                    if p.snapZeroCrossing { MenuCheckedLabel("Zero Crossing") } else { Text("Zero Crossing") }
                }
                Button { sampler.update { $0.snapZeroCrossing = false } } label: {
                    if !p.snapZeroCrossing { MenuCheckedLabel("Off") } else { Text("Off") }
                }
            }
            Menu {
                Menu("Functions") {
                    Button("Retune") { sampler.detectRootKey() }
                    Button("Initialize Synth Parameters") { sampler.resetSynthesis() }
                    Button("Re-Analyze Transients and Tempo") {
                        sampler.reanalyze()
                    }
                    Button("Clear Slice Markers") { sampler.update("Clear Slices") { $0.sliceMode = .manual; $0.slices = [] } }
                    Button("Slices to MIDI Region") { session.slicesToMIDIRegion(sampler) }
                        .disabled(p.mode != .slice || sampler.sample == nil)
                    Button("Import Video / Media Link…") { showLinkImporter = true }
                }
                // REVERSE SLICE: each slice by its key, ticked when it plays backwards.
                if p.mode == .slice, sampler.sample != nil {
                    Menu("Reverse Slice") {
                        ForEach(Array(p.sliceStarts.enumerated()), id: \.offset) { i, start in
                            let title = "\(QSHeader.sliceKey(p, i)) · Slice \(i + 1)"
                            Button { sampler.update("Reverse Slice") { $0.toggleSliceReverse(start) } } label: {
                                if p.sliceReversed(start) { MenuCheckedLabel(title) } else { Text(title) }
                            }
                        }
                    }
                }
                Menu("Optimize") {
                    Button("Normalize (Sample Gain to −1 dB)") { sampler.optimizeSampleGain() }.disabled(sampler.sample == nil)
                    Button("Trim Silence") { sampler.trimSilence() }.disabled(sampler.sample == nil)
                }
                Menu("Loop Crossfade") {
                    Button { sampler.update { $0.equalPowerCrossfade = false } } label: {
                        if !p.equalPowerCrossfade { MenuCheckedLabel("Linear Crossfade") } else { Text("Linear Crossfade") }
                    }
                    Button { sampler.update { $0.equalPowerCrossfade = true } } label: {
                        if p.equalPowerCrossfade { MenuCheckedLabel("Equal Power Crossfade") } else { Text("Equal Power Crossfade") }
                    }
                }
                Menu("Display") {
                    ForEach(QSDisplayUnits.allCases, id: \.rawValue) { units in
                        Button { sampler.update { $0.displayUnits = units } } label: {
                            if p.displayUnits == units { MenuCheckedLabel(units.title) } else { Text(units.title) }
                        }
                    }
                    Divider()
                    Button { sampler.update { $0.displayStereo = false } } label: {
                        if !p.displayStereo { MenuCheckedLabel("Mono Sum") } else { Text("Mono Sum") }
                    }
                    Button { sampler.update { $0.displayStereo = true } } label: {
                        if p.displayStereo { MenuCheckedLabel("Stereo Channels") } else { Text("Stereo Channels") }
                    }
                }
                Menu("MIDI") {
                    Button { sampler.update("Map to Keys") { $0.mapToKeys.toggle() } } label: {
                        if p.mapToKeys { MenuCheckedLabel("Map to Keys") } else { Text("Map to Keys") }
                    }.disabled(p.mode != .slice)
                    Button("Map from C1") { sampler.update("Start Key") { $0.sliceStartKey = 24 } }
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Hardware.Face.textPrimary)
                    .frame(width: 34, height: 30).background(RoundedRectangle(cornerRadius: 5).fill(Hardware.Face.control))
            }
            .accessibilityLabel("Q-Sampler options")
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

    enum Handle: Equatable { case start, end, fadeIn, fadeOut, loopStart, loopEnd, slice(Int), cue(Int), cueEnd(Int) }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8).fill(Hardware.Face.glass)
                if let sample = sampler.sample {
                    QSWaveDrawing(sample: sample, window: window, gain: waveGain, sampleRate: sampler.currentSampleRate, stereo: sampler.patch.displayStereo, units: sampler.patch.displayUnits, tempo: sampler.patch.originalTempo).allowsHitTesting(false)
                    QSMarkersLayer(patch: sampler.patch, selected: sampler.selectedPad, dragging: dragging, window: window).allowsHitTesting(false)
                    QSPlayheadLayer(heads: sampler.playheads, window: window, color: Hardware.Face.textPrimary).allowsHitTesting(false)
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
        // Hot Cue flags hang along the bottom; a press low on the waveform picks them first. The
        // picked pad shows (and drags) only its own start and end.
        let flagTop = QSMarkersLayer.cueFlagTop(height: size.height, patch: pt)
        if pt.hotCuesOn && p.y > flagTop - 4 && p.y < flagTop + QSMarkersLayer.cueFlagHeight + 4 {
            for i in QSMarkersLayer.shownPads(pt, selected: sampler.selectedPad) {
                candidates.append((.cue(i), abs(p.x - x(pt.hotCues[i], w)) - 0.5))
                if i == sampler.selectedPad, let e = QSHotCues.end(of: pt, pad: i) {
                    candidates.append((.cueEnd(i), abs(p.x - x(e, w)) - 0.5))
                }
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
                if case .cue(let i)? = dragging { sampler.selectedPad = i }
                if case .slice(let i)? = dragging, sampler.patch.slices.indices.contains(i) {
                    let start = sampler.patch.slices[i]
                    sampler.selectedSlice = sampler.patch.sliceStarts.firstIndex { abs($0 - start) < 1e-9 } ?? 0
                }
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
        switch h {
        case .cue(let i): sampler.movePad(i, .start, to: f); return
        case .cueEnd(let i): sampler.movePad(i, .end, to: f); return
        default: break
        }
        sampler.update { p in
            let region = max(p.end - p.start, 0.0005)
            switch h {
            case .start:
                let old = p.start
                p.start = min(sampler.snapped(f), p.end - 0.0005)
                let next = p.start
                p.moveSliceStart(from: old, to: next)
            case .end: p.end = max(sampler.snapped(f), p.start + 0.0005)
            case .fadeIn: p.fadeIn = min(max((f - p.start) / region, 0), 1 - p.fadeOut)
            case .fadeOut: p.fadeOut = min(max((p.end - f) / region, 0), 1 - p.fadeIn)
            case .loopStart: p.loopStart = min(sampler.snapped(f), p.loopEnd - 0.0005)
            case .loopEnd: p.loopEnd = max(sampler.snapped(f), p.loopStart + 0.0005)
            case .slice(let i):
                guard p.slices.indices.contains(i) else { return }
                let lo = i > 0 ? p.slices[i - 1] + 0.0005 : p.start
                let hi = i + 1 < p.slices.count ? p.slices[i + 1] - 0.0005 : p.end
                let old = p.slices[i]
                p.slices[i] = min(max(sampler.snapped(f), lo), hi)
                let next = p.slices[i]
                p.moveSliceStart(from: old, to: next)
            case .cue, .cueEnd: break      // the pad's own rules (movePad), above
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
        case .cue(let i): sampler.parameterReadout?("HOT CUE \(i + 1) · \(QSHotCuePanel.padKey(i)) START", p.hotCues.indices.contains(i) ? at(p.hotCues[i]) : "")
        case .cueEnd(let i): sampler.parameterReadout?("HOT CUE \(i + 1) · \(QSHotCuePanel.padKey(i)) END", QSHotCues.end(of: p, pad: i).map(at) ?? "")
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
        // A Hot Cue's flag that close goes first (its slice marker stays).
        if p.hotCuesOn, width > 0,
           let near = QSMarkersLayer.shownPads(p, selected: sampler.selectedPad).min(by: { abs(x(p.hotCues[$0], width) - px) < abs(x(p.hotCues[$1], width) - px) }),
           abs(x(p.hotCues[near], width) - px) < 24 {
            sampler.clearCue(pad: near)
            return
        }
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
    let sampleRate: Double
    var stereo = true
    var units = QSDisplayUnits.seconds
    var tempo = 0.0

    var body: some View {
        SpectralWaveHost(buffer: sample, sampleRate: sampleRate) { mode, spectrum in
            ZStack {
                // The wave, drawn by the GPU (Graphics/MetalCanvas.swift).
                MetalDrawing { size in
                    var list = DrawList<Color>()
                    guard sample.frames > 0, size.width > 0, size.height > 0 else { return list }
                    let lanes = QSWaveDrawing.lanes(stereo: stereo && sample.wave.stereo, height: size.height)
                    let px = 1 / max(displayScale, 1)
                    for lane in lanes {
                        list.fill(CGRect(x: 0, y: lane.mid - px / 2, width: size.width, height: px), Hardware.Face.textSecondary.opacity(0.4))
                    }
                    WaveformPainter.add(to: &list, buffer: sample, segments: window.segments(width: Double(size.width), frames: sample.frames),
                                        lanes: lanes, scale: displayScale, color: Hardware.Face.accent, mode: mode, spectrum: spectrum, amp: { _ in gain })
                    return list
                }
                Canvas { ctx, size in
                    guard sample.frames > 0, size.width > 0, size.height > 0 else { return }
                    // Bounded ruler labels over the wave.
                    let count = max(1, min(8, Int(size.width / 100)))
                    for i in 0...count {
                        let x = CGFloat(i) * size.width / CGFloat(count)
                        let f = max(0, min(1, window.fraction(x, width: size.width)))
                        let seconds = f * Double(sample.frames) / max(sampleRate, 1)
                        let label: String
                        switch units {
                        case .samples: label = "\(Int(f * Double(sample.frames)))"
                        case .seconds: label = String(format: "%.2fs", seconds)
                        case .beats: label = tempo > 0 ? String(format: "%.2f b", 1 + seconds * tempo / 60) : "–"
                        }
                        ctx.draw(Text(label).font(.system(size: 9, design: .monospaced)).foregroundColor(Hardware.Face.textSecondary),
                                 at: CGPoint(x: min(size.width - 28, max(28, x)), y: 8))
                    }
                }
            }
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

/// Start / end (dimming outside), fade ramps, the loop band, slice lines and Hot Cue flags.
private struct QSMarkersLayer: View {
    /// A Hot Cue flag's height (along the waveform's bottom edge).
    static let cueFlagHeight: CGFloat = 16
    /// The top of the Hot Cue flags: on the bottom edge, or just above the loop band when it shows.
    static func cueFlagTop(height h: CGFloat, patch p: QSPatch) -> CGFloat {
        let loopBand = p.loop != .off && (p.mode == .classic || p.mode == .recorder)
        return (loopBand ? h - 16 : h) - cueFlagHeight - 2
    }
    /// The pads whose flags show: the picked pad alone (start and end), or every set pad's start
    /// while none is picked.
    static func shownPads(_ p: QSPatch, selected: Int?) -> [Int] {
        if let s = selected, p.hotCues.indices.contains(s), QSHotCues.isSet(p.hotCues[s]) { return [s] }
        return p.hotCues.indices.filter { QSHotCues.isSet(p.hotCues[$0]) }
    }
    /// The loop band's label: Freeze melts across the band and holds at its end.
    static func loopLabel(_ loop: QSLoopMode) -> String {
        switch loop {
        case .alternate: return "LOOP ⇄"
        case .freeze: return "FREEZE"
        case .off, .forward: return "LOOP →"
        }
    }
    @PaletteWatch() private var paletteWatch: ColorPalette
    let patch: QSPatch
    let selected: Int?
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
                ctx.draw(Text(QSMarkersLayer.loopLabel(p.loop)).font(.system(size: 9, weight: .bold)).foregroundColor(Hardware.amber),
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
                    // A reversed slice's key wears a ◀ (Functions › Reverse Slice).
                    let key = QSHeader.sliceKey(p, i) + (p.sliceReversed(s) ? " ◀" : "")
                    ctx.draw(Text(key).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(p.sliceReversed(s) ? Hardware.Face.accent : Hardware.Face.textPrimary),
                             at: CGPoint(x: x + 4, y: 22), anchor: .leading)
                }
            }
            // Hot Cues along the bottom: the picked pad's start flag (its key) and end flag, the
            // stretch it plays tinted in its colour; with none picked, every set pad's start.
            if p.hotCuesOn {
                let fh = QSMarkersLayer.cueFlagHeight
                let top = QSMarkersLayer.cueFlagTop(height: h, patch: p)
                let font = Font.system(size: 10, weight: .heavy, design: .monospaced)
                for i in QSMarkersLayer.shownPads(p, selected: selected) {
                    let look = QSPadLook(p, pad: i)
                    let x = window.x(p.hotCues[i], width: w)
                    if i == selected, let e = QSHotCues.end(of: p, pad: i) {
                        let ex = window.x(e, width: w)
                        ctx.fill(Path(CGRect(x: x, y: 0, width: max(ex - x, 1), height: h)), with: .color(look.fill.opacity(0.14)))
                        if ex > -2, ex < w + 32 {
                            let lit = dragging == .cueEnd(i)
                            let tint = lit ? Hardware.Face.textPrimary : look.fill
                            ctx.fill(Path(CGRect(x: ex - 0.75, y: 0, width: 1.5, height: h)), with: .color(tint.opacity(0.9)))
                            let flag = CGRect(x: ex - 30, y: top, width: 30, height: fh)
                            ctx.fill(Path(roundedRect: flag, cornerRadius: 3), with: .color(tint))
                            ctx.draw(Text("END").font(font).foregroundColor(lit ? Hardware.Face.glass : look.ink), at: CGPoint(x: flag.midX, y: flag.midY))
                        }
                    }
                    guard x > -24, x < w + 2 else { continue }
                    let lit = dragging == .cue(i)
                    let tint = lit ? Hardware.Face.textPrimary : look.fill
                    ctx.fill(Path(CGRect(x: x - 0.75, y: 0, width: 1.5, height: h)), with: .color(tint.opacity(0.9)))
                    let flag = CGRect(x: x, y: top, width: 20, height: fh)
                    ctx.fill(Path(roundedRect: flag, cornerRadius: 3), with: .color(tint))
                    ctx.draw(Text(QSHotCuePanel.padKey(i)).font(font).foregroundColor(lit ? Hardware.Face.glass : look.ink),
                             at: CGPoint(x: flag.midX, y: flag.midY))
                    // The picked pad's name beside its flag, cut off before the END flag (or the
                    // view's edge) so a long name never runs over it.
                    if i == selected, !p.cuePads[i].name.isEmpty {
                        let stop = QSHotCues.end(of: p, pad: i).map { window.x($0, width: w) - 30 } ?? w
                        let room = CGRect(x: flag.maxX + 4, y: flag.minY, width: min(stop, w) - flag.maxX - 8, height: flag.height)
                        if room.width > 12 {
                            ctx.drawLayer { layer in
                                layer.clip(to: Path(room))
                                layer.draw(Text(p.cuePads[i].name).font(.system(size: 10, weight: .semibold)).foregroundColor(Hardware.Face.textPrimary),
                                           at: CGPoint(x: room.minX, y: room.midY), anchor: .leading)
                            }
                        }
                    }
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
                ZStack {
                    RoundedRectangle(cornerRadius: 4).fill(Hardware.Face.glass)
                    // The whole sample, drawn by the GPU (Graphics/MetalCanvas.swift).
                    MetalDrawing { size in
                        var list = DrawList<Color>()
                        if let sample = sampler.sample, sample.frames > 0, size.width > 0 {
                            let lane = WaveLane(channel: -1, mid: size.height / 2, half: size.height / 2 - 3)
                            WaveformPainter.add(to: &list, buffer: sample, segments: QSWaveWindow().segments(width: Double(size.width), frames: sample.frames),
                                                lanes: [lane], scale: displayScale, color: Hardware.Face.textSecondary)
                        }
                        return list
                    }
                    Canvas { ctx, size in
                        if let sample = sampler.sample, sample.frames > 0 {
                            let box = CGRect(x: CGFloat(window.lo) * size.width, y: 1,
                                             width: max(CGFloat(window.span) * size.width, 3), height: size.height - 2)
                            ctx.fill(Path(roundedRect: box, cornerRadius: 3), with: .color(Hardware.Face.accent.opacity(0.22)))
                            ctx.stroke(Path(roundedRect: box, cornerRadius: 3), with: .color(Hardware.Face.accent), lineWidth: 1.5)
                        }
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
        if let head = sampler.playheads.read().first, QSPlayheadLines.live(count: sampler.playheads.count, stamp: sampler.playheads.stamp, now: QSPlayheads.now()),
           head.fraction >= window.lo, head.fraction <= window.hi {
            anchor = (head.fraction - window.lo) / window.span
        }
        window.zoom(by: scale, around: anchor, frames: frames)
    }
}

/// Which part of the sample the Q-Sampler's waveform shows, as fractions of the sample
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

// MARK: - Hot Cues

/// The same independent timing controls for a slice and a Hot Cue pad.
private struct QSPadTimeControls: View {
    let time: QSTimeSettings
    let setMode: (QSTimeMode) -> Void
    let setSpeed: (Double) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            QSMenuKey(caption: "Stretch", value: time.mode.title, width: 186) {
                ForEach(QSTimeMode.allCases, id: \.self) { mode in
                    Button { setMode(mode) } label: {
                        if time.mode == mode { MenuCheckedLabel(mode.title) } else { Text(mode.title) }
                    }
                }
            }
            QSKnob(label: "Speed", value: time.speed, range: 0.25...4, defaultValue: 1,
                   log: true, format: { String(format: "%.2f×", $0) }, set: setSpeed)
        }
    }
}

/// Slice settings follow the slice's start marker when another marker is inserted.
private struct QSSliceTimePanel: View {
    @ObservedObject var sampler: QuickSamplerInstance

    var body: some View {
        let p = sampler.patch
        let starts = p.sliceStarts
        let index = min(max(sampler.selectedSlice, 0), starts.count - 1)
        let start = starts[index]
        let setting = p.slicePad(at: start)
        let name = "Slice \(index + 1)"
        QSPanel(title: "Slice Time & Pitch") {
            HStack(alignment: .bottom, spacing: 10) {
                QSMenuKey(caption: "Slice", value: "\(index + 1) · \(QSHeader.sliceKey(p, index))", width: 122) {
                    ForEach(Array(starts.enumerated()), id: \.offset) { i, _ in
                        Button("Slice \(i + 1) · \(QSHeader.sliceKey(p, i))") { sampler.selectedSlice = i }
                    }
                }
                QSKnob(label: "Pitch", value: setting.pitch, range: -24...24, defaultValue: 0,
                       bipolar: true, whole: true, format: QSPadChoices.pitch) { value in
                    sampler.setSlicePad(start: start, name + " Pitch") { $0.pitch = value }
                }
                QSKnob(label: "Fine", value: setting.fine, range: -50...50, defaultValue: 0,
                       bipolar: true, format: QSPadChoices.fine) { value in
                    sampler.setSlicePad(start: start, name + " Fine") { $0.fine = value }
                }
                QSPadTimeControls(time: setting.time, setMode: { mode in
                    sampler.setSlicePad(start: start, name + " Stretch") { $0.time.mode = mode }
                }, setSpeed: { value in
                    sampler.setSlicePad(start: start, name + " Speed") { $0.time.speed = value }
                })
            }
            Text("Auto keeps pitch steady as speed changes. Drums, Tonal and Texture use different grain lengths. Tape links pitch and speed.")
                .font(.system(size: 11)).foregroundStyle(Hardware.Face.textSecondary)
        }
    }
}

/// HOT CUES: sixteen pads laid out as their keys sit (Z X C V on the bottom row, 1 2 3 4 on top;
/// Model/PadKeys.swift). LIVE plays the whole sample; while anything plays, an empty pad drops
/// its cue (and a slice marker) where the playhead is, and the sound carries on. A set pad plays
/// from its cue to its end, and the next pad cuts it. Pressing a pad (finger or key) picks it:
/// the waveform then shows only that pad's start and end flags (drag them), the pad's editor
/// shows beside the pads, and holding its key with ← / → moves its start, ⇧← / ⇧→ its end.
/// Two-finger tap or right-click a pad for its menu. The rules are `QSHotCues` and
/// `QSPadSettings` (Engine/QuickSamplerDSP.swift).
struct QSHotCuePanel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject private var session: Session
    @ObservedObject var sampler: QuickSamplerInstance
    /// The pad being renamed (the Rename Pad box), and the name typed so far.
    @State private var renaming: Int? = nil
    @State private var newName = ""

    /// Rows top to bottom (pad indices): 1 2 3 4 / Q W E R / A S D F / Z X C V.
    static let rows: [[Int]] = [[12, 13, 14, 15], [8, 9, 10, 11], [4, 5, 6, 7], [0, 1, 2, 3]]
    static func padKey(_ pad: Int) -> String { PadKeys.padLetters.indices.contains(pad) ? PadKeys.padLetters[pad] : "" }
    /// A pad's title: its name, or "Pad n".
    static func title(_ p: QSPatch, _ pad: Int) -> String {
        let name = p.cuePads.indices.contains(pad) ? p.cuePads[pad].name : ""
        return name.isEmpty ? "Pad \(pad + 1)" : name
    }

    var body: some View {
        let p = sampler.patch
        let instrumentID = session.track(holding: sampler).flatMap { session.project.track($0)?.instrument?.instanceID }
        let learning = instrumentID != nil && session.hotCueMIDILearn?.instance == instrumentID
        QSPanel(title: "Hot Cues", power: p.hotCuesOn, onPower: {
            if p.hotCuesOn,
               let trackID = session.track(holding: sampler),
               session.hotCueMIDILearn?.instance == session.project.track(trackID)?.instrument?.instanceID {
                session.toggleHotCueMIDILearn(sampler)
            }
            sampler.update("Hot Cues", { $0.hotCuesOn ? "ON" : "OFF" }) { $0.hotCuesOn.toggle() }
        }) {
            if p.hotCuesOn {
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 6) {
                        ForEach(QSHotCuePanel.rows, id: \.self) { row in
                            HStack(spacing: 6) {
                                ForEach(row, id: \.self) { pad in
                                    QSCuePad(sampler: sampler, pad: pad, patch: p, playing: sampler.deckPad == pad,
                                             selected: sampler.selectedPad == pad,
                                             learning: learning,
                                             learnTarget: learning && session.hotCueMIDILearn?.targetPad == pad,
                                             mapped: instrumentID.map { id in session.project.midiAssignments.contains { $0.target == .hotCue(id, pad) } } ?? false,
                                             onRename: rename)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: 360)
                    VStack(alignment: .leading, spacing: 10) {
                        controls(p)
                        if let pad = sampler.selectedPad, pad >= 0, pad < QSHotCues.count {
                            QSPadEditor(sampler: sampler, pad: pad, onRename: rename)
                        } else {
                            Text("Live plays the sample. Tap an empty pad while it plays to drop a cue and a slice marker there; the sound keeps going. Tap a set pad to play it and edit it.")
                                .font(.system(size: 11)).foregroundStyle(Hardware.Face.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text("Turn on for 16 cue pads on Z X C V · A S D F · Q W E R · 1 2 3 4")
                    .font(.system(size: 11)).foregroundStyle(Hardware.Face.textSecondary)
            }
        }
        .alert("Rename Pad", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Pad name", text: $newName)
            Button("Rename") {
                if let pad = renaming {
                    let name = NameText.oneLine(newName)    // one line, at most 100 characters, like every rename
                    sampler.setPad(pad, "Pad \(pad + 1) Name", { $0.name.isEmpty ? "Pad \(pad + 1)" : $0.name }) { $0.name = name }
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("Leave it empty to show the pad's number.")
        }
    }

    private func rename(_ pad: Int) {
        newName = sampler.patch.cuePads.indices.contains(pad) ? sampler.patch.cuePads[pad].name : ""
        renaming = pad
    }

    @ViewBuilder private func controls(_ p: QSPatch) -> some View {
        let live = sampler.deckPad != nil
        let learning = session.hotCueMIDILearn
        let isLearning = learning != nil && session.track(holding: sampler).flatMap { session.project.track($0)?.instrument?.instanceID } == learning?.instance
        HStack(alignment: .bottom, spacing: 8) {
            QSKey(title: live ? "Stop" : "Live", on: live, width: 72) { sampler.toggleLive() }
                .accessibilityLabel(live ? "Stop the sample" : "Live: play the sample to drop cues")
                .disabled(sampler.sample == nil)
            QSStepper(caption: "Cue Key", value: NoteName.of(p.cueStartKey),
                      minus: { sampler.update("Cue Key", { NoteName.of($0.cueStartKey) }) { $0.cueStartKey -= 1 } },
                      plus: { sampler.update("Cue Key", { NoteName.of($0.cueStartKey) }) { $0.cueStartKey += 1 } })
            QSKey(title: isLearning ? "Exit Learn MIDI" : "Learn MIDI", on: isLearning) {
                session.toggleHotCueMIDILearn(sampler)
            }
            .accessibilityLabel(isLearning ? "Exit Hot Cue MIDI learn" : "Learn MIDI controller pads for Hot Cues")
            .disabled(session.track(holding: sampler) == nil)
            Button { sampler.clearAllCues() } label: {
                Text("Clear All Cues").font(.system(size: 11, weight: .semibold)).foregroundStyle(Hardware.Face.textPrimary)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Hardware.Face.control))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!p.hotCues.contains(where: QSHotCues.isSet))
        }
        if isLearning, let learning {
            Text(learning.targetPad.map { "Hot Cue \($0 + 1) selected · press its MIDI controller pad." }
                 ?? "Choose an onscreen Hot Cue pad, then press its MIDI controller pad. Repeat or Exit Learn MIDI.")
                .font(.system(size: 11)).foregroundStyle(Hardware.Face.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A pad's colours: its own (a track colour) or the face's accent. On a track colour the ink is
/// white or near-black, whichever reads better on that colour (amber, orange and the light
/// spectrum shades take dark letters).
struct QSPadLook {
    let fill: Color
    let ink: Color

    init(_ p: QSPatch, pad: Int) {
        let raw = p.cuePads.indices.contains(pad) ? p.cuePads[pad].color : ""
        if let c = TrackColor(rawValue: raw) {
            fill = c.color
            ink = QSPadLook.readableInk(on: c.color)
        } else {
            fill = Hardware.Face.accent; ink = Hardware.Face.accentInk
        }
    }

    /// White or `SwitchInk.dark`, whichever has the higher WCAG contrast on `fill`.
    static func readableInk(on fill: Color) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(fill).getRed(&r, green: &g, blue: &b, alpha: &a) else { return .white }
        let bg = PaletteRGB(r: Double(r), g: Double(g), b: Double(b))
        let white = PaletteRGB.contrast(bg, PaletteRGB(r: 1, g: 1, b: 1))
        let dark = PaletteRGB.contrast(bg, PaletteRGB(r: 0.04, g: 0.04, b: 0.05))
        return dark > white ? SwitchInk.dark : .white
    }
}

/// The choices a pad's menu offers (the editor's knobs reach every value in between).
enum QSPadChoices {
    static let pitches: [Double] = [12, 7, 5, 3, 2, 1, 0, -1, -2, -3, -5, -7, -12]
    struct Filter: Hashable { let title: String; let value: Double }
    static let filters: [Filter] = [Filter(title: "Off", value: 0), Filter(title: "Low-Pass Light", value: -0.25),
                                    Filter(title: "Low-Pass Half", value: -0.5), Filter(title: "Low-Pass Deep", value: -0.75),
                                    Filter(title: "High-Pass Light", value: 0.25), Filter(title: "High-Pass Half", value: 0.5),
                                    Filter(title: "High-Pass Deep", value: 0.75)]
    static let attacks: [Double] = [0.0005, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1]
    static let releases: [Double] = [0.005, 0.02, 0.05, 0.1, 0.25, 0.5, 1, 2]

    static func pitch(_ v: Double) -> String { v == 0 ? "0 st" : String(format: "%+.0f st", v) }
    static func fine(_ v: Double) -> String { String(format: "%+.0f c", v) }
    static func filter(_ v: Double) -> String {
        let f = QSPadSettings.filter(v)
        switch f.mode {
        case 1: return "LP " + hz(f.hz)
        case 2: return "HP " + hz(f.hz)
        default: return "Off"
        }
    }
    static func hz(_ v: Double) -> String { v >= 1000 ? String(format: "%.1f kHz", v / 1000) : String(format: "%.0f Hz", v) }
    static func colorName(_ raw: String) -> String { TrackColor(rawValue: raw).map { $0.rawValue.capitalized } ?? "Default" }
}

/// The menu on a pad (two-finger tap / right-click): rename, colour, Trigger / Hold, pitch,
/// filter, attack and release, delete.
private struct QSPadMenu: View {
    @SessionRef private var session: Session
    @ObservedObject var sampler: QuickSamplerInstance
    let pad: Int
    let onRename: (Int) -> Void

    var body: some View {
        let p = sampler.patch
        let s = p.cuePads.indices.contains(pad) ? p.cuePads[pad] : QSPadSettings()
        let set = p.hotCues.indices.contains(pad) && QSHotCues.isSet(p.hotCues[pad])
        let n = "Pad \(pad + 1)"
        Button { session.toggleHotCueMIDILearn(sampler, pad: pad) } label: {
            Label("Learn MIDI for \(n)", systemImage: "pianokeys")
        }
        .disabled(session.track(holding: sampler) == nil)
        Button { onRename(pad) } label: { Label("Rename…", systemImage: "character.cursor.ibeam") }
        Menu { QSPadMenuColors(sampler: sampler, pad: pad) } label: { Label("Color", systemImage: "paintpalette") }
        Menu {
            check("Trigger: plays to its end", !s.hold) { sampler.setPad(pad, n + " Playback", { $0.hold ? "HOLD" : "TRIGGER" }) { $0.hold = false } }
            check("Hold: plays while held", s.hold) { sampler.setPad(pad, n + " Playback", { $0.hold ? "HOLD" : "TRIGGER" }) { $0.hold = true } }
        } label: { Label("Playback: " + (s.hold ? "Hold" : "Trigger"), systemImage: "hand.tap") }
        Menu {
            ForEach(QSPadChoices.pitches, id: \.self) { v in
                check(QSPadChoices.pitch(v), s.pitch == v) { sampler.setPad(pad, n + " Pitch", { QSPadChoices.pitch($0.pitch) }) { $0.pitch = v } }
            }
        } label: { Label("Pitch: " + QSPadChoices.pitch(s.pitch), systemImage: "tuningfork") }
        Menu {
            ForEach(QSPadChoices.filters, id: \.self) { item in
                check(item.title, s.filter == item.value) { sampler.setPad(pad, n + " Filter", { QSPadChoices.filter($0.filter) }) { $0.filter = item.value } }
            }
        } label: { Label("Filter: " + QSPadChoices.filter(s.filter), systemImage: "line.3.horizontal.decrease") }
        Menu {
            ForEach(QSPadChoices.attacks, id: \.self) { v in
                check(QSFormat.time(v), abs(s.attack - v) < 1e-6) { sampler.setPad(pad, n + " Attack", { QSFormat.time($0.attack) }) { $0.attack = v } }
            }
        } label: { Label("Attack: " + QSFormat.time(s.attack), systemImage: "arrow.up.right") }
        Menu {
            ForEach(QSPadChoices.releases, id: \.self) { v in
                check(QSFormat.time(v), abs(s.release - v) < 1e-6) { sampler.setPad(pad, n + " Release", { QSFormat.time($0.release) }) { $0.release = v } }
            }
        } label: { Label("Release: " + QSFormat.time(s.release), systemImage: "arrow.down.right") }
        Divider()
        Button(role: .destructive) { sampler.clearCue(pad: pad) } label: { Label("Delete Pad", systemImage: "trash") }.disabled(!set)
        Button { sampler.clearAllCues() } label: { Label("Clear All Cues", systemImage: "xmark.circle") }
    }

    @ViewBuilder private func check(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { if on { Label(title, systemImage: "checkmark") } else { Text(title) } }
    }
}

/// The picked pad's editor beside the pads: name, colour, start / end (− + nudge them), Trigger /
/// Hold, and its own Pitch, Fine, Filter, Attack and Release.
private struct QSPadEditor: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance
    let pad: Int
    let onRename: (Int) -> Void

    var body: some View {
        let p = sampler.patch
        let s = p.cuePads.indices.contains(pad) ? p.cuePads[pad] : QSPadSettings()
        let look = QSPadLook(p, pad: pad)
        let n = "Pad \(pad + 1)"
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 3).fill(look.fill).frame(width: 14, height: 14)
                Text(QSHotCuePanel.title(p, pad)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.Face.textPrimary).lineLimit(1)
                Text("Key " + QSHotCuePanel.padKey(pad)).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(Hardware.Face.textSecondary)
                Spacer(minLength: 4)
                QSKey(title: "Rename", on: false) { onRename(pad) }
                QSMenuKey(caption: "", value: QSPadChoices.colorName(s.color), width: 84) {
                    QSPadMenuColors(sampler: sampler, pad: pad)
                }
            }
            if let stop = QSHotCues.end(of: p, pad: pad) {
                let endCaption = QSHotCues.isSet(s.end) ? "End" : (stop < p.end ? "End · next cue" : "End · end marker")
                HStack(alignment: .bottom, spacing: 10) {
                    QSStepper(caption: "Start", value: sampler.seconds(p.hotCues[pad]),
                              minus: { nudge(.start, -1) }, plus: { nudge(.start, 1) })
                    QSStepper(caption: endCaption, value: sampler.seconds(stop),
                              minus: { nudge(.end, -1) }, plus: { nudge(.end, 1) })
                    VStack(spacing: 3) {
                        Text("PLAYBACK").font(.system(size: 8, weight: .bold)).kerning(0.8).foregroundStyle(Hardware.Face.textSecondary)
                        HStack(spacing: 4) {
                            QSKey(title: "Trigger", on: !s.hold) { sampler.setPad(pad, n + " Playback", { $0.hold ? "HOLD" : "TRIGGER" }) { $0.hold = false } }
                            QSKey(title: "Hold", on: s.hold) { sampler.setPad(pad, n + " Playback", { $0.hold ? "HOLD" : "TRIGGER" }) { $0.hold = true } }
                        }
                    }
                }
            } else {
                Text("Empty. Press Live, then tap this pad while the sample plays to drop its cue.")
                    .font(.system(size: 11)).foregroundStyle(Hardware.Face.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .bottom, spacing: 10) {
                QSKnob(label: "Pitch", value: s.pitch, range: -24...24, defaultValue: 0, bipolar: true, whole: true, format: QSPadChoices.pitch) { v in
                    sampler.setPad(pad, n + " Pitch", { QSPadChoices.pitch($0.pitch) }) { $0.pitch = v }
                }
                QSKnob(label: "Fine", value: s.fine, range: -50...50, defaultValue: 0, bipolar: true, format: QSPadChoices.fine) { v in
                    sampler.setPad(pad, n + " Fine", { QSPadChoices.fine($0.fine) }) { $0.fine = v }
                }
                QSKnob(label: "Filter", value: s.filter, range: -1...1, defaultValue: 0, bipolar: true, format: QSPadChoices.filter) { v in
                    sampler.setPad(pad, n + " Filter", { QSPadChoices.filter($0.filter) }) { $0.filter = v }
                }
                QSKnob(label: "Attack", value: s.attack, range: 0.0001...2, defaultValue: QSPadSettings().attack, log: true, format: QSFormat.time) { v in
                    sampler.setPad(pad, n + " Attack", { QSFormat.time($0.attack) }) { $0.attack = v }
                }
                QSKnob(label: "Release", value: s.release, range: 0.001...5, defaultValue: QSPadSettings().release, log: true, format: QSFormat.time) { v in
                    sampler.setPad(pad, n + " Release", { QSFormat.time($0.release) }) { $0.release = v }
                }
            }
            QSPadTimeControls(time: s.time, setMode: { mode in
                sampler.setPad(pad, n + " Stretch", { $0.time.mode.title }) { $0.time.mode = mode }
            }, setSpeed: { value in
                sampler.setPad(pad, n + " Speed", { String(format: "%.2f×", $0.time.speed) }) { $0.time.speed = value }
            })
            Text("Drag the pad's flags on the waveform, or hold its key with ← → to move the start and ⇧← ⇧→ the end. Trigger plays to the end (Release fades it out); Hold plays while held.")
                .font(.system(size: 11)).foregroundStyle(Hardware.Face.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.Face.control.opacity(0.5)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(look.fill.opacity(0.7), lineWidth: 1))
    }

    /// One − / + step: a 400th of what the waveform shows, one undo step.
    private func nudge(_ edge: QSHotCues.Edge, _ steps: Int) {
        sampler.nudgePad(pad, edge, steps: steps)
        sampler.endPadNudge()
    }
}

/// The colour choices (the pad menu's Color and the editor's colour key).
private struct QSPadMenuColors: View {
    @ObservedObject var sampler: QuickSamplerInstance
    let pad: Int

    var body: some View {
        let current = sampler.patch.cuePads.indices.contains(pad) ? sampler.patch.cuePads[pad].color : ""
        let n = "Pad \(pad + 1) Color"
        Button { sampler.setPad(pad, n, { QSPadChoices.colorName($0.color) }) { $0.color = "" } } label: {
            if current.isEmpty { Label("Default", systemImage: "checkmark") } else { Text("Default") }
        }
        ForEach(TrackColor.allCases, id: \.self) { c in
            Button { sampler.setPad(pad, n, { QSPadChoices.colorName($0.color) }) { $0.color = c.rawValue } } label: {
                if current == c.rawValue { Label(c.rawValue.capitalized, systemImage: "checkmark") } else { Text(c.rawValue.capitalized) }
            }
        }
    }
}

/// One Hot Cue pad: its key, its number and its name (or where its cue sits), in its colour; lit
/// while it plays, ringed while picked. It plays (and is picked) on the press, not the lift.
private struct QSCuePad: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @SessionRef private var session: Session
    @ObservedObject var sampler: QuickSamplerInstance
    let pad: Int
    let patch: QSPatch
    let playing: Bool
    let selected: Bool
    let learning: Bool
    let learnTarget: Bool
    let mapped: Bool
    let onRename: (Int) -> Void
    /// A two-finger trackpad / mouse scroll passing over never plays a pad (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @State private var held: PadPress? = nil
    @State private var down = false

    var body: some View {
        let cue = patch.hotCues[pad]
        let set = QSHotCues.isSet(cue)
        let look = QSPadLook(patch, pad: pad)
        let name = patch.cuePads.indices.contains(pad) ? patch.cuePads[pad].name : ""
        let fill = playing ? look.fill : (set ? look.fill.opacity(0.22) : Hardware.Face.control)
        let ink = playing ? look.ink : (set ? Hardware.Face.textPrimary : Hardware.Face.textSecondary)
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                Text(QSHotCuePanel.padKey(pad)).font(.system(size: 13, weight: .heavy, design: .monospaced))
                Spacer(minLength: 2)
                Text("\(pad + 1)").font(.system(size: 9, weight: .bold, design: .monospaced)).opacity(0.7)
            }
            Text(!name.isEmpty ? name : (set ? sampler.seconds(cue) : "—"))
                .font(.system(size: 9, weight: name.isEmpty ? .medium : .semibold, design: name.isEmpty ? .monospaced : .default))
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 7)
        .frame(maxWidth: .infinity, minHeight: 42)
        .background(RoundedRectangle(cornerRadius: 6).fill(fill))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(set && !playing ? look.fill : Color.clear, lineWidth: 1))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(learnTarget || selected ? (mapped ? Color.green : Hardware.Face.textPrimary) : Color.clear, lineWidth: 2).padding(-2))
        .overlay(alignment: .bottom) {
            Capsule().fill(mapped ? Color.green : Hardware.Face.textPrimary.opacity(0.75))
                .frame(height: 2).padding(.horizontal, 8).padding(.bottom, 2)
        }
        .scaleEffect(down ? 0.95 : 1)
        .animation(.easeOut(duration: 0.1), value: down)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard pressGate.admit(g.startLocation), !down else { return }
                down = true
                if learning { session.selectHotCueMIDITarget(sampler, pad: pad) }
                else { held = session.hotCuePress(sampler, pad: pad) }
            }
            .onEnded { g in
                _ = pressGate.end(g.startLocation)
                down = false
                if let held { session.hotCueRelease(sampler, held) }
                held = nil
            })
        .onDAWContextMenuOpen { _ in sampler.selectedPad = pad }
        .dawContextMenu { QSPadMenu(sampler: sampler, pad: pad, onRename: onRename) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Hot Cue \(pad + 1), key \(QSHotCuePanel.padKey(pad))\(name.isEmpty ? "" : ", " + name), \(set ? "set" : "empty")\(mapped ? ", MIDI mapped" : "")\(selected ? ", picked" : "")")
        .accessibilityAddTraits(.isButton)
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
                    QSKnob(.rootCents, label: "Tune", value: p.rootCents, bipolar: true, diameter: 28) { v in sampler.update("Root Tune", { QSAuto.rootCents.spec.formatted($0.rootCents) }) { $0.rootCents = v } }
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
                            Button { sampler.pickLoop(m) } label: {
                                if p.loop == m { MenuCheckedLabel(m.title) } else { Text(m.title) }
                            }
                        }
                    }
                    // Freeze melts across the loop itself: no crossfade knob.
                    if p.loop.repeats {
                        QSKnob(.loopCrossfade, label: "X-Fade", value: p.loopCrossfade, diameter: 28) { v in sampler.update("Loop Crossfade", { QSAuto.loopCrossfade.spec.formatted($0.loopCrossfade) }) { $0.loopCrossfade = v } }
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
                Button { sampler.update("Slice Mode", { $0.sliceMode.title }) { p in
                    if m == .manual && p.sliceMode != .manual { p.slices = [] }
                    p.sliceMode = m
                } } label: {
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
        case .manual:
            Text("Double-tap to add · hold to remove").font(.system(size: 10)).foregroundStyle(Hardware.Face.textSecondary)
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
                        Text(title).font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(tab == i ? Hardware.Face.accentInk : Hardware.Face.textPrimary)
                            .padding(.horizontal, 10).frame(height: 22)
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
        .padding(8)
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
        let first = path == \QSPatch.lfo1
        let rateAuto: QSAuto = first ? .lfo1Rate : .lfo2Rate, amountAuto: QSAuto = first ? .lfo1Amount : .lfo2Amount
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
                    QSKnob(rateAuto, label: "Rate", value: l.rateHz) { v in
                        edit("Rate", { rateAuto.spec.formatted($0.rateHz) }) { $0.rateHz = v }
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
                QSKnob(amountAuto, label: "Amount", value: l.amount, bipolar: true) { v in
                    edit("Amount", { amountAuto.spec.formatted($0.amount) }) { $0.amount = v }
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
                    QSKnob(QSAuto.modAmounts[i], label: "Amount", value: m.amount, bipolar: true, diameter: 26) { v in
                        edit(i, "Amount", { QSAuto.modAmounts[i].spec.formatted($0.amount) }) { $0.amount = v }
                    }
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
                    QSKnob(.coarse, label: "Coarse", value: p.coarse, bipolar: true, whole: true) { v in
                        sampler.update("Coarse", { QSAuto.coarse.spec.formatted($0.coarse) }) { $0.coarse = v }
                    }
                    QSKnob(.fine, label: "Fine", value: p.fine, bipolar: true) { v in
                        sampler.update("Fine", { QSAuto.fine.spec.formatted($0.fine) }) { $0.fine = v }
                    }
                    QSKnob(.glide, label: "Glide", value: p.glide) { v in
                        sampler.update("Glide", { QSAuto.glide.spec.formatted($0.glide) }) { $0.glide = v }
                    }
                }
                HStack(alignment: .bottom, spacing: 12) {
                    QSKnob(.pitchEnvDepth, label: "Depth", value: p.pitchEnvDepth, bipolar: true) { v in
                        sampler.update("Pitch Env Depth", { QSAuto.pitchEnvDepth.spec.formatted($0.pitchEnvDepth) }) { $0.pitchEnvDepth = v }
                    }
                    QSKnob(.pitchEnvTime, label: "Time", value: p.pitchEnvTime) { v in
                        sampler.update("Pitch Env Time", { QSAuto.pitchEnvTime.spec.formatted($0.pitchEnvTime) }) { $0.pitchEnvTime = v }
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
                    QSKnob(.cutoff, label: "Cutoff", value: p.cutoff) { v in
                        sampler.update("Cutoff", { QSAuto.cutoff.spec.formatted($0.cutoff) }) { $0.cutoff = v }
                    }
                    QSKnob(.resonance, label: "Resonance", value: p.resonance) { v in
                        sampler.update("Resonance", { QSAuto.resonance.spec.formatted($0.resonance) }) { $0.resonance = v }
                    }
                    QSKnob(.drive, label: "Drive", value: p.drive) { v in
                        sampler.update("Drive", { QSAuto.drive.spec.formatted($0.drive) }) { $0.drive = v }
                    }
                }
                HStack(alignment: .bottom, spacing: 12) {
                    QSKnob(.filterKeyTracking, label: "Key Track", value: p.filterKeyTracking) { v in
                        sampler.update("Filter Key Track", { QSAuto.filterKeyTracking.spec.formatted($0.filterKeyTracking) }) { $0.filterKeyTracking = v }
                    }
                    QSKnob(.filterEnvDepth, label: "Env Depth", value: p.filterEnvDepth, bipolar: true) { v in
                        sampler.update("Filter Env Depth", { QSAuto.filterEnvDepth.spec.formatted($0.filterEnvDepth) }) { $0.filterEnvDepth = v }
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
                    QSKnob(.volume, label: "Volume", value: p.volume) { v in
                        sampler.update("Volume", { QSAuto.volume.spec.formatted($0.volume) }) { $0.volume = v }
                    }
                    QSKnob(.pan, label: "Pan", value: p.pan, bipolar: true) { v in
                        sampler.update("Pan", { QSAuto.pan.spec.formatted($0.pan) }) { $0.pan = v }
                    }
                    QSKnob(.velocitySensitivity, label: "Velocity", value: p.velocitySensitivity) { v in
                        sampler.update("Velocity", { QSAuto.velocitySensitivity.spec.formatted($0.velocitySensitivity) }) { $0.velocitySensitivity = v }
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
        let auto = path == \QSPatch.ampEnv ? QSAuto.ampStages : QSAuto.filterStages
        QSKnob(auto.attack, label: "Attack", value: e.attack) { v in
            sampler.update("\(name) Attack", { auto.attack.spec.formatted($0[keyPath: path].attack) }) { $0[keyPath: path].attack = v }
        }
        QSKnob(auto.decay, label: "Decay", value: e.decay) { v in
            sampler.update("\(name) Decay", { auto.decay.spec.formatted($0[keyPath: path].decay) }) { $0[keyPath: path].decay = v }
        }
        QSKnob(auto.sustain, label: "Sustain", value: e.sustain) { v in
            sampler.update("\(name) Sustain", { auto.sustain.spec.formatted($0[keyPath: path].sustain) }) { $0[keyPath: path].sustain = v }
        }
        QSKnob(auto.release, label: "Release", value: e.release) { v in
            sampler.update("\(name) Release", { auto.release.spec.formatted($0[keyPath: path].release) }) { $0[keyPath: path].release = v }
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
        let modeText = self.modeText(p)
        guard p.hotCuesOn else { return modeText }
        return modeText + " · Hot Cues 1–16 on \(NoteName.of(p.cueStartKey))–\(NoteName.of(p.cueStartKey + QSHotCues.count - 1))"
    }

    private func modeText(_ p: QSPatch) -> String {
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


/// A file representation keeps the movie on disk even when Photos retrieves it from iCloud.
private struct QSPickedMovie: Transferable {
    let url: URL
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            if let message = ImportLimits.refusal(received.file, kind: .audio, checkExtension: false) {
                throw SampleLinkImport.Failure(message)
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: url)
            return Self(url: url, name: received.file.deletingPathExtension().lastPathComponent)
        }
    }
}

/// IMPORT LINK: a video page or a direct audio / video link (or, when a link fails, an original
/// file from Photos or Files) saved as WAV, analysed for BPM and key, and sliced across the keys.
/// A video page already imported is used again, not downloaded twice. No network work until
/// Import is pressed; no text names the site a link comes from.
private struct QSLinkImport: View {
    @ObservedObject var sampler: QuickSamplerInstance
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var videoID: String?
    @State private var photo: PhotosPickerItem?
    @State private var picking = false
    @State private var job: Job?
    @State private var error: String?

    private struct Job: Identifiable {
        enum Source { case link(URL), lookup(String), file(URL), photos(PhotosPickerItem) }
        let source: Source
        let id = UUID()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Video or direct media link", text: $link)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Import and slice") { submit() }
                        .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: {
                    Text("Import videos you own or have permission to sample. Audio is saved as WAV, analyzed for BPM and key, and sliced across the keys.")
                }
                if let error {
                    Text(error).accessibilityLabel("Import error. " + error)
                    Section("Import an original file") {
                        PhotosPicker(selection: $photo, matching: .videos, preferredItemEncoding: .current) {
                            Label("Choose video from Photos", systemImage: "photo")
                        }
                        Button("Choose audio or video from Files") { picking = true }
                    }
                }
                if let file = sampler.patch.sampleFile, file.hasPrefix("QuickSampler-"), file.lowercased().hasSuffix(".wav") {
                    ShareLink(item: QuickSamplerHost.fileURL(file)) {
                        Label("Share current WAV", systemImage: "square.and.arrow.up")
                    }
                }
                if job != nil { ProgressView("Preparing sample…") }
            }
            .disabled(job != nil)
            .navigationTitle("Import link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.movie, .audio]) { result in
                switch result {
                case .success(let url): start(.file(url))
                case .failure(let problem):
                    if (problem as NSError).code != NSUserCancelledError { error = problem.localizedDescription }
                }
            }
            .onChange(of: photo) { item in
                if let item { start(.photos(item)); photo = nil }
            }
            .task(id: job?.id) { if let job { await run(job) } }
        }
    }

    private func submit() {
        videoID = nil
        guard let url = SampleLink.url(link) else { error = "Enter a web link."; return }
        videoID = SampleLink.videoID(url)
        if let videoID { start(.lookup(videoID)) } else { start(.link(url)) }
    }

    private func start(_ source: Job.Source) {
        error = nil
        job = Job(source: source)
    }

    @MainActor private func run(_ request: Job) async {
        let previousFile = sampler.patch.sampleFile
        let associatedID = videoID
        var created: SampleLinkImport.Sound?
        defer {
            if let created { try? FileManager.default.removeItem(at: created.url) }
            if job?.id == request.id { job = nil }
        }
        do {
            let sound: SampleLinkImport.Sound
            switch request.source {
            case .lookup(let id):
                let got = try await QSLinkLoader.sound(videoID: id)
                sound = got.sound
                if got.temporary { created = sound }
            case .link(let url):
                sound = try await QSLinkLoader.sound(direct: url)
                created = sound
            case .file(let url):
                sound = try await SampleLinkImport.wav(from: url, name: url.deletingPathExtension().lastPathComponent)
                created = sound
            case .photos(let item):
                guard let movie = try await item.loadTransferable(type: QSPickedMovie.self) else {
                    throw SampleLinkImport.Failure("Photos could not open this video.")
                }
                defer { try? FileManager.default.removeItem(at: movie.url) }
                sound = try await SampleLinkImport.wav(from: movie.url, name: movie.name)
                created = sound
            }
            try Task.checkCancellation()
            guard job?.id == request.id, sampler.patch.sampleFile == previousFile else { return }
            if let associatedID { SampleLinkImport.remember(sound, for: associatedID) }
            sampler.loadLinkedSample(fileName: sound.file, name: sound.name)
            created = nil
            dismiss()
        } catch let problem {
            if !Task.isCancelled, job?.id == request.id { error = problem.localizedDescription }
        }
    }
}

// MARK: - Video Links (the header's field and the Import Link sheet share one loader)

/// A pasted link to a sound file ready to load: a video page's audio (kept per video, so the
/// same link twice downloads once), or a direct media file converted to WAV.
private enum QSLinkLoader {
    /// `temporary`: the file was made for this load (removed if the load doesn't happen).
    @MainActor static func sound(videoID id: String) async throws -> (sound: SampleLinkImport.Sound, temporary: Bool) {
        if let cached = SampleLinkImport.remembered(id) { return (cached, false) }
        return (try await SampleVideoSource.shared.download(id), true)
    }

    @MainActor static func sound(direct url: URL) async throws -> SampleLinkImport.Sound {
        try await SampleLinkImport.download(url, forceWAV: true)
    }
}

/// The header's Video Links field: paste a link, Return or ↓ loads its audio into this
/// Q-Sampler (analyzed and sliced as the Import Link sheet does). Busy: a spinner in place of
/// ↓ and the field locked; a failure says why in the top display and keeps the link to fix.
private struct QSVideoLinkField: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @SessionRef private var session: Session
    @ObservedObject var sampler: QuickSamplerInstance
    @State private var link = ""
    @State private var busy = false
    @FocusState private var focused: Bool

    private var ready: Bool { !busy && SampleLink.url(link) != nil }

    var body: some View {
        HStack(spacing: 6) {
            Text("VIDEO LINKS").font(.system(size: 8, weight: .bold)).kerning(0.8)
                .foregroundStyle(Hardware.Face.textSecondary).fixedSize()
            TextField("Paste a link", text: $link)
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Hardware.Face.textPrimary)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.go).focused($focused)
                .onSubmit { load() }
                .disabled(busy)
            ZStack {
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Button { load() } label: {
                        Image(systemName: "arrow.down.circle.fill").font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(ready ? Hardware.Face.accent : Hardware.Face.textSecondary)
                            .frame(width: 30, height: 30).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!ready)
                    .accessibilityLabel("Load the video link's audio")
                }
            }
            .frame(width: 30, height: 30)
        }
        .padding(.leading, 10).padding(.trailing, 2)
        .frame(minWidth: 180, idealWidth: 280, maxWidth: 300, minHeight: 30)
        .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.Face.control))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(focused ? Hardware.Face.accent : Color.clear, lineWidth: 1))
    }

    private func load() {
        guard ready, let url = SampleLink.url(link) else { return }
        focused = false
        busy = true
        let previousFile = sampler.patch.sampleFile
        Task { @MainActor in
            defer { busy = false }
            do {
                let id = SampleLink.videoID(url)
                let sound: SampleLinkImport.Sound
                var temporary = true
                if let id {
                    let got = try await QSLinkLoader.sound(videoID: id)
                    sound = got.sound; temporary = got.temporary
                } else {
                    sound = try await QSLinkLoader.sound(direct: url)
                }
                // Another sample went in meanwhile: that one stays, this download goes.
                guard sampler.patch.sampleFile == previousFile else {
                    if temporary { try? FileManager.default.removeItem(at: sound.url) }
                    return
                }
                if let id { SampleLinkImport.remember(sound, for: id) }
                sampler.loadLinkedSample(fileName: sound.file, name: sound.name)
                link = ""
            } catch {
                session.flash("VIDEO LINK: \(error.localizedDescription.uppercased())")
            }
        }
    }
}
