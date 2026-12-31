// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import CoreTransferable
import PhotosUI
import SafariServices
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Q-Sampler's face (the plug-in window)
//
// Graph first, in the face palette (flat charcoal, the wave in the face accent, the loop amber,
// Hot Cues green, modulation violet):
//
//   ⏻ Q-SAMPLER ?            ‹  sample name ⌄  ›                 A / B   ↶  ↷   •••   ✕
//   Classic  One Shot  Slice  Recorder   [Reorder]  Hot Cues  [MIDI]    Paste a link ↓   Snap Zero  •••
//   the mode's settings as captioned boxes (Root Key, Tune, Playback, Loop, X-Fade, Follow Tempo,
//   Sample BPM, Speed; Slice: Slice Mode, its setting, Start Key, Gate, Re-slice, Map to Keys;
//   Recorder: Record, Arm, Threshold, Input)                                          Stereo ⌄
//   ┌ the waveform: ruler, start / end markers, fade handles, loop band, slice and cue markers ┐
//   the whole sample (drag the frame)                                          −  +  Fit
//   what the sample is (tempo, key, slices)              what a press does here
//   one workspace: Reorder, an open drawer, or the Hot Cue pads
//   root key · rate · channels                         Pitch  Filter  Amp  LFO 1  LFO 2  Matrix
//
// The header replaces the plug-in window's title bar (it moves the window). Drag a marker to
// move it (Snap Zero keeps it on a zero crossing); in Slice mode tap a slice for its own pitch,
// fine, speed and stretch (a card floats beside it, never over its markers), double-tap the
// waveform to add a slice and touch-and-hold a slice marker to remove it (a Hot Cue's flag first,
// when one is that close; a cue's flag drags like a marker). Drop a sound from the Library on the
// waveform to replace the sample.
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
    /// Set in a floating plug-in window: the face draws the window's header itself.
    @Environment(\.windowMover) private var mover
    @State private var drawer: QSDrawer? = nil
    /// Slice mode: the tapped slice's card is open.
    @State private var sliceCard = false
    @State private var showImporter = false
    @State private var showLinkImporter = false
    /// The part of the sample the waveform shows (zoom), shared with the zoom bar.
    @State private var window = QSWaveWindow()
    @State private var waveGain: CGFloat = 1

    /// A Q-Sampler window's title ("Q-SAMPLER · BASS"): the face draws its own header there.
    static func ownsHeader(_ windowTitle: String) -> Bool {
        (windowTitle.components(separatedBy: " · ").first ?? windowTitle).uppercased() == "Q-SAMPLER"
    }

    var body: some View {
        GeometryReader { geo in
            let p = sampler.patch
            let lower = lowerHeight(p)
            // The waveform takes what the rows around it leave (never under 180 pt; the face
            // scrolls rather than shrinking a control).
            let fixed: CGFloat = (mover == nil ? 0 : 57) + 54 + 66 + 42 + 56 + 44
            let waveHeight = max(180, geo.size.height - fixed - lower)
            VStack(spacing: 0) {
                if let mover {
                    QSTitleBar(sampler: sampler, mover: mover, showImporter: $showImporter, showLinkImporter: $showLinkImporter)
                    Rectangle().fill(QSLook.edge).frame(height: 1)
                }
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 12) {
                        QSHeader(sampler: sampler, sampleMenu: mover == nil, showImporter: $showImporter, showLinkImporter: $showLinkImporter)
                        Rectangle().fill(QSLook.edge).frame(height: 1)
                        QSParamRow(sampler: sampler)
                        VStack(spacing: 8) {
                            QSWaveform(sampler: sampler, window: $window, waveGain: $waveGain, sliceCard: $sliceCard,
                                       onLoad: { showImporter = true })
                                .frame(height: waveHeight)
                            QSZoomBar(sampler: sampler, window: $window, waveGain: $waveGain)
                                .frame(height: 34)
                        }
                        .onChange(of: sampler.sample.map { ObjectIdentifier($0) }) { _ in window = QSWaveWindow(); waveGain = 1 }
                        .onChange(of: window) { sampler.viewSpan = $0.span }       // a pad's arrow nudge follows the zoom
                        lowerArea(p)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                }
                Rectangle().fill(QSLook.edge).frame(height: 1)
                QSFooter(sampler: sampler, drawer: $drawer)
            }
        }
        .background(Hardware.Face.panel)
        .pluginFace()                        // dark in every Alternate tone
        .environmentObject(sampler)          // every knob turn is one undo step
        .onChange(of: sampler.patch.mode) { m in
            if m != .slice { sampler.cancelReorder(); sliceCard = false }
        }
        .sheet(isPresented: $showLinkImporter) { QSLinkImport(sampler: sampler) }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
            // Brought down from iCloud off the main thread first (Model/FileLoading.swift).
            if case .success(let urls) = result, let url = urls.first {
                FileLoading.whenLocal([url], bookmark: nil) { ready in if let url = ready.first { sampler.importAndLoad(url) } }
            }
        }
    }

    /// One workspace under the waveform: Reorder (Slice), an open drawer, the Hot Cue pads, or
    /// the line that says what the sample is.
    @ViewBuilder private func lowerArea(_ p: QSPatch) -> some View {
        if p.mode == .slice, sampler.reorderStage != nil {
            QSReorderPanel(sampler: sampler)
        } else if let d = drawer {
            QSDrawerPanel(sampler: sampler, drawer: d) { drawer = nil }
        } else if p.hotCuesOn {
            QSHotCuePanel(sampler: sampler)
        } else {
            QSInfoLine(sampler: sampler)
        }
    }

    /// About how tall the workspace is, so the waveform gives it room.
    private func lowerHeight(_ p: QSPatch) -> CGFloat {
        if p.mode == .slice, let stage = sampler.reorderStage {
            return 110 + QSReorderPanel.height(count: stage.count, perRow: 8)
        }
        if drawer != nil { return 210 }
        if p.hotCuesOn { return 250 }
        return 26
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

// MARK: - Header: the window's bar, then the modes, the link and the options

extension QSHeader {
    /// The key a slice plays from (its key index: 0 = Start Key): its typing key when mapped to
    /// them, else its note.
    static func sliceKey(_ p: QSPatch, _ i: Int) -> String {
        p.mapToKeys && i < PadKeys.padLetters.count ? PadKeys.padLetters[i] : NoteName.of(p.sliceStartKey + i)
    }
}

/// ⏻ Q-SAMPLER ?   ‹ sample ⌄ ›   A / B  ↶ ↷  •••  ✕ — the plug-in window's bar, drawn by the
/// face: it moves the window; ‹ › step the factory presets (the sample stays); ⌄ holds the
/// sample's actions and every preset.
private struct QSTitleBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject private var session: Session
    @ObservedObject var sampler: QuickSamplerInstance
    let mover: WindowMover
    @Binding var showImporter: Bool
    @Binding var showLinkImporter: Bool
    @State private var presetIndex = -1

    private var instanceID: UUID? {
        session.track(holding: sampler).flatMap { session.project.track($0)?.instrument?.instanceID }
    }

    var body: some View {
        let id = instanceID
        let on = id.flatMap { session.pluginIsOn($0) } ?? true
        ZStack {
            HStack(spacing: 2) {
                icon("power", size: 17, tint: on ? QSLook.wave : Hardware.Face.textSecondary, label: on ? "Turn Q-Sampler off" : "Turn Q-Sampler on") {
                    if let id { session.togglePluginOn(id) }
                }
                Text("Q-SAMPLER").font(.system(size: 20, weight: .bold)).foregroundStyle(Hardware.Face.textPrimary).lineLimit(1).fixedSize()
                // ?: what Q-Sampler does and how to use it (Model/PluginHelp.swift).
                HelpButton(name: "Q-SAMPLER") { [session] in
                    id.flatMap { session.pluginSource(instance: $0) }.map { PluginHelp.tip($0.0, kind: $0.1) }
                        ?? HelpTip(title: "Q-Sampler", text: "One-sample instrument: Classic, One Shot, Slice and Recorder, with Hot Cues.")
                }
                .padding(.leading, 6)
                Spacer(minLength: 8)
                Button { if !WindowMoveLatch.justMoved, let id { session.toggleCompareAB(instance: id) } } label: {
                    Text("A / B").font(.system(size: 14, weight: .bold)).foregroundStyle(Hardware.Face.textSecondary)
                        .frame(width: 56, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Compare A and B")
                icon("arrow.uturn.backward", label: "Undo") { session.undo() }
                icon("arrow.uturn.forward", label: "Redo") { session.redo() }
                Menu {
                    Button { session.tilePluginWindows() } label: { Label("Tile Windows", systemImage: "square.grid.2x2") }
                    Button { session.tuckPluginWindows() } label: { Label("Hide Windows", systemImage: "arrow.left.and.right") }
                    Button { if let id { session.togglePluginWindowFullScreen(id) } } label: {
                        Label("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 17, weight: .bold)).foregroundStyle(Hardware.Face.textSecondary)
                        .frame(width: 48, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Window options")
                icon("xmark", size: 16, tint: Hardware.Face.textPrimary, label: "Close this plug-in window") {
                    if let id { session.closePluginWindow(id) }
                }
            }
            // ‹ sample ⌄ ›, centred on the bar.
            HStack(spacing: 6) {
                icon("chevron.left", size: 14, label: "Previous preset") { step(-1) }
                Menu {
                    Section("Sample") { QSSampleItems(sampler: sampler, showImporter: $showImporter, showLinkImporter: $showLinkImporter) }
                    if let id { Section("Presets") { PluginPresetItems(instanceID: id) } }
                } label: {
                    HStack(spacing: 8) {
                        Text(sampler.patch.sampleFile == nil ? "No sample loaded" : sampler.patch.sampleName)
                            .font(.system(size: 17, weight: .semibold)).foregroundStyle(Hardware.Face.textPrimary).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Hardware.Face.textSecondary)
                    }
                    .frame(minWidth: 160, maxWidth: 320, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Sample and presets")
                icon("chevron.right", size: 14, label: "Next preset") { step(1) }
            }
            .layoutPriority(-1)
        }
        .padding(.horizontal, 10)
        .frame(height: 56)
        .background(Hardware.Face.panel)
        .contentShape(Rectangle())
        // The whole bar moves the window; a tap on a key still presses it (WindowMoveLatch).
        .simultaneousGesture(mover.gesture(.move))
        .accessibilityElement(children: .contain)
    }

    private func icon(_ name: String, size: CGFloat = 15, tint: Color = Hardware.Face.textSecondary, label: String,
                      _ action: @escaping () -> Void) -> some View {
        Button { if !WindowMoveLatch.justMoved { action() } } label: {
            Image(systemName: name).font(.system(size: size, weight: .bold)).foregroundStyle(tint)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// ‹ / ›: the factory presets one by one (the sample stays loaded).
    private func step(_ by: Int) {
        guard let id = instanceID else { return }
        let list = session.stockFactoryPresets(for: id)
        guard !list.isEmpty else { return }
        presetIndex = ((presetIndex + by) % list.count + list.count) % list.count
        session.loadStockFactoryPreset(list[presetIndex], instance: id)
    }
}

/// The sample's actions: load one, import a link, find its root key and tempo, map it to C3,
/// remove it.
private struct QSSampleItems: View {
    @ObservedObject var sampler: QuickSamplerInstance
    @Binding var showImporter: Bool
    @Binding var showLinkImporter: Bool

    var body: some View {
        Button { showImporter = true } label: { Label("Load Sample…", systemImage: "folder") }
        Button { showLinkImporter = true } label: { Label("Import Link…", systemImage: "link") }
        Button("Detect Root Key") { sampler.detectRootKey() }.disabled(sampler.sample == nil)
        Button("Detect Tempo") { sampler.detectTempoNow() }.disabled(sampler.sample == nil)
        Button("Map to \(NoteName.of(NoteName.sampleRoot))") {
            sampler.update("Root Key", { NoteName.of($0.rootKey) }) { $0.rootKey = NoteName.sampleRoot; $0.rootCents = 0; $0.sliceStartKey = 24 }
        }
        Button(role: .destructive) { sampler.removeSample() } label: { Label("Remove Sample", systemImage: "trash") }
            .disabled(sampler.patch.sampleFile == nil)
    }
}

/// The modes, Reorder / Hot Cues / MIDI, the link field, Snap Zero and the options.
struct QSHeader: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject private var session: Session
    @ObservedObject var sampler: QuickSamplerInstance
    /// No window bar above (another host): the options carry the sample's actions.
    let sampleMenu: Bool
    @Binding var showImporter: Bool
    @Binding var showLinkImporter: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { modes; tools }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) { modes }
                HStack(spacing: 8) { tools }
            }
        }
    }

    @ViewBuilder private var modes: some View {
        let p = sampler.patch
        ForEach(QSMode.allCases, id: \.rawValue) { m in
            QSPageKey(title: m.title, on: p.mode == m, tint: m == .recorder ? QSLook.record : QSLook.wave, minWidth: 104) {
                sampler.update("Mode", { $0.mode.title }) { $0.choose(m) }
            }
        }
        Spacer().frame(width: 4)
        if p.mode == .slice {
            QSPageKey(title: "Reorder", on: sampler.reorderStage != nil, tint: QSLook.mod, minWidth: 96) {
                sampler.reorderStage == nil ? sampler.openReorder() : sampler.cancelReorder()
            }
            .disabled(sampler.sample == nil)
            .accessibilityLabel(sampler.reorderStage == nil ? "Reorder the slices" : "Close Reorder without applying")
        }
        QSPageKey(title: "Hot Cues", on: p.hotCuesOn, tint: QSLook.cue, minWidth: 96) { QSHotCuePanel.toggle(sampler, session: session) }
            .accessibilityLabel(p.hotCuesOn ? "Turn Hot Cues off" : "Turn Hot Cues on")
        // MIDI: drag the slices out as a MIDI file onto a track (or tap: a region on this track).
        if p.mode == .slice, sampler.sample != nil {
            QSPageKey(title: "MIDI", on: false, minWidth: 80) { session.slicesToMIDIRegion(sampler) }
                .onDrag {
                    guard let url = sampler.sliceMIDIFile(songTempo: session.project.tempo) else { return NSItemProvider() }
                    return DragPayload(kind: .midiFile, fileURL: url).itemProvider
                }
                .accessibilityLabel("Slices to MIDI: tap for a region on this track, drag to place it")
        }
    }

    @ViewBuilder private var tools: some View {
        let p = sampler.patch
        Spacer(minLength: 8)
        QSVideoLinkField(sampler: sampler)
        QSPageKey(title: "Snap Zero", on: p.snapZeroCrossing, minWidth: 116) {
            sampler.update("Snap Zero", { $0.snapZeroCrossing ? "ON" : "OFF" }) { $0.snapZeroCrossing.toggle() }
        }
        .accessibilityLabel(p.snapZeroCrossing ? "Snap to zero crossings is on" : "Snap to zero crossings is off")
        options(p)
    }

    private func options(_ p: QSPatch) -> some View {
        Menu {
            if sampleMenu {
                Menu("Sample") { QSSampleItems(sampler: sampler, showImporter: $showImporter, showLinkImporter: $showLinkImporter) }
            }
            Menu("Functions") {
                Button("Retune") { sampler.detectRootKey() }
                Button("Initialize Synth Parameters") { sampler.resetSynthesis() }
                Button("Re-Analyze Transients and Tempo") { sampler.reanalyze() }
                Button("Clear Slice Markers") { sampler.update("Clear Slices") { $0.sliceMode = .manual; $0.slices = [] } }
                Button("Slices to MIDI Region") { session.slicesToMIDIRegion(sampler) }
                    .disabled(p.mode != .slice || sampler.sample == nil)
                Button("Import Link…") { showLinkImporter = true }
            }
            // REVERSE SLICE: each slice by its key, ticked when it plays backwards.
            if p.mode == .slice, sampler.sample != nil {
                let keyOf = p.sliceToKey
                Menu("Reverse Slice") {
                    ForEach(Array(p.sliceStarts.enumerated()), id: \.offset) { i, start in
                        let title = "\(QSHeader.sliceKey(p, keyOf.indices.contains(i) ? keyOf[i] : i)) · Slice \(i + 1)"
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
                    if !p.equalPowerCrossfade { MenuCheckedLabel("Linear") } else { Text("Linear") }
                }
                Button { sampler.update { $0.equalPowerCrossfade = true } } label: {
                    if p.equalPowerCrossfade { MenuCheckedLabel("Equal Power") } else { Text("Equal Power") }
                }
            }
            Menu("Display") {
                ForEach(QSDisplayUnits.allCases, id: \.rawValue) { units in
                    Button { sampler.update { $0.displayUnits = units } } label: {
                        if p.displayUnits == units { MenuCheckedLabel(units.title) } else { Text(units.title) }
                    }
                }
            }
            Menu("Channels") { QSChannelItems(sampler: sampler) }
            Menu("MIDI") {
                Button { sampler.update("Map to Keys") { $0.mapToKeys.toggle() } } label: {
                    if p.mapToKeys { MenuCheckedLabel("Map to Keys") } else { Text("Map to Keys") }
                }.disabled(p.mode != .slice)
                Button("Map from C1") { sampler.update("Start Key") { $0.sliceStartKey = 24 } }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold))
                .foregroundStyle(Hardware.Face.textPrimary)
                .frame(width: 82, height: QSLook.boxHeight)
                .background(RoundedRectangle(cornerRadius: QSLook.corner).fill(QSLook.box))
                .overlay(RoundedRectangle(cornerRadius: QSLook.corner).strokeBorder(QSLook.edge, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Q-Sampler options")
    }
}

/// Mono Sum / Stereo Channels (the options' Channels and the Stereo ⌄ over the waveform).
private struct QSChannelItems: View {
    @ObservedObject var sampler: QuickSamplerInstance

    var body: some View {
        let stereo = sampler.patch.displayStereo
        Button { sampler.update { $0.displayStereo = false } } label: {
            if !stereo { MenuCheckedLabel("Mono Sum") } else { Text("Mono Sum") }
        }
        Button { sampler.update { $0.displayStereo = true } } label: {
            if stereo { MenuCheckedLabel("Stereo Channels") } else { Text("Stereo Channels") }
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
    /// Slice mode: the tapped slice's card shows (the slice is `sampler.selectedSlice`).
    @Binding var sliceCard: Bool
    /// The empty waveform's Load Sample key.
    let onLoad: () -> Void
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
                RoundedRectangle(cornerRadius: 10).fill(Hardware.Face.glass)
                if sampler.recording {
                    // The take as it comes in: the real input's peaks, never a drawing of one.
                    QSRecordWave(peaks: sampler.recordPeaks, waiting: sampler.waitingForSignal, stereo: sampler.patch.displayStereo)
                        .allowsHitTesting(false)
                } else if let sample = sampler.sample {
                    QSWaveDrawing(sample: sample, window: window, gain: waveGain, sampleRate: sampler.currentSampleRate, stereo: sampler.patch.displayStereo, units: sampler.patch.displayUnits, tempo: sampler.patch.originalTempo).allowsHitTesting(false)
                    QSMarkersLayer(patch: sampler.patch, selected: sampler.selectedPad, dragging: dragging, window: window,
                                   pickedSlice: litSlice).allowsHitTesting(false)
                    QSPlayheadLayer(heads: sampler.playheads, window: window, color: Hardware.Face.textPrimary).allowsHitTesting(false)
                    if sliceCard, sampler.patch.mode == .slice, sampler.reorderStage == nil {
                        QSSliceCard(sampler: sampler, window: window, size: size) { sliceCard = false }
                    }
                } else {
                    VStack(spacing: 8) {
                        Text(sampler.patch.mode == .recorder ? "Record a sample" : "Drop a sample here")
                            .font(.system(size: 20, weight: .semibold)).foregroundStyle(Hardware.Face.textPrimary)
                        Text(sampler.patch.mode == .recorder ? "Press Record to sample the input, or load audio from Files or the Library."
                             : "Load audio from Files or Library, or paste your authorized link.")
                            .font(.system(size: 13)).foregroundStyle(Hardware.Face.textSecondary).multilineTextAlignment(.center)
                        QSPageKey(title: "Load Sample", on: true, minWidth: 120, action: onLoad).padding(.top, 4)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if let status = sampler.status ?? sampler.regionStretchStatus {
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
            .simultaneousGesture(SpatialTapGesture(count: 1).onEnded { e in pickSlice(at: e.location, size: size) })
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
        let top = QSWaveDrawing.rulerHeight
        if p.y > top - 14 && p.y < top + 24 {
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

    /// The slice lit on the waveform: the tapped one while its card shows, the picked card's
    /// in Reorder.
    private var litSlice: Int? {
        guard sampler.patch.mode == .slice, sliceCard || sampler.reorderStage != nil else { return nil }
        return sampler.selectedSlice
    }

    /// Slice mode: a tap inside the slices (not on a marker) picks that slice and shows its card;
    /// a tap outside the start / end markers closes the card.
    private func pickSlice(at pt: CGPoint, size: CGSize) {
        let p = sampler.patch
        guard p.mode == .slice, sampler.sample != nil, size.width > 0, pt.y > QSWaveDrawing.rulerHeight else { return }
        // A press on a marker, a handle or the open card is theirs.
        if let h = pick(pt, size: size) { if case .slice = h {} else { return } }
        if sliceCard, QSSliceCard.frame(p, slice: sampler.selectedSlice, window: window, size: size).contains(pt) { return }
        let f = fraction(pt.x, size.width)
        let starts = p.sliceStarts
        guard f >= p.start, f <= p.end, let i = starts.lastIndex(where: { $0 <= f }) else { sliceCard = false; return }
        if sliceCard && sampler.selectedSlice == i { return }
        sampler.selectedSlice = i
        sliceCard = true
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
/// RMS column per device pixel from the peak cache, single samples and dots when zoomed in),
/// under a ruler in the Display units (Samples, Seconds or Beats) with its grid.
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

    /// The ruler's band over the wave (caption and numbers); markers start under it.
    static let rulerHeight: CGFloat = 44

    var body: some View {
        SpectralWaveHost(buffer: sample, sampleRate: sampleRate) { mode, spectrum in
            ZStack {
                Canvas { ctx, size in
                    guard sample.frames > 0, size.width > 0, size.height > 0 else { return }
                    QSRuler.draw(&ctx, size: size, units: units, from: window.lo * seconds, to: window.hi * seconds,
                                 frames: Double(sample.frames), seconds: seconds, tempo: tempo)
                    let lanes = QSWaveDrawing.lanes(stereo: stereo && sample.wave.stereo, height: size.height)
                    if lanes.count == 2 {
                        for (lane, name) in zip(lanes, ["L", "R"]) {
                            ctx.draw(Text(name).font(.system(size: 9, weight: .bold)).foregroundColor(Hardware.Face.textSecondary),
                                     at: CGPoint(x: 10, y: lane.mid - lane.half + 8))
                        }
                    }
                }
                // The wave, drawn by the GPU (Graphics/MetalCanvas.swift).
                MetalDrawing(crayonPaper: paletteWatch.crayon) { size in
                    var list = DrawList<Color>()
                    guard sample.frames > 0, size.width > 0, size.height > 0 else { return list }
                    let lanes = QSWaveDrawing.lanes(stereo: stereo && sample.wave.stereo, height: size.height)
                    let px = 1 / max(displayScale, 1)
                    for lane in lanes {
                        list.fill(CGRect(x: 0, y: lane.mid - px / 2, width: size.width, height: px), Hardware.Face.textSecondary.opacity(0.35))
                    }
                    if lanes.count == 2 {
                        list.fill(CGRect(x: 0, y: (lanes[0].mid + lanes[1].mid) / 2 - px / 2, width: size.width, height: px), Hardware.Face.divider)
                    }
                    WaveformPainter.add(to: &list, buffer: sample, segments: window.segments(width: Double(size.width), frames: sample.frames),
                                        lanes: lanes, scale: displayScale, color: QSLook.wave, mode: mode, spectrum: spectrum, amp: { _ in gain })
                    return list
                }
            }
        }
    }

    private var seconds: Double { Double(sample.frames) / max(sampleRate, 1) }

    /// A stereo sample whose sides differ gets a left and a right lane (as audio clips do once
    /// tall enough); a mono one, one lane. The ruler keeps the top.
    static func lanes(stereo: Bool, height: CGFloat) -> [WaveLane] {
        let top = rulerHeight + 8, bottom: CGFloat = 18
        let h = max(height - top - bottom, 2)
        if stereo && h >= RegionWaveformView.splitHeight {
            let lane = h / 2
            return [WaveLane(channel: 0, mid: top + lane / 2, half: lane / 2 - 2),
                    WaveLane(channel: 1, mid: top + lane * 1.5, half: lane / 2 - 2)]
        }
        return [WaveLane(channel: -1, mid: top + h / 2, half: h / 2 - 2)]
    }
}

/// The waveform's ruler: the units' name, numbers on a round step (about one every 110 pt) and
/// their faint grid lines down through the wave.
enum QSRuler {
    /// A round step (1, 2 or 5 × a power of ten) giving about `count` steps over `span`.
    static func step(span: Double, count: Double) -> Double {
        guard span > 0, count > 0 else { return 1 }
        let raw = span / count
        let p = pow(10, floor(log10(raw)))
        for m in [1.0, 2.0, 5.0, 10.0] where m * p >= raw { return m * p }
        return 10 * p
    }

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, units: QSDisplayUnits, from: Double, to: Double,
                     frames: Double, seconds: Double, tempo: Double) {
        let toUnits: (Double) -> Double
        let caption: String
        switch units {
        case .samples: toUnits = { $0 / max(seconds, 1e-9) * frames }; caption = "SAMPLES"
        case .seconds: toUnits = { $0 }; caption = "SECONDS"
        case .beats where tempo > 0: toUnits = { $0 * tempo / 60 }; caption = "BEATS"
        case .beats: toUnits = { $0 }; caption = "SECONDS · NO TEMPO"
        }
        ctx.draw(Text(caption).font(.system(size: 9, weight: .bold)).foregroundColor(Hardware.Face.textSecondary),
                 at: CGPoint(x: 12, y: 12), anchor: .leading)
        let a = toUnits(from), b = toUnits(to)
        guard b > a else { return }
        let st = step(span: b - a, count: max(2, Double(size.width) / 110))
        let first = ceil(a / st) * st
        let decimals = st >= 1 ? (units == .seconds && st < 10 ? 1 : 0) : Int(ceil(-log10(st)))
        var v = first
        var n = 0
        while v <= b + st * 1e-6, n < 64 {
            let x = CGFloat((v - a) / (b - a)) * size.width
            ctx.fill(Path(CGRect(x: x.rounded() - 0.5, y: QSWaveDrawing.rulerHeight, width: 1, height: size.height - QSWaveDrawing.rulerHeight)),
                     with: .color(Hardware.Face.divider.opacity(0.55)))
            let shown = units == .beats && tempo > 0 ? v + 1 : v
            let label = String(format: "%.\(decimals)f", shown)
            ctx.draw(Text(label).font(.system(size: 10, design: .monospaced)).foregroundColor(Hardware.Face.textSecondary),
                     at: CGPoint(x: min(max(x, 14), size.width - 14), y: 32))
            v += st; n += 1
        }
    }
}

/// Start / end (dimming outside), fade ramps with their handles, the loop band, slice lines and
/// their key tags, the picked slice, and Hot Cue flags.
private struct QSMarkersLayer: View {
    /// A Hot Cue flag's height (along the waveform's bottom edge).
    static let cueFlagHeight: CGFloat = 18
    /// The loop band's bar along the bottom.
    static let loopBar: CGFloat = 10
    /// The top of the Hot Cue flags: on the bottom edge, or just above the loop band when it shows.
    static func cueFlagTop(height h: CGFloat, patch p: QSPatch) -> CGFloat {
        let loopBand = p.loop != .off && (p.mode == .classic || p.mode == .recorder)
        return (loopBand ? h - loopBar - 6 : h) - cueFlagHeight - 4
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
    /// The slice lit amber (its card is open, or it is Reorder's picked card).
    var pickedSlice: Int? = nil

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let top = QSWaveDrawing.rulerHeight
            let p = patch
            let ink = Hardware.Face.textPrimary
            let sx = window.x(p.start, width: w), ex = window.x(p.end, width: w)
            let shade = GraphicsContext.Shading.color(Color.black.opacity(0.42))
            if sx > 0 { ctx.fill(Path(CGRect(x: 0, y: top, width: min(sx, w), height: h - top)), with: shade) }
            if ex < w { ctx.fill(Path(CGRect(x: max(ex, 0), y: top, width: w - max(ex, 0), height: h - top)), with: shade) }
            // The loop: a soft amber over the looped part and its bar along the bottom.
            if p.loop != .off && (p.mode == .classic || p.mode == .recorder) {
                let lx = window.x(p.loopStart, width: w), rx = window.x(p.loopEnd, width: w)
                let bar = QSMarkersLayer.loopBar
                ctx.fill(Path(CGRect(x: lx, y: top, width: max(rx - lx, 1), height: h - top)), with: .color(QSLook.loop.opacity(0.08)))
                for x in [lx, rx] {
                    ctx.fill(Path(CGRect(x: x - 1, y: top, width: 2, height: h - top - 6)), with: .color(QSLook.loop.opacity(0.95)))
                }
                let band = CGRect(x: lx, y: h - bar - 6, width: max(rx - lx, 1), height: bar)
                ctx.fill(Path(roundedRect: band, cornerRadius: bar / 2), with: .color(QSLook.loop))
                for x in [lx, rx] {
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 6, y: band.midY - 6, width: 12, height: 12)), with: .color(QSLook.loop))
                }
                ctx.draw(Text(QSMarkersLayer.loopLabel(p.loop)).font(.system(size: 8, weight: .heavy)).foregroundColor(QSPadLook.readableInk(on: QSLook.loop)),
                         at: CGPoint(x: (lx + rx) / 2, y: band.midY))
            }
            // Slices: a line and a key tag each; the picked slice lit amber.
            if p.mode == .slice {
                let starts = p.sliceStarts
                if let k = pickedSlice, starts.indices.contains(k) {
                    let a = window.x(starts[k], width: w)
                    let b = window.x(k + 1 < starts.count ? starts[k + 1] : p.end, width: w)
                    ctx.fill(Path(CGRect(x: a, y: top, width: max(b - a, 1), height: h - top)), with: .color(QSLook.loop.opacity(0.28)))
                    ctx.fill(Path(CGRect(x: a - 0.75, y: top, width: 1.5, height: h - top)), with: .color(QSLook.loop))
                    ctx.fill(Path(CGRect(x: b - 0.75, y: top, width: 1.5, height: h - top)), with: .color(QSLook.loop))
                }
                let keyOf = p.sliceToKey
                for (i, s) in starts.enumerated() {
                    let x = window.x(s, width: w)
                    guard x > -60, x < w + 2 else { continue }
                    ctx.fill(Path(CGRect(x: x - 0.75, y: top, width: 1.5, height: h - top)), with: .color(ink.opacity(0.85)))
                    let lit = i == pickedSlice
                    let key = keyOf.indices.contains(i) ? keyOf[i] : i
                    let tag = "\(key + 1) · \(QSHeader.sliceKey(p, key))"
                    let text = ctx.resolve(Text(tag).font(.system(size: 10, weight: .bold)).foregroundColor(lit ? QSPadLook.readableInk(on: QSLook.loop) : ink))
                    let tw = text.measure(in: CGSize(width: 200, height: 20)).width
                    let chip = CGRect(x: x + 5, y: top + 6, width: tw + 12, height: 18)
                    ctx.fill(Path(roundedRect: chip, cornerRadius: 4), with: .color(lit ? QSLook.loop : Hardware.Face.control))
                    ctx.draw(text, at: CGPoint(x: chip.midX, y: chip.midY))
                    // A reversed slice wears an amber ◀ beside its tag (Functions › Reverse Slice).
                    if p.sliceReversed(s) {
                        ctx.draw(Text("◀").font(.system(size: 10, weight: .bold)).foregroundColor(QSLook.loop), at: CGPoint(x: chip.maxX + 8, y: chip.midY))
                    }
                }
            }
            // Fade ramps from the top corners, each with its round handle.
            let region = ex - sx
            let fi = sx + CGFloat(p.fadeIn) * region, fo = ex - CGFloat(p.fadeOut) * region
            var ramp = Path()
            ramp.move(to: CGPoint(x: sx, y: h)); ramp.addLine(to: CGPoint(x: fi, y: top))
            ramp.move(to: CGPoint(x: fo, y: top)); ramp.addLine(to: CGPoint(x: ex, y: h))
            ctx.stroke(ramp, with: .color(ink.opacity(0.75)), lineWidth: 1)
            for (x, lit) in [(fi, dragging == .fadeIn), (fo, dragging == .fadeOut)] {
                let r: CGFloat = lit ? 6 : 4.5
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: top - r, width: 2 * r, height: 2 * r)), with: .color(lit ? QSLook.wave : ink))
            }
            // Hot Cues along the bottom: the picked pad's start flag (its key) and end flag, the
            // stretch it plays tinted in its colour; with none picked, every set pad's start.
            if p.hotCuesOn {
                let fh = QSMarkersLayer.cueFlagHeight
                let flagTop = QSMarkersLayer.cueFlagTop(height: h, patch: p)
                let font = Font.system(size: 10, weight: .heavy, design: .monospaced)
                for i in QSMarkersLayer.shownPads(p, selected: selected) {
                    let look = QSPadLook(p, pad: i)
                    let x = window.x(p.hotCues[i], width: w)
                    if i == selected, let e = QSHotCues.end(of: p, pad: i) {
                        let ex = window.x(e, width: w)
                        ctx.fill(Path(CGRect(x: x, y: top, width: max(ex - x, 1), height: h - top)), with: .color(look.fill.opacity(0.16)))
                        if ex > -2, ex < w + 40 {
                            let lit = dragging == .cueEnd(i)
                            let tint = lit ? ink : look.fill
                            ctx.fill(Path(CGRect(x: ex - 0.75, y: top, width: 1.5, height: h - top)), with: .color(tint.opacity(0.9)))
                            let flag = CGRect(x: ex - 17, y: flagTop, width: 34, height: fh)
                            ctx.fill(Path(roundedRect: flag, cornerRadius: 3), with: .color(tint))
                            ctx.draw(Text("END").font(font).foregroundColor(lit ? Hardware.Face.glass : look.ink), at: CGPoint(x: flag.midX, y: flag.midY))
                        }
                    }
                    guard x > -24, x < w + 24 else { continue }
                    let lit = dragging == .cue(i)
                    let tint = lit ? ink : look.fill
                    ctx.fill(Path(CGRect(x: x - 0.75, y: top, width: 1.5, height: h - top)), with: .color(tint.opacity(0.9)))
                    let flag = CGRect(x: x - 11, y: flagTop, width: 22, height: fh)
                    ctx.fill(Path(roundedRect: flag, cornerRadius: 3), with: .color(tint))
                    ctx.draw(Text(QSHotCuePanel.padKey(i)).font(font).foregroundColor(lit ? Hardware.Face.glass : look.ink),
                             at: CGPoint(x: flag.midX, y: flag.midY))
                    // The picked pad's name beside its flag, cut off before the END flag (or the
                    // view's edge) so a long name never runs over it.
                    if i == selected, !p.cuePads[i].name.isEmpty {
                        let stop = QSHotCues.end(of: p, pad: i).map { window.x($0, width: w) - 18 } ?? w
                        let room = CGRect(x: flag.maxX + 4, y: flag.minY, width: min(stop, w) - flag.maxX - 8, height: flag.height)
                        if room.width > 12 {
                            ctx.drawLayer { layer in
                                layer.clip(to: Path(room))
                                layer.draw(Text(p.cuePads[i].name).font(.system(size: 10, weight: .semibold)).foregroundColor(ink),
                                           at: CGPoint(x: room.minX, y: room.midY), anchor: .leading)
                            }
                        }
                    }
                }
            }
            // Start / end markers with their S / E tabs.
            for (x, lit, label) in [(sx, dragging == .start, "S"), (ex, dragging == .end, "E")] {
                ctx.fill(Path(CGRect(x: x - 1, y: top, width: 2, height: h - top)), with: .color(lit ? QSLook.wave : ink))
                let mid = top + (h - top) / 2
                let tab = CGRect(x: x - 10, y: mid - 11, width: 20, height: 22)
                ctx.fill(Path(roundedRect: tab, cornerRadius: 4), with: .color(lit ? QSLook.wave : ink))
                ctx.draw(Text(label).font(.system(size: 10, weight: .heavy)).foregroundColor(Hardware.Face.glass), at: CGPoint(x: tab.midX, y: tab.midY))
            }
        }
    }
}

/// The Recorder's take as it comes in: the real input's peaks in red, on a ruler that grows
/// with the take, and the REC line where it is now.
private struct QSRecordWave: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let peaks: QSRecordPeaks
    let waiting: Bool
    let stereo: Bool

    var body: some View {
        Canvas { ctx, size in
            guard size.width > 0 else { return }
            let seconds = peaks.seconds
            let span = max(4, (seconds * 1.25 / 2).rounded(.up) * 2)
            QSRuler.draw(&ctx, size: size, units: .seconds, from: 0, to: span, frames: 1, seconds: span, tempo: 0)
            let lanes = QSWaveDrawing.lanes(stereo: stereo, height: size.height)
            let n = peaks.left.count
            let headX = CGFloat(seconds / span) * size.width
            if n > 0 {
                let perPoint = Double(n) / Double(max(headX, 1))
                for lane in lanes {
                    var path = Path()
                    var x: CGFloat = 0
                    while x < headX {
                        let a = Int(Double(x) * perPoint), b = min(max(Int(Double(x + 1) * perPoint), a + 1), n)
                        var v: Float = 0
                        for i in a..<b { v = max(v, lane.channel == 1 ? peaks.right[i] : (lane.channel == 0 ? peaks.left[i] : max(peaks.left[i], peaks.right[i]))) }
                        let hgt = CGFloat(min(v, 1)) * lane.half
                        path.addRect(CGRect(x: x, y: lane.mid - hgt, width: 1, height: max(hgt * 2, 1)))
                        x += 1
                    }
                    ctx.fill(path, with: .color(QSLook.record.opacity(0.85)))
                }
            }
            ctx.fill(Path(CGRect(x: headX - 1, y: QSWaveDrawing.rulerHeight, width: 2, height: size.height - QSWaveDrawing.rulerHeight)), with: .color(QSLook.record))
            ctx.draw(Text(waiting ? "WAITING" : "REC").font(.system(size: 10, weight: .heavy)).foregroundColor(QSLook.record),
                     at: CGPoint(x: min(max(headX, 24), size.width - 30), y: QSWaveDrawing.rulerHeight + 8))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(waiting ? "Waiting for the input to cross the threshold" : "Recording")
    }
}

/// A tapped slice's card, floating beside the slice (never over its markers): its own Pitch,
/// Fine and Speed, its stretch, Reverse slice, ✕.
private struct QSSliceCard: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance
    let window: QSWaveWindow
    let size: CGSize
    let close: () -> Void

    static let cardSize = CGSize(width: 420, height: 118)

    /// Where the card sits: low in the waveform, right of the slice if there is room, else left of
    /// it, else at the right edge.
    static func frame(_ p: QSPatch, slice: Int, window: QSWaveWindow, size: CGSize) -> CGRect {
        let starts = p.sliceStarts
        guard starts.indices.contains(slice) else { return .zero }
        let a = window.x(starts[slice], width: size.width)
        let b = window.x(slice + 1 < starts.count ? starts[slice + 1] : p.end, width: size.width)
        let w = min(cardSize.width, size.width - 16), h = cardSize.height
        let y = max(QSWaveDrawing.rulerHeight + 30, size.height - h - 12)
        let x: CGFloat
        if b + 12 + w <= size.width - 8 { x = b + 12 }
        else if a - 12 - w >= 8 { x = a - 12 - w }
        else { x = size.width - 8 - w }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    var body: some View {
        let p = sampler.patch
        let starts = p.sliceStarts
        let index = min(max(sampler.selectedSlice, 0), max(starts.count - 1, 0))
        let start = starts.isEmpty ? 0 : starts[index]
        let setting = p.slicePad(at: start)
        let key = p.keyIndex(ofSlice: index)
        let name = "Slice \(index + 1)"
        let f = Self.frame(p, slice: index, window: window, size: size)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(QSLook.loop).frame(width: 7, height: 7)
                Text("\(name) · \(QSHeader.sliceKey(p, key))").font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.Face.textPrimary)
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Hardware.Face.textSecondary)
                        .frame(width: 36, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close the slice card")
            }
            HStack(alignment: .center, spacing: 10) {
                QSRing(label: "Pitch", text: QSPadChoices.pitch(setting.pitch), normalized: (setting.pitch + 24) / 48, bipolar: true, tint: QSLook.loop,
                       diameter: 40, defaultNormalized: 0.5, step: 1.0 / 48) { n in
                    let v = (n * 48 - 24).rounded()
                    sampler.setSlicePad(start: start, name + " Pitch") { $0.pitch = v }
                }
                QSRing(label: "Fine", text: QSPadChoices.fine(setting.fine), normalized: (setting.fine + 50) / 100, bipolar: true, tint: QSLook.loop,
                       diameter: 40, defaultNormalized: 0.5) { n in
                    let v = n * 100 - 50
                    sampler.setSlicePad(start: start, name + " Fine") { $0.fine = v }
                }
                QSRing(label: "Speed", text: String(format: "%.2f×", setting.time.speed), normalized: log(setting.time.speed / 0.25) / log(16), tint: QSLook.loop,
                       diameter: 40, defaultNormalized: 0.5) { n in
                    let v = 0.25 * pow(16, min(max(n, 0), 1))
                    sampler.setSlicePad(start: start, name + " Speed") { $0.time.speed = v }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Menu {
                        ForEach(QSTimeMode.allCases, id: \.self) { mode in
                            Button { sampler.setSlicePad(start: start, name + " Stretch") { $0.time.mode = mode } } label: {
                                if setting.time.mode == mode { MenuCheckedLabel(mode.title) } else { Text(mode.title) }
                            }
                        }
                    } label: {
                        Text("Stretch \(setting.time.mode.shortTitle) ⌄")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.Face.textPrimary)
                            .padding(.horizontal, 10).frame(minHeight: 30)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.Face.control))
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Stretch")
                    .accessibilityValue(setting.time.mode.title)
                    Button { sampler.update("Reverse Slice") { $0.toggleSliceReverse(start) } } label: {
                        Text(p.sliceReversed(start) ? "◀ Reversed" : "Reverse slice")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(p.sliceReversed(start) ? QSLook.loop : Hardware.Face.textPrimary)
                            .padding(.horizontal, 10).frame(minHeight: 30)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.Face.control))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .frame(width: f.width, height: f.height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Hardware.Face.popover))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(QSLook.loop.opacity(0.5), lineWidth: 1))
        .environmentObject(sampler)
        .offset(x: f.minX, y: f.minY)
        .transition(.opacity)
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
        HStack(spacing: 8) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(Hardware.Face.glass)
                    // The whole sample, drawn by the GPU (Graphics/MetalCanvas.swift).
                    MetalDrawing { size in
                        var list = DrawList<Color>()
                        if let sample = sampler.sample, sample.frames > 0, size.width > 0 {
                            let lane = WaveLane(channel: -1, mid: size.height / 2, half: size.height / 2 - 4)
                            WaveformPainter.add(to: &list, buffer: sample, segments: QSWaveWindow().segments(width: Double(size.width), frames: sample.frames),
                                                lanes: [lane], scale: displayScale, color: Hardware.Face.textSecondary)
                        }
                        return list
                    }
                    Canvas { ctx, size in
                        if let sample = sampler.sample, sample.frames > 0 {
                            let box = CGRect(x: CGFloat(window.lo) * size.width, y: 1,
                                             width: max(CGFloat(window.span) * size.width, 3), height: size.height - 2)
                            ctx.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(QSLook.wave.opacity(0.12)))
                            ctx.stroke(Path(roundedRect: box, cornerRadius: 4), with: .color(Hardware.Face.textSecondary), lineWidth: 1.5)
                        }
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(QSLook.edge, lineWidth: 1))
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
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Sample overview")
                .accessibilityValue(String(format: "Showing %.0f%% of the sample", window.span * 100))
            }
            zoomKey("−", "Zoom Out") { zoom(0.5) }
            zoomKey("+", "Zoom In") { zoom(2) }
            zoomKey("Fit", "Fit the whole sample", width: 62) { window = QSWaveWindow(); waveGain = 1 }
        }
    }

    private func zoomKey(_ title: String, _ label: String, width: CGFloat = 40, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 14, weight: .medium))
                .foregroundStyle(Hardware.Face.textPrimary)
                .frame(width: width, height: 34)
                .background(RoundedRectangle(cornerRadius: QSLook.corner).fill(QSLook.box))
                .overlay(RoundedRectangle(cornerRadius: QSLook.corner).strokeBorder(QSLook.edge, lineWidth: 1))
                .contentShape(Rectangle().inset(by: -4))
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

