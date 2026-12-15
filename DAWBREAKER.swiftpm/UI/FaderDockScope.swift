// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Fader window: moving waveform and peak / clip light
//
// Two boxes in the Fader dock's column, stacked above the fader (never laid over it):
//
// • The moving waveform: the selected clip (or, with no clip selected, every clip on the
//   selected track) drawn around the playhead. The playhead is the fixed line in the middle;
//   the clip scrolls right to left under it while the song plays, and follows the playhead
//   when you move it. Audio clips draw their waveform (trimmed, looped and gained like the
//   region), MIDI clips their notes. A tap opens the clip in its editor (MIDI: the piano roll),
//   the same as tapping a strip's clip in the Mixer (`DockScope.tapClip`).
// • The peak indicator / clip light, centred over the fader: the highest peak since it was
//   last cleared, in dBFS. It turns red when the channel clips (0 dBFS or more) and stays red
//   until you tap it; the tap also clears the clip mark on the channel's other meters.

/// The pure rules behind the moving waveform, so the self-tests can check them.
enum DockScope {
    /// How many beats the box shows: half before the playhead, half after.
    static let spanBeats = 8.0

    /// The clips the box draws: the selected clip, wherever it is; otherwise every clip on the
    /// selected channel's track (none for a bus or the master).
    static func sources(in project: Project, selectedRegionID: UUID?, channelID: UUID) -> [(region: Region, track: Track)] {
        if let rid = selectedRegionID {
            for t in project.tracks { if let r = t.region(rid) { return [(region: r, track: t)] } }
        }
        guard let t = project.tracks.first(where: { $0.id == channelID }) else { return [] }
        return t.regions.map { (region: $0, track: t) }
    }

    /// The clip a tap on the box opens: the selected clip; otherwise the clip under the playhead;
    /// otherwise the clip nearest the playhead (the one in or closest to view). Nil: no clips.
    static func tapClip(_ regions: [Region], beat: Double, selectedRegionID: UUID?) -> Region? {
        if let rid = selectedRegionID, let r = regions.first(where: { $0.id == rid }) { return r }
        if let r = regions.last(where: { beat >= $0.startBeats && beat < $0.endBeats }) { return r }
        func gap(_ r: Region) -> Double { beat < r.startBeats ? r.startBeats - beat : beat - r.endBeats }
        return regions.min { gap($0) < gap($1) }
    }

    /// Where in an audio clip's content a song beat falls (0…1), or nil when the region is
    /// silent there. Same trim / loop rule as the region's waveform in the Tracks area.
    static func contentFraction(region: Region, beat: Double, contentBeats: Double) -> Double? {
        guard contentBeats > 0, beat >= region.startBeats, beat < region.endBeats else { return nil }
        var t = (region.offsetBeats + beat - region.startBeats) / contentBeats
        if region.looped { t = t.truncatingRemainder(dividingBy: 1) }
        guard t >= 0, t < 1 else { return nil }
        return t
    }

    /// The peak indicator's text: "-∞" for silence, one decimal otherwise ("+1.4" over 0 dBFS).
    static func peakText(_ decibels: Double) -> String {
        if decibels <= -89.5 { return "-∞" }
        let rounded = (decibels * 10).rounded() / 10
        return rounded > 0 ? String(format: "+%.1f", rounded) : String(format: "%.1f", rounded)
    }

    /// Lit red: the channel clipped, or the held peak reached 0 dBFS.
    static func isOver(clipped: Bool, peakDecibels: Double) -> Bool { clipped || peakDecibels >= 0 }
}