/// HOT CUES: sixteen pads laid out as their keys sit (Z X C V on the bottom row, 1 2 3 4 on top;
/// Model/PadKeys.swift), with Live / Stop, Cue Key, Learn MIDI and Clear Cues beside them and the
/// picked pad's editor on the right. Live plays the whole sample; while anything plays, an empty
/// pad drops its cue (and a slice marker) where the playhead is, and the sound carries on. A set
/// pad plays from its cue to its end, and the next pad cuts it. Pressing a pad (finger or key)
/// picks it: the waveform then shows only that pad's start and end flags (drag them), and holding
/// its key with ← / → moves its start, ⇧← / ⇧→ its end. Two-finger tap or right-click a pad for
/// its menu. The rules are `QSHotCues` and `QSPadSettings` (Engine/QuickSamplerDSP.swift).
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

    /// The Hot Cues key: turning them off first leaves MIDI learn for this sampler's pads.
    static func toggle(_ sampler: QuickSamplerInstance, session: Session) {
        if sampler.patch.hotCuesOn,
           let trackID = session.track(holding: sampler),
           session.hotCueMIDILearn?.instance == session.project.track(trackID)?.instrument?.instanceID {
            session.toggleHotCueMIDILearn(sampler)
        }
        sampler.update("Hot Cues", { $0.hotCuesOn ? "ON" : "OFF" }) { $0.hotCuesOn.toggle() }
    }

    var body: some View {
        let p = sampler.patch
        let instrumentID = session.track(holding: sampler).flatMap { session.project.track($0)?.instrument?.instanceID }
        let learning = instrumentID != nil && session.hotCueMIDILearn?.instance == instrumentID
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(QSLook.cue).frame(width: 7, height: 7)
                QSLook.caption("Hot Cues")
                Text("Live cue capture: tap an empty pad while the sample plays").font(.system(size: 11)).foregroundStyle(Hardware.Face.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            HStack(alignment: .top, spacing: 16) {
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
                .frame(width: 330)
                controls(p, learning: learning)
                    .frame(width: 168)
                Group {
                    if let pad = sampler.selectedPad, pad >= 0, pad < QSHotCues.count {
                        QSPadEditor(sampler: sampler, pad: pad, onRename: rename)
                    } else {
                        Text("Live plays the sample. Tap an empty pad while it plays to drop a cue and a slice marker there; the sound keeps going. Tap a set pad to play it and edit it here.")
                            .font(.system(size: 12)).foregroundStyle(Hardware.Face.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .background(RoundedRectangle(cornerRadius: 10).fill(QSLook.box))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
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

    @ViewBuilder private func controls(_ p: QSPatch, learning isLearning: Bool) -> some View {
        let live = sampler.deckPad != nil
        VStack(alignment: .leading, spacing: 10) {
            QSPageKey(title: live ? "■  Stop" : "▶  Live", on: live, tint: QSLook.cue, minWidth: 168) { sampler.toggleLive() }
                .accessibilityLabel(live ? "Stop the sample" : "Live: play the sample to drop cues")
                .disabled(sampler.sample == nil)
            QSMenuField(caption: "Cue Key", value: NoteName.of(p.cueStartKey), width: 168) {
                QSNoteMenuItems(current: p.cueStartKey, range: 0...(127 - QSHotCues.count + 1)) { n in
                    sampler.update("Cue Key", { NoteName.of($0.cueStartKey) }) { $0.cueStartKey = n }
                }
            }
            QSPageKey(title: isLearning ? "Exit Learn MIDI" : "Learn MIDI", on: isLearning, tint: QSLook.cue, minWidth: 168) {
                session.toggleHotCueMIDILearn(sampler)
            }
            .accessibilityLabel(isLearning ? "Exit Hot Cue MIDI learn" : "Learn MIDI controller pads for Hot Cues")
            .disabled(session.track(holding: sampler) == nil)
            QSPageKey(title: "Clear Cues", on: false, minWidth: 168) { sampler.clearAllCues() }
                .disabled(!p.hotCues.contains(where: QSHotCues.isSet))
            if isLearning, let learning = session.hotCueMIDILearn {
                Text(learning.targetPad.map { "Hot Cue \($0 + 1) picked · press its MIDI controller pad." }
                     ?? "Pick an onscreen pad, then press its MIDI controller pad.")
                    .font(.system(size: 11)).foregroundStyle(Hardware.Face.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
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

/// The picked pad's editor: its name, key and colour, where it starts and ends, Trigger / Hold,
/// its Pitch, Fine, Filter, Attack, Release and Speed rings and its stretch.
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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 3).fill(look.fill).frame(width: 14, height: 14)
                Text(QSHotCuePanel.title(p, pad)).font(.system(size: 14, weight: .semibold)).foregroundStyle(Hardware.Face.textPrimary).lineLimit(1)
                Text("Key " + QSHotCuePanel.padKey(pad)).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(Hardware.Face.textSecondary)
                Spacer(minLength: 4)
                QSPageKey(title: "Rename", on: false, minWidth: 76) { onRename(pad) }
                Menu { QSPadMenuColors(sampler: sampler, pad: pad) } label: {
                    QSValueText(text: QSPadChoices.colorName(s.color), chevron: true)
                        .frame(width: 104, height: QSLook.boxHeight)
                        .background(RoundedRectangle(cornerRadius: QSLook.corner).fill(QSLook.box))
                        .overlay(RoundedRectangle(cornerRadius: QSLook.corner).strokeBorder(QSLook.edge, lineWidth: 1))
                }
                .accessibilityLabel("Pad colour")
            }
            if let stop = QSHotCues.end(of: p, pad: pad) {
                let endCaption = QSHotCues.isSet(s.end) ? "End" : (stop < p.end ? "End · next cue" : "End · end marker")
                HStack(alignment: .bottom, spacing: 8) {
                    nudgeField("Start", sampler.seconds(p.hotCues[pad]), .start)
                    nudgeField(endCaption, sampler.seconds(stop), .end)
                    QSField(caption: "Playback", width: 150) {
                        HStack(spacing: 0) {
                            segment("Trigger", on: !s.hold) { sampler.setPad(pad, n + " Playback", { $0.hold ? "HOLD" : "TRIGGER" }) { $0.hold = false } }
                            segment("Hold", on: s.hold) { sampler.setPad(pad, n + " Playback", { $0.hold ? "HOLD" : "TRIGGER" }) { $0.hold = true } }
                        }
                    }
                }
            } else {
                Text("Empty. Press Live, then tap this pad while the sample plays to drop its cue.")
                    .font(.system(size: 11)).foregroundStyle(Hardware.Face.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 6) {
                    QSRing(label: "Pitch", text: QSPadChoices.pitch(s.pitch), normalized: (s.pitch + 24) / 48, bipolar: true, tint: look.fill,
                           diameter: 42, defaultNormalized: 0.5, step: 1.0 / 48) { v in
                        let value = (v * 48 - 24).rounded()
                        sampler.setPad(pad, n + " Pitch", { QSPadChoices.pitch($0.pitch) }) { $0.pitch = value }
                    }
                    QSRing(label: "Fine", text: QSPadChoices.fine(s.fine), normalized: (s.fine + 50) / 100, bipolar: true, tint: look.fill,
                           diameter: 42, defaultNormalized: 0.5) { v in
                        sampler.setPad(pad, n + " Fine", { QSPadChoices.fine($0.fine) }) { $0.fine = v * 100 - 50 }
                    }
                    QSRing(label: "Filter", text: QSPadChoices.filter(s.filter), normalized: (s.filter + 1) / 2, bipolar: true, tint: look.fill,
                           diameter: 42, defaultNormalized: 0.5) { v in
                        sampler.setPad(pad, n + " Filter", { QSPadChoices.filter($0.filter) }) { $0.filter = v * 2 - 1 }
                    }
                    QSRing(label: "Attack", text: QSFormat.time(s.attack), normalized: QSPadEditor.logNorm(s.attack, 0.0001, 2), tint: look.fill,
                           diameter: 42, defaultNormalized: QSPadEditor.logNorm(QSPadSettings().attack, 0.0001, 2)) { v in
                        sampler.setPad(pad, n + " Attack", { QSFormat.time($0.attack) }) { $0.attack = QSPadEditor.logValue(v, 0.0001, 2) }
                    }
                    QSRing(label: "Release", text: QSFormat.time(s.release), normalized: QSPadEditor.logNorm(s.release, 0.001, 5), tint: look.fill,
                           diameter: 42, defaultNormalized: QSPadEditor.logNorm(QSPadSettings().release, 0.001, 5)) { v in
                        sampler.setPad(pad, n + " Release", { QSFormat.time($0.release) }) { $0.release = QSPadEditor.logValue(v, 0.001, 5) }
                    }
                    QSRing(label: "Speed", text: String(format: "%.2f×", s.time.speed), normalized: QSPadEditor.logNorm(s.time.speed, 0.25, 4), tint: look.fill,
                           diameter: 42, defaultNormalized: 0.5) { v in
                        sampler.setPad(pad, n + " Speed", { String(format: "%.2f×", $0.time.speed) }) { $0.time.speed = QSPadEditor.logValue(v, 0.25, 4) }
                    }
                    QSMenuField(caption: "Stretch", value: s.time.mode.shortTitle, width: 170) {
                        ForEach(QSTimeMode.allCases, id: \.self) { mode in
                            Button { sampler.setPad(pad, n + " Stretch", { $0.time.mode.title }) { $0.time.mode = mode } } label: {
                                if s.time.mode == mode { MenuCheckedLabel(mode.title) } else { Text(mode.title) }
                            }
                        }
                    }
                    .padding(.top, 8)
                }
            }
            Text("Drag the pad's flags on the waveform, or hold its key with ← → to move the start and ⇧← ⇧→ the end. Trigger plays to the end (Release fades it out); Hold plays while held.")
                .font(.system(size: 11)).foregroundStyle(Hardware.Face.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(QSLook.box))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(look.fill.opacity(0.7), lineWidth: 1))
    }

    /// A log range as 0 … 1 and back (times and speed turn evenly across their decades).
    static func logNorm(_ v: Double, _ lo: Double, _ hi: Double) -> Double { log(min(max(v, lo), hi) / lo) / log(hi / lo) }
    static func logValue(_ n: Double, _ lo: Double, _ hi: Double) -> Double { lo * pow(hi / lo, min(max(n, 0), 1)) }

    /// A captioned time with − / + steps: a 400th of what the waveform shows, one undo step each.
    private func nudgeField(_ caption: String, _ value: String, _ edge: QSHotCues.Edge) -> some View {
        QSField(caption: caption, width: 150) {
            HStack(spacing: 0) {
                stepKey("minus", "Move \(caption) earlier") { sampler.nudgePad(pad, edge, steps: -1); sampler.endPadNudge() }
                Text(value).font(.system(size: 12, design: .monospaced)).foregroundStyle(Hardware.Face.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
                stepKey("plus", "Move \(caption) later") { sampler.nudgePad(pad, edge, steps: 1); sampler.endPadNudge() }
            }
        }
    }

    private func stepKey(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(Hardware.Face.textSecondary)
                .frame(width: 36, height: QSLook.boxHeight).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func segment(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? QSLook.cue : Hardware.Face.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: QSLook.corner - 2).fill(on ? Hardware.Face.control : Color.clear).padding(3))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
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
        .brightness(down ? -0.1 : 0)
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

// MARK: - The parameter row over the waveform (depends on the mode)

/// One row of captioned boxes: the Recorder's take controls, or Slice's slicing, then how the
/// sample plays (root, tune, direction, loop, tempo, speed), and the channel view on the right.
struct QSParamRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance

    var body: some View {
        let p = sampler.patch
        HStack(alignment: .bottom, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 8) {
                    switch p.mode {
                    case .slice: sliceFields(p)
                    case .recorder: recorderFields(p)
                    case .classic, .oneShot: EmptyView()
                    }
                    if p.mode != .slice {
                        QSMenuField(caption: "Root Key", value: NoteName.of(p.rootKey), width: 92) {
                            QSNoteMenuItems(current: p.rootKey) { n in sampler.update("Root Key", { NoteName.of($0.rootKey) }) { $0.rootKey = n } }
                        }
                        let tune = QSAuto.rootCents.spec
                        QSDragField(caption: "Tune", text: tune.formatted(p.rootCents), width: 84, normalized: tune.normalized(p.rootCents),
                                    defaultNormalized: tune.normalized(tune.defaultValue)) { n in
                            sampler.update("Root Tune", { QSAuto.rootCents.spec.formatted($0.rootCents) }) { $0.rootCents = tune.denormalized(n) }
                        }
                    }
                    QSMenuField(caption: "Playback", value: p.reverse ? "Reverse" : "Forward", width: 112) {
                        ForEach([false, true], id: \.self) { rev in
                            Button { sampler.update("Playback", { $0.reverse ? "Reverse" : "Forward" }) { $0.reverse = rev } } label: {
                                if p.reverse == rev { MenuCheckedLabel(rev ? "Reverse" : "Forward") } else { Text(rev ? "Reverse" : "Forward") }
                            }
                        }
                    }
                    if p.mode == .classic || p.mode == .recorder {
                        QSMenuField(caption: "Loop", value: p.loop.title, tint: p.loop == .off ? nil : QSLook.loop, width: 112) {
                            ForEach(QSLoopMode.allCases, id: \.rawValue) { m in
                                Button { sampler.pickLoop(m) } label: {
                                    if p.loop == m { MenuCheckedLabel(m.title) } else { Text(m.title) }
                                }
                            }
                        }
                        // Freeze melts across the loop itself: no crossfade box.
                        if p.loop.repeats {
                            let fade = QSAuto.loopCrossfade.spec
                            QSDragField(caption: "X-Fade", text: fade.formatted(p.loopCrossfade), tint: QSLook.loop, width: 84,
                                        normalized: fade.normalized(p.loopCrossfade), defaultNormalized: fade.normalized(fade.defaultValue)) { n in
                                sampler.update("Loop Crossfade", { QSAuto.loopCrossfade.spec.formatted($0.loopCrossfade) }) { $0.loopCrossfade = fade.denormalized(n) }
                            }
                        }
                    }
                    if p.mode == .slice {
                        QSToggleField(caption: "Map to Keys", on: p.mapToKeys, width: 96) {
                            sampler.update("Map to Keys", { $0.mapToKeys ? "ON" : "OFF" }) { $0.mapToKeys.toggle() }
                        }
                    }
                    QSToggleField(caption: "Follow Tempo", on: p.followTempo, width: 100) {
                        sampler.update("Follow Tempo", { $0.followTempo ? "ON" : "OFF" }) { $0.followTempo.toggle() }
                    }
                    QSBPMField(sampler: sampler)
                    QSMenuField(caption: "Speed", value: QSSpeed.names[p.speed] + "×", width: 84) {
                        ForEach(QSSpeed.names.indices, id: \.self) { i in
                            Button { sampler.update("Speed", { QSSpeed.names[$0.speed] + "×" }) { $0.speed = i } } label: {
                                if p.speed == i { MenuCheckedLabel(QSSpeed.names[i] + "×") } else { Text(QSSpeed.names[i] + "×") }
                            }
                        }
                    }
                    .opacity(p.followTempo ? 1 : 0.45)
                }
                .padding(.vertical, 1)
            }
            Menu { QSChannelItems(sampler: sampler) } label: {
                QSValueText(text: p.displayStereo ? "Stereo" : "Mono", chevron: true)
                    .frame(width: 104, height: QSLook.boxHeight)
                    .background(RoundedRectangle(cornerRadius: QSLook.corner).fill(QSLook.box))
                    .overlay(RoundedRectangle(cornerRadius: QSLook.corner).strokeBorder(QSLook.edge, lineWidth: 1))
            }
            .accessibilityLabel("Waveform channels")
            .accessibilityValue(p.displayStereo ? "Stereo Channels" : "Mono Sum")
        }
    }

    @ViewBuilder private func sliceFields(_ p: QSPatch) -> some View {
        QSMenuField(caption: "Slice Mode", value: p.sliceMode.title, width: 118) {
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
            QSDragField(caption: "Sensitivity", text: String(format: "%.0f", p.sliceSensitivity), width: 96,
                        normalized: p.sliceSensitivity / 100, defaultNormalized: 0.5, step: 0.01) { n in
                sampler.update("Sensitivity", { String(format: "%.0f · %d slices", $0.sliceSensitivity, $0.sliceStarts.count) }) { $0.sliceSensitivity = (n * 100).rounded() }
            }
        case .beat:
            QSMenuField(caption: "Division", value: QSDivision.names[p.sliceDivision], width: 92) {
                ForEach(QSDivision.names.indices, id: \.self) { i in
                    Button { sampler.update("Division", { QSDivision.names[$0.sliceDivision] }) { $0.sliceDivision = i } } label: {
                        if p.sliceDivision == i { MenuCheckedLabel(QSDivision.names[i]) } else { Text(QSDivision.names[i]) }
                    }
                }
            }
        case .manual:
            QSField(caption: "Edit", width: 150) {
                QSValueText(text: "Double-tap · hold")
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Double-tap the waveform to add a slice, hold a slice line to remove it")
        case .equal:
            QSDragField(caption: "Slices", text: "\(p.sliceCount)", width: 80, normalized: Double(p.sliceCount - 2) / Double(QSPatch.maxSlices - 2),
                        defaultNormalized: 14.0 / Double(QSPatch.maxSlices - 2), step: 1.0 / Double(QSPatch.maxSlices - 2)) { n in
                let count = 2 + Int((min(max(n, 0), 1) * Double(QSPatch.maxSlices - 2)).rounded())
                sampler.update("Slices", { "\($0.sliceCount)" }) { $0.sliceCount = count }
            }
        }
        QSMenuField(caption: "Start Key", value: NoteName.of(p.sliceStartKey), width: 92) {
            QSNoteMenuItems(current: p.sliceStartKey) { n in sampler.update("Start Key", { NoteName.of($0.sliceStartKey) }) { $0.sliceStartKey = n } }
        }
        QSToggleField(caption: "Gate", on: p.sliceGate, width: 72) {
            sampler.update("Gate", { $0.sliceGate ? "ON" : "OFF" }) { $0.sliceGate.toggle() }
        }
        QSActionField(caption: "Re-slice", systemImage: "arrow.triangle.2.circlepath", width: 76, label: "Re-slice the sample now") { sampler.resliceNow() }
    }

    @ViewBuilder private func recorderFields(_ p: QSPatch) -> some View {
        QSField(caption: "Record", width: 112) {
            Button { sampler.toggleRecording() } label: {
                HStack(spacing: 6) {
                    Image(systemName: sampler.recording ? "stop.fill" : "record.circle").font(.system(size: 13, weight: .bold))
                    Text(sampler.recording ? (sampler.waitingForSignal ? "Waiting" : String(format: "%.1f s", sampler.recordedSeconds)) : "Record")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(QSLook.record)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(sampler.recording ? "Stop recording" : "Record")
        }
        QSToggleField(caption: "Arm", on: sampler.armed, onText: "Armed", width: 80) { sampler.armed.toggle() }
        QSDragField(caption: "Threshold", text: QSFormat.db(sampler.recordThreshold), width: 92,
                    normalized: (sampler.recordThreshold + 60) / 60, defaultNormalized: 20.0 / 60) { n in
            sampler.recordThreshold = (n * 60 - 60).rounded()
        }
        QSField(caption: "Input", width: 110) {
            GeometryReader { g in
                let level = CGFloat(min(max((Gain.decibels(fromLinear: Double(sampler.inputLevel)) + 60) / 60, 0), 1))
                let mark = CGFloat((sampler.recordThreshold + 60) / 60)
                ZStack(alignment: .leading) {
                    Capsule().fill(Hardware.Face.control).frame(height: 6)
                    Capsule().fill(level > 0.95 ? QSLook.record : QSLook.cue).frame(width: max(g.size.width * level, 0), height: 6)
                    Rectangle().fill(Hardware.Face.textSecondary).frame(width: 1.5, height: 12).offset(x: g.size.width * mark - 0.75)
                }
                .frame(maxHeight: .infinity)
            }
            .padding(.horizontal, 10)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Input level")
            .accessibilityValue(QSFormat.db(Gain.decibels(fromLinear: Double(sampler.inputLevel))))
        }
    }
}

/// SAMPLE BPM: drags up / down from 40 to 300 (tenths), double-tap for 120; "–" until known.
private struct QSBPMField: View {
    @ObservedObject var sampler: QuickSamplerInstance

    var body: some View {
        let p = sampler.patch
        let bpm = p.originalTempo > 0 ? p.originalTempo : 120
        QSDragField(caption: "Sample BPM", text: p.originalTempo > 0 ? String(format: "%.1f", p.originalTempo) : "–", width: 96,
                    normalized: (bpm - 40) / 260, defaultNormalized: 80.0 / 260, step: 0.1 / 260) { n in
            let v = ((40 + min(max(n, 0), 1) * 260) * 10).rounded() / 10
            sampler.update("Sample Tempo", { QSFormat.bpm($0.originalTempo) }) { $0.originalTempo = v }
        }
    }
}

/// Under the zoom bar when nothing else is open: what the sample is (tempo and key, or its
/// slices and their keys) on the left, how to work the waveform on the right.
private struct QSInfoLine: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance

    static func summary(_ p: QSPatch) -> String {
        if p.mode == .slice {
            let n = p.sliceStarts.count
            guard n > 0 else { return "No slices yet" }
            let keys = (0..<min(n, 8)).map { QSHeader.sliceKey(p, $0) }
            let letters = keys.prefix(4).joined(separator: " ") + (keys.count > 4 ? " / " + keys.dropFirst(4).joined(separator: " ") : "")
            let range = "\(NoteName.of(p.sliceStartKey))–\(NoteName.of(min(p.sliceStartKey + n - 1, 127)))"
            return "\(n) slice\(n == 1 ? "" : "s") · \(range)" + (letters.isEmpty ? "" : " · " + letters)
        }
        var parts = ["BPM " + (p.originalTempo > 0 ? String(format: "%.1f", p.originalTempo) : "–")]
        if let key = p.detectedKeyLabel { parts.append("Detected key " + key) }
        return parts.joined(separator: " · ")
    }

    static func hints(_ p: QSPatch) -> String {
        if p.mode == .slice {
            return p.sliceMode == .manual ? "Double-tap add • Hold remove • Drag marker" : "Tap a slice for its card • Drag marker"
        }
        return "Start / End · Fade handles · Zoom"
    }

    var body: some View {
        let p = sampler.patch
        HStack {
            Text(sampler.sample == nil ? "No sample loaded" : QSInfoLine.summary(p))
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Hardware.Face.textPrimary).lineLimit(1)
            Spacer(minLength: 12)
            Text(QSInfoLine.hints(p)).font(.system(size: 12)).foregroundStyle(Hardware.Face.textSecondary).lineLimit(1)
        }
        .frame(minHeight: 22)
    }
}

/// The face's foot: the root key, rate and channels on the left, the drawer keys on the right.
private struct QSFooter: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance
    @Binding var drawer: QSDrawer?

    var body: some View {
        let p = sampler.patch
        let rate = sampler.currentSampleRate
        let stereo = sampler.sample?.wave.stereo ?? false
        let root = p.mode == .slice ? NoteName.of(p.sliceStartKey) + " · start key" : NoteName.of(p.rootKey) + " · root key"
        HStack(spacing: 8) {
            Text("\(root) · \(Int((rate / 1000).rounded())) kHz · \(stereo ? "Stereo" : "Mono")")
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Hardware.Face.textSecondary).lineLimit(1)
                .layoutPriority(-1)
            Spacer(minLength: 8)
            ForEach(QSDrawer.allCases, id: \.self) { d in
                QSPageKey(title: d.title, on: drawer == d, tint: d.tint, minWidth: 72) {
                    drawer = drawer == d ? nil : d
                }
                .accessibilityLabel(drawer == d ? "Close \(d.title)" : "Open \(d.title)")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .background(Hardware.Face.panel)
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

/// The provider's official page opens only after an explicit Preview action. Safari owns
/// playback and its controls; the sampler never accesses page scripts, media URLs or bytes.
private struct QSPlaybackPage: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct QSPlaybackBrowser: UIViewControllerRepresentable {
    let page: QSPlaybackPage
    let onDone: () -> Void

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let onDone: () -> Void
        init(onDone: @escaping () -> Void) { self.onDone = onDone }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { onDone() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: page.url)
        controller.delegate = context.coordinator
        controller.dismissButtonStyle = .done
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

/// IMPORT LINK: a direct downloadable audio / video link (or an authorized original
/// file from Photos or Files) saved as WAV, analysed for BPM and key, and sliced across the keys.
/// A previously imported local sample is reusable. Recognized video pages instead offer
/// an explicit official playback preview, separate from the sample import.
private struct QSLinkImport: View {
    @SessionRef private var session: Session
    @ObservedObject var sampler: QuickSamplerInstance
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var preview: QSPlaybackPage?
    @State private var photo: PhotosPickerItem?
    @State private var picking = false
    @State private var job: Job?
    @State private var error: String?

    private struct Job: Identifiable {
        enum Source { case link(URL), lookup(String), file(URL), photos(PhotosPickerItem) }
        let source: Source
        let revision: Int
        let projectID: UUID
        let videoID: String?
        let id = UUID()
    }

    private var typedURL: URL? { SampleLink.url(link) }
    private var previewURL: URL? { typedURL.flatMap(SampleLink.playbackPreview) }
    private var savedVideoID: String? {
        guard previewURL != nil, let url = typedURL, let id = SampleLink.videoID(url),
              SampleLinkImport.remembered(id) != nil else { return nil }
        return id
    }
    private var providerPage: Bool { typedURL.map(SampleLink.playbackProvider) ?? false }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Video or direct media link", text: $link)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if let url = previewURL {
                        Button { preview = QSPlaybackPage(url: url) } label: {
                            Label("Preview video", systemImage: "play.circle")
                        }
                        if let id = savedVideoID {
                            Button("Use saved local sample") { start(.lookup(id)) }
                        }
                    } else if !providerPage {
                        Button("Import and slice") { submit() }.disabled(typedURL == nil)
                    } else {
                        Text("This playback link does not identify a supported video.").foregroundStyle(.secondary)
                    }
                } footer: {
                    Text(providerPage
                         ? "Preview plays the official video without adding audio to the sampler. To sample your own media, choose its original file below."
                         : "Paste an authorized direct audio or video file link. Audio is saved as uncompressed WAV at the original rate and channel count.")
                }
                if let error { Text(error).accessibilityLabel("Import error. " + error) }
                Section("Import an original file") {
                    PhotosPicker(selection: $photo, matching: .videos, preferredItemEncoding: .current) {
                        Label("Choose video from Photos", systemImage: "photo")
                    }
                    Button("Choose audio or video from Files") { picking = true }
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
            .sheet(item: $preview) { page in
                QSPlaybackBrowser(page: page) { preview = nil }
            }
            .onChange(of: link) { _ in error = nil }
        }
    }

    private func submit() {
        guard let url = typedURL, !SampleLink.playbackProvider(url) else {
            error = "Choose a direct media link or preview the video."; return
        }
        start(.link(url))
    }

    private func start(_ source: Job.Source) {
        error = nil
        let associatedID: String?
        switch source {
        case .lookup(let id): associatedID = id
        case .file, .photos:
            associatedID = previewURL == nil ? nil : typedURL.flatMap(SampleLink.videoID)
        case .link: associatedID = nil
        }
        job = Job(source: source, revision: sampler.linkImportRevision, projectID: session.project.id, videoID: associatedID)
    }

    @MainActor private func run(_ request: Job) async {
        let revision = request.revision
        let projectID = request.projectID
        let associatedID = request.videoID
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
            guard job?.id == request.id, session.project.id == projectID else { return }
            guard try await sampler.loadLinkedSample(fileName: sound.file, name: sound.name,
                                                     revision: revision, projectID: projectID) else {
                throw SampleLinkImport.Failure("The sampler or source changed before import completed. Try again in the active sampler.")
            }
            if let associatedID { SampleLinkImport.remember(sound, for: associatedID) }
            created = nil
            dismiss()
        } catch let problem {
            if !Task.isCancelled, job?.id == request.id, session.project.id == projectID { error = problem.localizedDescription }
        }
    }
}

// MARK: - Video Links (the header's field and the Import Link sheet share one loader)

/// Load existing authorized local media, or convert a direct media endpoint to WAV.
/// Official playback-page preview is a separate user action, never a sample source.
private enum QSLinkLoader {
    /// `temporary`: the file was made for this load (removed if the load doesn't happen).
    @MainActor static func sound(videoID id: String) async throws -> (sound: SampleLinkImport.Sound, temporary: Bool) {
        if let cached = SampleLinkImport.remembered(id) { return (cached, false) }
        throw SampleLinkImport.Failure(SampleLink.originalFileMessage)
    }

    @MainActor static func sound(direct url: URL) async throws -> SampleLinkImport.Sound {
        try await SampleLinkImport.download(url)
    }
}

/// The header's Video Links field: Return or the action button previews recognized playback
/// pages, or imports/slices a direct media file. Busy state locks only the direct import.
private struct QSVideoLinkField: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @SessionRef private var session: Session
    @ObservedObject var sampler: QuickSamplerInstance
    @State private var link = ""
    private struct Request: Identifiable {
        let id = UUID()
        let url: URL
        let revision: Int
        let projectID: UUID
    }
    @State private var request: Request?
    @State private var preview: QSPlaybackPage?
    @FocusState private var focused: Bool

    private var typedURL: URL? { SampleLink.url(link) }
    private var previewURL: URL? { typedURL.flatMap(SampleLink.playbackPreview) }
    private var busy: Bool { request != nil || preview != nil }
    private var ready: Bool { !busy && typedURL != nil }

    var body: some View {
        HStack(spacing: 6) {
            TextField("Paste a link", text: $link)
                .font(.system(size: 13)).foregroundStyle(Hardware.Face.textPrimary)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.go).focused($focused)
                .onSubmit { load() }
                .disabled(busy)
                .accessibilityLabel("Video or sound link")
            ZStack {
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Button { load() } label: {
                        Image(systemName: previewURL == nil ? "arrow.down" : "play.fill").font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(ready ? QSLook.wave : Hardware.Face.textSecondary)
                            .frame(width: 34, height: QSLook.boxHeight).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!ready)
                    .accessibilityLabel(previewURL == nil ? "Load the link's audio" : "Preview video")
                }
            }
            .frame(width: 34, height: QSLook.boxHeight)
        }
        .padding(.leading, 12).padding(.trailing, 2)
        .frame(minWidth: 180, idealWidth: 260, maxWidth: 300, minHeight: QSLook.boxHeight)
        .background(RoundedRectangle(cornerRadius: QSLook.corner).fill(QSLook.box))
        .overlay(RoundedRectangle(cornerRadius: QSLook.corner).strokeBorder(focused ? QSLook.wave : QSLook.edge, lineWidth: 1))
        .task(id: request?.id) { if let request { await run(request) } }
        .onDisappear { request = nil }
        .sheet(item: $preview) { page in
            QSPlaybackBrowser(page: page) { preview = nil }
        }
    }

    private func load() {
        guard ready, let url = typedURL else { return }
        focused = false
        if let playbackURL = SampleLink.playbackPreview(url) {
            preview = QSPlaybackPage(url: playbackURL)
            return
        }
        guard !SampleLink.playbackProvider(url) else {
            session.flash("LINK: USE A VIDEO PAGE OR IMPORT AN AUTHORIZED ORIGINAL")
            return
        }
        request = Request(url: url, revision: sampler.linkImportRevision, projectID: session.project.id)
    }

    @MainActor private func run(_ current: Request) async {
        var created: SampleLinkImport.Sound?
        defer {
            if let created { try? FileManager.default.removeItem(at: created.url) }
            if request?.id == current.id { request = nil }
        }
        do {
            let sound = try await QSLinkLoader.sound(direct: current.url)
            created = sound
            try Task.checkCancellation()
            guard request?.id == current.id, session.project.id == current.projectID else { return }
            guard try await sampler.loadLinkedSample(fileName: sound.file, name: sound.name,
                                                     revision: current.revision, projectID: current.projectID) else {
                throw SampleLinkImport.Failure("The sampler or source changed before import completed. Try again in the active sampler.")
            }
            created = nil
            link = ""
        } catch {
            if !Task.isCancelled, request?.id == current.id, session.project.id == current.projectID {
                session.flash(SampleLink.playbackProvider(current.url)
                    ? "LINK: PLAYBACK PAGE — IMPORT AUTHORIZED ORIGINAL FROM FILES"
                    : "LINK: \(error.localizedDescription.uppercased())")
            }
        }
    }
}