/// The moving waveform box in the Fader dock.
struct DockScopeView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @AppStorage(MIDIPreviewColors.faderKey) private var multibandMIDI = true
    @AppStorage(MIDIPreviewColors.faderAudioKey) private var multibandAudio = true
    @State private var spectra: [ObjectIdentifier: ClipSpectralCache.Entry] = [:]

    private struct SpectralRequest: Equatable {
        let buffers: [ObjectIdentifier]
        let rate: Double
    }
    let channelID: UUID
    var width: CGFloat = 56
    var height: CGFloat = 44

    fileprivate struct Item {
        let region: Region
        let buffer: ClipBuffer?
        let color: Color
        /// MIDI clips: the notes as they play (loops and swing applied) and the pitch rows they
        /// span, worked out when the clip changes, never per frame.
        var notes: [MidiNote] = []
        var lowPitch = 48, highPitch = 60

        init(region: Region, buffer: ClipBuffer?, color: Color) {
            self.region = region
            self.buffer = buffer
            self.color = color
            guard region.kind == .midi else { return }
            notes = region.playedNotes()
            lowPitch = notes.lazy.map(\.pitch).min() ?? 48
            highPitch = max((notes.lazy.map(\.pitch).max() ?? 72) + 1, lowPitch + 12)
        }
    }

    // The clips, their buffers and colours are worked out here, when the session changes; only
    // `DockScopeMotion` below watches the display clock (it redraws every frame while playing).
    var body: some View {
        let sources = DockScope.sources(in: session.project, selectedRegionID: session.selectedRegionID, channelID: channelID)
        let items: [Item] = sources.map { s in
            let tint = AppSettings.shared.regionColor == .asTrackColor ? s.track.color.color : (s.region.color ?? s.track.color).color
            let buffer = s.region.kind == .audio ? session.engine.playBuffer(for: s.region) : nil
            return Item(region: s.region, buffer: buffer, color: tint.lighter(0.45))
        }
        let engine = session.engine
        let position = clock.position
        let rate = engine.sampleRate
        let buffers = multibandAudio ? items.compactMap(\.buffer) : []
        let request = SpectralRequest(buffers: buffers.map { ObjectIdentifier($0) }, rate: rate)
        DockScopeMotion(position: position, items: items, lookup: { engine.playBuffer(for: $0) },
                        selected: session.selectedRegionID != nil,
                        tempo: session.project.tempo, sampleRate: session.engine.sampleRate,
                        width: width, height: height, multibandMIDI: multibandMIDI,
                        spectra: multibandAudio ? spectra : [:])
            .task(id: request) {
                // Keep analysis off the display clock and audio thread. Deduplicate source buffers
                // and bound retained metadata even on long projects.
                var loaded: [ObjectIdentifier: ClipSpectralCache.Entry] = [:]
                var bytes = 0
                spectra = [:]
                for buffer in buffers {
                    if Task.isCancelled { return }
                    let id = ObjectIdentifier(buffer)
                    guard loaded[id] == nil else { continue }
                    if let entry = await ClipSpectralCache.shared.load(buffer, rate: rate) {
                        if Task.isCancelled { return }
                        if bytes + entry.data.bands.count <= 8 * 1024 * 1024 {
                            loaded[id] = entry
                            bytes += entry.data.bands.count
                            spectra = loaded
                        }
                    }
                }
            }
            // Tap: the clip opens in its editor (MIDI: the piano roll), as a Mixer clip tile does.
            // The playhead is read at the tap, so the box never redraws for it.
            .contentShape(Rectangle())
            .onTapGesture {
                let regions = sources.map(\.region)
                guard let r = DockScope.tapClip(regions, beat: max(0, position.value.positionBeats), selectedRegionID: session.selectedRegionID),
                      let t = sources.first(where: { $0.region.id == r.id })?.track else { return }
                session.openClipInEditor(trackID: t.id, regionID: r.id)
            }
            .accessibilityAddTraits(sources.isEmpty ? [] : .isButton)
            .accessibilityHint(sources.isEmpty ? "" : "Tap to open the clip in its editor")
    }
}

/// The moving part of DockScopeView: the clips drawn around the playhead.
private struct DockScopeMotion: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var position: TransportPositionBox
    let items: [DockScopeView.Item]
    /// A clip whose audio was still loading when the list was made is looked up again here.
    let lookup: (Region) -> ClipBuffer?
    let selected: Bool
    let tempo: Double
    let sampleRate: Double
    let width: CGFloat
    let height: CGFloat
    let multibandMIDI: Bool
    let spectra: [ObjectIdentifier: ClipSpectralCache.Entry]

    var body: some View {
        let beat = max(0, position.value.positionBeats)
        let rail = Color.white.opacity(0.07)
        let line = Hardware.accent
        let edge = Color.white.opacity(0.20)
        let under = items.first { beat >= $0.region.startBeats && beat < $0.region.endBeats }?.region
        let label = (selected ? items.first?.region.name : under?.name) ?? (items.isEmpty ? "NO CLIP" : "")

        VStack(spacing: 2) {
            Canvas { context, size in
                let box = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 3)
                context.fill(box, with: .color(rail))
                context.clip(to: box)
                let span = DockScope.spanBeats
                let left = beat - span / 2
                let beatsPerPoint = span / Double(max(size.width, 1))
                let mid = size.height / 2
                for item in items {
                    let r = item.region
                    guard r.endBeats > left, r.startBeats < left + span else { continue }
                    let color = r.muted ? item.color.opacity(0.35) : item.color
                    if r.kind == .audio, let buffer = item.buffer ?? lookup(r), !buffer.peaks.isEmpty {
                        let peaks = buffer.peaks
                        let contentBeats = max(0.001, Double(buffer.frames) / max(sampleRate, 1) * tempo / 60)
                        let gain = Gain.linear(fromDecibels: r.gainDecibels)
                        let entry = spectra[ObjectIdentifier(buffer)]
                        let spectrum = entry?.buffer === buffer && entry?.rate == sampleRate ? entry?.data : nil
                        var paths = [Path](repeating: Path(), count: 4)
                        for col in 0..<Int(size.width) {
                            let b0 = left + Double(col) * beatsPerPoint
                            let b1 = b0 + beatsPerPoint
                            guard let t0 = DockScope.contentFraction(region: r, beat: b0, contentBeats: contentBeats)
                                    ?? DockScope.contentFraction(region: r, beat: (b0 + b1) / 2, contentBeats: contentBeats) else { continue }
                            let t1 = DockScope.contentFraction(region: r, beat: b1, contentBeats: contentBeats) ?? t0
                            let i0 = min(peaks.count - 1, Int(t0 * Double(peaks.count)))
                            let i1 = t1 > t0 ? min(peaks.count - 1, Int(t1 * Double(peaks.count))) : i0
                            var p: Float = 0
                            for i in i0...i1 { p = max(p, peaks[i]) }
                            let level = CGFloat(min(1, Double(p) * gain))
                            let hh = max(0.5, level * (size.height / 2 - 2))
                            let a = min(buffer.frames - 1, Int(t0 * Double(buffer.frames)))
                            let b = min(buffer.frames, max(a + 1, Int(t1 * Double(buffer.frames))))
                            let rect = CGRect(x: CGFloat(col), y: mid - hh, width: 1, height: hh * 2)
                            PreviewAudioBands.add(rect, mix: spectrum?.mix(from: a, to: b), to: &paths)
                        }
                        PreviewAudioBands.fill(context, paths: paths, fallback: color, opacity: r.muted ? 0.35 : 1)
                    } else if r.kind == .midi {
                        let lo = item.lowPitch, hi = item.highPitch
                        let rowH = (size.height - 4) / CGFloat(hi - lo)
                        var paths = [Path](repeating: Path(), count: multibandMIDI ? MIDIPreviewBands.count : 1)
                        for n in item.notes where n.endBeats > left && n.startBeats < left + span {
                            let x = CGFloat((n.startBeats - left) / beatsPerPoint)
                            let w = max(1, CGFloat(n.lengthBeats / beatsPerPoint))
                            let rect = CGRect(x: x, y: 2 + CGFloat(hi - 1 - n.pitch) * rowH, width: w, height: max(1, rowH - 0.5))
                            paths[multibandMIDI ? MIDIPreviewBands.band(n.pitch) : 0].addRect(rect)
                        }
                        for i in paths.indices where !paths[i].isEmpty {
                            let tint = multibandMIDI ? MIDIPreviewColors.palette[i].opacity(r.muted ? 0.35 : 1) : color
                            context.fill(paths[i], with: .color(tint))
                        }
                    }
                }
                // The playhead: fixed in the middle; the clips move under it.
                var playhead = Path()
                playhead.move(to: CGPoint(x: size.width / 2, y: 0))
                playhead.addLine(to: CGPoint(x: size.width / 2, y: size.height))
                context.stroke(playhead, with: .color(line), lineWidth: 1)
                context.stroke(box, with: .color(edge), lineWidth: 1)
            }
            .frame(width: width, height: height)
            Text(label).font(.system(size: ShellType.floor, weight: .bold)).foregroundStyle(Hardware.textSecondary)
                .lineLimit(1).frame(width: width, height: 11)
        }
        .accessibilityElement()
        .accessibilityLabel("Clip waveform")
        .accessibilityValue(label)
    }
}

/// The peak indicator / clip light, centred over the fader. Tap to clear.
struct DockPeakLight: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var meter: ChannelMeter

    var body: some View {
        let over = DockScope.isOver(clipped: meter.clipped, peakDecibels: meter.peakHoldDecibels)
        Text(DockScope.peakText(meter.peakHoldDecibels))
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .foregroundStyle(over ? Color.white : Analog.cream)
            .frame(width: 50, height: 18)
            .background(RoundedRectangle(cornerRadius: 2).fill(over ? Hardware.ledRed : Color.white.opacity(0.09)))
            .contentShape(Rectangle())
            .onTapGesture { meter.resetClip() }
            .accessibilityElement()
            .accessibilityLabel(over ? "Clip light, clipped" : "Peak")
            .accessibilityValue(DockScope.peakText(meter.peakHoldDecibels) + " dB")
            .accessibilityHint("Tap to clear")
            .accessibilityAddTraits(.isButton)
    }
}
